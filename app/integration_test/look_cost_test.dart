// What stickers that move cost: the processor time of the app in 6 s of
// doing nothing, with none, with still ones, and with moving ones.
//
//   flutter drive -d macos --profile --driver test_driver/integration_test.dart \
//     --target integration_test/look_cost_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/looks/looks.dart';
import 'package:somme/main.dart';

import 'support.dart';

/// The processor time this app has used so far, in seconds.
double _used() {
  final text = (Process.runSync('ps', ['-o', 'cputime=', '-p', '$pid']).stdout as String).trim();
  return text.split(':').fold(0, (sum, part) => sum * 60 + double.parse(part));
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('moving stickers cost little', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-cost');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A left-over temp folder is fine.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.pane?.frame?.atPrompt ?? false, seconds: 90, why: 'the first prompt');
    await settle(tester, 3000);

    // Whether a text box has the keyboard, and so a blinking cursor.
    bool typing() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    final part = <String, double>{};
    Future<void> measure(String name, List<Map<String, dynamic>> stickers, {bool keep = false}) async {
      if (!keep) core.settings.endTrial();
      if (stickers.isNotEmpty) changeLook((look) => look['stickers'] = stickers);
      await settle(tester, 1000);
      if (!name.contains('cursor')) FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester, 500);
      var frames = 0;
      var build = 0, raster = 0;
      void count(List<FrameTiming> all) {
        frames += all.length;
        for (final one in all) {
          build += one.buildDuration.inMicroseconds;
          raster += one.rasterDuration.inMicroseconds;
        }
      }

      SchedulerBinding.instance.addTimingsCallback(count);
      final from = _used();
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 6)));
      part[name] = (_used() - from) / 6 * 100;
      SchedulerBinding.instance.removeTimingsCallback(count);
      debugPrint(
        'COST $name: ${part[name]!.toStringAsFixed(1)} % of one core, ${(frames / 6).toStringAsFixed(1)} frames a second, build ${(build / 6000).toStringAsFixed(1)} ms/s, raster ${(raster / 6000).toStringAsFixed(1)} ms/s, ${typing() ? 'a cursor blinks' : 'no cursor'}',
      );
    }

    Map<String, dynamic> one(String name, int i, String move) => {'sticker': name, 'x': (i * 23) % 100, 'y': (i * 37) % 100, 'size': 100, 'move': move};
    await measure('none, with the blinking cursor', []);
    // The cursor of a text box fades in and out, which draws all the time by
    // itself. Without it, what is left is the stickers.
    await measure('none', []);
    changeLook((look) => look['corners'] = 120);
    await measure('a look on trial', [], keep: true);
    await measure('four still', [
      for (final (i, name) in ['ribbon', 'strawberry', 'teddy', 'tulip'].indexed) one(name, i, 'still'),
    ]);
    await measure('two floating', [one('ribbon', 0, 'float'), one('teddy', 1, 'wiggle')]);
    await measure('two with moving pictures', [one('kitty', 0, 'still'), one('bunny', 1, 'still')]);
    await measure('eight, all moving', [
      for (final (i, name) in ['kitty', 'bunny', 'hearts', 'unicorn', 'ribbon', 'teddy', 'tulip', 'strawberry'].indexed) one(name, i, 'float'),
    ]);
    core.settings.endTrial();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
