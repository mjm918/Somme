import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../platform/open_with.dart';
import '../../platform/platform_info.dart' as os;
import '../../shell/app_shell.dart';
import '../../src/rust/api/app.dart' as api;
import '../../src/rust/api/data.dart' as data;
import '../../src/rust/api/terminal.dart' as rs;
import '../../theme/app_themes.dart';
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../looks/looks.dart';
import '../github/github_widgets.dart' show Busy, GhAvatar;
import '../library/common.dart';
import '../update/update.dart' show updates;
import '../voice/voice.dart';
import 'agents_settings.dart';
import 'ai_settings.dart';
import 'credits_settings.dart';
import 'parts.dart';

/// The settings page shown: 0 is General, 1 is AI. Anything may set it, to
/// lead the user to a page.
final settingsTab = ValueNotifier<int>(0);

/// True while GitHub's sign-in page is open in the browser. Kept here and
/// not in the page, so the wait still shows after a look at another page.
final signingIn = ValueNotifier<bool>(false);

/// True while "Sync Now" runs.
final _syncing = ValueNotifier<bool>(false);

/// Opens GitHub in the browser and waits for the sign-in to finish.
Future<void> signInWithGithub() async {
  // A test never opens the browser.
  if (signingIn.value || core.testing) return;
  signingIn.value = true;
  try {
    final account = await data.signInWithGithub();
    core.account.value = account;
    core.notes.show('Signed in as ${account.login ?? ''}');
  } on Object catch (e) {
    // Cancelled by the user: there is nothing to say.
    if (!(e is api.ApiError && e.kind == 'cancelled')) core.notes.show('Could not sign in: ${sayError(e)}', bad: true);
  }
  signingIn.value = false;
  try {
    core.sync.value = await data.syncStatus();
  } on Object {
    // The next sync says how it is.
  }
  // Joining an account that already has a vault locks this one until its
  // master password is entered.
  unawaited(core.vault.refresh());
}

/// The parts of the General page a caller can ask for by name, and the
/// other pages.
const _pageOf = {'AI': 1, 'Agents': 2, 'Credits': 3};

/// The other pages, for a search: their number, name, a few words on what
/// is there, and the words a search finds them by.
const _otherPages = [
  (1, 'AI', 'Your LLM, Jev, web search, tool servers, skills and memory.', 'llm model provider api key jev web search mcp tools automations skills memory'),
  (2, 'Agents', 'The MCP server for agents, schedules and the guard.', 'agents mcp server scripts guard rules strictness log schedules automations'),
  (3, 'Credits', 'The open source work Somme is built on.', 'open source licenses libraries fonts icons thanks'),
];

/// One row of the General page: the words a search finds it by, the
/// settings it changes, and the row itself.
class _Row {
  const _Row(this.words, this.keys, this.child);
  final String words;
  final List<String> keys;
  final Widget child;
}

/// Rows under one title. [whole] is a part that draws its own title and card.
class _Group {
  const _Group(this.title, this.rows, {this.note, this.whole, this.words = ''});
  final String title;
  final String? note;
  final List<_Row> rows;
  final Widget? whole;
  final String words;
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _search = TextEditingController();
  late final List<String> _termThemes = [for (final t in rs.termThemes()) t.name];

  /// Where each part of the General page is, to scroll to it.
  final Map<String, GlobalKey> _parts = {};

  @override
  void initState() {
    super.initState();
    core.settingsPart.addListener(_partAsked);
    // After this frame: it changes what other widgets listen to.
    WidgetsBinding.instance.addPostFrameCallback((_) => _partAsked());
  }

  @override
  void dispose() {
    core.settingsPart.removeListener(_partAsked);
    _search.dispose();
    super.dispose();
  }

  /// Something asked for one part of Settings, like Account: show it.
  void _partAsked() {
    final part = core.settingsPart.value;
    if (part == null || !mounted) return;
    core.settingsPart.value = null;
    _search.clear();
    settingsTab.value = _pageOf[part] ?? 0;
    if (!_pageOf.containsKey(part)) _scrollTo(part);
  }

  /// Scrolls the General page to a part, once the part is drawn.
  void _scrollTo(String part, [int tries = 0]) {
    final at = _parts[part]?.currentContext;
    if (at != null) {
      Scrollable.ensureVisible(at, duration: Motion.medium, curve: Motion.smooth);
      return;
    }
    if (tries > 3) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollTo(part, tries + 1);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _signOut() async {
    final yes = await confirm(
      context,
      title: 'Sign out?',
      text: 'Sync stops on this device. Your data stays here and in the cloud.',
      action: 'Sign Out',
      danger: false,
    );
    if (!yes) return;
    try {
      core.account.value = await data.signOut();
      core.sync.value = await data.syncStatus();
    } on Object catch (e) {
      core.notes.show('Could not sign out: ${sayError(e)}', bad: true);
    }
  }

  Future<void> _syncNow() async {
    if (_syncing.value) return;
    _syncing.value = true;
    // Until a page of saved things opened, the sign-in was only read from
    // the saved profile and sync is not running yet.
    if (core.sync.value?.enabled != true) await core.loadAccount();
    try {
      core.sync.value = await data.syncNow();
    } on Object catch (e) {
      core.notes.show('Sync failed: ${sayError(e)}', bad: true);
    }
    _syncing.value = false;
  }

  /// The parts of the General page, each with its rows.
  List<_Group> _groups(BuildContext context) {
    final s = core.settings;
    void set(String name, Object? value) => s.set({name: value});
    // A row can be put back only while it is not what a new install has.
    VoidCallback? undo(List<String> names) => names.any(settingChanged) ? () => resetSettings(names) : null;
    _Row row(String title, {String? note, String words = '', List<String> keys = const [], required Widget control}) =>
        _Row('$title ${note ?? ''} $words', keys, SettingRow(title: title, note: note, control: control, onReset: undo(keys)));
    _Row toggle(String title, String name, {String? note, String words = ''}) => row(
      title,
      note: note,
      words: words,
      keys: [name],
      control: WSwitch(value: s.flag(name), label: title, onChanged: (v) => set(name, v)),
    );
    _Row themes(String title, {required bool dark}) {
      final name = dark ? 'darkTheme' : 'lightTheme';
      return _Row(
        '$title theme color ${[for (final theme in [...appThemes, ...s.lookThemes])
          if (theme.dark == dark) theme.name].join(' ')}',
        [name],
        _ThemeRow(
          title: title,
          dark: dark,
          picked: s.text(name, dark ? defaultDark : defaultLight),
          onPick: (theme) => chooseAppTheme(theme, dark: dark),
          onReset: undo([name]),
        ),
      );
    }

    const modes = ['dark', 'light', 'system'];
    const cursors = ['block', 'bar', 'underline'];
    const bells = ['visual', 'sound', 'off'];
    final matching = s.flag('terminalMatchesTheme');
    final account = core.account.value;
    final sync = core.sync.value;
    final signedIn = account?.signedIn ?? false;

    return [
      _Group('Look', [
        _Row(
          'Looks look chat AI file load share theme color design glass corners icons stickers background pattern side panel',
          const [],
          SettingRow(
            title: 'Looks',
            note: 'A look is a small file: colors, icons, the side panel, background and stickers. Make one by chat, or load one a friend made.',
            control: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                WButton(label: 'Load a File', height: 28, onTap: loadLookFile),
                const SizedBox(width: 6),
                WButton(label: 'New Look by Chat', primary: true, height: 28, onTap: openLookChat),
              ],
            ),
          ),
        ),
        row(
          'Appearance',
          note: 'Each mode keeps its own theme.',
          words: 'mode dark light system',
          keys: ['appearance'],
          control: SizedBox(
            width: 210,
            child: Segmented(
              items: const ['Dark', 'Light', 'System'],
              index: modes.indexOf(s.appearance).clamp(0, 2),
              onChanged: (i) => set('appearance', modes[i]),
            ),
          ),
        ),
        themes('Dark theme', dark: true),
        themes('Light theme', dark: false),
        if (s.looks.isNotEmpty)
          _Row(
            'Your looks kept share file delete ${[for (final look in s.looks) look['name']].join(' ')}',
            const [],
            KeptLooks(
              onDelete: (look) async {
                final yes = await confirm(
                  context,
                  title: 'Delete the look ${look['name']}?',
                  text: 'It goes from all your computers. A mode that uses it goes back to Somme’s own theme.',
                  action: 'Delete',
                );
                if (yes) s.deleteLook('${look['name']}');
              },
            ),
          ),
        row(
          'App text size',
          note: 'Menus, lists and forms. Terminals use their own size below.',
          words: 'font',
          keys: ['uiFontSize'],
          control: NumberField(value: s.uiFontSize, min: 12, max: 24, onChanged: (v) => set('uiFontSize', v)),
        ),
        row(
          'Motion',
          note: Motion.systemReduce && s.text('motion', 'full') != 'off'
              ? 'Reduce motion is on in System Settings, so things only fade.'
              : 'How screens, panels and menus move when they change.',
          words: 'animation reduce motion speed fast slow transition fade off',
          keys: ['motion'],
          control: SizedBox(
            width: 150,
            child: WSelect<String>(
              value: s.text('motion', 'full'),
              height: 28,
              choices: const [
                Choice('full', 'Full'),
                Choice('quick', 'Quick'),
                Choice('fades', 'Fades only'),
                Choice('off', 'Off'),
              ],
              onChanged: (v) => set('motion', v),
            ),
          ),
        ),
      ]),
      _Group('Terminal', [
        row(
          'Font',
          note: fontMissingNote ?? 'Only fixed-width fonts are listed.',
          words: 'family mono',
          keys: ['fontFamily'],
          control: const SizedBox(width: 210, child: FontPick()),
        ),
        toggle('Use this font for the whole app', 'fontEverywhere', note: 'When off, only terminals and code use this font.'),
        row(
          'Text size',
          words: 'terminal font size',
          keys: ['fontSize'],
          control: NumberField(value: s.fontSize, min: 8, max: 32, onChanged: (v) => set('fontSize', v)),
        ),
        row(
          'Line height',
          keys: ['lineHeight'],
          control: NumberField(value: s.lineHeight, min: .8, max: 3, step: .05, decimals: 2, width: 46, onChanged: (v) => set('lineHeight', v)),
        ),
        row(
          'Cursor',
          words: 'shape block bar underline',
          keys: ['cursorShape'],
          control: SizedBox(
            width: 210,
            child: Segmented(
              items: const ['Block', 'Bar', 'Line'],
              index: cursors.indexOf(s.text('cursorShape', 'block')).clamp(0, 2),
              onChanged: (i) => set('cursorShape', cursors[i]),
            ),
          ),
        ),
        toggle('Blinking cursor', 'cursorBlink'),
        toggle(
          'Colors follow the app theme',
          'terminalMatchesTheme',
          note: 'Terminals use the colors of the app theme. Pick a scheme below to use other colors.',
          words: 'match',
        ),
        row(
          'Terminal colors',
          words: 'theme color scheme ansi',
          // Putting it back also lets the colors follow the app again.
          keys: ['terminalTheme', 'terminalMatchesTheme'],
          control: SizedBox(
            width: 210,
            child: WSelect<String>(
              // While they follow the app, this shows the scheme in use now.
              value: matching ? (core.look.theme?.name ?? '') : s.text('terminalTheme'),
              height: 28,
              hint: 'Same as the app theme',
              // A look the user keeps brings its own scheme, under its name.
              choices: [
                for (final name in _termThemes) Choice(name, name),
                if (core.look.theme?.name case final String own when matching && !_termThemes.contains(own)) Choice(own, own),
              ],
              onChanged: chooseTermTheme,
            ),
          ),
        ),
        toggle('Command blocks', 'commandBlocks', note: 'Each command and what it printed is one block. For terminals opened from now on.'),
        row(
          'Bell',
          note: 'What a terminal does when a program rings its bell.',
          words: 'flash sound',
          keys: ['bell'],
          control: SizedBox(
            width: 210,
            child: Segmented(
              items: const ['Flash', 'Sound', 'Off'],
              index: bells.indexOf(s.text('bell', 'visual')).clamp(0, 2),
              onChanged: (i) => set('bell', bells[i]),
            ),
          ),
        ),
        row(
          'History kept',
          note: 'How many lines you can scroll back. Applies to new terminals.',
          words: 'scrollback lines',
          keys: ['scrollbackLines'],
          control: NumberField(
            value: s.number('scrollbackLines', 10000),
            min: 1000,
            max: 100000,
            step: 1000,
            width: 62,
            grouped: true,
            onChanged: (v) => set('scrollbackLines', v.round()),
          ),
        ),
      ]),
      _Group('Keyboard and mouse', [
        toggle('Copy when text is selected', 'copyOnSelect', note: 'Selected text goes to the clipboard right away.', words: 'copy on select'),
        toggle('Paste with a right click', 'pasteOnRightClick'),
        if (os.isMac)
          toggle(
            'Option is the Meta key',
            'optionAsMeta',
            note: 'For shortcuts like Option-B in the shell. Turn off to type letters like å with Option.',
            words: 'alt emacs tmux',
          ),
        toggle(
          'Programs on a server may set the clipboard',
          'remoteClipboardWrite',
          note: 'For copying from tmux or vim over SSH. A server can then replace what you copied.',
          words: 'copy',
        ),
      ]),
      _Group('After an update or a force quit', [
        toggle(
          'Bring terminals back',
          'resumeTerminals',
          note: Platform.isWindows
              ? 'Your tabs open again in the folders they were in. Servers are connected to again.'
              : 'Shells on this computer keep running and show again when Somme opens. Servers are connected to again. Quitting Somme still ends them.',
          words: 'resume restore sessions tabs crash reopen',
        ),
      ]),
      _Group('Files', [
        toggle(
          'Open files again at the start',
          'reopenFiles',
          note: 'The files you had open in tabs when you last quit, new ones not saved yet too.',
          words: 'reopen editor',
        ),
        toggle(
          'Double-click a file to edit it',
          'editOnDoubleClick',
          note: 'On the Files page. Off, a double click copies the file to the other side.',
          words: 'files sftp ftp transfer open',
        ),
        // The Mac app says by itself what it opens. Putting this one back
        // would make Somme ask again, so it has no way back.
        if (OpenWith.asks)
          _Row(
            'Show in Open With text files folders',
            const [],
            SettingRow(
              title: 'Show in Open With',
              note:
                  'Lists Somme under Open With for text files, and adds Open with Somme to folders. '
                  'Only for your user. Turning it off takes them out again.',
              control: WSwitch(value: s.flag('openWith'), label: 'Show in Open With', onChanged: (v) => set('openWith', v)),
            ),
          ),
      ]),
      const _Group('Voice typing', [], whole: VoiceSettings(), words: 'speech mic microphone model language talk dictate'),
      _Group('Safety', [
        row(
          'Lock when not used for',
          note: 'Locks your saved servers, keys and passwords when you have not used Somme for a while.',
          words: 'auto lock automatically master password vault',
          keys: ['autoLockMinutes'],
          control: SizedBox(
            width: 150,
            child: WSelect<int>(
              value: (s['autoLockMinutes'] as num?)?.toInt() ?? 0,
              height: 28,
              choices: const [
                Choice(0, 'Never'),
                Choice(1, '1 minute'),
                Choice(5, '5 minutes'),
                Choice(15, '15 minutes'),
                Choice(30, '30 minutes'),
                Choice(60, '1 hour'),
              ],
              onChanged: (v) => set('autoLockMinutes', v),
            ),
          ),
        ),
        row(
          'Lock now',
          note: 'Shortcut: ${os.appShortcutLabel('L', shift: true)}',
          words: 'vault master password',
          control: SetButton('Lock', icon: LucideIcons300.lock, onTap: core.vault.unlocked ? lockVault : null),
        ),
        toggle('Ask before closing a tab that is still running', 'confirmCloseTab'),
        toggle('Remember the commands you type', 'keepHistory', note: 'To find them again and reuse them.', words: 'history'),
        toggle('Save what terminals print', 'logSessions', note: 'Each session is kept as a file you can play back.', words: 'record session logs'),
      ]),
      _Group(
        'Account',
        note:
            'Sign in with GitHub to keep hosts, keys, snippets and themes in sync across your devices. '
            'Passwords and keys are encrypted with your master password before they leave this device.',
        [
          _Row(
            'sync sign in github cloud devices',
            const [],
            !signedIn
                ? (signingIn.value
                      ? const _SigningIn()
                      : SettingRow(
                          title: 'Not signed in',
                          control: SetButton('Sign in with GitHub', primary: true, onTap: signInWithGithub),
                        ))
                : _SignedIn(account: account!, sync: sync, syncing: (sync?.syncing ?? false) || _syncing.value, onSync: _syncNow, onSignOut: _signOut),
          ),
        ],
      ),
      _Group('About', [
        _Row('Somme version updates check now', const [], const _VersionRow()),
        toggle(
          'Check for updates',
          'checkUpdates',
          note: os.isMac ? 'Asks GitHub for a new version every few hours.' : 'Asks GitHub for a new version every few hours, and shows where to get it.',
        ),
        // Only a Mac can put a new app in place by itself so far.
        if (os.isMac)
          toggle(
            'Install updates by themselves',
            'autoUpdate',
            note: 'Downloads a new version as soon as it is out, and puts it in place when you quit Somme.',
          ),
        row(
          'Where Somme keeps its files',
          note: core.info.dataDir,
          words: 'data folder',
          control: WButton(label: 'Show', height: 28, onTap: () => launchUrl(Uri.file(core.info.dataDir))),
        ),
      ]),
    ];
  }

  /// The General page, or what of it a search found.
  Widget _general(BuildContext context, List<String> words) {
    final t = context.tk;
    final searching = words.isNotEmpty;
    bool fits(String text) {
      final low = text.toLowerCase();
      return words.every(low.contains);
    }

    final parts = <Widget>[];
    for (final group in _groups(context)) {
      final key = _parts.putIfAbsent(group.title, GlobalKey.new);
      final whole = group.whole;
      if (whole != null) {
        if (!searching || fits('${group.title} ${group.words}')) parts.add(KeyedSubtree(key: key, child: whole.rise(parts.length)));
        continue;
      }
      // A search that names the part shows all of it.
      final rows = !searching || fits(group.title)
          ? group.rows
          : [
              for (final row in group.rows)
                if (fits(row.words)) row,
            ];
      if (rows.isEmpty) continue;
      final changed = {for (final row in rows) ...row.keys.where(settingChanged)};
      parts.add(
        Column(
          key: key,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _GroupHead(group.title, first: parts.isEmpty, note: group.note, onReset: changed.isEmpty ? null : () => resetSettings(changed)),
            RowCard(children: [for (final row in rows) row.child]).rise(parts.length),
          ],
        ),
      );
    }
    if (searching) {
      // The other pages are not searched row by row: a match leads there.
      final pages = [
        for (final page in _otherPages)
          if (fits('${page.$2} ${page.$3} ${page.$4}')) page,
      ];
      if (pages.isNotEmpty) {
        parts.add(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _GroupHead('More settings', first: parts.isEmpty),
              RowCard(
                children: [
                  for (final (tab, title, note, _) in pages)
                    SettingRow(
                      title: title,
                      note: note,
                      control: SetButton(
                        'Open',
                        onTap: () {
                          _search.clear();
                          settingsTab.value = tab;
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      }
    }
    if (parts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 60),
        child: Center(child: Text('No settings match.', style: t.small)),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: parts);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([core.settings, core.account, core.sync, core.vault, core.look, settingsTab, signingIn, _syncing, _search]),
      builder: (context, _) {
        final words = _search.text.toLowerCase().split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();
        final searching = words.isNotEmpty;
        // A search looks through every page, so the tabs step aside.
        final tab = searching ? 0 : settingsTab.value;

        // As System Settings has it: a list of the parts beside the rail,
        // with the search at its top, and the part's name in the toolbar.
        final list = ListenableBuilder(
          listenable: sideList,
          builder: (context, _) => AnimatedSize(
            duration: Motion.medium,
            curve: Motion.smooth,
            alignment: Alignment.centerLeft,
            child: !sideList.value
                ? const SizedBox(height: double.infinity)
                : SizedBox(
                    width: _listWidth,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 6, 16, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          WField(
                            controller: _search,
                            hint: 'Search',
                            height: 28,
                            radius: 8,
                            padding: const EdgeInsets.only(left: 9, right: 4),
                            leading: AppIcon(LucideIcons300.search, size: 14, color: t.t2),
                            trailing: [if (searching) WIconButton(icon: LucideIcons300.x, label: 'Clear', size: 22, iconSize: 12, onTap: _search.clear)],
                          ),
                          const SizedBox(height: 10),
                          for (final (i, (icon, label, hint)) in _sections.indexed)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: NavRow(
                                icon: icon,
                                label: label,
                                hint: hint,
                                selected: !searching && i == tab,
                                onTap: () {
                                  _search.clear();
                                  settingsTab.value = i;
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
        );

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            list,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PageHeader(title: searching ? 'Search Results' : _sections[tab].$2, listTitle: 'Settings', listWidth: _listWidth),
                  Expanded(
                    child: ListView(
                      // Each page starts at its top.
                      key: ValueKey(searching ? -1 : tab),
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 24),
                      children: [
                        // At the start, under the toolbar's name, as wide as reads well.
                        Align(
                          alignment: Alignment.topLeft,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 680),
                            child: tab == 1
                                ? const AiSettings()
                                : tab == 2
                                ? const AgentsSettings()
                                : tab == 3
                                ? const CreditsSettings()
                                : _general(context, words),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  static const _listWidth = 214.0;

  /// The parts of the settings, in the list beside the rail.
  static const _sections = [
    (LucideIcons300.slidersHorizontal, 'General', 'Look, terminals, sync and your account.'),
    (LucideIcons300.sparkles, 'AI', 'Models, keys, web search and tool servers.'),
    (LucideIcons300.bot, 'Agents', 'The coding agents, and the guard over what they run.'),
    (LucideIcons300.heart, 'Credits', 'The open source work Somme is built on.'),
  ];
}

/// The title over a part of the settings, a few words under it, and a
/// button that puts the whole part back to how a new install has it.
class _GroupHead extends StatelessWidget {
  const _GroupHead(this.title, {this.first = false, this.note, this.onReset});
  final String title;
  final bool first;
  final String? note;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      // The row is as tall as the button, so the title does not move when
      // the button comes and goes.
      padding: EdgeInsets.fromLTRB(8, first ? 0 : 17, 4, 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 22,
            child: Row(
              children: [
                Expanded(child: Text(title, style: t.captionStrong)),
                AnimatedOpacity(
                  opacity: onReset == null ? 0 : 1,
                  duration: Motion.fast,
                  curve: Motion.smooth,
                  child: IgnorePointer(
                    ignoring: onReset == null,
                    child: WIconButton(icon: LucideIcons300.undo2, label: 'Reset All', size: 22, iconSize: 13, onTap: onReset),
                  ),
                ),
              ],
            ),
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 3, right: 4, bottom: 4),
              child: Text(note!, style: t.caption.copyWith(height: 1.45)),
            ),
        ],
      ),
    );
  }
}

/// The account row while GitHub's page is open in the browser.
class _SigningIn extends StatelessWidget {
  const _SigningIn();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
        child: Row(
          children: [
            const Busy(),
            const SizedBox(width: 9),
            Expanded(child: Text('Waiting for GitHub in your browser…', style: t.body.copyWith(height: 1.25))),
            const SizedBox(width: 16),
            SetButton('Cancel', onTap: data.cancelSignIn),
          ],
        ),
      ),
    );
  }
}

/// The account row once signed in: who, how sync is going, and its buttons.
class _SignedIn extends StatelessWidget {
  const _SignedIn({required this.account, required this.sync, required this.syncing, required this.onSync, required this.onSignOut});
  final data.AccountDto account;
  final api.SyncStatusDto? sync;
  final bool syncing;
  final VoidCallback onSync, onSignOut;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final login = account.login ?? '';
    final last = sync?.lastSyncAt;
    final status = syncing ? 'Syncing…' : (last != null ? 'Last synced ${ago(last)}' : 'Not synced yet');
    final error = sync?.lastError;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              GhAvatar(account.avatarUrl, size: 32),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      account.name ?? login,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text('@$login · $status', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(height: 1.4)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (syncing) const Padding(padding: EdgeInsets.only(right: 9), child: Busy()),
              SetButton('Sync Now', icon: LucideIcons300.refreshCw, onTap: syncing ? null : onSync),
              const SizedBox(width: 8),
              SetButton('Sign Out', onTap: onSignOut),
            ],
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(error, style: t.caption.copyWith(height: 1.4, color: t.bad)),
            ),
        ],
      ),
    );
  }
}

class SettingRow extends StatelessWidget {
  const SettingRow({super.key, required this.title, required this.control, this.note, this.onReset});
  final String title;
  final String? note;
  final Widget control;

  /// Puts the setting back to what a new install has. The button for it
  /// shows only while this is set.
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: t.body.copyWith(height: 1.25)),
                  if (note != null && note!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(note!, style: t.caption.copyWith(height: 1.4)),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            ResetButton(onReset),
            control,
          ],
        ),
      ),
    );
  }
}

/// A small button that puts one setting back. It takes no room while there
/// is nothing to put back.
class ResetButton extends StatelessWidget {
  const ResetButton(this.onTap, {super.key});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: Motion.fast,
    curve: Motion.smooth,
    alignment: Alignment.centerRight,
    child: onTap == null
        ? const SizedBox(height: 24)
        : Padding(
            padding: const EdgeInsets.only(right: 6),
            child: WIconButton(icon: LucideIcons300.undo2, label: 'Reset to default', size: 24, iconSize: 13, onTap: onTap),
          ),
  );
}

/// A row of small previews, one for each theme.
class _ThemeRow extends StatelessWidget {
  const _ThemeRow({required this.title, required this.dark, required this.picked, required this.onPick, this.onReset});
  final String title;
  final bool dark;
  final String picked;
  final ValueChanged<String> onPick;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 7, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 24,
            child: Row(
              children: [
                Expanded(child: Text(title, style: t.body.copyWith(height: 1.25))),
                ResetButton(onReset),
              ],
            ),
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              // The looks the user keeps come after Somme's own themes.
              for (final theme in [...appThemes, ...core.settings.lookThemes])
                if (theme.dark == dark) _Swatch(theme: theme, picked: theme.name == picked, onTap: () => onPick(theme.name)),
            ],
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.theme, required this.picked, required this.onTap});
  final AppTheme theme;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget bar(double width, Color color) => Container(
      width: width,
      height: 3,
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(color: color, borderRadius: rounded(2)),
    );
    return Pressable(
      onTap: onTap,
      radius: 9,
      pressScale: .97,
      selected: picked,
      label: theme.name,
      builder: (context, s) => SizedBox(
        width: 92,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedContainer(
              duration: Motion.medium,
              curve: Motion.smooth,
              height: 56,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: rounded(10),
                border: Border.all(color: picked ? t.accentText : (s.hovered ? t.line2 : t.line), width: picked ? 1.5 : 1),
              ),
              child: ClipRRect(
                borderRadius: rounded(7),
                child: Row(
                  children: [
                    Container(
                      width: 24,
                      color: theme.surface,
                      padding: const EdgeInsets.fromLTRB(5, 8, 5, 0),
                      child: Column(children: [bar(14, theme.primary), bar(14, theme.muted.withValues(alpha: .5)), bar(14, theme.muted.withValues(alpha: .5))]),
                    ),
                    Expanded(
                      child: Container(
                        color: theme.background,
                        padding: const EdgeInsets.fromLTRB(7, 8, 7, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [bar(30, theme.foreground), bar(42, theme.green), bar(22, theme.muted), bar(36, theme.blue)],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              theme.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.caption.copyWith(color: picked ? t.tx : t.t2),
            ),
          ],
        ),
      ),
    );
  }
}

/// Somme's version, when GitHub was last asked for a newer one, and a way
/// to ask now.
class _VersionRow extends StatelessWidget {
  const _VersionRow();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) => SettingRow(
        title: 'Somme',
        note: ['Version ${core.info.version}.', ?updates.lastText(context)].join(' '),
        control: WButton(
          label: updates.checking ? 'Checking…' : 'Check Now',
          height: 28,
          onTap: updates.checking ? null : () => updates.checkNow(context),
        ),
      ),
    );
  }
}
