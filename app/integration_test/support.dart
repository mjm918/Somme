// Shared by the tests that run the real app with its real core.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:somme/features/library/common.dart' show PageSearch;
import 'package:somme/shell/app_shell.dart' show NavRow;
import 'package:somme/widgets/controls.dart' show WButton, WIconButton;
import 'package:somme/shell/rail_item.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/frb_generated.dart';
import 'package:window_manager/window_manager.dart';

/// Where pictures of the screens go. No pictures when empty.
const shotsDir = String.fromEnvironment('SOMME_SHOTS');

bool _started = false;

/// Starts the bridge to the core and sizes the window. Runs once.
Future<void> startRealApp() async {
  if (_started) return;
  _started = true;
  WidgetsBinding.instance.addObserver(_KeepDrawing());
  _KeepDrawing.fix(WidgetsBinding.instance.lifecycleState);
  await RustLib.init();
  await windowManager.ensureInitialized();
  await windowManager.setSize(const Size(1320, 840));
}

/// macOS tells the app it is hidden when its window is covered or on another
/// desktop, and Flutter then stops drawing. A test waiting for the next
/// frame would hang for good. And an app that is not in front loses its
/// keyboard: Flutter takes it from whatever had it, so the test's next key
/// goes nowhere. Someone working on this computer does both all the time.
/// So the app under test is told it is in front, whatever macOS says, one
/// step at a time, as Flutter wants these changes made.
class _KeepDrawing with WidgetsBindingObserver {
  static void fix(AppLifecycleState? state) {
    final next = switch (state) {
      AppLifecycleState.paused => AppLifecycleState.hidden,
      AppLifecycleState.hidden => AppLifecycleState.inactive,
      AppLifecycleState.inactive => AppLifecycleState.resumed,
      _ => null,
    };
    if (next == null) return;
    scheduleMicrotask(() {
      if (WidgetsBinding.instance.lifecycleState == state) WidgetsBinding.instance.handleAppLifecycleStateChanged(next);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => fix(state);
}

final _clock = Stopwatch()..start();

/// Says in the log which step the test is on, and when.
void step(String what) => debugPrint('STEP ${(_clock.elapsedMilliseconds / 1000).toStringAsFixed(1)}s  $what');

Future<void> settle(WidgetTester tester, [int ms = 400]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Pumps until [ok] is true. Fails with [why] after [seconds].
Future<void> waitUntil(WidgetTester tester, bool Function() ok, {int seconds = 20, required String why}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 50));
    if (ok()) return;
  }
  final onScreen = [
    for (final e in find.byType(Text).evaluate())
      if ((e.widget as Text).data case final String d when d.trim().isNotEmpty) d,
  ];
  // Who has the keyboard tells a lost key from a slow answer.
  final keys = FocusManager.instance.primaryFocus;
  final has = '${keys?.debugLabel ?? keys?.context?.widget.runtimeType}, app ${WidgetsBinding.instance.lifecycleState?.name}';
  fail('Waited $seconds s for $why. Keyboard at: $has. On screen: ${onScreen.take(80).map((t) => t.replaceAll('\n', ' / ')).join(' | ')}');
}

/// Pumps until [what] is on screen, then lets motion finish.
Future<void> waitFor(WidgetTester tester, Finder what, {int seconds = 20, String? why}) async {
  await waitUntil(tester, () => what.evaluate().isNotEmpty, seconds: seconds, why: why ?? '$what');
  await settle(tester, 700);
}

/// Saves a picture of the whole app as it is drawn now.
Future<void> shot(WidgetTester tester, String name) async {
  if (shotsDir.isEmpty) return;
  await settle(tester, 300);
  final boundary = appBoundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    Directory(shotsDir).createSync(recursive: true);
    File('$shotsDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
  debugPrint('SHOT $name');
}

/// A place on the sidebar rail, by its name. A count may follow the name.
Finder rail(String name) =>
    find.byWidgetPredicate((w) => (w is SidebarRow && (w.label == name || w.label.startsWith('$name · '))) || (w is NavRow && w.label == name));

Finder field(String hint) => find.widgetWithText(TextField, hint);

/// The + over the list of terminals. A click starts a terminal where the
/// tab in front is; a right click lists what else a new tab can hold.
final Finder newTabPlus = find.byWidgetPredicate((w) => w is WIconButton && w.label.contains('Right-click for'));

/// The ⌄ beside it, with the menu of what a new tab can hold.
final Finder newTabMenu = find.byWidgetPredicate((w) => w is WIconButton && w.label == 'New tab');

/// Clicks the field with this hint, then types into it. The click matters:
/// a field that lost the keyboard does not take typed text.
///
/// A built app takes text from the Mac's own keyboard only: what a test's
/// stand-in keyboard sends is dropped there, without a word. So in a built
/// app the text is put into the field itself.
Future<void> fill(WidgetTester tester, String hint, String text) async {
  await tester.tap(field(hint));
  await tester.pump(const Duration(milliseconds: 50));
  if (kDebugMode) {
    await tester.enterText(field(hint), text);
  } else {
    final box = tester.widget<TextField>(field(hint));
    box.controller!.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    box.onChanged?.call(text);
  }
  await tester.pump(const Duration(milliseconds: 50));
}

/// Presses Return in a one-line field with this hint, after [fill].
Future<void> submit(WidgetTester tester, String hint) async {
  if (kDebugMode) {
    await tester.testTextInput.receiveAction(TextInputAction.done);
  } else {
    final box = tester.widget<TextField>(field(hint));
    box.onSubmitted?.call(box.controller!.text);
  }
  await tester.pump(const Duration(milliseconds: 50));
}

/// A real SSH server on this computer, for the time of one test. It takes
/// one key, listens on 127.0.0.1 only, and logs in as whoever runs the test.
class TestSshd {
  TestSshd._(this._process, this.port, this.user, this.clientKey);

  final Process _process;
  final int port;
  final String user;

  /// The private key the server lets in.
  final String clientKey;

  /// Null where there is no sshd to run (Windows, or a bare CI box).
  static Future<TestSshd?> start(WidgetTester tester, Directory dir) async {
    const sshd = '/usr/sbin/sshd';
    final user = Platform.environment['USER'];
    if (!File(sshd).existsSync() || user == null) return null;
    return tester.runAsync<TestSshd?>(() async {
      final home = Directory('${dir.path}/sshd')..createSync(recursive: true);
      for (final name in ['hostkey', 'client']) {
        final made = await Process.run('ssh-keygen', ['-q', '-t', 'ed25519', '-N', '', '-f', '${home.path}/$name', '-C', 'somme-test']);
        if (made.exitCode != 0) return null;
      }
      File('${home.path}/client.pub').copySync('${home.path}/authorized_keys');
      // A port nobody uses: ask for any, note it, give it back.
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final process = await Process.start(sshd, [
        '-D',
        '-e',
        '-f',
        '/dev/null',
        '-p',
        '$port',
        '-h',
        '${home.path}/hostkey',
        '-o',
        'ListenAddress=127.0.0.1',
        '-o',
        'AuthorizedKeysFile=${home.path}/authorized_keys',
        '-o',
        'StrictModes=no',
        '-o',
        'UsePAM=no',
        '-o',
        'PasswordAuthentication=no',
        '-o',
        'KbdInteractiveAuthentication=no',
        '-o',
        'PidFile=${home.path}/pid',
        '-o',
        'Subsystem=sftp internal-sftp',
      ]);
      process.stderr.drain<void>();
      process.stdout.drain<void>();
      for (var i = 0; i < 50; i++) {
        try {
          final socket = await Socket.connect(InternetAddress.loopbackIPv4, port, timeout: const Duration(milliseconds: 200));
          socket.destroy();
          return TestSshd._(process, port, user, File('${home.path}/client').readAsStringSync());
        } on SocketException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      process.kill();
      return null;
    });
  }

  void stop() => _process.kill();
}

/// Every page's toolbar in the same order, as Mac toolbars have it: the
/// buttons, the main one last of them, then the search field at the far
/// right.
void expectSearchLast(WidgetTester tester) {
  final search = find.byType(PageSearch);
  if (search.evaluate().isEmpty) return;
  final field = tester.getRect(search.last);
  final buttons = find.byWidgetPredicate((w) => w is WButton || w is WIconButton);
  for (final element in buttons.evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.hasSize || !box.attached) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    // Only the buttons in the toolbar over the content.
    if (rect.center.dy > field.bottom || rect.center.dy < field.top || rect.left < 300) continue;
    if (rect.left >= field.left && rect.right <= field.right) continue;
    expect(rect.right <= field.left + 1, isTrue, reason: 'a toolbar button sits right of the search field');
  }
}

/// Presses a key.
///
/// A built app has no key names to look a key's place on the keyboard up by,
/// so the place is given here. The key goes once: the test's own tools send
/// it the way the Mac does, as key data and then the raw message. Sending the
/// key data here too made every press count twice.
Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  if (kDebugMode) {
    await tester.sendKeyEvent(key);
    await settle(tester, 300);
    return;
  }
  final physical = switch (key) {
    LogicalKeyboardKey.enter => PhysicalKeyboardKey.enter,
    LogicalKeyboardKey.escape => PhysicalKeyboardKey.escape,
    LogicalKeyboardKey.tab => PhysicalKeyboardKey.tab,
    LogicalKeyboardKey.arrowUp => PhysicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown => PhysicalKeyboardKey.arrowDown,
    _ => throw ArgumentError('press() does not know $key yet'),
  };
  await tester.sendKeyDownEvent(key, physicalKey: physical);
  await tester.sendKeyUpEvent(key, physicalKey: physical);
  await settle(tester, 300);
}
