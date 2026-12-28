// JSON and pastes too much for the code editor: they open in the editor for
// big files, or move there when a tool or a paste makes them big.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/core/work_tab.dart';
import 'package:somme/features/editor/big_editor.dart';
import 'package:somme/features/editor/editor_actions.dart';
import 'package:somme/features/editor/editor_model.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/big.dart' as bg;
import 'package:somme/src/rust/api/editor.dart' as ed;

import 'support.dart';

/// Made-up JSON, as compact as it gets.
String _people(int count) => jsonEncode([
  for (var i = 0; i < count; i++)
    {
      'id': i,
      'name': 'Person $i',
      'tags': ['a', 'b'],
      'ok': i.isEven,
      'note': null,
    },
]);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('large JSON and long pastes', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-big-json');
    // A clipboard of the test's own, so the user's stays as it is.
    var clip = '';
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String;
      return call.method == 'Clipboard.getData' ? {'text': clip} : null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.isNotEmpty, why: 'the first terminal');
    await settle(tester, 800);

    Future<EditorFile> open(String name, String text) async {
      File('${dir.path}/$name').writeAsStringSync(text);
      await core.work.openInTab('${dir.path}/$name');
      await waitUntil(tester, () => core.work.active is EditorTab, why: '$name to open');
      final file = (core.work.active as EditorTab).group.active!;
      expect(file.name, name);
      await waitUntil(tester, () => file.focus.hasFocus, why: '$name to take the keyboard');
      await settle(tester, 300);
      return file;
    }

    Future<void> chord(LogicalKeyboardKey key, {bool shift = false}) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester, 200);
    }

    String line(EditorFile file, int at) => bg.bigRows(id: file.bigDoc!.id, first: at, count: 1, skip: 0, take: 200).single.text;
    String saved(EditorFile file) => File(file.path).readAsStringSync();

    step('JSON on one long line');
    final long = _people(600);
    final one = await open('one-line.json', long);
    expect((one.big, one.isJson, one.dirty), (true, true, false));
    expect(find.byType(BigEditor), findsOneWidget);
    expect(find.text('JSON, big file'), findsOneWidget);
    await shot(tester, 'j1-one-line');
    // From somewhere inside the line.
    one.bigDoc!.horizontal.jumpTo(3003);
    await settle(tester, 200);
    await shot(tester, 'j2-inside-the-line');
    await formatDocument(one);
    await settle(tester, 300);
    expect(one.bigDoc!.state.lines, 600 * 10 + 2);
    expect(line(one, 3), '    "name": "Person 0",');
    expect(one.dirty, isTrue);
    await shot(tester, 'j3-laid-out');
    await chord(LogicalKeyboardKey.keyZ);
    expect((one.bigDoc!.state.lines, one.dirty), (1, false));
    await chord(LogicalKeyboardKey.keyZ, shift: true);
    expect(one.bigDoc!.state.lines, 600 * 10 + 2);

    step('find and replace there');
    await chord(LogicalKeyboardKey.keyF, shift: true);
    await waitFor(tester, field('Replace with'));
    await tester.enterText(field('Find'), 'person 1');
    await waitFor(tester, find.text('111 matches'));
    await tester.tap(find.byTooltip('Match case'));
    await waitFor(tester, find.text('No matches'));
    await tester.tap(find.byTooltip('Match case'));
    await tester.tap(find.byTooltip('Regular expression'));
    await waitUntil(tester, () => one.bigDoc!.queryFocus.hasFocus, why: 'the find box to keep the keyboard');
    one.bigDoc!.goToLine(1);
    await tester.enterText(field('Find'), r'"Person (1|2)"');
    await waitFor(tester, find.text('2 matches'));
    await waitUntil(tester, () => one.bigDoc!.state.selected, why: 'the first match to be selected');
    await tester.tap(field('Replace with'));
    await tester.enterText(field('Replace with'), '"Someone"');
    await settle(tester, 200);
    await shot(tester, 'j4-replace');
    await tester.tap(find.text('Replace'));
    await waitFor(tester, find.text('1 match'));
    expect(line(one, 13), '    "name": "Someone",');
    expect(line(one, 23), '    "name": "Person 2",');
    await tester.tap(field('Find'));
    await tester.enterText(field('Find'), '(');
    await waitFor(tester, find.text('Not valid'));
    await tester.enterText(field('Find'), r'"Person \d+"');
    await waitFor(tester, find.text('599 matches'));
    await tester.tap(find.text('All'));
    await waitFor(tester, find.text('No matches'));
    expect(line(one, 5993), '    "name": "Someone",');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 200);
    expect(field('Find'), findsNothing);
    expect(one.focus.hasFocus, isTrue);
    await chord(LogicalKeyboardKey.keyZ);
    expect(line(one, 5993), '    "name": "Person 599",');
    await chord(LogicalKeyboardKey.keyS);
    await waitUntil(tester, () => !one.dirty && !one.saving, why: 'the file to be saved');
    final people = jsonDecode(saved(one)) as List;
    expect([for (final person in people.take(3)) (person as Map)['name']], ['Person 0', 'Someone', 'Person 2']);

    step('Format JSON makes a file too big for the code editor');
    // Many short lines, so it opens in the code editor, with the line
    // breaks of Windows.
    final rows = [
      for (var i = 0; i < 3000; i++) '[${[for (var n = 0; n < 9; n++) n].join(',')}]',
    ].join(',\r\n');
    final grows = await open('grows.json', '[$rows]');
    expect((grows.big, grows.lang?.label), (false, 'JSON'));
    final code = grows.code;
    code.selection = code.selection.copyWith(baseIndex: 5, baseOffset: 1, extentIndex: 5, extentOffset: 1);
    code.replaceSelection('77,');
    await settle(tester, 300);
    expect(grows.dirty, isTrue);
    await runTool(grows, ed.TextTool.formatJson, 'Format JSON');
    await settle(tester, 300);
    expect(grows.big, isTrue);
    expect(find.byType(BigEditor), findsOneWidget);
    expect(find.text('JSON, big file'), findsOneWidget);
    expect(find.text('CRLF'), findsOneWidget);
    expect(grows.bigDoc!.state.lines, 3000 * 11 + 3);
    await waitUntil(tester, () => grows.focus.hasFocus, why: 'the file to keep the keyboard');
    // It takes the keys: this one undoes the tool, not what came before.
    await chord(LogicalKeyboardKey.keyZ);
    expect((grows.bigDoc!.state.lines, grows.dirty, grows.bigDoc!.state.canUndo), (3000, true, false));
    expect(line(grows, 5), '[77,0,1,2,3,4,5,6,7,8],');
    await chord(LogicalKeyboardKey.keyZ, shift: true);
    await chord(LogicalKeyboardKey.keyS);
    await waitUntil(tester, () => !grows.dirty && !grows.saving, why: 'the file to be saved');
    expect('\r\n'.allMatches(saved(grows)).length, 3000 * 11 + 2);
    expect('\n'.allMatches(saved(grows)).length, 3000 * 11 + 2);
    expect(((jsonDecode(saved(grows)) as List)[5] as List).first, 77);

    step('Format JSON on a small file stays in the code editor');
    final small = await open('small.json', '{"b":1,"a":[1,2]}');
    await runTool(small, ed.TextTool.formatJson, 'Format JSON');
    await settle(tester, 200);
    expect((small.big, small.code.text), (false, '{\n  "b": 1,\n  "a": [\n    1,\n    2\n  ]\n}'));
    // Only what is picked, with letters that take two units before it.
    small.code.text = 'x\n🙂é [1,2] y';
    small.code.selection = small.code.selection.copyWith(baseIndex: 1, baseOffset: 4, extentIndex: 1, extentOffset: 9);
    await runTool(small, ed.TextTool.formatJson, 'Format JSON');
    expect(small.code.text, 'x\n🙂é [\n  1,\n  2\n] y');
    expect(small.code.selectedText, '[\n  1,\n  2\n]');
    small.code.undo();
    expect(small.code.text, 'x\n🙂é [1,2] y');

    step('a long paste in a new file');
    await core.work.newEditor();
    await waitUntil(
      tester,
      () => switch (core.work.active) {
        final EditorTab tab => tab.group.active?.scratch ?? false,
        _ => false,
      },
      why: 'the new file',
    );
    final fresh = (core.work.active as EditorTab).group.active!;
    await waitUntil(tester, () => fresh.focus.hasFocus, why: 'the new file to take the keyboard');
    clip = 'short';
    await chord(LogicalKeyboardKey.keyV);
    expect((fresh.big, fresh.code.text), (false, 'short'));
    clip = '-${List.filled(2000, 'some words').join('\n')}';
    await chord(LogicalKeyboardKey.keyV);
    await waitUntil(tester, () => fresh.code.lineCount == 2000, why: 'the longer text to be pasted');
    expect(fresh.big, isFalse);
    clip = List.filled(30000, 'line').join('\n');
    await chord(LogicalKeyboardKey.keyA);
    await chord(LogicalKeyboardKey.keyV);
    await waitUntil(tester, () => fresh.big, why: 'the file to move to the big editor');
    await settle(tester, 300);
    expect((fresh.bigDoc!.state.lines, fresh.bigDoc!.state.cursorLine, fresh.bigDoc!.state.cursorChar), (30000, 29999, 4));
    await shot(tester, 'j5-pasted');
    // What is pasted into it from now on goes to the big editor.
    clip = '!\n';
    await chord(LogicalKeyboardKey.keyV);
    expect(fresh.bigDoc!.state.lines, 30001);
    // It is written down by itself, as every file saved nowhere.
    await waitUntil(tester, () => saved(fresh).endsWith('line!\n'), why: 'the new file to be kept');
    await chord(LogicalKeyboardKey.keyZ);
    await chord(LogicalKeyboardKey.keyZ);
    expect((fresh.bigDoc!.state.lines, line(fresh, 0)), (2000, 'short-some words'));

    step('find in the code editor');
    final text = await open('words.txt', List.generate(4000, (i) => 'word $i here').join('\n'));
    expect(text.big, isFalse);
    await chord(LogicalKeyboardKey.keyF);
    await waitFor(tester, field('Find'));
    await tester.enterText(field('Find'), 'here');
    await waitFor(tester, find.text('1 of 4000'));
    await tester.tap(find.byTooltip('Previous'));
    await waitFor(tester, find.text('4000 of 4000'));
    await waitUntil(tester, () => text.find.findInputFocusNode.hasFocus, why: 'the find box to keep the keyboard');
    await settle(tester, 400);
    expect(text.line, 4000);
    // The matches around the last one are marked now.
    final marks = text.find.allMatchSelections!;
    expect((marks.last.startIndex, marks.length < 1000), (3999, true));
    await shot(tester, 'j6-find-in-code');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 200);
    expect(text.focus.hasFocus, isTrue);
  }, timeout: const Timeout(Duration(minutes: 6)));
}
