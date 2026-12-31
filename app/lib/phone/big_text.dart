import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../features/editor/big_model.dart';
import '../features/editor/big_view.dart';
import '../features/editor/editor_model.dart';
import '../src/rust/api/big.dart' as bg;

/// More than this is not put on the clipboard: the phone may end Somme for
/// the memory it takes, and with it what is not saved.
const _mostCopied = 10 * 1000 * 1000;

/// A big file under fingers. Its text stays in the core, which gives only the
/// lines on screen, so a file of a hundred megabytes scrolls and types like a
/// short one.
///
/// A tap puts the cursor somewhere, two pick a word and three a line. Holding
/// picks a word too, and goes on from there. What is picked has a handle at
/// each end. Lines are not wrapped: long ones are pushed sideways.
class BigText extends StatefulWidget {
  const BigText({super.key, required this.file, required this.look, required this.under});
  final EditorFile file;
  final BigLook look;

  /// Room under the last line.
  final double under;

  @override
  State<BigText> createState() => BigTextState();
}

class BigTextState extends State<BigText> with TextInputClient {
  EditorFile get file => widget.file;
  BigDoc get doc => file.bigDoc!;

  final _view = GlobalKey();
  RenderBigView? get _seen => _view.currentContext?.findRenderObject() as RenderBigView?;

  @override
  void initState() {
    super.initState();
    file.focus.addListener(_focusChanged);
    doc.addListener(_changed);
    for (final one in [doc.vertical, doc.horizontal]) {
      one.addListener(_menu.remove);
    }
  }

  @override
  void dispose() {
    _menu.remove();
    _pulling?.cancel();
    file.focus.removeListener(_focusChanged);
    doc.removeListener(_changed);
    for (final one in [doc.vertical, doc.horizontal]) {
      one.removeListener(_menu.remove);
    }
    _conn?.close();
    _blinking?.cancel();
    _blink.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- the keyboard

  /// The cursor shows while this is true. It blinks while nothing is typed.
  final _blink = ValueNotifier(true);
  Timer? _blinking;
  TextInputConnection? _conn;

  // The keyboard tells of a backspace only when there is something to take
  // away, so there always is.
  static const _filler = '\u200b\u200b';
  static const _nothing = TextEditingValue(
    text: _filler,
    selection: TextSelection.collapsed(offset: _filler.length),
  );
  TextEditingValue _editing = _nothing;

  /// What an input method is still putting together.
  String _composing = '';

  void _focusChanged() {
    if (!mounted) return;
    if (file.focus.hasFocus) {
      _listen();
      _wake();
    } else {
      _menu.remove();
      _conn?.close();
      _conn = null;
      _blinking?.cancel();
      _composing = '';
    }
    setState(() {});
  }

  /// Shows the cursor steady for a moment, then lets it blink again.
  void _wake() {
    _blink.value = true;
    _blinking?.cancel();
    _blinking = Timer.periodic(const Duration(milliseconds: 530), (_) => _blink.value = !_blink.value);
  }

  void _changed() {
    _menu.remove();
    if (file.focus.hasFocus) _wake();
  }

  void _listen() {
    if (_conn?.attached ?? false) return _conn!.show();
    _editing = _nothing;
    _conn =
        TextInput.attach(
            this,
            TextInputConfiguration(
              viewId: View.of(context).viewId,
              inputType: TextInputType.multiline,
              inputAction: TextInputAction.newline,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              keyboardAppearance: CupertinoTheme.brightnessOf(context),
            ),
          )
          ..setEditingState(_editing)
          ..show();
    _placeInput();
  }

  /// Tells the system where the cursor is, so what belongs to the keyboard
  /// opens next to it.
  void _placeInput() {
    final conn = _conn, view = _seen;
    if (conn == null || view == null || !view.attached || !view.hasSize) return;
    final rect = view.caretRect ?? Rect.fromLTWH(0, 0, 2, doc.lineHeight);
    conn
      ..setEditableSizeAndTransform(view.size, view.getTransformTo(null))
      ..setCaretRect(rect)
      ..setComposingRect(rect);
  }

  @override
  TextEditingValue? get currentTextEditingValue => _editing;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    // The cursor moved in what is not there: nothing to do.
    if (value.text == _editing.text && value.composing == _editing.composing) return;
    final composing = value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      _editing = value;
      setState(() => _composing = composing.textInside(value.text));
      return _placeInput();
    }
    final typed = value.text.replaceAll('\u200b', '');
    final less = value.text.length < _filler.length;
    _editing = _nothing;
    _conn?.setEditingState(_nothing);
    if (_composing.isNotEmpty) setState(() => _composing = '');
    if (typed.isNotEmpty) {
      doc.insert(typed, typed: true);
    } else if (less) {
      doc.delete(bg.BigDelete.back);
    }
  }

  @override
  void performAction(TextInputAction action) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  /// Where the cursor was when a finger began to move it on the space bar.
  Offset? _floating;

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {
    final view = _seen;
    if (view == null) return;
    switch (point.state) {
      case FloatingCursorDragState.Start:
        _floating = view.caretRect?.center;
      case FloatingCursorDragState.Update:
        if (_floating case final from? when point.offset != null) _put(from + point.offset!, 1);
      case FloatingCursorDragState.End:
        _floating = null;
    }
  }

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void connectionClosed() {
    _conn = null;
    file.focus.unfocus();
  }

  /// A keyboard with keys, joined to the phone. Its letters come as typed text.
  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent || _composing.isNotEmpty) return KeyEventResult.ignored;
    final to = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => bg.BigMove.left,
      LogicalKeyboardKey.arrowRight => bg.BigMove.right,
      LogicalKeyboardKey.arrowUp => bg.BigMove.up,
      LogicalKeyboardKey.arrowDown => bg.BigMove.down,
      LogicalKeyboardKey.home => bg.BigMove.lineStart,
      LogicalKeyboardKey.end => bg.BigMove.lineEnd,
      LogicalKeyboardKey.pageUp => bg.BigMove.pageUp,
      LogicalKeyboardKey.pageDown => bg.BigMove.pageDown,
      _ => null,
    };
    if (to == null) return KeyEventResult.ignored;
    doc.move(to, select: HardwareKeyboard.instance.isShiftPressed);
    return KeyEventResult.handled;
  }

  // -------------------------------------------------------------- the fingers

  void _put(Offset local, int count) {
    final view = _seen;
    if (view == null) return;
    final (line, at) = view.placeAt(local);
    doc.click(line, at, view.skip, view.take, count: count, extend: false);
  }

  int _taps = 0;
  DateTime _tapped = DateTime(0);
  Offset _tapAt = Offset.zero;

  void _tap(TapUpDetails tap) {
    final view = _seen;
    if (view == null) return;
    final now = DateTime.now(), at = tap.localPosition;
    final again = now.difference(_tapped) < kDoubleTapTimeout && (at - _tapAt).distance < 24;
    _taps = again ? _taps % 3 + 1 : 1;
    _tapped = now;
    _tapAt = at;
    // On the cursor itself: what can be done here.
    final here = _taps == 1 && file.focus.hasFocus && !doc.state.selected && (view.caretRect?.inflate(18).contains(at) ?? false);
    final shown = _menu.isShown;
    if (!file.focus.hasFocus) file.focus.requestFocus();
    // The keyboard was sent away by itself.
    if (_conn == null) _listen();
    _put(at, _taps);
    if (_taps > 1 || (here && !shown)) _showMenu();
  }

  void _held(LongPressStartDetails press) {
    unawaited(HapticFeedback.selectionClick());
    if (!file.focus.hasFocus) file.focus.requestFocus();
    _put(press.localPosition, 2);
  }

  /// A finger pulls the end of the selection. Near an edge the text comes
  /// along.
  Timer? _pulling;
  Offset _pullAt = Offset.zero;

  void _pull(Offset local) {
    _pullAt = local;
    _pullOn();
    final view = _seen;
    final edge = view != null && (local.dy < 24 || local.dy > view.size.height - widget.under - 24);
    if (!edge) {
      _pulling?.cancel();
      _pulling = null;
    } else {
      _pulling ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
        final scroll = doc.vertical, view = _seen;
        if (view == null || !scroll.hasClients) return;
        final over = _pullAt.dy < 24 ? _pullAt.dy - 24 : _pullAt.dy - (view.size.height - widget.under - 24);
        final p = scroll.position;
        scroll.jumpTo((p.pixels + over.clamp(-60, 60) / 5).clamp(p.minScrollExtent, p.maxScrollExtent));
        _pullOn();
      });
    }
  }

  void _pullOn() {
    final view = _seen;
    if (view == null) return;
    final (line, at) = view.placeAt(_pullAt);
    doc.drag(line, at, view.skip, view.take);
  }

  void _pulled() {
    _pulling?.cancel();
    _pulling = null;
    if (doc.state.selected) _showMenu();
  }

  /// Which handle is there: true for the first. Null for none.
  bool? _handleAt(Offset local) {
    final (start, end) = _seen?.handles ?? (null, null);
    double far(Offset? at, double down) => at == null ? double.infinity : (at.translate(0, down) - local).distance;
    final first = far(start, -doc.lineHeight), last = far(end, 4);
    if (math.min(first, last) > 26) return null;
    return first < last;
  }

  /// From the finger to the middle of the line its handle is for.
  Offset _off = Offset.zero;

  void _grab(DragStartDetails drag) {
    final first = _handleAt(drag.localPosition);
    if (first == null) return;
    final (start, end) = _seen!.handles;
    _off = (first ? start! : end!).translate(0, -doc.lineHeight / 2) - drag.localPosition;
    _menu.remove();
    unawaited(HapticFeedback.selectionClick());
    doc.hold(start: first);
  }

  double _thumbOff = 0;

  void _thumbed(DragStartDetails drag) {
    unawaited(HapticFeedback.selectionClick());
    _thumbOff = _seen!.thumbArea.center.dy - drag.localPosition.dy;
  }

  // ----------------------------------------------------------------- the menu

  final _menu = ContextMenuController();

  void _showMenu() {
    // Once the lines are where they will be.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final view = _seen;
      if (!mounted || view == null) return;
      final (start, end) = view.handles;
      final caret = view.caretRect;
      Offset clamp(Offset at) => Offset(at.dx.clamp(0, view.size.width), at.dy.clamp(0, math.max(0, view.size.height - widget.under)));
      final top = clamp((start ?? caret?.bottomLeft ?? Offset(view.size.width / 2, doc.lineHeight)).translate(0, -doc.lineHeight - (start == null ? 0 : 10)));
      final foot = clamp(end?.translate(0, 12) ?? caret?.bottomLeft ?? Offset(view.size.width / 2, view.size.height));
      _menu.show(
        context: context,
        contextMenuBuilder: (_) => CupertinoAdaptiveTextSelectionToolbar.buttonItems(
          anchors: TextSelectionToolbarAnchors(primaryAnchor: view.localToGlobal(top), secondaryAnchor: view.localToGlobal(foot)),
          buttonItems: _choices(),
        ),
      );
    });
  }

  List<ContextMenuButtonItem> _choices() {
    ContextMenuButtonItem item(ContextMenuButtonType type, VoidCallback does) => ContextMenuButtonItem(
      type: type,
      onPressed: () {
        _menu.remove();
        does();
      },
    );
    void copying(Future<void> Function() does) {
      if (doc.state.selectedBytes.toInt() > _mostCopied) return core.notes.show('That is too much to copy at once.', bad: true);
      unawaited(does());
    }

    final some = doc.state.selected;
    return [
      if (some) item(ContextMenuButtonType.cut, () => copying(doc.cut)),
      if (some) item(ContextMenuButtonType.copy, () => copying(doc.copy)),
      item(ContextMenuButtonType.paste, () => unawaited(doc.paste())),
      item(ContextMenuButtonType.selectAll, () {
        doc.selectAll();
        _showMenu();
      }),
    ];
  }

  // ------------------------------------------------------------------ drawing

  @override
  Widget build(BuildContext context) {
    Offset local(Offset global) => _seen!.globalToLocal(global);
    final hands = <Type, GestureRecognizerFactory>{
      _Grab: GestureRecognizerFactoryWithHandlers<_Grab>(
        () => _Grab((at) => _handleAt(local(at)) != null),
        (grab) => grab
          ..onStart = _grab
          ..onUpdate = ((drag) => _pull(drag.localPosition + _off))
          ..onEnd = ((_) => _pulled())
          ..onCancel = _pulled,
      ),
      _GrabThumb: GestureRecognizerFactoryWithHandlers<_GrabThumb>(
        () => _GrabThumb((at) => _seen!.thumbShown && _seen!.thumbArea.contains(local(at))),
        (grab) => grab
          ..onStart = _thumbed
          ..onUpdate = (drag) => _seen?.thumbTo(drag.localPosition.dy + _thumbOff),
      ),
      TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(TapGestureRecognizer.new, (tap) => tap.onTapUp = _tap),
      LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
        LongPressGestureRecognizer.new,
        (press) => press
          ..onLongPressStart = _held
          ..onLongPressMoveUpdate = ((press) => _pull(press.localPosition))
          ..onLongPressEnd = (_) => _pulled(),
      ),
    };
    return ListenableBuilder(
      listenable: doc,
      builder: (context, _) => Focus(
        focusNode: file.focus,
        onKeyEvent: _key,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: hands,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
            child: Scrollable(
              controller: doc.vertical,
              viewportBuilder: (context, vertical) => Scrollable(
                controller: doc.horizontal,
                axisDirection: AxisDirection.right,
                physics: const ClampingScrollPhysics(),
                viewportBuilder: (context, horizontal) => BigView(
                  key: _view,
                  touch: true,
                  under: widget.under,
                  doc: doc,
                  vertical: vertical,
                  horizontal: horizontal,
                  look: widget.look,
                  focused: file.focus.hasFocus,
                  blink: _blink,
                  composing: _composing,
                  onDown: () {},
                  onLaidOut: _placeInput,
                  onMenu: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A finger that comes down on something to drag has it at once, before the
/// text under it scrolls.
class _Grab extends PanGestureRecognizer {
  _Grab(this.on);
  final bool Function(Offset global) on;

  @override
  bool isPointerAllowed(PointerEvent event) => event is PointerDownEvent && on(event.position) && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _GrabThumb extends _Grab {
  _GrabThumb(super.on);
}
