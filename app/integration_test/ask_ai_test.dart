// A question typed after `>` in a terminal's command box comes back as a
// command. The LLM is a stand-in on this computer.
//
//   flutter drive -d macos --profile --driver test_driver/integration_test.dart \
//     --target integration_test/ask_ai_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/terminal/ask_ai.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/ai.dart' as ai;
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'fake_ai.dart';
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a question after > gets a command', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-ask');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A left-over temp folder is fine.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.isNotEmpty, why: 'the first terminal');
    core.settings.set({'motion': 'off'});
    final term = core.work.pane!;
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 90, why: 'the first prompt');
    await settle(tester, 1000);

    String boxText() => tester.widget<TextField>(field('Run a command')).controller!.text;
    Future<void> type(String text) async {
      await fill(tester, 'Run a command', text);
      await settle(tester, 300);
    }

    int done() => term.blocks.where((b) => !b.startup && b.phase == rs.BlockPhase.done).length;
    Future<void> enter() => press(tester, LogicalKeyboardKey.enter);

    Future<void> ran(int before, String why) async {
      await waitUntil(tester, () => done() > before && (term.frame?.atPrompt ?? false), seconds: 40, why: why);
      await settle(tester, 300);
    }

    // Something on screen the model must never be sent.
    var before = done();
    await type('echo PRIVATE-OUTPUT-4471');
    expect(boxText(), 'echo PRIVATE-OUTPUT-4471', reason: 'the box took the typed text');
    await enter();
    expect(boxText(), '', reason: 'Enter reached the box');
    await ran(before, 'the echo to finish');

    // Without AI, > is what it always was: no sign of asking.
    expect(askAi.ready, isFalse);
    await type('>how much disk is free');
    expect(find.text('Run as shell'), findsNothing);
    expect(find.text('Ask AI'), findsNothing);
    await type('');

    // An LLM on this computer, and AI on.
    final fake = await FakeAi.start();
    addTearDown(fake.stop);
    final provider = ai.aiAddProvider();
    ai.aiSetProvider(id: provider, name: 'Tiny', baseUrl: '${fake.address}/v1', model: 'tiny-2');
    core.settings.set({
      'ai': {'on': true},
    });
    await waitUntil(tester, () => askAi.ready, seconds: 20, why: 'asking to be ready');
    expect(askAi.model, 'tiny-2');
    await settle(tester, 300);
    expect(find.text('Ask AI'), findsOneWidget);
    await shot(tester, 'ask-1-empty-box');

    // A question shows what Enter and Esc do, and what leaves this computer.
    await type('>how much disk is free');
    expect(find.text('Ask'), findsOneWidget);
    expect(find.text('Run as shell'), findsOneWidget);
    expect(find.textContaining('tiny-2 gets your question'), findsOneWidget);
    await shot(tester, 'ask-2-typing');

    // Esc: the line is for the shell after all.
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('Run as shell'), findsNothing);
    expect(boxText(), '>how much disk is free');
    await type('');

    // The answer only looks, so Enter may run it.
    fake.answers.add('```bash\ndf -h\n```');
    before = done();
    await type('>how much disk is free');
    await enter();
    await waitFor(tester, find.byKey(const Key('ask-script')));
    expect(tester.widget<Text>(find.byKey(const Key('ask-script'))).data, 'df -h');
    expect(find.text('Only looks. Changes nothing.'), findsOneWidget);
    expect(find.text('how much disk is free'), findsOneWidget);
    expect(boxText(), '');
    expect(done(), before, reason: 'nothing ran by itself');
    await shot(tester, 'ask-3-safe-answer');

    // What was sent: the rules, where it runs and the question. Never the screen.
    final sent = fake.chats.last;
    final messages = (sent['messages'] as List).cast<Map<String, dynamic>>();
    final said = messages.map((m) => '${m['content']}').join('\n');
    expect(said, contains('Question: how much disk is free'));
    expect(said, contains('System: '));
    expect(said, contains('Shell: '));
    expect(said, contains('Folder: ~'), reason: 'the home folder is written short');
    expect(said, isNot(contains('PRIVATE-OUTPUT-4471')));
    expect(said, isNot(contains(Platform.environment['USER'] ?? 'no-user-name')), reason: "the user's name stays out of the folder");

    await enter();
    await ran(before, 'df -h to run');
    expect(term.blocks.last.command, 'df -h');
    expect(find.byKey(const Key('ask-card')), findsNothing);

    // From here on, in a folder of the test's own.
    before = done();
    await type('cd ${dir.path}');
    await enter();
    await ran(before, 'the cd to finish');

    // A command that changes things: Enter puts it in the box, and runs nothing.
    fake.answers.add('rm -rf no-such-folder-4471');
    before = done();
    await type('>delete the build folder');
    await enter();
    await waitFor(tester, find.byKey(const Key('ask-script')));
    expect(find.text('Deletes files. Read it before you run it.'), findsOneWidget);
    expect(find.text('Enter never runs this one.'), findsOneWidget);
    await shot(tester, 'ask-4-risky-answer');
    // The follow-up question came with the one before it.
    final second = (fake.chats.last['messages'] as List).map((m) => '${(m as Map)['content']}').join('\n');
    expect(second, contains('Question: how much disk is free'));
    expect(second, contains('df -h'));
    expect(second, contains('Question: delete the build folder'));
    await enter();
    expect(boxText(), 'rm -rf no-such-folder-4471');
    expect(done(), before, reason: 'a command that deletes never runs on Enter');
    expect(find.byKey(const Key('ask-card')), findsNothing);
    await type('');

    // Tab puts a safe answer in the box too.
    fake.answers.add('ls -la');
    await type('>list the files here');
    await enter();
    await waitFor(tester, find.byKey(const Key('ask-script')));
    await press(tester, LogicalKeyboardKey.tab);
    expect(boxText(), 'ls -la');
    await type('');

    // The model has no command: its words show, with nothing to run.
    fake.answers.add('# A command cannot tell you that.');
    await type('>what is the meaning of life');
    await enter();
    await waitFor(tester, find.text('A command cannot tell you that.'));
    expect(find.byKey(const Key('ask-script')), findsNothing);
    expect(find.text('Run'), findsNothing);
    await shot(tester, 'ask-5-no-command');
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('ask-card')), findsNothing);

    // The Run button on a changing command runs it: the click is the yes.
    fake.answers.add('touch ask-test-made-this');
    before = done();
    await type('>make an empty file named ask-test-made-this');
    await enter();
    await waitFor(tester, find.byKey(const Key('ask-script')));
    expect(find.text('Changes things. Read it before you run it.'), findsOneWidget);
    await tester.tap(find.text('Run'));
    await ran(before, 'the touch to run');
    expect(term.blocks.last.command, 'touch ask-test-made-this');

    // The question comes back with Up, like a command.
    await tester.tap(field('Run a command'));
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowUp);
    await shot(tester, 'ask-6-history');
    await press(tester, LogicalKeyboardKey.escape);
    await type('');

    // Turned off in Settings, > is plain again.
    core.settings.set({
      'ai': {'ask': false},
    });
    await waitUntil(tester, () => !askAi.ready, seconds: 20, why: 'asking to turn off');
    await type('>how much disk is free');
    expect(find.text('Run as shell'), findsNothing);
    await type('');
  });
}
