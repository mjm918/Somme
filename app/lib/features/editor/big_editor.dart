import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/big.dart' as bg;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import 'big_model.dart';
import 'code_theme.dart';
import 'editor_actions.dart';
import 'editor_model.dart';
import 'find_bar.dart';
import 'json_colors.dart';

/// An editor for files too big for the code editor, like logs of a gigabyte
/// or a large JSON file. Only the lines on screen are laid out, so it stays
/// smooth however long the file is. It colors JSON; the rest is plain text.
class BigEditor extends StatefulWidget {
  const BigEditor({super.key, required this.file, required this.onSave});
  final EditorFile file;
  final VoidCallback onSave;

  @override
  State<BigEditor> createState() => _BigEditorState();
}

class _BigEditorState extends State<BigEditor> with TextInputClient {
  EditorFile get file => widget.file;
  BigDoc get doc => file.bigDoc!;

  final _view = GlobalKey();

  /// The cursor shows while this is true. It blinks while nothing is typed.
  final _blink = ValueNotifier(true);
  Timer? _blinking;

  TextInputConnection? _conn;
  TextEditingValue _editing = TextEditingValue.empty;

  /// What an input method is still putting together.
  String _composing = '';

  @override
  void initState() {
    super.initState();
    file.focus.addListener(_focusChanged);
    if (file.focus.hasFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _focusChanged());
  }

  @override
  void didUpdateWidget(BigEditor old) {
    super.didUpdateWidget(old);
    if (old.file == file) return;
    old.file.focus.removeListener(_focusChanged);
    file.focus.addListener(_focusChanged);
  }

  @override
  void dispose() {
    file.focus.removeListener(_focusChanged);
    _conn?.close();
    _blinking?.cancel();
    _blink.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (!mounted) return;
    if (file.focus.hasFocus) {
      _attachInput();
      _wake();
    } else {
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

  // ------------------------------------------------------------ text input

  void _attachInput() {
    if (_conn?.attached ?? false) return;
    _conn = TextInput.attach(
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
    final box = _view.currentContext?.findRenderObject();
    if (conn == null || box is! _RenderBigView || !box.attached || !box.hasSize) return;
    final rect = box.caretRect ?? Rect.fromLTWH(0, 0, 2, doc.lineHeight);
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
    doc.insert(text, typed: true);
    _wake();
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

  /// The menu a right click opens.
  void _menu(Offset at) {
    file.focus.requestFocus();
    showPopMenu(context, at: at, items: textMenu(file));
  }

  // ------------------------------------------------------------ keys

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // An input method is putting text together: the keys are its own.
    if (_composing.isNotEmpty) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final shift = keys.isShiftPressed;
    // The key that makes a letter a command, and the one that moves by words.
    final command = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
    final word = os.isMac ? keys.isAltPressed : keys.isControlPressed;
    // On the Mac, Command with an arrow goes to the end of the line or the text.
    final far = os.isMac && keys.isMetaPressed;
    final key = event.logicalKey;
    void move(bg.BigMove to) => doc.move(to, select: shift);

    if (key == LogicalKeyboardKey.arrowLeft) {
      move(far ? bg.BigMove.lineStart : (word ? bg.BigMove.wordLeft : bg.BigMove.left));
    } else if (key == LogicalKeyboardKey.arrowRight) {
      move(far ? bg.BigMove.lineEnd : (word ? bg.BigMove.wordRight : bg.BigMove.right));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      move(far ? bg.BigMove.start : bg.BigMove.up);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      move(far ? bg.BigMove.end : bg.BigMove.down);
    } else if (key == LogicalKeyboardKey.home) {
      move(command ? bg.BigMove.start : bg.BigMove.lineStart);
    } else if (key == LogicalKeyboardKey.end) {
      move(command ? bg.BigMove.end : bg.BigMove.lineEnd);
    } else if (key == LogicalKeyboardKey.pageUp) {
      move(bg.BigMove.pageUp);
    } else if (key == LogicalKeyboardKey.pageDown) {
      move(bg.BigMove.pageDown);
    } else if (key == LogicalKeyboardKey.backspace) {
      doc.delete(far ? bg.BigDelete.lineBack : (word ? bg.BigDelete.wordBack : bg.BigDelete.back));
    } else if (key == LogicalKeyboardKey.delete) {
      doc.delete(word ? bg.BigDelete.wordForward : bg.BigDelete.forward);
    } else if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && !command) {
      doc.insert('\n');
    } else if (key == LogicalKeyboardKey.tab && !command && !keys.isControlPressed) {
      doc.insert('\t');
    } else if (key == LogicalKeyboardKey.escape && doc.bar != null) {
      doc.closeBar();
    } else if (key == LogicalKeyboardKey.escape && doc.state.selected) {
      doc.deselect();
    } else if (command && key == LogicalKeyboardKey.keyA) {
      doc.selectAll();
    } else if (command && key == LogicalKeyboardKey.keyC) {
      doc.copy();
    } else if (command && key == LogicalKeyboardKey.keyX) {
      doc.cut();
    } else if (command && key == LogicalKeyboardKey.keyV) {
      doc.paste();
    } else if (command && key == LogicalKeyboardKey.keyZ) {
      shift ? doc.redo() : doc.undo();
    } else if (command && !os.isMac && key == LogicalKeyboardKey.keyY) {
      doc.redo();
    } else if (command && !keys.isAltPressed && replaceKey(key, shift: shift)) {
      doc.openBar(BigBar.find, replace: true);
    } else if (command && key == LogicalKeyboardKey.keyF) {
      doc.openBar(BigBar.find);
    } else if (command && key == LogicalKeyboardKey.keyG) {
      doc.findOrOpen(forward: !shift);
    } else if (command && key == LogicalKeyboardKey.keyL) {
      doc.openBar(BigBar.line);
    } else if (os.isMac && keys.isControlPressed && key == LogicalKeyboardKey.keyG) {
      doc.openBar(BigBar.line);
    } else if (command && key == LogicalKeyboardKey.keyS) {
      widget.onSave();
    } else {
      // Typed text comes in through the input connection.
      return KeyEventResult.ignored;
    }
    _wake();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      // The font follows the terminal's, and the bar follows the file's jq.
      listenable: Listenable.merge([core.settings, doc, file]),
      builder: (context, _) {
        final size = core.settings.fontSize;
        final style = TextStyle(fontFamily: t.mono, fontFamilyFallback: os.monoFontFallback, fontSize: size, height: 1.5, color: t.tx);
        final look = _Look(
          text: style,
          number: style.copyWith(fontSize: size - 1, height: 1.5 * size / (size - 1), color: t.t3),
          numberNow: t.t2,
          line: t.f1,
          selection: t.accent.withValues(alpha: t.dark ? .32 : .22),
          hit: t.warn.withValues(alpha: .3),
          caret: t.accentText,
          thumb: t.t3.withValues(alpha: .45),
          json: file.isJson ? syntaxTheme(t) : null,
        );
        final view = Focus(
          focusNode: file.focus,
          onKeyEvent: _key,
          child: MouseRegion(
            cursor: SystemMouseCursors.text,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false, overscroll: false, physics: const ClampingScrollPhysics()),
              child: Scrollable(
                controller: doc.vertical,
                viewportBuilder: (context, vertical) => Scrollable(
                  controller: doc.horizontal,
                  axisDirection: AxisDirection.right,
                  viewportBuilder: (context, horizontal) => _BigView(
                    key: _view,
                    doc: doc,
                    vertical: vertical,
                    horizontal: horizontal,
                    look: look,
                    focused: file.focus.hasFocus,
                    blink: _blink,
                    composing: _composing,
                    onDown: () {
                      file.focus.requestFocus();
                      _wake();
                    },
                    onLaidOut: _placeInput,
                    onMenu: _menu,
                  ),
                ),
              ),
            ),
          ),
        );
        return Column(
          children: [
            if (doc.bar != null) _Bar(file: file),
            Expanded(child: view),
          ],
        );
      },
    );
  }
}

/// The bar over a big file: finding text, asking with jq, or going to a line.
class _Bar extends StatelessWidget {
  const _Bar({required this.file});
  final EditorFile file;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final doc = file.bigDoc!;
    if (doc.bar == BigBar.find) {
      return FindBar(
        file: file,
        find: doc.query,
        findFocus: doc.queryFocus,
        replacement: doc.replacement,
        replacementFocus: doc.replacementFocus,
        replacing: doc.replacing,
        matchCase: doc.matchCase,
        pattern: doc.pattern,
        status: doc.barStatus,
        found: doc.finding != null && !doc.invalid && doc.count != 0,
        onReplacing: doc.toggleReplacing,
        onMatchCase: doc.toggleCase,
        onPattern: doc.togglePattern,
        onNext: () => doc.find(forward: true),
        onPrevious: () => doc.find(forward: false),
        onReplace: doc.replaceMatch,
        onReplaceAll: doc.replaceAll,
        onClose: doc.closeBar,
        bottom: 2,
        shortcuts: {
          // Find next and previous also work while typing the query.
          SingleActivator(LogicalKeyboardKey.keyG, meta: os.isMac, control: !os.isMac): () => doc.findOrOpen(forward: true),
          SingleActivator(LogicalKeyboardKey.keyG, meta: os.isMac, control: !os.isMac, shift: true): () => doc.findOrOpen(forward: false),
        },
      );
    }
    return FindPanel(
      width: 400,
      bottom: 2,
      shortcuts: {const SingleActivator(LogicalKeyboardKey.escape): doc.closeBar},
      child: Row(
        children: [
          Expanded(
            child: WField(
              controller: doc.query,
              focusNode: doc.queryFocus,
              hint: 'Go to line',
              height: 26,
              radius: 7,
              fontSize: 12.5,
              padding: const EdgeInsets.only(left: 8, right: 4),
              onSubmitted: (_) {
                doc.goToTyped();
                // A number that is none keeps the keyboard in the box.
                if (doc.bar != null) doc.queryFocus.requestFocus();
              },
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 62),
            child: Text(doc.barStatus, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
          ),
          WIconButton(icon: LucideIcons300.x, label: 'Close', size: 24, iconSize: 13, onTap: doc.closeBar),
        ],
      ),
    );
  }
}

/// The fonts and colors a big file is drawn with.
@immutable
class _Look {
  const _Look({
    required this.text,
    required this.number,
    required this.numberNow,
    required this.line,
    required this.selection,
    required this.hit,
    required this.caret,
    required this.thumb,
    required this.json,
  });

  final TextStyle text, number;

  /// The number of the cursor's line.
  final Color numberNow;

  /// Behind the cursor's line.
  final Color line;
  final Color selection, hit, caret, thumb;

  /// The colors of a JSON file's parts. Null for plain text.
  final Map<String, TextStyle>? json;

  @override
  bool operator ==(Object other) =>
      other is _Look &&
      other.text == text &&
      other.number == number &&
      other.numberNow == numberNow &&
      other.line == line &&
      other.selection == selection &&
      other.hit == hit &&
      other.caret == caret &&
      other.thumb == thumb &&
      mapEquals(other.json, json);

  @override
  int get hashCode => Object.hash(text, number, numberNow, line, selection, hit, caret, thumb, json?.length);
}

class _BigView extends LeafRenderObjectWidget {
  const _BigView({
    super.key,
    required this.doc,
    required this.vertical,
    required this.horizontal,
    required this.look,
    required this.focused,
    required this.blink,
    required this.composing,
    required this.onDown,
    required this.onLaidOut,
    required this.onMenu,
  });

  final BigDoc doc;
  final ViewportOffset vertical, horizontal;
  final _Look look;
  final bool focused;
  final ValueListenable<bool> blink;
  final String composing;
  final VoidCallback onDown, onLaidOut;
  final ValueChanged<Offset> onMenu;

  @override
  _RenderBigView createRenderObject(BuildContext context) => _RenderBigView(
    doc: doc,
    vertical: vertical,
    horizontal: horizontal,
    look: look,
    focused: focused,
    blink: blink,
    composing: composing,
    onDown: onDown,
    onLaidOut: onLaidOut,
    onMenu: onMenu,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderBigView view) {
    view
      ..doc = doc
      ..vertical = vertical
      ..horizontal = horizontal
      ..look = look
      ..focused = focused
      ..blink = blink
      ..composing = composing
      ..onDown = onDown
      ..onLaidOut = onLaidOut
      ..onMenu = onMenu;
  }
}

/// One line, laid out.
class _Row {
  _Row(this.row, this.text);
  final bg.BigRow row;
  final TextPainter text;
}

enum _Drag { none, select, scrollbar }

class _RenderBigView extends RenderBox {
  _RenderBigView({
    required BigDoc doc,
    required ViewportOffset vertical,
    required ViewportOffset horizontal,
    required _Look look,
    required bool focused,
    required ValueListenable<bool> blink,
    required String composing,
    required this.onDown,
    required this.onLaidOut,
    required this.onMenu,
  }) : _doc = doc,
       _vertical = vertical,
       _horizontal = horizontal,
       _look = look,
       _focused = focused,
       _blink = blink,
       _composing = composing;

  /// Left of the line numbers, and between them and the text.
  static const double _edge = 12, _gap = 16;

  /// Over the first line and under the last one.
  static const double _pad = 6;
  static const double _scrollbar = 12;

  VoidCallback onDown, onLaidOut;
  ValueChanged<Offset> onMenu;

  BigDoc _doc;
  set doc(BigDoc to) {
    if (_doc == to) return;
    if (attached) _doc.removeListener(markNeedsLayout);
    _doc = to;
    _restored = false;
    if (attached) to.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  ViewportOffset _vertical;
  set vertical(ViewportOffset to) {
    if (_vertical == to) return;
    if (attached) _vertical.removeListener(markNeedsLayout);
    _vertical = to;
    _restored = false;
    if (attached) to.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  ViewportOffset _horizontal;
  set horizontal(ViewportOffset to) {
    if (_horizontal == to) return;
    if (attached) _horizontal.removeListener(markNeedsLayout);
    _horizontal = to;
    _restored = false;
    if (attached) to.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  _Look _look;
  set look(_Look to) {
    if (_look == to) return;
    _look = to;
    _forget();
    markNeedsLayout();
  }

  bool _focused;
  set focused(bool to) {
    if (_focused == to) return;
    _focused = to;
    markNeedsPaint();
  }

  ValueListenable<bool> _blink;
  set blink(ValueListenable<bool> to) {
    if (_blink == to) return;
    if (attached) _blink.removeListener(markNeedsPaint);
    _blink = to;
    if (attached) to.addListener(markNeedsPaint);
  }

  String _composing;
  set composing(String to) {
    if (_composing == to) return;
    _composing = to;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _doc.addListener(markNeedsLayout);
    _vertical.addListener(markNeedsLayout);
    _horizontal.addListener(markNeedsLayout);
    _blink.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _doc.removeListener(markNeedsLayout);
    _vertical.removeListener(markNeedsLayout);
    _horizontal.removeListener(markNeedsLayout);
    _blink.removeListener(markNeedsPaint);
    super.detach();
  }

  /// Lets go of the lines laid out so far.
  void _forget() {
    for (final painter in [..._texts.values, ..._numbers.values]) {
      painter.dispose();
    }
    _texts.clear();
    _numbers.clear();
    _rows = const [];
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  // ---- layout

  /// Laid out lines by their text: a log says the same thing many times.
  /// The colors of JSON also depend on whether the text starts its line.
  final Map<(String, bool), TextPainter> _texts = {};
  final Map<int, TextPainter> _numbers = {};
  List<_Row> _rows = const [];

  /// The view came back to where it was scrolled before.
  bool _restored = false;
  double _lineHeight = 20, _cell = 8, _textX = 0, _textWidth = 0, _maxY = 0;
  int _skip = 0, _take = 0;

  /// Where the cursor is drawn, for the system's input method.
  Rect? caretRect;

  TextPainter _paragraph(String text, TextStyle style) => _laidOut(TextSpan(text: text, style: style));

  /// A line of the file, or the part of it from somewhere inside.
  TextPainter _line(String text, {required bool cut}) => switch (_look.json) {
    final json? => _laidOut(jsonSpan(text, style: _look.text, theme: json, cut: cut)),
    null => _paragraph(text, _look.text),
  };

  static TextPainter _laidOut(TextSpan text) => TextPainter(text: text, textDirection: TextDirection.ltr, maxLines: 1)..layout();

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    final doc = _doc, state = doc.state;
    final probe = _paragraph('m', _look.text);
    _cell = probe.width;
    _lineHeight = probe.preferredLineHeight;
    probe.dispose();
    final digits = math.max(3, '${state.lines}'.length);
    _textX = _edge + _cell * digits + _gap;
    _textWidth = math.max(0, size.width - _scrollbar - _textX);
    doc
      ..lineHeight = _lineHeight
      ..cell = _cell
      ..viewHeight = size.height;

    final v = _vertical, h = _horizontal;
    _maxY = math.max(0, state.lines * _lineHeight + _pad * 2 - size.height);
    v.applyViewportDimension(size.height);
    h.applyViewportDimension(_textWidth);
    if (!_restored) {
      // Back on screen: where it was scrolled before.
      _restored = true;
      _correct(v, doc.top.clamp(0, _maxY));
      _correct(h, math.max(0, doc.left));
    }
    final reveal = doc.pending;
    doc.pending = null;
    if (reveal != null) {
      // The cursor's line, with the room over and under it.
      final y = state.cursorLine * _lineHeight;
      var top = reveal == Reveal.center ? y + _pad - (size.height - _lineHeight) / 2 : v.pixels;
      if (y < top) {
        top = y;
      } else if (y + _lineHeight + _pad * 2 > top + size.height) {
        top = y + _lineHeight + _pad * 2 - size.height;
      }
      _correct(v, top.clamp(0, _maxY));
      final x = _cell * state.cursorColumn, margin = _cell * 4;
      if (x < h.pixels + margin) {
        _correct(h, math.max(0, x - margin));
      } else if (x + margin > h.pixels + _textWidth) {
        _correct(h, x + margin - _textWidth);
      }
    } else if (v.pixels > _maxY) {
      _correct(v, _maxY);
    }
    // The scroller may still move the view to fit the new height.
    for (var tries = 0; tries < 4 && !v.applyContentDimensions(0, _maxY); tries++) {}

    final first = math.max(0, ((v.pixels - _pad) / _lineHeight).floor());
    final count = (size.height / _lineHeight).ceil() + 1;
    _skip = (h.pixels / _cell).floor();
    _take = (_textWidth / _cell).ceil();
    final rows = bg.bigRows(id: doc.id, first: first, count: count, skip: _skip, take: _take, query: doc.finding);
    var maxX = 0.0;
    final keep = <(String, bool)>{};
    _rows = [
      for (final row in rows)
        _Row(row, () {
          final cut = _look.json != null && row.skip > 0;
          keep.add((row.text, cut));
          final text = _texts[(row.text, cut)] ??= _line(row.text, cut: cut);
          maxX = math.max(maxX, row.skip * _cell + text.width + _cell * 4 - _textWidth);
          return text;
        }()),
    ];
    // Lines that scrolled away are let go, but for a few that may come back.
    if (_texts.length > 600) {
      _texts.removeWhere((line, painter) {
        if (keep.contains(line)) return false;
        painter.dispose();
        return true;
      });
    }
    _numbers.removeWhere((line, painter) {
      if (line >= first && line < first + count) return false;
      painter.dispose();
      return true;
    });
    // Never less than where it is, so the view does not jump back.
    for (var tries = 0; tries < 4 && !h.applyContentDimensions(0, math.max(maxX, h.pixels)); tries++) {}
    doc
      ..top = v.pixels
      ..left = h.pixels;

    caretRect = null;
    for (final laid in _rows) {
      if (laid.row.caret < 0) continue;
      final at = _place(laid);
      caretRect = Rect.fromLTWH(at.dx + _xOf(laid, laid.row.caret), at.dy, 2, _lineHeight);
    }
    // After this frame, as it may talk to the system.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onLaidOut();
    });
  }

  /// Moves a scroller while laying out, when nothing may be told yet.
  static void _correct(ViewportOffset offset, double to) {
    if (to != offset.pixels) offset.correctBy(to - offset.pixels);
  }

  /// Where a row's laid out text starts, in the view.
  Offset _place(_Row laid) => Offset(_textX - _horizontal.pixels + laid.row.skip * _cell, _pad + laid.row.line * _lineHeight - _vertical.pixels);

  /// How far into a row's text a place is, in dots. `at` is in UTF-16 units.
  double _xOf(_Row laid, int at) => laid.text.getOffsetForCaret(TextPosition(offset: at), Rect.zero).dx;

  double get _thumb => math.max(24, size.height * size.height / (size.height + _maxY));

  // ---- paint

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final state = _doc.state;
    canvas.save();
    canvas.clipRect(offset & size);
    final fill = Paint();
    for (final laid in _rows) {
      final row = laid.row;
      final y = offset.dy + _pad + row.line * _lineHeight - _vertical.pixels;
      final current = row.line == state.cursorLine;
      if (current && !state.selected && _focused) {
        canvas.drawRect(Rect.fromLTWH(offset.dx, y, size.width, _lineHeight), fill..color = _look.line);
      }
      final number = _numbers[row.line] ??= _paragraph('${row.line + 1}', _look.number);
      if (current) {
        // The cursor's line has a number that stands out.
        final now = _paragraph('${row.line + 1}', _look.number.copyWith(color: _look.numberNow));
        now.paint(canvas, Offset(offset.dx + _textX - _gap - now.width, y));
        now.dispose();
      } else {
        number.paint(canvas, Offset(offset.dx + _textX - _gap - number.width, y));
      }
    }

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(offset.dx + _textX - 2, offset.dy, offset.dx + size.width - _scrollbar, offset.dy + size.height));
    for (final laid in _rows) {
      final row = laid.row;
      final at = offset + _place(laid);
      Rect span(int from, int to) => Rect.fromLTRB(at.dx + _xOf(laid, from), at.dy, at.dx + _xOf(laid, to), at.dy + _lineHeight);
      final hits = row.hits;
      for (var i = 0; i + 1 < hits.length; i += 2) {
        canvas.drawRect(span(hits[i], hits[i + 1]), fill..color = _look.hit);
      }
      if (row.selStart >= 0) canvas.drawRect(span(row.selStart, row.selEnd), fill..color = _look.selection);
      // A selected line break shows as a little block after the line.
      if (row.selBreak) {
        canvas.drawRect(Rect.fromLTWH(at.dx + laid.text.width, at.dy, _cell * .6, _lineHeight), fill..color = _look.selection);
      }
      laid.text.paint(canvas, at);
      if (row.caret >= 0 && _focused) {
        final x = at.dx + _xOf(laid, row.caret);
        if (_composing.isNotEmpty) {
          // What an input method is putting together, under a line.
          final typing = _paragraph(_composing, _look.text.copyWith(decoration: TextDecoration.underline));
          canvas.drawRect(Rect.fromLTWH(x, at.dy, typing.width, _lineHeight), fill..color = _look.line);
          typing.paint(canvas, Offset(x, at.dy));
          typing.dispose();
        } else if (_blink.value) {
          canvas.drawRect(Rect.fromLTWH(x - .75, at.dy + 1, 1.5, _lineHeight - 2), fill..color = _look.caret);
        }
      }
    }
    canvas.restore();

    if (_maxY > 0) {
      final thumb = _thumb;
      final y = offset.dy + (size.height - thumb) * (_vertical.pixels / _maxY).clamp(0, 1);
      final bar = Rect.fromLTWH(offset.dx + size.width - _scrollbar + 3, y, _scrollbar - 6, thumb);
      canvas.drawRRect(RRect.fromRectAndRadius(bar, const Radius.circular(3)), fill..color = _look.thumb);
    }
    canvas.restore();
  }

  // ---- the mouse

  _Drag _drag = _Drag.none;
  Duration _lastDown = Duration.zero;
  Offset _lastAt = Offset.zero;
  int _clicks = 0;

  @override
  bool hitTestSelf(Offset position) => true;

  /// The line under a place in the view, and how far into its laid out
  /// text the place is, in UTF-16 units.
  (int, int) _under(Offset local) {
    final line = math.max(0, ((local.dy + _vertical.pixels - _pad) / _lineHeight).floor());
    for (final laid in _rows) {
      if (laid.row.line != line) continue;
      final x = local.dx - _place(laid).dx;
      return (line, x <= 0 ? 0 : laid.text.getPositionForOffset(Offset(x, _lineHeight / 2)).offset);
    }
    // Not laid out: past the end, or scrolled to while dragging. A guess
    // by columns is close enough there.
    return (line, math.max(0, ((local.dx - _textX + _horizontal.pixels) / _cell).round() - _skip));
  }

  void _scrollToY(double y) {
    final thumb = _thumb;
    final track = math.max(1.0, size.height - thumb);
    _vertical.jumpTo(((y - thumb / 2) / track).clamp(0.0, 1.0) * _maxY);
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent && event.buttons == kSecondaryButton) {
      onMenu(event.position);
    } else if (event is PointerDownEvent && event.buttons == kPrimaryButton) {
      onDown();
      final local = globalToLocal(event.position);
      if (local.dx >= size.width - _scrollbar && _maxY > 0) {
        _drag = _Drag.scrollbar;
        _scrollToY(local.dy);
        return;
      }
      // Quick clicks on one spot count up: a word, then a line.
      final again = event.timeStamp - _lastDown < kDoubleTapTimeout && (event.position - _lastAt).distance < 4;
      _clicks = again ? _clicks % 3 + 1 : 1;
      _lastDown = event.timeStamp;
      _lastAt = event.position;
      final (line, at) = _under(local);
      _doc.click(line, at, _skip, _take, count: _clicks, extend: HardwareKeyboard.instance.isShiftPressed);
      _drag = _Drag.select;
    } else if (event is PointerMoveEvent && _drag != _Drag.none) {
      final local = globalToLocal(event.position);
      if (_drag == _Drag.scrollbar) return _scrollToY(local.dy);
      // Dragging past the top or bottom scrolls.
      if (local.dy < 0) {
        _vertical.jumpTo(math.max(0, _vertical.pixels - _lineHeight));
      } else if (local.dy > size.height) {
        _vertical.jumpTo(math.min(_maxY, _vertical.pixels + _lineHeight));
      }
      final (line, at) = _under(local);
      _doc.drag(line, at, _skip, _take);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _drag = _Drag.none;
    }
  }
}
