// How the editor copes with big files. Not part of the usual run: it only
// prints numbers. Give the sizes in megabytes with SOMME_BIG, like "20,100".
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/core/work_tab.dart';
import 'package:somme/features/editor/editor_actions.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/big.dart' as bg;

import 'support.dart';

const _sizes = String.fromEnvironment('SOMME_BIG', defaultValue: '20');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('big files', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-big');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A left-over temp folder is fine.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    // The app starts in a terminal. The vault waits for a page that needs it.
    await waitUntil(tester, () => core.work.termTabs.isNotEmpty, why: 'the first terminal');
    core.work.go(Section.hosts);
    await waitFor(tester, find.text('Welcome to Somme'));
    await fill(tester, 'Master password', 'correct horse battery');
    await fill(tester, 'Type it again', 'correct horse battery');
    await tester.tap(find.text('Make vault'));
    await waitFor(tester, find.text('No hosts yet'));

    for (final size in _sizes.split(',').map(int.parse)) {
      final path = '${dir.path}/big-$size.log';
      final line = '2026-12-13T05:00:00Z INFO  worker-7 request served in 12ms path=/api/items/42 status=200\n';
      final out = File(path).openSync(mode: FileMode.write);
      final chunk = (line * 10000).codeUnits;
      for (var written = 0; written < size * 1024 * 1024; written += chunk.length) {
        out.writeFromSync(chunk);
      }
      out.closeSync();
      final lines = File(path).lengthSync() ~/ line.length;

      final clock = Stopwatch()..start();
      await core.work.openInTab(path);
      final read = clock.elapsedMilliseconds;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final shown = clock.elapsedMilliseconds;
      final tab = core.work.active as EditorTab;
      final file = tab.group.active!;

      Future<int> timed(void Function() act) async {
        final clock = Stopwatch()..start();
        act();
        await tester.pump();
        return clock.elapsedMilliseconds;
      }

      // A file this big is kept in the core.
      final doc = file.bigDoc!;
      final type = [for (var i = 0; i < 5; i++) await timed(() => doc.insert('x', typed: true))];
      final toEnd = await timed(() => doc.move(bg.BigMove.end));
      final typeEnd = [for (var i = 0; i < 5; i++) await timed(() => doc.insert('y', typed: true))];
      final undo = await timed(doc.undo);
      final scroll = [for (var i = 0; i < 5; i++) await timed(() => doc.vertical.jumpTo(doc.vertical.position.maxScrollExtent * (i + 1) / 7))];
      clock
        ..reset()
        ..start();
      final count = await bg.bigCount(
        id: doc.id,
        run: 900000 + size,
        query: const bg.BigQuery(text: 'status=200', matchCase: true, pattern: false),
      );
      final counted = clock.elapsedMilliseconds;
      clock.reset();
      final saved = await saveFile(file);
      final save = clock.elapsedMilliseconds;
      debugPrint(
        'BIG ${size}MB $lines lines: read ${read}ms, shown ${shown}ms, type $type ms, to end ${toEnd}ms, '
        'type at end $typeEnd ms, undo ${undo}ms, scroll $scroll ms, count $count in ${counted}ms, '
        'save ${saved ? '' : 'FAILED '}${save}ms, rss ${ProcessInfo.currentRss ~/ (1024 * 1024)}MB',
      );
      core.work.close(tab);
      await tester.pump(const Duration(milliseconds: 200));
    }
  });
}
