import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/terminal/term_controller.dart';
import 'package:somme/features/terminal/term_paint.dart';
import 'package:somme/features/terminal/term_tab.dart';
import 'package:somme/main.dart';
import 'package:somme/shell/app_shell.dart' show showTerminals;
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/devices.dart' as dv;
import 'package:somme/src/rust/api/terminal.dart' as rs;
import 'package:window_manager/window_manager.dart';

import 'support.dart';

/// One terminal on two computers. This app plays both: the link is real, but
/// never leaves this computer. The same shell shows in two tabs, each with
/// a window size of its own, so every size can be tried.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a terminal open on another computer', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-join');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    step('a vault, and something in the terminal');
    core.work.go(Section.hosts);
    await waitFor(tester, find.text('Welcome to Somme'));
    await fill(tester, 'Master password', 'correct horse battery');
    await fill(tester, 'Type it again', 'correct horse battery');
    await tester.tap(find.text('Make vault'));
    await waitUntil(tester, () => core.vault.unlocked, why: 'the vault to open');
    final hostTab = core.work.termTabs.single;
    final host = hostTab.pane;
    core.work.show(hostTab);
    await waitUntil(tester, () => host.frame?.atPrompt ?? false, why: 'the first prompt');
    bool done(TermController term, String command) =>
        (term.frame?.atPrompt ?? false) && term.blocks.any((block) => block.command == command && block.phase == rs.BlockPhase.done);
    String output(TermController term, String command) =>
        rs.termBlockText(id: term.id, block: term.blocks.lastWhere((block) => block.command == command).id) ?? '';
    const wide = r"printf '\033[1;32mgreen\033[0m and \033[44mblue\033[0m\n'; seq -s' ' 1 60; ls -la / | head -6";
    host.run(wide);
    await waitUntil(tester, () => done(host, wide), why: 'the first command');
    hostTab.rename('Deploy work');
    await settle(tester, 600);
    final whole = (host.frame!.columns, host.frame!.lines);

    step('the page asks before it shows what is open there');
    final twin = await dv.devicesTestTwin(name: 'Office Mac');
    core.account.value = const data.AccountDto(signedIn: true, login: 'octocat');
    core.devices.read();
    core.work.go(Section.computers);
    await waitFor(tester, find.text('Ask to see them'));
    await settle(tester, 600);
    await shot(tester, 'j0-asks');
    await tester.tap(find.text('Ask to see them'));
    await waitFor(tester, find.text('Open there now'));
    expect(find.text('Deploy work'), findsWidgets);
    await settle(tester, 600);
    await shot(tester, 'j1-open-there');

    step('a click joins it');
    await tester.tap(find.text('Join'));
    await waitUntil(tester, () => core.work.termTabs.length == 2, why: 'a tab for it');
    final tab = core.work.termTabs.last;
    final copy = tab.pane;
    expect(copy.deviceId, twin);
    expect(copy.joined, isTrue);
    await waitUntil(tester, () => done(copy, wide), why: 'the same screen here');
    expect(output(copy, wide), output(host, wide));
    await waitUntil(tester, () => core.devices.visits.length == 1, why: 'the visit to show');
    expect(core.devices.visits.single.tab, host.id);
    showTerminals();
    await settle(tester, 800);
    await shot(tester, 'j2-joined');

    // All of the screen is inside the pane, at any size, and nothing is cut.
    void whole_(String when) {
      for (final element in find.byType(TermScreen).evaluate()) {
        final screen = element.widget as TermScreen;
        final box = element.renderObject! as RenderBox;
        final m = screen.cache.metrics;
        expect(screen.columns * m.cellW, lessThanOrEqualTo(box.size.width + 1), reason: '$when: the last column is cut');
        final frame = screen.term.frame!;
        if (frame.altScreen) {
          final pane = tester.getSize(find.byKey(GlobalObjectKey(screen.term)));
          expect(frame.lines * m.cellH, lessThanOrEqualTo(pane.height), reason: '$when: the last line is cut');
        }
      }
    }

    (int, int) grid(TermController term) {
      term.refresh();
      return (term.frame!.columns, term.frame!.lines);
    }

    Future<void> same(String when) async {
      await waitUntil(tester, () => grid(host) == grid(copy), why: '$when: both to have one size, ${grid(host)} and ${grid(copy)}');
      await settle(tester, 500);
      whole_(when);
    }

    step('typed in one, it runs in both');
    copy.run('echo typed here; tput cols');
    await waitUntil(tester, () => done(host, 'echo typed here; tput cols'), why: 'it to run there');
    await waitUntil(tester, () => done(copy, 'echo typed here; tput cols'), why: 'it to show here');
    expect(output(copy, 'echo typed here; tput cols'), 'typed here\n${grid(copy).$1}');
    host.run('echo typed there');
    await waitUntil(tester, () => done(copy, 'echo typed there'), why: 'what is typed there to show here');

    step('a narrower window here: the shell takes its size');
    core.work.split(Axis.horizontal);
    await waitUntil(tester, () => tab.panes.length == 2, why: 'a pane beside it');
    core.work.closePane(tab.pane);
    await settle(tester);
    core.work.split(Axis.horizontal);
    await waitUntil(tester, () => tab.panes.length == 2, why: 'a pane beside it again');
    await waitUntil(tester, () => grid(copy).$1 < whole.$1 * .7 && grid(host) == grid(copy), why: 'the narrow size in both');
    final narrow = grid(copy);
    await same('split');
    copy.run('tput cols; tput lines');
    await waitUntil(tester, () => done(copy, 'tput cols; tput lines'), why: 'the shell to say its size');
    expect(output(copy, 'tput cols; tput lines'), '${narrow.$1}\n${narrow.$2}');
    await shot(tester, 'j3-narrow-here');

    step('back at the first window: a small screen in a big one');
    core.work.show(hostTab);
    await settle(tester, 700);
    expect(grid(host), narrow, reason: 'looking alone changes nothing');
    expect(find.textContaining('Fits '), findsOneWidget);
    whole_('a small screen in a big window');
    await shot(tester, 'j4-small-in-big');

    step('typing there takes its size back');
    host.run('echo back');
    await waitUntil(tester, () => done(host, 'echo back'), why: 'the command');
    expect(grid(host), whole);
    await settle(tester, 500);
    expect(find.textContaining('Fits '), findsNothing);
    core.work.show(tab);
    await same('a big screen in a small pane');
    expect(find.text('Fits Office Mac'), findsOneWidget);
    // Drawn smaller than set, since it does not fit otherwise.
    final small = tester.widgetList<TermScreen>(find.byType(TermScreen)).firstWhere((screen) => screen.term == copy);
    expect(small.cache.metrics.fontSize, lessThan(core.settings.fontSize));
    await shot(tester, 'j5-big-in-small');

    step('a click on the sign fits it here');
    await tester.tap(find.text('Fits Office Mac'));
    await waitUntil(tester, () => grid(copy) == narrow && grid(host) == narrow, why: 'the narrow size again');
    await same('fitted by a click');
    expect(tester.widgetList<TermScreen>(find.byType(TermScreen)).firstWhere((screen) => screen.term == copy).cache.metrics.fontSize, core.settings.fontSize);

    step('a program that fills the screen, with the mouse');
    final full = File('${dir.path}/full.sh')
      ..writeAsStringSync(r'''
trap : INT
printf '\033[?1049h\033[?1000h\033[?1006h\033[2J\033[Htop left'
stty -echo -icanon
cat -v
stty sane
printf '\033[?1000l\033[?1006l\033[?1049l'
''');
    host.run('sh ${full.path}');
    await waitUntil(tester, () => (copy.frame?.altScreen ?? false) && (host.frame?.altScreen ?? false), why: 'it to fill both');
    expect(grid(copy), whole, reason: 'it was started there');
    for (final size in const [Size(1320, 840), Size(860, 560), Size(1560, 900)]) {
      await windowManager.setSize(size);
      await settle(tester, 900);
      core.work.show(tab);
      await same('full screen at $size');
      await shot(tester, 'j6-full-${size.width.toInt()}');
      core.work.show(hostTab);
      await settle(tester, 600);
      whole_('full screen there at $size');
      // Sized, that window is the one in use. The other shows all of it.
      rs.termFitHere(id: host.id);
      await same('fitted there at $size');
      core.work.show(tab);
      await same('and here, drawn smaller, at $size');
      await shot(tester, 'j7-full-shrunk-${size.width.toInt()}');
      // A click lands on the cell under it, also when drawn smaller.
      final screen = find.byWidgetPredicate((w) => w is TermScreen && w.term == copy);
      final m = tester.widget<TermScreen>(screen).cache.metrics;
      final (col, row) = (grid(copy).$1 - 2, grid(copy).$2 - 2);
      await tester.tapAt(tester.getTopLeft(screen) + Offset((col + .5) * m.cellW, (row + .5) * m.cellH), kind: PointerDeviceKind.mouse);
      String all() => rs.termRows(id: copy.id, first: 0, count: grid(copy).$2).map((r) => r.runs.map((run) => run.text).join()).join();
      await waitUntil(tester, () => all().contains('<0;${col + 1};${row + 1}M'), why: 'the click at ${col + 1};${row + 1} in ${all()}');
      await settle(tester, 300);
    }
    rs.termSend(id: copy.id, bytes: Uint8List.fromList([3]));
    await waitUntil(tester, () => (host.frame?.atPrompt ?? false) && (copy.frame?.atPrompt ?? false), why: 'the program to end in both');
    expect(copy.blocks.length, host.blocks.length);
    await settle(tester, 500);

    step('every size of window');
    for (final size in const [Size(760, 480), Size(1000, 640), Size(1660, 940), Size(1320, 840)]) {
      await windowManager.setSize(size);
      await settle(tester, 900);
      for (final (front, term) in [(tab, copy), (hostTab, host)]) {
        core.work.show(front);
        await settle(tester, 400);
        rs.termFitHere(id: term.id);
        await same('$size');
        for (final other in [hostTab, tab]) {
          core.work.show(other);
          await settle(tester, 400);
          whole_('$size, fitted to ${front == tab ? 'here' : 'there'}');
        }
      }
      await shot(tester, 'j8-window-${size.width.toInt()}');
    }

    step('closed here, it goes on there');
    core.work.show(tab);
    await settle(tester, 300);
    for (final pane in [...tab.panes]) {
      core.work.closePane(pane);
    }
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the tab to close');
    await waitUntil(tester, () => core.devices.visits.isEmpty, why: 'the visit to end');
    core.work.show(hostTab);
    await settle(tester, 600);
    host.run('echo still here; tput cols');
    await waitUntil(tester, () => done(host, 'echo still here; tput cols'), why: 'a command after it');
    expect(output(host, 'echo still here; tput cols'), 'still here\n${whole.$1}');
    expect(grid(host), whole);

    step('ended there, it says so here');
    final again = core.work.openJoined(twin, 'Office Mac', host.id)!;
    await waitUntil(tester, () => again.pane.frame?.atPrompt ?? false, why: 'it to join again');
    await settle(tester, 500);
    core.work.show(hostTab);
    await waitFor(tester, find.byTooltip('${core.devices.visits.single.device} is in this tab'));
    await shot(tester, 'j9-there');
    core.devices.endVisit(core.devices.visits.single.id);
    await waitUntil(tester, () => again.pane.frame?.status == rs.StatusKind.closed, why: 'the end');
    core.work.show(again);
    await waitFor(tester, find.textContaining('Office Mac ended it.'));
    await settle(tester, 400);
    await shot(tester, 'j10-ended');
    // Opening it once more uses the same tab.
    expect(core.work.openJoined(twin, 'Office Mac', host.id), again);
    await waitUntil(tester, () => again.pane.frame?.atPrompt ?? false, why: 'it to join once more');
    expect(core.work.termTabs.length, 2);
    step('done');
  });
}
