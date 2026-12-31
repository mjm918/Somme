import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../features/board/board_items.dart';
import '../features/board/board_make.dart';
import '../features/board/board_model.dart';
import '../features/board/board_paint.dart';
import '../theme/app_themes.dart';
import '../theme/tokens.dart';
import '../widgets/canvas_camera.dart';
import 'look.dart';

/// The computers' own colours, which boards are drawn with.
AppTheme boardColours({required bool dark}) => appThemeNamed('', dark: dark);

/// How things on a board look here: as on the computers, dark or light.
BoardLook boardLook(BuildContext context) {
  final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
  return _looks[dark] ??= BoardLook(Tokens.from(boardColours(dark: dark)));
}

final _looks = <bool, BoardLook>{};

enum _Does { nothing, move, look, resize, draw, erase, arrow }

/// A board under fingers. Two of them move and zoom it, and one does what
/// the tool says; with the first tool it picks, moves what is picked, and
/// moves the board anywhere else.
class BoardTouch extends StatefulWidget {
  const BoardTouch({super.key, required this.board, required this.room, required this.onHold, required this.onWords, required this.onBusy});
  final Board board;

  /// What lies over the board's edges, like the bars.
  final EdgeInsets room;

  /// A finger stayed on this, or on the bare board. The place is on the
  /// screen, and on the board.
  final void Function(BoardItem? item, Offset global, Offset at) onHold;

  /// The words of something that has none on the board itself, like the name
  /// of a frame, are to be changed.
  final ValueChanged<BoardItem> onWords;

  /// A finger is changing something.
  final ValueChanged<bool> onBusy;

  @override
  State<BoardTouch> createState() => BoardTouchState();
}

class BoardTouchState extends State<BoardTouch> with SingleTickerProviderStateMixin {
  Board get board => widget.board;
  late final _motion = CanvasMotion(board.camera, this);
  Size _size = Size.zero;

  /// The part of a big board that is built.
  Rect? _kept;

  @override
  void initState() {
    super.initState();
    board.addListener(_changed);
    board.camera.addListener(_cameraMoved);
  }

  @override
  void dispose() {
    _hold?.cancel();
    _comes?.cancel();
    board.removeListener(_changed);
    board.camera.removeListener(_cameraMoved);
    _motion.dispose();
    super.dispose();
  }

  String? _typing;

  void _changed() {
    if (board.editing != _typing) {
      _typing = board.editing;
      if (_typing != null) WidgetsBinding.instance.addPostFrameCallback((_) => _showTyping());
    }
    setState(() {});
  }

  void _cameraMoved() {
    final kept = _kept;
    if (kept == null || _size.isEmpty) return;
    final seen = board.camera.seen(_size);
    if (!kept.contains(seen.topLeft) || !kept.contains(seen.bottomRight)) setState(() {});
  }

  // ------------------------------------------------------------ places

  /// What the bars and the keyboard leave free.
  Rect get _free {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final room = widget.room;
    return Rect.fromLTRB(16, room.top + 12, _size.width - 16, _size.height - math.max(room.bottom, keyboard + 60) - 12);
  }

  Offset get middle => board.camera.toCanvas(_free.center);

  /// Shows everything, or [only] this, as big as fits.
  void fit({Rect? only, bool fly = true, double most = 1.2}) {
    final box = only ?? board.bounds, free = _free;
    if (_size.isEmpty || free.isEmpty) return;
    if (box == null) {
      _motion.stop();
      return board.camera.place(free.center, 1);
    }
    final z = math.min(free.width / math.max(box.width, 1), free.height / math.max(box.height, 1)).clamp(Board.minZoom, most).toDouble();
    final pan = free.center - box.center * z;
    if (fly) return _motion.flyTo(pan, z, _size);
    _motion.stop();
    board.camera.place(pan, z);
  }

  /// Brings what is typed in over the keyboard, big enough to read.
  void _showTyping() {
    final item = board.item(board.editing);
    if (item == null || !mounted || _size.isEmpty) return;
    var box = item.rect;
    if (board.editCell case (final row, final column) when item.kind == ItemKind.table) {
      final cells = item.cells ?? const <List<String>>[];
      final wide = item.w / math.max(1, cells.fold<int>(0, (most, row) => math.max(most, row.length))), high = item.h / math.max(1, cells.length);
      box = Rect.fromLTWH(item.x + wide * column, item.y + high * row, wide, high).inflate(high);
    }
    final free = _free, now = board.camera.rectToView(box);
    final readable = item.fontSize * board.zoom >= 13;
    if (readable && free.contains(now.topLeft) && free.contains(now.bottomRight)) return;
    fit(only: box, most: math.max(board.zoom, 16 / item.fontSize).clamp(.5, 2).toDouble());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The keyboard comes up a little after the typing starts.
    MediaQuery.viewInsetsOf(context);
    if (board.editing == null) return;
    _comes?.cancel();
    _comes = Timer(const Duration(milliseconds: 60), _showTyping);
  }

  Timer? _comes;

  // ------------------------------------------------------------ fingers

  final _fingers = <int, Offset>{};
  _Does _does = _Does.nothing;

  /// The first finger only came down: it may still be a tap, or stay.
  bool _maybe = false;
  Offset _from = Offset.zero, _fromBoard = Offset.zero;
  Timer? _hold;
  double _apart = 1;
  Offset _centre = Offset.zero;
  Rect _was = Rect.zero;

  /// What is being drawn, and an arrow on its way.
  List<Offset>? _ink;
  (ArrowEnd, Offset)? _arrow;
  bool _erased = false;

  /// Where a tap on something started an arrow that waits for its end.
  String? arrowFrom;

  Offset get _mid => _fingers.values.reduce((a, b) => a + b) / _fingers.length.toDouble();
  double get _span {
    final at = _fingers.values.toList();
    return at.length < 2 ? 1 : math.max(1, (at[0] - at[1]).distance);
  }

  Offset _on(Offset local) => board.camera.toCanvas(local);

  /// What is under a finger, which is wider than the tip of a mouse.
  BoardItem? _under(Offset local) {
    BoardItem? frame;
    for (final by in const [Offset.zero, Offset(0, -11), Offset(0, 11), Offset(-11, 0), Offset(11, 0)]) {
      final hit = board.hit(_on(local + by));
      if (hit != null && hit.kind != ItemKind.frame) return hit;
      frame ??= hit;
    }
    return frame;
  }

  /// The one picked thing that can be made bigger, and where its handle is.
  (BoardItem, Offset)? get handle {
    if (board.picked.length != 1 || board.editing != null || board.tool != BoardTool.select) return null;
    final item = board.item(board.picked.first);
    if (item == null || item.kind == ItemKind.arrow || item.kind == ItemKind.mind) return null;
    return (item, board.camera.toView(item.rect.bottomRight) + const Offset(6, 6));
  }

  void _down(PointerDownEvent e) {
    final local = e.localPosition;
    // From the edge the phone goes back a page.
    if (_fingers.isEmpty && !you && local.dx < 18) return;
    if (board.item(board.editing) case final typing? when board.camera.rectToView(typing.rect).inflate(6).contains(local)) return;
    _fingers[e.pointer] = local;
    if (_fingers.length > 1) {
      _hold?.cancel();
      // Two fingers move the board: what one had begun is dropped or done.
      _stopOne();
      _maybe = false;
      _does = _Does.look;
      _anew();
      return;
    }
    _motion.stop();
    _maybe = true;
    _does = _Does.nothing;
    _from = local;
    _fromBoard = _on(local);
    _hold?.cancel();
    if (board.tool == BoardTool.select && board.editing == null) {
      _hold = Timer(const Duration(milliseconds: 420), () {
        if (!_maybe || !mounted) return;
        // This finger is done: what opens now takes it, up or not.
        _maybe = false;
        _fingers.clear();
        unawaited(HapticFeedback.mediumImpact());
        final item = _under(_from);
        if (item != null) _pick(item);
        final box = context.findRenderObject() as RenderBox?;
        widget.onHold(item, box?.localToGlobal(_from) ?? _from, _fromBoard);
      });
    }
  }

  void _anew() {
    _centre = _mid;
    _apart = _span;
    _motion.touchStart(_centre);
  }

  void _move(PointerMoveEvent e) {
    final was = _fingers[e.pointer];
    if (was == null) return;
    _fingers[e.pointer] = e.localPosition;
    if (_does == _Does.look) {
      final now = _mid;
      _motion.touchMove(now, now - _centre, _span / _apart, e.timeStamp);
      _centre = now;
      return;
    }
    if (_maybe) {
      if ((e.localPosition - _from).distance < 9) return;
      _maybe = false;
      _hold?.cancel();
      _begin(was);
    }
    final at = _on(e.localPosition);
    switch (_does) {
      case _Does.move:
        board.moveBy(board.picked, at - _on(was));
      case _Does.resize:
        _resize(at);
      case _Does.draw:
        setState(() => _ink!.add(at));
      case _Does.erase:
        _erase(at);
      case _Does.arrow:
        setState(() => _arrow = (_arrow!.$1, at));
      case _Does.look || _Does.nothing:
        break;
    }
  }

  /// One finger moved far enough: what it does from here on.
  void _begin(Offset was) {
    void busy(_Does does) {
      _does = does;
      widget.onBusy(true);
    }

    if (board.editing != null) {
      _does = _Does.look;
      return _anew();
    }
    switch (board.tool) {
      case BoardTool.pen when board.penKind == 'eraser':
        busy(_Does.erase);
        _erased = false;
        _erase(_fromBoard);
      case BoardTool.pen:
        busy(_Does.draw);
        _ink = [_fromBoard];
      case BoardTool.arrow:
        busy(_Does.arrow);
        final item = _under(_from);
        _arrow = (item == null || item.kind == ItemKind.arrow ? ArrowEnd.point(_fromBoard) : ArrowEnd.item(item.id), _fromBoard);
      default:
        if (handle case (final item, final at) when (at - _from).distance < 26) {
          _was = item.rect;
          return busy(_Does.resize);
        }
        final item = _under(_from);
        if (item != null && board.picked.contains(item.id)) {
          busy(_Does.move);
          // It catches up with the finger.
          return board.moveBy(board.picked, _on(was) - _fromBoard);
        }
        _does = _Does.look;
        _anew();
    }
  }

  void _up(PointerUpEvent e) {
    if (_fingers.remove(e.pointer) == null) return;
    _hold?.cancel();
    if (_does == _Does.look) {
      // The finger that stays goes on moving the board.
      return _fingers.isEmpty ? _over() : _anew();
    }
    if (_maybe) {
      _maybe = false;
      return _tap(e.localPosition);
    }
    _stopOne(done: true);
  }

  void _over() {
    _motion.touchEnd();
    _does = _Does.nothing;
  }

  void _cancelled(PointerCancelEvent e) {
    if (_fingers.remove(e.pointer) == null) return;
    _hold?.cancel();
    _maybe = false;
    if (_does == _Does.look) return _fingers.isEmpty ? _over() : _anew();
    _stopOne();
  }

  /// One finger did what it did. Not [done]: another came, and a line or an
  /// arrow it had begun goes.
  void _stopOne({bool done = false}) {
    final does = _does;
    _does = _Does.nothing;
    if (does == _Does.nothing || does == _Does.look) return;
    final ink = _ink, arrow = _arrow;
    _ink = null;
    _arrow = null;
    switch (does) {
      case _Does.move || _Does.resize:
        board.commit();
      case _Does.erase:
        if (_erased) board.commit();
      case _Does.draw when done && ink != null:
        final on = board.items.reversed.where((item) => item.kind == ItemKind.image && ink.every(item.rect.contains)).firstOrNull;
        board.add(board.penLine(ink, color: board.penColor, width: board.penWidth, kind: board.penKind, on: on?.id), pick: false);
        board.commit();
      case _Does.arrow when done && arrow != null:
        final item = _under(board.camera.toView(arrow.$2));
        _join(arrow.$1, item == null || item.kind == ItemKind.arrow ? ArrowEnd.point(arrow.$2) : ArrowEnd.item(item.id));
      default:
        setState(() {});
    }
    widget.onBusy(false);
  }

  void _join(ArrowEnd from, ArrowEnd to) {
    arrowFrom = null;
    if (from.item != null && from.item == to.item) return setState(() {});
    board.add(BoardItem(id: board.newId(), kind: ItemKind.arrow, from: from, to: to));
    board
      ..tool = BoardTool.select
      ..commit();
  }

  void _erase(Offset at) {
    final gone = {
      for (final item in board.items)
        if (item.kind == ItemKind.pen && board.nearPen(item, at, 14 / board.zoom)) item.id,
    };
    if (gone.isEmpty) return;
    board.items.removeWhere((item) => gone.contains(item.id));
    board
      ..reindex()
      ..touch();
    _erased = true;
  }

  void _resize(Offset at) {
    final item = board.item(board.picked.firstOrNull);
    if (item == null) return;
    const least = 40.0;
    var wide = math.max(least, _was.width + at.dx - _fromBoard.dx), high = math.max(least, _was.height + at.dy - _fromBoard.dy);
    // Pictures and drawn lines keep their shape.
    if (item.kind == ItemKind.image || item.kind == ItemKind.pen) {
      final by = math.max(wide / math.max(_was.width, 1), high / math.max(_was.height, 1));
      (wide, high) = (_was.width * by, _was.height * by);
    }
    item
      ..w = wide
      ..h = high;
    board.touch();
  }

  // ------------------------------------------------------------ taps

  void _pick(BoardItem? item) {
    board.picked.clear();
    if (item != null) board.picked.add(item.id);
    board.touch();
  }

  void _tap(Offset local) {
    if (board.editing != null) return FocusManager.instance.primaryFocus?.unfocus();
    final at = _on(local), item = _under(local);
    switch (board.tool) {
      case BoardTool.select || BoardTool.hand:
        if (item == null) return _pick(null);
        if (board.picked.length == 1 && board.picked.contains(item.id)) return type(item, at: at);
        unawaited(HapticFeedback.selectionClick());
        _pick(item);
      case BoardTool.pen:
        if (board.penKind == 'eraser') {
          _erased = false;
          _erase(at);
          if (_erased) board.commit();
          return;
        }
        board.add(board.penLine([at], color: board.penColor, width: board.penWidth, kind: board.penKind), pick: false);
        board.commit();
      case BoardTool.arrow:
        if (item == null || item.kind == ItemKind.arrow) return;
        unawaited(HapticFeedback.selectionClick());
        if (arrowFrom case final from? when board.item(from) != null && from != item.id) return _join(ArrowEnd.item(from), ArrowEnd.item(item.id));
        arrowFrom = item.id;
        _pick(item);
      default:
        unawaited(HapticFeedback.lightImpact());
        if (makeThing(board, board.tool, at) case final made?) type(made);
    }
  }

  /// Types in something.
  void type(BoardItem item, {Offset? at}) {
    if (item.kind == ItemKind.pen || item.kind == ItemKind.image) return;
    if (item.kind == ItemKind.arrow || item.kind == ItemKind.frame) return widget.onWords(item);
    board.picked
      ..clear()
      ..add(item.id);
    if (item.kind == ItemKind.table) {
      final cells = item.cells ?? const <List<String>>[];
      final columns = cells.fold<int>(0, (most, row) => math.max(most, row.length));
      if (cells.isEmpty || columns == 0) return;
      final spot = at ?? item.rect.topLeft;
      board.editCell = (
        ((spot.dy - item.y) / (item.h / cells.length)).floor().clamp(0, cells.length - 1),
        ((spot.dx - item.x) / (item.w / columns)).floor().clamp(0, columns - 1),
      );
    }
    board.editing = item.id;
    board.touch();
  }

  void _typed(BoardItem item, String text, LogicalKeyboardKey? key) {
    if (board.editing != item.id) return;
    item.text = text.trimRight();
    board.editing = null;
    growToWords(item);
    if (item.kind == ItemKind.mind) board.layoutMind(board.rootOf(item).id);
    // Words that were never written leave nothing behind.
    if (item.kind == ItemKind.text && item.text.isEmpty) {
      board.picked
        ..clear()
        ..add(item.id);
      return board.removePicked();
    }
    board.commit();
    if (item.kind == ItemKind.mind && key != null) idea(item, under: key == LogicalKeyboardKey.tab);
  }

  /// The next idea of a mind map, to type in: beside this one, or [under] it.
  void idea(BoardItem from, {required bool under}) {
    final next = under || from.parent == null ? board.addMindNode(parentId: from.id) : board.addMindNode(siblingOf: from.id);
    board.commit();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) type(next);
    });
  }

  // ------------------------------------------------------------ drawing

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context), look = boardLook(context);
    return LayoutBuilder(
      builder: (context, box) {
        final first = _size.isEmpty;
        _size = box.biggest;
        if (first && !_size.isEmpty) fit(fly: false);
        final seen = board.camera.seen(_size);
        final kept = _kept = board.items.length <= 250 ? Rect.largest : seen.inflate(math.max(seen.width, seen.height));
        final area = (board.bounds ?? Rect.zero).inflate(240);
        final frames = <Widget>[], rest = <Widget>[], named = <BoardItem>[];
        for (final item in board.items) {
          if (item.kind == ItemKind.arrow || board.hiddenInMind(item) || !kept.overlaps(item.rect.inflate(30))) continue;
          final placed = Positioned(
            key: ValueKey(item.id),
            left: item.x - area.left,
            top: item.y - area.top,
            width: item.w,
            height: item.h,
            child: IgnorePointer(
              ignoring: board.editing != item.id,
              child: ItemView(board: board, item: item, look: look, onEditEnd: _typed),
            ),
          );
          if (item.kind == ItemKind.frame) named.add(item);
          (item.kind == ItemKind.frame ? frames : rest).add(placed);
        }
        return Material(
          type: MaterialType.transparency,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: _cancelled,
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: GridPainter(camera: board.camera, color: look.faint),
                  ),
                  CameraPlane(
                    camera: board.camera,
                    area: area,
                    children: [
                      ...frames,
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _Lines(
                              area.topLeft,
                              LinesPainter(
                                board: board,
                                ink: look.line,
                                accent: l.blue,
                                revision: 0,
                                preview: switch (_arrow) {
                                  (final from, final to) => (from.point ?? Board.edgePoint(board.item(from.item)!, to), to),
                                  null => null,
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                      ...rest,
                    ],
                  ),
                  IgnorePointer(child: CustomPaint(painter: _Over(this, named, l, look.ink))),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Lines extends CustomPainter {
  _Lines(this.from, this.inner);
  final Offset from;
  final CustomPainter inner;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..translate(-from.dx, -from.dy);
    inner.paint(canvas, size);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Lines old) => true;
}

/// What keeps its size however far the board is: rings, the handle, names of
/// frames, and the line being drawn.
class _Over extends CustomPainter {
  _Over(this.hands, this.named, this.l, this.ink) : super(repaint: hands.board.camera);
  final BoardTouchState hands;
  final List<BoardItem> named;
  final Look l;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final board = hands.board, camera = board.camera;
    for (final frame in named) {
      final r = camera.rectToView(frame.rect);
      if (r.width < 40 || !r.inflate(24).overlaps(Offset.zero & size)) continue;
      final words = TextPainter(
        text: TextSpan(
          text: frame.text.isEmpty ? 'Frame' : frame.text,
          style: sys(13, board.picked.contains(frame.id) ? l.blue : ink.withValues(alpha: .65), weight: FontWeight.w500, line: 18),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: r.width);
      words.paint(canvas, Offset(r.left, r.top - 22));
      words.dispose();
    }
    final ring = Paint()
      ..color = l.blue
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final id in {...board.picked, ?hands.arrowFrom}) {
      final item = board.item(id);
      if (item == null || item.kind == ItemKind.arrow || item.id == board.editing) continue;
      canvas.drawRRect(RRect.fromRectAndRadius(camera.rectToView(item.rect).inflate(6), Radius.circular(math.min(6 + 12 * board.zoom, 20))), ring);
    }
    if (hands.handle case (_, final at)) {
      canvas
        ..drawCircle(at, 8, Paint()..color = const Color(0xFFFFFFFF))
        ..drawCircle(at, 8, ring);
    }
    if (hands._ink case final drawn?) {
      canvas
        ..save()
        ..translate(camera.pan.dx, camera.pan.dy)
        ..scale(camera.zoom)
        ..drawPath(PenPainter.path(drawn), PenPainter.paintFor(Color(board.penColor), board.penWidth, board.penKind == 'marker'))
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_Over old) => true;
}
