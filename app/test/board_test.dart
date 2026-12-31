import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:somme/features/board/board_formula.dart';
import 'package:somme/features/board/board_merge.dart';
import 'package:somme/features/board/board_model.dart';

void main() {
  group('a board file', () {
    test('keeps every kind of thing through saving and opening', () {
      final board = Board();
      board.add(BoardItem(id: 'a', kind: ItemKind.sticky, x: 10, y: 20, text: 'Hello **there**', fill: 0xFFFFE27A));
      board.add(BoardItem(id: 'b', kind: ItemKind.shape, x: 300, y: 20, shape: 'diamond', stroke: 0xFF0A6CF0));
      board.add(BoardItem(id: 'c', kind: ItemKind.arrow, from: const ArrowEnd.item('a'), to: const ArrowEnd.point(Offset(500, 500)), line: 'elbow'));
      board.add(
        BoardItem(
          id: 'd',
          kind: ItemKind.table,
          cells: [
            ['Month', 'Sales'],
            ['Jan', '10'],
          ],
        ),
      );
      board.add(BoardItem(id: 'e', kind: ItemKind.chart, chart: 'pie', source: 'd'));
      board.add(BoardItem(id: 'f', kind: ItemKind.frame, preset: 'phone', text: 'Login'));
      board.add(BoardItem(id: 'g', kind: ItemKind.widget, widget: 'toggle'));
      board.add(BoardItem(id: 'h', kind: ItemKind.mind, text: 'Root'));
      board.add(BoardItem(id: 'i', kind: ItemKind.mind, text: 'Kid', parent: 'h', collapsed: true));
      board.view = const Offset(-40, 12.5);
      board.zoom = 1.5;

      final again = Board.parse(board.encode());
      expect(again.encode(), board.encode());
      expect(again.items.length, 9);
      expect(again.item('a')!.fill, 0xFFFFE27A);
      expect(again.item('b')!.shape, 'diamond');
      expect(again.item('c')!.from!.item, 'a');
      expect(again.item('c')!.to!.point, const Offset(500, 500));
      expect(again.item('d')!.cells![1][1], '10');
      expect(again.item('e')!.source, 'd');
      expect(again.item('i')!.collapsed, isTrue);
      expect(again.zoom, 1.5);
    });

    test('skips what it does not know, and says when it is not a board', () {
      final board = Board.parse('{"items":[{"id":"x","kind":"hologram"},{"id":"y","kind":"text","text":"ok"}]}');
      expect(board.items.map((i) => i.id), ['y']);
      expect(() => Board.parse('[1,2]'), throwsFormatException);
    });

    test('reads colours written by people and by AI', () {
      expect(parseColor('#fff'), 0xFFFFFFFF);
      expect(parseColor('0A6CF0'), 0xFF0A6CF0);
      expect(parseColor('#800A6CF0'), 0x800A6CF0);
      expect(parseColor('blue'), isNull);
      expect(colorHex(0xFF0A6CF0), '#0A6CF0');
    });
  });

  group('history', () {
    test('undoes and redoes, and knows what is not saved', () {
      final board = Board();
      expect(board.dirty, isFalse);
      board.add(BoardItem(id: 'a', kind: ItemKind.sticky));
      board.commit();
      expect(board.dirty, isTrue);
      board.moveBy(['a'], const Offset(50, 0));
      board.commit();
      expect(board.item('a')!.x, 50);
      board.undo();
      expect(board.item('a')!.x, 0);
      board.undo();
      expect(board.items, isEmpty);
      expect(board.dirty, isFalse);
      board.redo();
      board.redo();
      expect(board.item('a')!.x, 50);
      board.markSaved();
      expect(board.dirty, isFalse);
    });

    test('undo takes back what was done here, not what came from elsewhere', () {
      BoardItem note(String id, String text, [double x = 0]) => BoardItem(id: id, kind: ItemKind.sticky, text: text, x: x);
      BoardThings plain(List<BoardItem> items) =>
          (things: {for (final item in items) item.id: jsonEncode(item.toJson())}, order: [for (final item in items) item.id]);
      final board = Board(items: [note('a', 'one'), note('b', 'two')]);
      board
        ..add(note('c', 'three'))
        ..commit()
        ..moveBy(['b'], const Offset(40, 0))
        ..commit()
        ..markSaved()
        ..moveBy(['b'], const Offset(5, 0))
        ..commit()
        ..undo();
      expect(board.dirty, isFalse);
      // There, a got other words, b is where it was put here, and d is new.
      final was = plain(board.items);
      final came = [note('a', 'one!'), note('b', 'two', 40), note('c', 'three'), note('d', 'four')];
      board.takeFrom(came, carry: (step) => carryStep(step, was: was, now: plain(came)));
      String say() => [for (final item in board.items) '${item.id}:${item.text}@${item.x.round()}'].join(' ');
      expect(say(), 'a:one!@0 b:two@40 c:three@0 d:four@0');
      expect(board.dirty, isFalse);
      board.redo();
      expect(say(), 'a:one!@0 b:two@45 c:three@0 d:four@0');
      board
        ..undo()
        ..undo();
      expect(say(), 'a:one!@0 b:two@0 c:three@0 d:four@0');
      board.undo();
      expect(say(), 'a:one!@0 b:two@0 d:four@0');
      expect(board.canUndo, isFalse);

      // What is not carried starts anew.
      board.takeFrom([note('z', 'last')]);
      expect((board.canUndo, board.canRedo), (false, false));
    });

    test('taking a thing away takes its arrows and branch too', () {
      final board = Board();
      board.add(BoardItem(id: 'a', kind: ItemKind.shape));
      board.add(BoardItem(id: 'b', kind: ItemKind.shape, x: 300));
      board.add(BoardItem(id: 'ab', kind: ItemKind.arrow, from: const ArrowEnd.item('a'), to: const ArrowEnd.item('b')));
      board.add(BoardItem(id: 'root', kind: ItemKind.mind, text: 'Plan'));
      final kid = board.addMindNode(parentId: 'root', text: 'Build');
      final grandkid = board.addMindNode(parentId: kid.id, text: 'Test');
      board.picked
        ..clear()
        ..addAll(['a', kid.id]);
      board.removePicked();
      expect(board.item('ab'), isNull);
      expect(board.item(grandkid.id), isNull);
      expect(board.item('b'), isNotNull);
      expect(board.item('root'), isNotNull);
    });

    test('pasting gives new ids and keeps the links between the copies', () {
      final board = Board();
      board.add(BoardItem(id: 'a', kind: ItemKind.shape));
      board.add(BoardItem(id: 'b', kind: ItemKind.shape, x: 300));
      board.add(BoardItem(id: 'ab', kind: ItemKind.arrow, from: const ArrowEnd.item('a'), to: const ArrowEnd.item('b')));
      final made = board.addAll([board.item('a')!, board.item('b')!, board.item('ab')!], shift: const Offset(0, 200));
      expect(board.items.length, 6);
      final arrow = made.firstWhere((m) => m.kind == ItemKind.arrow);
      expect(arrow.from!.item, made[0].id);
      expect(arrow.to!.item, made[1].id);
      expect(made[0].y, 200);
      expect(board.picked, made.map((m) => m.id).toSet());
    });
  });

  group('mind maps', () {
    test('lay out to the right, with no two nodes on top of each other', () {
      final board = Board();
      board.add(BoardItem(id: 'root', kind: ItemKind.mind, text: 'Launch', x: 0, y: 0));
      final a = board.addMindNode(parentId: 'root', text: 'Marketing');
      board.addMindNode(parentId: a.id, text: 'Posts');
      board.addMindNode(parentId: a.id, text: 'Video');
      final b = board.addMindNode(siblingOf: a.id, text: 'Product');
      board.addMindNode(parentId: b.id, text: 'Beta');
      final nodes = board.items.where((i) => i.kind == ItemKind.mind).toList();
      for (final n in nodes) {
        if (n.parent case final p?) expect(n.x, greaterThan(board.item(p)!.x + board.item(p)!.w));
      }
      for (var i = 0; i < nodes.length; i++) {
        for (var j = i + 1; j < nodes.length; j++) {
          expect(nodes[i].rect.overlaps(nodes[j].rect), isFalse, reason: '${nodes[i].text} and ${nodes[j].text}');
        }
      }
      // A sibling comes right after the one it was made from.
      expect(board.items.indexOf(b), board.items.indexOf(a) + 1);
      expect(board.depthOf(board.items.last), 2);
      expect(board.branchColor(a), isNot(board.branchColor(b)));
    });

    test('a folded branch hides its nodes', () {
      final board = Board();
      board.add(BoardItem(id: 'root', kind: ItemKind.mind, text: 'Root'));
      final a = board.addMindNode(parentId: 'root', text: 'A');
      final aa = board.addMindNode(parentId: a.id, text: 'AA');
      a.collapsed = true;
      expect(board.hiddenInMind(aa), isTrue);
      expect(board.hiddenInMind(a), isFalse);
    });
  });

  group('arrows', () {
    test('start and end on the edge of what they join', () {
      final board = Board();
      board.add(BoardItem(id: 'a', kind: ItemKind.shape, x: 0, y: 0, w: 100, h: 100));
      board.add(BoardItem(id: 'b', kind: ItemKind.shape, x: 300, y: 0, w: 100, h: 100));
      final ends = board.arrowEnds(BoardItem(id: 'x', kind: ItemKind.arrow, from: const ArrowEnd.item('a'), to: const ArrowEnd.item('b')))!;
      expect(ends.$1.dx, closeTo(102, .01));
      expect(ends.$1.dy, closeTo(50, .01));
      expect(ends.$2.dx, closeTo(298, .01));
      expect(board.arrowEnds(BoardItem(id: 'y', kind: ItemKind.arrow, from: const ArrowEnd.item('gone'), to: const ArrowEnd.item('b'))), isNull);
    });
  });

  group('pictures and drawing', () {
    test('a picture is kept once, saved in the file, and read back', () {
      final board = Board();
      final bytes = Uint8List.fromList(List.generate(64, (i) => i));
      final id = board.addAsset(bytes);
      expect(board.addAsset(Uint8List.fromList(List.generate(64, (i) => i))), id);
      board.add(BoardItem(id: 'p', kind: ItemKind.image, w: 200, h: 100, src: id));
      // A picture no longer used is not saved.
      board.addAsset(Uint8List.fromList([9, 9, 9]));
      final again = Board.parse(board.encode());
      expect(again.assets.keys, [id]);
      expect(again.bytesOf(id), bytes);
      expect(again.item('p')!.src, id);
    });

    test('a drawn line keeps its shape, and goes with the picture it is on', () {
      final board = Board();
      board.add(BoardItem(id: 'img', kind: ItemKind.image, x: 0, y: 0, w: 400, h: 300));
      final line = board.penLine(const [Offset(10, 10), Offset(110, 60), Offset(210, 10)], color: 0xFFFF3B30, width: 4, kind: 'pen', on: 'img');
      board.add(line);
      expect(line.rect, const Rect.fromLTWH(10, 10, 200, 50));
      expect(Board.penPoints(line), const [Offset(10, 10), Offset(110, 60), Offset(210, 10)]);
      expect(board.nearPen(line, const Offset(60, 35), 4), isTrue);
      expect(board.nearPen(line, const Offset(110, 10), 4), isFalse);
      // Picked on the line itself, not its whole box.
      expect(board.hit(const Offset(60, 35))!.id, line.id);
      expect(board.hit(const Offset(110, 15))!.id, 'img');
      // The picture moves, the line with it.
      board.moveBy(['img'], const Offset(50, 0));
      expect(line.x, 60);
      // Saved and read back the same.
      final again = Board.parse(board.encode());
      expect(Board.penPoints(again.item(line.id)!).first.dx, closeTo(60, .01));
      expect(again.item(line.id)!.parent, 'img');
      // The picture taken away takes its lines.
      board.picked
        ..clear()
        ..add('img');
      board.removePicked();
      expect(board.item(line.id), isNull);
    });
  });

  group('table formulas', () {
    final math = TableMath([
      ['Item', 'Price', 'Qty', 'Total'],
      ['Tea', '3.5', '4', '=B2*C2'],
      ['Cake', '12', '2', '=B3*C3'],
      ['', '', 'Sum', '=SUM(D2:D3)'],
      ['', '', 'Avg', '=ROUND(AVERAGE(B2:B3), 1)'],
      ['', '', 'Loop', '=D6+1'],
      ['', '', 'Bad', '=1/0'],
      ['', '', 'Pct', '=D4*10%'],
      ['', '', 'Typo', '=SUMM(1)'],
      ['', '', 'Mix', '=(2+3)*4-2^3'],
    ]);

    test('work out numbers, ranges and functions', () {
      expect(math.shown(1, 3), '14');
      expect(math.shown(2, 3), '24');
      expect(math.shown(3, 3), '38');
      expect(math.shown(4, 3), '7.8');
      expect(math.shown(7, 3), '3.8');
      expect(math.shown(9, 3), '12');
      expect(math.number(3, 3), 38);
      expect(math.shown(0, 0), 'Item');
    });

    test('say what is wrong instead of breaking', () {
      expect(math.shown(5, 3), '#CYCLE');
      expect(math.shown(6, 3), '#DIV/0');
      expect(math.shown(8, 3), '#NAME?');
    });

    test('name cells and columns as a spreadsheet does', () {
      expect(TableMath.ref('B3'), (2, 1));
      expect(TableMath.ref(r'$AA$10'), (9, 26));
      expect(TableMath.columnName(0), 'A');
      expect(TableMath.columnName(27), 'AB');
      expect(TableMath.format(2.50), '2.5');
    });
  });
}
