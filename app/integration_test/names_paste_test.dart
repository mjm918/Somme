import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/terminal/term_controller.dart';
import 'package:somme/main.dart';
import 'package:somme/platform/native.dart';
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'support.dart';

/// Puts things on a clipboard of the test's own, so the user's stays as it is.
const _copy = '''
ObjC.import('AppKit');
function run([board, kind, ...paths]) {
  const b = \$.NSPasteboard.pasteboardWithName(board);
  b.clearContents;
  if (kind === 'files') b.writeObjects(\$(paths.map((p) => \$.NSURL.fileURLWithPath(p))));
  else if (kind === 'text') b.setStringForType(paths[0], 'public.utf8-plain-text');
  else b.setDataForType(\$.NSData.dataWithContentsOfFile(paths[0]), kind);
}
''';

/// A tab's name typed and ended with Enter, and copied pictures pasted into
/// a program as the paths of their files, here and on a server.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tab names and pasted pictures', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-paste-test');
    final board = 'app.somme.test.${dir.path.split('-').last}';
    Native.testBoard = board;
    addTearDown(() {
      Native.testBoard = null;
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    final tab = core.work.termTabs.first;
    final term = tab.pane;
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 30, why: 'the shell prompt');

    step('Enter ends a tab name');
    tab.renameAsk.value++;
    await waitFor(tester, field('Tab name'));
    await tester.enterText(field('Tab name'), 'my work');
    // The app leaves both keys to the box: Space types, Enter is done.
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.space), isFalse);
    expect(field('Tab name'), findsOneWidget);
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isFalse, reason: 'the tab must not take Enter for a click');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(field('Tab name'), findsNothing);
    expect(tab.name, 'my work');
    expect(find.text('my work'), findsWidgets);
    await shot(tester, 'n1-renamed');

    step('and the terminal has the keyboard again');
    tester.testTextInput.enterText('echo typed-after');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await waitUntil(tester, () => term.blocks.isNotEmpty && term.blocks.last.command == 'echo typed-after', why: 'the typed command');
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, why: 'the prompt');

    if (!Platform.isMacOS) return;

    Future<void> copy(String kind, [List<String> paths = const []]) async {
      final done = await tester.runAsync(() => Process.run('osascript', ['-l', 'JavaScript', '-e', _copy, board, kind, ...paths]));
      expect(done!.exitCode, 0, reason: '${done.stderr}');
    }

    final jpeg = '${dir.path}/copied.jpg';
    final made = await tester.runAsync(
      () => Process.run('sips', [
        '-s',
        'format',
        'jpeg',
        '/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns',
        '--out',
        jpeg,
      ]),
    );
    expect(File(jpeg).existsSync(), isTrue, reason: '${made!.stderr}');

    /// Pastes into `cat`, which prints what it gets, and gives that back.
    Future<String> pasteIntoCat(TermController term) async {
      term.run('cat');
      await waitUntil(tester, () => term.blocks.last.command == 'cat' && !(term.frame?.atPrompt ?? true), why: 'cat to run');
      await settle(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      String said() => (rs.termBlockText(id: term.id, block: term.blocks.last.id) ?? '').replaceAll(RegExp(r'\s'), '');
      await waitUntil(tester, () => said().isNotEmpty, why: 'the paste');
      await settle(tester);
      final text = said();
      rs.termSend(id: term.id, bytes: Uint8List.fromList([13, 4]));
      await waitUntil(tester, () => term.frame?.atPrompt ?? false, why: 'cat to end');
      return text;
    }

    step('a picture copied in a chat app: only a JPEG, no text');
    await copy('public.jpeg', [jpeg]);
    final here = await pasteIntoCat(term);
    expect(here, endsWith('/picture.jpg'));
    expect(File(here).readAsBytesSync(), File(jpeg).readAsBytesSync());
    expect(FileStat.statSync(File(here).parent.path).mode & 0x3f, 0, reason: 'only the user may look');
    File(here).parent.deleteSync(recursive: true);
    await shot(tester, 'n2-pasted');

    step('a picture file copied in Finder: its own path');
    await copy('files', [jpeg]);
    expect(await pasteIntoCat(term), File(jpeg).absolute.path);

    step('on a server: copied there first');
    final sshd = await TestSshd.start(tester, dir);
    if (sshd == null) {
      step('no sshd on this computer, the server part left out');
      return;
    }
    addTearDown(sshd.stop);
    expect(await core.vault.setup('a test master password', remember: false), isNull);
    final key = await data.keyImport(label: 'test server', privateKey: sshd.clientKey);
    final saved = await data.hostSave(
      draft: data.HostDraft(
        label: 'pictures',
        address: '127.0.0.1',
        port: sshd.port,
        username: sshd.user,
        keyId: key.id,
        password: const data.SecretChange.keep(),
        tags: const [],
      ),
    );
    await waitUntil(tester, () => core.library.host(saved.id) != null, why: 'the SSH host');
    core.work.openHost(core.library.host(saved.id)!);
    await waitFor(tester, find.text('Trust and connect'), seconds: 30);
    await tester.tap(find.text('Trust and connect'));
    final remote = core.work.pane!;
    await waitUntil(tester, () => remote.frame?.atPrompt ?? false, seconds: 30, why: 'the server prompt');
    // The question about the server's key gave the keyboard back to the
    // first terminal.
    remote.focusAsk.value++;
    await settle(tester);
    final there = await pasteIntoCat(remote);
    expect(there, matches(r'^/tmp/somme-[0-9a-f]{32}/picture\.jpg$'));
    expect(File(there).readAsBytesSync(), File(jpeg).readAsBytesSync());
    expect(FileStat.statSync(File(there).parent.path).mode & 0x3f, 0, reason: 'only the user may look');
    File(there).parent.deleteSync(recursive: true);
    await shot(tester, 'n3-pasted-on-server');
  });
}
