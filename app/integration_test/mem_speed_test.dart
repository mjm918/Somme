// How much memory a terminal takes as it fills up, and what closing a full
// one costs. Not part of the usual run: it only reports numbers. Run it on
// an optimized build:
//
//   flutter drive -d macos --profile --driver test_driver/integration_test.dart \
//     --target integration_test/mem_speed_test.dart
//
// Each line it prints starts with MEM.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/terminal/term_tab.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'support.dart';

/// All the memory this app holds, in MB, as Activity Monitor counts it.
double _held() {
  final out = Process.runSync('footprint', ['$pid']).stdout as String;
  final found = RegExp(r'phys_footprint: (\d+(?:\.\d+)?) (KB|MB|GB)').firstMatch(out);
  if (found == null) return -1;
  final n = double.parse(found.group(1)!);
  return switch (found.group(2)) {
    'KB' => n / 1024,
    'GB' => n * 1024,
    _ => n,
  };
}

/// The biggest kinds of memory, as `footprint` names them.
String _kinds() {
  final out = Process.runSync('footprint', ['$pid']).stdout as String;
  final rows = <String>[];
  for (final line in out.split('\n')) {
    final found = RegExp(r'^\s*(\d+(?:\.\d+)? (?:MB|GB))\s+\S+ \S+\s+\S+ \S+\s+\d+\s+(.+)$').firstMatch(line);
    if (found != null && rows.length < 5) rows.add('${found.group(2)!.trim()} ${found.group(1)}');
  }
  return rows.join(', ');
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('what a full terminal holds', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-mem');
    addTearDown(() {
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
    bool ready(TermTab tab) => tab.pane.frame?.atPrompt ?? false;
    await waitUntil(tester, () => ready(work.termTabs.first), seconds: 60, why: 'the first prompt');
    await settle(tester, 2000);
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

    var last = _held();
    void say(String what) {
      final now = _held();
      debugPrint('MEM $what: ${now.toStringAsFixed(0)} MB (${now >= last ? '+' : ''}${(now - last).toStringAsFixed(0)} MB) | ${_kinds()}');
      last = now;
    }

    say('the app with one empty terminal');

    Future<void> run(TermTab tab, String script, {int seconds = 120}) async {
      rs.termRun(id: tab.pane.id, text: script);
      await settle(tester, 600);
      await waitUntil(tester, () => ready(tab), seconds: seconds, why: 'the prompt after "$script"');
      await settle(tester, 1500);
    }

    // Many screens of colored text, each shown long enough to be drawn, as a
    // program that redraws its screen does (a spinner, a progress bar).
    const screens = r'''awk 'BEGIN{for(s=0;s<160;s++){for(r=0;r<45;r++){line="";for(k=0;k<8;k++){line=line sprintf("\033[3%dm%s-%d-%d \033[0m",k%7+1,"word",s*45+r,k)};print line};fflush();system("sleep 0.05")}}' ''';

    final tabs = <TermTab>[];
    for (var i = 0; i < 4; i++) {
      final tab = work.openLocal()!;
      tabs.add(tab);
      await waitUntil(tester, () => ready(tab), seconds: 60, why: 'a prompt');
      say('terminal ${i + 1}: opened, empty');
      // 12,000 short lines, faster than they can be drawn: this fills the
      // history the core keeps.
      await run(tab, 'seq 1 12000');
      say('terminal ${i + 1}: after 12,000 plain lines');
      final before = _held();
      await run(tab, screens);
      say('terminal ${i + 1}: after 7,200 colored lines, each drawn');
      // Drawn rows are kept as small recordings. Kept as laid-out text, this
      // step took more than 500 MB for each terminal.
      expect(_held() - before, lessThan(150), reason: 'a terminal that drew a lot of colored text holds too much memory');
    }

    // Closing them: how long the app is stuck, and what comes back.
    for (var i = 0; i < tabs.length; i++) {
      final watch = Stopwatch()..start();
      work.close(tabs[i]);
      final call = watch.elapsedMicroseconds / 1000;
      await tester.pump();
      await tester.pump();
      final shown = watch.elapsedMicroseconds / 1000;
      await settle(tester, 1500);
      debugPrint('MEM terminal ${i + 1} closed: the call took ${call.toStringAsFixed(1)} ms, the next two frames were done after ${shown.toStringAsFixed(1)} ms');
      say('terminal ${i + 1}: closed');
    }
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fadePointers;
  });
}
