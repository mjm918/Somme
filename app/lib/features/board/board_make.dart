import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'board_items.dart';
import 'board_model.dart';
import 'board_paint.dart';

/// Puts what [tool] makes on the board: around [at], or filling [box] when
/// one was drawn. Gives it when its words come next.
BoardItem? makeThing(Board board, BoardTool tool, Offset at, [Rect? box]) {
  final id = board.newId();
  BoardItem item;
  switch (tool) {
    case BoardTool.sticky:
      item = BoardItem(id: id, kind: ItemKind.sticky, w: 180, h: 180, fill: BoardColors.paper.first, fontSize: 16);
    case BoardTool.text:
      item = BoardItem(id: id, kind: ItemKind.text, w: 260, h: 40, align: 'left', fontSize: 18);
    case BoardTool.shape:
      item = BoardItem(id: id, kind: ItemKind.shape, w: 160, h: board.nextShape == 'ellipse' || board.nextShape == 'star' ? 160 : 100, shape: board.nextShape);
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
      return null;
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
      return null;
    case BoardTool.widget:
      final size = WireItem.sizeOf(board.nextWidget);
      item = BoardItem(id: id, kind: ItemKind.widget, w: size.width, h: size.height, widget: board.nextWidget, fontSize: 15, align: 'left');
    default:
      return null;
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
  return tool == BoardTool.sticky || tool == BoardTool.text || tool == BoardTool.mind || tool == BoardTool.shape ? item : null;
}

/// One more row or column, as wide or high as the others.
void addToTable(Board board, BoardItem table, {required bool column}) {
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

/// Notes and text grow to fit their words.
void growToWords(BoardItem item) {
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
