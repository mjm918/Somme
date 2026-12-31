import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/board/board_keep.dart';
import 'package:somme/features/board/board_model.dart';
import 'package:somme/phone/board_touch.dart';
import 'package:somme/phone/boards_page.dart';
import 'package:somme/src/rust/api/ai.dart' as ai;
import 'package:somme/src/rust/api/boards.dart' as rs;

import 'fake_ai.dart';
import 'phone_test.dart';

/// Boards under fingers, kept and shared with the other devices. It needs no
/// server.
Future<void> boards(WidgetTester tester) async {
  await begin(tester);
  final look = tester.platformDispatcher;
  Future<void> light(String name) async {
    look.platformBrightnessTestValue = Brightness.light;
    await settle(tester, 300);
    await shot(tester, name);
    look.platformBrightnessTestValue = Brightness.dark;
    await settle(tester, 200);
  }

  Future<void> tap(Finder what) async {
    await see(tester, what);
    await settle(tester, 350);
    await tester.tap(what.last);
    await settle(tester, 450);
  }

  Future<void> tapText(String text) => tap(find.text(text));
  Future<void> tapSign(String says) => tap(find.bySemanticsLabel(says));

  await tapText('Use Without an Account');
  await see(tester, find.text('Make a master password'));
  await noFace(tester);
  for (final one in [find.byType(CupertinoTextField).first, find.byType(CupertinoTextField).last]) {
    await type(tester, one, 'correct horse battery');
  }
  await tester.tap(find.text('Make It'));
  await until(tester, () => core.vault.unlocked, 'the vault to open');
  await settle(tester, 1200);
  if (find.text('Not Now').evaluate().isNotEmpty) await tapText('Not Now');

  BoardTouchState hands() => tester.state<BoardTouchState>(find.byType(BoardTouch));
  Board board() => hands().board;
  Offset at(BoardItem item) => tester.getTopLeft(find.byType(BoardTouch)) + board().camera.toView(item.rect.center);
  BoardItem named(String text) => board().items.firstWhere((item) => item.text.startsWith(text));
  Future<void> saved() => until(tester, () => find.text('Saved').evaluate().isNotEmpty, 'the board to be saved');
  Future<void> toBoard() async {
    await tapText('Library');
    await tapText('Boards');
    await tapText(keptBoards.all.first.name);
    await see(tester, find.byType(BoardTouch));
    await settle(tester, 900);
  }

  await part(tester, 'a new board', () async {
    await tapText('Library');
    await tapText('Boards');
    await see(tester, find.text('No boards yet'));
    await shot(tester, '100-no-boards');
    await tapText('New Board');
    await see(tester, find.byType(BoardTouch));
    await shot(tester, '101-new-board');
    // Nothing is kept of a board nothing was put on.
    await settle(tester, 900);
    expect(await rs.boardsList(), isEmpty);

    await tapSign('Note');
    await see(tester, find.text('Tap where the note goes'));
    await tester.tapAt(tester.getCenter(find.byType(BoardTouch)));
    await settle(tester, 1200);
    expect(board().editing, isNotNull);
    await type(tester, find.byType(EditableText), 'Ask Mia about the **release**');
    await settle(tester, 300);
    await shot(tester, '102-note-typing');
    await tapText('Done');
    await until(tester, () => keptBoards.all.length == 1, 'the board to be kept');
    await saved();
    final kept = await rs.boardOpen(id: keptBoards.all.single.id);
    expect(kept!.items.single, contains('Ask Mia'));

    await tapSign('More');
    await tapText('Rename');
    await type(tester, find.byType(CupertinoTextField), 'Order flow');
    await tapText('Rename');
    await until(tester, () => keptBoards.all.single.name == 'Order flow', 'the new name');
    await see(tester, find.text('Order flow'));
  });

  await part(tester, 'fingers on a board', () async {
    await toBoard();
    final note = board().items.single.id;
    BoardItem box(String id, String text, double x, double y, {int? fill}) =>
        BoardItem(id: id, kind: ItemKind.shape, x: x, y: y, w: 130, h: 64, text: text, fill: fill);
    BoardItem arrow(String id, String from, String to) => BoardItem(id: id, kind: ItemKind.arrow, from: ArrowEnd.item(from), to: ArrowEnd.item(to));
    board()
      ..picked.clear()
      ..picked.add(note)
      ..removePicked()
      ..addAll([
        box('a', '**Shop**\nweb, checkout', 100, 0),
        box('b', '**API**\nweb-1, web-2', 100, 120),
        box('c', '**Queue**\ncache', 100, 240, fill: 0xFF1E6EF4),
        box('d', '**Orders**\ndb-primary', 10, 360),
        box('e', '**Emails**\nworker', 190, 360),
        arrow('1', 'a', 'b'),
        arrow('2', 'b', 'c'),
        arrow('3', 'c', 'd'),
        arrow('4', 'c', 'e'),
        arrow('5', 'd', 'e'),
      ])
      ..picked.clear()
      ..commit();
    hands().fit(fly: false);
    await saved();
    await settle(tester, 600);

    // A tap picks, and another one types.
    await tester.tapAt(at(named('**Queue')));
    await settle(tester, 400);
    expect(board().picked.single, named('**Queue').id);
    await shot(tester, '103-picked');
    await light('103-picked-light');
    await tester.tapAt(at(named('**Queue')));
    await settle(tester, 1400);
    expect(board().editing, named('**Queue').id);
    await shot(tester, '104-typing');
    await tapText('Done');
    expect(board().editing, isNull);

    // What is picked goes with the finger. The rest moves the board.
    final queue = named('**Queue').id;
    var was = board().item(queue)!.rect;
    await tester.dragFrom(at(named('**Queue')), const Offset(40, 0));
    await settle(tester, 300);
    expect((board().item(queue)!.rect.left - was.left) * board().zoom, closeTo(40, 1));
    was = named('**Orders').rect;
    var pan = board().camera.pan;
    await tester.timedDragFrom(at(named('**Orders')), const Offset(0, -80), const Duration(milliseconds: 250));
    await settle(tester, 1500);
    expect(named('**Orders').rect, was);
    expect(board().camera.pan.dy, lessThan(pan.dy - 50));

    // Two fingers: twice as far apart is twice as big, and nothing moves on it.
    final zoom = board().zoom, middle = tester.getCenter(find.byType(BoardTouch));
    final under = board().camera.toCanvas(middle - tester.getTopLeft(find.byType(BoardTouch)));
    final one = await tester.startGesture(middle - const Offset(50, 0)), two = await tester.startGesture(middle + const Offset(50, 0));
    for (var i = 0; i < 10; i++) {
      await one.moveBy(const Offset(-5, 0));
      await two.moveBy(const Offset(5, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await one.up();
    await two.up();
    await settle(tester, 500);
    expect(board().zoom, closeTo(zoom * 2, zoom * .1));
    expect((board().camera.toCanvas(middle - tester.getTopLeft(find.byType(BoardTouch))) - under).distance * board().zoom, lessThan(12));
    expect(named('**Orders').rect, was);
    await shot(tester, '105-near');

    await tapSign('More');
    await tapText('Show Everything');
    await settle(tester, 900);

    // Bigger by its corner.
    await tester.tapAt(at(named('**Emails')));
    await settle(tester, 300);
    final emails = named('**Emails'), wide = emails.w, corner = hands().handle!.$2 + tester.getTopLeft(find.byType(BoardTouch));
    await tester.dragFrom(corner, const Offset(30, 20));
    await settle(tester, 300);
    expect((named('**Emails').w - wide) * board().zoom, closeTo(30, 1));
    await tapSign('Undo');
    expect(named('**Emails').w, wide);

    // An arrow from one to the other.
    final things = board().items.length;
    await tapSign('Arrow');
    await see(tester, find.text('Drag from one thing to another'));
    await tester.dragFrom(at(named('**Shop')), at(named('**Emails')) - at(named('**Shop')));
    await settle(tester, 400);
    expect(board().items.length, things + 1);
    expect((board().items.last.from?.item, board().items.last.to?.item), (named('**Shop').id, named('**Emails').id));
    await tapSign('Undo');
    expect(board().items.length, things);
  });

  await part(tester, 'drawing, and the menu', () async {
    await toBoard();
    final things = board().items.length;
    await tapSign('Draw');
    await tapSign('Orange');
    await tester.timedDragFrom(at(named('**API')) - const Offset(90, 40), const Offset(180, 70), const Duration(milliseconds: 300));
    await settle(tester, 300);
    expect(board().items.last.kind, ItemKind.pen);
    await shot(tester, '106-drawn');
    await light('106-drawn-light');
    await tapSign('Rub out');
    await tester.dragFrom(at(named('**API')) - const Offset(0, 40), const Offset(0, 60));
    await settle(tester, 300);
    expect(board().items.length, things);
    await tapSign('Pick');

    await tester.longPressAt(at(named('**API')));
    await settle(tester, 700);
    await see(tester, find.text('Bring to Front'));
    await shot(tester, '107-menu');
    await tapText('Colour');
    await shot(tester, '108-colours');
    await tapSign('Colour 6');
    expect(named('**API').fill, 0xFF34C759);
    await tapSign('Shape');
    await shot(tester, '109-shapes');
    await tapText('Mind Map');
    hands().fit(fly: false);
    final low = tester.getCenter(find.byType(BoardTouch)) + const Offset(0, 150);
    await tester.tapAt(low);
    await settle(tester, 1200);
    await type(tester, find.byType(EditableText), 'Next year');
    await tapText('Idea Under It');
    await settle(tester, 1000);
    await type(tester, find.byType(EditableText), 'A phone app');
    await tapText('Next Idea');
    await settle(tester, 1000);
    await type(tester, find.byType(EditableText), 'Boards on it');
    await settle(tester, 700);
    await shot(tester, '110-mind');
    await tapText('Done');
    expect(board().childrenOf(named('Next year').id).map((item) => item.text), ['A phone app', 'Boards on it']);
    await saved();
  });

  await part(tester, 'another device changes it', () async {
    await toBoard();
    final id = keptBoards.all.single.id;
    final there = (await rs.boardOpen(id: id))!;
    final things = {for (final json in there.items) (jsonDecode(json) as Map)['id'] as String: json};
    final api = named('**API').id;
    final other = {...jsonDecode(things[api]!) as Map<String, Object?>, 'text': '**API**\nweb-1 to web-4'};
    // Here something else is moved meanwhile.
    board()
      ..moveBy([named('**Orders').id], const Offset(-20, 0))
      ..commit();
    final orders = named('**Orders').x;
    await rs.boardChange(
      id: id,
      order: [...things.keys, 'theirs'],
      put: [
        rs.BoardThingDto(id: api, json: jsonEncode(other)),
        rs.BoardThingDto(
          id: 'theirs',
          json: jsonEncode(BoardItem(id: 'theirs', kind: ItemKind.sticky, x: 330, y: 20, w: 150, h: 110, fill: 0xFFFFE680, text: 'From the office').toJson()),
        ),
      ],
      drop: const [],
    );
    await keptBoards.reload();
    await until(tester, () => board().items.any((item) => item.id == 'theirs'), 'what they put on it');
    await settle(tester, 1500);
    expect(named('**API').text, contains('web-4'));
    expect(named('**Orders').x, orders);
    final now = (await rs.boardOpen(id: id))!.items.join('\n');
    expect(now, allOf(contains('web-4'), contains('From the office')));
    await tapSign('More');
    await tapText('Show Everything');
    await settle(tester, 900);
    await shot(tester, '111-both');
  });

  await part(tester, 'AI draws', () async {
    final fake = await FakeAi.start();
    addTearDown(fake.stop);
    final provider = ai.aiAddProvider();
    ai.aiSetProvider(id: provider, name: 'Tiny', baseUrl: '${fake.address}/v1', model: 'tiny-2');
    core.settings.set({
      'ai': {'on': true},
    });
    await settle(tester, 500);
    await toBoard();
    await tester.tapAt(at(named('**Queue')));
    await see(tester, find.text('Change “Queue” with AI'));
    await shot(tester, '112-ask');
    await tester.tapAt(tester.getCenter(find.textContaining('with AI')));
    await settle(tester, 1300);
    await shot(tester, '113-ask-sheet');
    fake.answers.add('{"id":"n","kind":"sticky","x":200,"y":0,"text":"Keeps 10,000 orders"}\n{"kind":"arrow","from":"${named('**Queue').id}","to":"n"}\n');
    await type(tester, find.byType(CupertinoTextField), 'Say what it holds');
    await tapText('Ask');
    await until(tester, () => board().items.any((item) => item.text.contains('10,000')), 'the answer');
    await settle(tester, 1500);
    await shot(tester, '114-answer');
    await saved();
  });

  await part(tester, 'present, and the list', () async {
    await toBoard();
    await tapSign('Present');
    await settle(tester, 900);
    await shot(tester, '115-present');
    await tapSign('Close');
    await tapSign('Back');
    final other = rs.boardNewId();
    final ideas = [
      BoardItem(id: 'x', kind: ItemKind.sticky, w: 160, h: 120, fill: 0xFFA8D1FF, text: 'A price page'),
      BoardItem(id: 'y', kind: ItemKind.sticky, x: 180, w: 160, h: 120, fill: 0xFFC4ECA0, text: 'Faster first start'),
      BoardItem(
        id: 'z',
        kind: ItemKind.table,
        y: 140,
        w: 340,
        h: 108,
        cells: [
          ['Month', 'Sales'],
          ['Jan', '120'],
          ['Feb', '160'],
        ],
      ),
    ];
    await rs.boardChange(
      id: other,
      name: 'Ideas for March',
      order: [for (final item in ideas) item.id],
      put: [for (final item in ideas) rs.BoardThingDto(id: item.id, json: jsonEncode(item.toJson()))],
      drop: const [],
    );
    await keptBoards.reload();
    await settle(tester, 1200);
    await shot(tester, '116-boards');
    await light('116-boards-light');
    await tapSign('Back');
    await shot(tester, '117-library');
    await tapText('Boards');
    await tester.longPress(find.text('Ideas for March').last);
    await settle(tester, 700);
    await tapText('Delete');
    await tapText('Delete');
    await until(tester, () => keptBoards.byId(other) == null, 'it to go');
    expect((await rs.boardsList()).map((board) => board.name), ['Order flow']);
  });

  await part(tester, 'deleted on another device', () async {
    await toBoard();
    await rs.boardDelete(id: keptBoards.all.first.id);
    await keptBoards.reload();
    await until(tester, () => find.byType(BoardTouch).evaluate().isEmpty, 'the board to close');
    await see(tester, find.byType(BoardsPage));
    await until(tester, () => keptBoards.all.every((board) => board.name != 'Order flow'), 'it to go from the list');
  });
}
