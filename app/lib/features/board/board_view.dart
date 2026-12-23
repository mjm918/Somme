import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:path/path.dart' as p;

import '../../core/core.dart';
import '../../platform/native.dart';
import '../../platform/platform_info.dart' as os;
import '../../theme/tokens.dart';
import '../../widgets/canvas_camera.dart';
import '../../widgets/menu.dart';
import '../../widgets/surfaces.dart';
import 'board_ai.dart';
import 'board_bars.dart';
import 'board_colors.dart';
import 'board_items.dart';
import 'board_model.dart';
import 'board_paint.dart';
import 'board_present.dart';
import 'board_tab.dart';

enum _Drag { none, pan, move, marquee, resize, create, arrow, arrowEnd, ink, erase }

/// A board on screen: the endless canvas, its tools and the bar over what
/// is picked.
class BoardView extends StatefulWidget {
  const BoardView({super.key, required this.tab, required this.front});
  final BoardTab tab;
  final bool front;

  @override
  State<BoardView> createState() => BoardViewState();
}

class BoardViewState extends State<BoardView> with SingleTickerProviderStateMixin {
  Board get board => widget.tab.board;
  late final _motion = CanvasMotion(board.camera, this);

  /// The part of the board whose things are built. Panning inside it
  /// builds nothing; past it, the things around are built anew.
  Rect? _kept;
  final _focus = FocusNode(debugLabel: 'board');
  Size _size = Size.zero;

  _Drag _drag = _Drag.none;
  Offset _downLocal = Offset.zero, _downBoard = Offset.zero, _lastBoard = Offset.zero, _lastLocal = Offset.zero;
  bool _moved = false;
  Rect? _marquee;
  int _handle = 0;
  Rect _startRect = Rect.zero;
  ArrowEnd? _arrowFrom;
  Offset? _arrowTo;
  bool _arrowEndIsFrom = false;
  String? _hover;
  bool _space = false;
  DateTime _lastDown = DateTime(0);
  Offset _lastDownAt = Offset.zero;
  String? _lastDownId;
  Set<String> _pickedAtDown = {};

  /// A line being drawn, in board points, and the image it is drawn on.
  List<Offset>? _ink;
  String? _inkOn;
  bool _erased = false;

  /// Where each line on a resized image was, to grow with it.
  Map<String, Rect> _childStart = {};

  /// Files dragged over the board.
  bool _dropOver = false;

  /// Whether the map of the whole board shows. It is remembered.
  bool get _mapOn => core.settings['boardMap'] != false;
  void _toggleMap() {
    core.settings.set({'boardMap': !_mapOn});
    setState(() {});
  }

  /// Where the AI box is, on the board, and what it is about.
  Offset? _aiAt;
  Set<String> _aiAbout = {};

  /// Things just added, which come in softly.
  final _fresh = <String, int>{};
  int _seen = 0;

  @override
  void initState() {
    super.initState();
    board.addListener(_changed);
    board.camera.addListener(_cameraMoved);
    widget.tab.aiAsk.addListener(_askFromBar);
    _seen = board.items.length;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (board.items.isNotEmpty && board.view == Offset.zero && board.zoom == 1) fit(animate: false);
      if (widget.front) _focus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(BoardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.front && !oldWidget.front) _focus.requestFocus();
  }

  @override
  void dispose() {
    board.removeListener(_changed);
    board.camera.removeListener(_cameraMoved);
    widget.tab.aiAsk.removeListener(_askFromBar);
    _motion.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _cameraMoved() {
    final kept = _kept;
    if (kept == null || _size.isEmpty) return;
    final seen = board.camera.seen(_size);
    if (!kept.contains(seen.topLeft) || !kept.contains(seen.bottomRight)) setState(() {});
  }

  void _changed() {
    // New things fade and grow in.
    if (board.items.length > _seen) {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final item in board.items.skip(_seen)) {
        _fresh[item.id] = now;
      }
    }
    _seen = board.items.length;
    if (mounted) setState(() {});
  }

  void _askFromBar() => openAi();

  // ------------------------------------------------------------ places

  Offset toBoard(Offset local) => local / board.zoom + board.view;
  Offset toLocal(Offset at) => (at - board.view) * board.zoom;
  Rect rectToLocal(Rect r) => Rect.fromPoints(toLocal(r.topLeft), toLocal(r.bottomRight));
  Offset get _centre => toBoard(Offset(_size.width / 2, _size.height / 2));

  /// Zooms to [zoom] at once, with the board point under [local] kept.
  void zoomAt(Offset local, double zoom) {
    _motion.stop();
    board.camera.zoomAt(local, zoom);
  }

  /// Glides to [zoom], or by [by] when steps come quickly.
  void _zoomTo(double zoom) => _motion.zoomTo(_size.center(Offset.zero), zoom);
  void _zoomBy(double by) => _motion.zoomBy(_size.center(Offset.zero), by);

  /// Shows everything, or [only] this box, as big as fits.
  void fit({Rect? only, bool animate = true}) {
    final box = only ?? board.bounds;
    if (box == null || _size.isEmpty) {
      _motion.stop();
      board.camera.place(Offset(_size.width / 2, _size.height / 2), 1);
      return;
    }
    const pad = 80.0;
    final z = math
        .min((_size.width - pad * 2) / math.max(box.width, 1), (_size.height - pad * 2 - 60) / math.max(box.height, 1))
        .clamp(Board.minZoom, 1.5)
        .toDouble();
    final pan = Offset(_size.width / 2, _size.height / 2 - 20) - box.center * z;
    if (animate) {
      _motion.flyTo(pan, z, _size);
    } else {
      _motion.stop();
      board.camera.place(pan, z);
    }
  }

  // ------------------------------------------------------------ pointer

  bool get _panning => _space || board.tool == BoardTool.hand;

  void _down(PointerDownEvent e) {
    // A click stops a coast or glide where it is.
    _motion.stop();
    _focus.requestFocus();
    final local = e.localPosition;
    final at = toBoard(local);
    _downLocal = local;
    _lastLocal = local;
    _downBoard = at;
    _lastBoard = at;
    _moved = false;
    _pickedAtDown = {...board.picked};

    // Typing in a thing: a click inside it is for the text.
    if (board.editing case final id?) {
      final editing = board.item(id);
      if (editing != null && editing.rect.contains(at)) return;
      _endEditing();
    }
    if (e.buttons & kMiddleMouseButton != 0 || _panning) {
      _drag = _Drag.pan;
      return;
    }
    if (e.buttons & kSecondaryMouseButton != 0) {
      _context(e.position, at);
      return;
    }
    if (_aiAt != null) setState(() => _aiAt = null);

    final double = DateTime.now().difference(_lastDown).inMilliseconds < 350 && (local - _lastDownAt).distance < 6;
    _lastDown = DateTime.now();
    _lastDownAt = local;

    // The small controls around the picked thing come first.
    if (_hitControls(local, at)) return;

    if (board.tool == BoardTool.pen) {
      if (board.penKind == 'eraser') {
        _erased = false;
        _drag = _Drag.erase;
        _eraseAt(at);
      } else {
        _ink = [at];
        _inkOn = board.items.reversed.where((i) => i.kind == ItemKind.image && i.rect.contains(at)).firstOrNull?.id;
        _drag = _Drag.ink;
        setState(() {});
      }
      return;
    }
    if (board.tool != BoardTool.select && board.tool != BoardTool.hand) {
      if (board.tool == BoardTool.arrow) {
        final from = board.hit(at, arrows: false);
        _arrowFrom = from != null ? ArrowEnd.item(from.id) : ArrowEnd.point(at);
        _arrowTo = at;
        _drag = _Drag.arrow;
      } else {
        _drag = _Drag.create;
      }
      return;
    }

    final hit = board.hit(at);
    if (double && hit != null && hit.id == _lastDownId) {
      _drag = _Drag.none;
      _startEditing(hit, at: at);
      return;
    }
    if (double && hit == null) {
      _drag = _Drag.none;
      _create(BoardTool.sticky, at, null);
      return;
    }
    _lastDownId = hit?.id;
    if (hit == null) {
      if (!HardwareKeyboard.instance.isShiftPressed) board.picked.clear();
      _marquee = Rect.fromPoints(at, at);
      _drag = _Drag.marquee;
      board.touch();
      return;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      if (!board.picked.remove(hit.id)) board.picked.add(hit.id);
    } else if (!board.picked.contains(hit.id)) {
      board.picked
        ..clear()
        ..add(hit.id);
    }
    _drag = _Drag.move;
    board.touch();
  }

  void _move(PointerMoveEvent e) {
    final local = e.localPosition;
    final at = toBoard(local);
    if ((local - _downLocal).distance > 3) _moved = true;
    switch (_drag) {
      case _Drag.pan:
        board.camera.place(board.camera.pan + (local - _lastLocal), board.zoom);
      case _Drag.move:
        if (_moved) board.moveBy(board.picked, at - _lastBoard);
      case _Drag.marquee:
        _marquee = Rect.fromPoints(_downBoard, at);
        board.picked
          ..clear()
          ..addAll(_pickedAtDown.where((_) => HardwareKeyboard.instance.isShiftPressed))
          ..addAll([
            for (final item in board.items)
              if (item.kind != ItemKind.arrow && !board.hiddenInMind(item) && _marquee!.overlaps(item.rect)) item.id,
          ]);
        board.touch();
      case _Drag.resize:
        _resize(at);
      case _Drag.create:
        setState(() {});
      case _Drag.arrow:
        _arrowTo = at;
        setState(() {});
      case _Drag.arrowEnd:
        _moveArrowEnd(at);
      case _Drag.ink:
        final ink = _ink;
        if (ink != null && (at - ink.last).distance * board.zoom > 1.5) setState(() => ink.add(at));
      case _Drag.erase:
        _eraseAt(at);
      case _Drag.none:
        break;
    }
    _lastBoard = at;
    _lastLocal = local;
  }

  void _up(PointerUpEvent e) {
    final at = toBoard(e.localPosition);
    switch (_drag) {
      case _Drag.move:
        if (_moved) {
          _dropped(at);
          board.commit();
        } else if (!HardwareKeyboard.instance.isShiftPressed && _lastDownId != null) {
          board.picked
            ..clear()
            ..add(_lastDownId!);
          board.touch();
        }
      case _Drag.marquee:
        _marquee = null;
        board.touch();
      case _Drag.resize || _Drag.arrowEnd:
        board.commit();
      case _Drag.create:
        _create(board.tool, _downBoard, _moved ? Rect.fromPoints(_downBoard, at) : null);
      case _Drag.arrow:
        _finishArrow(at);
      case _Drag.ink:
        final ink = _ink;
        _ink = null;
        if (ink != null && ink.isNotEmpty) {
          final line = board.penLine(ink, color: board.penColor, width: board.penWidth, kind: board.penKind, on: _inkOn);
          // Over the image it is drawn on: right after the lines already there.
          board.add(line, pick: false);
          board.commit();
        }
      case _Drag.erase:
        if (_erased) board.commit();
      case _Drag.pan || _Drag.none:
        break;
    }
    _drag = _Drag.none;
    setState(() {});
  }

  void _signal(PointerSignalEvent e) {
    switch (e) {
      // A finger back on the trackpad stops the coast.
      case PointerScrollInertiaCancelEvent():
        _motion.stop();
      case PointerScrollEvent():
        final keys = HardwareKeyboard.instance;
        if (keys.isMetaPressed || keys.isControlPressed) {
          _motion.zoomBy(e.localPosition, math.exp(-e.scrollDelta.dy / 300));
        } else {
          _motion.wheelPan(e.scrollDelta);
        }
      case PointerScaleEvent():
        _motion.zoomBy(e.localPosition, e.scale);
      default:
        break;
    }
  }

  void _hoverAt(PointerHoverEvent e) {
    final hit = board.hit(toBoard(e.localPosition));
    final id = hit?.id;
    if (id != _hover) setState(() => _hover = id);
  }

  // ------------------------------------------------------------ controls

  /// The handles around one picked thing, in view points.
  List<Offset> _handles(Rect r) => [r.topLeft, r.topCenter, r.topRight, r.centerRight, r.bottomRight, r.bottomCenter, r.bottomLeft, r.centerLeft];

  BoardItem? get _single => board.picked.length == 1 ? board.item(board.picked.first) : null;

  /// The four dots that start an arrow, or add the next thing on that side.
  List<Offset> _dots(Rect r) => [
    r.topCenter - const Offset(0, 18),
    r.centerRight + const Offset(18, 0),
    r.bottomCenter + const Offset(0, 18),
    r.centerLeft - const Offset(18, 0),
  ];

  bool _hitControls(Offset local, Offset at) {
    // Folding a mind map branch.
    for (final node in board.items) {
      if (node.kind != ItemKind.mind || board.hiddenInMind(node)) continue;
      if (board.childrenOf(node.id).isEmpty) continue;
      final r = rectToLocal(node.rect);
      if ((local - Offset(r.right + 9, r.center.dy)).distance < 9) {
        node.collapsed = !node.collapsed;
        board.layoutMind(board.rootOf(node).id);
        board.commit();
        _drag = _Drag.none;
        return true;
      }
    }
    final one = _single;
    if (one == null) return false;
    if (one.kind == ItemKind.arrow) {
      final ends = board.arrowEnds(one);
      if (ends == null) return false;
      for (final (i, end) in [ends.$1, ends.$2].indexed) {
        if ((local - toLocal(end)).distance < 9) {
          _arrowEndIsFrom = i == 0;
          _drag = _Drag.arrowEnd;
          return true;
        }
      }
      return false;
    }
    final r = rectToLocal(one.rect);
    if (one.kind != ItemKind.mind) {
      for (final (i, h) in _handles(r).indexed) {
        if ((local - h).distance < 8) {
          _handle = i;
          _startRect = one.rect;
          _childStart = one.kind == ItemKind.image ? {for (final id in board.branchOf(one.id)) id: board.item(id)!.rect} : {};
          _drag = _Drag.resize;
          return true;
        }
      }
    }
    // A table grows by a row or a column from its edges.
    if (one.kind == ItemKind.table && board.editing == null) {
      if ((local - (r.centerRight + const Offset(16, 0))).distance < 10) {
        _tableAdd(one, column: true);
        return true;
      }
      if ((local - (r.bottomCenter + const Offset(0, 16))).distance < 10) {
        _tableAdd(one, column: false);
        return true;
      }
    }
    const noDots = {ItemKind.frame, ItemKind.table, ItemKind.chart, ItemKind.pen};
    if (noDots.contains(one.kind) || board.editing != null) return false;
    for (final (i, d) in _dots(r).indexed) {
      if ((local - d).distance < 9) {
        if (one.kind == ItemKind.mind) {
          // On a mind map the dots add ideas: right a child, down a sibling.
          final node = i == 1 || one.parent == null ? board.addMindNode(parentId: one.id) : board.addMindNode(siblingOf: one.id);
          board.commit();
          _startEditing(node);
          _drag = _Drag.none;
          return true;
        }
        _arrowFrom = ArrowEnd.item(one.id);
        _arrowTo = at;
        _drag = _Drag.arrow;
        _quickSide = i;
        return true;
      }
    }
    return false;
  }

  /// The side a dot was on, for a click that adds the next thing there.
  int? _quickSide;

  /// Takes away the drawn lines the eraser passes over.
  void _eraseAt(Offset at) {
    final gone = [
      for (final item in board.items)
        if (item.kind == ItemKind.pen && item.rect.inflate(12).contains(at) && board.nearPen(item, at, 9 / board.zoom)) item.id,
    ];
    if (gone.isEmpty) return;
    final picked = {...board.picked};
    board.picked
      ..clear()
      ..addAll(gone);
    // Taken away now, kept for undo when the drag ends.
    final keep = board.items.where((i) => !gone.contains(i.id)).toList();
    board.items
      ..clear()
      ..addAll(keep);
    board.picked
      ..clear()
      ..addAll(picked.where((id) => !gone.contains(id)));
    _erased = true;
    board.reindex();
    board.touch();
  }

  void _resize(Offset at) {
    final one = _single;
    if (one == null) return;
    final d = at - _downBoard;
    var l = _startRect.left, t = _startRect.top, r = _startRect.right, b = _startRect.bottom;
    switch (_handle) {
      case 0:
        l += d.dx;
        t += d.dy;
      case 1:
        t += d.dy;
      case 2:
        r += d.dx;
        t += d.dy;
      case 3:
        r += d.dx;
      case 4:
        r += d.dx;
        b += d.dy;
      case 5:
        b += d.dy;
      case 6:
        l += d.dx;
        b += d.dy;
      case 7:
        l += d.dx;
    }
    // Shift keeps the shape of it. An image keeps it unless Shift is held.
    if ((HardwareKeyboard.instance.isShiftPressed != (one.kind == ItemKind.image)) && _handle.isEven) {
      final ratio = _startRect.width / math.max(_startRect.height, 1);
      final w = (r - l).abs(), h = (b - t).abs();
      if (w / ratio > h) {
        final nh = w / ratio;
        if (_handle == 0 || _handle == 2) {
          t = b - nh;
        } else {
          b = t + nh;
        }
      } else {
        final nw = h * ratio;
        if (_handle == 0 || _handle == 6) {
          l = r - nw;
        } else {
          r = l + nw;
        }
      }
    }
    const least = 24.0;
    if (r - l < least) {
      if (_handle == 0 || _handle == 6 || _handle == 7) {
        l = r - least;
      } else {
        r = l + least;
      }
    }
    if (b - t < least) {
      if (_handle <= 2) {
        t = b - least;
      } else {
        b = t + least;
      }
    }
    one
      ..x = l
      ..y = t
      ..w = r - l
      ..h = b - t;
    // Lines drawn on an image grow and shrink with it.
    if (_childStart.isNotEmpty) {
      final sx = one.w / math.max(_startRect.width, 1), sy = one.h / math.max(_startRect.height, 1);
      for (final e in _childStart.entries) {
        final c = board.item(e.key);
        if (c == null) continue;
        c
          ..x = one.x + (e.value.left - _startRect.left) * sx
          ..y = one.y + (e.value.top - _startRect.top) * sy
          ..w = e.value.width * sx
          ..h = e.value.height * sy;
      }
    }
    board.touch();
  }

  void _moveArrowEnd(Offset at) {
    final one = _single;
    if (one == null) return;
    final hit = board.hit(at, arrows: false);
    final other = _arrowEndIsFrom ? one.to?.item : one.from?.item;
    final end = hit != null && hit.id != other ? ArrowEnd.item(hit.id) : ArrowEnd.point(at);
    if (_arrowEndIsFrom) {
      one.from = end;
    } else {
      one.to = end;
    }
    board.touch();
  }

  void _finishArrow(Offset at) {
    final from = _arrowFrom;
    _arrowFrom = null;
    _arrowTo = null;
    final side = _quickSide;
    _quickSide = null;
    if (from == null) return;
    final hit = board.hit(at, arrows: false);
    final source = board.item(from.item);
    // A click on a dot, not a drag: the next thing on that side, joined.
    if (!_moved && source != null && side != null) {
      final gap = 80.0;
      final shift = switch (side) {
        0 => Offset(0, -(source.h + gap)),
        1 => Offset(source.w + gap, 0),
        2 => Offset(0, source.h + gap),
        _ => Offset(-(source.w + gap), 0),
      };
      final next = source.copy(id: board.newId())
        ..x = source.x + shift.dx
        ..y = source.y + shift.dy
        ..text = '';
      board.add(next);
      board.add(BoardItem(id: board.newId(), kind: ItemKind.arrow, from: ArrowEnd.item(source.id), to: ArrowEnd.item(next.id), line: 'straight'), pick: false);
      board.commit();
      _startEditing(next);
      return;
    }
    if (!_moved && from.item == null) return;
    if ((at - _downBoard).distance < 8 && hit == null) return;
    final to = hit != null && hit.id != from.item ? ArrowEnd.item(hit.id) : ArrowEnd.point(at);
    final arrow = BoardItem(id: board.newId(), kind: ItemKind.arrow, from: from, to: to, line: source != null && hit != null ? 'curve' : 'straight');
    board.add(arrow);
    board.tool = BoardTool.select;
    board.commit();
  }

  /// A mind map node dropped on another node hangs from it after.
  void _dropped(Offset at) {
    final one = _single;
    if (one == null || one.kind != ItemKind.mind) return;
    final under = board.items.reversed
        .where((i) => i.kind == ItemKind.mind && i.id != one.id && !board.branchOf(one.id).contains(i.id) && i.rect.contains(at))
        .firstOrNull;
    final oldRoot = board.rootOf(one).id;
    if (under != null) {
      one.parent = under.id;
      under.collapsed = false;
      board.layoutMind(board.rootOf(under).id);
      if (oldRoot != board.rootOf(under).id) board.layoutMind(oldRoot);
    } else if (one.parent != null) {
      // Moved off its place: the map puts it back in order.
      board.layoutMind(oldRoot);
    }
  }

  // ------------------------------------------------------------ making

  void _create(BoardTool tool, Offset at, Rect? box) {
    final id = board.newId();
    BoardItem item;
    switch (tool) {
      case BoardTool.sticky:
        item = BoardItem(id: id, kind: ItemKind.sticky, w: 180, h: 180, fill: BoardColors.paper.first, fontSize: 16);
      case BoardTool.text:
        item = BoardItem(id: id, kind: ItemKind.text, w: 260, h: 40, align: 'left', fontSize: 18);
      case BoardTool.shape:
        item = BoardItem(
          id: id,
          kind: ItemKind.shape,
          w: 160,
          h: board.nextShape == 'ellipse' || board.nextShape == 'star' ? 160 : 100,
          shape: board.nextShape,
        );
      case BoardTool.mind:
        item = BoardItem(id: id, kind: ItemKind.mind, w: 160, h: 52, text: '');
      case BoardTool.table:
        item = BoardItem(
          id: id,
          kind: ItemKind.table,
          w: 390,
          h: 144,
          cells: [
            ['Name', 'Q1', 'Q2'],
            ['', '', ''],
            ['', '', ''],
            ['Total', '=SUM(B2:B3)', '=SUM(C2:C3)'],
          ],
        );
      case BoardTool.chart:
        // A chart comes with its table, beside it: change the numbers, the
        // chart follows.
        final table = BoardItem(
          id: board.newId(),
          kind: ItemKind.table,
          x: at.dx - 340 - 30,
          y: at.dy - 90,
          w: 340,
          h: 180,
          cells: [
            ['Month', 'Sales', 'Costs'],
            ['Jan', '120', '80'],
            ['Feb', '160', '95'],
            ['Mar', '210', '110'],
            ['Apr', '190', '120'],
          ],
        );
        board.add(table, pick: false);
        item = BoardItem(id: id, kind: ItemKind.chart, w: 440, h: 300, source: table.id, text: 'Sales and costs', x: at.dx, y: at.dy - 150);
        board.add(item);
        board.tool = BoardTool.select;
        board.commit();
        return;
      case BoardTool.frame:
        final size = board.nextPreset == 'slide' ? const Size(960, 540) : Board.presetSize(board.nextPreset);
        final count = board.items.where((i) => i.kind == ItemKind.frame).length + 1;
        item = BoardItem(id: id, kind: ItemKind.frame, w: size.width, h: size.height, preset: board.nextPreset, text: 'Frame $count');
        // Frames sit under the rest.
        board.items.insert(0, item);
        board.picked
          ..clear()
          ..add(id);
        final r = box != null && box.width > 40 ? box : Rect.fromLTWH(at.dx, at.dy, size.width, size.height);
        item
          ..x = r.left
          ..y = r.top
          ..w = r.width
          ..h = r.height;
        board.tool = BoardTool.select;
        board.commit();
        board.touch();
        return;
      case BoardTool.widget:
        final size = WireItem.sizeOf(board.nextWidget);
        item = BoardItem(id: id, kind: ItemKind.widget, w: size.width, h: size.height, widget: board.nextWidget, fontSize: 15, align: 'left');
      default:
        return;
    }
    if (box != null && box.width > 12 && box.height > 12) {
      item
        ..x = box.left
        ..y = box.top
        ..w = box.width
        ..h = box.height;
    } else {
      item
        ..x = at.dx - item.w / 2
        ..y = at.dy - item.h / 2;
    }
    board.add(item);
    board.tool = BoardTool.select;
    board.commit();
    if (tool == BoardTool.sticky || tool == BoardTool.text || tool == BoardTool.mind || tool == BoardTool.shape) _startEditing(item);
  }

  void _tableAdd(BoardItem table, {required bool column}) {
    final cells = table.cells!;
    if (column) {
      final cols = cells.fold<int>(0, (m, r) => math.max(m, r.length));
      for (final row in cells) {
        while (row.length < cols) {
          row.add('');
        }
        row.add('');
      }
      table.w += table.w / cols;
    } else {
      final cols = cells.fold<int>(0, (m, r) => math.max(m, r.length));
      cells.add(List.filled(cols, '', growable: true));
      table.h += table.h / (cells.length - 1);
    }
    board.commit();
  }

  // ------------------------------------------------------------ typing

  void _startEditing(BoardItem item, {Offset? at, String? first}) {
    if (item.kind == ItemKind.arrow) return;
    if (item.kind == ItemKind.frame) {
      unawaited(_renameFrame(item));
      return;
    }
    board.picked
      ..clear()
      ..add(item.id);
    if (item.kind == ItemKind.table) {
      final cells = item.cells ?? const <List<String>>[];
      final rows = cells.length, cols = cells.fold<int>(0, (m, r) => math.max(m, r.length));
      final p = at ?? item.rect.topLeft;
      final r = ((p.dy - item.y) / (item.h / rows)).floor().clamp(0, rows - 1);
      final c = ((p.dx - item.x) / (item.w / cols)).floor().clamp(0, cols - 1);
      board.editCell = (r, c);
    }
    if (first != null) item.text = first;
    board.editing = item.id;
    board.touch();
  }

  void _endEditing() {
    // The field's own losing of the keyboard saves it.
    _focus.requestFocus();
  }

  void _editDone(BoardItem item, String text, LogicalKeyboardKey? key) {
    if (board.editing != item.id) return;
    item.text = text.trimRight();
    board.editing = null;
    _grow(item);
    if (item.kind == ItemKind.mind) board.layoutMind(board.rootOf(item).id);
    board.commit();
    _focus.requestFocus();
    if (item.kind == ItemKind.mind && key != null) {
      // Enter: the next idea beside it. Tab: one under it.
      final next = key == LogicalKeyboardKey.tab || item.parent == null ? board.addMindNode(parentId: item.id) : board.addMindNode(siblingOf: item.id);
      board.commit();
      WidgetsBinding.instance.addPostFrameCallback((_) => _startEditing(next));
    }
  }

  /// Notes and text grow to fit their words.
  void _grow(BoardItem item) {
    if (item.kind != ItemKind.sticky && item.kind != ItemKind.text && item.kind != ItemKind.shape) return;
    final pad = item.kind == ItemKind.sticky ? 28.0 : (item.kind == ItemKind.text ? 4.0 : 16.0);
    final padX = item.kind == ItemKind.sticky ? 28.0 : (item.kind == ItemKind.text ? 8.0 : 24.0);
    final tp = TextPainter(
      text: BoardText.span(item.text.isEmpty ? ' ' : item.text, size: item.fontSize, color: Colors.black, bold: item.bold),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(20, item.w - padX));
    final need = tp.height + pad;
    if (item.kind == ItemKind.text) {
      item.h = math.max(item.fontSize * 1.6, need);
    } else if (need > item.h) {
      item.h = need;
    }
  }

  Future<void> _renameFrame(BoardItem frame) async {
    final rect = rectToLocal(frame.rect);
    final box = context.findRenderObject() as RenderBox?;
    final global = box?.localToGlobal(rect.topLeft) ?? rect.topLeft;
    final text = TextEditingController(text: frame.text);
    await showBoardPopover<void>(
      context,
      anchor: Rect.fromLTWH(global.dx, global.dy - 30, 200, 26),
      width: 240,
      builder: (context) {
        final t = context.tk;
        return Container(
          decoration: BoxDecoration(
            color: t.pop,
            borderRadius: rounded(10),
            border: Border.all(color: t.popRim, width: .5),
            boxShadow: t.popShadow,
          ),
          padding: const EdgeInsets.all(10),
          child: TextField(
            controller: text,
            autofocus: true,
            style: t.body,
            decoration: InputDecoration.collapsed(
              hintText: 'Frame name',
              hintStyle: t.body.copyWith(color: t.t3),
            ),
            onSubmitted: (_) => Navigator.of(context).pop(),
          ),
        );
      },
    );
    frame.text = text.text.trim();
    text.dispose();
    board.commit();
  }

  // ------------------------------------------------------------ keys

  /// A box on the board being typed in, like Draw with AI, keeps its keys:
  /// there a letter is a letter, not a tool, and space is not the hand.
  static bool get _typingInBox => FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (_typingInBox) {
      if (_space) setState(() => _space = false);
      return KeyEventResult.ignored;
    }
    if (e.logicalKey == LogicalKeyboardKey.space) {
      if (e is KeyDownEvent && !_space && board.editing == null) setState(() => _space = true);
      if (e is KeyUpEvent && _space) setState(() => _space = false);
      return board.editing == null ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (board.editing != null) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final cmd = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
    final shift = keys.isShiftPressed;
    final k = e.logicalKey;
    bool handled(void Function() f) {
      f();
      return true;
    }

    final done = switch (k) {
      LogicalKeyboardKey.keyZ when cmd => handled(shift ? board.redo : board.undo),
      LogicalKeyboardKey.keyY when cmd => handled(board.redo),
      LogicalKeyboardKey.keyA when cmd => handled(() {
        board.picked
          ..clear()
          ..addAll(board.items.where((i) => !board.hiddenInMind(i)).map((i) => i.id));
        board.touch();
      }),
      LogicalKeyboardKey.keyD when cmd => handled(board.duplicatePicked),
      LogicalKeyboardKey.keyC when cmd => handled(() => unawaited(copy())),
      LogicalKeyboardKey.keyX when cmd => handled(() => unawaited(copy(cut: true))),
      LogicalKeyboardKey.keyV when cmd => handled(() => unawaited(paste())),
      LogicalKeyboardKey.keyS when cmd => handled(() => unawaited(widget.tab.save(askWhere: shift))),
      LogicalKeyboardKey.keyJ when cmd => handled(openAi),
      LogicalKeyboardKey.keyP when cmd && keys.isAltPressed => handled(present),
      LogicalKeyboardKey.equal || LogicalKeyboardKey.add when cmd => handled(() => _zoomBy(1.25)),
      LogicalKeyboardKey.minus when cmd => handled(() => _zoomBy(1 / 1.25)),
      LogicalKeyboardKey.digit0 when cmd => handled(() => _zoomTo(1)),
      LogicalKeyboardKey.digit1 when shift && !cmd => handled(() => fit()),
      LogicalKeyboardKey.digit2 when shift && !cmd => handled(() => fit(only: _pickedBounds)),
      LogicalKeyboardKey.bracketRight when cmd => handled(() => board.reorder(front: true)),
      LogicalKeyboardKey.bracketLeft when cmd => handled(() => board.reorder(front: false)),
      LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace => handled(board.removePicked),
      LogicalKeyboardKey.escape => handled(() {
        if (board.tool != BoardTool.select) {
          board.tool = BoardTool.select;
        } else {
          board.picked.clear();
          board.touch();
        }
        if (_aiAt != null) setState(() => _aiAt = null);
      }),
      LogicalKeyboardKey.arrowLeft ||
      LogicalKeyboardKey.arrowRight ||
      LogicalKeyboardKey.arrowUp ||
      LogicalKeyboardKey.arrowDown when board.picked.isNotEmpty && !cmd => handled(() {
        final step = shift ? 10.0 : 1.0;
        final by = switch (k) {
          LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
          LogicalKeyboardKey.arrowRight => Offset(step, 0),
          LogicalKeyboardKey.arrowUp => Offset(0, -step),
          _ => Offset(0, step),
        };
        board.moveBy(board.picked, by);
        board.commit();
      }),
      LogicalKeyboardKey.enter when _single != null => handled(() {
        final one = _single!;
        if (one.kind == ItemKind.mind && !shift) {
          final next = one.parent == null ? board.addMindNode(parentId: one.id) : board.addMindNode(siblingOf: one.id);
          board.commit();
          _startEditing(next);
        } else {
          _startEditing(one);
        }
      }),
      LogicalKeyboardKey.tab when _single?.kind == ItemKind.mind => handled(() {
        final next = board.addMindNode(parentId: _single!.id);
        board.commit();
        _startEditing(next);
      }),
      LogicalKeyboardKey.f2 when _single != null => handled(() => _startEditing(_single!)),
      LogicalKeyboardKey.slash when !cmd => handled(openAi),
      LogicalKeyboardKey.keyM when shift && !cmd => handled(_toggleMap),
      _ => false,
    };
    if (done) return KeyEventResult.handled;
    if (cmd || keys.isAltPressed || keys.isControlPressed) return KeyEventResult.ignored;

    // A letter with one thing picked starts typing in it; with nothing
    // picked, a letter picks a tool.
    final char = e.character;
    final one = _single;
    if (one != null &&
        char != null &&
        char.length == 1 &&
        char.codeUnitAt(0) >= 32 &&
        one.kind != ItemKind.frame &&
        one.kind != ItemKind.table &&
        one.kind != ItemKind.chart) {
      _startEditing(one, first: char);
      return KeyEventResult.handled;
    }
    if (board.picked.isEmpty) {
      final tool = switch (k) {
        LogicalKeyboardKey.keyV => BoardTool.select,
        LogicalKeyboardKey.keyH => BoardTool.hand,
        LogicalKeyboardKey.keyN || LogicalKeyboardKey.keyS => BoardTool.sticky,
        LogicalKeyboardKey.keyT => BoardTool.text,
        LogicalKeyboardKey.keyR => BoardTool.shape,
        LogicalKeyboardKey.keyO => BoardTool.shape,
        LogicalKeyboardKey.keyA || LogicalKeyboardKey.keyL => BoardTool.arrow,
        LogicalKeyboardKey.keyM => BoardTool.mind,
        LogicalKeyboardKey.keyG => BoardTool.table,
        LogicalKeyboardKey.keyC => BoardTool.chart,
        LogicalKeyboardKey.keyF => BoardTool.frame,
        LogicalKeyboardKey.keyW => BoardTool.widget,
        LogicalKeyboardKey.keyP || LogicalKeyboardKey.keyE => BoardTool.pen,
        _ => null,
      };
      if (k == LogicalKeyboardKey.keyI) {
        unawaited(pickImages());
        return KeyEventResult.handled;
      }
      if (tool == BoardTool.pen) board.penKind = k == LogicalKeyboardKey.keyE ? 'eraser' : (board.penKind == 'eraser' ? 'pen' : board.penKind);
      if (tool != null) {
        if (k == LogicalKeyboardKey.keyO) board.nextShape = 'ellipse';
        if (k == LogicalKeyboardKey.keyR) board.nextShape = 'round';
        board.tool = tool;
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Rect? get _pickedBounds {
    Rect? box;
    for (final id in board.picked) {
      final item = board.item(id);
      if (item == null || item.kind == ItemKind.arrow) continue;
      box = box == null ? item.rect : box.expandToInclude(item.rect);
    }
    return box;
  }

  // ------------------------------------------------------------ clipboard

  static const _clipKind = 'somme-board-clip';

  Future<void> copy({bool cut = false}) async {
    final ids = {...board.picked};
    for (final id in board.picked) {
      final kind = board.item(id)?.kind;
      if (kind == ItemKind.mind || kind == ItemKind.image) ids.addAll(board.branchOf(id));
      if (board.item(id)?.source case final s?) ids.add(s);
    }
    final items = [
      for (final item in board.items)
        if (ids.contains(item.id)) item,
    ];
    if (items.isEmpty) return;
    final pictures = board.assetsFor(items);
    await Clipboard.setData(
      ClipboardData(
        text: jsonEncode({
          'kind': _clipKind,
          'items': [for (final item in items) item.toJson()],
          if (pictures.isNotEmpty) 'assets': pictures,
        }),
      ),
    );
    if (cut) board.removePicked();
  }

  Future<void> paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    final at = _hover != null || _lastLocal != Offset.zero ? toBoard(_lastLocal) : _centre;
    // A picture, unless the text is the board's own copy or rows of cells.
    final rows = text?.trimRight().split(RegExp(r'\r?\n')) ?? const <String>[];
    final ours = text != null && text.contains('"$_clipKind"');
    final cells = rows.length > 1 && rows.every((l) => l.contains('\t'));
    if (!ours && !cells) {
      final picture = await Native.pasteImage();
      if (picture != null && picture.isNotEmpty) {
        await addImages([picture], at);
        return;
      }
    }
    if (text == null || text.trim().isEmpty) return;
    try {
      final json = jsonDecode(text);
      if (json is Map && json['kind'] == _clipKind && json['items'] is List) {
        final things = [for (final raw in json['items'] as List) ?BoardItem.fromJson(raw)];
        if (things.isEmpty) return;
        if (json['assets'] case final Map pictures) {
          for (final e in pictures.entries) {
            if (e.key is String && e.value is String) board.assets.putIfAbsent(e.key as String, () => e.value as String);
          }
        }
        Rect? box;
        for (final t in things.where((t) => t.kind != ItemKind.arrow)) {
          box = box == null ? t.rect : box.expandToInclude(t.rect);
        }
        board.addAll(things, shift: box == null ? const Offset(24, 24) : at - box.center);
        board.commit();
        return;
      }
    } catch (_) {}
    // Rows and columns from a spreadsheet become a table.
    final lines = text.trimRight().split(RegExp(r'\r?\n'));
    if (lines.length > 1 && lines.every((l) => l.contains('\t'))) {
      final cells = [for (final l in lines) l.split('\t').toList()];
      final cols = cells.fold<int>(0, (m, r) => math.max(m, r.length));
      for (final row in cells) {
        while (row.length < cols) {
          row.add('');
        }
      }
      board.add(BoardItem(id: board.newId(), kind: ItemKind.table, x: at.dx, y: at.dy, w: cols * 130.0, h: cells.length * 36.0, cells: cells));
      board.commit();
      return;
    }
    final note = BoardItem(
      id: board.newId(),
      kind: ItemKind.sticky,
      x: at.dx - 90,
      y: at.dy - 90,
      w: 180,
      h: 180,
      fill: BoardColors.paper.first,
      fontSize: 16,
      text: text.trim(),
    );
    _grow(note);
    board.add(note);
    board.commit();
  }

  // ------------------------------------------------------------ images

  static const imageKinds = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'];
  static bool isImage(String path) => imageKinds.contains(p.extension(path).replaceFirst('.', '').toLowerCase());

  /// Asks for pictures to put on the board, in the middle of the view.
  Future<void> pickImages() async {
    final List<picker.XFile> files;
    try {
      files = await picker.openFiles(
        acceptedTypeGroups: const [picker.XTypeGroup(label: 'Images', extensions: imageKinds)],
        confirmButtonText: 'Add',
      );
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    await addImageFiles([for (final f in files) f.path], _centre);
  }

  /// Puts these picture files on the board, side by side from [at].
  Future<void> addImageFiles(List<String> paths, Offset at) async {
    final all = <Uint8List>[];
    for (final path in paths.where(isImage)) {
      try {
        all.add(await File(path).readAsBytes());
      } on FileSystemException catch (e) {
        core.notes.show('Could not read ${p.basename(path)}: ${e.osError?.message ?? e.message}', bad: true);
      }
    }
    if (paths.isNotEmpty && all.isEmpty && !paths.any(isImage)) {
      core.notes.show('Only pictures go on a board: PNG, JPEG, GIF, WebP or BMP.', bad: true);
      return;
    }
    await addImages(all, at);
  }

  /// Puts pictures on the board, side by side, the first centred on [at].
  Future<void> addImages(List<Uint8List> pictures, Offset at) async {
    final made = <String>[];
    var x = at.dx;
    for (final bytes in pictures) {
      Size size;
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        size = Size(frame.image.width.toDouble(), frame.image.height.toDouble());
        frame.image.dispose();
        codec.dispose();
      } on Object {
        core.notes.show('That picture could not be read.', bad: true);
        continue;
      }
      // Big pictures come in at a size that fits the view.
      final most = 640 / math.max(board.zoom, .4);
      final scale = math.min(1.0, most / math.max(size.width, size.height));
      final w = size.width * scale, h = size.height * scale;
      final item = BoardItem(
        id: board.newId(),
        kind: ItemKind.image,
        x: made.isEmpty ? x - w / 2 : x,
        y: at.dy - h / 2,
        w: w,
        h: h,
        src: board.addAsset(bytes),
      );
      x = item.x + w + 24;
      board.add(item, pick: false);
      made.add(item.id);
    }
    if (made.isEmpty) return;
    board.picked
      ..clear()
      ..addAll(made);
    board.tool = BoardTool.select;
    board.commit();
  }

  /// Draws on the picked image: the pen, in red.
  void markUp() {
    board
      ..penKind = 'pen'
      ..penColor = board.penColor == 0xFF1C1C1E || board.penColor == 0xFFFFFFFF ? 0xFFFF3B30 : board.penColor
      ..tool = BoardTool.pen;
    board.picked.clear();
    board.touch();
  }

  // ------------------------------------------------------------ AI, present

  /// Opens the AI box: by what is picked, or at [at] on the board.
  void openAi({Offset? at}) {
    final about = {...board.picked};
    Offset spot;
    if (at != null) {
      spot = at;
    } else if (_pickedBounds case final box?) {
      spot = Offset(box.right + 60, box.top);
    } else {
      spot = _centre - const Offset(200, 120);
    }
    setState(() {
      _aiAt = spot;
      _aiAbout = at != null ? {} : about;
    });
  }

  /// Brings these things into view when they are not all in it.
  void _reveal(List<String> ids) {
    Rect? box;
    for (final id in ids) {
      final item = board.item(id);
      if (item == null || item.kind == ItemKind.arrow) continue;
      box = box == null ? item.rect : box.expandToInclude(item.rect);
    }
    if (box == null) return;
    final seen = Rect.fromLTWH(board.view.dx, board.view.dy, _size.width / board.zoom, (_size.height - 70) / board.zoom);
    if (seen.contains(box.topLeft) && seen.contains(box.bottomRight)) return;
    fit(only: box.inflate(40));
  }

  void present() {
    unawaited(
      Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: Motion.medium,
          pageBuilder: (context, a, b) => Present(board: board),
          transitionsBuilder: (context, a, b, child) => FadeTransition(
            opacity: CurvedAnimation(parent: a, curve: Motion.smooth, reverseCurve: Motion.exit),
            child: child,
          ),
        ),
      ),
    );
  }

  void _context(Offset global, Offset at) {
    final hit = board.hit(at);
    if (hit != null && !board.picked.contains(hit.id)) {
      board.picked
        ..clear()
        ..add(hit.id);
      board.touch();
    }
    final any = board.picked.isNotEmpty;
    unawaited(
      showPopMenu(
        context,
        at: global,
        width: 220,
        items: [
          MenuEntry(
            any ? 'Ask AI about this…' : 'Draw with AI here…',
            icon: LucideIcons300.sparkles,
            hint: os.shortcutLabel('J'),
            onTap: () => any ? openAi() : openAi(at: at),
          ),
          MenuEntry.divider,
          if (any) ...[
            MenuEntry('Copy', icon: LucideIcons300.copy, hint: os.shortcutLabel('C'), onTap: () => unawaited(copy())),
            MenuEntry('Duplicate', icon: LucideIcons300.copyPlus, hint: os.shortcutLabel('D'), onTap: board.duplicatePicked),
            MenuEntry('Bring to Front', icon: LucideIcons300.bringToFront, hint: os.shortcutLabel(']'), onTap: () => board.reorder(front: true)),
            MenuEntry('Send to Back', icon: LucideIcons300.sendToBack, hint: os.shortcutLabel('['), onTap: () => board.reorder(front: false)),
            MenuEntry.divider,
            MenuEntry('Delete', icon: LucideIcons300.trash2, danger: true, hint: '⌫', onTap: board.removePicked),
          ] else ...[
            MenuEntry('Paste', icon: LucideIcons300.clipboard, hint: os.shortcutLabel('V'), onTap: () => unawaited(paste())),
            MenuEntry('Sticky Note', icon: LucideIcons300.stickyNote, hint: 'N', onTap: () => _create(BoardTool.sticky, at, null)),
            MenuEntry('Mind Map', icon: LucideIcons300.network, hint: 'M', onTap: () => _create(BoardTool.mind, at, null)),
            MenuEntry('Table', icon: LucideIcons300.table, hint: 'G', onTap: () => _create(BoardTool.table, at, null)),
            MenuEntry.divider,
            MenuEntry('Fit Everything', icon: LucideIcons300.scan, hint: '⇧1', onTap: fit),
          ],
        ],
      ),
    );
  }

  // ------------------------------------------------------------ drawing

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final look = BoardLook(t);
    return LayoutBuilder(
      builder: (context, box) {
        _size = box.biggest;
        // Things sit on one layer the camera moves. A board of a few hundred
        // things is built whole; a bigger one around what is seen, so it is
        // built again only after a pan of a screen or so.
        final seen = board.camera.seen(_size);
        final kept = _kept = board.items.length <= 400 || _size.isEmpty ? Rect.largest : seen.inflate(math.max(seen.width, seen.height));
        final area = (board.bounds ?? Rect.zero).inflate(240);
        final frames = <Widget>[], rest = <Widget>[], named = <BoardItem>[];
        final now = DateTime.now().millisecondsSinceEpoch;
        _fresh.removeWhere((_, at) => now - at > 1500);
        for (final item in board.items) {
          if (item.kind == ItemKind.arrow || board.hiddenInMind(item)) continue;
          if (!kept.overlaps(item.rect.inflate(30))) continue;
          final placed = _place(item, look, area.topLeft, fresh: _fresh.containsKey(item.id));
          (item.kind == ItemKind.frame ? frames : rest).add(placed);
          if (item.kind == ItemKind.frame) named.add(item);
        }
        return Focus(
          focusNode: _focus,
          onKeyEvent: _key,
          child: Stack(
            children: [
              Positioned.fill(
                child: DropTarget(
                  enable: widget.front,
                  onDragEntered: (_) => setState(() => _dropOver = true),
                  onDragExited: (_) => setState(() => _dropOver = false),
                  onDragDone: (drop) {
                    setState(() => _dropOver = false);
                    unawaited(addImageFiles([for (final f in drop.files) f.path], toBoard(drop.localPosition)));
                  },
                  child: MouseRegion(
                    cursor: _cursor,
                    onHover: _hoverAt,
                    onExit: (_) => setState(() => _hover = null),
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: _down,
                      onPointerMove: _move,
                      onPointerUp: _up,
                      onPointerCancel: (_) => _drag = _Drag.none,
                      onPointerSignal: _signal,
                      onPointerPanZoomStart: _motion.pinchStart,
                      onPointerPanZoomUpdate: _motion.pinchUpdate,
                      onPointerPanZoomEnd: _motion.pinchEnd,
                      child: RepaintBoundary(
                        child: ClipRect(
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: GridPainter(camera: board.camera, color: look.faint),
                                ),
                              ),
                              if (named.isNotEmpty)
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child: ListenableBuilder(
                                      listenable: board.camera,
                                      builder: (context, _) => Stack(clipBehavior: Clip.none, children: [for (final frame in named) _frameName(frame, look)]),
                                    ),
                                  ),
                                ),
                              Positioned.fill(
                                child: CameraPlane(
                                  camera: board.camera,
                                  area: area,
                                  children: [
                                    ...frames,
                                    Positioned(
                                      left: 0,
                                      top: 0,
                                      width: area.width,
                                      height: area.height,
                                      child: IgnorePointer(
                                        child: CustomPaint(
                                          painter: _InBoard(
                                            view: area.topLeft,
                                            zoom: 1,
                                            inner: LinesPainter(
                                              board: board,
                                              ink: look.line,
                                              accent: t.accent,
                                              revision: 0,
                                              preview: _drag == _Drag.arrow && _arrowFrom != null && _arrowTo != null ? (_arrowStart(), _arrowTo!) : null,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    ...rest,
                                  ],
                                ),
                              ),
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: CustomPaint(
                                    painter: _Overlay(state: this, accent: t.accent, card: look.card, ink: look.ink),
                                  ),
                                ),
                              ),
                              // Files over the board: where they will go.
                              if (_dropOver)
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child: Container(
                                      margin: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: t.accent.withValues(alpha: .06),
                                        borderRadius: rounded(12),
                                        border: Border.all(color: t.accent.withValues(alpha: .6), width: 2),
                                      ),
                                      alignment: Alignment.center,
                                      child: Text('Drop pictures to put them on the board', style: t.bodyStrong.copyWith(color: t.accentText)),
                                    ),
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
              if (board.items.isEmpty && board.tool == BoardTool.select)
                Positioned.fill(
                  child: IgnorePointer(child: _Empty(keys: os.shortcutLabel)),
                ),
              ?_contextBar(look),
              Positioned(
                left: 0,
                right: 0,
                bottom: 14,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedSwitcher(
                        duration: Motion.fast,
                        switchInCurve: Motion.smooth,
                        switchOutCurve: Motion.exit,
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: SlideTransition(
                            position: Tween(begin: const Offset(0, .2), end: Offset.zero).animate(a),
                            child: child,
                          ),
                        ),
                        child: board.tool == BoardTool.pen
                            ? Padding(
                                key: const ValueKey('pen-bar'),
                                padding: const EdgeInsets.only(bottom: 8),
                                child: PenBar(board: board),
                              )
                            : const SizedBox.shrink(),
                      ),
                      ToolPalette(board: board, keys: os.shortcutLabel, onAi: openAi, onImage: () => unawaited(pickImages())),
                    ],
                  ),
                ),
              ),
              // The map of the whole board, over the zoom.
              if (_mapOn && board.items.isNotEmpty)
                Positioned(
                  right: 14,
                  bottom: 58,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: Motion.medium,
                    curve: Motion.smooth,
                    builder: (context, v, c) => Opacity(
                      opacity: v,
                      child: Transform.translate(offset: Offset(0, Motion.reduce ? 0 : 6 * (1 - v)), child: c),
                    ),
                    child: RepaintBoundary(
                      child: ListenableBuilder(
                        listenable: board.camera,
                        builder: (context, _) => MiniMap(
                          board: board,
                          look: look,
                          seen: board.camera.seen(_size),
                          onJump: (at) {
                            _motion.stop();
                            board.camera.place(_size.center(Offset.zero) - at * board.zoom, board.zoom);
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                right: 14,
                bottom: 14,
                child: ListenableBuilder(
                  listenable: board.camera,
                  builder: (context, _) =>
                      ZoomControl(mapOn: _mapOn, onMap: _toggleMap, zoom: board.zoom, onZoom: _zoomTo, onFit: fit, onActual: () => _zoomTo(1)),
                ),
              ),
              ?_aiBox(),
            ],
          ),
        );
      },
    );
  }

  Offset _arrowStart() {
    final from = _arrowFrom!;
    final item = board.item(from.item);
    return item == null ? from.point ?? _downBoard : Board.edgePoint(item, _arrowTo ?? item.rect.center);
  }

  MouseCursor get _cursor {
    if (_drag == _Drag.pan) return SystemMouseCursors.grabbing;
    if (_panning) return SystemMouseCursors.grab;
    if (board.tool == BoardTool.pen) return board.penKind == 'eraser' ? SystemMouseCursors.disappearing : SystemMouseCursors.precise;
    if (board.tool != BoardTool.select) return SystemMouseCursors.precise;
    return SystemMouseCursors.basic;
  }

  /// A thing at its place on the layer the camera moves, from the
  /// layer's top left at [origin], in board points.
  Widget _place(BoardItem item, BoardLook look, Offset origin, {required bool fresh}) {
    Widget child = ItemView(board: board, item: item, look: look, onEditEnd: _editDone);
    if (fresh) {
      child = TweenAnimationBuilder<double>(
        key: ValueKey('in-${item.id}'),
        tween: Tween(begin: 0, end: 1),
        duration: Motion.medium,
        curve: Motion.smooth,
        builder: (context, v, c) => Opacity(
          opacity: v,
          child: Transform.scale(scale: Motion.reduce ? 1 : .92 + .08 * v, child: c),
        ),
        child: child,
      );
    }
    return Positioned(key: ValueKey(item.id), left: item.x - origin.dx, top: item.y - origin.dy, width: item.w, height: item.h, child: child);
  }

  Widget _frameName(BoardItem frame, BoardLook look) {
    final r = rectToLocal(frame.rect);
    final picked = board.picked.contains(frame.id);
    return Positioned(
      key: ValueKey('name-${frame.id}'),
      left: r.left,
      top: r.top - 22,
      width: math.max(60, r.width),
      height: 20,
      child: IgnorePointer(
        child: Text(
          frame.text.isEmpty ? 'Frame' : frame.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: picked ? context.tk.accentText : look.ink.withValues(alpha: .6)),
        ),
      ),
    );
  }

  Widget? _aiBox() {
    final at = _aiAt;
    if (at == null) return null;
    const w = 400.0;
    return ListenableBuilder(
      key: ValueKey('ai-$at'),
      listenable: board.camera,
      builder: (context, child) {
        final p = toLocal(at);
        return Positioned(
          left: p.dx.clamp(10.0, math.max(10.0, _size.width - w - 10)).toDouble(),
          top: p.dy.clamp(10.0, math.max(10.0, _size.height - 260)).toDouble(),
          child: child!,
        );
      },
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Motion.medium,
        curve: Motion.smooth,
        builder: (context, v, c) => Opacity(
          opacity: v,
          child: Transform.translate(offset: Offset(0, Motion.reduce ? 0 : 6 * (1 - v)), child: c),
        ),
        child: AiBox(
          board: board,
          about: _aiAbout,
          anchor: at,
          onDrawn: _reveal,
          onClose: () {
            setState(() => _aiAt = null);
            _focus.requestFocus();
          },
        ),
      ),
    );
  }

  // ------------------------------------------------------------ the bar over a pick

  Widget? _contextBar(BoardLook look) {
    if (board.picked.isEmpty || _drag == _Drag.move || _drag == _Drag.resize || _drag == _Drag.marquee || board.editing != null) return null;
    final items = [for (final id in board.picked) ?board.item(id)];
    if (items.isEmpty) return null;
    Rect? box;
    for (final item in items) {
      final r = item.kind == ItemKind.arrow ? _arrowBox(item) : item.rect;
      if (r == null) continue;
      box = box == null ? r : box.expandToInclude(r);
    }
    if (box == null) return null;
    final around = box;
    final kinds = {for (final i in items) i.kind};
    final one = items.length == 1 ? items.first : null;
    final buttons = <Widget>[];
    void gap() => buttons.add(Container(width: 1, height: 18, margin: const EdgeInsets.symmetric(horizontal: 4), color: context.tk.line));

    const noFill = {ItemKind.arrow, ItemKind.text, ItemKind.pen, ItemKind.image};
    const noText = {ItemKind.arrow, ItemKind.frame, ItemKind.chart, ItemKind.pen, ItemKind.image};
    final targets = <Paint3>[
      if (kinds.any((k) => !noFill.contains(k))) Paint3.fill,
      if (kinds.any((k) => k == ItemKind.shape || k == ItemKind.arrow || k == ItemKind.mind || k == ItemKind.pen)) Paint3.line,
      if (kinds.any((k) => !noText.contains(k))) Paint3.text,
    ];
    if (targets.isNotEmpty) {
      final first = items.first;
      final shown = first.kind == ItemKind.arrow || first.kind == ItemKind.pen ? first.stroke : (first.kind == ItemKind.text ? first.ink : first.fill);
      buttons.add(
        Builder(
          builder: (context) => ColorWell(
            color: shown != null ? Color(shown) : (first.kind == ItemKind.sticky ? look.fillOf(first) : null),
            onTap: () => _colors(context, targets),
          ),
        ),
      );
    }
    final texty = kinds.every(
      (k) => k == ItemKind.sticky || k == ItemKind.text || k == ItemKind.shape || k == ItemKind.mind || k == ItemKind.widget || k == ItemKind.table,
    );
    if (texty) {
      buttons
        ..add(
          BarButton(
            icon: LucideIcons300.aArrowDown,
            label: 'Smaller text',
            size: 30,
            iconSize: 15,
            onTap: () => _each((i) => i.fontSize = math.max(8, i.fontSize - 2)),
          ),
        )
        ..add(
          BarButton(
            icon: LucideIcons300.aArrowUp,
            label: 'Bigger text',
            size: 30,
            iconSize: 15,
            onTap: () => _each((i) => i.fontSize = math.min(96, i.fontSize + 2)),
          ),
        )
        ..add(
          BarButton(
            icon: LucideIcons300.bold,
            label: 'Bold',
            size: 30,
            iconSize: 15,
            on: items.every((i) => i.bold),
            onTap: () {
              final on = !items.every((i) => i.bold);
              _each((i) => i.bold = on);
            },
          ),
        );
      if (kinds.every((k) => k == ItemKind.sticky || k == ItemKind.text || k == ItemKind.shape)) {
        final align = items.first.align;
        buttons.add(
          BarButton(
            icon: align == 'left' ? LucideIcons300.textAlignStart : (align == 'right' ? LucideIcons300.textAlignEnd : LucideIcons300.textAlignCenter),
            label: 'Line up the text',
            size: 30,
            iconSize: 15,
            onTap: () {
              final next = align == 'left' ? 'center' : (align == 'center' ? 'right' : 'left');
              _each((i) => i.align = next);
            },
          ),
        );
      }
    }
    if (kinds.length == 1 && kinds.first == ItemKind.shape) {
      gap();
      buttons.add(
        Builder(
          builder: (context) => BarButton(
            icon: ToolPalette.shapes.firstWhere((s) => s.$1 == items.first.shape, orElse: () => ToolPalette.shapes.first).$3,
            label: 'Shape',
            size: 30,
            iconSize: 15,
            onTap: () => showPopMenuBelow(
              context,
              width: 180,
              items: [
                for (final (id, name, icon) in ToolPalette.shapes)
                  MenuEntry(name, icon: icon, checked: items.first.shape == id, onTap: () => _each((i) => i.shape = id)),
              ],
            ),
          ),
        ),
      );
    }
    if (kinds.length == 1 && kinds.first == ItemKind.arrow) {
      final a = items.first;
      buttons
        ..add(
          BarButton(
            icon: a.line == 'curve' ? LucideIcons300.spline : (a.line == 'elbow' ? LucideIcons300.cornerDownRight : LucideIcons300.moveRight),
            label: 'Line: ${a.line}',
            size: 30,
            iconSize: 15,
            onTap: () => _each((i) => i.line = i.line == 'curve' ? 'straight' : (i.line == 'straight' ? 'elbow' : 'curve')),
          ),
        )
        ..add(
          BarButton(
            icon: a.head == 'arrow' ? LucideIcons300.arrowRight : (a.head == 'dot' ? LucideIcons300.circleDot : LucideIcons300.minus),
            label: 'Tip: ${a.head}',
            size: 30,
            iconSize: 15,
            onTap: () => _each((i) => i.head = i.head == 'arrow' ? 'dot' : (i.head == 'dot' ? 'none' : 'arrow')),
          ),
        )
        ..add(BarButton(icon: LucideIcons300.ellipsis, label: 'Dashed', on: a.dashed, size: 30, iconSize: 15, onTap: () => _each((i) => i.dashed = !i.dashed)))
        ..add(BarButton(icon: LucideIcons300.textCursor, label: 'Label', size: 30, iconSize: 15, onTap: () => _labelArrow(a)));
    }
    if (one?.kind == ItemKind.mind) {
      gap();
      buttons
        ..add(
          BarButton(
            icon: LucideIcons300.cornerDownRight,
            label: 'Add an idea under it  (Tab)',
            size: 30,
            iconSize: 15,
            onTap: () {
              final next = board.addMindNode(parentId: one!.id);
              board.commit();
              _startEditing(next);
            },
          ),
        )
        ..add(
          BarButton(
            icon: LucideIcons300.layoutList,
            label: 'Tidy the map',
            size: 30,
            iconSize: 15,
            onTap: () {
              board.layoutMind(board.rootOf(one!).id);
              board.commit();
            },
          ),
        );
    }
    if (one?.kind == ItemKind.table) {
      gap();
      buttons
        ..add(BarButton(icon: LucideIcons300.rows3, label: 'Add a row', size: 30, iconSize: 15, onTap: () => _tableAdd(one!, column: false)))
        ..add(BarButton(icon: LucideIcons300.columns3, label: 'Add a column', size: 30, iconSize: 15, onTap: () => _tableAdd(one!, column: true)))
        ..add(
          BarButton(
            icon: LucideIcons300.heading,
            label: 'Header row',
            on: one!.header,
            size: 30,
            iconSize: 15,
            onTap: () => _each((i) => i.header = !i.header),
          ),
        )
        ..add(BarButton(icon: LucideIcons300.chartColumn, label: 'Chart this table', size: 30, iconSize: 15, onTap: () => _chartFrom(one)));
    }
    if (one?.kind == ItemKind.chart) {
      gap();
      for (final (kind, icon) in const [
        ('bar', LucideIcons300.chartColumn),
        ('line', LucideIcons300.chartLine),
        ('area', LucideIcons300.chartArea),
        ('pie', LucideIcons300.chartPie),
      ]) {
        buttons.add(
          BarButton(
            icon: icon,
            label: '${kind[0].toUpperCase()}${kind.substring(1)} chart',
            on: one!.chart == kind,
            size: 30,
            iconSize: 15,
            onTap: () => _each((i) => i.chart = kind),
          ),
        );
      }
    }
    if (one?.kind == ItemKind.frame) {
      gap();
      buttons
        ..add(BarButton(icon: LucideIcons300.pencil, label: 'Rename', size: 30, iconSize: 15, onTap: () => _renameFrame(one!)))
        ..add(BarButton(icon: LucideIcons300.play, label: 'Present  (${os.isMac ? '⌥⌘P' : 'Ctrl+Alt+P'})', size: 30, iconSize: 15, onTap: present));
    }
    if (one?.kind == ItemKind.image) {
      gap();
      buttons.add(BarButton(icon: LucideIcons300.penLine, label: 'Draw on it  (P)', size: 30, iconSize: 15, onTap: markUp));
    }
    if (kinds.length == 1 && kinds.first == ItemKind.pen) {
      buttons
        ..add(
          BarButton(
            icon: LucideIcons300.minus,
            label: 'Thinner',
            size: 30,
            iconSize: 15,
            onTap: () => _each((i) => i.lineWidth = math.max(1, i.lineWidth - 1)),
          ),
        )
        ..add(
          BarButton(
            icon: LucideIcons300.plus,
            label: 'Thicker',
            size: 30,
            iconSize: 15,
            onTap: () => _each((i) => i.lineWidth = math.min(40, i.lineWidth + 1)),
          ),
        )
        ..add(
          BarButton(
            icon: LucideIcons300.highlighter,
            label: 'Highlighter',
            on: items.every((i) => i.pen == 'marker'),
            size: 30,
            iconSize: 15,
            onTap: () {
              final on = !items.every((i) => i.pen == 'marker');
              _each((i) => i.pen = on ? 'marker' : 'pen');
            },
          ),
        );
    }
    if (one?.kind == ItemKind.widget) {
      gap();
      buttons.add(
        Builder(
          builder: (context) => BarButton(
            icon: WireItem.kinds.firstWhere((k) => k.$1 == one!.widget, orElse: () => WireItem.kinds.first).$3,
            label: 'Part',
            size: 30,
            iconSize: 15,
            onTap: () => showPopMenuBelow(
              context,
              width: 180,
              items: [
                for (final (id, name, icon) in WireItem.kinds)
                  MenuEntry(name, icon: icon, checked: one!.widget == id, onTap: () => _each((i) => i.widget = id)),
              ],
            ),
          ),
        ),
      );
    }
    gap();
    buttons
      ..add(
        BarButton(
          icon: LucideIcons300.sparkles,
          label: 'Ask AI about this  (${os.shortcutLabel('J')})',
          size: 30,
          iconSize: 15,
          color: context.tk.accentText,
          onTap: openAi,
        ),
      )
      ..add(BarButton(icon: LucideIcons300.copyPlus, label: 'Duplicate  (${os.shortcutLabel('D')})', size: 30, iconSize: 15, onTap: board.duplicatePicked))
      ..add(BarButton(icon: LucideIcons300.trash2, label: 'Delete  (⌫)', size: 30, iconSize: 15, onTap: board.removePicked));

    final width = buttons.length * 31.0 + 12;
    return ListenableBuilder(
      listenable: board.camera,
      builder: (context, child) {
        final r = rectToLocal(around);
        final above = r.top - 54 > 8;
        return Positioned(
          left: (r.center.dx - width / 2).clamp(8.0, math.max(8.0, _size.width - width - 8)).toDouble(),
          top: (above ? r.top - 52 : math.min(r.bottom + 14, _size.height - 120)).toDouble(),
          child: child!,
        );
      },
      child: GlassPanel(
        radius: 11,
        solid: true,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
      ),
    );
  }

  Rect? _arrowBox(BoardItem arrow) {
    final ends = board.arrowEnds(arrow);
    return ends == null ? null : Rect.fromPoints(ends.$1, ends.$2);
  }

  void _each(void Function(BoardItem item) change) {
    for (final id in board.picked) {
      if (board.item(id) case final item?) {
        change(item);
        if (item.kind == ItemKind.mind) board.layoutMind(board.rootOf(item).id);
      }
    }
    board.commit();
  }

  void _colors(BuildContext anchor, List<Paint3> targets) {
    final box = anchor.findRenderObject() as RenderBox?;
    if (box == null) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    unawaited(
      showBoardPopover<void>(
        context,
        anchor: rect,
        width: 268,
        builder: (context) => ColorPanel(
          board: board,
          targets: targets,
          onPick: (target, argb) {
            _each((i) {
              switch (target) {
                case Paint3.fill:
                  if (i.kind != ItemKind.arrow) i.fill = argb;
                case Paint3.line:
                  i.stroke = argb;
                case Paint3.text:
                  i.ink = argb;
              }
            });
          },
        ),
      ),
    );
  }

  Future<void> _labelArrow(BoardItem arrow) async {
    final ends = board.arrowEnds(arrow);
    if (ends == null) return;
    final mid = toLocal((ends.$1 + ends.$2) / 2);
    final box = context.findRenderObject() as RenderBox?;
    final global = box?.localToGlobal(mid) ?? mid;
    final text = TextEditingController(text: arrow.text);
    await showBoardPopover<void>(
      context,
      anchor: Rect.fromCenter(center: global, width: 10, height: 10),
      width: 220,
      builder: (context) {
        final t = context.tk;
        return Container(
          decoration: BoxDecoration(
            color: t.pop,
            borderRadius: rounded(10),
            border: Border.all(color: t.popRim, width: .5),
            boxShadow: t.popShadow,
          ),
          padding: const EdgeInsets.all(10),
          child: TextField(
            controller: text,
            autofocus: true,
            style: t.body,
            decoration: InputDecoration.collapsed(
              hintText: 'Label, like Yes',
              hintStyle: t.body.copyWith(color: t.t3),
            ),
            onSubmitted: (_) => Navigator.of(context).pop(),
          ),
        );
      },
    );
    arrow.text = text.text.trim();
    text.dispose();
    board.commit();
  }

  void _chartFrom(BoardItem table) {
    final chart = BoardItem(id: board.newId(), kind: ItemKind.chart, x: table.x + table.w + 40, y: table.y, w: 440, h: 300, source: table.id);
    board.add(chart);
    board.commit();
  }
}

/// Paints in board points.
class _InBoard extends CustomPainter {
  _InBoard({required this.view, required this.zoom, required this.inner});
  final Offset view;
  final double zoom;
  final CustomPainter inner;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(zoom)
      ..translate(-view.dx, -view.dy);
    inner.paint(canvas, size);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InBoard old) => true;
}

/// What is picked, its handles, and what the pointer is over.
class _Overlay extends CustomPainter {
  _Overlay({required this.state, required this.accent, required this.card, required this.ink}) : super(repaint: state.board.camera);
  final BoardViewState state;
  final Color accent, card, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final board = state.board;
    final line = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    // Hovered, not picked: a soft outline.
    if (state._hover case final id? when !board.picked.contains(id) && state._drag == _Drag.none) {
      final item = board.item(id);
      if (item != null && item.kind != ItemKind.arrow) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(state.rectToLocal(item.rect).inflate(3), const Radius.circular(6)),
          line..color = accent.withValues(alpha: .45),
        );
      }
    }
    line.color = accent;
    for (final id in board.picked) {
      final item = board.item(id);
      if (item == null || item.kind == ItemKind.arrow) continue;
      canvas.drawRRect(RRect.fromRectAndRadius(state.rectToLocal(item.rect).inflate(3), const Radius.circular(5)), line);
    }
    // Folding buttons on mind map nodes with branches.
    for (final node in board.items) {
      if (node.kind != ItemKind.mind || board.hiddenInMind(node)) continue;
      final kids = board.childrenOf(node.id).length;
      if (kids == 0) continue;
      final r = state.rectToLocal(node.rect);
      final c = Offset(r.right + 9, r.center.dy);
      final color = Color(board.branchColor(node));
      canvas.drawCircle(c, 7.5, Paint()..color = card);
      canvas.drawCircle(
        c,
        7.5,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      if (node.collapsed) {
        final tp = TextPainter(
          text: TextSpan(
            text: '${board.branchOf(node.id).length}',
            style: TextStyle(fontSize: 9, color: color, fontWeight: FontWeight.w700),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
      } else {
        canvas.drawLine(
          c - const Offset(3.5, 0),
          c + const Offset(3.5, 0),
          Paint()
            ..color = color
            ..strokeWidth = 1.4,
        );
      }
    }
    final one = state._single;
    if (one != null && board.editing == null && state._drag != _Drag.move) {
      if (one.kind == ItemKind.arrow) {
        final ends = board.arrowEnds(one);
        if (ends != null) {
          for (final p in [ends.$1, ends.$2]) {
            final c = state.toLocal(p);
            canvas.drawCircle(c, 5.5, Paint()..color = card);
            canvas.drawCircle(c, 5.5, line);
          }
        }
      } else {
        final r = state.rectToLocal(one.rect);
        if (one.kind != ItemKind.mind) {
          for (final h in state._handles(r)) {
            final box = Rect.fromCenter(center: h, width: 9, height: 9);
            canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(2)), Paint()..color = card);
            canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(2)), line);
          }
        }
        if (one.kind == ItemKind.table) {
          for (final p in [r.centerRight + const Offset(16, 0), r.bottomCenter + const Offset(0, 16)]) {
            _plus(canvas, p, accent);
          }
        } else if (one.kind != ItemKind.frame && one.kind != ItemKind.chart && one.kind != ItemKind.pen) {
          for (final (i, d) in state._dots(r).indexed) {
            if (one.kind == ItemKind.mind && i != 1 && i != 2) continue;
            _plus(canvas, d, accent, small: true);
          }
        }
      }
    }
    if (state._ink case final ink? when ink.isNotEmpty) {
      final pts = [for (final p in ink) state.toLocal(p)];
      final paint = PenPainter.paintFor(Color(board.penColor), board.penWidth * board.zoom, board.penKind == 'marker');
      if (pts.length == 1) {
        canvas.drawCircle(pts.first, paint.strokeWidth / 2, Paint()..color = paint.color);
      } else {
        canvas.drawPath(PenPainter.path(pts), paint);
      }
    }
    if (state._marquee case final m?) {
      final r = state.rectToLocal(m);
      canvas.drawRect(r, Paint()..color = accent.withValues(alpha: .08));
      canvas.drawRect(r, line..strokeWidth = 1);
    }
    // While an arrow is drawn, what it would join.
    if (state._drag == _Drag.arrow && state._arrowTo != null) {
      final hit = board.hit(state._arrowTo!, arrows: false);
      if (hit != null && hit.id != state._arrowFrom?.item) {
        canvas.drawRRect(RRect.fromRectAndRadius(state.rectToLocal(hit.rect).inflate(4), const Radius.circular(6)), line..strokeWidth = 2);
      }
    }
    // A thing being made by dragging.
    if (state._drag == _Drag.create && state._moved && state.board.tool != BoardTool.arrow) {
      final r = Rect.fromPoints(state.toLocal(state._downBoard), state.toLocal(state._lastBoard));
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(6)), Paint()..color = accent.withValues(alpha: .1));
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(6)), line..strokeWidth = 1.2);
    }
  }

  void _plus(Canvas canvas, Offset c, Color accent, {bool small = false}) {
    final r = small ? 7.0 : 9.0;
    canvas.drawCircle(c, r, Paint()..color = accent);
    final p = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(c - Offset(r * .45, 0), c + Offset(r * .45, 0), p);
    canvas.drawLine(c - Offset(0, r * .45), c + Offset(0, r * .45), p);
  }

  @override
  bool shouldRepaint(_Overlay old) => true;
}

/// What an empty board says.
class _Empty extends StatelessWidget {
  const _Empty({required this.keys});
  final String Function(String key) keys;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons300.sparkles, size: 26, color: t.accentText),
          const SizedBox(height: 12),
          Text('An empty board', style: t.title),
          const SizedBox(height: 6),
          Text(
            'Double-click for a sticky note. Press M for a mind map, G for a table, F for a slide.\nOr press ${keys('J')} and say what to draw.',
            textAlign: TextAlign.center,
            style: t.small.copyWith(height: 1.5),
          ),
        ],
      ),
    );
  }
}
