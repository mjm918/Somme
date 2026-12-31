import 'dart:io';

import 'package:flutter/material.dart' show SelectableText;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/automations/automations_model.dart';
import 'package:somme/features/board/board_model.dart';
import 'package:somme/features/board/board_tab.dart';
import 'package:somme/features/secrets/secrets_model.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/automations.dart' as au;
import 'package:somme/src/rust/api/editor.dart' as ed;
import 'package:somme/src/rust/api/secrets.dart' as rs;

import 'fake_agent.dart';
import 'support.dart';

/// What an agent adds over MCP: servers, secrets and an automation, each
/// after the user says yes, and a board in a new tab. Nothing it adds takes
/// the keyboard, runs by itself, or shows a secret's value.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('an agent adds things', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-agent-adds');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    final term = core.work.termTabs.first.pane;
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 30, why: 'the shell prompt');
    core.settings.set({'agentAccess': true, 'guardRules': <Object>[]});
    await waitUntil(tester, () => File('${core.info.dataDir}/agents/mcp.sock').existsSync(), why: 'agents to be let in');
    final agent = await FakeAgent.connect(core.info.dataDir, name: 'claude-code');
    addTearDown(agent.close);
    expect(await agent.tools(), containsAll(['add_hosts', 'add_secrets', 'add_automation', 'add_board', 'format_guide']));

    step('a board opens behind, with no password needed');
    expect((await agent.call('format_guide', {'what': 'board'})).text, contains('- sticky:'));
    final front = core.work.active;
    final drawn = await agent.call('add_board', {
      'name': 'Release flow',
      'items': [
        {'id': 't', 'kind': 'text', 'x': 0, 'y': -90, 'text': 'How a release goes', 'bold': true, 'fontSize': 28, 'w': 520},
        {'id': 'a', 'kind': 'shape', 'shape': 'ellipse', 'x': 0, 'y': 0, 'text': 'Tag pushed'},
        {'id': 'b', 'kind': 'shape', 'shape': 'diamond', 'x': 250, 'y': -15, 'text': 'Tests pass?'},
        {'id': 'c', 'kind': 'shape', 'x': 520, 'y': 0, 'text': 'Build the apps'},
        {'kind': 'arrow', 'from': 'a', 'to': 'b'},
        {'kind': 'arrow', 'from': 'b', 'to': 'c', 'text': 'yes'},
        {'id': 'n', 'kind': 'sticky', 'x': 245, 'y': 150, 'text': 'Red checks stop it here'},
        {'id': 'm', 'kind': 'mind', 'x': 0, 'y': 420, 'text': 'After'},
        {'id': 'm1', 'kind': 'mind', 'parent': 'm', 'text': 'Notes'},
        {'id': 'm2', 'kind': 'mind', 'parent': 'm', 'text': 'Clean up'},
      ],
    });
    expect(drawn.failed, isFalse, reason: drawn.text);
    expect(drawn.text, contains('10 things'));
    final tab = core.work.tabs.whereType<BoardTab>().single;
    expect(core.work.active, front, reason: 'the user may be typing in front');
    expect(tab.title, 'Release flow');
    expect(tab.dirty, isFalse);
    expect(tab.path, endsWith('/scratch/Release flow.board'));
    expect(tab.board.items.where((i) => i.kind == ItemKind.arrow).length, 2);
    await waitFor(tester, find.textContaining('claude-code 1.0 drew the board'));
    await shot(tester, 'a1-board-behind');
    core.work.show(tab);
    await settle(tester, 900);
    await shot(tester, 'a2-board');
    // The file is a board that opens again as it was.
    final again = Board.parse((await ed.editorRead(disk: 0, path: tab.path!, kind: ed.TextKind.whole, sudo: false)).text);
    expect(again.items.length, 10);
    // One that can't be read is refused, and no tab is left.
    final bad = await agent.call('add_board', {
      'name': 'Broken',
      'items': [
        {'id': 'a', 'kind': 'text', 'text': 'x'},
        {'kind': 'arrow', 'from': 'a', 'to': 'gone'},
      ],
    });
    expect(bad.failed, isTrue);
    expect(bad.text, contains('"gone"'));
    expect(core.work.tabs.whereType<BoardTab>().length, 1);
    core.work.show(front!);
    await settle(tester);

    const host = {
      'name': 'web-1',
      'address': '10.0.0.5',
      'user': 'deploy',
      'password': 'pw-do-not-show-1',
      'group': 'Prod',
      'tags': ['web'],
    };
    step('locked: nothing else is added');
    final locked = await agent.call('add_hosts', {
      'hosts': [host],
    });
    expect(locked.failed, isTrue);
    expect(locked.text, contains('locked'));
    expect(await core.vault.setup('a test master password', remember: false), isNull);
    await waitUntil(tester, () => secretStore.loaded, why: 'the secrets to read');
    // The board waited for the vault, and is kept in Somme from now on.
    await waitUntil(tester, () => tab.kept?.allSaved ?? false, why: 'the board to be kept');
    expect(tab.title, 'Release flow');
    expect(
      (await agent.call('add_board', {
        'name': 'Second one',
        'items': [
          {'id': 'a', 'kind': 'sticky', 'x': 0, 'y': 0, 'text': 'Drawn by an agent'},
        ],
      })).failed,
      isFalse,
    );
    final second = core.work.tabs.whereType<BoardTab>().last;
    await waitUntil(tester, () => second.kept?.allSaved ?? false, why: 'the second board to be kept at once');
    expect(second.title, 'Second one');
    expect(second.losesOnClose, isFalse);

    step('servers: no, then yes');
    const askHosts = 'Add 2 servers?';
    final both = {
      'hosts': [
        host,
        {'name': 'db-1', 'address': 'db.example.test', 'port': 2200, 'user': 'admin'},
      ],
    };
    final no = agent.call('add_hosts', both);
    await waitFor(tester, find.text(askHosts));
    expect(find.text('claude-code 1.0 asks.'), findsOneWidget);
    await shot(tester, 'a3-ask-servers');
    // Return says no, so nothing is added by a key typed at the wrong time.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    final refused = await no;
    expect(refused.failed, isTrue);
    expect(refused.text, contains('said no'));
    await settle(tester);
    expect(core.library.hosts, isEmpty);
    final yes = agent.call('add_hosts', both);
    await waitFor(tester, find.text(askHosts));
    expect(find.textContaining('pw-do-not-show'), findsNothing);
    await tester.tap(find.text('Allow'));
    final added = await yes;
    expect(added.failed, isFalse, reason: added.text);
    await waitUntil(tester, () => core.library.hosts.length == 2, why: 'the servers to show');
    final web = core.library.hosts.firstWhere((h) => h.label == 'web-1');
    expect((web.address, web.username), ('10.0.0.5', 'deploy'));
    expect((await agent.call('list_hosts', {})).text, contains('db.example.test'));
    core.work.go(Section.hosts);
    // web-1 is inside its group.
    await waitFor(tester, find.text('Prod'));
    expect(find.text('db-1'), findsOneWidget);
    await shot(tester, 'a4-servers');

    step('secrets: names shown, values never');
    core.work.go(Section.secrets);
    await settle(tester);
    final secrets = agent.call('add_secrets', {
      'project': 'wren',
      'environments': ['staging'],
      'agents_may_ask': true,
      'secrets': [
        {'name': 'API_KEY', 'value': 'sk-do-not-show-2', 'note': 'from the dashboard'},
        {'name': 'DB_URL', 'value': 'postgres://do-not-show-3'},
      ],
    });
    await waitFor(tester, find.text('Add 2 secrets to wren · Staging?'));
    expect(find.textContaining('do-not-show', findRichText: true), findsNothing);
    await shot(tester, 'a5-ask-secrets');
    await tester.tap(find.text('Allow'));
    final kept = await secrets;
    expect(kept.failed, isFalse, reason: kept.text);
    expect(kept.text, isNot(contains('do-not-show')));
    await waitUntil(tester, () => secretStore.all.length == 2, why: 'the secrets to show');
    final key = secretStore.all.firstWhere((s) => s.name == 'API_KEY');
    expect(await rs.secretValue(id: key.id), 'sk-do-not-show-2');
    expect((await agent.call('list_secrets', {})).text, contains('API_KEY'));

    step('an automation: shown whole, and stopped until it is read');
    expect((await agent.call('format_guide', {'what': 'automation'})).text, contains('- command:'));
    core.work.go(Section.automations);
    await settle(tester);
    final flow = agent.call('add_automation', {
      'name': 'Disk check',
      'description': 'Looks at the disk of web-1 every hour.',
      'schedule': '0 * * * *',
      'steps': [
        {
          'id': 'check',
          'type': 'command',
          'label': 'Look at the disk',
          'hosts': {
            'names': ['web-1'],
          },
          'command': 'df -h /',
        },
        {
          'id': 'clean',
          'type': 'command',
          'label': 'Clear old files',
          'hosts': {
            'names': ['web-1'],
          },
          'command': 'rm -rf /var/tmp/old # ${'long ' * 300}THE-END',
        },
        {'id': 'tell', 'type': 'notify', 'title': 'Disk', 'body': 'Could not look'},
      ],
      'lines': [
        {'from': 'check', 'to': 'clean'},
        {'from': 'check', 'to': 'tell', 'port': 'failed'},
      ],
    });
    await waitFor(tester, find.text('Add the automation “Disk check”?'));
    // All of it is there to scroll to: a long step can't push the end away.
    expect(find.byWidgetPredicate((w) => w is SelectableText && (w.data ?? '').contains('THE-END')), findsOneWidget);
    await shot(tester, 'a6-ask-automation');
    await tester.tap(find.text('Allow'));
    final made = await flow;
    expect(made.failed, isFalse, reason: made.text);
    await waitUntil(tester, () => automations.saved.length == 1, why: 'the automation to show');
    final saved = automations.saved.single;
    expect(saved.flow.agents, isFalse, reason: 'the user lets agents run it, not the agent');
    expect(au.autoProblems(document: saved.flow.encode()).join(), contains('Looks right'));
    expect((await agent.call('list_automations', {})).text, contains('has not let agents run'));
    await waitFor(tester, find.text('Disk check'));
    await tester.tap(find.text('Disk check').first);
    await settle(tester, 900);
    await shot(tester, 'a7-automation');

    step('no value is anywhere on disk in plain text');
    for (final f in Directory(core.info.dataDir).listSync(recursive: true).whereType<File>()) {
      final String text;
      try {
        text = String.fromCharCodes(f.readAsBytesSync());
      } on FileSystemException {
        continue;
      }
      expect(text.contains('do-not-show'), isFalse, reason: f.path);
    }
  });
}
