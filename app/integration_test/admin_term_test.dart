// A terminal with administrator rights. The system's sudo asks for the
// password in the terminal; here a stand-in asks, since a test has no real
// password to give. The LLM is a stand-in on this computer too.
//
//   flutter drive -d macos --profile --driver test_driver/integration_test.dart \
//     --target integration_test/admin_term_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/notes/floating_notes.dart';
import 'package:somme/features/terminal/ask_ai.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/ai.dart' as ai;
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'fake_ai.dart';
import 'support.dart';

/// Asks for a password like sudo, then runs the command as the same user.
const _fakeSudo = r'''#!/bin/sh
printf 'Password:'
stty -echo
IFS= read -r pass
stty echo
printf '\n'
if [ "$pass" != "open sesame" ]; then
  echo 'Sorry, try again.'
  exit 1
fi
while [ "${1#-}" != "$1" ]; do shift; done
exec "$@"
''';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a terminal with administrator rights', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-admin');
    addTearDown(() {
      rs.termTestSudo();
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A left-over temp folder is fine.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.isNotEmpty, why: 'the first terminal');
    core.settings.set({'motion': 'off', 'confirmCloseTab': false});
    final work = core.work;
    final first = work.pane!;
    await waitUntil(tester, () => first.frame?.atPrompt ?? false, seconds: 90, why: 'the first prompt');
    await settle(tester, 800);
    expect(first.admin, isFalse);
    expect(find.byKey(const Key('admin-band')), findsNothing);

    final sudo = File('${dir.path}/fake-sudo')..writeAsStringSync(_fakeSudo);
    Process.runSync('chmod', ['755', sudo.path]);
    rs.termTestSudo(program: sudo.path);
    final home = Directory('${dir.path}/work')..createSync();

    // A wrong password: no shell. What sudo said stays to read.
    final refused = work.openAdmin(dir: home.path)!;
    await waitUntil(tester, () => refused.pane.frame?.status == rs.StatusKind.connected, seconds: 30, why: 'the admin terminal to start');
    await settle(tester, 1200);
    expect(refused.pane.frame!.showsBlocks, isFalse, reason: 'the password question shows at once, on the plain screen');
    rs.termSend(id: refused.pane.id, bytes: utf8.encode('wrong\r'));
    await waitUntil(tester, () => refused.pane.frame?.status == rs.StatusKind.closed, seconds: 30, why: 'the refused terminal to close');
    await shot(tester, 'admin-1-refused');
    work.close(refused);
    await settle(tester, 400);

    // The right one: the band, the mark on the tab, root's # in the box.
    final tab = work.openAdmin(dir: home.path)!;
    final term = tab.pane;
    expect(term.admin, isTrue);
    await waitUntil(tester, () => term.frame?.status == rs.StatusKind.connected, seconds: 30, why: 'the admin terminal to start');
    await settle(tester, 1200);
    expect(find.byKey(const Key('admin-band')), findsOneWidget);
    expect(find.text('Commands here can change the whole computer.'), findsOneWidget);
    expect(term.frame!.admin, isTrue);
    expect(term.frame!.atPrompt, isFalse);
    await shot(tester, 'admin-2-password');
    // While the password is asked, a script from elsewhere goes nowhere:
    // typed into the question, the right password after it would be wrong.
    expect(term.run('echo sneaked-in'), isFalse);
    term.insert('echo sneaked-in');
    await settle(tester, 400);
    rs.termSend(id: term.id, bytes: utf8.encode('open sesame\r'));
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 60, why: "the administrator's prompt");
    await settle(tester, 800);
    expect(term.frame!.showsBlocks, isTrue);
    expect(find.byIcon(LucideIcons300.hash), findsOneWidget);
    expect(find.text('Administrator'), findsWidgets);
    expect(rs.termHistory(id: term.id), isEmpty, reason: 'nothing typed is kept, so the password is in no history');
    await shot(tester, 'admin-3-prompt');

    int done() => term.blocks.where((b) => !b.startup && b.phase == rs.BlockPhase.done).length;
    String boxText() => tester.widget<TextField>(field('Run a command')).controller!.text;
    Future<void> type(String text) async {
      await fill(tester, 'Run a command', text);
      await settle(tester, 300);
    }

    // A command runs in a block, as in any terminal.
    var before = done();
    await type('echo as-admin');
    await press(tester, LogicalKeyboardKey.enter);
    await waitUntil(tester, () => done() > before && (term.frame?.atPrompt ?? false), seconds: 40, why: 'the echo to finish');
    expect(term.blocks.last.command, 'echo as-admin');

    // A script sent from elsewhere waits in the box: nothing runs here from a click.
    before = done();
    work.runInLast('echo from-a-snippet');
    await settle(tester, 600);
    expect(boxText(), 'echo from-a-snippet');
    expect(done(), before);
    await type('');
    // So does a note's Run button, and a snippet run from the side panel.
    runFromNote('echo from-a-note');
    await settle(tester, 600);
    expect(boxText(), 'echo from-a-note');
    expect(done(), before);
    await type('');
    expect(term.run('echo from-the-panel'), isFalse);
    await settle(tester, 600);
    expect(boxText(), 'echo from-the-panel');
    expect(done(), before);
    await type('');

    // An answer from AI never runs on Enter here, even one that only looks.
    final fake = await FakeAi.start();
    addTearDown(fake.stop);
    final provider = ai.aiAddProvider();
    ai.aiSetProvider(id: provider, name: 'Tiny', baseUrl: '${fake.address}/v1', model: 'tiny-2');
    core.settings.set({
      'ai': {'on': true},
    });
    await waitUntil(tester, () => askAi.ready, seconds: 20, why: 'asking to be ready');
    fake.answers.add('df -h');
    before = done();
    await type('>how much disk is free');
    await press(tester, LogicalKeyboardKey.enter);
    await waitFor(tester, find.byKey(const Key('ask-script')));
    expect(find.text('Enter never runs this one.'), findsOneWidget);
    expect(find.text('Runs with administrator rights. Read it before you run it.'), findsOneWidget);
    final sent = (fake.chats.last['messages'] as List).map((m) => '${(m as Map)['content']}').join('\n');
    expect(sent, contains('Rights: administrator'));
    await shot(tester, 'admin-4-ask');
    await press(tester, LogicalKeyboardKey.enter);
    expect(boxText(), 'df -h');
    expect(done(), before, reason: 'Enter put it in the box and ran nothing');
    await type('');

    // Pinned, it still does not come back by itself at the next start.
    work.togglePin(tab);
    work.togglePin(work.tabOf(first)!);
    await settle(tester, 800);
    final pins = await data.pinnedLoad();
    expect(pins.length, 1, reason: 'only the ordinary terminal is written down');

    // A new ordinary terminal does not start in root's folder or with its rights.
    final plain = work.openLocal()!;
    expect(plain.pane.admin, isFalse);
    await waitUntil(tester, () => plain.pane.frame?.atPrompt ?? false, seconds: 60, why: 'the plain prompt');
    expect(plain.pane.frame!.admin, isFalse);
    await settle(tester, 400);
    expect(find.byKey(const Key('admin-band')), findsNothing);
    await shot(tester, 'admin-5-plain-again');

    // Typing in all panes leaves the administrator's out, both ways: what
    // is typed there may be the password.
    work.show(tab);
    await settle(tester, 400);
    work.split(Axis.horizontal);
    await settle(tester, 800);
    expect(tab.panes.length, 2);
    final beside = tab.panes.firstWhere((p) => p != term);
    expect(beside.admin, isFalse);
    tab.toggleBroadcast();
    expect(tab.broadcast, isTrue);
    expect(tab.mirrors(term), isEmpty);
    expect(tab.mirrors(beside), isEmpty);
  });
}
