import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/automations/automations_model.dart' hide Run;
import 'package:somme/features/notes/notes_model.dart';
import 'package:somme/features/secrets/secrets_model.dart';
import 'package:somme/phone/activity.dart';
import 'package:somme/features/terminal/term_controller.dart';
import 'package:somme/phone/library_page.dart';
import 'package:somme/phone/look.dart' show Tap;
import 'package:somme/phone/notes_page.dart' show NotePage;
import 'package:somme/phone/running.dart';
import 'package:somme/phone/small_term.dart';
import 'package:somme/phone/open_terms.dart';
import 'package:somme/phone/system.dart';
import 'package:somme/phone/terminal_page.dart';
import 'package:somme/src/rust/api/ai.dart' as ai;
import 'package:somme/src/rust/api/automations.dart' as au;
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/devices.dart' as dv;
import 'package:somme/src/rust/api/news.dart' as nw;
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'fake_ai.dart';
import 'phone_test.dart';

/// What is saved, search, what computers tell, and the choices.
Future<void> saved(WidgetTester tester) async {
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
  rs.termRun(id: server.id, text: 'echo beside');
  await until(tester, () => server.blocks.last.command == 'echo beside' && server.frame!.atPrompt, 'it to end');

  TermController withCommand(String command) => openTerms.all.firstWhere((term) => term.blocks.any((block) => block.command == command));
  Finder body() => find.byType(CustomScrollView).last;

  /// The page of the terminal in which a command ran.
  Future<void> openTerm(String command) async {
    openTermPage(tester.element(find.byType(LibraryPage, skipOffstage: false)), withCommand(command));
    await see(tester, find.byType(TerminalPage));
    await settle(tester, 1200);
  }

  await part(tester, 'the library', () async {
    await tapText('Library');
    await shot(tester, '80-library');
    await tapText('Notes');
    await tapText('New Note');
    await type(tester, field(), 'Before a release');
    await type(
      tester,
      field(1),
      '- [ ] Back up the database\n- [x] Tell the team\n\nRestart it after nginx, never before.\n\n\$ sudo systemctl restart shop-api',
    );
    await shot(tester, '81-note');
    await tapSign('pink');
    await until(tester, () => stickies.all.singleOrNull?.body.contains('nginx') ?? false, 'the note to be saved');
    await tapSign('Close');
    expect(stickies.all.single.color, 'pink');
    await stickies.save(newNote(body: 'The old logs are in /var/log/shop. Nobody reads them.', color: 'blue'));
    await stickies.save(newNote(title: 'Ports', body: '- 3000 the shop\n- 9000 its admin page', hosts: [core.library.hosts.single.id], color: 'yellow'));
    await tapSign('Back up the database');
    await until(tester, () => stickies.all.any((note) => note.body.startsWith('- [x] Back up')), 'the tick to be saved');
    await shot(tester, '82-notes');
    await light('82-notes-light');
  });

  await part(tester, 'secrets', () async {
    await tapText('Library');
    await tapText('Secrets');
    await tapText('Everywhere');
    await tapText('New Project');
    await type(tester, field(), 'shop-api');
    await tapText('Make Project');
    await tapSign('New secret');
    await type(tester, field(), 'DATABASE_URL');
    await type(tester, field(1), 'postgres://made-up');
    await shot(tester, '83-new-secret');
    await tapText('Save');
    await until(tester, () => secretStore.all.length == 1, 'the secret to be saved');
    await see(tester, find.text('DATABASE_URL'));
    await tapSign('Show DATABASE_URL');
    await see(tester, find.text('postgres://made-up'));
    await shot(tester, '84-secrets');
    await light('84-secrets-light');
    await tapSign('Hide DATABASE_URL');
    expect(find.text('postgres://made-up'), findsNothing);
  });

  await part(tester, 'snippets and keys', () async {
    await tapText('Library');
    await tapText('Snippets');
    await tapText('New Snippet');
    await type(tester, field(), 'Who am I');
    await type(tester, field(1), 'whoami');
    await tapText('Save');
    await see(tester, find.text('Who am I'));
    await shot(tester, '85-snippets');
    await tapSign('Back');
    await tapText('Keys');
    await shot(tester, '86-keys');
    await tapSign('Back');
    await shot(tester, '87-library-full');
  });

  await part(tester, 'search', () async {
    await tapSign('Search');
    await shot(tester, '88-search');
    await type(tester, field(), 'shop');
    await shot(tester, '89-found');
    await light('89-found-light');
    await type(tester, field(), 'deploy@10.0.0.9');
    await see(tester, find.text('Connect to 10.0.0.9'));
    await shot(tester, '90-address');
  });

  await part(tester, 'adding that server', () async {
    await tapText('Servers');
    await tapSign('Search');
    await type(tester, field(), 'deploy@10.0.0.9');
    await tapText('Add');
    await see(tester, find.text('Add a Server'));
    await type(tester, field(1), 'web-9');
    await shot(tester, '91-add');
    await light('91-add-light');
    await tapText('Only Save');
    await see(tester, find.text('Tunnels'));
    final added = core.library.hosts.firstWhere((host) => host.label == 'web-9');
    expect((added.address, added.port, added.username), ('10.0.0.9', 22, 'deploy'));
    await tapSign('Edit, copy or delete');
    await tapText('Edit');
    await type(tester, field(1), 'web-nine');
    await tapText('Save');
    await see(tester, find.text('web-nine'));
    expect(core.library.hosts.firstWhere((host) => host.id == added.id).keyId, added.keyId);
    await tapSign('Edit, copy or delete');
    await tapText('Delete');
    await shot(tester, '92-delete-server');
    await tapText('Delete');
    await until(tester, () => core.library.hosts.length == 1, 'the server to go');
  });

  await part(tester, 'a snippet on the server, and its notes', () async {
    await tapText('Servers');
    await shot(tester, '93-servers');
    await tapText('shop-prod');
    await see(tester, find.text('Ports'));
    await shot(tester, '94-server-full');
    final had = openTerms.all.length;
    await tapText('Run');
    await until(
      tester,
      () => openTerms.all.length > had && openTerms.all.first.blocks.any((block) => block.command == 'whoami' && block.phase == rs.BlockPhase.done),
      'the snippet to run',
      seconds: 40,
    );
    await shot(tester, '95-snippet-ran');
    expect(await data.keysList(), hasLength(1));
  });

  await part(tester, 'hold a command', () async {
    await openTerm('whoami');
    await holdOn(tester, find.text('whoami').first);
    await settle(tester, 500);
    await shot(tester, '96-hold-command');
    await tapText('Add to a Note');
    await see(tester, find.textContaining('whoami'));
    await shot(tester, '97-its-note');
    await tapSign('Close');
    // The page has to be gone before the one under it takes a finger.
    await until(tester, () => find.byType(NotePage).evaluate().isEmpty, 'the note to close');
    await settle(tester, 600);
    expect(stickies.all.where((note) => note.body.contains('whoami')), hasLength(1), reason: 'kept though nothing more was written');
    await holdOn(tester, find.text('whoami').first);
    await tapText('Save as Snippet');
    await see(tester, find.text('Save'));
    await tapSign('Close');
  });

  await part(tester, 'ask AI', () async {
    // An LLM on this phone: a test never reaches a real one.
    final fake = await FakeAi.start();
    addTearDown(fake.stop);
    final provider = ai.aiAddProvider();
    ai.aiSetProvider(id: provider, name: 'Tiny', baseUrl: '${fake.address}/v1', model: 'tiny-2');
    core.settings.set({
      'ai': {'on': true},
    });
    await settle(tester, 500);
    await openTerm('whoami');
    final term = withCommand('whoami');
    rs.termRun(id: term.id, text: 'ls /nowhere-at-all');
    await until(tester, () => term.blocks.last.command.startsWith('ls') && term.frame!.atPrompt, 'it to fail');
    await holdOn(tester, find.text('ls /nowhere-at-all').last);
    await tapText('Ask AI About This');
    await see(tester, find.text('Ask about this command'));
    await shot(tester, '112-ask');
    fake.answers.add('```bash\nls /\n```');
    await tapText('Ask');
    await see(tester, find.text('It only looks and changes nothing.'));
    await shot(tester, '113-answer');
    await light('113-answer-light');
    final sent = jsonEncode(fake.chats.last['messages']);
    expect(sent, allOf(contains('ls /nowhere-at-all'), contains('No such file')));
    await tapText('Run');
    await until(tester, () => term.blocks.last.command == 'ls /' && term.frame!.atPrompt, 'its command to run');
    await tapSign('More');
    await tapText('Ask AI for a Command');
    fake.answers.add('rm -rf /tmp/old');
    // The terminal's own box is under the sheet.
    await type(tester, find.byType(CupertinoTextField).last, 'throw the old things away');
    await tapText('Ask');
    await see(tester, find.textContaining('Read it before you run it'));
    expect(find.text('Run'), findsNothing);
    await shot(tester, '114-careful');
    await tapText('Put in the Box');
    await settle(tester, 600);
    expect(term.blocks.last.command, 'ls /', reason: 'nothing ran by itself');
    expect(find.text('rm -rf /tmp/old'), findsOneWidget);
  });

  await part(tester, 'sideways to the terminal beside it', () async {
    await openTerm('whoami');
    final at = openTerms.all.indexOf(withCommand('whoami'));
    await tester.fling(body(), Offset(at == 0 ? -240 : 240, 0), 1600);
    await settle(tester, 700);
    await see(tester, find.textContaining('echo beside'));
    await shot(tester, '98-beside');
  });

  await part(tester, 'stopping what runs, at its own terminal', () async {
    final busy = withCommand('echo beside'), other = withCommand('whoami');
    for (final term in [busy, other]) {
      rs.termRun(id: term.id, text: 'sleep 300');
    }
    await until(tester, () => busy.busy && other.busy, 'both to run');
    // The one opened first keeps its plain name.
    expect([nameOfTerm(busy), nameOfTerm(other)], ['shop-prod', 'shop-prod 2']);
    // Longer than the bar of before took to come.
    await settle(tester, 9000);
    expect(find.bySemanticsLabel('Stop it'), findsNothing);
    await tapText('Terminals');
    await shot(tester, '99a-both-run');

    // From its card, which says what is stopped, and where.
    final card = find.ancestor(of: find.byWidgetPredicate((it) => it is SmallTerm && it.term == busy), matching: find.byType(Tap)).first;
    await tester.ensureVisible(card);
    await settle(tester, 300);
    await holdOn(tester, card);
    await see(tester, find.text('Stop What Runs'));
    await shot(tester, '99b-card-menu');
    await tapText('Stop What Runs');
    await see(tester, find.text('Stop what runs in “${nameOfTerm(busy)}”?'));
    await see(tester, find.text('sleep 300'));
    await shot(tester, '99c-stop-it');
    await light('99c-stop-it-light');
    await tapText('Stop It');
    await until(tester, () => !busy.busy, 'it to stop');
    expect(other.busy, isTrue, reason: 'only that one stops');
    await until(tester, () => find.text('Let It Run').evaluate().isEmpty, 'the sheet to go');
    await holdOn(tester, card);
    await see(tester, find.text('Close'));
    expect(find.text('Stop What Runs'), findsNothing, reason: 'nothing runs there now');
    await tester.tapAt(const Offset(5, 5));
    await settle(tester, 500);

    // In the terminal itself, by the key that says stop.
    openTermPage(tester.element(find.byType(LibraryPage, skipOffstage: false)), other);
    await see(tester, find.text('stop'));
    await shot(tester, '99d-stop-key');
    await tapText('stop');
    await until(tester, () => !other.busy, 'the other one to stop');
    await until(tester, () => find.text('stop').evaluate().isEmpty, 'the keys to go');
  });

  await part(tester, 'the title stays while a page scrolls', () async {
    for (final page in ['Library', 'Terminals']) {
      await tapText(page);
      // The finger stays down: a short page would go back by itself.
      final finger = await tester.startGesture(tester.getCenter(find.byType(CustomScrollView).hitTestable().first));
      for (var i = 0; i < 14; i++) {
        await finger.moveBy(const Offset(0, -12));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester, 400);
      // The way to the page, the big title and the small one.
      expect(find.text(page), findsNWidgets(3));
      await shot(tester, '99e-title-${page.toLowerCase()}');
      await light('99e-title-${page.toLowerCase()}-light');
      await finger.moveBy(const Offset(0, 400));
      await finger.up();
      await settle(tester, 900);
      expect(find.text(page), findsNWidgets(2));
    }
  });

  await part(tester, 'two fingers for the size', () async {
    await openTerm('whoami');
    final size = phoneChoices.textSize, middle = tester.getCenter(body());
    final one = await tester.startGesture(middle - const Offset(30, 0)), two = await tester.startGesture(middle + const Offset(30, 0));
    for (var i = 0; i < 12; i++) {
      await one.moveBy(const Offset(-2, -1));
      await two.moveBy(const Offset(2, 1));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await one.up();
    await two.up();
    await settle(tester, 300);
    say('letters went from $size to ${phoneChoices.textSize}');
    expect(phoneChoices.textSize, greaterThan(size + 2));
    phoneChoices.textSize = size;
  });

  await part(tester, 'activity', () => _activity(tester, tapText, tapSign, light));

  await part(tester, 'settings', () async {
    final size = phoneChoices.textSize;
    await tapText('Activity');
    await tapSign('You and settings');
    await shot(tester, '110-settings');
    await light('110-settings-light');
    await tapSign('Bigger text');
    expect(phoneChoices.textSize, size + .5);
    await tapText('Lock after');
    await tapText('15 minutes');
    expect(phoneChoices.lockAfter, 15);
    await tapText('Colors in the dark');
    await shot(tester, '111-themes');
    await tapText('Dracula');
    expect(core.look.theme!.name, 'Dracula');
    await tapText('As in your account');
    expect(core.look.theme!.name, isNot('Dracula'));
  });
}

/// What computers tell. There is none here, so it is made up.
Future<void> _activity(
  WidgetTester tester,
  Future<void> Function(String) tapText,
  Future<void> Function(String) tapSign,
  Future<void> Function(String) light,
) async {
  await tapText('Activity');
  await see(tester, find.text('What goes on shows here'));
  await shot(tester, '100-quiet');

  // An automation of three steps, the last of which asks.
  final flow = jsonEncode({
    ...jsonDecode(au.autoNew(name: 'Deploy shop-api')) as Map<String, dynamic>,
    'nodes': [
      {'id': 'a', 'label': 'Run the tests', 'type': 'local', 'command': 'make test'},
      {'id': 'b', 'label': 'Ask me first', 'type': 'ask', 'title': 'All 142 tests passed. Put 1.4.1 on web-1?'},
      {'id': 'c', 'label': 'Copy and restart', 'type': 'local', 'command': 'make deploy'},
    ],
    'edges': [
      {'from': 'a', 'to': 'b'},
      {'from': 'b', 'to': 'c'},
    ],
  });
  final id = await au.autoSave(document: flow);
  await automations.reload();

  const laptop = dv.DeviceDto(id: 'made-up', name: 'MacBook Pro', os: 'macos', seen: 0);
  final now = DateTime.now().millisecondsSinceEpoch;
  Map<String, Object?> run(String run, String name, String status, int started, int? ended, {String? error, Map<String, Object?> steps = const {}}) => {
    'head': {'id': run, 'automation_id': name == 'Deploy shop-api' ? id : name, 'automation_name': name},
    'started': started,
    'ended': ended,
    'status': status,
    'error': error,
    'steps': steps,
    'live': ended == null,
    'by_words': 'You',
  };
  final waits = {
    'id': 1,
    'who': 'Claude Code',
    'host': 'db-primary',
    'script': 'pg_dump "\$DATABASE_URL" \\\n  | gzip > /backup/shop-1231.sql.gz\npsql "\$DATABASE_URL" \\\n  -f migrations/0042_discount.sql',
    'reason': 'It changes the database.',
    'question': null,
    'secrets': <String>[],
    'secrets_from': null,
    'since': now - 64000,
  };
  final step = {
    ...waits,
    'id': 2,
    'who': 'Automation “Deploy shop-api”',
    'host': '',
    'script': '',
    'reason': '',
    'question': 'All 142 tests passed. Put 1.4.1 on web-1?',
    'since': now - 20000,
  };
  final runs = [
    run(
      'r1',
      'Deploy shop-api',
      'running',
      now - 240000,
      null,
      steps: {
        'a': {'status': 'done', 'started': now - 240000, 'ended': now - 199000},
        'b': {'status': 'running', 'started': now - 20000},
      },
    ),
    run('r2', 'Nightly backup', 'ok', now - 9000000, now - 8900000),
    run('r3', 'Check the certificates', 'failed', now - 12000000, now - 11990000, error: 'shop.test did not answer on port 443.'),
  ];
  void tell(List<Object> asks) => activity.pretend(laptop, nw.NewsEvent.news(json: jsonEncode({'asks': asks, 'runs': runs})));
  final said = <String>[];
  activity.send = (device, what) {
    said.add(what);
    scheduleMicrotask(() => activity.pretend(laptop, const nw.NewsEvent.done()));
  };
  tell([waits, step]);
  await see(tester, find.text('Claude Code wants to run a script'));
  await shot(tester, '101-activity');
  await light('101-activity-light');
  await tester.tap(find.text('Look at It').first);
  await see(tester, find.text('Allow this command?'));
  await shot(tester, '102-allow');
  await light('102-allow-light');
  await tapText('Allow Once');
  await until(tester, () => said.isNotEmpty, 'the answer to go out');
  expect(jsonDecode(said.removeLast()), {'say': 'answer', 'id': 1, 'allow': true});
  tell([step]);
  await until(tester, () => find.text('Claude Code wants to run a script').evaluate().isEmpty, 'the card to go');

  say('answered over there while it shows here');
  await tapText('Look at It');
  await see(tester, find.text('Asked from MacBook Pro'));
  await shot(tester, '103-a-step-asks');
  tell([]);
  await until(tester, () => find.text('Asked from MacBook Pro').evaluate().isEmpty, 'the sheet to go');
  tell([step]);

  say('a run and its steps');
  await tapText('Deploy shop-api');
  await see(tester, find.text('Waits for you'));
  await shot(tester, '104-run');
  await light('104-run-light');
  await tapText('Stop Here');
  expect(jsonDecode(said.removeLast()), {'say': 'answer', 'id': 2, 'allow': false});
  await tapText('Stop');
  await shot(tester, '105-stop');
  await tapText('Stop It');
  expect(jsonDecode(said.removeLast()), {'say': 'stop', 'run': 'r1'});
  await tapSign('Back');
  await tapText('Check the certificates');
  await shot(tester, '106-failed-run');
  await tapSign('Back');

  say('automations');
  runs.removeAt(0);
  tell([]);
  await tapText('Library');
  await tapText('Automations');
  await see(tester, find.text('Deploy shop-api'));
  await shot(tester, '107-automations');
  await tapText('Deploy shop-api');
  await see(tester, find.text('Ready'));
  await shot(tester, '108-its-steps');
  await tapText('Run');
  await until(tester, () => said.isNotEmpty, 'it to be started there');
  expect(jsonDecode(said.removeLast()), {'say': 'start', 'automation': id});
  await tapSign('Back');
  await tapSign('Back');
}
