import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/main.dart';
import 'package:somme/shell/app_shell.dart' show showTerminals;
import 'package:somme/src/rust/api/app.dart' as api;
import 'package:somme/src/rust/api/devices.dart' as dv;
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'support.dart';

/// The user's other computers: listed on the Hosts page, asked about, shown
/// while one uses this computer, and set up in Settings. The links between
/// computers are tested in the core; here nothing leaves this computer.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('your other computers', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-devices');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    step('a vault');
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    core.work.go(Section.hosts);
    await waitFor(tester, find.text('Welcome to Somme'));
    await fill(tester, 'Master password', 'correct horse battery');
    await fill(tester, 'Type it again', 'correct horse battery');
    await tester.tap(find.text('Make vault'));
    await waitUntil(tester, () => core.vault.unlocked, why: 'the vault to open');
    await settle(tester, 800);

    step('signed out: the page says how to begin');
    core.work.go(Section.computers);
    await waitFor(tester, find.text('Sign in to see your other computers'));
    await settle(tester, 500);
    await shot(tester, 'd0-signed-out');

    step('your computers');
    // Signed in, as the account would say.
    core.account.value = const data.AccountDto(signedIn: true, login: 'octocat');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    const office = dv.DeviceDto(id: 'office', name: 'Office Mac', os: 'macos', seen: 0);
    dv.DevicesDto known({bool allowed = false, List<dv.DeviceDto> approved = const [], List<dv.VisitDto> visits = const []}) => dv.DevicesDto(
      thisName: 'This Mac',
      allowed: allowed,
      others: [
        dv.DeviceDto(id: office.id, name: office.name, os: office.os, seen: now - 300),
        dv.DeviceDto(id: 'box', name: 'Build Box', os: 'linux', seen: now - 90000),
      ],
      approved: approved,
      visits: visits,
    );
    core.devices.value = known();
    await waitFor(tester, find.text('Other computers'));
    expect(find.text('Mac · Seen 5 min ago'), findsOneWidget);
    expect(find.text('Linux · Seen yesterday'), findsOneWidget);
    expect(find.text('Open terminal'), findsNWidgets(2));
    await settle(tester, 600);
    await shot(tester, 'd1-computers');

    step('the + menu has them too');
    // The + is over the list of terminals, in the toolbar.
    showTerminals();
    await waitFor(tester, newTabPlus);
    await settle(tester, 400);
    await tester.tap(newTabMenu);
    await waitFor(tester, find.text('Terminal on Office Mac'));
    await settle(tester, 400);
    await shot(tester, 'd1b-new-tab');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 300);
    core.work.go(Section.computers);
    await waitFor(tester, find.text('Open terminal'));
    await settle(tester, 400);

    step('one that is not really there');
    await tester.tap(find.text('Open terminal').first);
    await waitUntil(tester, () => core.work.termTabs.length == 2, why: 'a terminal for Office Mac');
    final pane = core.work.pane!;
    expect(pane.deviceId, 'office');
    await waitUntil(tester, () => pane.frame?.status == rs.StatusKind.failed, why: 'it to say why it failed');
    expect(pane.frame?.statusText, contains("isn't one of yours"));
    await settle(tester, 500);
    await shot(tester, 'd2-failed');
    core.work.close(core.work.termTabs.last);
    await settle(tester);

    step('the question');
    core.prompts.add(const PromptRequest(987654, 'Terminal from Office Mac', api.PromptKindDto.device(name: 'Office Mac', os: 'macos', tabs: false)));
    await waitFor(tester, find.text('Always allow'));
    expect(find.text('Allow once'), findsOneWidget);
    await settle(tester, 500);
    await shot(tester, 'd3-ask');
    await tester.tap(find.text("Don't allow"));
    await settle(tester);
    expect(find.text('Always allow'), findsNothing);

    step('a terminal open here');
    core.devices.value = known(
      visits: [dv.VisitDto(id: 1, device: 'Office Mac', since: now)],
    );
    await waitFor(tester, rail('Office Mac is in a terminal here'));
    await settle(tester, 600);
    await shot(tester, 'd4-visit');

    step('allowed, and one that comes in without asking');
    core.devices.value = known(allowed: true, approved: [office]);
    core.work.go(Section.computers);
    await waitFor(tester, find.text('Come in without asking'));
    expect(find.text('Opens terminals here without asking you first.'), findsOneWidget);
    await settle(tester, 800);
    await shot(tester, 'd5-allowed');
    step('done');
  });
}
