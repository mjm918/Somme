import 'dart:async';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:url_launcher/url_launcher.dart';

import '../notes/note_sheet.dart';
import '../notes/notes_model.dart';
import '../secrets/secrets_model.dart';
import '../secrets/term_secrets.dart';
import '../../core/core.dart';
import '../../platform/native.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/terminal.dart' as rs;
import '../../src/rust/api/voice.dart' as vo;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../../widgets/filled_icons.dart';
import '../voice/voice.dart';
import 'ask_ai.dart';
import 'term_controller.dart';
import 'term_tab.dart';
import 'term_paint.dart';

const _padX = 14.0, _padY = 6.0;

/// Colors for the parts of the app drawn on the terminal's own background.
class Pane {
  Pane(rs.TermTheme t)
    : bg = rgb(t.background),
      fg = rgb(t.foreground),
      cursor = rgb(t.cursor),
      selection = rgb(t.selection),
      bad = rgb(t.ansi[1]),
      ok = rgb(t.ansi[2]),
      warn = rgb(t.ansi[3]),
      accent = rgb(t.ansi[4]);

  final Color bg, fg, cursor, selection, bad, ok, warn, accent;
  Color get dim => fg.withValues(alpha: .62);
  Color get faint => fg.withValues(alpha: .38);
  Color get line => fg.withValues(alpha: .085);
  Color get fill => fg.withValues(alpha: .04);
  Color get fill2 => fg.withValues(alpha: .08);
}

/// Stays at the newest output while the view is at the end, like a
/// terminal does, with no jump: the place is fixed in the same frame the
/// new rows are laid out.
class FollowPhysics extends ScrollPhysics {
  const FollowPhysics({super.parent});

  @override
  FollowPhysics applyTo(ScrollPhysics? ancestor) => FollowPhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final atEnd = !oldPosition.hasContentDimensions || oldPosition.pixels >= oldPosition.maxScrollExtent - 2;
    if (atEnd && !isScrolling) return newPosition.maxScrollExtent;
    return super.adjustPositionForNewDimensions(oldPosition: oldPosition, newPosition: newPosition, isScrolling: isScrolling, velocity: velocity);
  }
}

class TerminalView extends StatefulWidget {
  const TerminalView({super.key, required this.term, required this.active, this.tab, this.shown = true, this.onScreen = true});
  final TermController term;

  /// This terminal has the keyboard: its tab is in front, and in a tab cut
  /// into panes it is the one picked.
  final bool active;

  /// The tab it is in. With panes, it gets a bar on top that names it.
  final TermTab? tab;

  /// False while it is put away. It keeps running at the size it had.
  final bool shown;

  /// False while it can't be seen: put away, or in a tab that is not in
  /// front. Files dropped on the window are not for it then.
  final bool onScreen;

  @override
  State<TerminalView> createState() => _TerminalViewState();
}

class _TerminalViewState extends State<TerminalView> with TextInputClient {
  TermController get term => widget.term;
  int get id => term.id;

  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'terminal');
  final _boxFocus = FocusNode(debugLabel: 'command box');
  final _box = TextEditingController();
  final _blink = ValueNotifier<bool>(true);
  final _liveKey = GlobalKey();
  Timer? _blinkTimer;
  TermPaintCache? _cache;
  int _cols = 0, _lines = 0;

  /// The letters at the size set in Settings. Drawn smaller than that only
  /// while the screen is sized for a bigger window on another computer.
  TermMetrics? _whole;
  bool _shrinks = false;
  Timer? _shrinkTimer;

  /// What the smaller letters were picked for: the grid and the room.
  Object? _shrunkFor;

  /// Files are being dragged over the terminal.
  bool _dropOver = false;
  final _seen = <int>{};
  bool _wasAtPrompt = false;

  TextInputConnection? _conn;
  TextEditingValue _editing = TextEditingValue.empty;
  String _composing = '';

  /// The list of past commands Up opened, while it is open.
  _Browse? _browse;

  /// Commands run from the box here, oldest first, with when they ran.
  final List<_Past> _ran = [];

  /// Commands from the shell's own history file, oldest first.
  List<rs.PastCommand> _fileHistory = const [];
  bool _fileHistoryAsked = false;

  /// Enter was pressed: keys go to the shell until it starts the command
  /// or comes back to its prompt, so nothing typed lands in the box.
  bool _awaiting = false;
  Timer? _awaitTimer;

  /// The newest block when Enter was pressed. A newer one means the shell
  /// took the command.
  int? _awaitAfter;

  /// The shell said something happened since Enter: it took the command,
  /// or showed its prompt again for a line with nothing to run.
  bool _phaseSeen = false;

  /// The rest of a past command that starts with what is typed, in grey.
  String _ghost = '';

  /// The question asked with `>` and what came back. Null when none shows.
  Ask? _ask;

  /// Esc on a line that starts with `>`: it goes to the shell as typed.
  bool _asShell = false;

  /// Earlier questions here that got a command, oldest first.
  final _askTurns = <rs.AskTurn>[];
  int _askRound = 0;

  /// Ways to finish the word being typed, listed over the command box.
  rs.CompletionDto? _choices;
  int _menuAt = -1;
  final _menuScroll = ScrollController();
  Timer? _hintTimer;

  /// Bumped with each change of the box, so late answers are dropped.
  int _boxRound = 0;
  String _boxText = '';

  /// Find in what the terminal shows.
  bool _finding = false;
  final _findInput = TextEditingController();
  final _findFocus = FocusNode();
  String _findText = '';
  List<rs.FindHit> _hits = const [];
  Map<int?, List<rs.FindHit>> _hitsBy = const {};
  int _hitAt = -1;
  Timer? _findTimer;

  /// Where each screen is drawn, by block.
  final _screens = <int?, RenderTermScreen>{};

  /// The file or folder name under the mouse, once the disk said it is real.
  rs.LinkDto? _link;

  /// The word looked up last: block, row and the column it starts at.
  (int?, int, int)? _linkProbe;
  int _linkRound = 0;

  /// The link the mouse went down on. Letting go on it opens it.
  rs.LinkDto? _linkPress;

  /// The cell the mouse went down on, and which half of it.
  (int, int, bool)? _downCell;

  /// The list a chip above the command box opened: the folder, or branches.
  rs.PickKind? _pick;

  /// Set once the list is read.
  rs.PickInfo? _pickInfo;
  bool _pickRead = false;

  /// The list's box is taking a commit message or a branch name.
  rs.PickAsk? _pickAsk;
  final _pickInput = TextEditingController();
  final _pickFocus = FocusNode();
  final _pickScroll = ScrollController();
  List<rs.PickRow> _pickRows = const [];
  int _pickAt = 0;
  int _pickRound = 0;
  String _pickText = '';

  bool _dragging = false, _moved = false, _reporting = false;
  rs.MouseButton _downButton = rs.MouseButton.left;
  int _clicks = 0;
  DateTime _lastDown = DateTime(0);
  Offset _lastDownAt = Offset.zero;
  double _wheelCarry = 0;

  /// The press that opened a menu already, so the panel around the text
  /// does not open a second one for it.
  int? _menuPointer;

  /// The cell the mouse was last told to be over, with no button down.
  (int, int)? _hoverCell;

  /// Where the scrolling list of blocks is on screen, to tell when a drag
  /// went past its top or bottom.
  final _viewport = GlobalKey();

  /// A drag past the top or bottom edge: the mouse, where the screen being
  /// dragged in sits, and its rows. A timer scrolls while it stays there.
  Offset _edgeAt = Offset.zero, _edgeOrigin = Offset.zero;
  int _edgeRows = 0;
  Timer? _edgeTimer;

  @override
  void initState() {
    super.initState();
    _focus.onKeyEvent = _onKey;
    _focus.addListener(_focusChanged);
    _boxFocus.onKeyEvent = _onBoxKey;
    _boxFocus.addListener(_boxFocusChanged);
    _box.addListener(_boxChanged);
    askAi.start();
    askAi.addListener(_repaint);
    _findFocus.onKeyEvent = _onFindKey;
    _findInput.addListener(_findTyped);
    _pickFocus.onKeyEvent = _onPickKey;
    _pickInput.addListener(_pickTyped);
    term.addListener(_termChanged);
    term.focusAsk.addListener(_askedFocus);
    term.phase.addListener(_phaseChanged);
    term.inserter = _insertText;
    term.boxer = _intoBox;
    term.commander = _command;
    // Scrolling moves the text away from under the mouse.
    _scroll.addListener(_clearLink);
    core.look.addListener(term.lookChanged);
    _startBlink();
    if (widget.active) WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocus());
  }

  @override
  void didUpdateWidget(TerminalView old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocus());
    // Behind a page or another tab, it must not keep taking what is typed.
    if (!widget.active && old.active && widget.tab?.pane == term) {
      for (final node in [_focus, _boxFocus, _findFocus, _pickFocus]) {
        if (node.hasFocus) node.unfocus();
      }
    }
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _hintTimer?.cancel();
    _findTimer?.cancel();
    _spaceTimer?.cancel();
    _awaitTimer?.cancel();
    _edgeTimer?.cancel();
    _shrinkTimer?.cancel();
    // A terminal that closes lets go of the microphone.
    vo.voiceRelease(owner: id);
    _findInput.dispose();
    _findFocus.dispose();
    _pickInput.dispose();
    _pickFocus.dispose();
    _pickScroll.dispose();
    _menuScroll.dispose();
    _conn?.close();
    term.removeListener(_termChanged);
    term.focusAsk.removeListener(_askedFocus);
    term.phase.removeListener(_phaseChanged);
    if (term.inserter == _insertText) term.inserter = null;
    if (term.boxer == _intoBox) term.boxer = null;
    if (term.commander == _command) term.commander = null;
    core.look.removeListener(term.lookChanged);
    askAi.removeListener(_repaint);
    _focus.dispose();
    _boxFocus.dispose();
    _box.dispose();
    _scroll.dispose();
    _blink.dispose();
    _cache?.dispose();
    super.dispose();
  }

  void _repaint() {
    if (mounted) setState(() {});
  }

  void _startBlink() {
    _blinkTimer?.cancel();
    _blink.value = true;
    _blinkTimer = Timer.periodic(const Duration(milliseconds: 530), (_) => _blink.value = !_blink.value);
  }

  bool get _atPrompt {
    final f = term.frame;
    return f != null && f.showsBlocks && f.atPrompt;
  }

  /// Some text is selected: in one place, or every block's output.
  bool get _hasSelection {
    final f = term.frame;
    return f != null && (f.selection != null || f.allSelected);
  }

  /// Read on the next frame, which shows what the shell did.
  void _phaseChanged() => _phaseSeen = true;

  /// Keys belong in the command box, not the shell.
  bool get _boxWanted => _atPrompt && !_awaiting;

  /// Clicking back into the command box leaves the folder or branch list.
  void _boxFocusChanged() {
    if (_boxFocus.hasFocus && _pick != null) _closePick(focus: false);
    _repaint();
  }

  void _termChanged() {
    // New output may hold more of what is being looked for.
    if (_finding && _findText.isNotEmpty) {
      _findTimer ??= Timer(const Duration(milliseconds: 250), () {
        _findTimer = null;
        _search(reveal: false);
      });
    }
    final at = _atPrompt;
    // The shell took the command: it runs, or it is done already. A quick
    // one may never show as running, so the keyboard is sent back here.
    if (_awaiting && (!at || _phaseSeen || term.blocks.lastOrNull?.id != _awaitAfter)) {
      _awaiting = false;
      _awaitTimer?.cancel();
      if (at && at == _wasAtPrompt && _focus.hasFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocus());
    }
    if (at == _wasAtPrompt) return;
    _wasAtPrompt = at;
    // The lists are for the prompt: a command that starts closes them.
    if (!at && _pick != null) _closePick(focus: false);
    // A new command moves the output, so the name is not under the mouse.
    _clearLink();
    if (at) _loadFileHistory();
    // The keyboard follows: the command box at a prompt, the program else.
    if (_focus.hasFocus || _boxFocus.hasFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocus());
  }

  /// Once the panes are laid out again, the one picked takes the keyboard.
  void _askedFocus() => WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocus());

  void _takeFocus() {
    if (!mounted || !widget.active) return;
    // The search box, a sheet or a menu over the terminal keeps the keyboard.
    if (core.palette.value || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    // Output coming in must not pull the keyboard out of the find box or
    // out of a list.
    if (_findFocus.hasFocus || _pickFocus.hasFocus) return;
    final want = _boxWanted ? _boxFocus : _focus;
    if (!want.hasFocus) want.requestFocus();
  }

  void _focusChanged() {
    if (_focus.hasFocus) {
      _attachInput();
    } else {
      _conn?.close();
      _conn = null;
      _composing = '';
    }
    _repaint();
  }

  // ------------------------------------------------------------ text input

  void _attachInput() {
    if (_conn?.attached ?? false) return;
    _conn = TextInput.attach(
      this,
      TextInputConfiguration(
        viewId: View.of(context).viewId,
        inputAction: TextInputAction.none,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
      ),
    );
    _editing = TextEditingValue.empty;
    _conn!
      ..setEditingState(_editing)
      ..show();
    _placeInput();
  }

  /// Tells the system where the cursor is, so an input method's window of
  /// choices opens next to it.
  void _placeInput() {
    final conn = _conn;
    final box = _liveKey.currentContext?.findRenderObject();
    final cursor = term.frame?.cursor;
    final m = _cache?.metrics;
    if (conn == null || box is! RenderBox || !box.attached || cursor == null || m == null) return;
    final rect = Rect.fromLTWH(cursor.col * m.cellW, cursor.row * m.cellH, m.cellW, m.cellH);
    conn
      ..setEditableSizeAndTransform(box.size, box.getTransformTo(null))
      ..setCaretRect(rect)
      ..setComposingRect(rect);
  }

  @override
  TextEditingValue? get currentTextEditingValue => _editing;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    final composing = value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      _editing = value;
      setState(() => _composing = composing.textInside(value.text));
      _placeInput();
      return;
    }
    final text = value.text;
    _editing = TextEditingValue.empty;
    if (_composing.isNotEmpty) setState(() => _composing = '');
    if (text.isEmpty) return;
    _conn?.setEditingState(_editing);
    rs.termText(id: id, text: text);
    _mirror((other) => rs.termText(id: other, text: text));
    _typed();
  }

  @override
  void performAction(TextInputAction action) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void connectionClosed() => _conn = null;

  // ------------------------------------------------------------ keys

  static final _names = <LogicalKeyboardKey, String>{
    LogicalKeyboardKey.enter: 'enter',
    LogicalKeyboardKey.numpadEnter: 'enter',
    LogicalKeyboardKey.tab: 'tab',
    LogicalKeyboardKey.escape: 'escape',
    LogicalKeyboardKey.backspace: 'backspace',
    LogicalKeyboardKey.delete: 'delete',
    LogicalKeyboardKey.insert: 'insert',
    LogicalKeyboardKey.arrowUp: 'up',
    LogicalKeyboardKey.arrowDown: 'down',
    LogicalKeyboardKey.arrowLeft: 'left',
    LogicalKeyboardKey.arrowRight: 'right',
    LogicalKeyboardKey.home: 'home',
    LogicalKeyboardKey.end: 'end',
    LogicalKeyboardKey.pageUp: 'pageup',
    LogicalKeyboardKey.pageDown: 'pagedown',
    LogicalKeyboardKey.space: 'space',
    LogicalKeyboardKey.f1: 'f1',
    LogicalKeyboardKey.f2: 'f2',
    LogicalKeyboardKey.f3: 'f3',
    LogicalKeyboardKey.f4: 'f4',
    LogicalKeyboardKey.f5: 'f5',
    LogicalKeyboardKey.f6: 'f6',
    LogicalKeyboardKey.f7: 'f7',
    LogicalKeyboardKey.f8: 'f8',
    LogicalKeyboardKey.f9: 'f9',
    LogicalKeyboardKey.f10: 'f10',
    LogicalKeyboardKey.f11: 'f11',
    LogicalKeyboardKey.f12: 'f12',
    LogicalKeyboardKey.f13: 'f13',
    LogicalKeyboardKey.f14: 'f14',
    LogicalKeyboardKey.f15: 'f15',
    LogicalKeyboardKey.f16: 'f16',
    LogicalKeyboardKey.f17: 'f17',
    LogicalKeyboardKey.f18: 'f18',
    LogicalKeyboardKey.f19: 'f19',
    LogicalKeyboardKey.f20: 'f20',
  };

  static String? _keyName(LogicalKeyboardKey key) {
    final name = _names[key];
    if (name != null) return name;
    final label = key.keyLabel;
    return label.length == 1 ? label.toLowerCase() : null;
  }

  /// Keys the app uses with Ctrl+Shift on Windows and Linux: tabs, search,
  /// settings, lock.
  static bool _isAppKey(LogicalKeyboardKey key) {
    final label = key.keyLabel;
    if (label.length != 1) return false;
    final c = label.toLowerCase().codeUnitAt(0);
    final letter = c >= 0x61 && c <= 0x7a, digit = c >= 0x31 && c <= 0x39;
    return letter || digit || ',[]{}'.contains(label);
  }

  /// What a menu asks for. False when it is not for this terminal now: a
  /// copy, paste or select all while some other field has the keyboard.
  bool _command(TermCommand what) {
    if (!mounted) return false;
    switch (what) {
      case TermCommand.copy:
        final inBox = _boxFocus.hasFocus && _box.selection.isCollapsed;
        if (!_focus.hasFocus && !inBox) return false;
        _copy();
      case TermCommand.paste:
        if (_boxFocus.hasFocus) unawaited(_pasteIntoBox());
        if (!_focus.hasFocus) return false;
        _paste();
      case TermCommand.selectAll:
        if (!_focus.hasFocus) return false;
        _selectAll();
      case TermCommand.clear:
        rs.termClear(id: id);
      case TermCommand.find:
        _openFind();
      case TermCommand.findNext:
        _finding ? _findStep(1) : _openFind();
      case TermCommand.findPrevious:
        _finding ? _findStep(-1) : _openFind();
      case TermCommand.zoomIn:
        _zoom(1);
      case TermCommand.zoomOut:
        _zoom(-1);
      case TermCommand.zoomReset:
        _zoom(0);
      case TermCommand.scrollTop:
        _scrollTo(top: true);
      case TermCommand.scrollBottom:
        _scrollTo(top: false);
      case TermCommand.copyLastCommand:
        final last = _lastDone;
        if (last == null) return true;
        _copyText(last.command, 'Command copied');
      case TermCommand.copyLastOutput:
        final last = _lastDone;
        if (last == null) return true;
        _copyText(rs.termBlockText(id: id, block: last.id), 'Output copied');
    }
    return true;
  }

  /// The last command that finished.
  rs.BlockInfo? get _lastDone {
    for (final block in term.blocks.reversed) {
      if (!block.startup && block.phase == rs.BlockPhase.done) return block;
    }
    return null;
  }

  /// Selects everything: with command blocks, the output of every block,
  /// which Copy then joins.
  void _selectAll() {
    final f = term.frame;
    if (f != null && f.showsBlocks) {
      rs.termSelectAllBlocks(id: id);
    } else {
      rs.termSelectAll(id: id, block: null);
    }
  }

  /// Off the Mac, Ctrl+C copies what is selected, as in Windows Terminal,
  /// and lets go of it, so the next Ctrl+C stops the program.
  bool _ctrlCopies(LogicalKeyboardKey key) {
    if (os.isMac || key != LogicalKeyboardKey.keyC) return false;
    final keys = HardwareKeyboard.instance;
    if (!keys.isControlPressed || keys.isShiftPressed || keys.isAltPressed || keys.isMetaPressed) return false;
    if (!_hasSelection) return false;
    final text = rs.termSelectionText(id: id);
    if (text == null || text.isEmpty) return false;
    Clipboard.setData(ClipboardData(text: text));
    rs.termSelectClear(id: id);
    return true;
  }

  /// The app's own keys: copy, paste, clear and select all.
  bool _appKey(LogicalKeyboardKey key, {required bool boxHasSelection}) {
    final keys = HardwareKeyboard.instance;
    final main = os.isMac
        ? keys.isMetaPressed && !keys.isControlPressed && !keys.isAltPressed
        : keys.isControlPressed && keys.isShiftPressed && !keys.isAltPressed;
    if (!main) return false;
    if (key == LogicalKeyboardKey.space && keys.isShiftPressed) {
      _toggleVoice();
      return true;
    }
    if (key == LogicalKeyboardKey.keyC && !boxHasSelection) {
      _copy();
      return true;
    }
    if (key == LogicalKeyboardKey.keyK) {
      rs.termClear(id: id);
      return true;
    }
    if (key == LogicalKeyboardKey.keyF) {
      _openFind();
      return true;
    }
    if (key == LogicalKeyboardKey.keyG && _finding) {
      _findStep(os.isMac && keys.isShiftPressed ? -1 : 1);
      return true;
    }
    if (os.isMac) {
      // The size of the text. Zero puts it back.
      if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.add || key == LogicalKeyboardKey.numpadAdd) return _zoom(1);
      if (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract) return _zoom(-1);
      if (key == LogicalKeyboardKey.digit0) return _zoom(0);
      if (key == LogicalKeyboardKey.arrowUp) return _scrollBy(-1);
      if (key == LogicalKeyboardKey.arrowDown) return _scrollBy(1);
      if (key == LogicalKeyboardKey.home) return _scrollTo(top: true);
      if (key == LogicalKeyboardKey.end) return _scrollTo(top: false);
    } else if (!_boxFocus.hasFocus || _box.text.isEmpty) {
      // Ctrl+Shift+Home and End: to the top and the bottom. In a box with
      // text in it, they pick the text, as in any text box.
      if (key == LogicalKeyboardKey.home) return _scrollTo(top: true);
      if (key == LogicalKeyboardKey.end) return _scrollTo(top: false);
    }
    if (_focus.hasFocus && key == LogicalKeyboardKey.keyV) {
      _paste();
      return true;
    }
    // The command box pastes text by itself, but not pictures.
    if (_boxFocus.hasFocus && key == LogicalKeyboardKey.keyV) unawaited(_pasteIntoBox());
    if (_focus.hasFocus && key == LogicalKeyboardKey.keyA) {
      _selectAll();
      return true;
    }
    return false;
  }

  bool _zoom(int by) {
    final size = by == 0 ? 12.0 : (core.settings.fontSize + by).clamp(8.0, 40.0);
    if (size != core.settings.fontSize) core.settings.set({'fontSize': size});
    return true;
  }

  /// Moves what is shown by a page. False when a program fills the screen:
  /// it has no history, so the key is its own.
  bool _scrollBy(int pages) {
    if ((term.frame?.altScreen ?? true) || !_scroll.hasClients) return false;
    final p = _scroll.position;
    p.jumpTo((p.pixels + pages * (p.viewportDimension - 2 * (_cache?.metrics.cellH ?? 16))).clamp(p.minScrollExtent, p.maxScrollExtent));
    return true;
  }

  bool _scrollTo({required bool top}) {
    if ((term.frame?.altScreen ?? true) || !_scroll.hasClients) return false;
    final p = _scroll.position;
    p.jumpTo(top ? p.minScrollExtent : p.maxScrollExtent);
    return true;
  }

  /// Keys every terminal takes, on top of the app's own: find again, zoom
  /// on Windows and Linux, and paging with Shift.
  bool _viewKey(LogicalKeyboardKey key) {
    final keys = HardwareKeyboard.instance;
    final ctrl = keys.isControlPressed, shift = keys.isShiftPressed, alt = keys.isAltPressed, meta = keys.isMetaPressed;
    if (_finding && key == LogicalKeyboardKey.f3 && !ctrl && !alt && !meta) {
      _findStep(shift ? -1 : 1);
      return true;
    }
    if (shift && !ctrl && !alt && !meta) {
      if (key == LogicalKeyboardKey.pageUp) return _scrollBy(-1);
      if (key == LogicalKeyboardKey.pageDown) return _scrollBy(1);
    }
    if (!os.isMac && ctrl && !alt && !meta) {
      if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.add || key == LogicalKeyboardKey.numpadAdd) return _zoom(1);
      if (!shift && (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract)) return _zoom(-1);
      if (!shift && key == LogicalKeyboardKey.digit0) return _zoom(0);
    }
    return false;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final f = term.frame;
    if (f == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_appKey(key, boxHasSelection: false) || _viewKey(key) || _ctrlCopies(key)) return KeyEventResult.handled;
    // Esc stops listening. With nothing to stop, it goes to the program as ever.
    if (key == LogicalKeyboardKey.escape && voice.listeningFor(id) && _cancelVoice()) return KeyEventResult.handled;
    final keys = HardwareKeyboard.instance;
    // Other Command keys belong to the app and its menus.
    if (keys.isMetaPressed) return KeyEventResult.ignored;
    // So does Ctrl+Tab, which steps through tabs, and on Windows and Linux
    // Ctrl+Shift with a letter or a number, and with Alt too: the app's
    // second shortcuts, like splitting down.
    if (keys.isControlPressed && key == LogicalKeyboardKey.tab) return KeyEventResult.ignored;
    if (!os.isMac && keys.isControlPressed && keys.isShiftPressed && _isAppKey(key)) return KeyEventResult.ignored;
    // An input method is putting text together: the keys are its own.
    if (_composing.isNotEmpty) return KeyEventResult.ignored;
    final name = _keyName(key);
    if (name == null || !f.running) return KeyEventResult.ignored;
    final ctrl = keys.isControlPressed, alt = keys.isAltPressed;
    // Plain letters arrive as text, so accents and input methods work.
    if (name.length == 1 && !ctrl && !alt) return KeyEventResult.ignored;
    if (rs.termKey(id: id, key: name, ctrl: ctrl, alt: alt, shift: keys.isShiftPressed, meta: false)) {
      _mirror((other) => rs.termKey(id: other, key: name, ctrl: ctrl, alt: alt, shift: keys.isShiftPressed, meta: false));
      _typed();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _onBoxKey(FocusNode node, KeyEvent event) {
    final composing = _box.value.composing;
    final typingWord = composing.isValid && !composing.isCollapsed;
    if (!typingWord || _spaceHeld) {
      final space = _spaceKey(event);
      if (space != null) return space;
    }
    if (event is KeyUpEvent || typingWord) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // The copy key copies an answer that shows, when nothing else is picked.
    if (_askCopyKey(key)) return KeyEventResult.handled;
    if (_appKey(key, boxHasSelection: !_box.selection.isCollapsed) || _viewKey(key)) return KeyEventResult.handled;
    final keys = HardwareKeyboard.instance;
    final ctrl = keys.isControlPressed, shift = keys.isShiftPressed;
    if (key == LogicalKeyboardKey.escape && _cancelVoice()) return KeyEventResult.handled;
    if (_askKey(key)) return KeyEventResult.handled;
    final menu = _choices;
    if (menu != null) {
      // The list of choices takes the keys that move through a list.
      if (key == LogicalKeyboardKey.escape) {
        _closeMenu();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
        _menuStep(key == LogicalKeyboardKey.arrowDown ? 1 : -1);
        return KeyEventResult.handled;
      }
      if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && _menuAt >= 0 && !shift) {
        _take(menu.choices[_menuAt]);
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.tab) {
      if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) return KeyEventResult.ignored;
      _tab(back: shift);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.end) && !shift && _ghostShows) {
      _insertAtEnd(_ghost);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      // Shift+Enter starts a new line in the box.
      if (shift || keys.isAltPressed) return KeyEventResult.ignored;
      _submit();
      return KeyEventResult.handled;
    }
    // Up on the first line opens the past commands. Up and Down then move
    // through them.
    if (key == LogicalKeyboardKey.arrowUp && !shift && (_browse != null || _caretOnLine(first: true))) {
      _historyStep(back: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && !shift && _browse != null) {
      _historyStep(back: false);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && _closeHistory()) return KeyEventResult.handled;
    // Text picked in the box is the box's own to copy.
    if (_box.selection.isCollapsed && _ctrlCopies(key)) return KeyEventResult.handled;
    if (ctrl && key == LogicalKeyboardKey.keyC) {
      _browse = null;
      _box.clear();
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyD && _box.text.isEmpty) {
      rs.termSend(id: id, bytes: const [4]);
      _mirror((other) => rs.termSend(id: other, bytes: const [4]));
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyL) {
      rs.termClear(id: id);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && _hasSelection) {
      rs.termSelectClear(id: id);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---------------------------------------------------------------- voice

  /// The offer to download the speech model shows over the command box.
  bool _voiceOffer = false;

  /// Says voice typing is listening, where the command box isn't shown.
  int? _voiceNote;

  /// Space is down in the command box, and may turn into holding to talk.
  bool _spaceHeld = false;

  /// Listening started from holding Space, so letting go stops it.
  bool _talking = false;

  /// Space came up before the microphone opened: stop as soon as it has.
  bool _stopWhenListening = false;
  Timer? _spaceTimer;

  /// Holding Space this long starts listening, instead of typing a space.
  static const _holdToTalk = Duration(milliseconds: 350);

  /// Starts listening, or stops and types what was said. Before the model
  /// is downloaded, offers to download it.
  Future<void> _toggleVoice() async {
    voice.refresh();
    if (voice.listeningFor(id)) return _finishVoice();
    if (voice.writingFor(id)) return;
    if (voice.phase != vo.VoicePhase.idle) return _voiceFailed('Voice typing is on in another tab. Stop it there first.');
    if (!voice.ready) {
      if (_atPrompt) {
        setState(() => _voiceOffer = !_voiceOffer);
      } else {
        _voiceFailed('Download the speech model first, in Settings.');
      }
      return;
    }
    if (_voiceOffer) setState(() => _voiceOffer = false);
    try {
      await vo.voiceListen(owner: id);
    } on Object catch (e) {
      _stopWhenListening = false;
      return _voiceFailed(sayError(e));
    }
    if (!mounted) return vo.voiceRelease(owner: id);
    voice.refresh();
    if (_stopWhenListening) {
      _stopWhenListening = false;
      return _finishVoice();
    }
    if (!_atPrompt) _voiceNote = term.addNote('Listening… press $voiceShortcut to stop');
  }

  /// Stops listening and types the words, as if pasted.
  Future<void> _finishVoice() async {
    final listening = _voiceNote;
    _voiceNote = null;
    if (listening != null) term.dropNote(listening);
    final writing = listening == null ? null : term.addNote('Writing what you said…');
    try {
      final text = await vo.voiceFinish();
      if (!mounted) return;
      // Words said after typed ones need a space between.
      final at = _box.selection.isValid ? _box.selection.start : _box.text.length;
      final joins = _atPrompt && at > 0 && _box.text[at - 1].trim().isNotEmpty;
      _insertText(joins ? ' $text' : text);
    } on Object catch (e) {
      if (mounted) _voiceFailed(sayError(e));
    } finally {
      if (writing != null) term.dropNote(writing);
    }
  }

  /// Esc while listening stops without typing anything.
  bool _cancelVoice() {
    if (voice.listeningFor(id)) {
      vo.voiceCancel();
      voice.refresh();
      final note = _voiceNote;
      _voiceNote = null;
      if (note != null) term.dropNote(note);
      return true;
    }
    if (_voiceOffer) {
      setState(() => _voiceOffer = false);
      return true;
    }
    return false;
  }

  void _voiceFailed(String text) => term.endNote(term.addNote(''), text, NoteState.failed);

  /// Holding Space talks only in the command box, and only once the speech
  /// model is here, so until then Space types spaces as ever.
  bool get _canHoldToTalk => _atPrompt && _boxFocus.hasFocus && voice.phase == vo.VoicePhase.idle && voice.ready;

  /// Space in the command box. Held, it talks; tapped, it types a space,
  /// which goes in when Space comes back up, or when another key comes
  /// first. Null when the key is not for this.
  KeyEventResult? _spaceKey(KeyEvent event) {
    final space = event.logicalKey == LogicalKeyboardKey.space;
    if (event is KeyUpEvent) {
      if (!space || !_spaceHeld) return null;
      _spaceTimer?.cancel();
      _spaceHeld = false;
      if (!_talking) {
        _insertText(' ');
      } else if (voice.listeningFor(id)) {
        _finishVoice();
      } else {
        _stopWhenListening = true;
      }
      _talking = false;
      return KeyEventResult.handled;
    }
    if (_spaceHeld) {
      // Space repeats while held.
      if (space) return KeyEventResult.handled;
      if (!_talking) {
        // Another key came first, so the space was a space.
        _spaceTimer?.cancel();
        _spaceHeld = false;
        _insertText(' ');
      }
      return null;
    }
    final keys = HardwareKeyboard.instance;
    final plain = !(keys.isShiftPressed || keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed);
    if (!space || !plain || event is KeyRepeatEvent || !_canHoldToTalk) return null;
    _spaceHeld = true;
    _talking = false;
    _stopWhenListening = false;
    _spaceTimer = Timer(_holdToTalk, () {
      if (!mounted || !_spaceHeld || _talking) return;
      _talking = true;
      _toggleVoice();
    });
    return KeyEventResult.handled;
  }

  bool _caretOnLine({required bool first}) {
    final at = _box.selection.baseOffset;
    if (at < 0) return true;
    final text = _box.text;
    return first ? !text.substring(0, at).contains('\n') : !text.substring(at).contains('\n');
  }

  /// Steps through the past commands that start with what was typed:
  /// `back` to older ones. Stepping past the newest puts back what was typed.
  void _historyStep({required bool back}) {
    final browse = _browse;
    if (browse == null) {
      if (!back) return;
      final entries = _pastFor(_box.text);
      if (entries.isEmpty) return;
      setState(() => _browse = _Browse(entries, _box.text));
      _setBox(entries.first.command);
      return;
    }
    if (back) {
      if (browse.at + 1 >= browse.entries.length) return;
      browse.at++;
    } else if (browse.at == 0) {
      _closeHistory();
      return;
    } else {
      browse.at--;
    }
    _setBox(browse.entries[browse.at].command);
    setState(() {});
  }

  /// Closes the list of past commands and puts back what was typed. False
  /// when it was not open.
  bool _closeHistory() {
    final browse = _browse;
    if (browse == null) return false;
    setState(() => _browse = null);
    _setBox(browse.draft);
    return true;
  }

  /// Takes a past command from the list into the box.
  void _pickHistory(int index) {
    final browse = _browse;
    if (browse == null || index >= browse.entries.length) return;
    setState(() => _browse = null);
    _setBox(browse.entries[index].command);
    _boxFocus.requestFocus();
  }

  /// Puts text in the box without it counting as typing.
  void _setBox(String text) {
    _boxText = text;
    _boxRound++;
    _hintTimer?.cancel();
    _ghost = '';
    _choices = null;
    _menuAt = -1;
    _box.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Past commands that start with `prefix`, newest first, each once: run
  /// here, then in this terminal, then from the shell's history file.
  List<_Past> _pastFor(String prefix) {
    final seen = <String>{};
    final out = <_Past>[];
    void add(String command, int? time) {
      if (command.startsWith(prefix) && command != prefix && seen.add(command)) out.add(_Past(command, time));
    }

    for (final past in _ran.reversed) {
      add(past.command, past.time);
    }
    for (final command in rs.termHistory(id: id).reversed) {
      add(command, null);
    }
    for (final past in _fileHistory.reversed) {
      add(past.command, past.time);
    }
    return out;
  }

  void _submit() {
    final text = _box.text;
    if (text.trim().isEmpty) {
      // Enter on an empty box takes the answer that shows.
      final ask = _ask;
      if (ask?.script != null) ask!.runsOnEnter ? _askRun() : _askToBox();
      return;
    }
    if (_askMode) {
      _askFor(text.substring(1));
      return;
    }
    _send(text);
  }

  /// Runs what was typed, or an answer, as a command.
  void _send(String text) {
    _ask = null;
    _askRound++;
    rs.termRun(id: id, text: text);
    _mirror((other) => rs.termRun(id: other, text: text));
    // The command may change folders, so names kept for hints are old.
    rs.termForgetListings(id: id);
    _ran.add(_Past(text, DateTime.now().millisecondsSinceEpoch ~/ 1000));
    _browse = null;
    _box.clear();
    _typed();
    _awaitCommand();
  }

  // -------------------------------------------------------------- ask AI

  /// The box holds a question, not a command: it starts with `>` and
  /// asking can work. Without AI set up, `>` is what it always was.
  bool get _askMode => askAi.ready && !_asShell && _atPrompt && _box.text.startsWith('>');

  /// The copy key, for the command in an answer. False when it is not that
  /// key, or text is picked in the terminal: that is what it copies then.
  bool _askCopyKey(LogicalKeyboardKey key) {
    if (key != LogicalKeyboardKey.keyC || _ask?.script == null || _box.text.isNotEmpty || _hasSelection) return false;
    final keys = HardwareKeyboard.instance;
    final copies = os.isMac
        ? keys.isMetaPressed && !keys.isControlPressed && !keys.isAltPressed && !keys.isShiftPressed
        : keys.isControlPressed && keys.isShiftPressed && !keys.isAltPressed;
    if (copies) _askCopy();
    return copies;
  }

  /// Keys the question and its answer take. False for the rest.
  bool _askKey(LogicalKeyboardKey key) {
    final keys = HardwareKeyboard.instance;
    // The list of past commands is open: its keys are its own.
    if (_browse != null) return false;
    if (_askMode) {
      if (key == LogicalKeyboardKey.escape) {
        // The line is for the shell after all, `>` and everything.
        setState(() => _asShell = true);
        return true;
      }
      // A question has no names to complete.
      if (key == LogicalKeyboardKey.tab && !keys.isControlPressed && !keys.isMetaPressed && !keys.isAltPressed) return true;
      return false;
    }
    final ask = _ask;
    if (ask == null || _box.text.isNotEmpty) return false;
    if (key == LogicalKeyboardKey.escape) {
      _askClose();
      return true;
    }
    if (ask.script == null) return false;
    if (key == LogicalKeyboardKey.tab && !keys.isShiftPressed && !keys.isControlPressed && !keys.isMetaPressed && !keys.isAltPressed) {
      _askToBox();
      return true;
    }
    return false;
  }

  Future<void> _askFor(String question) async {
    question = question.trim();
    if (question.isEmpty) return;
    final round = ++_askRound;
    final ask = Ask(question);
    final clock = Stopwatch()..start();
    // Up brings the question back, as it does a command.
    _ran.add(_Past('>$question', DateTime.now().millisecondsSinceEpoch ~/ 1000));
    _browse = null;
    _box.clear();
    setState(() => _ask = ask);
    try {
      final answer = await rs.termAsk(id: id, question: question, before: List.of(_askTurns));
      if (!mounted || round != _askRound) return;
      ask
        ..answer = answer
        ..took = clock.elapsed;
      if (answer.script.isNotEmpty) {
        _askTurns.add(rs.AskTurn(question: question, script: answer.script));
        if (_askTurns.length > 3) _askTurns.removeAt(0);
      }
    } on Object catch (e) {
      if (!mounted || round != _askRound) return;
      ask.error = sayError(e);
    }
    _repaint();
  }

  void _askClose() {
    _askRound++;
    setState(() => _ask = null);
  }

  void _askRun() {
    final script = _ask?.script;
    if (script == null || !_atPrompt) return;
    _send(script);
    _repaint();
  }

  void _askToBox() {
    final script = _ask?.script;
    if (script == null) return;
    _askRound++;
    _ask = null;
    _setBox(script);
    _boxFocus.requestFocus();
    _repaint();
  }

  void _askCopy() => _copyText(_ask?.script, 'Command copied');

  void _askAgain() {
    final question = _ask?.question;
    if (question != null) unawaited(_askFor(question));
  }

  /// Keys go to the shell from now on, until it starts the command or is
  /// back at its prompt. What is typed right after Enter is for the command.
  void _awaitCommand() {
    _awaiting = true;
    _phaseSeen = false;
    _awaitAfter = term.blocks.lastOrNull?.id;
    if (_boxFocus.hasFocus) _focus.requestFocus();
    _awaitTimer?.cancel();
    // A shell that never says it started the command must not keep the box shut.
    _awaitTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || !_awaiting) return;
      _awaiting = false;
      if (_focus.hasFocus) _takeFocus();
    });
  }

  // ------------------------------------------------------------ suggestions

  /// Every past command, oldest first: the shell's history file, then what
  /// ran in this terminal. The same command twice in a row shows once.
  List<String> _pastCommands() {
    final out = <String>[];
    for (final command in _fileHistory.map((past) => past.command).followedBy(rs.termHistory(id: id))) {
      if (out.isEmpty || out.last != command) out.add(command);
    }
    return out;
  }

  void _loadFileHistory() {
    if (_fileHistoryAsked) return;
    _fileHistoryAsked = true;
    rs.termFileHistory(id: id).then((list) {
      if (mounted) _fileHistory = list;
    }, onError: (Object _) {});
  }

  bool get _caretAtEnd => _box.selection.isCollapsed && _box.selection.baseOffset >= _box.text.length;

  /// The grey suggestion shows while the cursor is at the end of the line.
  bool get _ghostShows => _ghost.isNotEmpty && _choices == null && _browse == null && _caretAtEnd && _boxFocus.hasFocus;

  void _boxChanged() {
    final text = _box.text;
    if (text == _boxText) {
      // Only the cursor moved: the grey text may come or go.
      _repaint();
      return;
    }
    final before = _boxText;
    _boxText = text;
    // A paste into the box: a token in it may be worth keeping.
    if (text.length - before.length >= 16) unawaited(secretStore.spot(term, text));
    _boxRound++;
    _ghost = '';
    // Typing ends a walk through the past commands.
    _browse = null;
    if (!text.startsWith('>')) _asShell = false;
    if (_askMode) {
      // A question is not a command: no past commands or folders fit it.
      _choices = null;
      _menuAt = -1;
      _hintTimer?.cancel();
      _repaint();
      return;
    }
    if (text.trim().isNotEmpty && !text.contains('\n')) {
      for (final command in _pastCommands().reversed) {
        if (command.length > text.length && command.startsWith(text) && !command.substring(text.length).contains('\n')) {
          _ghost = command.substring(text.length);
          break;
        }
      }
    }
    // Typing narrows the list that shows at once, so it does not close and
    // open again on each key. The folders read again replace it a moment
    // later, or close it when there are none.
    final hinting = text.isNotEmpty && _caretAtEnd;
    _choices = hinting ? _narrowed(_choices, before, text) : null;
    _menuAt = -1;
    _hintTimer?.cancel();
    if (hinting) {
      final round = _boxRound;
      _hintTimer = Timer(const Duration(milliseconds: 120), () => _hintFolders(round, text));
    }
    _repaint();
  }

  /// The choices still right after typing: the ones that begin with the
  /// word as it is now. Null when none do, or the typing was elsewhere.
  static rs.CompletionDto? _narrowed(rs.CompletionDto? menu, String before, String text) {
    if (menu == null || text.contains('\n') || text.length < menu.start || before.length < menu.start) return null;
    if (text.substring(0, menu.start) != before.substring(0, menu.start)) return null;
    final word = text.substring(menu.start).toLowerCase();
    final kept = [
      for (final choice in menu.choices)
        if (choice.insert.toLowerCase().startsWith(word)) choice,
    ];
    if (kept.isEmpty) return null;
    var common = kept.first.insert;
    for (final choice in kept.skip(1)) {
      var same = 0;
      while (same < common.length && same < choice.insert.length && common[same] == choice.insert[same]) {
        same++;
      }
      common = common.substring(0, same);
    }
    return rs.CompletionDto(start: menu.start, end: text.length, common: common, choices: kept);
  }

  /// While a `cd` is typed, lists the folders it could go to.
  Future<void> _hintFolders(int round, String line) async {
    final commands = _pastCommands().reversed.take(400).toList();
    final found = await rs.termSuggestFolders(id: id, line: line, cursor: line.length, commands: commands);
    if (!mounted || round != _boxRound) return;
    if (found == null || found.choices.isEmpty) {
      _closeMenu();
      return;
    }
    setState(() {
      _choices = found;
      _menuAt = -1;
    });
  }

  void _closeMenu() {
    if (_choices == null) return;
    setState(() {
      _choices = null;
      _menuAt = -1;
    });
  }

  void _menuStep(int by) {
    final menu = _choices;
    if (menu == null || menu.choices.isEmpty) return;
    final count = menu.choices.length;
    setState(() => _menuAt = _menuAt < 0 ? (by > 0 ? 0 : count - 1) : (_menuAt + by) % count);
    if (_menuScroll.hasClients) {
      final top = _menuAt * _choiceH, p = _menuScroll.position;
      if (top < p.pixels) {
        _menuScroll.jumpTo(top);
      } else if (top + _choiceH > p.pixels + p.viewportDimension) {
        _menuScroll.jumpTo(top + _choiceH - p.viewportDimension);
      }
    }
  }

  /// Puts [text] in place of letters [start] to [end] of the box. The list
  /// of choices stays only when [keep] gives the one to show next.
  void _replace(int start, int end, String text, {rs.CompletionDto? keep}) {
    final line = _box.text;
    final next = line.replaceRange(start.clamp(0, line.length), end.clamp(0, line.length), text);
    // Set first, so the change is not read as typing.
    _boxText = next;
    _boxRound++;
    _hintTimer?.cancel();
    _ghost = '';
    _box.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    setState(() {
      _choices = keep;
      _menuAt = -1;
    });
    // PowerShell, in a Windows folder, ends folders with a backslash.
    if (keep == null && (text.endsWith('/') || text.endsWith(r'\'))) {
      // A folder was picked: show what is inside it next.
      final round = _boxRound;
      _hintTimer = Timer(const Duration(milliseconds: 60), () => _hintFolders(round, next));
    }
  }

  void _insertAtEnd(String text) => _replace(_box.text.length, _box.text.length, text);

  void _take(rs.ChoiceDto choice) {
    final menu = _choices;
    if (menu == null) return;
    _replace(menu.start, menu.end, choice.insert);
  }

  /// Tab: fills in the only choice, or what all choices share, then moves
  /// through the list.
  Future<void> _tab({required bool back}) async {
    final menu = _choices;
    if (menu != null) {
      if (_menuAt < 0 && !back) {
        if (menu.choices.length == 1) {
          _take(menu.choices.single);
          return;
        }
        if (menu.common.length > menu.end - menu.start) {
          _replace(
            menu.start,
            menu.end,
            menu.common,
            keep: rs.CompletionDto(start: menu.start, end: menu.start + menu.common.length, common: menu.common, choices: menu.choices),
          );
          return;
        }
      }
      _menuStep(back ? -1 : 1);
      return;
    }
    final line = _box.text;
    final cursor = _box.selection.isValid ? _box.selection.baseOffset : line.length;
    final round = _boxRound;
    final found = await rs.termComplete(id: id, line: line, cursor: cursor);
    // Typing went on while the names were read.
    if (!mounted || round != _boxRound || found == null || found.choices.isEmpty) return;
    if (found.choices.length == 1) {
      _replace(found.start, found.end, found.choices.single.insert);
      return;
    }
    if (found.common.length > found.end - found.start) {
      final shown = rs.CompletionDto(start: found.start, end: found.start + found.common.length, common: found.common, choices: found.choices);
      _replace(found.start, found.end, found.common, keep: shown);
    } else {
      setState(() {
        _choices = found;
        _menuAt = -1;
      });
    }
  }

  /// After the user typed: show the end, keep the cursor lit.
  void _typed() {
    _startBlink();
    if (_hasSelection) rs.termSelectClear(id: id);
    if (_scroll.hasClients && _scroll.position.hasContentDimensions) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  // ------------------------------------------------------------ clipboard

  void _copy() {
    final text = rs.termSelectionText(id: id);
    if (text != null && text.isNotEmpty) Clipboard.setData(ClipboardData(text: text));
  }

  /// The command box's own menu: cut, copy and paste.
  Widget _boxMenu(BuildContext context, EditableTextState state) => AdaptiveTextSelectionToolbar.editableText(editableTextState: state);

  /// Pastes where the caret was when the right click came, as the click
  /// itself may pick a word in the box.
  Future<void> _pasteAt(TextSelection at) async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || text.isEmpty || !mounted) return;
    if (at.isValid && at.end <= _box.text.length) _box.selection = at;
    _insertText(text);
  }

  Future<void> _paste() async {
    if (await _pastePictures() || !mounted) return;
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || text.isEmpty || !mounted) return;
    _insertText(text);
    unawaited(secretStore.spot(term, text));
  }

  /// A paste in the command box, which pastes text by itself: only a copied
  /// picture is left to do here.
  Future<void> _pasteIntoBox() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || text.isEmpty) await _pastePictures();
  }

  /// Pastes copied pictures as the paths of their files, which programs like
  /// Claude Code open as pictures. For a shell on a server they are copied
  /// there first. False when the clipboard holds none.
  Future<bool> _pastePictures() async {
    int? note;
    try {
      final pictures = await Native.pastePictures();
      if (pictures.isEmpty) return false;
      if (!mounted || !term.takesDrops) return true;
      if (!term.local) note = term.addNote(pictures.length == 1 ? 'Copying the picture to the server…' : 'Copying ${pictures.length} pictures to the server…');
      final words = await rs.termPlacePictures(id: id, paths: pictures);
      if (note != null) term.dropNote(note);
      // Only here: another pane's computer doesn't have the file.
      _insertText('${words.join(' ')} ', mirror: false);
      return true;
    } on Object catch (e) {
      term.endNote(note ?? term.addNote(''), "Can't paste the picture. ${sayError(e)}", NoteState.failed);
      return true;
    }
  }

  /// Puts text where typing goes: the command box at a prompt, the running
  /// program else. With `mirror`, also in the panes that get what is typed.
  void _insertText(String text, {bool mirror = true}) {
    if (text.isEmpty || !mounted) return;
    if (!_intoBox(text)) {
      rs.termPaste(id: id, text: text);
      if (mirror) _mirror((other) => rs.termPaste(id: other, text: text));
      _typed();
    }
  }

  /// Puts text in the command box, and only there. False when the box is
  /// not showing: a program has the keyboard, and gets nothing.
  bool _intoBox(String text) {
    if (!mounted || !_boxWanted) return false;
    if (text.isEmpty) return true;
    final sel = _box.selection;
    final old = _box.text;
    final from = sel.isValid ? sel.start : old.length, to = sel.isValid ? sel.end : old.length;
    _box.value = TextEditingValue(
      text: old.replaceRange(from, to, text),
      selection: TextSelection.collapsed(offset: from + text.length),
    );
    _boxFocus.requestFocus();
    return true;
  }

  void _copyText(String? text, String said) {
    if (text == null || text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    core.notes.show(said);
  }

  // ------------------------------------------------------------ mouse

  (int, int, bool) _cell(Offset at, int rows, TermMetrics m) {
    final row = math.min(math.max(0, (at.dy / m.cellH).floor()), math.max(0, rows - 1));
    final x = at.dx / m.cellW;
    final col = math.min(math.max(0, x.floor()), math.max(0, (term.frame?.columns ?? _cols) - 1));
    return (row, col, x - x.floorToDouble() > .5);
  }

  static rs.MouseButton _button(int buttons) {
    if (buttons & kSecondaryMouseButton != 0) return rs.MouseButton.right;
    if (buttons & kMiddleMouseButton != 0) return rs.MouseButton.middle;
    return rs.MouseButton.left;
  }

  bool _isLive(int? block, rs.Frame f) => block == null || block == f.cursor?.block || term.block(block)?.phase != rs.BlockPhase.done;

  void _report(rs.MouseKind kind, rs.MouseButton button, int row, int col, int rows, rs.Frame f) {
    final keys = HardwareKeyboard.instance;
    rs.termMouse(
      id: id,
      kind: kind,
      button: button,
      ctrl: keys.isControlPressed,
      alt: keys.isAltPressed,
      shift: keys.isShiftPressed,
      column: col,
      line: math.max(0, row - math.max(0, rows - f.lines)),
    );
  }

  void _down(int? block, int rows, PointerDownEvent e) {
    final f = term.frame, m = _cache?.metrics;
    if (f == null || m == null) return;
    _takeFocus();
    final (row, col, right) = _cell(e.localPosition, rows, m);
    final keys = HardwareKeyboard.instance;
    if (f.mouseClicks && _isLive(block, f) && !keys.isShiftPressed) {
      // ⌘-click opens a web address, even when the program has the mouse.
      if (_linkKey && e.buttons & kPrimaryMouseButton != 0) {
        final link = _onLink(block, row, col) ? _link : null;
        if (link != null) {
          if (link.url) _openLink(link);
        } else {
          rs.termLinkAt(id: id, block: block, row: row, col: col).then((link) {
            if (mounted && link != null && link.url) openWebLink(link.path);
          }, onError: (Object _) {});
        }
        return;
      }
      // The running program asked for the mouse: it gets the click.
      _menuPointer = e.pointer;
      _reporting = true;
      _downButton = _button(e.buttons);
      _report(rs.MouseKind.press, _downButton, row, col, rows, f);
      return;
    }
    // A right click opens the menu. Pasting on a right click is for the
    // command box only.
    if (e.buttons & kSecondaryMouseButton != 0) {
      _menuFor(e, block);
      return;
    }
    if (e.buttons & kPrimaryMouseButton == 0) return;
    final now = DateTime.now();
    final again = now.difference(_lastDown) < const Duration(milliseconds: 400) && (e.position - _lastDownAt).distance < 6;
    _clicks = again ? _clicks + 1 : 1;
    _lastDown = now;
    _lastDownAt = e.position;
    _dragging = true;
    _moved = _clicks > 1;
    _downCell = (row, col, right);
    // A plain click on a file or folder name opens it, unless it turns into a drag.
    _linkPress = _clicks == 1 && !keys.isShiftPressed && !keys.isAltPressed && _onLink(block, row, col) ? _link : null;
    final sel = f.selection;
    if (keys.isShiftPressed && sel != null && sel.block == block) {
      rs.termSelectUpdate(id: id, row: row, col: col, rightHalf: right);
      _moved = true;
      return;
    }
    final kind = keys.isAltPressed
        ? rs.SelectKind.box
        : switch (_clicks % 3) {
            2 => rs.SelectKind.word,
            0 => rs.SelectKind.line,
            _ => rs.SelectKind.simple,
          };
    rs.termSelectStart(id: id, block: block, row: row, col: col, rightHalf: right, kind: kind);
  }

  void _move(int rows, PointerMoveEvent e) {
    final f = term.frame, m = _cache?.metrics;
    if (f == null || m == null) return;
    final (row, col, right) = _cell(e.localPosition, rows, m);
    if (_reporting) {
      if (f.mouseMotion) _report(rs.MouseKind.motion, _downButton, row, col, rows, f);
    } else if (_dragging) {
      // A shaky click stays a click: only leaving the cell half makes a drag.
      if (_moved || (row, col, right) != _downCell) {
        _moved = true;
        rs.termSelectUpdate(id: id, row: row, col: col, rightHalf: right);
        _dragEdge(e.position, e.position - e.localPosition, rows);
      }
    }
  }

  /// Dragging a selection past the top or bottom of the view scrolls, a
  /// line at a time, for as long as the mouse stays out there.
  void _dragEdge(Offset at, Offset origin, int rows) {
    _edgeAt = at;
    _edgeOrigin = origin;
    _edgeRows = rows;
    if (_edgeBy() == 0) {
      _edgeTimer?.cancel();
      _edgeTimer = null;
      return;
    }
    if (_edgeTimer != null) return;
    _edgeTimer = Timer.periodic(const Duration(milliseconds: 45), (_) => _edgeStep());
    _edgeStep();
  }

  /// Up (-1), down (1) or no need to scroll (0), for where the mouse is now.
  int _edgeBy() {
    final box = _viewport.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !_scroll.hasClients) return 0;
    final top = box.localToGlobal(Offset.zero).dy;
    if (_edgeAt.dy < top) return -1;
    if (_edgeAt.dy > top + box.size.height) return 1;
    return 0;
  }

  void _edgeStep() {
    final by = _edgeBy(), m = _cache?.metrics;
    if (!mounted || !_dragging || by == 0 || m == null) {
      _edgeTimer?.cancel();
      _edgeTimer = null;
      return;
    }
    final p = _scroll.position;
    final from = p.pixels;
    p.jumpTo((from + by * m.cellH).clamp(p.minScrollExtent, p.maxScrollExtent));
    // The text moved under the mouse: the selection follows it.
    _edgeOrigin -= Offset(0, p.pixels - from);
    final (row, col, right) = _cell(_edgeAt - _edgeOrigin, _edgeRows, m);
    rs.termSelectUpdate(id: id, row: row, col: col, rightHalf: right);
  }

  void _up(int rows, PointerUpEvent e) {
    final f = term.frame, m = _cache?.metrics;
    if (f == null || m == null) return;
    if (_reporting) {
      final (row, col, _) = _cell(e.localPosition, rows, m);
      _report(rs.MouseKind.release, _downButton, row, col, rows, f);
    } else if (_dragging) {
      final pressed = _linkPress;
      if (!_moved) {
        rs.termSelectClear(id: id);
        if (pressed != null && identical(pressed, _link)) _openLink(pressed);
      } else if (core.settings.flag('copyOnSelect')) {
        _copy();
      }
    }
    _linkPress = null;
    _dragging = _reporting = false;
    _edgeTimer?.cancel();
    _edgeTimer = null;
  }

  /// The mouse moves with no button down. A program that asked to hear of
  /// every move is told.
  void _hover(int? block, int rows, PointerHoverEvent e) {
    final f = term.frame, m = _cache?.metrics;
    if (f != null && m != null && f.mouseHover && _isLive(block, f)) {
      final (row, col, _) = _cell(e.localPosition, rows, m);
      // Told once per cell, not for every pixel.
      if ((row, col) != _hoverCell) _report(rs.MouseKind.motion, rs.MouseButton.none, row, col, rows, f);
      _hoverCell = (row, col);
    }
    _hoverLink(block, rows, e.localPosition);
  }

  /// The wheel, for a program that fills the screen: it gets wheel steps
  /// if it asked for the mouse, else arrow keys.
  void _wheel(double dy, Offset at) {
    final f = term.frame, m = _cache?.metrics;
    if (f == null || m == null) return;
    _wheelCarry += dy;
    final steps = (_wheelCarry / m.cellH).truncate();
    if (steps == 0) return;
    _wheelCarry -= steps * m.cellH;
    final (row, col, _) = _cell(at - const Offset(_padX, _padY), f.lines, m);
    for (var i = 0; i < steps.abs().clamp(0, 12); i++) {
      if (f.mouseClicks) {
        _report(rs.MouseKind.press, steps < 0 ? rs.MouseButton.wheelUp : rs.MouseButton.wheelDown, row, col, f.lines, f);
      } else if (f.altScroll) {
        // It asked for arrow keys from the wheel.
        rs.termKey(id: id, key: steps < 0 ? 'up' : 'down', ctrl: false, alt: false, shift: false, meta: false);
      }
    }
  }

  /// The wheel goes to the program, not the history. Shift keeps it for
  /// the history.
  bool get _programScrolls {
    final f = term.frame;
    return f != null && (f.altScreen || f.mouseClicks) && !HardwareKeyboard.instance.isShiftPressed;
  }

  /// A right click anywhere on the panel opens the menu, once per click.
  void _menuFor(PointerDownEvent e, int? block) {
    if (e.buttons & kSecondaryMouseButton == 0 || _menuPointer == e.pointer) return;
    _menuPointer = e.pointer;
    _takeFocus();
    _menu(e.position, block);
  }

  void _menu(Offset at, int? block) {
    final f = term.frame;
    final hasSelection = _hasSelection;
    final b = block == null ? null : term.block(block);
    final ran = f != null && f.showsBlocks && term.blocks.any((b) => !b.startup);
    final live = !term.replay;
    void split(Axis axis, {bool before = false}) {
      final tab = widget.tab;
      if (tab == null) return;
      tab.focus(term);
      core.work.split(axis, before: before);
    }

    showPopMenu(
      context,
      at: at,
      items: [
        MenuEntry(
          'Copy',
          icon: LucideIcons300.copy,
          hint: os.shortcutLabel('C', shift: !os.isMac),
          onTap: hasSelection ? _copy : null,
        ),
        MenuEntry(
          'Paste',
          icon: LucideIcons300.clipboard,
          hint: os.shortcutLabel('V', shift: !os.isMac),
          onTap: _paste,
        ),
        MenuEntry(
          'Select all',
          hint: os.shortcutLabel('A', shift: !os.isMac),
          onTap: _selectAll,
        ),
        if (hasSelection) ...[
          MenuEntry.divider,
          MenuEntry(
            'Add to New Note',
            icon: LucideIcons300.stickyNote,
            hint: quickNoteLabel,
            onTap: () => quickNote(quote: rs.termSelectionText(id: id)),
          ),
          // The notes in sight here: floating, or on this server or folder.
          for (final note in stickies.near(stickies.placeOf(term)).take(3))
            MenuEntry(
              'Add to "${note.line}"',
              onTap: () {
                final picked = rs.termSelectionText(id: id);
                if (picked != null) stickies.addQuote(note, picked);
              },
            ),
        ],
        if (b != null && !b.startup) ...[
          MenuEntry.divider,
          MenuEntry('Copy command', onTap: () => _copyText(b.command, 'Command copied')),
          MenuEntry(
            'Copy output',
            onTap: () => _copyText(rs.termBlockText(id: id, block: b.id), 'Output copied'),
          ),
        ],
        // On the Mac these are in the menu bar too.
        if (ran) ...[
          MenuEntry.divider,
          MenuEntry('Copy Last Command', onTap: () => _command(TermCommand.copyLastCommand)),
          MenuEntry('Copy Last Output', onTap: () => _command(TermCommand.copyLastOutput)),
        ],
        MenuEntry.divider,
        MenuEntry(
          'Scroll to Top',
          hint: os.shortcutLabel(os.isMac ? '↖' : 'Home', shift: !os.isMac),
          onTap: () => _command(TermCommand.scrollTop),
        ),
        MenuEntry(
          'Scroll to Bottom',
          hint: os.shortcutLabel(os.isMac ? '↘' : 'End', shift: !os.isMac),
          onTap: () => _command(TermCommand.scrollBottom),
        ),
        MenuEntry.divider,
        MenuEntry(
          'Find…',
          icon: LucideIcons300.search,
          hint: os.shortcutLabel('F', shift: !os.isMac),
          onTap: _openFind,
        ),
        if (live && widget.tab != null) ...[
          MenuEntry.divider,
          MenuEntry('Split Right', icon: LucideIcons300.columns2, onTap: () => split(Axis.horizontal)),
          MenuEntry('Split Left', onTap: () => split(Axis.horizontal, before: true)),
          MenuEntry('Split Down', icon: LucideIcons300.rows2, onTap: () => split(Axis.vertical)),
          MenuEntry('Split Up', onTap: () => split(Axis.vertical, before: true)),
        ],
        MenuEntry.divider,
        MenuEntry(
          'Clear',
          icon: LucideIcons300.eraser,
          hint: os.shortcutLabel('K', shift: !os.isMac),
          onTap: () => rs.termClear(id: id),
        ),
      ],
    );
  }

  // ------------------------------------------------------------ folder and branch lists

  /// Opens the list for a chip, or closes it when it is open already.
  void _togglePick(rs.PickKind kind) {
    if (_pick == kind) return _closePick();
    // The lists run commands: only at the prompt.
    if (!_atPrompt) return;
    final round = ++_pickRound;
    _pickText = '';
    _pickInput.clear();
    setState(() {
      _pick = kind;
      _pickAsk = null;
      _pickInfo = null;
      _pickRead = false;
      _pickRows = const [];
      _pickAt = 0;
      _choices = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pick != null) _pickFocus.requestFocus();
    });
    rs
        .termPickOpen(id: id, kind: kind)
        .then(
          (info) {
            if (!mounted || round != _pickRound) return;
            _pickInfo = info;
            _pickRead = true;
            _fillPick();
          },
          onError: (Object _) {
            if (!mounted || round != _pickRound) return;
            _pickRead = true;
            _fillPick();
          },
        );
  }

  void _closePick({bool focus = true}) {
    if (_pick == null) return;
    _pickRound++;
    rs.termPickClose(id: id);
    setState(() {
      _pick = null;
      _pickAsk = null;
      _pickRows = const [];
    });
    if (focus) (_boxWanted ? _boxFocus : _focus).requestFocus();
  }

  void _pickTyped() {
    if (_pick == null || _pickInput.text == _pickText) return;
    _pickText = _pickInput.text;
    _pickAt = 0;
    _fillPick();
    if (_pickScroll.hasClients) _pickScroll.jumpTo(0);
  }

  void _fillPick() {
    if (!mounted || _pick == null) return;
    setState(() {
      _pickRows = _pickInfo == null ? const [] : rs.termPickRows(id: id, typed: _pickInput.text, asking: _pickAsk);
      _pickAt = _pickRows.isEmpty ? 0 : _pickAt.clamp(0, _pickRows.length - 1);
    });
  }

  void _pickStep(int by) {
    if (_pickRows.isEmpty) return;
    setState(() => _pickAt = (_pickAt + by) % _pickRows.length);
    if (!_pickScroll.hasClients) return;
    final top = _pickAt * _pickRowH, p = _pickScroll.position;
    if (top < p.pixels) {
      _pickScroll.jumpTo(top);
    } else if (top + _pickRowH > p.pixels + p.viewportDimension - 8) {
      _pickScroll.jumpTo(top + _pickRowH - p.viewportDimension + 8);
    }
  }

  /// Does what a row is for: goes to a folder, takes a file's name, switches
  /// branch, or asks for a message or a name.
  void _pickAct(rs.PickRow row) {
    switch (row.act) {
      case rs.PickAct_Run(:final command):
        _closePick();
        _runFromUi(command);
      case rs.PickAct_Open(:final path):
        _closePick();
        _useFile(path);
      case rs.PickAct_Ask(:final ask):
        _pickAsk = ask;
        final text = ask == rs.PickAsk.rename ? (_pickInfo?.branch ?? '') : '';
        _pickText = text;
        _pickInput.value = TextEditingValue(
          text: text,
          selection: TextSelection(baseOffset: 0, extentOffset: text.length),
        );
        _pickAt = 0;
        _fillPick();
        _pickFocus.requestFocus();
      case rs.PickAct_Nothing():
        break;
    }
  }

  /// Runs a command picked with the mouse or from a list, as if it was typed.
  /// Only at the prompt, so it never goes to a program that is running.
  void _runFromUi(String command) {
    // A control character, like a new line, would run a second command.
    if (!_atPrompt || command.runes.any((c) => c < 0x20 || c == 0x7f)) return;
    rs.termRun(id: id, text: command);
    _mirror((other) => rs.termRun(id: other, text: command));
    rs.termForgetListings(id: id);
    _typed();
    _awaitCommand();
  }

  KeyEventResult _onPickKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _closePick();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _pickStep(1);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _pickStep(-1);
    } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (_pickRows.isNotEmpty) _pickAct(_pickRows[_pickAt]);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// With broadcast on, what goes to this terminal goes to the tab's
  /// others too.
  void _mirror(void Function(int id) send) {
    final others = widget.tab?.mirrors(term);
    if (others == null) return;
    others.forEach(send);
  }

  // ------------------------------------------------------------ links

  /// ⌘ on a Mac, Ctrl elsewhere. Held, a click opens a web address even
  /// when the running program has the mouse.
  bool get _linkKey => os.isMac ? HardwareKeyboard.instance.isMetaPressed : HardwareKeyboard.instance.isControlPressed;

  bool _onLink(int? block, int row, int col) {
    final link = _link;
    return link != null && link.block == block && link.row == row && col >= link.startCol && col < link.endCol;
  }

  void _clearLink() {
    _linkProbe = null;
    _linkRound++;
    if (_link != null && mounted) setState(() => _link = null);
  }

  /// Looks for a file or folder name under the mouse. The disk is checked
  /// away from the screen's thread: a path can sit on a slow drive or a server.
  void _hoverLink(int? block, int rows, Offset at) {
    final f = term.frame, m = _cache?.metrics;
    if (f == null || m == null || _dragging || _reporting) return _clearLink();
    // A running program that asked for the mouse gets it to itself, but
    // for web addresses while ⌘ is held.
    if (f.mouseClicks && _isLive(block, f) && !_linkKey) return _clearLink();
    if (at.dx < 0 || at.dy < 0 || at.dy >= rows * m.cellH) return _clearLink();
    final (row, col, _) = _cell(at, rows, m);
    if (_onLink(block, row, col)) return;
    final start = rs.termLinkWord(id: id, block: block, row: row, col: col);
    if (start == null) return _clearLink();
    final probe = (block, row, start);
    if (_linkProbe == probe) return;
    _clearLink();
    _linkProbe = probe;
    final round = _linkRound;
    rs.termLinkAt(id: id, block: block, row: row, col: col).then((link) {
      if (!mounted || round != _linkRound || link == null) return;
      setState(() => _link = link);
    }, onError: (Object _) {});
  }

  /// Opens a web address in the browser, goes into a folder with `cd`, or
  /// takes a file's name into the command box.
  void _openLink(rs.LinkDto link) {
    _clearLink();
    if (link.url) return openWebLink(link.path);
    if (link.dir) return _runFromUi(rs.termLinkCd(id: id, path: link.path));
    _useFile(link.path);
  }

  /// Shows the files of the shell's folder beside the terminals, or hides
  /// them.
  void _toggleTree() {
    _closePick();
    widget.tab?.toggleTree();
  }

  /// Opens a file named in the output or picked from a list.
  void _useFile(String path) => core.work.openFile(term, path);

  // ------------------------------------------------------------ find

  void _openFind() {
    if (!_finding) {
      // Start from the picked text, when it is a few words on one line.
      final picked = rs.termSelectionText(id: id)?.trim() ?? '';
      if (picked.isNotEmpty && picked.length <= 80 && !picked.contains('\n')) _findInput.text = picked;
      setState(() => _finding = true);
    }
    _findInput.selection = TextSelection(baseOffset: 0, extentOffset: _findInput.text.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _finding) _findFocus.requestFocus();
    });
  }

  void _closeFind() {
    _findTimer?.cancel();
    _findTimer = null;
    setState(() {
      _finding = false;
      _hits = const [];
      _hitsBy = const {};
      _hitAt = -1;
    });
    // The words stay in the box for next time, but are looked for again.
    _findText = '';
    final want = _atPrompt ? _boxFocus : _focus;
    want.requestFocus();
  }

  void _findTyped() {
    if (!_finding || _findInput.text == _findText) return;
    _search(reveal: true);
  }

  /// Looks for the words in the box. A new search starts at the newest
  /// place found; one that only follows new output stays where it is.
  void _search({required bool reveal}) {
    if (!mounted || !_finding) return;
    final fresh = _findInput.text != _findText;
    _findText = _findInput.text;
    final hits = rs.termFind(id: id, query: _findText);
    final by = <int?, List<rs.FindHit>>{};
    for (final hit in hits) {
      (by[hit.block] ??= []).add(hit);
    }
    setState(() {
      _hits = hits;
      _hitsBy = by;
      _hitAt = hits.isEmpty ? -1 : (fresh || _hitAt < 0 ? hits.length - 1 : _hitAt.clamp(0, hits.length - 1));
    });
    if (reveal && _hitAt >= 0) _reveal(_hits[_hitAt]);
  }

  /// Goes to the next place found, or with -1 to the one before. It goes
  /// round at the ends.
  void _findStep(int by) {
    if (_hits.isEmpty) return;
    setState(() => _hitAt = (_hitAt + by) % _hits.length);
    _reveal(_hits[_hitAt]);
  }

  /// Scrolls so a found place is in view. Blocks far away are not laid out
  /// yet, so this may take a few frames to get there.
  void _reveal(rs.FindHit hit, [int tries = 0]) {
    final m = _cache?.metrics;
    if (!mounted || m == null || !_scroll.hasClients || (term.frame?.altScreen ?? true)) return;
    final p = _scroll.position;
    final screen = _screens[hit.block];
    if (screen != null && screen.attached) {
      final viewport = RenderAbstractViewport.of(screen);
      final rect = Rect.fromLTWH(0, hit.startRow * m.cellH, 1, m.cellH);
      final atTop = viewport.getOffsetToReveal(screen, 0, rect: rect).offset;
      final atBottom = viewport.getOffsetToReveal(screen, 1, rect: rect).offset;
      // In view with room to spare: leave it where it is.
      if (p.pixels <= atTop - 2 * m.cellH && p.pixels >= atBottom + 2 * m.cellH) return;
      p.jumpTo(((atTop + atBottom) / 2).clamp(p.minScrollExtent, p.maxScrollExtent));
      return;
    }
    if (tries > 60) return;
    // Its block is not laid out. Step toward it and look again.
    final blocks = term.blocks;
    final want = blocks.indexWhere((b) => b.id == hit.block);
    if (want < 0) return;
    var low = blocks.length, high = -1;
    for (final id in _screens.keys) {
      final at = blocks.indexWhere((b) => b.id == id);
      if (at < 0) continue;
      low = math.min(low, at);
      high = math.max(high, at);
    }
    final up = high < 0 ? p.pixels > p.minScrollExtent : want < low;
    final next = (p.pixels + (up ? -1 : 1) * p.viewportDimension * 1.5).clamp(p.minScrollExtent, p.maxScrollExtent);
    if (next == p.pixels) return;
    p.jumpTo(next);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(hit, tries + 1));
    WidgetsBinding.instance.scheduleFrame();
  }

  KeyEventResult _onFindKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.escape) {
      _closeFind();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      // Enter goes up to older output, the way one reads back in a terminal.
      _findStep(keys.isShiftPressed ? 1 : -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f3) {
      _findStep(keys.isShiftPressed ? -1 : 1);
      return KeyEventResult.handled;
    }
    final main = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
    if (main && key == LogicalKeyboardKey.keyG) {
      _findStep(keys.isShiftPressed ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (main && key == LogicalKeyboardKey.keyF) {
      _findInput.selection = TextSelection(baseOffset: 0, extentOffset: _findInput.text.length);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ------------------------------------------------------------ layout

  /// True when the tab holds more terminals than this one.
  bool get _paned => widget.tab?.isSplit ?? false;

  TermMetrics _metrics(BuildContext context) {
    final s = core.settings;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final old = _whole;
    if (old != null && old.family == s.fontFamily && old.fontSize == s.fontSize && old.lineHeight == s.lineHeight && old.dpr == dpr) return old;
    final now = TermMetrics.measure(family: s.fontFamily, fontSize: s.fontSize, lineHeight: s.lineHeight, dpr: dpr);
    _whole = now;
    _shrunkFor = null;
    _draw(now);
    _cols = 0;
    return now;
  }

  /// Draws letters of this size from now on.
  void _draw(TermMetrics m) {
    if (_cache?.metrics == m) return;
    _cache?.dispose();
    _cache = TermPaintCache(m);
  }

  /// The letters to draw the screen with, in a pane of this size. A terminal
  /// shown on two computers has one size, that of the window in use. When it
  /// does not fit this one, all of it shows here, smaller.
  TermMetrics _drawn(rs.Frame? f, Size size, TermMetrics whole) {
    final big = f != null && _cols > 0 && (f.shared || _shrinks) && (f.columns > _cols || (f.altScreen && f.lines > _lines));
    if (!big) {
      _shrinkTimer?.cancel();
      _shrinkTimer = null;
      _shrinks = false;
      _shrunkFor = null;
    } else if (!_shrinks) {
      // Sized here, the screen follows a moment later. That is no reason to
      // change the letters back and forth.
      if (f.sizedFor != null) {
        _shrinks = true;
      } else {
        _shrinkTimer ??= Timer(const Duration(milliseconds: 250), () {
          _shrinkTimer = null;
          if (mounted) setState(() => _shrinks = true);
        });
      }
    }
    if (!_shrinks || f == null) {
      _draw(whole);
      return whole;
    }
    final wide = math.max(1.0, size.width - 2 * _padX), high = math.max(1.0, size.height - 2 * _padY);
    // Letters are measured once for a size, not for every frame.
    final pickedFor = (whole, f.columns, f.altScreen ? f.lines : 0, wide, f.altScreen ? high : 0);
    if (_shrunkFor == pickedFor) return _cache!.metrics;
    _shrunkFor = pickedFor;
    bool fits(TermMetrics m) => f.columns * m.cellW <= wide + .5 && (!f.altScreen || f.lines * m.cellH <= high + .5);
    var part = math.min(1.0, wide / (f.columns * whole.cellW));
    if (f.altScreen) part = math.min(part, high / (f.lines * whole.cellH));
    // In small steps, so sizing a window does not lay out every letter anew
    // for each pixel.
    var font = math.max(2.0, (whole.fontSize * part * 4).floorToDouble() / 4);
    final now = _cache!.metrics;
    if (now.fontSize == font && now != whole && fits(now)) return now;
    var m = TermMetrics.measure(family: whole.family, fontSize: font, lineHeight: whole.lineHeight, dpr: whole.dpr);
    while (!fits(m) && font > 2) {
      font -= .25;
      m = TermMetrics.measure(family: whole.family, fontSize: font, lineHeight: whole.lineHeight, dpr: whole.dpr);
    }
    _draw(m);
    return m;
  }

  /// Tells the core how many columns and lines fit.
  void _fit(Size size, TermMetrics m) {
    if (size.width <= 0 || size.height <= 0 || !widget.shown) return;
    final cols = math.max(2, ((size.width - 2 * _padX) / m.cellW).floor());
    final lines = math.max(1, ((size.height - 2 * _padY) / m.cellH).floor());
    if (cols == _cols && lines == _lines) return;
    _cols = cols;
    _lines = lines;
    rs.termResize(id: id, columns: cols, lines: lines, cellWidth: m.cellW, cellHeight: m.cellH);
  }

  @override
  Widget build(BuildContext context) {
    final tk = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([term, core.look, core.settings, ?widget.tab?.shape]),
      builder: (context, _) {
        final theme = core.look.theme;
        final f = term.frame;
        if (theme == null) return const SizedBox.expand();
        final pane = Pane(theme);
        final m = _metrics(context);
        final covered = f == null || f.status == rs.StatusKind.connecting || f.status == rs.StatusKind.failed;
        return DropTarget(
          enable: widget.onScreen && term.takesDrops,
          onDragEntered: (_) => setState(() => _dropOver = true),
          onDragExited: (_) => setState(() => _dropOver = false),
          onDragDone: (drop) {
            setState(() => _dropOver = false);
            term.dropped([for (final file in drop.files) file.path], openFile: (path) => core.work.openFile(term, path));
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: pane.bg,
                  borderRadius: rounded(12),
                  border: Border.all(color: _paned && widget.active ? tk.accent.withValues(alpha: .55) : tk.cardRim, width: _paned && widget.active ? 1 : .5),
                  boxShadow: tk.dark
                      ? const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 6))]
                      : const [BoxShadow(color: Color(0x12000000), blurRadius: 18, offset: Offset(0, 6))],
                ),
                // The grid is sized from the whole pane, not from what is left
                // above the command box. So the box coming and going with each
                // command never resizes the program on the other side.
                child: LayoutBuilder(
                  builder: (context, box) {
                    // The bar that names a pane takes its room from the grid.
                    final room = Size(box.maxWidth, box.maxHeight - (_paned ? _paneBarH : 0) - (term.admin ? _adminBandH : 0));
                    _fit(room, m);
                    final drawn = _drawn(f, room, m);
                    return Column(
                      children: [
                        if (_paned) _PaneBar(tab: widget.tab!, term: term, pane: pane, active: widget.active),
                        if (term.admin) _AdminBand(pane: pane, server: !term.local),
                        Expanded(
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: Focus(focusNode: _focus, child: f == null ? const SizedBox.expand() : _body(f, pane, drawn)),
                              ),
                              if (f != null && _choices != null && _atPrompt)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 6,
                                  child: _ChoiceList(
                                    menu: _choices!,
                                    at: _menuAt,
                                    pane: pane,
                                    metrics: m,
                                    scroll: _menuScroll,
                                    // Under the word being finished. 20 is the room the prompt mark takes.
                                    indent: _padX + 20 + _choices!.start * m.cellW,
                                    onPick: _take,
                                  ),
                                ),
                              if (f != null && _browse != null && _atPrompt)
                                Positioned(
                                  left: _padX - 6,
                                  right: 8,
                                  bottom: 6,
                                  child: _HistoryList(browse: _browse!, pane: pane, metrics: m, onPick: _pickHistory),
                                ),
                              if (f != null && _pick != null && _atPrompt)
                                Positioned(
                                  left: _padX - 6,
                                  bottom: 6,
                                  child: _PickPanel(
                                    kind: _pick!,
                                    asking: _pickAsk,
                                    read: _pickRead,
                                    rows: _pickRows,
                                    at: _pickAt,
                                    pane: pane,
                                    input: _pickInput,
                                    focus: _pickFocus,
                                    scroll: _pickScroll,
                                    onHover: (i) {
                                      if (_pickAt != i) setState(() => _pickAt = i);
                                    },
                                    onPick: _pickAct,
                                    onClose: _closePick,
                                  ),
                                ),
                              if (f != null && !_finding)
                                Positioned(
                                  top: 8,
                                  right: 10,
                                  child: _SizedFor(
                                    name: f.columns == _cols && f.lines == _lines ? null : f.sizedFor,
                                    onTap: () => rs.termFitHere(id: id),
                                  ),
                                ),
                              if (_finding)
                                Positioned(
                                  top: 8,
                                  right: 10,
                                  child: _FindBar(
                                    input: _findInput,
                                    focus: _findFocus,
                                    pane: pane,
                                    count: _hits.length,
                                    at: _hitAt,
                                    onStep: _findStep,
                                    onClose: _closeFind,
                                  ),
                                ),
                              Positioned.fill(
                                child: IgnorePointer(
                                  ignoring: !covered,
                                  child: Swap(
                                    duration: Motion.medium,
                                    child: covered && f != null
                                        ? _StatusCover(
                                            key: ValueKey(f.status),
                                            frame: f,
                                            label: term.label,
                                            pane: pane,
                                            onRetry: () => rs.termReconnect(id: id),
                                            onClose: () => core.work.closePane(term),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (f != null && f.showsBlocks && !term.replay) _commandBox(f, pane, m),
                        // A replay ends by itself: there is nothing to connect to again.
                        if (f != null && f.status == rs.StatusKind.closed && !term.replay)
                          _ClosedBar(
                            text: f.statusText,
                            pane: pane,
                            local: term.local,
                            onRetry: () => rs.termReconnect(id: id),
                          ),
                      ],
                    );
                  },
                ),
              ),
              // Lights up while files are dragged over the terminal.
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _dropOver && term.takesDrops ? 1 : 0,
                  duration: Motion.fast,
                  curve: Motion.smooth,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tk.accent.withValues(alpha: .10),
                      borderRadius: rounded(12),
                      border: Border.all(color: tk.accent.withValues(alpha: .8), width: 2),
                    ),
                  ),
                ),
              ),
              IgnorePointer(child: _Bell(term: term)),
              // As wide as the pane lets them be, so a narrow pane cuts nothing off.
              Positioned(
                left: 12,
                right: 12,
                bottom: 76,
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      SpotBanner(term: term),
                      _PaneNotes(term: term),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _area(int? block, int rows, Widget child) => Listener(
    onPointerDown: (e) => _down(block, rows, e),
    onPointerMove: (e) => _move(rows, e),
    onPointerUp: (e) => _up(rows, e),
    onPointerCancel: (_) => _dragging = _reporting = false,
    child: MouseRegion(
      cursor: _link != null && _link!.block == block ? SystemMouseCursors.click : SystemMouseCursors.text,
      onHover: (e) => _hover(block, rows, e),
      onExit: (_) => _clearLink(),
      child: child,
    ),
  );

  Widget _body(rs.Frame f, Pane pane, TermMetrics m) {
    final cache = _cache!;
    Widget screen(int? block, int rows, {Key? key}) => _area(
      block,
      rows,
      TermScreen(
        key: key,
        term: term,
        block: block,
        rows: rows,
        columns: f.columns,
        cache: cache,
        scroll: _scroll,
        generation: f.generation,
        cursor: f.cursor,
        selection: f.allSelected && block != null
            ? rs.SelectionView(block: block, startRow: 0, startCol: 0, endRow: rows - 1, endCol: f.columns - 1, isBlock: false)
            : f.selection,
        selectionColor: pane.selection,
        cursorColor: pane.cursor,
        background: pane.bg,
        focused: _focus.hasFocus,
        blink: _blink,
        composing: f.cursor?.block == block ? _composing : '',
        screens: _screens,
        hits: _hitsBy[block] ?? const [],
        hit: _hitAt >= 0 ? _hits[_hitAt] : null,
        hitColor: pane.warn.withValues(alpha: .30),
        hitNowColor: pane.warn.withValues(alpha: .72),
        link: _link != null && _link!.block == block ? _link : null,
        linkColor: pane.fg.withValues(alpha: .85),
      ),
    );

    final List<Widget> slivers;
    if (f.altScreen) {
      slivers = const [];
    } else if (f.showsBlocks) {
      final blocks = term.blocks;
      slivers = [
        SliverPadding(
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          sliver: SliverList.builder(
            itemCount: blocks.length,
            itemBuilder: (context, i) {
              final b = blocks[i];
              final fresh = _seen.add(b.id) && i == blocks.length - 1 && blocks.length > 1;
              final live = b.id == f.cursor?.block;
              return _BlockView(
                key: ValueKey(b.id),
                block: b,
                first: i == 0,
                fresh: fresh,
                pane: pane,
                metrics: m,
                started: term.started[b.id],
                onMenu: (e) => _menuFor(e, b.id),
                onCopy: () => _copyText(rs.termBlockText(id: id, block: b.id), 'Output copied'),
                onAgain: () => rs.termRun(id: id, text: b.command),
                canRun: f.atPrompt,
                child: b.rows > 0 ? screen(b.id, b.rows, key: live ? _liveKey : null) : null,
              );
            },
          ),
        ),
      ];
    } else {
      slivers = [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: _padX, vertical: _padY),
          sliver: SliverToBoxAdapter(child: screen(null, f.mainRows, key: _liveKey)),
        ),
      ];
    }
    return Listener(
      key: _viewport,
      // A right click on empty space opens the menu too.
      onPointerDown: (e) => _menuFor(e, null),
      onPointerSignal: (e) {
        if (e is! PointerScrollEvent) return;
        if (_programScrolls) {
          GestureBinding.instance.pointerSignalResolver.register(e, (e) => _wheel((e as PointerScrollEvent).scrollDelta.dy, e.localPosition));
        } else if (HardwareKeyboard.instance.isShiftPressed && _scroll.hasClients) {
          // Shift turns the wheel sideways on some systems. Here it still
          // scrolls the history.
          final by = e.scrollDelta.dy != 0 ? e.scrollDelta.dy : e.scrollDelta.dx;
          GestureBinding.instance.pointerSignalResolver.register(e, (_) => _scroll.position.pointerScroll(by));
        }
      },
      onPointerPanZoomUpdate: (e) {
        if (_programScrolls) _wheel(-e.panDelta.dy, e.localPosition);
      },
      // A program that fills the screen has no history to scroll: its rows
      // sit at the top, with no scroll offset left over from the blocks.
      child: f.altScreen
          ? ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minHeight: 0,
                maxHeight: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _padX, vertical: _padY),
                  child: screen(null, f.lines, key: _liveKey),
                ),
              ),
            )
          : CustomScrollView(controller: _scroll, physics: const FollowPhysics(), slivers: slivers),
    );
  }

  Widget _commandBox(rs.Frame f, Pane pane, TermMetrics m) {
    final mono = TextStyle(
      fontFamily: m.family,
      fontFamilyFallback: os.monoFontFallback,
      fontSize: m.fontSize,
      height: 1.4,
      color: pane.fg,
      fontFeatures: const [FontFeature.disable('liga'), FontFeature.disable('calt')],
    );
    final closed = f.status == rs.StatusKind.closed;
    final input = f.atPrompt;
    final status = TextStyle(fontSize: 12 * context.tk.uiScale, height: 1.2, color: pane.faint);
    final asking = input && _askMode;
    final ask = _ask;
    return AnimatedSize(
      duration: Motion.medium,
      curve: Motion.smooth,
      alignment: Alignment.topCenter,
      child: closed
          ? const SizedBox(width: double.infinity)
          : Container(
              width: double.infinity,
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: pane.line)),
              ),
              padding: const EdgeInsets.fromLTRB(_padX, 9, _padX, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedSize(
                    duration: Motion.fast,
                    curve: Motion.smooth,
                    alignment: Alignment.bottomCenter,
                    child: _voiceOffer && input
                        ? VoiceOffer(pane: pane, onClose: () => setState(() => _voiceOffer = false), onStart: _toggleVoice)
                        : const SizedBox(width: double.infinity),
                  ),
                  // The answer to a question asked with `>`.
                  if (ask != null && input)
                    AskCard(ask: ask, pane: pane, mono: mono, onRun: _askRun, onBox: _askToBox, onCopy: _askCopy, onAgain: _askAgain, onClose: _askClose),
                  AnimatedSize(
                    duration: Motion.fast,
                    curve: Motion.smooth,
                    alignment: Alignment.topCenter,
                    // No cross-fade here: two command boxes at once would share
                    // one controller.
                    child: input
                        ? Listener(
                            onPointerDown: (e) {
                              // Paste on right click is for the command box.
                              if (e.buttons & kSecondaryMouseButton != 0 && core.settings.flag('pasteOnRightClick')) _pasteAt(_box.selection);
                            },
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: EdgeInsets.only(top: (m.fontSize * 1.4 - 13) / 2, right: 7),
                                  // A question shows the mark for asking, the same size, so nothing moves.
                                  // With administrator rights the mark is root's #.
                                  child: asking
                                      ? FilledIcon(FilledShape.spark, size: 13, color: pane.accent)
                                      : Icon(
                                          term.admin ? LucideIcons300.hash : LucideIcons300.chevronRight,
                                          size: 13,
                                          color: _boxFocus.hasFocus ? pane.accent : pane.faint,
                                        ),
                                ),
                                Expanded(
                                  child: Stack(
                                    children: [
                                      // The grey rest of a past command, right after what is typed.
                                      if (_ghostShows)
                                        Positioned.fill(
                                          child: IgnorePointer(
                                            child: Text.rich(
                                              TextSpan(
                                                children: [
                                                  TextSpan(
                                                    text: _box.text,
                                                    style: mono.copyWith(color: const Color(0x00000000)),
                                                  ),
                                                  TextSpan(
                                                    text: _ghost,
                                                    style: mono.copyWith(color: pane.faint),
                                                  ),
                                                ],
                                              ),
                                              maxLines: 1,
                                              softWrap: false,
                                              overflow: TextOverflow.clip,
                                            ),
                                          ),
                                        ),
                                      TextField(
                                        controller: _box,
                                        focusNode: _boxFocus,
                                        // A click on a button elsewhere must not take the keyboard
                                        // away from the terminal. Another field takes it by itself.
                                        onTapOutside: (_) {},
                                        // With paste on right click, a right click pastes and shows no menu.
                                        contextMenuBuilder: core.settings.flag('pasteOnRightClick') ? null : _boxMenu,
                                        minLines: 1,
                                        maxLines: 8,
                                        style: mono,
                                        cursorColor: pane.cursor,
                                        cursorWidth: 1.5,
                                        autocorrect: false,
                                        enableSuggestions: false,
                                        smartDashesType: SmartDashesType.disabled,
                                        smartQuotesType: SmartQuotesType.disabled,
                                        decoration: InputDecoration(
                                          isCollapsed: true,
                                          border: InputBorder.none,
                                          hintText: 'Run a command',
                                          hintStyle: mono.copyWith(color: pane.faint),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (asking) ...[
                                  const SizedBox(width: 12),
                                  AskKey('↩', 'Ask', pane: pane),
                                  const SizedBox(width: 12),
                                  AskKey('esc', 'Run as shell', pane: pane),
                                ] else if (askAi.ready && _box.text.isEmpty && ask == null) ...[
                                  // An empty box says how to ask.
                                  const SizedBox(width: 12),
                                  AskKey('>', 'Ask AI', pane: pane),
                                ],
                              ],
                            ),
                          )
                        : SizedBox(
                            width: double.infinity,
                            height: m.fontSize * 1.4,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              // Fades in a moment late, so a quick command
                              // does not flash it.
                              child: TweenAnimationBuilder<double>(
                                key: ValueKey(f.running),
                                tween: Tween(begin: 0, end: 1),
                                duration: Motion.of(300),
                                curve: const Interval(.45, 1, curve: Motion.smooth),
                                builder: (context, v, child) => Opacity(opacity: v, child: child),
                                child: Text(
                                  f.running ? 'Running · keys go to the program · Ctrl+C stops it' : 'Starting shell…',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: status,
                                ),
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 7),
                  // Under the box: where it runs, and the mic at the end. A
                  // long folder can't push the box around. The chips stay
                  // while a command runs.
                  Stack(
                    children: [
                      // Kept in place while a question is typed, so the box does not move.
                      Visibility(
                        visible: !asking,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: _PromptLine(
                          frame: f,
                          pane: pane,
                          mic: MicChip(term: id, pane: pane, offer: _voiceOffer, onTap: _toggleVoice),
                          open: _pick,
                          onPick: _togglePick,
                          tree: widget.tab?.tree,
                          onTree: _toggleTree,
                          // Git on this computer reads the changes, so a server's are not shown.
                          onChanges: term.local && f.cwd != null ? () => core.work.openChanges(f.cwd!) : null,
                        ),
                      ),
                      // What leaves this computer with a question.
                      if (asking)
                        Positioned.fill(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '${askAi.model} gets your question, the system, the shell and the folder path. Never your output.',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: status.copyWith(color: pane.dim),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

const _adminBandH = 28.0;

/// Across the top of a terminal with administrator rights, so it is never
/// taken for an ordinary one.
class _AdminBand extends StatelessWidget {
  const _AdminBand({required this.pane, required this.server});
  final Pane pane;

  /// The shell is root's on a server, not on this computer.
  final bool server;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final style = TextStyle(fontSize: 12 * t.uiScale, height: 1.2, color: pane.fg.withValues(alpha: .92));
    return Container(
      key: const Key('admin-band'),
      height: _adminBandH,
      width: double.infinity,
      color: pane.fill2,
      padding: const EdgeInsets.symmetric(horizontal: _padX),
      child: Row(
        children: [
          FilledIcon(FilledShape.shield, size: 12, color: pane.fg),
          const SizedBox(width: 8),
          Text(server ? 'Root' : 'Administrator', style: style.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              server ? 'Commands here can change the whole server.' : 'Commands here can change the whole computer.',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(color: pane.dim),
            ),
          ),
        ],
      ),
    );
  }
}

/// The small bar for finding text in what the terminal shows.
/// The bell: a ring of color around the terminal that fades at once, or
/// the system's sound, as Settings says.
class _Bell extends StatefulWidget {
  const _Bell({required this.term});
  final TermController term;

  @override
  State<_Bell> createState() => _BellState();
}

class _BellState extends State<_Bell> with SingleTickerProviderStateMixin {
  // It rests at its end, where nothing shows.
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 320), value: 1);
  late final _opacity = ReverseAnimation(CurvedAnimation(parent: _fade, curve: Motion.smooth));

  @override
  void initState() {
    super.initState();
    widget.term.bell.addListener(_rang);
  }

  @override
  void didUpdateWidget(_Bell old) {
    super.didUpdateWidget(old);
    if (old.term != widget.term) {
      old.term.bell.removeListener(_rang);
      widget.term.bell.addListener(_rang);
    }
  }

  @override
  void dispose() {
    widget.term.bell.removeListener(_rang);
    _fade.dispose();
    super.dispose();
  }

  void _rang() {
    switch (core.settings.text('bell', 'visual')) {
      case 'off':
        break;
      case 'sound':
        // A test must not make this computer beep.
        if (!core.testing) SystemSound.play(SystemSoundType.alert);
      default:
        _fade.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tk = context.tk;
    return FadeTransition(
      opacity: _opacity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: rounded(12),
          border: Border.all(color: tk.warn.withValues(alpha: .75), width: 2),
        ),
      ),
    );
  }
}

class _FindBar extends StatelessWidget {
  const _FindBar({
    required this.input,
    required this.focus,
    required this.pane,
    required this.count,
    required this.at,
    required this.onStep,
    required this.onClose,
  });
  final TextEditingController input;
  final FocusNode focus;
  final Pane pane;

  /// How many places were found, and which one the search is on.
  final int count, at;
  final void Function(int by) onStep;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final style = TextStyle(fontSize: 13 * t.uiScale, height: 1.25, color: pane.fg);
    final said = input.text.isEmpty ? '' : (count == 0 ? 'No results' : '${at + 1} of ${count >= 2000 ? '2000+' : count}');
    Widget button(IconData icon, String label, VoidCallback? onTap) => Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 600),
      child: Pressable(
        onTap: onTap,
        radius: 6,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.of(100),
          curve: Motion.smooth,
          width: 24,
          height: 24,
          decoration: BoxDecoration(color: s.hovered && onTap != null ? pane.fill2 : const Color(0x00000000), borderRadius: BorderRadius.circular(6)),
          child: Icon(icon, size: 14, color: onTap == null ? pane.faint.withValues(alpha: .5) : pane.dim),
        ),
      ),
    );
    return Material(
      type: MaterialType.transparency,
      child: Container(
        height: 34,
        padding: const EdgeInsets.only(left: 10, right: 5),
        decoration: BoxDecoration(
          color: Color.alphaBlend(pane.fg.withValues(alpha: .08), pane.bg),
          borderRadius: rounded(9),
          border: Border.all(color: pane.fg.withValues(alpha: .14), width: .5),
          boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 20, offset: Offset(0, 8))],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons300.search, size: 13, color: pane.faint),
            const SizedBox(width: 7),
            SizedBox(
              width: 190,
              child: TextField(
                controller: input,
                focusNode: focus,
                style: style,
                cursorColor: pane.accent,
                cursorWidth: 1.5,
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: 'Find',
                  hintStyle: style.copyWith(color: pane.faint),
                ),
              ),
            ),
            if (said.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(
                said,
                style: TextStyle(fontSize: 11.5 * t.uiScale, color: count == 0 ? pane.bad : pane.faint, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
            const SizedBox(width: 6),
            button(LucideIcons300.chevronUp, 'Older (Enter)', count > 0 ? () => onStep(-1) : null),
            button(LucideIcons300.chevronDown, 'Newer (Shift+Enter)', count > 0 ? () => onStep(1) : null),
            button(LucideIcons300.x, 'Close (Esc)', onClose),
          ],
        ),
      ),
    ).pop(origin: Alignment.topRight);
  }
}

const double _choiceH = 24;

/// Ways to finish the word being typed, in a small list over the command box.
/// A past command, and when it ran if that is known (seconds since 1970).
class _Past {
  const _Past(this.command, this.time);
  final String command;
  final int? time;
}

/// Up and Down walking the past commands.
class _Browse {
  _Browse(this.entries, this.draft);

  /// Matching commands, newest first.
  final List<_Past> entries;
  int at = 0;

  /// What was typed before, put back after the newest entry.
  final String draft;
}

/// How long ago a time was, in a few words.
String _ago(int time) {
  // Some shells write it in milliseconds.
  final secs = time > 10000000000 ? time ~/ 1000 : time;
  final passed = DateTime.now().millisecondsSinceEpoch ~/ 1000 - secs;
  if (passed < 60) return 'just now';
  if (passed < 3600) return '${passed ~/ 60} min ago';
  if (passed < 86400) return '${passed ~/ 3600} h ago';
  if (passed < 172800) return '1 day ago';
  return '${passed ~/ 86400} days ago';
}

/// The past commands Up opened, over the command box: the oldest at the
/// top, the newest at the bottom, next to the box.
class _HistoryList extends StatelessWidget {
  const _HistoryList({required this.browse, required this.pane, required this.metrics, required this.onPick});
  final _Browse browse;
  final Pane pane;
  final TermMetrics metrics;
  final ValueChanged<int> onPick;

  static const _rows = 8;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final entries = browse.entries;
    final bottom = math.max(0, browse.at - (_rows - 1));
    final top = math.min(entries.length, bottom + _rows);
    final style = TextStyle(
      fontFamily: metrics.family,
      fontFamilyFallback: os.monoFontFallback,
      fontSize: metrics.fontSize,
      height: 1.2,
      color: pane.fg,
      fontFeatures: const [FontFeature.disable('liga'), FontFeature.disable('calt')],
    );
    final small = TextStyle(fontSize: 10.5 * t.uiScale, color: pane.faint, fontFeatures: const [FontFeature.tabularFigures()]);
    return Align(
      alignment: Alignment.bottomLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Color.alphaBlend(pane.fg.withValues(alpha: .07), pane.bg),
            borderRadius: rounded(9),
            border: Border.all(color: pane.fg.withValues(alpha: .13), width: .5),
            boxShadow: const [BoxShadow(color: Color(0x47000000), blurRadius: 22, offset: Offset(0, 8))],
          ),
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(7, 3, 7, 4),
                child: Text('HISTORY', style: small.copyWith(fontWeight: FontWeight.w600, letterSpacing: .6)),
              ),
              for (var i = top - 1; i >= bottom; i--)
                SizedBox(
                  height: _choiceH,
                  child: Pressable(
                    onTap: () => onPick(i),
                    radius: 6,
                    builder: (context, s) {
                      final past = entries[i];
                      final lines = past.command.split('\n');
                      return AnimatedContainer(
                        duration: Motion.of(80),
                        curve: Motion.smooth,
                        padding: const EdgeInsets.symmetric(horizontal: 7),
                        decoration: BoxDecoration(
                          color: i == browse.at ? pane.accent.withValues(alpha: .30) : (s.hovered ? pane.fill2 : const Color(0x00000000)),
                          borderRadius: rounded(6),
                        ),
                        child: Row(
                          children: [
                            Icon(LucideIcons300.squareTerminal, size: 13, color: pane.faint),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(lines.length > 1 ? '${lines.first} …' : past.command, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                            if (past.time != null) ...[const SizedBox(width: 10), Text(_ago(past.time!), style: small)],
                          ],
                        ),
                      );
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(7, 5, 7, 3),
                child: Text('↑ ↓ to move · Enter to run · Esc to close', style: small),
              ),
            ],
          ),
        ),
      ).pop(origin: Alignment.bottomLeft),
    );
  }
}

class _ChoiceList extends StatelessWidget {
  const _ChoiceList({
    required this.menu,
    required this.at,
    required this.pane,
    required this.metrics,
    required this.scroll,
    required this.indent,
    required this.onPick,
  });
  final rs.CompletionDto menu;
  final int at;
  final Pane pane;
  final TermMetrics metrics;
  final ScrollController scroll;
  final double indent;
  final void Function(rs.ChoiceDto) onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final choices = menu.choices;
    var longest = 0;
    for (final c in choices) {
      if (c.label.length > longest) longest = c.label.length;
    }
    final style = TextStyle(
      fontFamily: metrics.family,
      fontFamilyFallback: os.monoFontFallback,
      fontSize: metrics.fontSize,
      height: 1.2,
      color: pane.fg,
      fontFeatures: const [FontFeature.disable('liga'), FontFeature.disable('calt')],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final width = (longest * metrics.cellW + 78).clamp(180.0, math.max(180.0, math.min(460.0, box.maxWidth - 16))).toDouble();
        final left = (indent - 30).clamp(8.0, math.max(8.0, box.maxWidth - width - 8)).toDouble();
        final rows = math.min(choices.length, 8);
        return Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: EdgeInsets.only(left: left),
            child: Container(
              width: width,
              height: rows * _choiceH + 8,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Color.alphaBlend(pane.fg.withValues(alpha: .07), pane.bg),
                borderRadius: rounded(9),
                border: Border.all(color: pane.fg.withValues(alpha: .13), width: .5),
                boxShadow: const [BoxShadow(color: Color(0x47000000), blurRadius: 22, offset: Offset(0, 8))],
              ),
              child: ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.all(4),
                itemExtent: _choiceH,
                itemCount: choices.length,
                itemBuilder: (context, i) {
                  final c = choices[i];
                  final on = i == at;
                  return Pressable(
                    onTap: () => onPick(c),
                    radius: 6,
                    builder: (context, s) => AnimatedContainer(
                      duration: Motion.of(80),
                      curve: Motion.smooth,
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      decoration: BoxDecoration(
                        color: on ? pane.accent.withValues(alpha: .30) : (s.hovered ? pane.fill2 : const Color(0x00000000)),
                        borderRadius: rounded(6),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            c.recent ? LucideIcons300.history : (c.dir ? LucideIcons300.folder : LucideIcons300.chevronRight),
                            size: 13,
                            color: c.dir ? pane.accent : pane.faint,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(c.label, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                          if (c.recent)
                            Text(
                              'recent',
                              style: TextStyle(fontSize: 10.5 * t.uiScale, color: pane.faint),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ).pop(origin: Alignment.bottomLeft);
      },
    );
  }
}

/// Where the shell is: folder, branch and what changed.
class _PromptLine extends StatelessWidget {
  const _PromptLine({
    required this.frame,
    required this.pane,
    required this.mic,
    required this.open,
    required this.onPick,
    required this.tree,
    required this.onTree,
    required this.onChanges,
  });
  final rs.Frame frame;
  final Pane pane;

  /// The voice typing button, at the end of the chips.
  final Widget mic;

  /// Shows the changes not committed yet. Null when they can't be read.
  final VoidCallback? onChanges;

  /// Whether the files show beside the terminal. Null when there is no
  /// room for them: the terminal is not in a tab.
  final bool? tree;
  final VoidCallback onTree;

  /// The list that is open now, and what opens or closes one.
  final rs.PickKind? open;
  final ValueChanged<rs.PickKind> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final style = TextStyle(fontSize: 11.5 * t.uiScale, height: 1.2, color: pane.dim, letterSpacing: sfTracking(11.5));
    final git = frame.git;
    // A chip: a click opens its list. With no list to open it is plain text.
    Widget part(IconData icon, String text, rs.PickKind? kind, String label) {
      final on = kind != null && open == kind;
      final row = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: on ? pane.accent : pane.faint),
          const SizedBox(width: 5),
          Flexible(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
        ],
      );
      if (kind == null) return Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3), child: row);
      return Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 700),
        child: Pressable(
          onTap: () => onPick(kind),
          radius: 6,
          builder: (context, s) => AnimatedContainer(
            duration: Motion.of(110),
            curve: Motion.smooth,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(color: on ? pane.fill2 : (s.hovered ? pane.fill : const Color(0x00000000)), borderRadius: BorderRadius.circular(6)),
            child: row,
          ),
        ),
      );
    }

    final here = frame.cwdShort;
    final treeOn = tree ?? false;
    // The chips sit 6 to the left, so their text lines up with the box below.
    return Transform.translate(
      offset: const Offset(-6, 0),
      child: Row(
        children: [
          // The chips take the room; the mic keeps the far right.
          Expanded(
            child: Row(
              children: [
                if (here != null && tree != null)
                  Tooltip(
                    message: 'Files',
                    waitDuration: const Duration(milliseconds: 700),
                    child: Pressable(
                      onTap: onTree,
                      radius: 6,
                      builder: (context, s) => AnimatedContainer(
                        duration: Motion.of(110),
                        curve: Motion.smooth,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(color: treeOn ? pane.fill2 : (s.hovered ? pane.fill : const Color(0x00000000)), borderRadius: rounded(6)),
                        child: Icon(LucideIcons300.folderTree, size: 12, color: treeOn ? pane.accent : pane.faint),
                      ),
                    ),
                  ),
                const SizedBox(width: 2),
                Flexible(child: part(LucideIcons300.folder, here ?? frame.hostLabel, here == null ? null : rs.PickKind.folders, 'Files and folders here')),
                if (git != null) ...[
                  const SizedBox(width: 2),
                  Flexible(child: part(LucideIcons300.gitBranch, git.branch, rs.PickKind.branches, 'Branches, commit and push')),
                  if (git.files > 0) ...[
                    const SizedBox(width: 4),
                    Tooltip(
                      message: onChanges == null ? 'Changes not committed yet' : 'See what changed',
                      waitDuration: const Duration(milliseconds: 700),
                      child: Pressable(
                        onTap: onChanges,
                        radius: 6,
                        builder: (context, s) => AnimatedContainer(
                          duration: Motion.of(110),
                          curve: Motion.smooth,
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(color: s.hovered ? pane.fill : const Color(0x00000000), borderRadius: BorderRadius.circular(6)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(LucideIcons300.fileDiff, size: 12, color: pane.faint),
                              const SizedBox(width: 5),
                              Text('${git.files}', style: style),
                              const SizedBox(width: 6),
                              Text('+${git.added}', style: style.copyWith(color: pane.ok)),
                              const SizedBox(width: 5),
                              Text('−${git.removed}', style: style.copyWith(color: pane.bad)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(width: 4),
          mic,
        ],
      ),
    );
  }
}

const double _pickRowH = 26;
const double _paneBarH = 26;

/// The bar on top of a pane: its name, and buttons to put it away, make it
/// fill the tab, or close it.
class _PaneBar extends StatelessWidget {
  const _PaneBar({required this.tab, required this.term, required this.pane, required this.active});
  final TermTab tab;
  final TermController term;
  final Pane pane;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final big = tab.maximized == term;
    final canHide = !big && tab.shown.length > 1;
    Widget button(IconData icon, String label, VoidCallback onTap) => Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 600),
      child: Pressable(
        onTap: onTap,
        radius: 5,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.of(110),
          curve: Motion.smooth,
          width: 20,
          height: 20,
          decoration: BoxDecoration(color: s.hovered ? pane.fg.withValues(alpha: .10) : const Color(0x00000000), borderRadius: BorderRadius.circular(5)),
          child: Icon(icon, size: 12, color: s.hovered ? pane.fg : pane.dim),
        ),
      ),
    );
    return Listener(
      onPointerDown: (_) => tab.focus(term),
      child: Container(
        height: _paneBarH,
        padding: const EdgeInsets.only(left: 12, right: 4),
        decoration: BoxDecoration(
          color: pane.fg.withValues(alpha: active ? .055 : .025),
          border: Border(bottom: BorderSide(color: pane.fg.withValues(alpha: .07), width: 1)),
        ),
        child: Row(
          children: [
            if (tab.broadcast) ...[
              Tooltip(
                message: 'What you type goes to every pane',
                child: Icon(LucideIcons300.radioTower, size: 12, color: pane.warn),
              ),
              const SizedBox(width: 7),
            ],
            Expanded(
              child: Text(
                term.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5 * t.uiScale, height: 1.2, color: active ? pane.fg : pane.dim, letterSpacing: sfTracking(11.5)),
              ),
            ),
            if (canHide) button(LucideIcons300.minus, 'Minimize', () => tab.minimize(term)),
            button(big ? LucideIcons300.minimize2 : LucideIcons300.maximize2, big ? 'Restore' : 'Maximize', () => tab.toggleMaximize(term)),
            button(LucideIcons300.x, 'Close', () => core.work.closePane(term)),
          ],
        ),
      ),
    );
  }
}

/// The list a chip opens, over the command box: a search box, then rows.
class _PickPanel extends StatelessWidget {
  const _PickPanel({
    required this.kind,
    required this.asking,
    required this.read,
    required this.rows,
    required this.at,
    required this.pane,
    required this.input,
    required this.focus,
    required this.scroll,
    required this.onHover,
    required this.onPick,
    required this.onClose,
  });

  final rs.PickKind kind;
  final rs.PickAsk? asking;

  /// False while the folder or the branches are still being read.
  final bool read;
  final List<rs.PickRow> rows;
  final int at;
  final Pane pane;
  final TextEditingController input;
  final FocusNode focus;
  final ScrollController scroll;
  final ValueChanged<int> onHover;
  final ValueChanged<rs.PickRow> onPick;
  final VoidCallback onClose;

  (IconData, Color) _look(rs.PickMark mark) => switch (mark) {
    rs.PickMark.parent => (LucideIcons300.cornerLeftUp, pane.dim),
    rs.PickMark.commit => (LucideIcons300.gitCommitHorizontal, pane.fg),
    rs.PickMark.stage => (LucideIcons300.plus, pane.fg),
    rs.PickMark.push => (LucideIcons300.cloudUpload, pane.fg),
    rs.PickMark.rename => (LucideIcons300.pencil, pane.fg),
    rs.PickMark.fetch => (LucideIcons300.cloudDownload, pane.dim),
    rs.PickMark.create => (LucideIcons300.gitBranchPlus, pane.fg),
    rs.PickMark.folder => (LucideIcons300.folder, pane.accent),
    rs.PickMark.file => (LucideIcons300.file, pane.fg),
    rs.PickMark.current => (LucideIcons300.check, pane.ok),
    rs.PickMark.remote => (LucideIcons300.cloud, pane.dim),
    rs.PickMark.branch => (LucideIcons300.gitBranch, pane.fg),
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final style = TextStyle(fontSize: 12.5 * t.uiScale, height: 1.2, color: pane.fg);
    final small = TextStyle(fontSize: 11 * t.uiScale, height: 1.2, color: pane.faint);
    final typed = input.text.trim().isNotEmpty;
    final hint = switch (asking) {
      rs.PickAsk.commit => 'Commit message',
      rs.PickAsk.rename => 'New branch name',
      null => kind == rs.PickKind.folders ? 'Search directories…' : 'Search or create a branch…',
    };
    // What to say when there are no rows.
    final empty = switch ((asking, read)) {
      (rs.PickAsk.commit, _) => 'Type a message for the commit',
      (rs.PickAsk.rename, _) => 'Type a new name, with no spaces',
      (null, false) => kind == rs.PickKind.folders ? 'Reading folder…' : 'Reading branches…',
      (null, true) => typed ? 'No matches' : (kind == rs.PickKind.folders ? 'This folder is empty' : 'No branches here'),
    };
    final (foot, footIcon) = switch (asking) {
      rs.PickAsk.commit => ('Enter to commit · Esc to close', LucideIcons300.gitCommitHorizontal),
      rs.PickAsk.rename => ('Enter to rename · Esc to close', LucideIcons300.pencil),
      null => (
        kind == rs.PickKind.folders ? '↑ ↓ to move · Enter to open · Esc to close' : '↑ ↓ to move · Enter to pick · Esc to close',
        LucideIcons300.search,
      ),
    };
    final line = pane.fg.withValues(alpha: .09);
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: 380,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Color.alphaBlend(pane.fg.withValues(alpha: .07), pane.bg),
          borderRadius: rounded(10),
          border: Border.all(color: pane.fg.withValues(alpha: .13), width: .5),
          boxShadow: const [BoxShadow(color: Color(0x47000000), blurRadius: 24, offset: Offset(0, 8))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 34,
              child: Row(
                children: [
                  const SizedBox(width: 11),
                  Icon(footIcon, size: 13, color: pane.faint),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: input,
                      focusNode: focus,
                      style: style.copyWith(fontSize: 13 * t.uiScale),
                      cursorColor: pane.accent,
                      cursorWidth: 1.5,
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: hint,
                        hintStyle: style.copyWith(fontSize: 13 * t.uiScale, color: pane.faint),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
              ),
            ),
            Container(height: 1, color: line),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                child: Text(empty, style: small.copyWith(fontSize: 12 * t.uiScale)),
              )
            else
              SizedBox(
                height: math.min(rows.length, 10) * _pickRowH + 8,
                child: ListView.builder(
                  controller: scroll,
                  padding: const EdgeInsets.all(4),
                  itemExtent: _pickRowH,
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final row = rows[i];
                    final (icon, color) = _look(row.mark);
                    return MouseRegion(
                      cursor: SystemMouseCursors.click,
                      onHover: (_) => onHover(i),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onPick(row),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(color: i == at ? pane.accent.withValues(alpha: .26) : const Color(0x00000000), borderRadius: rounded(6)),
                          child: Row(
                            children: [
                              Icon(icon, size: 13, color: color),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  row.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: style.copyWith(color: row.mark == rs.PickMark.current ? pane.ok : (color == pane.dim ? pane.dim : pane.fg)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            Container(height: 1, color: line),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 7),
              child: Text(foot, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
            ),
          ],
        ),
      ),
    ).pop(origin: Alignment.bottomLeft);
  }
}

/// One command and what it printed.
class _BlockView extends StatefulWidget {
  const _BlockView({
    super.key,
    required this.block,
    required this.first,
    required this.fresh,
    required this.pane,
    required this.metrics,
    required this.started,
    required this.onMenu,
    required this.onCopy,
    required this.onAgain,
    required this.canRun,
    required this.child,
  });

  final rs.BlockInfo block;
  final bool first, fresh, canRun;
  final Pane pane;
  final TermMetrics metrics;
  final DateTime? started;
  final ValueChanged<PointerDownEvent> onMenu;
  final VoidCallback onCopy, onAgain;
  final Widget? child;

  @override
  State<_BlockView> createState() => _BlockViewState();
}

class _BlockViewState extends State<_BlockView> with SingleTickerProviderStateMixin {
  late final AnimationController _in;
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    _in = AnimationController(vsync: this, duration: Motion.of(320), value: widget.fresh ? 0 : 1);
    if (widget.fresh) _in.forward();
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final b = widget.block, pane = widget.pane, m = widget.metrics;
    final failed = b.phase == rs.BlockPhase.done && b.exit != 0;
    final meta = TextStyle(
      fontSize: 11 * t.uiScale,
      height: 1.2,
      color: pane.faint,
      letterSpacing: sfTracking(11),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final where = [if (b.cwd != null) b.cwd!, if (b.branch != null) b.branch!].join('  ·  ');

    final header = b.startup
        ? null
        : Padding(
            padding: EdgeInsets.only(bottom: widget.child == null ? 0 : 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 18,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: meta),
                      ),
                      AnimatedOpacity(
                        opacity: _hover ? 1 : 0,
                        duration: Motion.fast,
                        curve: Motion.smooth,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.canRun)
                              _MiniButton(icon: LucideIcons300.rotateCw, label: 'Run again', color: pane.dim, hover: pane.fill2, onTap: widget.onAgain),
                            _MiniButton(icon: LucideIcons300.copy, label: 'Copy output', color: pane.dim, hover: pane.fill2, onTap: widget.onCopy),
                            const SizedBox(width: 6),
                          ],
                        ),
                      ),
                      if (b.phase == rs.BlockPhase.done) ...[
                        if (failed) ...[Text('exit ${b.exit}', style: meta.copyWith(color: pane.bad)), const SizedBox(width: 8)],
                        Text(b.took, style: meta),
                      ] else ...[
                        PulseDot(color: pane.accent, size: 6),
                        const SizedBox(width: 7),
                        if (widget.started != null)
                          _Clock(
                            since: widget.started!,
                            style: meta.copyWith(color: pane.dim),
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  b.command,
                  style: TextStyle(
                    fontFamily: m.family,
                    fontFamilyFallback: os.monoFontFallback,
                    fontSize: m.fontSize,
                    height: 1.4,
                    // Medium where the font has it: the command reads first
                    // without shouting.
                    fontWeight: FontWeight.w500,
                    color: pane.fg,
                    fontFeatures: const [FontFeature.disable('liga'), FontFeature.disable('calt')],
                  ),
                ),
              ],
            ),
          );

    final body = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Listener(
        // A right click on the header opens the block's menu. On the
        // output the terminal sees it first, so it opens only once.
        onPointerDown: widget.onMenu,
        child: AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          decoration: BoxDecoration(
            color: _hover && !b.startup ? pane.fill : pane.fill.withValues(alpha: 0),
            border: Border(
              top: widget.first ? BorderSide.none : BorderSide(color: pane.line),
              left: BorderSide(color: failed ? pane.bad : pane.bad.withValues(alpha: 0), width: 2),
            ),
          ),
          padding: EdgeInsets.fromLTRB(_padX - 2, b.startup ? 6 : 8, _padX, b.startup ? 6 : 9),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [?header, ?widget.child]),
        ),
      ),
    );
    if (!widget.fresh) return body;
    final curve = CurvedAnimation(parent: _in, curve: Motion.smooth);
    return FadeTransition(
      opacity: curve,
      child: AnimatedBuilder(
        animation: curve,
        builder: (context, child) => Transform.translate(offset: Offset(0, 8 * (1 - curve.value)), child: child),
        child: body,
      ),
    );
  }
}

class _MiniButton extends StatefulWidget {
  const _MiniButton({required this.icon, required this.label, required this.color, required this.hover, required this.onTap});
  final IconData icon;
  final String label;
  final Color color, hover;
  final VoidCallback onTap;

  @override
  State<_MiniButton> createState() => _MiniButtonState();
}

class _MiniButtonState extends State<_MiniButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            width: 20,
            height: 18,
            margin: const EdgeInsets.only(left: 2),
            decoration: BoxDecoration(color: _hover ? widget.hover : widget.hover.withValues(alpha: 0), borderRadius: rounded(5)),
            child: Icon(widget.icon, size: 12, color: widget.color),
          ),
        ),
      ),
    );
  }
}

/// How long a command has run, ticking.
class _Clock extends StatefulWidget {
  const _Clock({required this.since, required this.style});
  final DateTime since;
  final TextStyle style;

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  late final Timer _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final took = DateTime.now().difference(widget.since);
    final s = took.inMilliseconds / 1000;
    final text = s < 60 ? '${s.toStringAsFixed(1)}s' : '${took.inMinutes}m ${(took.inSeconds % 60).toString().padLeft(2, '0')}s';
    return Text(text, style: widget.style);
  }
}

/// Shown over the terminal while it connects, and when that fails.
class _StatusCover extends StatelessWidget {
  const _StatusCover({super.key, required this.frame, required this.label, required this.pane, required this.onRetry, required this.onClose});
  final rs.Frame frame;
  final String label;
  final Pane pane;
  final VoidCallback onRetry, onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final failed = frame.status == rs.StatusKind.failed;
    return ColoredBox(
      color: pane.bg,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: pane.fill2, borderRadius: rounded(13)),
                child: Icon(failed ? LucideIcons300.unplug : LucideIcons300.server, size: 21, color: failed ? pane.bad : pane.dim),
              ).pop(origin: Alignment.center),
              const SizedBox(height: 14),
              Text(label, style: t.title.copyWith(color: pane.fg)).rise(1),
              const SizedBox(height: 5),
              if (failed)
                Text(
                  frame.statusText ?? 'Could not connect.',
                  textAlign: TextAlign.center,
                  style: t.body.copyWith(color: pane.dim),
                ).rise(2)
              else
                ShimmerText('Connecting', style: t.body.copyWith(color: pane.dim)).rise(2),
              const SizedBox(height: 16),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WButton(label: failed ? 'Close' : 'Cancel', onTap: onClose),
                  if (failed) ...[const SizedBox(width: 8), WButton(label: 'Try again', primary: true, onTap: onRetry)],
                ],
              ).rise(3),
            ],
          ),
        ),
      ),
    );
  }
}

/// Says that the screen has the size of another computer's window, where
/// someone types now. A click, or typing here, gives it the size of this one.
/// After a moment it steps back, so what is under it can be read.
class _SizedFor extends StatefulWidget {
  const _SizedFor({required this.name, required this.onTap});
  final String? name;
  final VoidCallback onTap;

  @override
  State<_SizedFor> createState() => _SizedForState();
}

class _SizedForState extends State<_SizedFor> {
  bool _quiet = false, _hover = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(_SizedFor old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name) _wait();
  }

  void _wait() {
    _timer?.cancel();
    _quiet = false;
    if (widget.name == null) return;
    _timer = Timer(const Duration(seconds: 4), () => setState(() => _quiet = true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final name = widget.name;
    return Swap(
      duration: Motion.medium,
      child: name == null
          ? const SizedBox.shrink()
          : MouseRegion(
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: AnimatedOpacity(
                opacity: _quiet && !_hover ? .4 : 1,
                duration: Motion.medium,
                curve: Motion.smooth,
                child: Tooltip(
                  message: 'It has the size of the window on $name. Click, or type here, to fit this one.',
                  waitDuration: const Duration(milliseconds: 600),
                  child: PopPanel(
                    radius: 8,
                    child: Pressable(
                      onTap: widget.onTap,
                      radius: 8,
                      label: 'Fit this window',
                      builder: (context, s) => Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(LucideIcons300.monitorSmartphone, size: 13, color: t.t2),
                            const SizedBox(width: 7),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 180),
                              child: Text(
                                'Fits $name',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.small.copyWith(color: s.hovered ? t.tx : t.t2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _ClosedBar extends StatelessWidget {
  const _ClosedBar({required this.text, required this.pane, required this.local, required this.onRetry});
  final String? text;
  final Pane pane;
  final bool local;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: pane.line)),
        color: pane.fill,
      ),
      padding: const EdgeInsets.fromLTRB(_padX, 8, 10, 8),
      child: Row(
        children: [
          Icon(LucideIcons300.circleOff, size: 13, color: pane.faint),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text == null || text!.isEmpty ? 'This session has ended.' : 'This session has ended: $text',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.small.copyWith(color: pane.dim),
            ),
          ),
          WButton(label: local ? 'Start again' : 'Connect again', onTap: onRetry),
        ],
      ),
    ).rise();
  }
}

/// What is told over a terminal for a while: an upload going on, or how it
/// ended.
class _PaneNotes extends StatelessWidget {
  const _PaneNotes({required this.term});
  final TermController term;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ValueListenableBuilder(
      valueListenable: term.notes,
      builder: (context, notes, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final note in notes)
            Padding(
              key: ValueKey(note.id),
              padding: const EdgeInsets.only(top: 5),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: PopPanel(
                  radius: 9,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        switch (note.state) {
                          NoteState.busy => const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.6)),
                          NoteState.done => Icon(LucideIcons300.circleCheck, size: 14, color: t.ok),
                          NoteState.failed => Icon(LucideIcons300.triangleAlert, size: 14, color: t.bad),
                        },
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(note.text, style: t.small.copyWith(color: t.tx)),
                        ),
                      ],
                    ),
                  ),
                ),
              ).rise(0),
            ),
        ],
      ),
    );
  }
}

/// Web addresses a test clicked, as they would have opened.
@visibleForTesting
final openedLinks = <String>[];

/// Opens a web address in the default browser. Only http and https; a test
/// only writes it down.
void openWebLink(String address) {
  final uri = Uri.tryParse(address);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) return;
  if (core.testing) {
    openedLinks.add(address);
    return;
  }
  unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
}
