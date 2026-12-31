import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_editor/re_editor.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/terminal/term_controller.dart';
import 'package:somme/phone/big_text.dart';
import 'package:somme/phone/terminal_page.dart';
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'phone_test.dart';

/// How quick large files and long terminals are on a real phone. It prints
/// numbers, and fails only where something is far off. Run it on a fast
/// (profile) build:
///
///     PARTS=speed scripts/phone-test.sh <device id> <folder>
Future<void> speed(WidgetTester tester) async {
  final binding = tester.binding as LiveTestWidgetsFlutterBinding;
  await begin(tester);
  Future<void> tap(Finder what) async {
    await see(tester, what);
    await settle(tester, 450);
    if (what.hitTestable().evaluate().isEmpty) await tester.ensureVisible(what.last);
    await settle(tester, 50);
    await tester.tap(what.last);
    await settle(tester, 550);
  }

  await tap(find.text('Use Without an Account'));
  await see(tester, find.text('Make a master password'));
  await noFace(tester);
  for (final one in [find.byType(CupertinoTextField).first, find.byType(CupertinoTextField).last]) {
    await type(tester, one, 'correct horse battery');
  }
  await tester.tap(find.text('Make It'));
  await until(tester, () => core.vault.unlocked, 'the vault to open');
  final server = await connect(tester, keep: true);

  /// The longest time the app did not answer, since it was last set to zero.
  var stuck = 0;
  final beat = Stopwatch()..start();
  final timer = Timer.periodic(const Duration(milliseconds: 4), (_) {
    if (beat.elapsedMilliseconds > stuck) stuck = beat.elapsedMilliseconds;
    beat.reset();
  });
  addTearDown(timer.cancel);

  int memory() => ProcessInfo.currentRss ~/ 1000000;

  /// Frames as the phone drew them by itself, while [does] runs.
  Future<String> frames(Future<void> Function() does) async {
    final seen = <FrameTiming>[];
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    // Frames from before are told in the next second.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    SchedulerBinding.instance.addTimingsCallback(seen.addAll);
    beat.reset();
    stuck = 0;
    try {
      await does();
      final worst = stuck;
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (seen.isEmpty) return 'no frames, stuck $worst ms';
      String of(Duration Function(FrameTiming) part) {
        final all = [for (final one in seen) part(one).inMicroseconds / 1000]..sort();
        String at(double share) => all[((all.length - 1) * share).round()].toStringAsFixed(1);
        return '${at(.5)}/${at(.9)}/${at(1)}';
      }

      final late = seen.where((one) => one.buildDuration.inMicroseconds > 16600 || one.rasterDuration.inMicroseconds > 16600).length;
      return '${seen.length} frames, $late late, build ${of((one) => one.buildDuration)} ms, draw ${of((one) => one.rasterDuration)} ms (half/90%/worst), stuck $worst ms';
    } finally {
      SchedulerBinding.instance.removeTimingsCallback(seen.addAll);
      binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fadePointers;
    }
  }

  Future<void> run(String script, {int seconds = 60}) async {
    // Long output pushes the first blocks out: their number says nothing.
    final before = server.blocks.lastOrNull?.id;
    rs.termRun(id: server.id, text: script);
    await until(
      tester,
      () => server.blocks.isNotEmpty && server.blocks.last.id != before && server.blocks.last.phase == rs.BlockPhase.done && server.frame!.atPrompt,
      '“$script” to end',
      seconds: seconds,
    );
  }

  // Its page is up already.
  if (wanted('long terminals')) await terminals(tester, server, run, frames, memory);

  await part(tester, 'large files', () async {
    await run(
      r'''mkdir -p big && cd big && log() { awk -v n="$1" 'BEGIN { for (i = 1; i <= n; i++) printf "2026-12-31 10:%02d:%02d INFO request %d served from cache\n", i / 60 % 60, i % 60, i }'; } && awk 'BEGIN { for (i = 0; i < 6000; i++) printf "def step_%d(a, b):\n    return \"x\" + a * %d  # a note\n\n", i, i }' > code.py && log 18000 > one.log && log 85000 > five.log && log 350000 > twenty.log && log 1000000 > sixty.log && awk 'BEGIN { printf "["; for (i = 0; i < 40000; i++) printf "{\"id\":%d,\"name\":\"person %d\"},", i, i; printf "0]" }' > line.json; ls -l; cd''',
    );
    await home(tester);
    await tap(find.text('Servers'));
    await tap(find.text('shop-prod'));
    await tap(find.text('Files'));
    await tap(find.text('big'));
    await see(tester, find.text('code.py'));
    for (final name in ['code.py', 'one.log', 'line.json', 'five.log', 'twenty.log', 'sixty.log']) {
      await file(tester, name, frames, memory);
    }
  });
}

/// One file: open it, scroll it, type in it and save it.
Future<void> file(WidgetTester tester, String name, Future<String> Function(Future<void> Function()) frames, int Function() memory) async {
  final before = memory();
  final clock = Stopwatch()..start();
  await tester.tap(find.text(name));
  final view = find.byWidgetPredicate((widget) => widget is CodeEditor || widget is BigText);
  try {
    await until(tester, () => view.evaluate().isNotEmpty, name, seconds: 60);
  } on TestFailure {
    return say('SPEED $name: did not open');
  }
  await tester.pump();
  say(
    'SPEED $name (${find.byType(BigText).evaluate().isEmpty ? 'code' : 'big'} editor): open ${clock.elapsedMilliseconds} ms, memory $before → ${memory()} MB',
  );
  await settle(tester, 1500);
  if (view.evaluate().isEmpty) return;
  final middle = tester.getCenter(view);
  say(
    'SPEED $name: scroll ${await frames(() async {
      for (var i = 0; i < 4; i++) {
        await tester.flingFrom(middle, const Offset(0, -260), 4000);
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    })}',
  );
  final BigTextState? big = find.byType(BigText).evaluate().isEmpty ? null : tester.state(find.byType(BigText));
  final code = big == null ? tester.widget<CodeEditor>(view).controller! : null;
  big == null ? tester.widget<CodeEditor>(view).focusNode!.requestFocus() : big.file.focus.requestFocus();
  await settle(tester, 1500);
  final keys = <int>[];
  say(
    'SPEED $name: type ${await frames(() async {
      for (var i = 0; i < 20; i++) {
        final key = Stopwatch()..start();
        code == null ? keyed(big!, 'x') : code.replaceSelection('x');
        await tester.pump();
        keys.add(key.elapsedMilliseconds);
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
    })}',
  );
  keys.sort();
  say('SPEED $name: a letter ${keys[10]} ms, worst ${keys.last} ms, memory ${memory()} MB');
  clock.reset();
  await tester.tap(find.text('Save'));
  await until(tester, () => find.textContaining('not saved').evaluate().isEmpty, 'the save', seconds: 60);
  say('SPEED $name: save ${clock.elapsedMilliseconds} ms');
  await settle(tester, 300);
  await tester.tap(find.bySemanticsLabel('Close').last);
  await settle(tester, 1200);
}

Future<void> terminals(
  WidgetTester tester,
  TermController server,
  Future<void> Function(String script, {int seconds}) run,
  Future<String> Function(Future<void> Function()) frames,
  int Function() memory,
) async {
  await see(tester, find.byType(TerminalPage));
  final before = memory();
  Future<void> print(String what, String script, {int seconds = 90}) async {
    final clock = Stopwatch()..start();
    var took = 0;
    final drawn = await frames(() async {
      clock.reset();
      await run(script, seconds: seconds);
      took = clock.elapsedMilliseconds;
    });
    say('SPEED $what: $took ms, $drawn, memory ${memory()} MB');
  }

  Future<void> scroll(String what) async {
    final middle = tester.getCenter(find.byType(TerminalPage));
    final drawn = await frames(() async {
      for (var i = 0; i < 6; i++) {
        await tester.flingFrom(middle, const Offset(0, 260), 5000);
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
      for (var i = 0; i < 3; i++) {
        await tester.flingFrom(middle, const Offset(0, -260), 5000);
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    });
    say('SPEED $what: scroll $drawn, memory ${memory()} MB');
  }

  say('SPEED terminal: memory $before MB at the start');
  await print('200,000 lines', 'seq 1 200000');
  await scroll('200,000 lines');
  await print(
    '60,000 lines in colour',
    r'''awk 'BEGIN { for (i = 0; i < 60000; i++) printf "\033[3%dm%06d\033[0m \033[1;3%dmwarning\033[0m some words \033[4;3%dmhttps://example.com/%d\033[0m and more\n", i % 7 + 1, i, (i + 2) % 7 + 1, (i + 4) % 7 + 1, i }' ''',
  );
  await scroll('60,000 lines in colour');
  await print(
    'a full screen redrawn 600 times',
    r'''awk 'BEGIN { printf "\033[?1049h"; for (f = 0; f < 600; f++) { printf "\033[H"; for (r = 0; r < 40; r++) printf "\033[3%dm%04d row %02d \033[4%dm  busy  \033[0m %d\033[K\r\n", (f + r) % 7 + 1, f, r, (f + r) % 7 + 1, f * r; fflush(); system("sleep 0.02") } printf "\033[?1049l" }' ''',
  );
  for (var i = 0; i < 40; i++) {
    await run('seq $i ${i + 30}');
  }
  say('SPEED 40 more commands: memory ${memory()} MB');
  await scroll('40 more commands');
}
