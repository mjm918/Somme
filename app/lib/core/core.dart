import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemEntity;
import 'dart:ui' show AppExitResponse;

import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Axis;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:flutter/widgets.dart' show AppLifecycleListener, GlobalKey, NavigatorState, WidgetsBinding;

import '../features/agents/agents_model.dart';
import '../features/automations/automations_model.dart';
import '../features/board/board_keep.dart';
import '../features/board/board_model.dart';
import '../features/board/board_tab.dart';
import '../features/devices/devices_model.dart';
import '../features/editor/editor_actions.dart';
import '../features/editor/editor_model.dart';
import '../features/files/files_model.dart';
import '../features/git/changes.dart';
import '../features/terminal/term_controller.dart';
import '../features/terminal/term_tab.dart';
import '../features/update/update.dart';
import '../features/voice/voice.dart';
import '../features/notes/notes_model.dart';
import '../features/secrets/secrets_model.dart';
import '../platform/native.dart';
import '../platform/open_with.dart';
import '../platform/open_with_ask.dart';
import '../shell/ask_user.dart';
import '../widgets/host_icon.dart' show HostProtocol;
import '../src/rust/api/app.dart' as api;
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/editor.dart' as ed;
import '../src/rust/api/looks.dart' as looks_api;
import '../src/rust/api/settings.dart' as rs;
import '../src/rust/api/terminal.dart' as term;
import '../theme/app_themes.dart';
import 'open_terms.dart';
import 'work_tab.dart';

/// Everything the app knows, in one place. Screens listen to the part they
/// show and nothing else, so a change redraws only what uses it.
final core = Core();

class Core {
  late api.StartInfo info;
  final settings = SettingsModel();
  final vault = VaultModel();
  final library = Library();
  final work = Workspace();
  final files = FilesModel();
  final prompts = Prompts();
  final devices = DevicesModel();
  final look = TermLook();
  final notes = Notes();

  /// True while the search box over everything is open.
  final palette = ValueNotifier<bool>(false);
  final sync = ValueNotifier<api.SyncStatusDto?>(null);
  final account = ValueNotifier<data.AccountDto?>(null);

  /// The part of Settings to show when the page opens next, by its title,
  /// like `Account`. The settings page reads it and sets it back to null.
  final settingsPart = ValueNotifier<String?>(null);

  /// Shows Settings at one of its parts.
  void openSettings(String part) {
    settingsPart.value = part;
    work.go(Section.settings);
  }

  final _terms = <int, TermController>{};

  /// A test runs the app: nothing is shown outside its window.
  bool testing = false;

  /// The app runs on a phone: no shell here, no agents, no automations, no
  /// voice typing, and no tabs that come back by themselves.
  bool phone = false;

  /// A phone is asked to show this page inside the app, as to sign in with
  /// GitHub, or to close it. Set by the phone's own screens.
  void Function(String? url)? openPage;

  /// Starts what a phone needs, and nothing more. The vault stays shut until
  /// a screen opens it.
  Future<void> startOnPhone({String? testDir}) async {
    phone = true;
    testing = testDir != null;
    info = await api.start(testDir: testDir);
    api.events().listen(_onEvent);
    settings.load();
    secretStore.start();
    unawaited(stickies.reload());
    await _peekAccount();
    sync.value = await data.syncStatus();
    // The phone stopped Somme halfway through a sign-in: it never brought the
    // account's data here, so it starts over.
    if ((account.value?.signedIn ?? false) && !sync.value!.enabled) account.value = await data.signOut();
    AppLifecycleListener(onResume: () => _inFront(true), onInactive: () => _inFront(false));
  }

  /// True once the app has opened what it starts with.
  bool up = false;

  // Kept so it is not thrown away while the app runs.
  // ignore: unused_field
  AppLifecycleListener? _quitting;

  /// [testDir] is for tests: all data stays in that folder.
  Future<void> start({String? testDir}) async {
    TermController.says = (note, {bad = false}) => notes.show(note, bad: bad);
    testing = testDir != null;
    info = await api.start(testDir: testDir);
    // One stream for the whole life of the app. It is never cancelled.
    api.events().listen(_onEvent);
    settings.load();
    // Later and the switch for checks are settings: both change what shows.
    settings.addListener(updates.refresh);
    voice.refresh();
    OpenWith.instance.listen();
    settings.addListener(OpenWith.instance.sync);
    unawaited(OpenWith.instance.sync());
    // Quitting lets go of everything first: terminals, port forwards and
    // the speech model, which must be off the graphics card by then. A test
    // is ended by what runs it.
    // Sync looks for changes from other computers every few seconds while
    // Somme is in front, and at once when it comes back.
    // The binding keeps the listener for as long as the app runs.
    AppLifecycleListener(onResume: () => _inFront(true), onInactive: () => _inFront(false));
    if (!testing) {
      _quitting = AppLifecycleListener(
        onExitRequested: () async {
          // Typing just before quitting would miss the autosave of files
          // saved nowhere, so they are written down first.
          try {
            await keepAllScratch().timeout(const Duration(seconds: 2));
          } on Object {
            // What was written before stays.
          }
          // A downloaded update goes in place once Somme is gone. It
          // opens the next time Somme does.
          try {
            updates.installOnQuit();
          } on Object {
            // The update waits for the next quit.
          }
          // Quitting ends the terminals, also when an update goes in place:
          // Somme does not open again by itself, and nothing may run on
          // unseen until it does.
          work.back.forget();
          try {
            await api.shutdown(keepTerminals: false).timeout(const Duration(seconds: 3));
          } on Object {
            // Quitting ends them anyway.
          }
          return AppExitResponse.exit;
        },
      );
    }
    agentsModel.start();
    automations.start();
    // Who is signed in shows at once. This reads the saved profile, not the
    // keychain: that is left alone until a page that needs the vault opens.
    unawaited(_peekAccount());
    // Snippets are not secret. Terminals use them with the vault still shut.
    unawaited(library.reload());
    // Notes are not secret either, and float over terminals.
    unawaited(stickies.reload());
    // Secrets read once the vault opens, and go when it shuts.
    secretStore.start();
    unawaited(pullSettings());
    HardwareKeyboard.instance.addHandler((_) {
      touched();
      return false;
    });
    Timer.periodic(const Duration(seconds: 15), (_) => _lockWhenIdle());
  }

  void _inFront(bool yes) {
    try {
      data.syncInFront(yes: yes);
    } on Object {
      // Not started yet: sync starts as if in front.
    }
  }

  DateTime _lastUse = DateTime.now();

  /// The user did something: a key, a click, a scroll.
  void touched() => _lastUse = DateTime.now();

  /// How long the vault may sit unused before it locks. Null is never.
  @visibleForTesting
  Duration? idleLimit;

  /// Locks the vault once nobody has used the app for as long as the
  /// "lock when not used for" setting says.
  void _lockWhenIdle() {
    final minutes = settings.number('autoLockMinutes', 0);
    final limit = idleLimit ?? (minutes > 0 ? Duration(seconds: (minutes * 60).round()) : null);
    if (limit == null || !vault.unlocked) return;
    if (DateTime.now().difference(_lastUse) < limit) return;
    _lastUse = DateTime.now();
    vault.lock();
  }

  /// For tests: checks now instead of at the next tick.
  @visibleForTesting
  void checkIdleNow() => _lockWhenIdle();

  void register(TermController term) => _terms[term.id] = term;
  void forget(int id) => _terms.remove(id);

  void _onEvent(api.AppEvent event) {
    switch (event) {
      case api.AppEvent_DataChanged():
        vault.recheck();
        library.reload();
        stickies.reload();
        secretStore.reload();
        unawaited(keptBoards.reload());
        // Settings can arrive from another device too.
        unawaited(pullSettings());
        // So can other computers. Writes this one only when it is missing.
        unawaited(devices.refresh());
      case api.AppEvent_SyncStatus(:final field0):
        sync.value = field0;
      case api.AppEvent_ForwardStopped(:final ruleId, :final reason):
        final label = library.forwards.where((rule) => rule.id == ruleId).firstOrNull?.label ?? 'Port forward';
        library.reload();
        if (reason != null) notes.show('Port forward stopped: $reason', bad: true);
        // It can stop while the user is elsewhere, so tell the notification center.
        Native.notify('$label stopped', reason ?? 'It stopped.');
      case api.AppEvent_Prompt(:final id, :final title, :final kind):
        prompts.add(PromptRequest(id, title, kind));
      case api.AppEvent_TermChanged(:final id):
        _terms[id]?.changed();
      case api.AppEvent_TermSignal(:final id, :final signal):
        _terms[id]?.signal(signal);
        // Connecting may have saved a new server key.
        if (signal == api.TermSignal.statusChanged) library.reload();
      case api.AppEvent_TermClipboard(:final text):
        if (settings.flag('remoteClipboardWrite')) Clipboard.setData(ClipboardData(text: text));
      case api.AppEvent_UpdateChanged():
        updates.refresh();
      case api.AppEvent_VoiceChanged():
        voice.refresh();
      case api.AppEvent_DevicesChanged():
        devices.read();
      case api.AppEvent_OpenPage(:final url):
        openPage?.call(url);
    }
  }

  /// The window is up: opens what the app starts with. A terminal shows at
  /// once and needs no master password. The vault is read only when a page
  /// that needs it opens.
  Future<void> begin() async {
    up = true;
    await work.openStart();
    await work.openLastFiles();
    await work.openAsked();
    unawaited(askOpenWith());
    // When other computers may open terminals here, this one listens for
    // them, and that needs the vault: it opens now, from the keychain when
    // it was kept unlocked.
    devices.read();
    if (devices.allowed && !testing) unawaited(vault.open());
  }

  Future<void> _peekAccount() async {
    try {
      account.value = await data.account();
    } on Object {
      // No account is fine: the app works without one.
    }
  }

  /// Reads the sign-in from the keychain and starts sync, once, the first
  /// time the vault is used.
  Future<void> loadAccount() async {
    try {
      account.value = await data.accountLoad();
      sync.value = await data.syncStatus();
    } on Object {
      // No account is fine: the app works without one.
    }
  }

  /// Uses the settings the account has, when they differ from here.
  Future<void> pullSettings() async {
    try {
      if (await rs.settingsPull()) settings.load();
    } on Object {
      // The settings here stay.
    }
  }

  /// After the vault opens: read what is saved.
  Future<void> opened() async {
    await library.reload();
    unawaited(keptBoards.reload());
    // New boards that waited for the vault are kept from now on.
    for (final tab in work.tabs.whereType<BoardTab>()) {
      tab.keep();
    }
    if (!phone) {
      // Saved automations are sealed too, so they are read only now.
      unawaited(automations.reload());
      // Pinned tabs name saved hosts, so those open once the hosts are read.
      work.openWaitingPins();
    }
    // The account's settings may be readable only now.
    unawaited(pullSettings());
    // The other computers are known only with the vault open.
    await devices.refresh();
    if (vault.unlocked && !phone) work.back.openWaiting();
  }
}

/// What went wrong, in words to show a person.
/// The app's navigator, for sheets opened by code that has no widget of
/// its own to open them from.
final navKey = GlobalKey<NavigatorState>();

String sayError(Object error) => switch (error) {
  api.ApiError(:final message) => message,
  StateError(:final message) => message,
  _ => '$error',
};

// ---------------------------------------------------------------- settings

/// Settings, as the core keeps them. Names are the ones in the settings file.
class SettingsModel extends ChangeNotifier {
  Map<String, dynamic> _all = const {};

  void load() {
    _all = jsonDecode(rs.settingsGet()) as Map<String, dynamic>;
    notifyListeners();
    readFonts();
  }

  /// The fixed-width fonts this computer has, by name. Null until they are
  /// read, which takes a moment.
  List<String>? fonts;
  bool _fontsAsked = false;

  /// Reads the font list, once. Nothing waits for it.
  void readFonts() {
    if (_fontsAsked) return;
    _fontsAsked = true;
    rs.fontsList().then(
      (got) {
        fonts = got;
        notifyListeners();
      },
      onError: (Object _) {
        _fontsAsked = false;
      },
    );
  }

  /// Whether this computer can show `family`. Until the list is read, every
  /// font counts.
  bool hasFont(String family) => fonts?.any((name) => name.toLowerCase() == family.toLowerCase()) ?? true;

  /// Changes some settings and saves them.
  void set(Map<String, dynamic> patch) {
    _all = jsonDecode(rs.settingsPatch(patch: jsonEncode(patch))) as Map<String, dynamic>;
    notifyListeners();
  }

  dynamic operator [](String name) => _all[name];
  bool flag(String name) => _all[name] == true;
  String text(String name, [String or = '']) => _all[name] is String ? _all[name] as String : or;
  double number(String name, double or) => _all[name] is num ? (_all[name] as num).toDouble() : or;

  /// `dark`, `light` or `system`.
  String get appearance => text('appearance', 'dark');

  /// The font the settings name. It follows the account, so it may come
  /// from a computer that has it when this one does not.
  String get savedFont {
    final trying = trial?['font'];
    return trying is String && trying.isNotEmpty ? trying : text('fontFamily', 'JetBrains Mono');
  }

  /// The font to draw with: the saved one, or the one Somme carries when
  /// this computer does not have it.
  String get fontFamily => hasFont(savedFont) ? savedFont : 'JetBrains Mono';
  double get fontSize => _trying('terminalTextSize', number('fontSize', 12));
  double get uiFontSize => _trying('textSize', number('uiFontSize', 14));
  double get lineHeight => _trying('lineSpacing', number('lineHeight', 1.25));

  /// The terminal font is used for the whole app.
  bool get fontEverywhere => trial?['fontEverywhere'] is bool ? trial!['fontEverywhere'] as bool : flag('fontEverywhere');

  /// A number of the look on trial, or [saved] when none is tried or it
  /// leaves that number alone.
  double _trying(String name, double saved) => trial?[name] is num ? (trial![name] as num).toDouble() : saved;

  bool isDark(Brightness system) => switch (appearance) {
    'light' => false,
    'system' => system == Brightness.dark,
    _ => true,
  };

  AppTheme theme(Brightness system) {
    final trying = _trialTheme;
    if (trying != null) return trying;
    final dark = isDark(system);
    return appThemeNamed(text(dark ? 'darkTheme' : 'lightTheme'), dark: dark, looks: lookThemes);
  }

  // ------------------------------------------------------------ looks

  /// A look being tried. It shows everywhere, and nothing of it is saved
  /// until it is kept.
  Map<String, dynamic>? trial;
  AppTheme? _trialTheme;

  /// What a look may say beside its colors and shape. These are settings
  /// of their own: keeping a look writes them there, and the look that is
  /// kept holds colors and shape only.
  static const lookExtras = ['textSize', 'terminalTextSize', 'lineSpacing', 'font', 'fontEverywhere'];

  /// Looks one user may keep.
  static const mostLooks = 60;

  /// The looks the user keeps: made by chat or loaded from a file.
  List<Map<String, dynamic>> get looks => [
    if (_all['looks'] case final List all)
      for (final look in all)
        if (look is Map<String, dynamic>) look,
  ];

  Object? _lookThemesOf;
  List<AppTheme> _lookThemes = const [];

  /// The same looks, as themes.
  List<AppTheme> get lookThemes {
    final all = _all['looks'];
    if (!identical(all, _lookThemesOf)) {
      _lookThemesOf = all;
      _lookThemes = [for (final look in looks) AppTheme.fromLook(look)];
    }
    return _lookThemes;
  }

  bool _lookNameTaken(String name) => appThemes.any((theme) => theme.name == name) || looks.any((look) => look['name'] == name);

  /// [wanted], or that name with a number when a theme or another look has
  /// it. A look that is being changed, [changing], keeps its own name.
  String freeLookName(String wanted, {String? changing}) {
    final own = wanted == changing && !appThemes.any((theme) => theme.name == wanted);
    if (own || !_lookNameTaken(wanted)) return wanted;
    for (var n = 2; ; n++) {
      if (!_lookNameTaken('$wanted $n')) return '$wanted $n';
    }
  }

  /// Shows [look] everywhere without saving it.
  void tryLook(Map<String, dynamic> look) {
    trial = look;
    _trialTheme = AppTheme.fromLook(look);
    notifyListeners();
  }

  /// Ends a trial. The saved look shows again.
  void endTrial() {
    if (trial == null) return;
    trial = null;
    _trialTheme = null;
    notifyListeners();
  }

  /// Keeps the look on trial and uses it. Its text sizes and font become
  /// the settings.
  void keepTrial() {
    final look = trial;
    if (look == null) return;
    final font = look['font'];
    try {
      useLook(
        {
          for (final field in look.entries)
            if (!lookExtras.contains(field.key)) field.key: field.value,
        },
        more: {
          // The terminal shows the look's own colors, as it did on trial.
          'terminalMatchesTheme': true,
          if (look['textSize'] is num) 'uiFontSize': look['textSize'],
          if (look['terminalTextSize'] is num) 'fontSize': look['terminalTextSize'],
          if (look['lineSpacing'] is num) 'lineHeight': look['lineSpacing'],
          if (font is String && font.isNotEmpty && hasFont(font)) 'fontFamily': font,
          if (look['fontEverywhere'] is bool) 'fontEverywhere': look['fontEverywhere'],
        },
      );
    } on Object catch (e) {
      // Not saved: the look stays on trial, to try again or go back.
      core.notes.show('Could not keep the look: ${sayError(e)}', bad: true);
      return;
    }
    trial = null;
    _trialTheme = null;
    notifyListeners();
  }

  /// Keeps [look] among the user's looks, in place of one with its name,
  /// and uses it.
  void useLook(Map<String, dynamic> look, {Map<String, dynamic> more = const {}}) {
    final name = look['name'] is String ? look['name'] as String : 'My Look';
    final dark = look['dark'] != false;
    // "System" would show the other mode's theme when the look is not of
    // the mode the computer is in now, and the look would seem lost.
    final showsDark = isDark(WidgetsBinding.instance.platformDispatcher.platformBrightness);
    final others = [
      for (final other in looks)
        if (other['name'] != name) other,
    ];
    set({
      // The oldest go when there are more than anyone keeps by hand.
      'looks': [...others.skip(others.length > mostLooks - 1 ? others.length - (mostLooks - 1) : 0), look],
      dark ? 'darkTheme' : 'lightTheme': name,
      if (appearance != 'system' || showsDark != dark) 'appearance': dark ? 'dark' : 'light',
      ...more,
    });
  }

  /// Takes a look the user keeps away. A mode that used it goes back to
  /// Somme's own theme.
  void deleteLook(String name) {
    set({
      'looks': [
        for (final look in looks)
          if (look['name'] != name) look,
      ],
      if (text('darkTheme') == name) 'darkTheme': defaultDark,
      if (text('lightTheme') == name) 'lightTheme': defaultLight,
    });
  }

  /// Somme Dark again, whatever look is in use or on trial: the way back
  /// from a look gone wrong.
  void resetLook() {
    trial = null;
    _trialTheme = null;
    set({'appearance': 'dark', 'darkTheme': defaultDark, 'terminalMatchesTheme': true});
  }
}

// ---------------------------------------------------------------- vault

class VaultModel extends ChangeNotifier {
  api.VaultStatusDto? status;
  String? error;

  bool get ready => status != null;
  bool get unlocked => status?.unlocked ?? false;

  bool _asked = false;

  /// Reads the vault's state the first time a page that needs it shows.
  /// This is the first thing to touch the system keychain, which may stop
  /// and ask the user, so it waits until then.
  Future<void> open() async {
    if (_asked) return;
    _asked = true;
    await refresh();
    unawaited(core.loadAccount());
  }

  Future<void> refresh() async {
    _asked = true;
    try {
      status = await api.vaultStatus();
      error = null;
    } on Object catch (e) {
      error = sayError(e);
    }
    _changed();
  }

  /// The state was read again: lists follow it.
  void _changed() {
    notifyListeners();
    if (unlocked) {
      unawaited(core.opened());
    } else {
      core.library.shut();
    }
  }

  Future<String?> _do(Future<api.VaultStatusDto> work) async {
    try {
      status = await work;
      error = null;
      _changed();
      return null;
    } on Object catch (e) {
      return sayError(e);
    }
  }

  /// Each gives null when it worked, else why it did not.
  Future<String?> setup(String password, {required bool remember}) async {
    final failed = await _do(api.vaultSetup(password: password, remember: remember));
    // A vault may be set after all, as when sync brought the account's in
    // after the screen first looked: then the screen asks to unlock it.
    if (failed != null) await refresh();
    return failed;
  }

  /// Synced data came in. If the screen still thinks no vault is set, the
  /// account's vault may be among it.
  void recheck() {
    if (ready && !(status?.initialized ?? true)) unawaited(refresh());
  }
  Future<String?> unlock(String password, {required bool remember}) async {
    final failed = await _do(api.vaultUnlock(password: password, remember: remember));
    if (failed == null) unawaited(_mergePrevious(password));
    return failed;
  }

  /// What this device had before it joined an account moves in, now that
  /// the account's vault is open.
  Future<void> _mergePrevious(String password) async {
    try {
      final report = await api.vaultMergePrevious(password: password);
      if (report.secretsLost > 0) {
        core.notes.show(
          'Some saved passwords stayed behind: ${report.secretsLost} passwords or keys from this device use a different master password, '
          'so they were not added to your account.',
          bad: true,
        );
      } else if (report.added > 0) {
        core.notes.show('Added ${report.added} ${report.added == 1 ? 'item' : 'items'} from this device to your account.');
      }
    } on Object catch (e) {
      core.notes.show("Could not add this device's data: ${sayError(e)}", bad: true);
    }
  }

  /// For a phone that was put away: shuts the vault, and leaves the key the
  /// system holds, so [wake] opens it with a face or a finger.
  Future<void> rest() => _do(api.vaultRest());

  /// Asks the system for that key.
  Future<void> wake() => refresh();

  /// Locking only closes the vault. Terminals stay as they are.
  Future<String?> lock() async {
    final failed = await _do(api.vaultLock());
    if (failed == null) {
      // The file panes hold connections made with the vault's keys.
      core.files.reset();
      core.palette.value = false;
    }
    return failed;
  }
}

// ---------------------------------------------------------------- saved things

class Library extends ChangeNotifier {
  List<data.HostDto> hosts = const [];

  /// The hosts with a shell: SSH, not FTP. Forwards, scripts and terminals
  /// go to these.
  List<data.HostDto> get sshHosts => [
    for (final h in hosts)
      if (h.protocol == 'ssh') h,
  ];
  List<data.GroupDto> groups = const [];
  List<data.IdentityDto> identities = const [];
  List<data.KeyDto> keys = const [];
  List<data.SnippetDto> snippets = const [];
  List<data.ForwardDto> forwards = const [];
  List<data.KnownHostDto> knownHosts = const [];
  bool loaded = false;
  int _round = 0;

  /// The vault shut: what it guards goes out of sight. Snippets stay: they
  /// are not secret, and terminals use them without the master password.
  void shut() {
    _round++;
    hosts = const [];
    groups = const [];
    identities = const [];
    keys = const [];
    forwards = const [];
    knownHosts = const [];
    loaded = false;
    notifyListeners();
    unawaited(reload());
  }

  Future<void> reload() async {
    final round = ++_round;
    // With the vault shut only snippets are read.
    if (!core.vault.unlocked) {
      try {
        final got = await data.snippetsList();
        if (round != _round) return;
        snippets = got;
        notifyListeners();
      } on Object {
        // The next change reads again.
      }
      return;
    }
    try {
      final got = await Future.wait([
        data.hostsList(),
        data.groupsList(),
        data.identitiesList(),
        data.keysList(),
        data.snippetsList(),
        data.forwardsList(),
        data.knownHostsList(),
      ]);
      // A newer read is on its way: let it win.
      if (round != _round) return;
      hosts = got[0] as List<data.HostDto>;
      groups = got[1] as List<data.GroupDto>;
      identities = got[2] as List<data.IdentityDto>;
      keys = got[3] as List<data.KeyDto>;
      snippets = got[4] as List<data.SnippetDto>;
      forwards = got[5] as List<data.ForwardDto>;
      knownHosts = got[6] as List<data.KnownHostDto>;
      loaded = true;
      notifyListeners();
    } on Object {
      // The vault is locked or closing. The next change reads again.
    }
  }

  data.HostDto? host(String? id) {
    for (final h in hosts) {
      if (h.id == id) return h;
    }
    return null;
  }

  data.KeyDto? key(String? id) {
    for (final k in keys) {
      if (k.id == id) return k;
    }
    return null;
  }

  data.IdentityDto? identity(String? id) {
    for (final i in identities) {
      if (i.id == id) return i;
    }
    return null;
  }

  /// The name a host signs in with: its own, or its identity's.
  String? userOf(data.HostDto h) {
    final own = h.username;
    if (own != null && own.isNotEmpty) return own;
    return identity(h.identityId)?.username;
  }
}

// ---------------------------------------------------------------- pages and tabs

/// The pages in the sidebar.
enum Section { hosts, files, keychain, forwards, snippets, knownHosts, computers, automations, notes, secrets, settings }

class Workspace extends ChangeNotifier {
  Section section = Section.hosts;
  final List<WorkTab> tabs = [];

  /// The tab in front, or null when a sidebar page shows.
  WorkTab? active;

  /// The tabs that hold terminals.
  Iterable<TermTab> get termTabs => tabs.whereType<TermTab>();

  /// The tab in front, when it holds terminals.
  TermTab? get termTab {
    final tab = active;
    return tab is TermTab ? tab : null;
  }

  /// The terminal tab used last. It may be behind a sidebar page now.
  TermTab? _last;
  TermTab? get last => _last ?? termTabs.lastOrNull;

  /// The terminal that has the keyboard, in the tab in front.
  TermController? get pane => termTab?.pane;

  TermTab? tabOf(TermController term) {
    for (final tab in termTabs) {
      if (tab.panes.contains(term)) return tab;
    }
    return null;
  }

  /// The files in the editor that would take what is typed: the one in the
  /// tab in front, when the keyboard is in it.
  EditorGroup? get editor {
    final tab = active;
    if (tab is EditorTab) return tab.group;
    if (tab is TermTab && tab.editorHasKeys) return tab.editor;
    return null;
  }

  /// Every editor: the ones beside terminals and the ones in their own tabs.
  Iterable<EditorGroup> get editors sync* {
    for (final tab in tabs) {
      if (tab is EditorTab) yield tab.group;
      if (tab is TermTab && tab.editor != null) yield tab.editor!;
    }
  }

  void go(Section s) {
    if (section == s && active == null) return;
    section = s;
    active = null;
    _pageShows();
    notifyListeners();
  }

  /// A page of saved things came into view. Those need the vault, so its
  /// state is read now, the first time. Settings does not need it.
  void _pageShows() {
    if (active == null && section != Section.settings) unawaited(core.vault.open());
  }

  void show(WorkTab tab) {
    if (active == tab) return;
    active = tab;
    if (tab is TermTab) _last = tab;
    notifyListeners();
  }

  // ---- git changes

  /// Shows the git changes of the repo that holds `dir`, or what `commit`
  /// changed there, in a tab of its own.
  void openChanges(String dir, {String? commit}) {
    for (final tab in tabs.whereType<ChangesTab>()) {
      if (tab.commit != commit || !tab.shows(dir)) continue;
      tab.reload();
      show(tab);
      return;
    }
    final tab = ChangesTab(dir, commit: commit);
    tabs.add(tab);
    active = tab;
    notifyListeners();
  }

  // ---- boards

  /// A new empty board in a tab of its own. Until it is saved somewhere it
  /// is kept in the app's own folder, as new text files are, so nothing on
  /// it is lost when Somme quits.
  Future<void> newBoard() async {
    String? path;
    try {
      final scratch = await ed.editorScratchNew();
      await ed.editorScratchDrop(path: scratch);
      path = '${scratch.replaceFirst(RegExp(r'\.txt$'), '')}.${BoardTab.extension}';
    } on Object {
      // Kept nowhere: it asks where to save, as a new file does.
    }
    final tab = BoardTab(path: path);
    if (path != null) await tab.save(auto: true);
    tabs.add(tab);
    active = tab;
    notifyListeners();
    saveOpenFiles();
  }

  /// Opens a board kept in Somme, or shows the tab it is open in.
  Future<void> openKept(String id) async {
    for (final tab in tabs.whereType<BoardTab>()) {
      if (tab.kept?.id == id) return show(tab);
    }
    try {
      final tab = await BoardTab.openKept(id);
      if (tab == null) {
        unawaited(keptBoards.reload());
        return core.notes.show('This board was deleted.', bad: true);
      }
      tabs.add(tab);
      active = tab;
      notifyListeners();
      saveOpenFiles();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  /// Deletes a board kept in Somme, on every device, and closes its tab.
  Future<void> deleteKept(String id) async {
    try {
      await keptBoards.delete(id);
      for (final tab in [...tabs.whereType<BoardTab>()]) {
        if (tab.kept?.id == id) close(tab);
      }
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  /// Puts a board in a new tab behind the one in front. It is kept in the
  /// app's own folder under [name] until it is saved somewhere.
  Future<void> addBoard(Board board, String name) async {
    final tab = BoardTab(board: board, path: await ed.editorScratchBoard(name: name));
    if (!await tab.save(auto: true)) {
      final path = tab.path!;
      tab.dispose();
      await ed.editorScratchDrop(path: path);
      throw StateError('it could not be saved');
    }
    tabs.add(tab);
    tab.keep();
    notifyListeners();
    saveOpenFiles();
  }

  /// Opens a board file, or shows the tab it is open in.
  Future<void> openBoard(String path, {bool front = true}) async {
    for (final tab in tabs.whereType<BoardTab>()) {
      if (tab.path != path) continue;
      if (front) show(tab);
      return;
    }
    try {
      final tab = await BoardTab.open(path);
      tabs.add(tab);
      if (front) active = tab;
      notifyListeners();
      saveOpenFiles();
    } on FormatException {
      core.notes.show('${p.basename(path)} is not a board Somme can read.', bad: true);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  // ---- editor tabs

  /// A new empty file in a tab of its own. It is saved nowhere yet.
  Future<void> newEditor() async {
    final tab = EditorTab();
    final file = await newScratch(tab.group);
    if (file == null) return tab.dispose();
    _addEditor(tab);
  }

  /// Opens a file in a tab of its own, or shows the tab it is open in.
  /// `disk` is 0 for this computer. `front` false leaves the tab behind.
  Future<void> openInTab(String path, {int disk = 0, String? place, int? line, bool front = true, bool quiet = false, bool inside = false}) async {
    // A board on this computer opens as a board.
    if (disk == 0 && BoardTab.isBoard(path)) return openBoard(path, front: front);
    for (final tab in tabs.whereType<EditorTab>()) {
      final open = tab.group.find(path, disk);
      if (open == null) continue;
      tab.group.show(open);
      if (line != null) open.goToLine(line);
      if (front) show(tab);
      return;
    }
    final tab = EditorTab();
    final shown = await openInEditor(tab.group, path: path, disk: disk, place: place, line: line, quiet: quiet, inside: inside);
    if (!shown || tab.group.isEmpty) {
      tab.dispose();
      return _diskFreed(disk);
    }
    _addEditor(tab, front: front);
  }

  /// What Somme was asked to open before its own first tabs were up.
  final List<String> _asked = [];
  bool _started = false;

  /// When each path was last asked for. The system can ask twice for one.
  final Map<String, DateTime> _askedAt = {};

  /// Opens what Somme is asked to open from outside it: a folder in a new
  /// terminal there, a file in the editor. Files are never handed back to
  /// the system, which may send them here again. The vault is not needed.
  Future<void> openPaths(List<String> paths) async {
    if (!_started) {
      _asked.addAll(paths);
      return;
    }
    final now = DateTime.now();
    for (final path in paths) {
      final last = _askedAt[path];
      if (last != null && now.difference(last) < const Duration(seconds: 2)) continue;
      _askedAt[path] = now;
      if (FileSystemEntity.isDirectorySync(path)) {
        openLocal(dir: path);
      } else if (BoardTab.isBoard(path)) {
        await openBoard(path);
      } else {
        await openInTab(path, inside: true);
      }
    }
  }

  /// The app is up: opens what was asked for while it started.
  Future<void> openAsked() {
    _started = true;
    final paths = [..._asked];
    _asked.clear();
    return openPaths(paths);
  }

  /// Asks which files of this computer to open, each in a tab of its own.
  Future<void> pickFiles() async {
    final List<picker.XFile> picked;
    try {
      picked = await picker.openFiles(confirmButtonText: 'Open');
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    for (final file in picked) {
      await openInTab(file.path);
    }
  }

  /// Opens a file of a terminal's computer or server in a tab of its own.
  Future<void> openFileInTab(TermController from, String path) async {
    try {
      final disk = await ed.editorDisk(term: from.id);
      await openInTab(path, disk: disk, place: from.local ? null : from.label);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _addEditor(EditorTab tab, {bool front = true}) {
    tab.group.onDiskFree = _diskFreed;
    // The tab goes when its last file is closed.
    tab.group.addListener(() {
      if (tab.group.isEmpty && tabs.contains(tab)) close(tab);
      saveOpenFiles();
    });
    tabs.add(tab);
    if (front) active = tab;
    notifyListeners();
    saveOpenFiles();
  }

  /// Writes down which files are open in their own tabs, for the next start.
  void saveOpenFiles() {
    if (!_filesOpened) return;
    final entries = [
      for (final tab in tabs.whereType<EditorTab>())
        for (final file in tab.group.files)
          // Files on a server are not opened again: the server may ask who it is.
          if (file.disk == 0) ed.OpenEntry(path: file.path, scratch: file.scratch),
      // Boards come back too, the ones saved nowhere yet as well.
      for (final tab in tabs.whereType<BoardTab>())
        if (tab.path case final path?) ed.OpenEntry(path: path, scratch: tab.scratch),
    ];
    ed.editorOpenListSave(entries: entries).catchError((Object _) {});
  }

  bool _filesOpened = false, _filesAsked = false;

  /// Opens the files that were open in their own tabs, once, at the start.
  /// They wait behind what is showing.
  Future<void> openLastFiles() async {
    if (_filesAsked) return;
    _filesAsked = true;
    try {
      // Turned off in Settings, the list is still kept, for when it is on again.
      final entries = core.settings.flag('reopenFiles') ? await ed.editorOpenList() : const <ed.OpenEntry>[];
      for (final entry in entries) {
        await openInTab(entry.path, front: false, quiet: true);
      }
    } on Object {
      // Nothing to open again.
    }
    _filesOpened = true;
    saveOpenFiles();
  }

  /// Brings the terminals back after an update or a force quit.
  late final back = OpenTerms(this);

  @override
  void notifyListeners() {
    super.notifyListeners();
    back.changed();
  }

  TermTab _add(TermController term) {
    final tab = _addTab(PaneLeaf(term));
    active = tab;
    _last = tab;
    notifyListeners();
    term.changed();
    return tab;
  }

  TermTab _addTab(PaneNode root) {
    final tab = TermTab.of(root);
    tab.panes.forEach(core.register);
    // A pinned terminal comes back in the folder its shell is in, so a move
    // to another folder is written down.
    final term = tab.panes.first;
    if (term.local) {
      String? dir;
      term.addListener(() {
        final now = term.frame?.cwd;
        if (now == dir) return;
        dir = now;
        if (tab.pinned) savePinned();
      });
    }
    // Names, panes, their sizes and folders all come back with the tab.
    tab.addListener(back.changed);
    tab.shape.addListener(back.changed);
    // Pinned tabs stay in front of the rest.
    tabs.add(tab);
    return tab;
  }

  /// Adds a tab that was open when the last Somme ended, behind the others.
  TermTab addBack(PaneNode root) {
    final tab = _addTab(root);
    for (final pane in tab.panes) {
      pane.changed();
    }
    return tab;
  }

  /// All tabs that can come back at once are here: `front` shows.
  void cameBack(TermTab? front) {
    _sortPinned();
    active = front ?? tabs.firstOrNull;
    _last = termTab;
    notifyListeners();
  }

  /// Puts tabs that came back later where they were in the row.
  void sortBack(Map<TermTab, int> places) {
    for (final pane in termTabs.expand((tab) => tab.panes)) {
      core.register(pane);
      pane.changed();
    }
    sortTabs([...termTabs.where(places.containsKey)], (a, b) => places[a]!.compareTo(places[b]!));
    _sortPinned();
    savePinned();
    notifyListeners();
  }

  /// A terminal there needs nothing asked first.
  bool canOpen(data.HostDto host) => !host.isFtp && _hasUser(host);
  TermController hostPane(data.HostDto host) => _ssh(host.id, host.label);
  TermController devicePane(String id, String name) => _device(id, name);
  TermController joinedPane(String id, String name, int tab) => TermController(
    term.termOpenJoined(deviceId: id, tab: tab, label: name),
    label: name,
    local: false,
    deviceId: id,
    joinedTab: tab,
  );

  /// A new terminal on this computer. With no `dir` it starts where the
  /// local shell used last is now.
  TermTab? openLocal({String? dir}) => _local(dir ?? _lastLocalDir());

  TermTab? _local(String? dir) {
    try {
      return _add(TermController(term.termOpenLocal(dir: dir), label: 'Terminal', local: true));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// A new terminal on this computer with administrator rights. The system
  /// asks for them itself: the password in the terminal, or Windows' own
  /// question. With no `dir` it starts where the local shell used last is.
  TermTab? openAdmin({String? dir}) {
    try {
      return _add(TermController(term.termOpenAdmin(dir: dir ?? _lastLocalDir()), label: 'Administrator', local: true, admin: true));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// Connects to a host and opens root's shell there: the server's sudo
  /// asks for the password in the terminal.
  TermTab? openHostRoot(data.HostDto host) {
    if (host.isFtp || !_hasUser(host)) return openHost(host);
    try {
      return _add(TermController(term.termOpenSshRoot(hostId: host.id, label: host.label), label: host.label, local: false, hostId: host.id, admin: true));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// The folder a local shell is in now: the tab in front first, then the
  /// newest tab back to the oldest.
  String? _lastLocalDir() {
    for (final tab in [?termTab, ...termTabs.toList().reversed]) {
      for (final pane in [tab.pane, ...tab.panes]) {
        // Root's folders are not for the user's own shell.
        if (!pane.local || pane.admin) continue;
        final dir = term.termCurrentDir(id: pane.id);
        if (dir != null) return dir;
      }
    }
    return null;
  }

  /// Opens a file that a terminal named: in its output, in a list or in
  /// the files beside it. It opens in the editor beside that terminal. For
  /// an SSH shell the file is on the server. `line`, counted from 1, is
  /// where to put the cursor.
  Future<void> openFile(TermController from, String path, {int? line}) async {
    final tab = tabOf(from);
    if (tab == null) return;
    // A board opens in a tab of its own, not in the editor beside.
    if (from.local && BoardTab.isBoard(path)) return openBoard(path.startsWith('/') ? path : p.join(from.frame?.cwd ?? '', path));
    final int disk;
    try {
      disk = await ed.editorDisk(term: from.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    // A server's files the open did not use are let go of.
    if (!tabs.contains(tab)) return _diskFreed(disk);
    final group = tab.openEditor()..onDiskFree = _diskFreed;
    final shown = await openInEditor(group, path: path, disk: disk, place: from.local ? null : from.label, line: line);
    if (tab.editor != group) return _diskFreed(disk);
    if (group.isEmpty) {
      tab.closeEditor();
      return _diskFreed(disk);
    }
    // A file opened in an editor that was put away brings it back.
    if (shown && tab.editorShow == EditorShow.minimized) tab.showEditor(EditorShow.beside);
    if (shown) notifyListeners();
  }

  /// The last file from a server was closed in one editor. When no other
  /// editor shows a file from it, the core lets go of the server.
  void _diskFreed(int disk) {
    // This computer's disk is never let go of.
    if (disk == 0) return;
    final used = editors.any((group) => group.files.any((file) => file.disk == disk));
    if (!used) ed.editorDiskClose(disk: disk);
  }

  /// One more tab on the same computer or server as `from`, in `dir`.
  TermTab? openAt(TermController from, String dir) {
    if (from.local) return openLocal(dir: dir);
    final hostId = from.hostId;
    final safe = term.shellEscape(text: dir);
    if (hostId == null || safe == null) return null;
    try {
      final made = _ssh(hostId, from.label);
      final tab = _add(made);
      made.runWhenConnected('cd $safe');
      return tab;
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// Runs a script in the terminal used last, and shows it. With no
  /// terminal open, it starts one on this computer first.
  void runInLast(String script) {
    final tab = last;
    if (tab != null) {
      show(tab);
      // With broadcast on, it runs in the tab's other panes too. With
      // administrator rights it waits in the box, and the pane says so.
      tab.pane.run(script);
      return;
    }
    final made = openLocal()?.pane;
    // Give the new shell a moment to reach its prompt.
    if (made != null) Timer(const Duration(milliseconds: 700), () => term.termRun(id: made.id, text: script));
  }

  /// Shows a host's files next to this computer's.
  void openFiles(data.HostDto host) {
    core.files.openHost(host);
    go(Section.files);
  }

  /// Connects to a host in a new tab. A host with no user name yet asks
  /// for one first: then nothing is opened now, and null comes back.
  TermTab? openHost(data.HostDto host) {
    // An FTP server has files, not a terminal.
    if (host.isFtp) {
      openFiles(host);
      return null;
    }
    if (!_hasUser(host)) {
      unawaited(connect(host));
      return null;
    }
    return _host(host);
  }

  /// Like [openHost], and waits for the user name when one is asked for.
  /// Null when the user backed out.
  Future<TermTab?> connect(data.HostDto host) async {
    if (host.isFtp) {
      openFiles(host);
      return null;
    }
    if (_hasUser(host)) return _host(host);
    final saved = await askUserName(host);
    if (saved == null) return null;
    await core.library.reload();
    return _host(saved);
  }

  bool _hasUser(data.HostDto host) => (host.username?.trim().isNotEmpty ?? false) || host.identityId != null;

  TermTab? _host(data.HostDto host) {
    try {
      return _add(_ssh(host.id, host.label));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// Plays a recorded session back in a new tab.
  TermTab? openLog(data.LogDto log) {
    try {
      return _add(
        TermController(
          term.termOpenReplay(label: log.label, file: log.file),
          label: log.label,
          local: false,
          replay: true,
        ),
      );
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// A terminal on another of the user's computers.
  TermTab? openDevice(String id, String name) {
    try {
      return _add(_device(id, name));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// Joins a terminal open on another of the user's computers, or shows the
  /// tab that has it already.
  TermTab? openJoined(String id, String name, int tab) {
    for (final have in termTabs) {
      for (final pane in have.panes) {
        if (pane.deviceId != id || pane.joinedTab != tab) continue;
        have.focus(pane);
        show(have);
        final status = pane.frame?.status;
        if (status == term.StatusKind.closed || status == term.StatusKind.failed) term.termReconnect(id: pane.id);
        return have;
      }
    }
    try {
      return _add(joinedPane(id, name, tab));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  TermController _device(String id, String name) => TermController(
    term.termOpenDevice(deviceId: id, label: name),
    label: name,
    local: false,
    deviceId: id,
  );

  TermController _ssh(String hostId, String label) => TermController(
    term.termOpenSsh(hostId: hostId, label: label),
    label: label,
    local: false,
    hostId: hostId,
  );

  /// Opens one more terminal beside the one with the keyboard: on the same
  /// computer or server. A local one starts in the same folder.
  void split(Axis axis, {bool before = false}) {
    final tab = termTab;
    if (tab == null) return;
    final from = tab.pane;
    final TermController made;
    try {
      final host = from.hostId;
      final device = from.deviceId;
      if (host != null) {
        made = _ssh(host, from.label);
      } else if (device != null) {
        made = _device(device, from.label);
      } else if (from.local) {
        // The shell's real folder, which is known even without command blocks.
        made = TermController(
          term.termOpenLocal(dir: term.termCurrentDir(id: from.id) ?? from.frame?.cwd),
          label: 'Terminal',
          local: true,
        );
      } else {
        return;
      }
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    core.register(made);
    tab.split(made, axis, before: before);
    made.changed();
    notifyListeners();
  }

  void _drop(TermController pane) {
    core.forget(pane.id);
    term.termClose(id: pane.id);
    pane.dispose();
  }

  /// Closes one terminal. The tab goes with its last one.
  void closePane(TermController pane) {
    final tab = tabOf(pane);
    if (tab == null) return;
    if (tab.panes.length < 2) return close(tab);
    tab.remove(pane);
    _drop(pane);
    notifyListeners();
  }

  void close(WorkTab tab) {
    final at = tabs.indexOf(tab);
    if (at < 0) return;
    tabs.removeAt(at);
    if (active == tab) active = tabs.isEmpty ? null : tabs[at.clamp(0, tabs.length - 1)];
    if (_last == tab) _last = termTab;
    _pageShows();
    notifyListeners();
    if (tab is TermTab) {
      final panes = tab.panes;
      final disks = {...?tab.editor?.files.map((file) => file.disk)};
      tab.dispose();
      panes.forEach(_drop);
      disks.where((disk) => disk != 0).forEach(_diskFreed);
      if (tab.pinned) savePinned();
    } else if (tab is EditorTab) {
      final files = tab.group.files.toList();
      // Its widgets are still on screen for this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => tab.dispose());
      for (final file in files) {
        if (file.scratch) unawaited(ed.editorScratchDrop(path: file.path));
      }
      files.map((file) => file.disk).toSet().where((disk) => disk != 0).forEach(_diskFreed);
      saveOpenFiles();
    } else if (tab is BoardTab) {
      // A board saved nowhere goes with its tab: closing it asked first.
      if (tab.scratch) unawaited(ed.editorScratchDrop(path: tab.path!));
      WidgetsBinding.instance.addPostFrameCallback((_) => tab.dispose());
      saveOpenFiles();
    } else {
      // Its widgets are still on screen for this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => tab.dispose());
    }
  }

  /// True when a terminal in the tab is still connected.
  /// Not for one joined from another computer: that goes on there.
  bool isRunning(WorkTab tab) => tab is TermTab && tab.panes.any((p) => !p.joined && p.frame?.status == term.StatusKind.connected);

  /// True when files open in the tab have changes that are not saved.
  bool hasChanges(WorkTab tab) => switch (tab) {
    TermTab() => tab.editor?.hasChanges ?? false,
    // A file saved nowhere goes with its tab, so its text counts too.
    EditorTab() => tab.group.files.any((file) => file.dirty || (file.scratch && !file.isEmpty)),
    BoardTab() => tab.losesOnClose,
    _ => false,
  };

  /// Moves a tab to another place in the row. The tab in front stays in
  /// front, and pinned tabs stay ahead of the rest.
  void move(WorkTab tab, int to) {
    final from = tabs.indexOf(tab);
    if (from < 0) return;
    final pinned = tabs.where((t) => t.pinned).length;
    final last = tabs.length - 1;
    to = tab.pinned ? to.clamp(0, (pinned - 1).clamp(0, last)) : to.clamp(pinned.clamp(0, last), last);
    if (from == to) return;
    tabs
      ..removeAt(from)
      ..insert(to, tab);
    if (tab is EditorTab) saveOpenFiles();
    if (tab.pinned) savePinned();
    notifyListeners();
  }

  /// Steps to the tab after or before the one in front.
  void step(int by) {
    if (tabs.isEmpty) return;
    final at = active == null ? (by > 0 ? -1 : 0) : tabs.indexOf(active!);
    show(tabs[(at + by) % tabs.length]);
  }

  // Pinned tabs come back at the next start.

  void _sortPinned() {
    final pinned = [
          for (final t in tabs)
            if (t.pinned) t,
        ],
        rest = [
          for (final t in tabs)
            if (!t.pinned) t,
        ];
    tabs
      ..clear()
      ..addAll(pinned)
      ..addAll(rest);
  }

  /// Puts some tabs in order among themselves: they keep the places they
  /// had in the row, and fill them in the new order.
  void sortTabs(List<WorkTab> some, int Function(WorkTab a, WorkTab b) by) {
    final places = [for (final tab in some) tabs.indexOf(tab)]
      ..removeWhere((at) => at < 0)
      ..sort();
    final sorted = [for (final at in places) tabs[at]]..sort(by);
    var changed = false;
    for (final (i, at) in places.indexed) {
      changed |= tabs[at] != sorted[i];
      tabs[at] = sorted[i];
    }
    if (!changed) return;
    if (sorted.any((tab) => tab is EditorTab)) saveOpenFiles();
    if (sorted.any((tab) => tab.pinned)) savePinned();
    notifyListeners();
  }

  void togglePin(WorkTab tab) {
    tab.setPinned(!tab.pinned);
    _sortPinned();
    savePinned();
    notifyListeners();
  }

  /// What was written down last, so the same pins are not written again.
  String? _pinsSaved;

  /// Writes the pinned terminals down for the next start. Only terminals
  /// come back: a pinned file or changes tab stays put for this run.
  void savePinned() {
    if (!_pinsOpened) return;
    final pins = <data.PinnedTab>[];
    for (final tab in termTabs.where((t) => t.pinned)) {
      final first = tab.panes.first;
      // A terminal with administrator rights is never opened again by itself.
      if (first.admin) continue;
      if (first.hostId != null) {
        pins.add(data.PinnedTab(hostId: first.hostId));
      } else if (first.local) {
        pins.add(data.PinnedTab(dir: first.frame?.cwd ?? term.termCurrentDir(id: first.id)));
      }
    }
    // Servers that still wait for the vault stay pinned.
    pins.addAll([..._waitingPins, ...back.waitingPins].map((host) => data.PinnedTab(hostId: host)));
    final key = pins.map((pin) => '${pin.hostId}|${pin.dir}').join('\n');
    if (key == _pinsSaved) return;
    _pinsSaved = key;
    data.pinnedSave(tabs: pins).catchError((Object _) {});
  }

  bool _pinsOpened = false;

  /// Pinned servers that wait for the vault to open.
  final List<String> _waitingPins = [];

  /// Opens what the app starts with: the terminals pinned when it last ran,
  /// or a new one on this computer. Pinned servers wait for the vault.
  Future<void> openStart() async {
    if (_pinsOpened) return;
    var pins = const <data.PinnedTab>[];
    try {
      pins = await data.pinnedLoad();
    } on Object {
      // Nothing was pinned.
    }
    _pinsOpened = true;
    _pinsSaved = pins.map((pin) => '${pin.hostId}|${pin.dir}').join('\n');
    // After an update or a force quit all tabs come back, the pinned ones
    // with them.
    if (await back.open()) {
      if (back.waits) await _askVault();
      // Only servers, and the vault is shut: something to type in till then.
      if (tabs.isEmpty && !core.vault.unlocked) openLocal();
      return;
    }
    for (final pin in pins) {
      final hostId = pin.hostId;
      if (hostId != null) {
        _waitingPins.add(hostId);
        continue;
      }
      final dir = pin.dir;
      _local(dir != null && FileSystemEntity.isDirectorySync(dir) ? dir : null)?.setPinned(true);
    }
    if (tabs.isEmpty) {
      openLocal();
    } else {
      active = tabs.first;
      _last = termTab;
      notifyListeners();
    }
    openWaitingPins();
  }

  /// Servers that come back need the vault. It opens by itself when it was
  /// kept unlocked.
  Future<void> _askVault() async {
    // Opened by itself, the vault brings the servers as they were, in front
    // too. Opened by the user later, it must not take them elsewhere.
    back.showsFront = active == null;
    await core.vault.open();
    if (core.vault.unlocked) return;
    back.showsFront = false;
    core.notes.show('Your server terminals open again once you unlock the vault.');
  }

  /// Connects the pinned servers once the vault is open and its hosts are
  /// read. They wait behind what is showing.
  void openWaitingPins() {
    if (_waitingPins.isEmpty || !core.vault.unlocked || core.library.hosts.isEmpty) return;
    final front = active, last = _last;
    final waiting = [..._waitingPins];
    _waitingPins.clear();
    for (final hostId in waiting) {
      // Hosts deleted since are dropped. One with no user name is not asked for now.
      final host = core.library.host(hostId);
      if (host != null && !host.isFtp && _hasUser(host)) _host(host)?.setPinned(true);
    }
    _sortPinned();
    active = front;
    _last = last;
    savePinned();
    notifyListeners();
  }
}

// ---------------------------------------------------------------- questions

class PromptRequest {
  const PromptRequest(this.id, this.title, this.kind);
  final int id;
  final String title;
  final api.PromptKindDto kind;
}

/// Questions the core waits on: a password, a new host key. One at a time.
class Prompts extends ChangeNotifier {
  final List<PromptRequest> _waiting = [];

  PromptRequest? get current => _waiting.isEmpty ? null : _waiting.first;

  void add(PromptRequest request) {
    _waiting.add(request);
    notifyListeners();
  }

  void answer(PromptRequest request, api.PromptReply reply) {
    api.answerPrompt(id: request.id, reply: reply);
    _waiting.remove(request);
    notifyListeners();
  }
}

// ---------------------------------------------------------------- terminal colors

/// The colors terminals use now. Rows come from the core already colored,
/// so a change here means every drawn row is old: [epoch] says so.
class TermLook extends ChangeNotifier {
  term.TermTheme? theme;
  int epoch = 0;
  String _key = '';

  void use(AppTheme app, SettingsModel settings) {
    final look = app.look;
    // A look on trial is not in the settings, so its colors are handed
    // over. A look that is kept is found there by its name.
    final trying = look != null && identical(look, settings.trial);
    final own = look == null ? '' : jsonEncode(look['terminal']);
    final key = '${app.name}|${app.dark}|${settings['terminalMatchesTheme']}|${settings['terminalTheme']}|$trying|$own';
    if (key == _key && theme != null) return;
    _key = key;
    term.TermTheme? tried;
    if (trying) {
      try {
        tried = looks_api.lookTry(look: jsonEncode(look));
      } on Object {
        // A look that can't be read leaves the terminal as it is saved.
      }
    }
    theme = tried ?? term.termUseAppTheme(appTheme: app.name, appIsDark: app.dark);
    epoch++;
    notifyListeners();
  }
}

// ---------------------------------------------------------------- short notes

class Note {
  Note(this.text, this.bad) : id = _next++;
  static int _next = 0;
  final int id;
  final String text;
  final bool bad;
}

/// Short messages that show for a moment at the bottom of the window.
class Notes extends ChangeNotifier {
  final List<Note> showing = [];

  void show(String text, {bool bad = false}) {
    final note = Note(text, bad);
    showing.add(note);
    notifyListeners();
    Timer(Duration(seconds: bad ? 6 : 3), () {
      showing.remove(note);
      notifyListeners();
    });
  }
}
