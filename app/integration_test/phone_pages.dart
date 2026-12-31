import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_editor/re_editor.dart';
import 'package:somme/core/core.dart';
import 'package:somme/phone/big_text.dart';
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'phone_test.dart';

/// A server's page, its files and its tunnels.
Future<void> pages(WidgetTester tester) async {
  await begin(tester);
  final look = tester.platformDispatcher;
  Future<void> light(String name) async {
    look.platformBrightnessTestValue = Brightness.light;
    await shot(tester, name);
    look.platformBrightnessTestValue = Brightness.dark;
    await settle(tester, 200);
  }

  Future<void> tap(Finder what) async {
    await see(tester, what);
    await settle(tester, 450);
    // A finger would scroll to it first.
    if (what.hitTestable().evaluate().isEmpty) await tester.ensureVisible(what.last);
    await settle(tester, 50);
    await tester.tap(what.last);
    await settle(tester, 550);
  }

  Future<void> tapText(String text) => tap(find.text(text));
  Future<void> tapSign(String says) => tap(find.bySemanticsLabel(says));
  Finder field([int at = 0]) => find.byType(CupertinoTextField).at(at);

  await tapText('Use Without an Account');
  await see(tester, find.text('Make a master password'));
  await noFace(tester);
  for (final one in [find.byType(CupertinoTextField).first, find.byType(CupertinoTextField).last]) {
    await type(tester, one, 'correct horse battery');
  }
  await tester.tap(find.text('Make It'));
  await until(tester, () => core.vault.unlocked, 'the vault to open');
  final server = await connect(tester, keep: true);

  Future<String> run(String script) async {
    final before = server.blocks.length;
    rs.termRun(id: server.id, text: script);
    await until(tester, () => server.blocks.length > before && server.blocks.last.phase == rs.BlockPhase.done && server.frame!.atPrompt, '“$script” to end');
    return (rs.termBlockText(id: server.id, block: server.blocks.last.id) ?? '').trim();
  }

  await run(
    r'''mkdir -p site/logs site/empty && cd site && printf 'server {\n  listen 80;\n  server_name shop.test;\n\n  location / {\n    proxy_pass http://127.0.0.1:3000;\n  }\n}\n' > shop.conf''',
  );
  await run(
    r'''printf 'import os\n\n# Says hello to a visitor.\ndef hello(name: str) -> str:\n    greeting = "Hello, " + name\n    return greeting * 2\n\n\nif __name__ == "__main__":\n    print(hello(os.environ["USER"]))\n' > app.py; ln -s shop.conf current; seq 1 1500000 > big.txt; truncate -s 300M huge.log; touch .hidden''',
  );
  await run(
    'echo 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 | base64 -d > dot.png',
  );

  CodeLineEditingController code() => tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!;
  Future<void> toServer() async {
    await tapText('Servers');
    await tapText('shop-prod');
    await see(tester, find.text('Tunnels'));
  }

  Future<void> toSite() async {
    await toServer();
    await tapText('Files');
    await see(tester, find.text('site'));
    await tapText('site');
    await see(tester, find.text('shop.conf'));
  }

  await part(tester, 'its page, and folders', () async {
    await toServer();
    await see(tester, find.text('Open now'));
    await shot(tester, '60-server');
    await light('60-server-light');

    await tapText('Files');
    await see(tester, find.text('site'));
    await shot(tester, '61-files');
    await tapText('site');
    await see(tester, find.text('shop.conf'));
    await shot(tester, '62-folder');
    await light('62-folder-light');
    await tapText('empty');
    await see(tester, find.text('This folder is empty.'));
    await tapSign('Back');
  });

  await part(tester, 'find in the folder', () async {
    await toSite();
    await tapSign('Find in this folder');
    await type(tester, field(), 'app');
    await until(tester, () => find.text('shop.conf').evaluate().isEmpty && find.text('app.py').evaluate().isNotEmpty, 'only the one that fits');
    await shot(tester, '63-find');
    await tapSign('Close search');
  });

  await part(tester, 'too big, and a picture', () async {
    await toSite();
    await tapText('huge.log');
    await see(tester, find.textContaining('Up to 200 MB'));
    await settle(tester, 4500);
    await tapText('dot.png');
    await see(tester, find.byType(Image));
    await shot(tester, '64-picture');
    await tapSign('Close');
  });

  await part(tester, 'a big file', () async {
    await toSite();
    await tapText('big.txt');
    await see(tester, find.byType(BigText));
    await settle(tester, 500);
    final state = tester.state<BigTextState>(find.byType(BigText)), doc = state.doc;
    expect(doc.state.lines, 1500001);
    await shot(tester, '64-big');
    await light('64-big-light');
    final corner = tester.getTopLeft(find.byType(BigText));
    // The middle of a letter: the line numbers take seven of them.
    Offset at(int row, double column) => corner + Offset(16 + doc.cell * (7 + column), 6 + doc.lineHeight * (row + .5));

    // A tap puts the cursor there, and the keyboard types there.
    await tester.tapAt(at(3, 5));
    await settle(tester, 1200);
    expect((doc.state.cursorLine, doc.state.cursorChar), (3, 1));
    keyed(state, 'x');
    keyed(state, '\n');
    keyed(state, 'y');
    await settle(tester, 300);
    expect(find.textContaining('not saved'), findsOneWidget);
    // Backspace takes away one of the two letters that are always there.
    state.updateEditingValue(const TextEditingValue(text: '\u200b', selection: TextSelection.collapsed(offset: 1)));
    keyed(state, 'zz');
    await settle(tester, 300);
    await shot(tester, '64-big-typing');

    // Holding picks a word. Its handle pulls it longer.
    await tester.longPressAt(at(9, .5));
    await settle(tester, 700);
    expect(doc.state.selectedBytes, 1);
    expect(find.text('Copy'), findsOneWidget);
    final hand = await tester.startGesture(at(9, 1) + Offset(doc.cell * .5, doc.lineHeight * .5 + 4));
    for (var i = 0; i < 8; i++) {
      await hand.moveBy(Offset(0, doc.lineHeight / 4));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await hand.up();
    await settle(tester, 700);
    expect((doc.state.fromLine, doc.state.toLine), (9, 11));
    await shot(tester, '64-big-picked');
    await tapText('Cut');
    await until(tester, () => doc.state.lines == 1500000, 'the cut');
    doc.undo();
    await settle(tester, 300);
    expect(doc.state.lines, 1500002);

    // The bar at the side goes through all of it.
    state.file.focus.unfocus();
    await settle(tester, 900);
    doc.vertical.jumpTo(0);
    await settle(tester, 200);
    final box = tester.getRect(find.byType(BigText));
    final bar = await tester.startGesture(box.topRight + const Offset(-6, 20));
    for (var i = 0; i < 30; i++) {
      await bar.moveBy(Offset(0, box.height / 28));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await bar.up();
    await settle(tester, 400);
    expect(doc.vertical.position.extentAfter, 0);
    await shot(tester, '64-big-end');

    await tapText('Save');
    await until(tester, () => find.textContaining('not saved').evaluate().isEmpty, 'the save');
    await tapSign('Close');
    final said = await run('head -5 big.txt | tr "\\n" " "; wc -l < big.txt; tail -1 big.txt');
    expect(said.split(RegExp(r'\s+')), ['1', '2', '3', '4x', 'zz', '1500001', '1500000']);
  });

  await part(tester, 'a file: change and save it', () async {
    await toSite();
    await tapText('shop.conf');
    await see(tester, find.byType(CodeEditor));
    await settle(tester, 500);
    await shot(tester, '65-editor');
    tester.widget<CodeEditor>(find.byType(CodeEditor)).focusNode!.requestFocus();
    await settle(tester, 1200);
    code().selection = const CodeLineSelection.collapsed(index: 1, offset: 11);
    code().replaceSelection('80');
    await settle(tester, 300);
    expect(find.textContaining('not saved'), findsOneWidget);
    await shot(tester, '66-typing');
    await tapSign('Undo');
    expect(code().text, contains('listen 80;'));
    await settle(tester, 600);
    expect(tester.widget<CodeEditor>(find.byType(CodeEditor)).focusNode!.hasFocus, isTrue, reason: 'the keyboard stays');
    await tapSign('Redo');
    expect(code().text, contains('listen 8080;'));
    await tapText('Save');
    await until(tester, () => find.textContaining('not saved').evaluate().isEmpty, 'it to be saved');
    expect(await run('grep -c "listen 8080;" shop.conf'), '1');

    await run('sleep 1; echo "# from elsewhere" >> shop.conf');
    code().replaceSelection('1');
    await tapText('Save');
    await see(tester, find.text('It changed on the server'));
    await shot(tester, '67-changed-there');
    await tapText('Keep Editing');
    expect(await run('grep -c elsewhere shop.conf'), '1');
    await tapSign('Close');
    await see(tester, find.text('Close Without Saving'));
    await shot(tester, '68-not-saved');
    await tapText('Close Without Saving');
    await until(tester, () => find.byType(CodeEditor).evaluate().isEmpty, 'the editor to close');
    expect(await run('grep -c elsewhere shop.conf'), '1');
  });

  await part(tester, 'code in colour', () async {
    await toSite();
    await tapText('app.py');
    await see(tester, find.byType(CodeEditor));
    await settle(tester, 600);
    await shot(tester, '69-code');
    await light('69-code-light');
    await tapSign('Close');
  });

  await part(tester, 'make, rename, copy, delete', () async {
    await toSite();
    await tapSign('New file or folder');
    await shot(tester, '70-new');
    await tapText('New File');
    await type(tester, field(), 'todo.txt');
    await tapText('Make File');
    await see(tester, find.byType(CodeEditor));
    code().text = 'buy milk';
    await tapText('Save');
    await until(tester, () => find.textContaining('not saved').evaluate().isEmpty, 'it to be saved');
    await tapSign('Close');
    Future<void> hold(String name) async {
      await see(tester, find.text(name));
      await settle(tester, 400);
      await holdOn(tester, find.text(name));
      await settle(tester, 500);
    }

    await hold('todo.txt');
    await shot(tester, '71-hold');
    await tapText('Rename');
    await type(tester, field(), "ada's list.txt");
    await tapText('Rename');
    await see(tester, find.text("ada's list.txt"));
    await hold("ada's list.txt");
    await tapText('Copy');
    await tapSign('New file or folder');
    await tapText('Paste “ada\'s list.txt” Here');
    await see(tester, find.text("ada's list copy.txt"));
    expect(await run('cat *copy.txt'), 'buy milk');
    await hold('logs');
    await tapText('Copy');
    await tapSign('New file or folder');
    await tapText('Paste “logs” Here');
    await see(tester, find.text('logs copy'));
    await settle(tester, 3500);
    await hold("ada's list.txt");
    await tapText('Delete');
    await shot(tester, '72-delete');
    await tapText('Delete');
    await until(tester, () => find.text("ada's list.txt").evaluate().isEmpty, 'it to go');
    expect(await run('ls'), isNot(contains("list.txt'")));
  });

  await part(tester, "the server's own files, as root", () async {
    await toServer();
    await tapText('Files');
    await see(tester, find.text('site'));
    await tap(find.text('shop-prod').first);
    await tapText('etc');
    await tapSign('Find in this folder');
    // Not the whole name: the box would then hold the same words as the row.
    await type(tester, field(), 'mot');
    await tapText('motd');
    await see(tester, find.byType(CodeEditor));
    code().text = 'Hello from the phone.\n';
    await tapText('Save');
    await see(tester, find.text('Do It as Root'));
    await shot(tester, '73-as-root');
    await tapText('Do It as Root');
    await see(tester, find.text('Your password on shop-prod'));
    await type(tester, field(), 'wrong');
    await tapText('Go On');
    await see(tester, find.textContaining('That was not it'), seconds: 30);
    await shot(tester, '74-its-password');
    await type(tester, field(), 'lovelace');
    await tapText('Go On');
    await until(tester, () => find.textContaining('not saved').evaluate().isEmpty, 'it to be saved as root');
    expect(await run('cat /etc/motd'), 'Hello from the phone.');
    await tapSign('Close');
  });

  await part(tester, 'a tunnel', () async {
    await toServer();
    await tapText('Tunnels');
    await shot(tester, '75-tunnels');
    await tapText('New Tunnel');
    await type(tester, field(), '22');
    await type(tester, field(1), 'Its SSH');
    await shot(tester, '76-new-tunnel');
    await tapText('Open Tunnel');
    await until(tester, () => core.library.forwards.any((rule) => rule.active), 'the tunnel to open');
    final through = await Socket.connect('127.0.0.1', core.library.forwards.single.bindPort);
    final hello = through.first;
    await until(tester, () => true, 'nothing');
    expect(String.fromCharCodes(await hello), startsWith('SSH-2.0'));
    through.destroy();
    await shot(tester, '77-tunnel');
    await tester.tap(find.byType(CupertinoSwitch));
    await until(tester, () => !core.library.forwards.single.active, 'the tunnel to shut');
  });
}
