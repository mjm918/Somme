import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/features/terminal/terminal_view.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/terminal/term_controller.dart';
import 'package:somme/features/terminal/term_tab.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/app.dart' as api;
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'support.dart';

/// Terminals come back after Somme ends without being quit. It takes four
/// runs with one folder, an empty one at first. Each does the next part:
///
///     export SOMME_DATA_DIR=$(mktemp -d /tmp/somme-resume.XXXX)
///     for i in 1 2 3 4; do flutter test integration_test/resume_test.dart -d macos; done
///
/// A test's app is not quit at its end, so the first run ends as a crash
/// does, or as an update does with SOMME_RESUME_UPDATE=1. The second quits
/// at its end, and leaves nothing running.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final dir = Platform.environment['SOMME_DATA_DIR'];
  final notes = File('$dir/resume-test.txt');
  final part = dir == null
      ? 0
      : !notes.existsSync()
      ? 1
      : int.parse(notes.readAsLinesSync().first);
  Future<void> unlock(WidgetTester tester) async {
    core.work.go(Section.hosts);
    await waitFor(tester, find.text('Unlock'));
    await fill(tester, 'Master password', 'correct horse battery');
    await tester.tap(find.text('Unlock'));
  }

  bool done(TermController term, String command) =>
      (term.frame?.atPrompt ?? false) && term.blocks.any((block) => block.command == command && block.phase == rs.BlockPhase.done);
  String output(TermController term, String command) =>
      rs.termBlockText(id: term.id, block: term.blocks.lastWhere((block) => block.command == command).id) ?? '';
  Future<void> prompt(WidgetTester tester, TermController term) => waitUntil(tester, () => term.frame?.atPrompt ?? false, why: 'a prompt');
  Future<String> run(WidgetTester tester, TermController term, String command) async {
    term.run(command);
    await waitUntil(tester, () => done(term, command), why: command);
    return output(term, command);
  }

  const count = r'for i in $(seq 1 900); do echo tick $i; sleep 0.1; done';
  int ticks(TermController term) => 'tick '.allMatches(output(term, count)).length;

  testWidgets('terminals are open when Somme ends', skip: part != 1, (tester) async {
    await startRealApp();
    await tester.pumpWidget(SommeApp(testDir: dir!));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');

    step('a vault with a server');
    core.work.go(Section.hosts);
    await waitFor(tester, find.text('Welcome to Somme'));
    await fill(tester, 'Master password', 'correct horse battery');
    await fill(tester, 'Type it again', 'correct horse battery');
    await tester.tap(find.text('Make vault'));
    await waitUntil(tester, () => core.vault.unlocked, why: 'the vault to open');
    // Nothing listens on port 1, so connecting fails fast.
    await data.hostSave(
      draft: const data.HostDraft(label: 'nowhere', address: '127.0.0.1', port: 1, username: 'nobody', password: data.SecretChange.keep(), tags: []),
    );
    await waitUntil(tester, () => core.library.hosts.length == 1, why: 'the server');

    step('a command that goes on');
    final counter = core.work.termTabs.single;
    core.work.show(counter);
    await prompt(tester, counter.pane);
    expect(counter.pane.kept, isNotNull, reason: 'the shell goes on without Somme');
    counter.rename('Counter');
    final shell = (await run(tester, counter.pane, r'echo $$')).trim();

    step('a tab with a server, two shells and a program');
    final split = core.work.openLocal(dir: '/usr/share')!;
    final left = split.pane;
    await prompt(tester, left);
    await run(tester, left, 'export MARK=kept-value');
    core.work.split(Axis.horizontal);
    final right = split.pane;
    await prompt(tester, right);
    right.run('less /etc/services');
    await waitUntil(tester, () => right.frame?.altScreen ?? false, why: 'less');
    split.resize(split.root as PaneSplit, 0, 1, -.2);

    step('a server, and a pinned one in a folder');
    core.work.openHost(core.library.hosts.single);
    final pinned = core.work.openLocal(dir: '/usr/lib')!;
    await prompt(tester, pinned.pane);
    core.work.togglePin(pinned);
    core.work.show(split);
    counter.pane.run(count);
    await waitUntil(tester, () => counter.pane.blocks.last.command == count, why: 'the count');
    await settle(tester, 4500);
    notes.writeAsStringSync('2\n$shell\n${ticks(counter.pane)}\n');
    expect(File('$dir/open-tabs.json').readAsStringSync(), isNot(contains('nowhere')), reason: 'names of servers are in the vault only');
    await shot(tester, 'resume-1-before');
    // As a restart for an update does, when asked. Else the app just ends.
    if (Platform.environment['SOMME_RESUME_UPDATE'] == '1') {
      core.work.back.save();
      await api.shutdown(keepTerminals: true);
    }
  });

  testWidgets('and are back in the next one', skip: part != 2, (tester) async {
    final [_, shell, had, ...] = notes.readAsLinesSync();
    await startRealApp();
    final clock = Stopwatch()..start();
    await tester.pumpWidget(SommeApp(testDir: dir!));
    await waitUntil(tester, () => core.work.termTabs.length == 3, why: 'three tabs');
    step('the tabs are back after ${clock.elapsedMilliseconds} ms');
    final [pinned, counter, split] = core.work.termTabs.toList();
    expect(pinned.pinned, isTrue);
    expect(counter.title, 'Counter');
    expect(core.work.active, split, reason: 'the tab in front is in front');
    final node = split.root as PaneSplit;
    expect(node.axis, Axis.horizontal);
    expect(node.parts.first, closeTo(.3, .01));

    // Typing works at once, with no click first.
    bool hasKeys() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TerminalView>()?.term == split.pane;
    step('keys go to ${FocusManager.instance.primaryFocus}, ${WidgetsBinding.instance.lifecycleState}');
    await waitUntil(tester, hasKeys, why: 'the keyboard');

    step('the count went on');
    await waitUntil(tester, () => counter.pane.blocks.lastOrNull?.command == count, why: 'the count');
    final now = ticks(counter.pane);
    step('$had ticks before, $now now');
    expect(now, greaterThan(int.parse(had) + 10));
    await waitUntil(tester, () => ticks(counter.pane) > now + 5, why: 'more ticks');
    expect(counter.pane.blocks.first.command.trim().isEmpty || counter.pane.blocks.any((b) => b.command == r'echo $$'), isTrue);

    step('the shells know what they knew');
    final [left, right] = split.panes;
    await waitUntil(tester, () => right.frame?.altScreen ?? false, why: 'less');
    await settle(tester, 600);
    await shot(tester, 'resume-2-after');
    expect((await run(tester, left, r'echo $MARK; pwd')).trim(), 'kept-value\n/usr/share');
    expect(split.pane, right);
    rs.termText(id: right.id, text: 'q');
    await waitUntil(tester, () => right.frame?.atPrompt ?? false, why: 'less to end');
    expect((await run(tester, pinned.pane, 'pwd')).trim(), '/usr/lib');
    // A pipe that closes early must end its program, as in any shell.
    expect((await run(tester, left, r'yes | head -1; echo ${pipestatus[1]:-${PIPESTATUS[0]}}')).trim(), 'y\n141');

    step('the server waits for the vault');
    await unlock(tester);
    await waitUntil(tester, () => core.work.termTabs.length == 4, why: 'the server tab');
    expect(core.work.termTabs.map((tab) => tab.pane.label).toList(), ['Terminal', 'Terminal', 'Terminal', 'nowhere']);

    step('how long a new terminal takes');
    for (final keeps in [true, false, true, false]) {
      core.settings.set({'resumeTerminals': keeps});
      final times = <int>[];
      for (var i = 0; i < 4; i++) {
        final clock = Stopwatch()..start();
        final tab = core.work.openLocal(dir: '/usr/lib')!;
        await waitUntil(tester, () => tab.pane.frame?.atPrompt ?? false, why: 'a prompt');
        times.add(clock.elapsedMilliseconds);
        expect(tab.pane.kept != null, keeps);
        core.work.close(tab);
      }
      step('${keeps ? 'kept' : 'own '}: $times ms');
    }

    step('how long a lot of output takes');
    for (final keeps in [true, false, true, false]) {
      core.settings.set({'resumeTerminals': keeps});
      final tab = core.work.openLocal(dir: '/usr/lib')!;
      await prompt(tester, tab.pane);
      final clock = Stopwatch()..start();
      await run(tester, tab.pane, 'seq 1 1000000');
      step('${keeps ? 'kept' : 'own '}: ${clock.elapsedMilliseconds} ms');
      core.work.close(tab);
    }

    step('quitting ends them all');
    core.work.back.forget();
    await api.shutdown(keepTerminals: false);
    expect(File('$dir/open-tabs.json').existsSync(), isFalse);
    await waitUntil(tester, () => Process.runSync('kill', ['-0', shell]).exitCode != 0, why: 'the first shell to end');
    notes.writeAsStringSync('3\n');
  });

  testWidgets('only a pinned server is open when Somme ends', skip: part != 3, (tester) async {
    await startRealApp();
    await tester.pumpWidget(SommeApp(testDir: dir!));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the pinned terminal');
    expect(core.work.termTabs.single.pinned, isTrue, reason: 'after a quit only pinned ones come back');
    await unlock(tester);
    await waitUntil(tester, () => core.library.hosts.length == 1, why: 'the server');
    final server = core.work.openHost(core.library.hosts.single)!;
    core.work.togglePin(server);
    core.work.close(core.work.termTabs.firstWhere((tab) => tab != server));
    await settle(tester, 3000);
    notes.writeAsStringSync('4\n');
  });

  testWidgets('and is back, once', skip: part != 4, (tester) async {
    await startRealApp();
    await tester.pumpWidget(SommeApp(testDir: dir!));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'a terminal to type in');
    expect(core.work.termTabs.single.pane.local, isTrue);
    await settle(tester, 2500);
    expect(core.work.termTabs.length, 1);
    await unlock(tester);
    await waitUntil(tester, () => core.work.termTabs.length == 2, why: 'the server');
    await settle(tester, 2500);
    expect(core.work.termTabs.where((tab) => tab.pane.hostId != null).length, 1, reason: 'one tab for one server');
    expect((await data.pinnedLoad()).where((pin) => pin.hostId != null).length, 1);
    expect(core.work.active, isNull, reason: 'unlocking by hand takes no one off the page');
    core.work.back.forget();
    await api.shutdown(keepTerminals: false);
    notes.deleteSync();
  });
}
