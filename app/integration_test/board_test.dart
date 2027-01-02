import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/board/board_bars.dart';
import 'package:somme/features/board/board_items.dart' show ItemView;
import 'package:somme/features/board/board_model.dart';
import 'package:somme/features/board/board_present.dart';
import 'package:somme/features/board/board_tab.dart';
import 'package:somme/features/board/board_view.dart';
import 'package:somme/main.dart';
import 'package:somme/widgets/controls.dart' show WIconButton;
import 'package:somme/src/rust/api/terminal.dart' as rs;
import 'package:somme/features/terminal/term_tab.dart';
import 'package:somme/core/work_tab.dart';
import 'package:somme/widgets/pressable.dart';

import 'fake_ai.dart';
import 'support.dart';

/// Boards: notes, mind maps, tables and charts, arrows, colours, saving and
/// opening, AI right where it is asked for, and presenting. AI is a stand-in
/// on this computer.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('boards', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-board');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');

    step('a new board, from the + menu');
    await tester.tap(newTabPlus, buttons: kSecondaryButton);
    await waitFor(tester, find.text('Board'));
    await tester.tap(find.text('Board'));
    await waitUntil(tester, () => core.work.active is BoardTab, why: 'a board tab');
    final tab = core.work.active! as BoardTab;
    final board = tab.board;
    // Kept in the app's own folder until it is saved somewhere.
    expect(tab.scratch, isTrue);
    expect(File(tab.path!).existsSync(), isTrue);
    expect(tab.title, 'Untitled board');
    await waitFor(tester, find.text('An empty board'));
    await settle(tester, 600);
    await shot(tester, 'b0-empty');

    BoardViewState view() => tester.state<BoardViewState>(find.byType(BoardView));
    Offset onScreen(Offset at) => tester.getTopLeft(find.byType(BoardView)) + view().toLocal(at);
    final middle = view().toBoard(tester.getSize(find.byType(BoardView)).center(Offset.zero));
    Future<void> key(LogicalKeyboardKey k, {bool cmd = false, bool shift = false, bool alt = false}) async {
      if (cmd) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(k);
      if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      if (cmd) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester, 250);
    }

    Future<void> type(String text) async {
      await waitUntil(tester, () => board.editing != null || board.editCell != null, why: 'typing to start');
      await settle(tester, 200);
      tester.testTextInput.enterText(text);
      await settle(tester, 150);
    }

    Future<void> doubleClick(Offset at) async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(at);
      await settle(tester, 300);
    }

    step('a sticky note: double-click, type, Markdown');
    await doubleClick(onScreen(middle - const Offset(380, 160)));
    await waitUntil(tester, () => board.items.length == 1 && board.editing != null, why: 'a sticky note to type in');
    expect(board.items.single.kind, ItemKind.sticky);
    await type('**Launch** plan\n- posts\n- video');
    await key(LogicalKeyboardKey.escape);
    await waitUntil(tester, () => board.editing == null, why: 'typing to end');
    final note = board.items.single;
    expect(note.text, '**Launch** plan\n- posts\n- video');
    // The note grew to fit its words.
    expect(note.h, greaterThanOrEqualTo(180));
    await shot(tester, 'b1-sticky');

    step('a mind map, all by keys');
    await key(LogicalKeyboardKey.escape);
    expect(board.picked, isEmpty);
    await key(LogicalKeyboardKey.keyM);
    expect(board.tool, BoardTool.mind);
    await tester.tapAt(onScreen(middle + const Offset(-60, -40)));
    await settle(tester, 300);
    await type('Launch');
    await key(LogicalKeyboardKey.tab);
    await type('Marketing');
    await key(LogicalKeyboardKey.enter);
    await type('Product');
    await key(LogicalKeyboardKey.tab);
    await type('Beta');
    await key(LogicalKeyboardKey.escape);
    await waitUntil(tester, () => board.editing == null, why: 'the map typing to end');
    final nodes = board.items.where((i) => i.kind == ItemKind.mind).toList();
    expect(nodes.map((n) => n.text), ['Launch', 'Marketing', 'Product', 'Beta']);
    final root = nodes.first;
    expect(board.childrenOf(root.id).map((n) => n.text), ['Marketing', 'Product']);
    expect(board.item(nodes[3].parent)!.text, 'Product');
    for (var i = 0; i < nodes.length; i++) {
      for (var j = i + 1; j < nodes.length; j++) {
        expect(nodes[i].rect.overlaps(nodes[j].rect), isFalse);
      }
    }
    await settle(tester, 400);
    await shot(tester, 'b2-mind-map');

    step('a table that adds up, and a chart from it');
    await key(LogicalKeyboardKey.escape);
    await key(LogicalKeyboardKey.keyG);
    await tester.tapAt(onScreen(middle + const Offset(-200, 260)));
    await settle(tester, 300);
    final table = board.items.lastWhere((i) => i.kind == ItemKind.table);
    expect(board.picked, {table.id});
    // Row 2, column B: a double-click types in the cell.
    final cellB2 = Offset(table.x + table.w / 3 * 1.5, table.y + table.h / 4 * 1.5);
    await doubleClick(onScreen(cellB2));
    await type('10');
    await key(LogicalKeyboardKey.enter);
    await type('20');
    await key(LogicalKeyboardKey.escape);
    await waitUntil(tester, () => board.editing == null, why: 'the cells to be kept');
    expect(table.cells![1][1], '10');
    expect(table.cells![2][1], '20');
    await settle(tester, 300);
    // =SUM(B2:B3) shows what it comes to.
    expect(find.text('30'), findsOneWidget);
    await tester.tap(find.byTooltip('Chart this table'));
    await settle(tester, 500);
    final chart = board.items.lastWhere((i) => i.kind == ItemKind.chart);
    expect(chart.source, table.id);
    await tester.tap(find.byTooltip('Line chart'));
    await settle(tester, 300);
    expect(chart.chart, 'line');
    await shot(tester, 'b3-table-chart');

    step('an arrow: a dot makes the next note, joined');
    await key(LogicalKeyboardKey.escape);
    await tester.tapAt(onScreen(note.rect.center));
    await settle(tester, 300);
    expect(board.picked, {note.id});
    final dot = onScreen(note.rect.centerRight + Offset(18 / board.zoom, 0));
    await tester.tapAt(dot);
    await settle(tester, 400);
    await type('Ship it');
    await key(LogicalKeyboardKey.escape);
    final arrows = board.items.where((i) => i.kind == ItemKind.arrow).toList();
    expect(arrows, hasLength(1));
    expect(arrows.single.from!.item, note.id);
    expect(board.item(arrows.single.to!.item)!.text, 'Ship it');

    step('a colour for what is picked');
    await key(LogicalKeyboardKey.escape);
    await tester.tapAt(onScreen(note.rect.center));
    await settle(tester, 300);
    await tester.tap(find.byTooltip('Colour'));
    await waitFor(tester, find.text('Fill'));
    await settle(tester, 300);
    await shot(tester, 'b4-colours');
    await tester.tap(find.byWidgetPredicate((w) => w is Pressable && w.label == '#FF3B30').first);
    await settle(tester, 200);
    expect(note.fill, 0xFFFF3B30);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 300);

    step('undo and redo');
    final count = board.items.length;
    await tester.tapAt(onScreen(note.rect.center));
    await settle(tester, 200);
    await key(LogicalKeyboardKey.keyD, cmd: true);
    expect(board.items.length, count + 1);
    await key(LogicalKeyboardKey.keyZ, cmd: true);
    expect(board.items.length, count);
    await key(LogicalKeyboardKey.keyZ, cmd: true, shift: true);
    expect(board.items.length, count + 1);
    await key(LogicalKeyboardKey.keyZ, cmd: true);

    step('a picture, and drawing on it');
    // A made-up picture: sky and a sun.
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawRect(const Rect.fromLTWH(0, 0, 320, 200), Paint()..color = const Color(0xFF6EA8FE))
      ..drawCircle(const Offset(250, 60), 32, Paint()..color = const Color(0xFFFFD60A));
    final made = await recorder.endRecording().toImage(320, 200);
    final png = (await made.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    await view().addImages([png], middle + const Offset(260, -150));
    await settle(tester, 500);
    final picture = board.items.lastWhere((i) => i.kind == ItemKind.image);
    expect(board.picked, {picture.id});
    expect(picture.w / picture.h, closeTo(320 / 200, .01));
    await tester.tap(find.byTooltip('Draw on it  (P)'));
    await settle(tester, 400);
    expect(board.tool, BoardTool.pen);
    expect(find.byType(PenBar), findsOneWidget);
    // A ring round the sun, in red.
    final sun = Offset(picture.x + picture.w * 250 / 320, picture.y + picture.h * 60 / 200);
    final ring = await tester.startGesture(onScreen(sun + const Offset(40, 0)));
    for (var i = 1; i <= 24; i++) {
      final a = i / 24 * 2 * math.pi;
      await ring.moveTo(onScreen(sun + Offset(math.cos(a) * 40, math.sin(a) * 40)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await ring.up();
    await settle(tester, 300);
    final circle = board.items.lastWhere((i) => i.kind == ItemKind.pen);
    expect(circle.parent, picture.id);
    expect(circle.stroke, 0xFFFF3B30);
    // The highlighter, in yellow, across the bottom.
    await tester.tap(find.byTooltip('Highlighter'));
    await tester.tap(find.byTooltip('#FFCC00'));
    await settle(tester, 200);
    await tester.dragFrom(onScreen(Offset(picture.x + 20, picture.rect.bottom - 30)), Offset(picture.w * .7 * board.zoom, 0));
    await settle(tester, 300);
    final marked = board.items.lastWhere((i) => i.kind == ItemKind.pen);
    expect(marked.pen, 'marker');
    expect(marked.stroke, 0xFFFFCC00);
    await shot(tester, 'b4b-drawn-on');
    // The picture moves; what is drawn on it goes along.
    await key(LogicalKeyboardKey.escape);
    expect(board.tool, BoardTool.select);
    final circleX = circle.x;
    await tester.dragFrom(onScreen(Offset(picture.x + 12, picture.y + 12)), Offset(80 * board.zoom, 0));
    await settle(tester, 300);
    expect(circle.x, closeTo(circleX + 80, 1));
    // The eraser takes a line away; undo brings it back.
    await key(LogicalKeyboardKey.escape);
    await key(LogicalKeyboardKey.keyE);
    expect(board.penKind, 'eraser');
    final across = Board.penPoints(marked);
    await tester.dragFrom(onScreen(across[across.length ~/ 2] - const Offset(0, 20)), Offset(0, 40 * board.zoom));
    await settle(tester, 300);
    expect(board.item(marked.id), isNull);
    expect(board.item(circle.id), isNotNull);
    await key(LogicalKeyboardKey.escape);
    await key(LogicalKeyboardKey.keyZ, cmd: true);
    expect(board.item(marked.id), isNotNull);
    await settle(tester, 300);
    await shot(tester, 'b4c-picture');

    step('saved to a file, closed, and opened again');
    final saved = '${dir.path}/plan.board';
    final scratchPath = tab.path!;
    tab.path = saved;
    expect(await tab.save(auto: true), isTrue);
    expect(tab.dirty, isFalse);
    final json = jsonDecode(File(saved).readAsStringSync()) as Map<String, dynamic>;
    expect(json['kind'], Board.fileKind);
    expect((json['items'] as List).length, board.items.length);
    File(scratchPath).deleteSync();
    final before = board.encode();
    core.work.close(tab);
    await settle(tester, 400);
    expect(core.work.tabs.whereType<BoardTab>(), isEmpty);
    await core.work.openPaths([saved]);
    await waitUntil(tester, () => core.work.active is BoardTab, why: 'the board to open again');
    final again = core.work.active! as BoardTab;
    expect(again.title, 'plan');
    expect(again.scratch, isFalse);
    expect(jsonDecode(again.board.encode())['items'], jsonDecode(before)['items']);
    // The picture is in the file, and shows again.
    final shown = again.board.items.firstWhere((i) => i.kind == ItemKind.image);
    expect(again.board.bytesOf(shown.src), png);
    await settle(tester, 600);
    await shot(tester, 'b5-opened-again');
    // A change is saved by itself a moment after.
    final b = again.board;
    b.picked
      ..clear()
      ..add(b.items.firstWhere((i) => i.kind == ItemKind.sticky).id);
    b.moveBy(b.picked, const Offset(40, 0));
    b.commit();
    expect(again.dirty, isTrue);
    await waitUntil(tester, () => !again.dirty, seconds: 5, why: 'the change to be saved by itself');
    expect(Board.parse(File(saved).readAsStringSync()).items.firstWhere((i) => i.kind == ItemKind.sticky).x, b.items.firstWhere((i) => i.kind == ItemKind.sticky).x);

    step('AI, right where it is asked for');
    final fake = await FakeAi.start();
    addTearDown(fake.stop);
    final ai = (core.settings['ai'] as Map).cast<String, dynamic>();
    core.settings.set({
      'ai': {
        ...ai,
        'on': true,
        'providers': [
          {
            'id': 'tiny',
            'name': 'Tiny',
            'baseUrl': '${fake.address}/v1',
            'model': 'tiny-1',
            'models': ['tiny-1'],
          },
        ],
        'mainProvider': 'tiny',
      },
    });
    // On an empty spot: a right click, then the menu.
    // A spot on screen with nothing near it.
    final viewSize = tester.getSize(find.byType(BoardView));
    Offset? free;
    for (var y = 120.0; y < viewSize.height - 200 && free == null; y += 40) {
      for (var x = 80.0; x < viewSize.width - 300 && free == null; x += 40) {
        final at = view().toBoard(Offset(x, y));
        if (b.items.every((i) => i.kind == ItemKind.arrow || !i.rect.inflate(120 / b.zoom).contains(at))) free = at;
      }
    }
    final emptySpot = free!;
    b.picked.clear();
    b.touch();
    await settle(tester, 200);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await mouse.addPointer(location: onScreen(emptySpot));
    await mouse.down(onScreen(emptySpot));
    await mouse.up();
    await mouse.removePointer();
    await waitFor(tester, find.text('Draw with AI here…'));
    await tester.tap(find.text('Draw with AI here…'));
    await waitFor(tester, find.byKey(const ValueKey('board-ai-field')));
    // The box opens at the spot.
    final boxAt = tester.getTopLeft(find.byKey(const ValueKey('board-ai-field')));
    expect((boxAt - onScreen(emptySpot)).distance, lessThan(120));
    fake.answers.add([
      '{"id":"t","kind":"text","text":"# Release","x":0,"y":0,"w":300,"h":50,"fontSize":30}',
      '{"id":"q","kind":"table","x":0,"y":80,"cells":[["Week","Tasks"],["1","4"],["2","7"],["Total","=SUM(B2:B3)"]]}',
      '{"id":"c","kind":"chart","chart":"bar","source":"q","x":300,"y":80}',
      '{"id":"s1","kind":"shape","shape":"ellipse","text":"Start","x":0,"y":300}',
      '{"id":"s2","kind":"shape","shape":"diamond","text":"Ready?","x":260,"y":300}',
      '{"id":"a1","kind":"arrow","from":"s1","to":"s2","line":"straight"}',
      '{"id":"f","kind":"frame","preset":"phone","text":"Login","x":800,"y":0}',
      '{"id":"w","kind":"widget","widget":"button","text":"Sign in","x":840,"y":600}',
    ].join('\n'));
    // Keys typed in the box stay there: a letter is not a tool, and space
    // is not the hand.
    await settle(tester, 200);
    final toolBefore = b.tool;
    for (final k in [LogicalKeyboardKey.keyA, LogicalKeyboardKey.keyR, LogicalKeyboardKey.keyT, LogicalKeyboardKey.space]) {
      await tester.sendKeyEvent(k);
    }
    await settle(tester, 200);
    expect(b.tool, toolBefore);
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>(), isNotNull, reason: 'the box keeps the keyboard');
    tester.testTextInput.enterText('A release plan with a table, a chart and a login screen');
    await key(LogicalKeyboardKey.enter);
    await waitFor(tester, find.textContaining('things added'), seconds: 30);
    expect(fake.chats.last['messages'].first['content'], contains('JSON Lines'));
    final added = b.picked.map(b.item).whereType<BoardItem>().toList();
    expect(added.map((i) => i.kind).toSet(), {ItemKind.text, ItemKind.table, ItemKind.chart, ItemKind.shape, ItemKind.arrow, ItemKind.frame, ItemKind.widget});
    final aiChart = added.firstWhere((i) => i.kind == ItemKind.chart);
    final aiTable = added.firstWhere((i) => i.kind == ItemKind.table);
    expect(aiChart.source, aiTable.id);
    final aiArrow = added.firstWhere((i) => i.kind == ItemKind.arrow);
    expect(b.item(aiArrow.to!.item)!.text, 'Ready?');
    // It went by the spot the box was opened at, on free ground: nothing
    // it drew lies on what was there before.
    expect((aiTable.rect.topLeft - (emptySpot + const Offset(0, 80))).distance, lessThan(1500));
    final newIds = added.map((i) => i.id).toSet();
    for (final mine in added.where((i) => i.kind != ItemKind.arrow)) {
      for (final other in b.items.where((i) => !newIds.contains(i.id) && i.kind != ItemKind.arrow)) {
        expect(mine.rect.overlaps(other.rect), isFalse, reason: '${mine.kind} lies on ${other.kind}');
      }
    }
    // Done well, the box steps aside so what was drawn shows.
    await waitUntil(tester, () => find.byKey(const ValueKey('board-ai-field')).evaluate().isEmpty, why: 'the AI box to step aside');
    await settle(tester, 800);
    await shot(tester, 'b6-ai-drawn');
    // One step takes all of it away.
    final withAi = b.items.length;
    await key(LogicalKeyboardKey.keyZ, cmd: true);
    expect(b.items.length, withAi - added.length);
    await key(LogicalKeyboardKey.keyZ, cmd: true, shift: true);
    expect(b.items.length, withAi);

    // About a picked node: the box opens by it, and grows the map there.
    final mapRoot = b.items.firstWhere((i) => i.kind == ItemKind.mind && i.parent == null);
    b.picked
      ..clear()
      ..add(mapRoot.id);
    b.touch();
    view().fit(only: mapRoot.rect.inflate(300));
    await settle(tester, 600);
    await tester.tap(find.byTooltip('Ask AI about this  (⌘J)'));
    await waitFor(tester, find.text('Ask AI about this'));
    expect(find.text('Add 5 ideas under this'), findsOneWidget);
    fake.answers.add('{"id":"n1","kind":"mind","text":"Pricing","parent":"${mapRoot.id}"}\n{"id":"n2","kind":"mind","text":"Free plan","parent":"n1"}');
    await tester.tap(find.text('Add 5 ideas under this'));
    await waitFor(tester, find.textContaining('things added'), seconds: 30);
    await waitUntil(tester, () => find.byKey(const ValueKey('board-ai-field')).evaluate().isEmpty, why: 'the AI box to step aside');
    // The model was shown the map it was asked about.
    expect(jsonEncode(fake.chats.last['messages'].last['content']), contains('Marketing'));
    expect(b.childrenOf(mapRoot.id).map((n) => n.text), contains('Pricing'));
    final pricing = b.childrenOf(mapRoot.id).firstWhere((n) => n.text == 'Pricing');
    expect(b.childrenOf(pricing.id).single.text, 'Free plan');
    await settle(tester, 600);
    await shot(tester, 'b7-ai-mind');

    step('presenting the frames');
    await key(LogicalKeyboardKey.keyP, cmd: true, alt: true);
    await waitFor(tester, find.byType(Present));
    await settle(tester, 700);
    expect(find.textContaining('1 / 1'), findsOneWidget);
    await shot(tester, 'b8-present');
    // Up close with a key, moved with a drag, whole again with a click.
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await settle(tester, 700);
    expect(find.textContaining('Click for the whole slide'), findsOneWidget);
    final hand = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await hand.addPointer(location: tester.getCenter(find.byType(Present)));
    await hand.down(tester.getCenter(find.byType(Present)));
    for (var i = 0; i < 6; i++) {
      await hand.moveBy(const Offset(-20, -10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await hand.up();
    await hand.removePointer();
    await settle(tester, 700);
    expect(find.byType(Present), findsOneWidget);
    await shot(tester, 'b8-present-near');
    await tester.tapAt(tester.getCenter(find.byType(Present)));
    await settle(tester, 700);
    expect(find.textContaining('Pinch'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 600);
    expect(find.byType(Present), findsNothing);

    step('the whole board, and its map');
    await key(LogicalKeyboardKey.digit1, shift: true);
    await settle(tester, 600);
    await shot(tester, 'b9-whole-board');
    // The map in the corner: a click on it moves the view there.
    expect(find.byType(MiniMap), findsOneWidget);
    final mapBox = tester.getRect(find.byType(MiniMap));
    final viewBefore = b.view;
    await tester.tapAt(mapBox.topLeft + const Offset(14, 14));
    await settle(tester, 300);
    expect(b.view, isNot(viewBefore));
    await shot(tester, 'b10-map-jump');
    // Shift-M hides it, and shows it again; it is remembered.
    await key(LogicalKeyboardKey.keyM, shift: true);
    expect(find.byType(MiniMap), findsNothing);
    expect(core.settings['boardMap'], isFalse);
    await key(LogicalKeyboardKey.keyM, shift: true);
    expect(find.byType(MiniMap), findsOneWidget);
    expect(core.settings['boardMap'], isTrue);

    step('two fingers pan, flick, pinch and spring back, and build nothing');
    await key(LogicalKeyboardKey.digit1, shift: true);
    await settle(tester, 700);
    final flicked = b.items.firstWhere((i) => i.kind == ItemKind.sticky);
    final noteFinder = find.byKey(ValueKey(flicked.id));
    final noteAt = tester.getTopLeft(noteFinder);
    final padAt = tester.getCenter(find.byType(BoardView));
    final pad = TestPointer(9, ui.PointerDeviceKind.trackpad);
    final builds = ItemView.builds;
    var clock = Duration.zero;
    Future<void> send(PointerEvent event) async {
      await tester.sendEventToBinding(event);
      await tester.pump(const Duration(milliseconds: 8));
      clock += const Duration(milliseconds: 8);
    }

    await send(pad.panZoomStart(padAt, timeStamp: clock));
    for (var i = 1; i <= 20; i++) {
      await send(pad.panZoomUpdate(padAt, pan: Offset(4.0 * i, 2.0 * i), timeStamp: clock));
    }
    // The things follow the fingers exactly.
    expect(tester.getTopLeft(noteFinder) - noteAt, offsetMoreOrLessEquals(const Offset(80, 40), epsilon: 1));
    // Still moving as they lift: a pause first would mean no flick.
    await tester.sendEventToBinding(pad.panZoomUpdate(padAt, pan: const Offset(84, 42), timeStamp: clock));
    clock += const Duration(milliseconds: 8);
    await send(pad.panZoomEnd(timeStamp: clock));
    // A flick coasts on after the fingers lift, then stops.
    final lifted = b.view;
    await settle(tester, 150);
    expect(b.view, isNot(lifted), reason: 'it coasts');
    await settle(tester, 2500);
    final stopped = b.view;
    await settle(tester, 200);
    expect(b.view, stopped, reason: 'and stops');
    // A pinch zooms about the fingers.
    final zoomBefore = b.zoom;
    await send(pad.panZoomStart(padAt, timeStamp: clock));
    for (var i = 1; i <= 10; i++) {
      await send(pad.panZoomUpdate(padAt, scale: 1 + .05 * i, timeStamp: clock));
    }
    // While it moves, a picture is scaled; after, the things are drawn
    // sharp. Both land in the same places.
    Future<void> grab(String name) async {
      if (shotsDir.isEmpty) return;
      final boundary = appBoundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        File('$shotsDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    await grab('b11a-pinch-picture');
    await send(pad.panZoomEnd(timeStamp: clock));
    await settle(tester, 400);
    await grab('b11b-pinch-sharp');
    expect(b.zoom, moreOrLessEquals(zoomBefore * 1.5, epsilon: .01));
    // Past the biggest size it gives a little, then springs back.
    await send(pad.panZoomStart(padAt, timeStamp: clock));
    for (var i = 1; i <= 10; i++) {
      await send(pad.panZoomUpdate(padAt, scale: 1 + 2.0 * i, timeStamp: clock));
    }
    expect(b.zoom, greaterThan(Board.maxZoom));
    expect(b.zoom, lessThan(Board.maxZoom * 1.25));
    await send(pad.panZoomEnd(timeStamp: clock));
    await settle(tester, 700);
    expect(b.zoom, moreOrLessEquals(Board.maxZoom, epsilon: .001));
    expect(ItemView.builds, builds, reason: 'panning and pinching build no thing again');
    // The zoom keys glide there.
    await key(LogicalKeyboardKey.digit0, cmd: true);
    await settle(tester, 700);
    expect(b.zoom, moreOrLessEquals(1, epsilon: .001));
    await shot(tester, 'b11-after-pinch');

    step('the tab menu closes by group, not by side');
    final row = find.text('plan').evaluate().map((e) => tester.getCenter(find.byWidget(e.widget))).firstWhere((p) => p.dx < 300);
    final mouse2 = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await mouse2.addPointer(location: row);
    await mouse2.down(row);
    await mouse2.up();
    await mouse2.removePointer();
    await waitFor(tester, find.text('Close Other Tabs'));
    expect(find.text('Close Tabs to the Left'), findsNothing);
    expect(find.text('Close Tabs to the Right'), findsNothing);
    await shot(tester, 'b11-tab-menu');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 300);

    step("a file's tab menu shows the file and copies where it is");
    final repo = Directory('${dir.path}/shop')..createSync();
    Directory('${repo.path}/.git').createSync();
    final notes = File('${repo.path}/docs/notes.md')..createSync(recursive: true);
    notes.writeAsStringSync('# Notes\n');
    await core.work.openPaths([notes.path]);
    await waitUntil(tester, () => core.work.active is EditorTab, why: 'a tab for the notes');
    final notesTab = core.work.active!;
    await settle(tester, 400);
    Offset inList(String text) => find.text(text).evaluate().map((e) => tester.getCenter(find.byWidget(e.widget))).firstWhere((p) => p.dx < 300);
    await tester.tapAt(inList('notes.md'), buttons: kSecondaryButton);
    await waitFor(tester, find.text('Copy Relative Path'));
    for (final item in ['Reveal in Finder', 'Open in Terminal', 'Copy Path']) {
      expect(find.text(item), findsOneWidget, reason: item);
    }
    await settle(tester, 300);
    await shot(tester, 'b12-file-tab-menu');
    await tester.tap(find.text('Copy Relative Path'));
    await settle(tester, 300);
    expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, 'docs/notes.md');

    step("a group's + starts a terminal in its folder");
    String? whereIs(TermTab tab) {
      final at = rs.termCurrentDir(id: tab.pane.id);
      return at != null && at.startsWith('/private/') ? at.substring(8) : at;
    }

    final terms = core.work.termTabs.length;
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    // The test's taps are touches, after which Flutter shows no hover. A
    // key brings back how a mouse and keyboard work.
    await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
    await pointer.addPointer(location: Offset.zero);
    await pointer.moveTo(inList('docs'));
    await tester.pump(const Duration(milliseconds: 200));
    final groupPlus = find.byWidgetPredicate((w) => w is WIconButton && w.label == 'New terminal in “docs”');
    await waitFor(tester, groupPlus);
    await shot(tester, 'b13-group-plus');
    await tester.tap(groupPlus);
    await pointer.removePointer();
    await waitUntil(tester, () => core.work.termTabs.length == terms + 1, why: 'a terminal from the group');
    final fromGroup = core.work.active! as TermTab;
    await waitUntil(tester, () => whereIs(fromGroup) == '${repo.path}/docs', why: 'the terminal to start in docs');

    step('the + over the list starts one in the group in front');
    expect(tester.widget<WIconButton>(newTabPlus).label, startsWith('New terminal in “docs”'));
    await tester.tap(newTabPlus);
    await waitUntil(tester, () => core.work.termTabs.length == terms + 2, why: 'a terminal from the +');
    final fromPlus = core.work.active! as TermTab;
    await waitUntil(tester, () => whereIs(fromPlus) == '${repo.path}/docs', why: 'the second terminal to start in docs');
    // All three are in one group.
    expect(core.work.tabs.where((t) => t == notesTab || t == fromGroup || t == fromPlus).length, 3);
    await settle(tester, 400);
    await shot(tester, 'b14-one-group');
  });
}
