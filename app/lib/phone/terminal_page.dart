import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../features/notes/notes_model.dart' show newNote;
import '../features/terminal/follow_physics.dart';
import '../features/terminal/term_controller.dart';
import '../features/terminal/term_paint.dart';
import '../src/rust/api/terminal.dart' as rs;
import 'ask_sheet.dart';
import 'computers.dart';
import 'home.dart' show folderName;
import 'icons.dart';
import 'keys.dart';
import 'look.dart';
import 'notes_page.dart' show openNote;
import 'open_terms.dart';
import 'server_page.dart' show addressOf;
import 'snippets_page.dart' show openSnippet;
import 'system.dart';

/// One terminal, filling the phone. A swipe sideways goes to the one beside
/// it.
class TerminalPage extends StatefulWidget {
  const TerminalPage(this.term, {super.key, required this.place});
  final TermController term;
  final String place;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  late TermController _term = widget.term;
  int _way = 1;
  bool _typing = false;

  void _beside(int step, bool typing) {
    final all = openTerms.all, at = all.indexOf(_term) + step;
    if (!all.contains(_term) || at < 0 || at >= all.length) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _term = all[at];
      _way = step;
      _typing = typing;
    });
  }

  String get _place => _term == widget.term ? widget.place : computers.all.where((device) => device.id == _term.deviceId).firstOrNull?.name ?? _term.label;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 300),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    transitionBuilder: (child, animation) {
      final comes = child.key == ObjectKey(_term);
      return SlideTransition(
        position: Tween(begin: Offset((comes ? _way : -_way).toDouble(), 0), end: Offset.zero).animate(animation),
        child: child,
      );
    },
    child: _Terminal(_term, key: ObjectKey(_term), place: _place, typing: _typing, onBeside: _beside),
  );
}

class _Terminal extends StatefulWidget {
  const _Terminal(this.term, {super.key, required this.place, required this.typing, required this.onBeside});
  final TermController term;

  /// The keyboard was up in the terminal the user came from.
  final bool typing;

  /// To the terminal that many places further on.
  final void Function(int step, bool typing) onBeside;

  /// Where it runs, as people call it: `MacBook Pro`, `deploy@10.0.0.5`.
  final String place;

  @override
  State<_Terminal> createState() => _TerminalState();
}

class _TerminalState extends State<_Terminal> {
  final _scroll = ScrollController();
  final _screens = <int?, RenderTermScreen>{};
  final _box = TextEditingController();
  final _focus = FocusNode();
  final _blink = ValueNotifier<bool>(true);
  final _far = ValueNotifier<bool>(false);
  Timer? _blinker;
  TermPaintCache? _cache;
  int _cols = 0, _lines = 0;

  /// Ctrl was tapped and waits for a letter.
  bool _ctrl = false;

  /// Commands that ran before, the newest first, and where the arrow keys
  /// are among them.
  List<String> _past = const [];
  int _at = -1;
  String _typedBefore = '';

  TermController get term => widget.term;
  int get id => term.id;

  static const _barsUnderTop = 50.0, _side = 6.0, _pad = 10.0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_scrolled);
    _focus.addListener(_redraw);
    _box.addListener(_redraw);
    term.addListener(_changed);
    _blinker = Timer.periodic(const Duration(milliseconds: 560), (_) => _blink.value = !_blink.value);
    unawaited(_readPast());
    _changed();
    if (widget.typing) _focus.requestFocus();
    unawaited(askModel().then((model) => _model = model));
  }

  @override
  void dispose() {
    term.removeListener(_changed);
    _blinker?.cancel();
    _soon?.cancel();
    _scroll.dispose();
    _box.dispose();
    _liveText.dispose();
    _focus.dispose();
    _blink.dispose();
    _far.dispose();
    _cache?.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  bool _wasLive = false;

  /// The way to the server is gone, and it was not back within a moment.
  bool _lookingFor = false;
  Timer? _soon;

  /// The keyboard was up when the way went, so it comes back with it.
  bool _wasTyping = false;

  void _follow() {
    final finding = term.finding;
    if (finding && _soon == null && !_lookingFor) {
      _soon = Timer(const Duration(milliseconds: 700), () {
        _soon = null;
        if (!mounted || !term.finding) return;
        _wasTyping = _focus.hasFocus;
        setState(() => _lookingFor = true);
      });
    } else if (!finding) {
      _soon?.cancel();
      _soon = null;
      if (!_lookingFor) return;
      _lookingFor = false;
      if (_wasTyping && term.frame?.status == rs.StatusKind.connected) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focus.requestFocus();
        });
      }
    }
  }

  void _changed() {
    if (!mounted) return;
    _follow();
    final live = term.frame?.altScreen ?? false;
    // A program that fills the screen takes each key as it is typed: what
    // was in the box was meant for the shell.
    if (live != _wasLive) {
      _wasLive = live;
      _box.clear();
    }
    setState(() {});
  }

  void _scrolled() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    _far.value = p.hasContentDimensions && p.maxScrollExtent - p.pixels > 240;
  }

  void _toEnd() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    if (MediaQuery.disableAnimationsOf(context) || p.maxScrollExtent - p.pixels < 4) return p.jumpTo(p.maxScrollExtent);
    // The end moves on while this slides there: what was just sent prints.
    unawaited(
      p.animateTo(p.maxScrollExtent, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic).then((_) {
        if (mounted && _scroll.hasClients && !p.isScrollingNotifier.value) p.jumpTo(p.maxScrollExtent);
      }),
    );
  }

  // ------------------------------------------------------------- past commands

  Future<void> _readPast() async {
    var file = const <rs.PastCommand>[];
    try {
      file = await rs.termFileHistory(id: id);
    } on Object {
      // The commands of this terminal are enough.
    }
    if (!mounted) return;
    final seen = <String>{};
    setState(() {
      _past = [
        for (final command in [...rs.termHistory(id: id).reversed, for (final past in file.reversed) past.command])
          if (command.trim().isNotEmpty && seen.add(command)) command,
      ];
    });
  }

  /// The rest of a past command that starts with what is typed.
  String get _ghost {
    final text = _box.text;
    if (text.trim().isEmpty || !_atPrompt || !_box.selection.isCollapsed || _box.selection.end != text.length) return '';
    for (final past in _past) {
      if (past.length > text.length && past.startsWith(text) && !past.contains('\n')) return past.substring(text.length);
    }
    return '';
  }

  void _put(String text) => _box.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  void _browse(int step) {
    if (_past.isEmpty) return;
    if (_at < 0) _typedBefore = _box.text;
    _at = (_at + step).clamp(-1, _past.length - 1);
    _put(_at < 0 ? _typedBefore : _past[_at]);
  }

  // ------------------------------------------------------------------- typing

  bool get _atPrompt => term.frame?.atPrompt ?? false;
  bool get _live => term.frame?.altScreen ?? false;

  void _send() {
    if (!_atPrompt && !term.busy) return;
    final text = _box.text;
    if (_atPrompt) {
      if (text.trim().isEmpty) return;
      unawaited(HapticFeedback.lightImpact());
      rs.termRun(id: id, text: text);
      _past = [text, ..._past.where((past) => past != text)];
      _at = -1;
    } else {
      unawaited(HapticFeedback.lightImpact());
      // Enter comes a moment later: a program that gets both at once takes
      // Enter for a part of what was pasted.
      if (text.isNotEmpty) rs.termPaste(id: id, text: text);
      Timer(Duration(milliseconds: text.isEmpty ? 0 : 60), () => _raw('enter'));
    }
    _box.clear();
    _toEnd();
  }

  bool _raw(String key, {bool ctrl = false, bool shift = false}) => rs.termKey(id: id, key: key, ctrl: ctrl, alt: false, shift: shift, meta: false);

  /// A key from the row over the box.
  void _key(TermKey key) {
    switch (key) {
      case TermKey.ctrl:
        setState(() => _ctrl = !_ctrl);
        return;
      case TermKey.keyboard:
        _focus.unfocus();
        return;
      case TermKey.pipe || TermKey.slash || TermKey.one || TermKey.two || TermKey.three:
        // At a prompt these go into the line being typed.
        if (_atPrompt) return _insert(key.text!);
        if (key == TermKey.pipe || key == TermKey.slash) {
          if (!_live) return _insert(key.text!);
        }
        rs.termText(id: id, text: key.text!);
        return;
      default:
    }
    if (_atPrompt && _promptKey(key)) return;
    _raw(key.name_!, ctrl: key == TermKey.ctrlC || _ctrl, shift: key == TermKey.shiftTab);
    if (_ctrl) setState(() => _ctrl = false);
  }

  /// What a key does while a command is typed: the line is still here, not
  /// in the shell. False when the shell should have it.
  bool _promptKey(TermKey key) {
    switch (key) {
      case TermKey.up:
        _browse(1);
      case TermKey.down:
        _browse(-1);
      case TermKey.left || TermKey.right:
        final at = _box.selection.end + (key == TermKey.left ? -1 : 1);
        if (key == TermKey.right && _ghost.isNotEmpty) {
          _put(_box.text + _ghost);
        } else {
          _box.selection = TextSelection.collapsed(offset: at.clamp(0, _box.text.length));
        }
      case TermKey.tab || TermKey.shiftTab:
        unawaited(_complete());
      case TermKey.escape || TermKey.ctrlC:
        if (_box.text.isEmpty) return false;
        _box.clear();
      default:
        return false;
    }
    return true;
  }

  void _insert(String text) {
    final at = _box.selection.isValid ? _box.selection : TextSelection.collapsed(offset: _box.text.length);
    _box.value = TextEditingValue(
      text: _box.text.replaceRange(at.start, at.end, text),
      selection: TextSelection.collapsed(offset: at.start + text.length),
    );
    if (!_focus.hasFocus) _focus.requestFocus();
  }

  /// Tab takes the grey rest of a past command, or fills in a name.
  Future<void> _complete() async {
    final ghost = _ghost;
    if (ghost.isNotEmpty) return _put(_box.text + ghost);
    final line = _box.text;
    final cursor = _box.selection.isValid ? _box.selection.end : line.length;
    final rs.CompletionDto? found;
    try {
      found = await rs.termComplete(id: id, line: line, cursor: cursor);
    } on Object {
      return;
    }
    // Something else was typed meanwhile.
    if (!mounted || found == null || found.choices.isEmpty || _box.text != line) return;
    final start = found.start, end = found.end;
    void fill(String text) => _box.value = TextEditingValue(
      text: line.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    if (found.choices.length == 1) return fill(found.choices.single.insert);
    if (found.common.length > end - start) fill(found.common);
    if (!mounted) return;
    final at = _boxKey.currentContext;
    if (at == null || !at.mounted) return;
    unawaited(
      showMenuOf(at, [
        for (final choice in found.choices.take(7)) MenuChoice(choice.label, choice.dir ? PhIcon.folder : PhIcon.terminal, () => fill(choice.insert)),
      ]),
    );
  }

  final _boxKey = GlobalKey(), _fieldKey = GlobalKey();

  // The keyboard tells of a backspace only when there is something to take
  // away, so there always is.
  static const _filler = '\u200b\u200b';
  static const _noText = TextEditingValue(
    text: _filler,
    selection: TextSelection.collapsed(offset: _filler.length),
  );
  final _liveText = TextEditingController.fromValue(_noText);

  void _liveChanged(String now) {
    // A word an input method still puts together is not typed yet.
    final composing = _liveText.value.composing;
    if (composing.isValid && !composing.isCollapsed) return;
    final typed = now.replaceAll('\u200b', '');
    if (typed.isNotEmpty) {
      _typedLive(typed);
    } else if (now.length < _filler.length) {
      _raw('backspace');
    }
    _liveText.value = _noText;
  }

  /// What the keyboard put in the box, while a program takes each key.
  void _typedLive(String text) {
    for (final char in text.characters) {
      if (_ctrl) {
        _raw(char.toLowerCase(), ctrl: true);
        setState(() => _ctrl = false);
      } else if (char == '\n') {
        _raw('enter');
      } else {
        rs.termText(id: id, text: char);
      }
    }
  }

  /// Ctrl and a letter, while a line is typed.
  void _typed(String text) {
    _at = -1;
    if (!_ctrl || text.isEmpty) return;
    final at = _box.selection.end;
    if (at < 1) return;
    final letter = text.substring(at - 1, at).toLowerCase();
    _box.value = TextEditingValue(
      text: text.replaceRange(at - 1, at, ''),
      selection: TextSelection.collapsed(offset: at - 1),
    );
    setState(() => _ctrl = false);
    if (_atPrompt && const {'c', 'u'}.contains(letter)) return _box.clear();
    if (_atPrompt && letter == 'l') return rs.termClear(id: id);
    _raw(letter, ctrl: true);
  }

  // ------------------------------------------------------------------ copying

  void _copy(String? text, String said) {
    if (text == null || text.trim().isEmpty) return core.notes.show('There is nothing to copy.');
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    unawaited(HapticFeedback.mediumImpact());
    core.notes.show(said);
  }

  void _copyAll() {
    final f = term.frame;
    if (f == null) return;
    f.showsBlocks && !f.altScreen ? rs.termSelectAllBlocks(id: id) : rs.termSelectAll(id: id, block: null);
    final text = rs.termSelectionText(id: id);
    rs.termSelectClear(id: id);
    _copy(text, 'Copied');
  }

  /// The model that answers questions. Null while AI is off.
  String? _model;

  Future<void> _askAi({rs.BlockInfo? about}) async {
    final got = await askAi(
      context,
      term: id,
      model: _model!,
      about: about == null
          ? null
          : (command: about.command, output: rs.termBlockText(id: id, block: about.id) ?? '', failed: about.phase == rs.BlockPhase.done && about.exit != 0),
    );
    if (got == null || !mounted) return;
    _put(got.script);
    got.run && _atPrompt ? _send() : _focus.requestFocus();
  }

  void _blockMenu(BuildContext at, rs.BlockInfo block) {
    unawaited(HapticFeedback.mediumImpact());
    unawaited(
      showMenuOf(at, title: block.startup ? null : block.command, [
        if (block.rows > 0) MenuChoice('Copy Output', PhIcon.copy, () => _copy(rs.termBlockText(id: id, block: block.id), 'Output copied')),
        if (!block.startup) ...[
          MenuChoice('Copy Command', PhIcon.terminal, () => _copy(block.command, 'Command copied')),
          if (_atPrompt) MenuChoice('Put in the Box', PhIcon.arrowElbowDownLeft, () => _put(block.command)),
          if (_model != null) MenuChoice('Ask AI About This', PhIcon.sparkle, () => unawaited(_askAi(about: block))),
          MenuChoice('Save as Snippet', PhIcon.codeBlock, () => openSnippet(context, null, script: block.command)),
          MenuChoice('Add to a Note', PhIcon.notePencil, () => _note(block)),
        ],
      ]),
    );
  }

  /// A new note about the server, with the command and what it printed.
  void _note(rs.BlockInfo block) {
    final said = rs.termBlockText(id: id, block: block.id)?.trimRight() ?? '';
    const most = 4000;
    final short = said.length > most ? '${said.substring(0, most)}\n…' : said;
    openNote(context, newNote(color: 'yellow', body: '```\n${block.command}\n```${short.isEmpty ? '' : '\n\n```\n$short\n```'}', hosts: [?term.hostId]));
  }

  void _more(BuildContext at) {
    final f = term.frame;
    unawaited(
      showMenuOf(at, [
        if (f?.sizedFor != null) MenuChoice('Fit to This Screen', PhIcon.deviceMobile, () => rs.termFitHere(id: id)),
        if (_model != null) MenuChoice('Ask AI for a Command', PhIcon.sparkle, () => unawaited(_askAi())),
        MenuChoice('Copy All', PhIcon.copy, _copyAll),
        MenuChoice('Bigger Text', PhIcon.plus, () => _resizeText(1)),
        MenuChoice('Smaller Text', PhIcon.minus, () => _resizeText(-1)),
        MenuChoice(term.joined ? 'Leave It on ${widget.place}' : 'Close Terminal', PhIcon.x, () => unawaited(_close())),
      ]),
    );
  }

  void _resizeText(double by) => setState(() => phoneChoices.textSize = phoneChoices.textSize + by);

  Future<void> _close() async {
    if (!await mayClose(context, term) || !mounted) return;
    Navigator.of(context).pop();
    openTerms.close(term);
  }

  // ------------------------------------------------------------------- layout

  TermMetrics _measure(double size) =>
      TermMetrics.measure(family: 'JetBrains Mono', fontSize: size, lineHeight: 1.45, dpr: MediaQuery.devicePixelRatioOf(context));

  TermMetrics? _whole;

  /// The letters to draw with. While another window leads, the terminal has
  /// that window's size, and all of it shows here in smaller letters.
  TermMetrics _drawn(rs.Frame? f, double width) {
    var m = _whole!;
    if (f != null && f.columns > _cols && (f.sizedFor != null)) {
      final part = width / (f.columns * m.cellW);
      m = _measure(math.max(3, (m.fontSize * part * 4).floorToDouble() / 4));
    }
    if (_cache?.metrics != m) {
      _cache?.dispose();
      _cache = TermPaintCache(m);
    }
    return m;
  }

  void _fit(double width, double height, TermMetrics m) {
    final cols = math.max(20, (width / m.cellW).floor()), lines = math.max(5, (height / m.cellH).floor());
    if (cols == _cols && lines == _lines) return;
    _cols = cols;
    _lines = lines;
    // Told after this frame: the answer draws the terminal anew.
    scheduleMicrotask(() => rs.termResize(id: id, columns: cols, lines: lines, cellWidth: m.cellW, cellHeight: m.cellH));
  }

  /// The size of letters as two fingers came down.
  double _sizeThen = 0;

  void _pinched(ScaleUpdateDetails pinch) {
    if (pinch.pointerCount < 2) return;
    // Half a point at a time: each size draws every letter anew.
    final size = (_sizeThen * pinch.scale * 2).round() / 2;
    if (size != phoneChoices.textSize) setState(() => phoneChoices.textSize = size);
  }

  /// Two fingers for the size of letters, one sideways for the terminal
  /// beside this one.
  Widget _gestures(Widget child) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    gestures: {
      _Pinch: GestureRecognizerFactoryWithHandlers<_Pinch>(
        _Pinch.new,
        (it) => it
          ..onStart = ((_) => _sizeThen = phoneChoices.textSize)
          ..onUpdate = _pinched,
      ),
      HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
        HorizontalDragGestureRecognizer.new,
        (it) => it.onEnd = (drag) {
          final speed = drag.primaryVelocity ?? 0;
          if (speed.abs() > 420) widget.onBeside(speed < 0 ? 1 : -1, _focus.hasFocus);
        },
      ),
    },
    child: child,
  );

  double _drag = 0;

  /// A finger moving over a program that fills the screen, like a wheel.
  void _dragged(double dy, Offset at, TermMetrics m) {
    final f = term.frame;
    if (f == null) return;
    _drag -= dy;
    final steps = (_drag / m.cellH).truncate();
    if (steps == 0) return;
    _drag -= steps * m.cellH;
    for (var i = 0; i < steps.abs().clamp(0, 12); i++) {
      if (f.mouseClicks) {
        rs.termMouse(
          id: id,
          kind: rs.MouseKind.press,
          button: steps < 0 ? rs.MouseButton.wheelUp : rs.MouseButton.wheelDown,
          ctrl: false,
          alt: false,
          shift: false,
          column: (at.dx / m.cellW).floor().clamp(0, f.columns - 1),
          line: (at.dy / m.cellH).floor().clamp(0, f.lines - 1),
        );
      } else if (f.altScroll) {
        _raw(steps < 0 ? 'up' : 'down');
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([core.look, phoneChoices]),
    builder: (context, _) {
      final l = Look.of(context);
      final theme = core.look.theme;
      final media = MediaQuery.of(context);
      final f = term.frame;
      if (theme == null) return const Ground(child: SizedBox.expand());
      final ground = Color(0xFF000000 | theme.background), ink = Color(0xFF000000 | theme.foreground);
      final keyboard = media.viewInsets.bottom;
      final whole = _measure(phoneChoices.textSize);
      if (_whole != whole) {
        _whole = whole;
        _cols = 0;
      }

      // The way there is gone, and what was on the screen still is.
      final finding = (f?.finding ?? false) && (term.blocks.isNotEmpty || f!.mainRows > 1);
      final connected = finding || f?.status == rs.StatusKind.connected;
      final over = !finding && f?.status == rs.StatusKind.closed;
      final typing = _focus.hasFocus;
      final keys = !connected
          ? null
          : typing
          ? TermKey.typing
          : term.busy
          ? TermKey.answering
          : null;
      final under = keyboard > 0 ? keyboard + 8 : math.max(media.padding.bottom - 8, 12.0);
      const boxHeight = 60.0, keysHeight = 52.0;
      final top = media.padding.top + _barsUnderTop;
      final bottom = under + boxHeight + (keys == null ? 0 : keysHeight) + 8;

      final width = media.size.width - 2 * (_side + _pad);
      // The keyboard coming up hides a part of the history and does not
      // squeeze the program. One that fills the screen has to fit, though.
      final still = math.max(media.viewPadding.bottom - 8, 12.0) + boxHeight + keysHeight + 8;
      final high = media.size.height - top - ((f?.altScreen ?? false) ? bottom : still);
      if (ModalRoute.of(context)?.isCurrent ?? true) _fit(width, high, whole);
      final m = _drawn(f, width);

      return Ground(
        color: ground,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (f != null && (connected || over))
              AnimatedOpacity(
                duration: const Duration(milliseconds: 240),
                opacity: _lookingFor ? .45 : 1,
                child: IgnorePointer(ignoring: f.altScreen && finding, child: _gestures(_body(f, m, l, ground, ink, theme, top, bottom))),
              )
            else
              _cover(f, l, ink),
            // What scrolls under the bar at the top fades out there.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: top + 6,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, .62, 1],
                      colors: [ground, ground.withValues(alpha: .86), ground.withValues(alpha: 0)],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: media.padding.top + 2,
              left: you ? 4 : 12,
              right: you ? 4 : 12,
              child: TopBar(
                title: _title(f),
                sub: _under(),
                end: Builder(
                  builder: (at) => RoundButton(PhIcon.dotsThree, label: 'More', onTap: () => _more(at)),
                ),
              ),
            ),
            if (f?.sizedFor != null && connected)
              Positioned(
                top: top,
                left: 12,
                right: 12,
                child: Center(
                  child: _SizedFor(f!.sizedFor!, onFit: () => rs.termFitHere(id: id)),
                ),
              ),
            Positioned(
              right: 12,
              bottom: bottom + 6,
              child: ValueListenableBuilder(
                valueListenable: _far,
                builder: (context, far, child) => IgnorePointer(
                  ignoring: !far || _live,
                  child: AnimatedOpacity(duration: const Duration(milliseconds: 180), opacity: far && !_live ? 1 : 0, child: child),
                ),
                child: RoundButton(PhIcon.caretDown, label: 'Go to the newest line', onTap: _toEnd, floats: true),
              ),
            ),
            if (connected)
              Positioned(
                left: 8,
                right: 8,
                bottom: under,
                child: AnimatedSwitcher(
                  duration: Duration(milliseconds: media.disableAnimations ? 0 : 240),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder: (now, before) => Stack(alignment: Alignment.bottomCenter, children: [...before, ?now]),
                  child: _lookingFor
                      ? _Finding(
                          place: term.label,
                          busy: f!.status == rs.StatusKind.connecting,
                          onOthers: () => Navigator.of(context).pop(),
                          onNow: () => openTerms.findNow(term),
                        )
                      : IgnorePointer(key: const ValueKey('box'), ignoring: finding, child: _input(f!, l, keys)),
                ),
              ),
            if (over)
              Positioned(
                left: 8,
                right: 8,
                bottom: under,
                child: _Ended(
                  why: f!.statusText,
                  onAgain: () => rs.termReconnect(id: id),
                  onClose: () => unawaited(_close()),
                  again: term.replay
                      ? null
                      : term.joined
                      ? 'Join Again'
                      : 'Connect Again',
                ),
              ),
          ],
        ),
      );
    },
  );

  /// Under a server's name stands who is signed in there, and under a folder
  /// the computer it is on.
  String _under() {
    final host = core.library.hosts.where((host) => host.id == term.hostId).firstOrNull;
    return host == null ? widget.place : addressOf(host);
  }

  String _title(rs.Frame? f) {
    if (term.hostId != null) return term.label;
    if (f == null) return term.label;
    return computers.nameOf(term.deviceId, term.joinedTab) ?? folderName(f.cwdShort ?? f.title);
  }

  Widget _screen(rs.Frame f, int? block, int rows, rs.TermTheme theme, Color ground) => TermScreen(
    term: term,
    block: block,
    rows: rows,
    columns: f.columns,
    cache: _cache!,
    scroll: _scroll,
    generation: f.generation,
    cursor: f.cursor,
    selection: null,
    selectionColor: Color(0xFF000000 | theme.selection),
    cursorColor: Color(0xFF000000 | theme.cursor),
    background: ground,
    focused: true,
    blink: _blink,
    screens: _screens,
  );

  Widget _body(rs.Frame f, TermMetrics m, Look l, Color ground, Color ink, rs.TermTheme theme, double top, double bottom) {
    if (f.altScreen) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _focus.requestFocus,
        onVerticalDragUpdate: (drag) => _dragged(drag.delta.dy, drag.localPosition - Offset(_side + _pad, top), m),
        child: Padding(
          padding: EdgeInsets.fromLTRB(_side + _pad, top, _side, bottom),
          child: ClipRect(
            child: OverflowBox(alignment: Alignment.topLeft, minHeight: 0, maxHeight: double.infinity, child: _screen(f, null, f.lines, theme, ground)),
          ),
        ),
      );
    }
    final blocks = term.blocks;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _focus.hasFocus ? _focus.unfocus() : _focus.requestFocus(),
      child: CustomScrollView(
        controller: _scroll,
        physics: const FollowPhysics(parent: AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics())),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(f.showsBlocks ? _side : _side + _pad, top + (f.sizedFor == null ? 0 : 50), _side, bottom),
            sliver: f.showsBlocks
                ? SliverList.separated(
                    itemCount: blocks.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, i) => _Block(
                      blocks[i],
                      key: ValueKey(blocks[i].id),
                      ink: ink,
                      size: m.fontSize,
                      since: term.started[blocks[i].id],
                      onLong: _blockMenu,
                      child: blocks[i].rows > 0 ? _screen(f, blocks[i].id, blocks[i].rows, theme, ground) : null,
                    ),
                  )
                : SliverToBoxAdapter(child: _screen(f, null, f.mainRows, theme, ground)),
          ),
        ],
      ),
    );
  }

  Widget _cover(rs.Frame? f, Look l, Color ink) {
    final failed = f != null && f.status == rs.StatusKind.failed && !f.finding;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            failed ? Ph(PhIcon.plugs, size: 44, color: ink.withValues(alpha: .6)) : const Spinner(size: 30),
            const SizedBox(height: 12),
            Text(
              failed
                  ? 'Not connected'
                  : f?.finding ?? false
                  ? 'Finding ${term.label} again'
                  : 'Connecting to ${widget.place}',
              textAlign: TextAlign.center,
              style: sys(20, ink, weight: FontWeight.w700, line: 26),
            ),
            if (failed || term.deviceId != null) ...[
              const SizedBox(height: 4),
              Text(
                failed ? _why(f.statusText) : 'Say yes there if it asks.',
                textAlign: TextAlign.center,
                style: sys(16, ink.withValues(alpha: .66), line: 21),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SolidButton(failed ? 'Close' : 'Cancel', round: true, height: 44, onTap: () => unawaited(_close())),
                if (failed) ...[const SizedBox(width: 8), SolidButton('Try Again', main: true, round: true, height: 44, onTap: () => rs.termReconnect(id: id))],
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Why it did not connect. A phone gives this one error when Somme may
  /// not use the network it is on, which nobody could guess from the words.
  static String _why(String? said) {
    if (said == null) return 'It did not answer.';
    if (!said.contains('No route to host')) return sentence(said);
    return 'Nothing answers at that address. If it is on your own network, turn on Local Network for Somme in the Settings app.';
  }

  /// What runs now, by the first word of its command.
  String _program(rs.Frame f) {
    final live = term.blocks.lastOrNull;
    final word = live?.command.trim().split(RegExp(r'\s+')).firstOrNull ?? '';
    if (!f.showsBlocks && !f.altScreen) return 'the shell';
    return word.isEmpty ? 'the program' : folderName(word);
  }

  Widget _input(rs.Frame f, Look l, List<TermKey>? keys) {
    final live = f.altScreen;
    final hint = live
        ? 'Keys go to ${_program(f)}'
        : f.waiting
        ? 'Starting the shell'
        : term.busy
        ? 'Type to ${_program(f)}'
        : 'Run a command';
    final style = mono(15, l.tx, line: 22);
    final ghost = _ghost;
    final padding = const EdgeInsets.fromLTRB(16, 11, 12, 11);
    return Glass(
      radius: 30,
      child: AnimatedSize(
        duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (keys != null) ...[KeyRow(keys, onKey: _key, held: _ctrl ? TermKey.ctrl : null), const SizedBox(height: 6)],
              Row(
                key: _boxKey,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      decoration: BoxDecoration(color: l.dark ? const Color(0x6B000000) : const Color(0x1C787880), borderRadius: BorderRadius.circular(22)),
                      child: Stack(
                        children: [
                          if (ghost.isNotEmpty)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: ExcludeSemantics(
                                  child: Padding(
                                    padding: padding,
                                    child: Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: _box.text,
                                            style: style.copyWith(color: const Color(0x00000000)),
                                          ),
                                          TextSpan(
                                            text: ghost,
                                            style: style.copyWith(color: l.t2),
                                          ),
                                        ],
                                      ),
                                      maxLines: 1,
                                      softWrap: false,
                                      overflow: TextOverflow.clip,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          // What a program takes is not kept here, so the
                          // field never empties for its own hint to show.
                          if (live)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: ExcludeSemantics(
                                  child: Padding(
                                    padding: padding,
                                    child: Text(
                                      hint,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: style.copyWith(color: l.t2),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          // One field for both, so the keyboard stays up when a
                          // program takes the screen and when it gives it back.
                          CupertinoTextField(
                            key: _fieldKey,
                            controller: live ? _liveText : _box,
                            focusNode: _focus,
                            decoration: const BoxDecoration(),
                            padding: padding,
                            style: live ? style.copyWith(color: const Color(0x00000000)) : style,
                            placeholder: hint,
                            placeholderStyle: style.copyWith(color: l.t2),
                            cursorColor: live ? const Color(0x00000000) : l.blue,
                            minLines: 1,
                            maxLines: ghost.isEmpty ? 5 : 1,
                            keyboardAppearance: l.dark ? Brightness.dark : Brightness.light,
                            textCapitalization: TextCapitalization.none,
                            autocorrect: false,
                            enableSuggestions: false,
                            smartDashesType: SmartDashesType.disabled,
                            smartQuotesType: SmartQuotesType.disabled,
                            textInputAction: TextInputAction.send,
                            onChanged: live ? _liveChanged : _typed,
                            // The keyboard stays for the next command.
                            onEditingComplete: () {},
                            onSubmitted: (_) => live ? _raw('enter') : _send(),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tap(
                    label: live
                        ? 'Enter'
                        : term.busy
                        ? 'Send'
                        : 'Run',
                    onTap: live
                        ? () => _raw('enter')
                        : term.busy || (_atPrompt && _box.text.trim().isNotEmpty)
                        ? _send
                        : null,
                    scale: .9,
                    child: Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: l.main, shape: BoxShape.circle),
                      child: Ph(live || (term.busy && _box.text.isEmpty) ? PhIcon.arrowElbowDownLeft : PhIcon.arrowUp, size: 21, color: l.onMain),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Two fingers are a pinch at once, before a scroll can have them.
class _Pinch extends ScaleGestureRecognizer {
  int _down = 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (++_down == 2) resolve(GestureDisposition.accepted);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _down = 0;
    super.didStopTrackingLastPointer(pointer);
  }
}

/// One command and what it printed.
class _Block extends StatelessWidget {
  const _Block(this.block, {super.key, required this.ink, required this.size, required this.since, required this.onLong, required this.child});
  final rs.BlockInfo block;
  final Color ink;
  final double size;
  final DateTime? since;
  final void Function(BuildContext at, rs.BlockInfo block) onLong;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final b = block;
    final done = b.phase == rs.BlockPhase.done;
    final failed = done && b.exit != 0;
    final meta = sys(13, ink.withValues(alpha: .64), line: 17).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return GestureDetector(
      onLongPress: () => onLong(context, b),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 0, 10),
        decoration: ShapeDecoration(
          color: ink.withValues(alpha: .065),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: ink.withValues(alpha: .1), width: .5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!b.startup)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text([?b.cwd, ?b.branch].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: meta),
                        ),
                        const SizedBox(width: 8),
                        if (done) ...[
                          if (failed) Text('Failed with ${b.exit} · ', style: meta.copyWith(color: l.red)),
                          Text(b.took, style: meta),
                        ] else ...[
                          const Spinner(size: 13),
                          const SizedBox(width: 7),
                          if (since != null) _Clock(since!, style: meta),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(b.command, style: mono(math.max(size + 1.5, 8), ink, weight: FontWeight.w600)),
                  ],
                ),
              ),
            if (child != null) ...[if (!b.startup) const SizedBox(height: 5), child!],
          ],
        ),
      ),
    );
  }
}

/// How long something runs already.
class _Clock extends StatefulWidget {
  const _Clock(this.since, {required this.style});
  final DateTime since;
  final TextStyle style;

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ran = DateTime.now().difference(widget.since);
    String two(int n) => n.toString().padLeft(2, '0');
    final text = ran.inHours > 0 ? '${ran.inHours}:${two(ran.inMinutes % 60)}:${two(ran.inSeconds % 60)}' : '${ran.inMinutes}:${two(ran.inSeconds % 60)}';
    return Text(text, style: widget.style);
  }
}

/// Another window leads: the terminal has the size of that one.
class _SizedFor extends StatelessWidget {
  const _SizedFor(this.who, {required this.onFit});
  final String who;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Glass(
      radius: 22,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text('Sized for $who', maxLines: 1, overflow: TextOverflow.ellipsis, style: sys(15, l.tx, line: 20)),
            ),
            const SizedBox(width: 10),
            SolidButton('Fit Here', main: true, round: true, height: 36, size: 15, onTap: onFit),
          ],
        ),
      ),
    );
  }
}

/// The way to the server is gone. What runs there goes on.
class _Finding extends StatelessWidget {
  const _Finding({required this.place, required this.busy, required this.onOthers, required this.onNow});
  final String place;
  final bool busy;
  final VoidCallback onOthers, onNow;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Semantics(
      liveRegion: true,
      child: Glass(
        radius: 30,
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
                child: Row(
                  children: [
                    const Spinner(size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Finding $place again',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sys(17, l.tx, weight: FontWeight.w600, line: 22),
                          ),
                          Text('What runs there goes on. You lose nothing.', style: sys(15, l.t2, line: 20)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: SolidButton('Other Terminals', round: true, height: 44, size: 16, onTap: onOthers)),
                  const SizedBox(width: 8),
                  Expanded(child: SolidButton('Try Now', main: true, round: true, height: 44, size: 16, onTap: onNow)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks before a terminal is closed that still runs something, as closing it
/// ends that. A joined one goes on where it is, so it closes at once.
Future<bool> mayClose(BuildContext context, TermController term) async {
  if (term.joined || term.replay || !(term.busy || term.finding)) return true;
  final what = term.blocks.lastOrNull;
  final running = what != null && what.phase != rs.BlockPhase.done && !what.startup ? what.command.trim() : '';
  // An idle shell whose way is gone just now loses nothing.
  if (running.isEmpty && term.finding) return true;
  return await showSheetOf<bool>(context, (context) {
        final l = Look.of(context);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Something still runs here',
              textAlign: TextAlign.center,
              style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
            ),
            const SizedBox(height: 4),
            Text('Closing this terminal stops it.', textAlign: TextAlign.center, style: sys(16, l.t2, line: 21)),
            const SizedBox(height: 14),
            if (running.isNotEmpty) ...[
              RaisedCard(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                child: Text(running, maxLines: 4, overflow: TextOverflow.ellipsis, style: mono(14, l.tx, line: 20)),
              ),
              const SizedBox(height: 14),
            ],
            SolidButton('Keep It Running', main: true, onTap: () => Navigator.of(context).pop(false)),
            const SizedBox(height: 8),
            SolidButton('Stop and Close', onTap: () => Navigator.of(context).pop(true)),
          ],
        );
      }) ??
      false;
}

class _Ended extends StatelessWidget {
  const _Ended({required this.why, required this.onAgain, required this.onClose, required this.again});
  final String? why, again;
  final VoidCallback onAgain, onClose;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Glass(
      radius: 30,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(11, 11, 11, 11),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(why ?? 'This terminal ended.', style: sys(16, l.tx, line: 21)),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: SolidButton('Close', round: true, height: 44, onTap: onClose)),
                if (again != null) ...[const SizedBox(width: 8), Expanded(child: SolidButton(again!, main: true, round: true, height: 44, onTap: onAgain))],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
