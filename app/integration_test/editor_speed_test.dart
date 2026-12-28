// How fast the editor is with large JSON: opening, typing, finding and
// formatting. Not part of the usual run: it only reports numbers. Run it on
// an optimized build:
//
//   flutter drive -d macos --profile --driver test_driver/integration_test.dart \
//     --target integration_test/editor_speed_test.dart
//
// Each line it prints starts with SPEED.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/core/work_tab.dart';
import 'package:somme/features/editor/big_model.dart';
import 'package:somme/features/editor/editor_actions.dart';
import 'package:somme/features/editor/editor_model.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/editor.dart' as ed;

import 'support.dart';

/// How the JSON is written: laid out as Format JSON does, with a person a
/// line, or all of it on one line.
enum _Form { laidOut, rows, oneLine }

String _json(int people, _Form form) {
  final all = [
    for (var i = 0; i < people; i++)
      {
        'id': i,
        'name': 'person $i',
        'email': 'p$i@example.com',
        'tags': ['a', 'b'],
        'note': 'some longer text to read here',
        'at': {'x': i, 'y': -i},
      },
  ];
  return switch (form) {
    _Form.laidOut => const JsonEncoder.withIndent('  ').convert(all),
    _Form.rows => '[\n${all.map(jsonEncode).join(',\n')}\n]',
    _Form.oneLine => jsonEncode(all),
  };
}

/// Longer than this and it is not waited for.
const _most = Duration(seconds: 40);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('large JSON', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-editor');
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
    await settle(tester, 1500);
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

    // The longest time the app did not answer.
    var worst = 0;
    final beat = Stopwatch()..start();
    final timer = Timer.periodic(const Duration(milliseconds: 4), (_) {
      if (beat.elapsedMilliseconds > worst) worst = beat.elapsedMilliseconds;
      beat.reset();
    });
    addTearDown(timer.cancel);

    /// How long until `done`, and how long the app was stuck on the way.
    Future<String> until(FutureOr<void> Function() act, bool Function() done) async {
      worst = 0;
      beat.reset();
      final clock = Stopwatch()..start();
      await act();
      while (!done()) {
        if (clock.elapsed > _most) return 'over ${_most.inSeconds} s';
        await tester.pump(const Duration(milliseconds: 1));
      }
      await tester.pump();
      final took = clock.elapsedMilliseconds;
      await Future<void>.delayed(const Duration(milliseconds: 12));
      return '$took ms (stuck $worst)';
    }

    int? found(EditorFile file) => switch (file.bigDoc) {
      final BigDoc doc => doc.count,
      null => (file.find.value?.searching ?? true) ? null : file.find.value?.result?.matches.length ?? 0,
    };

    for (final (name, people, form) in [
      ('small, laid out', 300, _Form.laidOut),
      ('medium, laid out', 1400, _Form.laidOut),
      ('long, laid out', 3400, _Form.laidOut),
      ('a person a line', 3400, _Form.rows),
      ('laid out', 5000, _Form.laidOut),
      ('one line', 2500, _Form.oneLine),
      ('large, laid out', 60000, _Form.laidOut),
      ('large, one line', 60000, _Form.oneLine),
    ]) {
      final text = _json(people, form);
      final path = '${dir.path}/people-$people-${form.name}.json';
      File(path).writeAsStringSync(text);
      void say(String what) => debugPrint('SPEED $name: $what');

      final opened = await until(() => core.work.openInTab(path), () => core.work.active is EditorTab);
      final tab = core.work.active as EditorTab;
      final file = tab.group.active!;
      say('${(text.length / 1e6).toStringAsFixed(1)} MB, ${'\n'.allMatches(text).length + 1} lines, in the ${file.big ? 'big' : 'code'} editor. open $opened');
      // The colors come a little later.
      await settle(tester, 2000);

      Future<int> timed(void Function() act) async {
        final clock = Stopwatch()..start();
        act();
        await tester.pump();
        return clock.elapsedMilliseconds;
      }

      file.goToLine(3);
      await tester.pump();
      final keys = <int>[];
      for (var i = 0; i < 6; i++) {
        keys.add(await timed(() => file.bigDoc == null ? file.code.replaceSelection('x') : file.bigDoc!.insert('x', typed: true)));
        await tester.pump(const Duration(milliseconds: 120));
      }
      say('a key $keys ms');
      for (var i = 0; i < 6; i++) {
        file.bigDoc == null ? file.code.undo() : file.bigDoc!.undo();
      }
      await settle(tester, 500);

      file.bigDoc == null ? file.find.findMode() : file.bigDoc!.openBar(BigBar.find);
      final query = file.bigDoc?.query ?? file.find.findInputController;
      for (final what in ['e', 'person', 'not in it']) {
        final took = await until(() => query.text = what, () => found(file) != null);
        say('find "$what" $took, ${found(file)} found');
        if (took.startsWith('over')) break;
      }
      if (query.text != 'e') {
        await until(() => query.text = 'person', () => found(file) != null);
        await settle(tester, 300);
        final next = [for (var i = 0; i < 4; i++) await timed(() => file.bigDoc == null ? file.find.nextMatch() : file.bigDoc!.find(forward: true))];
        say('next match $next ms');
      }
      file.bigDoc == null ? file.find.close() : file.bigDoc!.closeBar();
      await settle(tester, 300);

      final tool = form == _Form.laidOut ? ed.TextTool.minifyJson : ed.TextTool.formatJson;
      final ran = await until(() => runTool(file, tool, 'Format', whole: true), () => true);
      say('${tool.name} $ran, now in the ${file.big ? 'big' : 'code'} editor');
      // What is drawn right after it, and until the colors are there.
      say('the pictures after it ${[await timed(() {}), await timed(() {})]} ms, stuck ${await until(() => settle(tester, 1500), () => true)}');
      say('a key after it ${await timed(() => file.bigDoc == null ? file.code.replaceSelection('x') : file.bigDoc!.insert('x', typed: true))} ms');
      core.work.close(tab);
      await settle(tester, 300);
    }
  }, timeout: const Timeout(Duration(minutes: 8)));
}
