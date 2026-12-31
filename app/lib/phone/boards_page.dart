import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';

import '../features/board/board_items.dart';
import '../features/board/board_keep.dart';
import '../features/board/board_model.dart';
import '../features/board/board_paint.dart';
import '../src/rust/api/boards.dart' as rs;
import 'big_page.dart' show CardGrid;
import 'board_page.dart';
import 'board_touch.dart' show boardLook;
import 'icons.dart';
import 'look.dart';
import 'parts.dart';

void openBoards(BuildContext context) => unawaited(Navigator.of(context).push(pageOf<void>((_) => const BoardsPage())));

/// The boards kept in Somme, the last changed first.
class BoardsPage extends StatelessWidget {
  const BoardsPage({super.key});

  void _menu(BuildContext context, BuildContext at, rs.KeptBoardDto board) => unawaited(
    showMenuOf(at, [
      MenuChoice('Rename', PhIcon.pencilSimple, () => unawaited(renameBoard(context, board.id, board.name))),
      MenuChoice('Delete', PhIcon.trash, () => unawaited(deleteBoard(context, board.id, board.name)), danger: true),
    ]),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: keptBoards,
    builder: (context, _) {
      final l = Look.of(context);
      final all = keptBoards.all;
      return PhonePage(
        title: 'Boards',
        onPull: keptBoards.reload,
        end: RoundButton(PhIcon.plus, label: 'New board', onTap: () => openBoard(context)),
        children: [
          if (!keptBoards.loaded)
            const Padding(
              padding: EdgeInsets.only(top: 60),
              child: Center(child: Spinner(size: 28)),
            )
          else if (all.isEmpty)
            NothingYet(
              PhIcon.chalkboard,
              'No boards yet',
              'Draw a plan, a mind map or a flowchart. It is on all your devices.',
              action: 'New Board',
              onAction: () => openBoard(context),
            )
          else
            CardGrid([
              for (final board in all)
                Builder(
                  key: ValueKey(board.id),
                  builder: (at) => Tap(
                    onTap: () => openBoard(context, board.id),
                    onLong: () => _menu(context, at, board),
                    round: 22,
                    child: RaisedCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AspectRatio(aspectRatio: 1.35, child: BoardLittle(board)),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(11, 8, 11, 9),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  board.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: sys(16, l.tx, weight: FontWeight.w600, line: 21),
                                ),
                                Text(whenWasAlone(board.updatedAt), maxLines: 1, style: sys(13, l.t2, line: 17)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ]),
        ],
      );
    },
  );
}

/// A small picture of a whole board. It is drawn once for each change.
class BoardLittle extends StatefulWidget {
  const BoardLittle(this.board, {super.key});
  final rs.KeptBoardDto board;

  @override
  State<BoardLittle> createState() => _BoardLittleState();
}

class _BoardLittleState extends State<BoardLittle> {
  /// What the boards had on them, by id and time, so going back and forth
  /// reads none again.
  static final _read = <String, (int, Board)>{};
  static Future<void> _line = Future.value();

  Board? _board;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(BoardLittle old) {
    super.didUpdateWidget(old);
    if (old.board.id != widget.board.id || old.board.updatedAt != widget.board.updatedAt) _look();
  }

  void _look() {
    final want = widget.board;
    if (_read[want.id] case (final at, final board) when at == want.updatedAt) {
      _board = board;
      return;
    }
    // One after another: a long list would keep the phone busy.
    _line = _line.then((_) async {
      if (!mounted || widget.board != want) return;
      try {
        final got = await rs.boardOpen(id: want.id);
        if (got == null) return;
        final board = boardOf(got.items);
        _read[want.id] = (want.updatedAt, board);
        if (mounted && widget.board.id == want.id) setState(() => _board = board);
      } on Object {
        // The card stays without a picture.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = boardLook(context);
    return ClipRect(
      child: RepaintBoundary(child: CustomPaint(painter: _Little(_board, look, MediaQuery.devicePixelRatioOf(context)))),
    );
  }
}

class _Little extends CustomPainter {
  _Little(this.board, this.look, this.pixels);
  final Board? board;
  final BoardLook look;
  final double pixels;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = look.faint.withValues(alpha: look.dark ? .06 : .035));
    final board = this.board, box = board?.bounds;
    if (board == null || box == null) return;
    final free = (Offset.zero & size).deflate(12);
    final scale = math.min(math.min(free.width / math.max(box.width, 1), free.height / math.max(box.height, 1)), .5);
    // Kept as a picture of pixels: a list of them scrolls without drawing
    // every thing on every board again.
    final recorder = ui.PictureRecorder();
    final on = Canvas(recorder)
      ..scale(pixels)
      ..translate(free.center.dx, free.center.dy)
      ..scale(scale)
      ..translate(-box.center.dx, -box.center.dy);
    for (final item in board.items.where((item) => item.kind == ItemKind.frame)) {
      _thing(on, item, scale);
    }
    LinesPainter(board: board, ink: look.line, accent: look.line, revision: 0).paint(on, box.size);
    for (final item in board.items) {
      if (item.kind == ItemKind.frame || item.kind == ItemKind.arrow || board.hiddenInMind(item)) continue;
      _thing(on, item, scale);
    }
    final picture = recorder.endRecording();
    final image = picture.toImageSync((size.width * pixels).ceil(), (size.height * pixels).ceil());
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Offset.zero & Size(image.width / pixels, image.height / pixels),
      Paint()..filterQuality = FilterQuality.low,
    );
    picture.dispose();
    image.dispose();
  }

  void _thing(Canvas canvas, BoardItem item, double scale) {
    final board = this.board!, r = item.rect;
    canvas
      ..save()
      ..translate(r.left, r.top);
    final size = r.size;
    void box(Color fill, double round, {Color? rim}) {
      final shape = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(round));
      canvas.drawRRect(shape, Paint()..color = fill);
      if (rim == null) return;
      canvas.drawRRect(
        shape,
        Paint()
          ..color = rim
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1, .6 / scale),
      );
    }

    var ink = look.inkOf(item);
    switch (item.kind) {
      case ItemKind.sticky:
        box(look.fillOf(item), 3);
      case ItemKind.shape:
        ShapePainter(shape: item.shape, fill: look.fillOf(item), stroke: look.strokeOf(item)).paint(canvas, size);
      case ItemKind.mind:
        final colour = Color(board.branchColor(item)), root = item.parent == null;
        box(root ? colour : Color.alphaBlend(colour.withValues(alpha: .16), look.card), root ? 16 : 10, rim: root ? null : colour);
        if (root) ink = BoardColors.inkOn(colour);
      case ItemKind.pen:
        PenPainter(
          points: item.points ?? const [],
          color: Color(item.stroke ?? 0xFFFF3B30),
          width: item.lineWidth,
          marker: item.pen == 'marker',
        ).paint(canvas, size);
      case ItemKind.table:
        box(look.fillOf(item), 8, rim: look.cardRim);
        final cells = item.cells ?? const <List<String>>[];
        final columns = cells.fold<int>(0, (most, row) => math.max(most, row.length));
        final line = Paint()
          ..color = look.cardRim
          ..strokeWidth = math.max(.8, .5 / scale);
        for (var i = 1; i < cells.length; i++) {
          canvas.drawLine(Offset(0, size.height / cells.length * i), Offset(size.width, size.height / cells.length * i), line);
        }
        for (var i = 1; i < columns; i++) {
          canvas.drawLine(Offset(size.width / columns * i, 0), Offset(size.width / columns * i, size.height), line);
        }
      case ItemKind.chart:
        box(look.fillOf(item), 12, rim: look.cardRim);
        final cells = board.item(item.source)?.cells ?? item.cells ?? const <List<String>>[];
        final data = ChartData.from(cells);
        if (!data.empty && size.width > 60 && size.height > 70) {
          canvas
            ..save()
            ..translate(12, 34);
          ChartPainter(kind: item.chart, data: data, ink: look.ink, grid: look.faint, revision: 0).paint(canvas, Size(size.width - 24, size.height - 42));
          canvas.restore();
        }
      case ItemKind.frame:
        box(look.fillOf(item), 10, rim: look.cardRim);
      case ItemKind.widget:
        box(look.card, 8, rim: look.cardRim);
      case ItemKind.image:
        box(look.faint, 6);
      case ItemKind.text || ItemKind.arrow:
        break;
    }
    // Words too small to see are left out.
    if (item.text.isNotEmpty && item.fontSize * scale > 2 && item.kind != ItemKind.frame && item.kind != ItemKind.chart) {
      final left = item.kind == ItemKind.text || item.align == 'left';
      final words = TextPainter(
        text: BoardText.span(item.text, size: item.fontSize, color: ink, bold: item.bold),
        textAlign: left ? TextAlign.left : TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(minWidth: math.max(0, size.width - 20), maxWidth: math.max(20, size.width - 20));
      canvas
        ..save()
        ..clipRect(Offset.zero & size);
      words.paint(canvas, Offset(10, math.max(2, (size.height - words.height) / 2)));
      canvas.restore();
      words.dispose();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Little old) => old.board != board || old.look != look || old.pixels != pixels;
}
