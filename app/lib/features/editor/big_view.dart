import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../src/rust/api/big.dart' as bg;
import 'big_model.dart';
import 'json_colors.dart';

/// The fonts and colors a big file is drawn with.
@immutable
class BigLook {
  const BigLook({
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
      other is BigLook &&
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

/// The lines of a big file that are on screen, laid out and drawn. A mouse
/// works on it by itself. With [touch] the widget around it takes the
/// fingers, and asks [RenderBigView] what is under them.
class BigView extends LeafRenderObjectWidget {
  const BigView({
    super.key,
    this.touch = false,
    this.under = 0,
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

  final bool touch;

  /// Room under the last line, for what lies over the end of the view.
  final double under;
  final BigDoc doc;
  final ViewportOffset vertical, horizontal;
  final BigLook look;
  final bool focused;
  final ValueListenable<bool> blink;
  final String composing;
  final VoidCallback onDown, onLaidOut;
  final ValueChanged<Offset> onMenu;

  @override
  RenderBigView createRenderObject(BuildContext context) => RenderBigView(
    touch: touch,
    under: under,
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
  void updateRenderObject(BuildContext context, RenderBigView view) {
    view
      ..under = under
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

class RenderBigView extends RenderBox {
  RenderBigView({
    required this.touch,
    required double under,
    required BigDoc doc,
    required ViewportOffset vertical,
    required ViewportOffset horizontal,
    required BigLook look,
    required bool focused,
    required ValueListenable<bool> blink,
    required String composing,
    required this.onDown,
    required this.onLaidOut,
    required this.onMenu,
  }) : _under = under,
       _doc = doc,
       _vertical = vertical,
       _horizontal = horizontal,
       _look = look,
       _focused = focused,
       _blink = blink,
       _composing = composing;

  /// Fingers work on it, not a mouse.
  final bool touch;

  /// Left of the line numbers, and between them and the text.
  double get _edge => touch ? 6 : 12;
  double get _gap => touch ? 10 : 16;

  /// Over the first line and under the last one.
  static const double _pad = 6;

  /// Room of its own for the scroll bar. Under a finger it lies over the text.
  double get _scrollbar => touch ? 0 : 12;

  double _under;
  set under(double to) {
    if (_under == to) return;
    _under = to;
    markNeedsLayout();
  }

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

  BigLook _look;
  set look(BigLook to) {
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
    _maxY = math.max(0, state.lines * _lineHeight + _pad * 2 + _under - size.height);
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
      } else if (y + _lineHeight + _pad * 2 > top + size.height - _under) {
        top = y + _lineHeight + _pad * 2 + _under - size.height;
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

  double get _thumb => math.max(touch ? 44 : 24, size.height * size.height / (size.height + _maxY));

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

    if (touch) {
      _paintHandles(canvas, offset);
      if (thumbShown) {
        final bar = Rect.fromLTWH(offset.dx + size.width - 9, offset.dy + _thumbTop, 6, _thumb);
        canvas.drawRRect(RRect.fromRectAndRadius(bar, const Radius.circular(3)), fill..color = _look.thumb);
      }
    } else if (_maxY > 0) {
      final bar = Rect.fromLTWH(offset.dx + size.width - _scrollbar + 3, offset.dy + _thumbTop, _scrollbar - 6, _thumb);
      canvas.drawRRect(RRect.fromRectAndRadius(bar, const Radius.circular(3)), fill..color = _look.thumb);
    }
    canvas.restore();
  }

  // ---- fingers

  /// The part of a long line that is laid out, for the core's `big_click`.
  int get skip => _skip;
  int get take => _take;

  /// The line under a place in the view, and how far into it that is.
  (int, int) placeAt(Offset local) => _underAt(local);

  /// Long texts have a scroll bar to drag. Short ones need none.
  bool get thumbShown => _maxY > size.height * 2;
  Rect get thumbArea => Rect.fromLTWH(size.width - 32, _thumbTop - 6, 32, _thumb + 12);
  double get _thumbTop => (size.height - _thumb) * (_vertical.pixels / math.max(1, _maxY)).clamp(0, 1);

  /// Scrolls so that the bar's middle is there.
  void thumbTo(double y) => _scrollToY(y);

  /// Where the selection starts and ends, as far as that is on screen: the
  /// feet of its two handles.
  (Offset?, Offset?) get handles {
    final state = _doc.state;
    if (!state.selected) return (null, null);
    Offset? start, end;
    for (final laid in _rows) {
      final row = laid.row, at = _place(laid);
      Offset? foot(double x) {
        final foot = Offset(at.dx + x, at.dy + _lineHeight);
        final seen = foot.dy > _lineHeight / 2 && at.dy < size.height && foot.dx >= _textX - 4 && foot.dx <= size.width + 4;
        return seen ? foot : null;
      }

      // Nothing of the line itself is in it: it starts at the line's break,
      // or ends right after the one before.
      if (row.line == state.fromLine) start = foot(row.selStart < 0 ? laid.text.width : _xOf(laid, row.selStart));
      if (row.line == state.toLine) end = foot(row.selStart < 0 ? 0 : _xOf(laid, row.selEnd));
    }
    return (start, end);
  }

  void _paintHandles(Canvas canvas, Offset offset) {
    final (start, end) = handles;
    final paint = Paint()..color = _look.caret;
    for (final (at, before) in [(start, true), (end, false)]) {
      if (at == null) continue;
      final foot = offset + at;
      canvas
        ..drawRect(Rect.fromLTWH(foot.dx - 1, foot.dy - _lineHeight, 2, _lineHeight), paint)
        ..drawCircle(before ? foot.translate(0, -_lineHeight - 4) : foot.translate(0, 4), 5.5, paint);
    }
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
  (int, int) _underAt(Offset local) {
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
    if (touch) return;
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
      final (line, at) = _underAt(local);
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
      final (line, at) = _underAt(local);
      _doc.drag(line, at, _skip, _take);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _drag = _Drag.none;
    }
  }
}
