// How fast the everyday things are: a new tab, closing a tab, an alert and
// its buttons. Not part of the usual run: it only reports times. Run it on
// an optimized build:
//
//   flutter drive -d macos --profile --driver test_driver/integration_test.dart \
//     --target integration_test/ui_speed_test.dart
//
// Each line it prints starts with SPEED.
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/terminal/term_tab.dart';
import 'package:somme/main.dart';
import 'package:somme/shell/app_shell.dart';
import 'package:somme/src/rust/api/terminal.dart' as rs;
import 'package:somme/widgets/controls.dart';
import 'package:window_manager/window_manager.dart';

import 'support.dart';

final _frames = <ui.FrameTiming>[];

String _ms(num micros) => (micros / 1000).toStringAsFixed(1);

/// Says how the frames drawn between two moments went.
void _report(String name, int from, int to, {String more = ''}) {
  final got = [
    for (final f in _frames)
      if (f.timestampInMicroseconds(ui.FramePhase.buildStart) >= from && f.timestampInMicroseconds(ui.FramePhase.buildStart) <= to) f,
  ];
  if (got.isEmpty) {
    debugPrint('SPEED $name: no frames $more');
    return;
  }
  List<int> sorted(int Function(ui.FrameTiming f) of) => [for (final f in got) of(f)]..sort();
  final build = sorted((f) => f.buildDuration.inMicroseconds);
  final raster = sorted((f) => f.rasterDuration.inMicroseconds);
  final whole = sorted((f) => f.totalSpan.inMicroseconds);
  String line(List<int> of) => 'avg ${_ms(of.reduce((a, b) => a + b) / of.length)} p90 ${_ms(of[(of.length * .9).floor().clamp(0, of.length - 1)])} max ${_ms(of.last)}';
  final slow = whole.where((span) => span > 16700).length;
  // Time a frame waited before its build could start, and between its build
  // and its drawing: the threads were busy or not given the processor.
  final late = sorted((f) => f.vsyncOverhead.inMicroseconds);
  final queued = sorted((f) => f.timestampInMicroseconds(ui.FramePhase.rasterStart) - f.timestampInMicroseconds(ui.FramePhase.buildFinish));
  debugPrint(
    'SPEED $name: ${got.length} frames, $slow over 16.7 ms | build ${line(build)} | raster ${line(raster)} | whole ${line(whole)} | waited to build max ${_ms(late.last)} | waited to draw max ${_ms(queued.last)} | load ${_load()} $more',
  );
}

String _load() {
  try {
    return (Process.runSync('sysctl', ['-n', 'vm.loadavg']).stdout as String).trim();
  } on Object {
    return '?';
  }
}

String _spread(String what, List<int> micros) {
  if (micros.isEmpty) return '$what: nothing';
  final of = [...micros]..sort();
  int at(double part) => of[(of.length * part).floor().clamp(0, of.length - 1)];
  return '$what: ${of.length} tries | middle ${_ms(at(.5))} ms, p90 ${_ms(at(.9))} ms, p99 ${_ms(at(.99))} ms, worst ${_ms(of.last)} ms';
}

/// When the first frame started after `from` was on screen, counted from it.
int? _firstFrame(int from) {
  int? best;
  for (final f in _frames) {
    if (f.timestampInMicroseconds(ui.FramePhase.buildStart) < from) continue;
    final end = f.timestampInMicroseconds(ui.FramePhase.rasterFinish);
    if (best == null || end < best) best = end;
  }
  return best == null ? null : best - from;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tabs and alerts are quick', (tester) async {
    await startRealApp();
    const wide = String.fromEnvironment('SPEED_BIG');
    if (wide.isNotEmpty) await windowManager.setSize(const Size(2200, 1300));
    final dir = Directory.systemTemp.createTempSync('somme-speed');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A left-over temp folder is fine.
      }
    });
    SchedulerBinding.instance.addTimingsCallback(_frames.addAll);
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.isNotEmpty, why: 'the first terminal');
    core.settings.set({'motion': const String.fromEnvironment('SPEED_MOTION', defaultValue: 'off'), 'confirmCloseTab': false});
    final work = core.work;
    bool ready(TermTab tab) => tab.pane.frame?.atPrompt ?? false;
    await waitUntil(tester, () => ready(work.termTabs.first), seconds: 30, why: 'the first prompt');
    await settle(tester, 1500);
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;

    /// Frames come in batches, up to a second late.
    Future<void> flush() => settle(tester, 1300);

    Future<TermTab> openTab(String name) async {
      final from = dev.Timeline.now;
      final watch = Stopwatch()..start();
      final tab = work.openLocal()!;
      final call = watch.elapsedMicroseconds;
      int? shown;
      while (!ready(tab) && watch.elapsed < const Duration(seconds: 30)) {
        await tester.pump();
        // Something of the terminal shows: its cover, or its screen.
        if (shown == null && tab.pane.frame != null) shown = watch.elapsedMicroseconds;
      }
      final prompt = watch.elapsedMicroseconds;
      final to = dev.Timeline.now;
      await flush();
      _report(
        name,
        from,
        to,
        more: '| call ${_ms(call)} ms, first frame ${_ms(_firstFrame(from) ?? -1)} ms, has a screen ${_ms(shown ?? -1)} ms, prompt ${_ms(prompt)} ms',
      );
      return tab;
    }

    Future<void> closeTab(String name, TermTab tab) async {
      final from = dev.Timeline.now;
      final watch = Stopwatch()..start();
      work.close(tab);
      final call = watch.elapsedMicroseconds;
      for (var i = 0; i < 20; i++) {
        await tester.pump();
      }
      final to = dev.Timeline.now;
      await flush();
      _report(name, from, to, more: '| call ${_ms(call)} ms, first frame ${_ms(_firstFrame(from) ?? -1)} ms');
    }

    Future<void> alert(String name) async {
      final context = navKey.currentContext!;
      var from = dev.Timeline.now;
      final watch = Stopwatch()..start();
      final answer = confirm(context, title: 'Close this tab?', text: 'The sessions in this tab are still connected. They will be disconnected.', action: 'Close');
      while (find.text('Cancel').evaluate().isEmpty && watch.elapsed < const Duration(seconds: 5)) {
        await tester.pump();
      }
      final up = watch.elapsedMicroseconds;
      for (var i = 0; i < 30; i++) {
        await tester.pump();
      }
      var to = dev.Timeline.now;
      await flush();
      _report('$name: alert opens', from, to, more: '| on screen after ${_ms(up)} ms');

      // The mouse goes from one button to the other and back, for 2 seconds.
      final cancel = tester.getCenter(find.widgetWithText(WButton, 'Cancel'));
      final close = tester.getCenter(find.widgetWithText(WButton, 'Close'));
      final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await mouse.addPointer(location: cancel - const Offset(120, 0));
      await tester.pump();
      from = dev.Timeline.now;
      for (var i = 0; i < 240; i++) {
        final part = (i % 60) / 59, back = (i ~/ 60).isOdd;
        await mouse.moveTo(Offset.lerp(cancel - const Offset(40, 0), close + const Offset(40, 0), back ? 1 - part : part)!);
        await tester.pump();
      }
      to = dev.Timeline.now;
      await flush();
      _report('$name: mouse over its buttons', from, to);

      await mouse.moveTo(cancel);
      await tester.pump();
      from = dev.Timeline.now;
      watch.reset();
      await mouse.down(cancel);
      await tester.pump();
      await mouse.up();
      final clicked = watch.elapsedMicroseconds;
      while (find.text('Cancel').evaluate().isNotEmpty && watch.elapsed < const Duration(seconds: 5)) {
        await tester.pump();
      }
      final gone = watch.elapsedMicroseconds;
      for (var i = 0; i < 20; i++) {
        await tester.pump();
      }
      to = dev.Timeline.now;
      await answer;
      await mouse.removePointer();
      await flush();
      _report('$name: click Cancel', from, to, more: '| click ${_ms(clicked)} ms, gone after ${_ms(gone)} ms');
    }

    // The shell alone, with Somme out of it: how long the user's own zsh
    // takes to reach its prompt.
    Future<void> shellAlone(String name) async {
      final shell = Stopwatch()..start();
      await tester.runAsync(() => Process.run(Platform.environment['SHELL'] ?? '/bin/zsh', ['-l', '-i', '-c', 'exit']));
      debugPrint('SPEED $name: the shell alone, with its config: ${shell.elapsedMilliseconds} ms | load ${_load()}');
    }

    /// How long the core takes to answer the screen, asked 300 times.
    Future<void> answers(String name, TermTab busy) async {
      final took = <int>[];
      final watch = Stopwatch();
      for (var i = 0; i < 300; i++) {
        watch
          ..reset()
          ..start();
        rs.termFrame(id: busy.pane.id, fromBlock: 0);
        took.add(watch.elapsedMicroseconds);
        await tester.pump();
      }
      debugPrint('SPEED $name: ${_spread('the core answers "how is the busy terminal now"', took)} | load ${_load()}');
    }

    /// From a key to its letter on screen, in a terminal that runs `cat`.
    Future<void> typing(String name, TermTab tab) async {
      final pane = tab.pane;
      final took = <int>[];
      for (var i = 0; i < 40; i++) {
        final before = pane.frame?.generation;
        final watch = Stopwatch()..start();
        rs.termText(id: pane.id, text: 'x');
        while (pane.frame?.generation == before && watch.elapsed < const Duration(seconds: 5)) {
          await tester.pump();
        }
        took.add(watch.elapsedMicroseconds);
        await tester.pump(const Duration(milliseconds: 60));
      }
      debugPrint('SPEED $name: ${_spread('from a key to its letter on screen', took)} | load ${_load()}');
    }

    // Twelve tabs, as after a day of work. Three print all the time, as a
    // program with a spinner does. One runs cat, to type into.
    final more = <TermTab>[];
    for (var i = 0; i < 11; i++) {
      more.add(work.openLocal()!);
      await settle(tester, 200);
    }
    await waitUntil(tester, () => more.every(ready), seconds: 120, why: 'twelve prompts');
    for (final tab in more.take(3)) {
      rs.termRun(id: tab.pane.id, text: r"while true; do printf '\r%s working %s' $RANDOM $RANDOM; sleep 0.03; done");
    }
    final echo = more[4];
    rs.termRun(id: echo.pane.id, text: 'cat');
    work.show(echo);
    await settle(tester, 2000);

    Future<void> round(String name) async {
      await shellAlone(name);
      work.show(echo);
      await settle(tester, 500);
      await typing(name, echo);
      await answers(name, more.first);
      final a = await openTab('$name: new tab 1');
      final b = await openTab('$name: new tab 2');
      await alert(name);
      await closeTab('$name: close tab 1', b);
      await closeTab('$name: close tab 2', a);
    }

    await round('Mac as it is');

    // The same with the Mac busy: programs that only burn processor time,
    // as a big build does.
    const busy = int.fromEnvironment('SPEED_LOAD', defaultValue: 32);
    final burners = <Process>[];
    addTearDown(() {
      for (final burner in burners) {
        burner.kill(ProcessSignal.sigkill);
      }
    });
    await tester.runAsync(() async {
      for (var i = 0; i < busy; i++) {
        burners.add(await Process.start('/bin/sh', ['-c', 'while :; do :; done']));
      }
    });
    await settle(tester, 4000);
    await round('Mac busy (+$busy burners)');
    for (final burner in burners) {
      burner.kill(ProcessSignal.sigkill);
    }
    burners.clear();

    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fadePointers;
    for (final tab in [...work.termTabs]) {
      work.close(tab);
    }
    await settle(tester, 500);
  });
}
