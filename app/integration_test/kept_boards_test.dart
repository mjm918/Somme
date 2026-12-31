import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueKey;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/board/board_keep.dart';
import 'package:somme/features/board/board_model.dart';
import 'package:somme/features/board/board_tab.dart';
import 'package:somme/features/board/board_view.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/boards.dart' as rs;
import 'package:somme/src/rust/api/editor.dart' as ed;

import 'support.dart';

/// Boards that were never saved as a file are kept in Somme, on every device
/// of the account: made, closed without a question, found again, changed on
/// two devices at once, and deleted.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('kept boards', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-kept-boards');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    final work = core.work;

    Future<void> plusMenu() async {
      await tester.tap(newTabPlus, buttons: kSecondaryButton);
      await waitFor(tester, find.text('Board'));
      await settle(tester, 300);
    }

    Future<void> tabMenu(String name) async {
      // The title over the board has its name too; the tab in the list is under it.
      await tester.tap(find.text(name).last, buttons: kSecondaryButton);
      await waitFor(tester, find.text('Delete Board…'));
      await settle(tester, 300);
    }

    Future<void> closeFront() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester, 500);
    }

    BoardItem note(String id, String text, double x) => BoardItem(id: id, kind: ItemKind.sticky, x: x, w: 160, h: 120, text: text);
    Future<List<String>> kept(String id) async => [for (final item in (await rs.boardOpen(id: id))!.items) (jsonDecode(item) as Map)['text'] as String]..sort();

    step('a new board waits for the vault, which seals it');
    await plusMenu();
    await tester.tap(find.text('Board'));
    await waitUntil(tester, () => work.active is BoardTab, why: 'a board tab');
    var tab = work.active! as BoardTab;
    tab.board
      ..add(note('a', 'Pack the van', 0))
      ..commit();
    await settle(tester, 300);
    expect(tab.kept, isNull);
    expect(tab.losesOnClose, isTrue);
    expect(await core.vault.setup('correct horse battery', remember: false), isNull);
    await waitUntil(tester, () => tab.kept?.allSaved ?? false, why: 'the board to be kept');
    final id = tab.kept!.id;
    expect(await kept(id), ['Pack the van']);
    expect(tab.losesOnClose, isFalse);

    step('its name is its name everywhere');
    tab.rename('Moving day');
    await waitUntil(tester, () => keptBoards.byId(id)?.name == 'Moving day', why: 'the new name');
    expect(tab.title, 'Moving day');

    step('it closes without a question, and nothing is lost');
    tab.board
      ..add(note('b', 'Call the bank', 200))
      ..commit();
    await closeFront();
    await waitUntil(tester, () => !work.tabs.contains(tab), why: 'the tab to close');
    expect(find.textContaining('without saving'), findsNothing);
    expect(await kept(id), ['Call the bank', 'Pack the van']);

    step('the + menu and search have it');
    await plusMenu();
    await shot(tester, 'k1-plus-menu');
    await tester.tap(find.text('Moving day'));
    await waitUntil(tester, () => work.active is BoardTab, why: 'the board again');
    tab = work.active! as BoardTab;
    expect(tab.board.items.map((item) => item.text), ['Pack the van', 'Call the bank']);
    await settle(tester, 500);
    await shot(tester, 'k2-again');
    work.show(work.termTabs.first);
    await settle(tester, 300);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    final palette = find.byKey(const ValueKey('palette'));
    await waitFor(tester, palette);
    tester.testTextInput.enterText('Moving');
    final found = find.descendant(of: palette, matching: find.text('Moving day'));
    await waitFor(tester, found);
    await settle(tester, 300);
    await tester.tap(found.first);
    await settle(tester, 500);
    // The same tab, not another one.
    expect(work.active, tab);
    expect(work.tabs.whereType<BoardTab>().length, 1);

    step('two devices change it at once');
    await waitUntil(tester, () => tab.kept!.allSaved, why: 'all to be saved');
    final there = (await rs.boardOpen(id: id))!;
    final theirs = {...jsonDecode(there.items.first) as Map<String, dynamic>, 'text': 'Pack the van at 9'};
    tab.board
      ..moveBy(['b'], const Offset(40, 0))
      ..commit();
    await rs.boardChange(
      id: id,
      order: const ['a', 'b', 'c'],
      put: [
        rs.BoardThingDto(id: 'a', json: jsonEncode(theirs)),
        rs.BoardThingDto(id: 'c', json: jsonEncode(note('c', 'Return the keys', 400).toJson())),
      ],
      drop: const [],
    );
    await keptBoards.reload();
    await waitUntil(tester, () => tab.board.items.length == 3, why: 'what they added');
    expect(tab.board.item('a')!.text, 'Pack the van at 9');
    expect(tab.board.item('b')!.x, 240);
    await waitUntil(tester, () => tab.kept!.allSaved, why: 'the move to be saved');
    expect(await kept(id), ['Call the bank', 'Pack the van at 9', 'Return the keys']);
    // Undo takes back what was done here, not what they did.
    tab.board.undo();
    await settle(tester, 300);
    expect(tab.board.item('b')!.x, 200);
    expect(tab.board.item('a')!.text, 'Pack the van at 9');

    step('nothing moves under someone who types: what others change comes after');
    tab.board
      ..editing = 'b'
      ..touch();
    await settle(tester, 400);
    tester.testTextInput.enterText('Call the bank before 5');
    await settle(tester, 200);
    await rs.boardChange(
      id: id,
      order: const ['a', 'b', 'c'],
      put: [rs.BoardThingDto(id: 'c', json: jsonEncode(note('c', 'Return both keys', 400).toJson()))],
      drop: const [],
    );
    await keptBoards.reload();
    await settle(tester, 1500);
    expect(tab.board.item('c')!.text, 'Return the keys');
    expect(tab.board.editing, 'b');
    await tester.tapAt(tester.getBottomLeft(find.byType(BoardView)) + const Offset(30, -90));
    await waitUntil(tester, () => tab.board.editing == null, why: 'typing to end');
    await waitUntil(tester, () => tab.board.item('c')!.text == 'Return both keys', why: 'their change');
    await waitUntil(tester, () => tab.kept!.allSaved, why: 'it to be saved');
    expect(await kept(id), ['Call the bank before 5', 'Pack the van at 9', 'Return both keys']);

    step('after a restart the tab goes on where it was');
    final scratch = tab.path!;
    await waitUntil(tester, () => File(scratch).readAsStringSync().contains(id), why: 'its copy to say what it is');
    expect(ed.editorIsScratch(path: scratch), isTrue);
    work.close(tab);
    await settle(tester, 500);

    step('deleted on another device while it is open here');
    await work.openKept(id);
    await settle(tester, 400);
    tab = work.active! as BoardTab;
    await rs.boardDelete(id: id);
    await keptBoards.reload();
    await waitUntil(tester, () => tab.kept == null, why: 'it to be let go');
    expect(tab.board.items, hasLength(3));
    expect(tab.losesOnClose, isTrue);
    tab.board
      ..add(note('d', 'One more', 600))
      ..commit();
    await settle(tester, 600);
    expect(await rs.boardsList(), isEmpty, reason: 'it does not come back by itself');
    work.close(tab);
    await settle(tester, 400);

    step('deleted here, after a question');
    await plusMenu();
    await tester.tap(find.text('Board'));
    await waitUntil(tester, () => work.active is BoardTab, why: 'a board tab');
    tab = work.active! as BoardTab;
    tab.board
      ..add(note('a', 'Old', 0))
      ..commit();
    await waitUntil(tester, () => tab.kept?.allSaved ?? false, why: 'the board to be kept');
    tab.rename('Old plan');
    await waitUntil(tester, () => tab.title == 'Old plan', why: 'the name');
    await settle(tester, 300);
    await tabMenu('Old plan');
    await shot(tester, 'k3-tab-menu');
    await tester.tap(find.text('Delete Board…'));
    await waitFor(tester, find.text('Delete “Old plan”?'));
    await settle(tester, 300);
    await shot(tester, 'k4-delete');
    await tester.tap(find.text('Delete').last);
    await waitUntil(tester, () => !work.tabs.contains(tab), why: 'the tab to go');
    expect(await rs.boardsList(), isEmpty);
    step('done');
  });
}
