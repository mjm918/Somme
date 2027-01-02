import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/looks.dart' as rs;
import '../../theme/app_themes.dart';
import '../../theme/dress.dart';
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/filled_icons.dart';
import '../../widgets/pressable.dart';
import '../../widgets/stickers.dart';
import '../../widgets/surfaces.dart';
import '../settings/ai_settings.dart' show aiModel;
import 'sticker_tray.dart';

/// Looks: the app's colors, glass, corners, text sizes, side panel, icons,
/// background and stickers as one small file. A look is changed by chatting
/// with the LLM, which gets the look file, the names of the stickers and
/// pictures there are, and the user's words, and nothing else. Stickers can
/// also be put on by hand. A changed look is on trial
/// first: it shows everywhere, with a bar to keep it or go back.

const double lookChatWidth = 300;

/// Whether the look chat shows, at the right of the window.
final lookChatOpen = ValueNotifier<bool>(false);

/// Whether that panel shows the stickers, in place of the chat.
final lookStickers = ValueNotifier<bool>(false);

/// Opens the look chat.
void openLookChat() {
  lookChat.start();
  lookChatOpen.value = true;
}

/// The keys that bring Somme Dark back, as a label says them.
String get resetLookKeys => os.isMac ? '⌥⌘0' : 'Ctrl+Alt+0';

/// Somme Dark again, by its keys, from anywhere in the app: the way out
/// of a look gone wrong. For `HardwareKeyboard.addHandler`.
bool resetLookKey(KeyEvent event) {
  if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.digit0) return false;
  final keys = HardwareKeyboard.instance;
  final held = os.isMac
      ? keys.isMetaPressed && keys.isAltPressed && !keys.isControlPressed && !keys.isShiftPressed
      : keys.isControlPressed && keys.isAltPressed && !keys.isMetaPressed && !keys.isShiftPressed;
  if (!held) return false;
  try {
    resetLook();
  } on Object {
    // The app is still starting: there is no look to put back yet.
  }
  return true;
}

DateTime? _resetAt;

/// Somme Dark again, and a word that says so.
void resetLook() {
  // The menu and the keys may both hear one press.
  final now = DateTime.now();
  if (_resetAt != null && now.difference(_resetAt!) < const Duration(milliseconds: 600)) return;
  _resetAt = now;
  core.settings.resetLook();
  core.notes.show('The look is Somme Dark again.');
}

/// The look that shows now as a look file, with the text sizes and the
/// font in use: what the chat changes. This is all the model is given.
Map<String, dynamic> lookNow() {
  final s = core.settings;
  final theme = s.theme(WidgetsBinding.instance.platformDispatcher.platformBrightness);
  final look = {...theme.toLook()}..remove('from');
  final term = core.look.theme;
  if (term != null) {
    String hex(int color) => '#${(color & 0xffffff).toRadixString(16).padLeft(6, '0')}';
    // What terminals show now, which is not the look's own when the user
    // picked other terminal colors.
    look['terminal'] = {
      'text': hex(term.foreground),
      'background': hex(term.background),
      'cursor': hex(term.cursor),
      'selection': hex(term.selection),
      'ansi': [for (final color in term.ansi) hex(color)],
    };
  }
  look['textSize'] = s.uiFontSize;
  look['terminalTextSize'] = s.fontSize;
  look['lineSpacing'] = s.lineHeight;
  look['font'] = s.savedFont;
  look['fontEverywhere'] = s.fontEverywhere;
  return look;
}

/// Changes the look by hand. It goes on trial, as a change by chat does.
void changeLook(void Function(Map<String, dynamic> look) change) {
  final s = core.settings;
  final now = lookNow();
  final look = jsonDecode(jsonEncode(now)) as Map<String, dynamic>;
  change(look);
  try {
    final made = jsonDecode(rs.lookTidy(look: jsonEncode(look))) as Map<String, dynamic>;
    // One of Somme's own themes is never written over: it gets a name of
    // its own. A look the user keeps stays the one it is.
    made['name'] = s.freeLookName(made['name'] as String, changing: now['name'] as String?);
    made['from'] = look['from'] ?? 'chat';
    s.tryLook(made);
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
  }
}

/// Changes the stickers by hand.
void changeStickers(void Function(List<StickerSpot> all) change) => changeLook((look) {
  final all = [...Dress.fromLook(look).stickers];
  change(all);
  look['stickers'] = [for (final spot in all) spot.toLook()];
});

/// Stickers one look may have.
const mostStickers = 24;

/// The stickers of a look the model [made] from the one that was there when
/// it was [asked]. What was done to them by hand while it was thinking, in
/// the look that shows [now], is not lost.
List<Map<String, dynamic>> stickersAfter({required Map<String, dynamic> asked, required Map<String, dynamic> now, required Map<String, dynamic> made}) {
  List<Map<String, dynamic>> all(Map<String, dynamic> look) => [for (final spot in Dress.fromLook(look).stickers) spot.toLook()];
  final before = all(asked), here = all(now), next = all(made);
  final old = {for (final spot in before) jsonEncode(spot)};
  // The model left the stickers alone: they are as they are now.
  if (jsonEncode(next) == jsonEncode(before)) return here;
  final there = {for (final spot in next) jsonEncode(spot)};
  return [
    ...next,
    for (final spot in here)
      if (!old.contains(jsonEncode(spot)) && !there.contains(jsonEncode(spot))) spot,
  ].take(mostStickers).toList();
}

/// Puts a sticker on the window, where it is seen at once. A few in a row
/// don't land on top of each other.
void addSticker(String name) {
  final count = Dress.fromLook(lookNow()).stickers.length;
  if (count >= mostStickers) {
    core.notes.show('A look can have $mostStickers stickers. Remove one first.', bad: true);
    return;
  }
  changeStickers((all) => all.add(StickerSpot(name: name, x: 38 + (count * 11) % 33, y: 42 + (count * 17) % 41)));
}

/// One thing said in the look chat, and what came back.
class LookSaid {
  LookSaid(this.said);
  final String said;
  bool waiting = true;
  String? reply;
  String? error;
  List<rs.LookChange> changes = const [];
  List<String> notes = const [];
}

/// The look chat. It lives as long as the app, so closing the panel loses
/// nothing.
class LookChat extends ChangeNotifier {
  final turns = <LookSaid>[];

  /// The model that answers. Null when no AI is set up.
  String? model;

  /// False until Somme has looked whether AI is set up.
  bool checked = false;
  bool _started = false;
  Timer? _soon;
  int _round = 0;

  bool get busy => turns.isNotEmpty && turns.last.waiting;

  /// Starts following the settings. Safe to call many times.
  void start() {
    if (_started) return;
    _started = true;
    core.settings.addListener(_later);
    aiModel.addListener(_later);
    unawaited(refresh());
  }

  void _later() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 400), refresh);
  }

  Future<void> refresh() async {
    String? found;
    try {
      found = await rs.lookModel();
    } on Object {
      found = null;
    }
    if (found == model && checked) return;
    model = found;
    checked = true;
    notifyListeners();
  }

  /// Asks for a change. What comes back goes on trial.
  Future<void> send(String text) async {
    text = text.trim();
    if (text.isEmpty || busy) return;
    final before = [
      for (final turn in turns)
        if (turn.reply != null) rs.LookTurn(said: turn.said, reply: turn.reply!),
    ];
    final turn = LookSaid(text);
    turns.add(turn);
    notifyListeners();
    final round = ++_round;
    final s = core.settings;
    try {
      final now = lookNow();
      final reply = await rs.lookChat(now: jsonEncode(now), said: text, before: before, stickers: stickerNames.toList(), own: ownPictures.names);
      if (round != _round) return;
      turn.reply = reply.say;
      turn.changes = reply.changes;
      turn.notes = [...reply.notes];
      final made = reply.look;
      if (made != null) {
        final look = jsonDecode(made) as Map<String, dynamic>;
        // A look keeps its name while it is changed. One of Somme's own
        // themes, or another look, is never written over.
        look['name'] = s.freeLookName(look['name'] as String, changing: now['name'] as String?);
        final font = look['font'];
        if (font is String && font != now['font'] && !s.hasFont(font)) {
          look['font'] = now['font'];
          turn.notes.add("This computer doesn't have the font $font, so the font stays as it is.");
        }
        look['stickers'] = stickersAfter(asked: now, now: lookNow(), made: look);
        s.tryLook(look);
      }
    } on Object catch (e) {
      if (round != _round) return;
      turn.error = sayError(e);
    }
    turn.waiting = false;
    notifyListeners();
  }

  /// Stops waiting for an answer.
  void stop() {
    if (!busy) return;
    _round++;
    turns.last
      ..waiting = false
      ..error = 'Stopped.';
    notifyListeners();
  }

  /// Asks the last thing again, after it failed.
  void again() {
    if (busy || turns.isEmpty || turns.last.error == null) return;
    send(turns.removeLast().said);
  }

  /// Forgets what was said. A look on trial stays on trial.
  void clear() {
    if (busy) _round++;
    turns.clear();
    notifyListeners();
  }
}

final lookChat = LookChat();

// ---------------------------------------------------------------- files

/// Picks a look file and puts the look on trial, as a change by chat is:
/// someone else made it, so there is always a way back on the window.
Future<void> loadLookFile() async {
  final ext = rs.lookFileExt();
  final file = await picker.openFile(
    acceptedTypeGroups: [
      picker.XTypeGroup(label: 'Somme looks', extensions: [ext, 'json']),
    ],
    confirmButtonText: 'Load',
  );
  if (file == null) return;
  try {
    if (await file.length() > 256 * 1024) throw 'This file is too big to be a look.';
    final read = rs.lookRead(text: await file.readAsString());
    final look = jsonDecode(read.look) as Map<String, dynamic>;
    final s = core.settings;
    look['name'] = s.freeLookName(look['name'] as String);
    s.tryLook({
      for (final field in look.entries)
        if (!SettingsModel.lookExtras.contains(field.key)) field.key: field.value,
    });
    core.notes.show(['This is the look ${look['name']}. Keep it, or go back.', ...read.notes].join(' '));
  } on Object catch (e) {
    core.notes.show(e is String ? e : sayError(e), bad: true);
  }
}

/// Writes a look the user keeps to a file, to share it.
Future<void> saveLookFile(Map<String, dynamic> look) async {
  final name = '${look['name']}'.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
  final where = await picker.getSaveLocation(suggestedName: '${name.isEmpty ? 'look' : name}.${rs.lookFileExt()}', confirmButtonText: 'Save');
  if (where == null) return;
  try {
    await File(where.path).writeAsString(rs.lookFile(look: jsonEncode(look)));
    final own = Dress.fromLook(look);
    final pictures =
        own.ground.picture.isNotEmpty ||
        [...own.stickers.map((spot) => spot.name), ...own.sidebar.iconStickers.values].any((name) => !stickerNames.contains(name));
    core.notes.show('Saved the look ${look['name']} as a file.${pictures ? ' Your own pictures are not in it.' : ''}');
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
  }
}

// ---------------------------------------------------------------- the trial bar

/// Shows while a look is on trial, over everything: keep it or go back.
/// It sits above the app's pages and sheets, so it is always in reach.
class LookTrialBar extends StatelessWidget {
  const LookTrialBar({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: core.settings,
    builder: (context, _) {
      if (core.settings.trial == null) return const SizedBox.shrink();
      final t = context.tk;
      return Material(
        type: MaterialType.transparency,
        child: PopPanel(
          key: const ValueKey('look-trial-bar'),
          radius: 13,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 7, 7, 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Trying a new look', style: t.bodyStrong),
                const SizedBox(width: 14),
                WButton(
                  label: 'Go Back',
                  height: 28,
                  onTap: () {
                    // An answer on its way was asked about this look.
                    lookChat.stop();
                    core.settings.endTrial();
                  },
                ),
                const SizedBox(width: 6),
                WButton(label: 'Keep', primary: true, height: 28, onTap: core.settings.keepTrial),
              ],
            ),
          ),
        ),
      );
    },
  );
}

// ---------------------------------------------------------------- the chat

/// The look chat, as a panel at the right of the window.
class LookChatPanel extends StatefulWidget {
  const LookChatPanel({super.key});

  @override
  State<LookChatPanel> createState() => _LookChatPanelState();
}

class _LookChatPanelState extends State<LookChatPanel> {
  final _input = TextEditingController();
  final _focus = FocusNode(debugLabel: 'look chat');
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    lookChat.start();
    lookChat.addListener(_changed);
    lookStickers.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    lookChat.removeListener(_changed);
    lookStickers.removeListener(_changed);
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    // The newest answer is at the bottom.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _send([String? text]) {
    final said = (text ?? _input.text).trim();
    if (said.isEmpty || lookChat.busy) return;
    _input.clear();
    lookChat.send(said);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final chat = lookChat;
    final model = chat.model;
    return GlassPanel(
      radius: 12,
      child: SizedBox(
        key: const ValueKey('look-chat'),
        width: lookChatWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(13, 8, 6, 8),
              child: Row(
                children: [
                  FilledIcon(FilledShape.spark, size: 14, color: t.tx),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Look', style: t.title)),
                  WIconButton(icon: LucideIcons300.x, label: 'Close', size: 26, iconSize: 14, onTap: () => lookChatOpen.value = false),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 9),
              child: ValueListenableBuilder(
                valueListenable: lookStickers,
                builder: (context, stickers, _) =>
                    Segmented(items: const ['Ask AI', 'Stickers'], index: stickers ? 1 : 0, onChanged: (index) => lookStickers.value = index == 1),
              ),
            ),
            const Hairline(),
            if (lookStickers.value)
              const Expanded(child: StickerTray())
            else if (!chat.checked)
              const Expanded(child: SizedBox.shrink())
            else if (model == null)
              const Expanded(child: _NoModel())
            else ...[
              Expanded(
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                  children: [
                    if (chat.turns.isEmpty) const _Intro(),
                    for (final (index, turn) in chat.turns.indexed) ...[
                      if (index > 0) const SizedBox(height: 14),
                      _TurnView(turn: turn, last: index == chat.turns.length - 1),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final idea
                        in chat.turns.isEmpty
                            ? const ['Pink and cute', 'Warm and dark', 'Side panel at the bottom', 'Filled icons']
                            : const ['Lighter', 'More stickers', 'Another terminal color'])
                      WButton(label: idea, height: 26, onTap: chat.busy ? null : () => _send(idea)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: WField(
                        controller: _input,
                        focusNode: _focus,
                        hint: 'Say what to change',
                        radius: 10,
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                    const SizedBox(width: 6),
                    chat.busy
                        ? _RoundButton(icon: LucideIcons300.square, tip: 'Stop', filled: false, onTap: chat.stop)
                        : _RoundButton(icon: LucideIcons300.arrowUp, tip: 'Send', filled: true, onTap: _send),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 9),
                child: Text('$model gets this look, the names of stickers and your pictures, and your words. Nothing else.', style: t.caption),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The square button beside the box: send, or stop while it waits.
class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tip, required this.filled, required this.onTap});
  final IconData icon;
  final String tip;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 500),
      child: Pressable(
        radius: 10,
        label: tip,
        onTap: onTap,
        builder: (context, s) => Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: filled ? (s.hovered ? Color.alphaBlend(Colors.white.withValues(alpha: .1), t.accent) : t.accent) : (s.hovered ? t.f3 : t.f2),
            borderRadius: rounded(10),
          ),
          child: AppIcon(icon, size: filled ? 16 : 12, tint: !filled, color: filled ? t.onAccent : t.tx),
        ),
      ),
    );
  }
}

/// Shown before anything is said.
class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Say how Somme should look', style: t.bodyStrong),
        const SizedBox(height: 6),
        Text(
          'Colors, the terminal, icons, text size, where the side panel and the tabs are, the background and stickers can change. You see it at once, then keep it or go back.',
          style: t.small,
        ),
        const SizedBox(height: 8),
        Text('$resetLookKeys brings Somme Dark back at any time.', style: t.small),
      ],
    );
  }
}

/// Shown when no AI model is set up.
class _NoModel extends StatelessWidget {
  const _NoModel();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('No AI model is set up', style: t.bodyStrong),
          const SizedBox(height: 6),
          Text('Changing the look by chat needs one. Add a model in Settings, then come back here.', style: t.small),
          const SizedBox(height: 12),
          WButton(label: 'Open AI Settings', primary: true, height: 28, onTap: () => core.openSettings('AI')),
        ],
      ),
    );
  }
}

class _TurnView extends StatelessWidget {
  const _TurnView({required this.turn, required this.last});
  final LookSaid turn;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final reply = turn.reply;
    final error = turn.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 240),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(color: t.f3, borderRadius: rounded(12)),
            child: Text(turn.said, style: t.body),
          ),
        ),
        const SizedBox(height: 9),
        if (turn.waiting)
          Text('Asking ${lookChat.model ?? 'the model'}…', style: t.small)
        else if (error != null) ...[
          Text(error, style: t.small.copyWith(color: t.bad)),
          if (last && error != 'Stopped.') ...[const SizedBox(height: 8), WButton(label: 'Try Again', height: 26, onTap: lookChat.again)],
        ] else ...[
          if (reply != null) Text(reply, style: t.body),
          if (turn.changes.isNotEmpty) ...[
            const SizedBox(height: 9),
            WCard(
              radius: 10,
              child: Column(
                children: [
                  for (final (index, change) in turn.changes.indexed) ...[if (index > 0) const Hairline(), _ChangeRow(change)],
                ],
              ),
            ),
          ],
          for (final note in turn.notes) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: FilledIcon(FilledShape.warning, size: 12, color: t.t2),
                ),
                const SizedBox(width: 6),
                Expanded(child: Text(note, style: t.caption)),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

/// One thing a new look changed: what, and what it is now.
class _ChangeRow extends StatelessWidget {
  const _ChangeRow(this.change);
  final rs.LookChange change;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
      child: Row(
        children: [
          Text(change.what, style: t.small),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                for (final color in change.colors)
                  Container(
                    width: 13,
                    height: 13,
                    margin: const EdgeInsets.only(left: 4),
                    decoration: BoxDecoration(
                      color: Color(0xFF000000 | color),
                      borderRadius: rounded(4),
                      border: Border.all(color: t.line2, width: .5),
                    ),
                  ),
                if (change.now.isNotEmpty) ...[
                  if (change.colors.isNotEmpty) const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      change.now,
                      style: t.small.copyWith(color: t.tx),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- settings

/// The looks the user keeps, as rows in Settings: where each came from,
/// with a menu to share it as a file or delete it. They are picked like
/// any theme, in the rows of themes above.
class KeptLooks extends StatelessWidget {
  const KeptLooks({super.key, required this.onDelete});

  /// Asks first, then deletes.
  final void Function(Map<String, dynamic> look) onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final s = core.settings;
    final looks = s.looks;
    if (looks.isEmpty) return const SizedBox.shrink();
    final inUse = {s.text('darkTheme', defaultDark), s.text('lightTheme', defaultLight)};
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 24,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Your looks', style: t.body.copyWith(height: 1.25)),
            ),
          ),
          const SizedBox(height: 5),
          for (final look in looks)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  _Dots(AppTheme.fromLook(look)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${look['name']}', style: t.body.copyWith(height: 1.25), overflow: TextOverflow.ellipsis),
                        Text(
                          [
                            look['from'] == 'file' ? 'Loaded from a file' : 'Made by chat',
                            look['dark'] != false ? 'Dark' : 'Light',
                            if (inUse.contains(look['name'])) 'In use',
                          ].join(' · '),
                          style: t.caption,
                        ),
                      ],
                    ),
                  ),
                  WButton(label: 'Save as File', height: 26, onTap: () => saveLookFile(look)),
                  const SizedBox(width: 6),
                  WButton(label: 'Delete', height: 26, onTap: () => onDelete(look)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A look at a glance: its window, its text and its accent.
class _Dots extends StatelessWidget {
  const _Dots(this.theme);
  final AppTheme theme;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      width: 44,
      height: 30,
      padding: const EdgeInsets.fromLTRB(7, 0, 7, 0),
      decoration: BoxDecoration(
        color: theme.background,
        borderRadius: rounded(7),
        border: Border.all(color: t.line2, width: .5),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 3,
            decoration: BoxDecoration(color: theme.foreground, borderRadius: rounded(2)),
          ),
          const SizedBox(height: 4),
          Container(
            width: 14,
            height: 3,
            decoration: BoxDecoration(color: theme.primary, borderRadius: rounded(2)),
          ),
        ],
      ),
    );
  }
}
