import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/terminal/term_controller.dart';
import 'package:somme/phone/big_text.dart';
import 'package:somme/phone/computers.dart';
import 'package:somme/phone/home.dart' show PhoneHome;
import 'package:somme/phone/open_terms.dart';
import 'package:somme/phone/phone_app.dart';
import 'package:somme/phone/system.dart';
import 'package:somme/phone/terminal_page.dart';
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/devices.dart' as dv;
import 'package:somme/src/rust/api/terminal.dart' as rs;
import 'package:somme/src/rust/frb_generated.dart';

import 'phone_alerts.dart';
import 'phone_boards.dart';
import 'phone_pages.dart';
import 'phone_saved.dart';
import 'phone_speed.dart';

/// The phone app on a real phone, with its real core. The server it connects
/// to runs on the computer the phone is linked to: `scripts/phone-test.sh`
/// starts one that lets in a key made for this run only.
///
/// A line `SHOT name` asks that script for a picture of the phone's screen.
// Told at the start, so that one build runs against any server.
final _host = given('SSH_HOST')!;
final _port = int.parse(given('SSH_PORT')!);
final _user = given('SSH_USER')!;
final _key = given('SSH_KEY')!;
final _beat = given('BEAT_FILE')!;

final _clock = Stopwatch()..start();
// Prints straight to the console the script reads. In a fast build `print`
// goes to the system's log only.
void say(String what) => stdout.writeln('PHONE ${(_clock.elapsedMilliseconds / 1000).toStringAsFixed(1)}s $what');

/// Holds a finger on [what]. A menu that opens under a finger takes it away
/// from the page, and only passed on like this does the page hear of it, as it
/// does on a phone. Otherwise the same thing can't be held twice.
Future<void> holdOn(WidgetTester tester, Finder what) async {
  final binding = tester.binding as LiveTestWidgetsFlutterBinding;
  binding.shouldPropagateDevicePointerEvents = true;
  try {
    await tester.longPress(what);
  } finally {
    binding.shouldPropagateDevicePointerEvents = false;
  }
}

Future<void> settle(WidgetTester tester, [int ms = 500]) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> until(WidgetTester tester, bool Function() ok, String why, {int seconds = 20}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 30));
    if (ok()) return;
  }
  final shown = {
    for (final e in find.byType(Text).evaluate())
      if ((e.widget as Text).data case final String d when d.trim().isNotEmpty) d,
  };
  fail('Waited $seconds s for $why. On screen: $shown');
}

Future<void> see(WidgetTester tester, Finder what, {int seconds = 20}) => until(tester, () => what.evaluate().isNotEmpty, '$what', seconds: seconds);

Future<void> shot(WidgetTester tester, String name) async {
  await settle(tester, 700);
  say('SHOT $name');
  await settle(tester, 2600);
}

/// Back to the pages, from wherever the test is.
Future<void> home(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  // Sheets lie over the whole app, pages under them.
  final here = tester.element(find.byType(PhoneHome, skipOffstage: false));
  Navigator.of(here, rootNavigator: true).popUntil((route) => route.isFirst);
  Navigator.of(here).popUntil((route) => route.isFirst);
  await settle(tester, 900);
}

final _failed = <String>[];

/// Whether a step runs this time.
bool wanted(String name) => _only?.any(name.contains) ?? true;

/// One thing tried by itself, from the pages on. When it fails, the others
/// are still tried: a new build for each would take long.
Future<void> part(WidgetTester tester, String name, Future<void> Function() tries) async {
  if (!wanted(name)) return;
  await home(tester);
  say(name);
  try {
    await tries();
  } on Object catch (e, trace) {
    _failed.add(name);
    say('SHOT 99-failed-${_failed.length}');
    say('MISSED $name: $e\n${trace.toString().split('\n').where((line) => line.contains('integration_test')).take(4).join('\n')}');
    await settle(tester, 2500);
  }
}

/// Text as the phone's keyboard sends it. `enterText` works only in slow
/// (debug) builds.
Future<void> type(WidgetTester tester, Finder field, String text) async {
  final editable = tester.state<EditableTextState>(find.descendant(of: field, matching: find.byType(EditableText), matchRoot: true));
  if (!editable.widget.focusNode.hasFocus) {
    editable.requestKeyboard();
    await settle(tester, 400);
  }
  editable.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    ),
  );
  await settle(tester, 120);
}

/// A letter as the phone's keyboard sends it to a big file.
void keyed(BigTextState to, String letter) {
  final text = '${to.currentTextEditingValue!.text}$letter';
  to.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    ),
  );
}

/// The blue key of the phone's keyboard.
Future<void> enter(WidgetTester tester, Finder field) async {
  tester.state<EditableTextState>(find.descendant(of: field, matching: find.byType(EditableText))).performAction(TextInputAction.send);
  await settle(tester, 60);
}

/// What the script hands the app as it starts it. The phone keeps that from
/// Dart, so the system is asked.
String? given(String name) {
  final system = ffi.DynamicLibrary.process();
  final room = system.lookupFunction<ffi.Pointer<ffi.Uint8> Function(ffi.Size), ffi.Pointer<ffi.Uint8> Function(int)>('malloc');
  final ask = system.lookupFunction<ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Uint8>), ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Uint8>)>('getenv');
  final asked = room(name.length + 1);
  asked.asTypedList(name.length + 1).setAll(0, [...utf8.encode(name), 0]);
  final value = ask(asked);
  if (value == ffi.nullptr) return null;
  var end = 0;
  while (value[end] != 0) {
    end++;
  }
  return utf8.decode(value.asTypedList(end));
}

/// Which part runs: the app is started anew for each.
final _part = given('PHONE_TEST_PART') ?? 'walk';

/// Only the steps with one of these words in their name, to look at one again.
final _only = given('PHONE_TEST_ONLY')?.split(',');

/// The script's stand-in for Somme Cloud and GitHub, when it has one.
final _cloud = given('SOMME_CLOUD_URL');

/// Signing in with GitHub shows the stand-in's page [place] instead, which
/// sends the phone's browser back to the app like GitHub's does.
void _github(String place) => core.openPage = (url) => _show(url?.replaceFirst('https://github.com/login/oauth/authorize', '$_cloud/$place'));
late final void Function(String? url) _show;

/// Face ID asks a person, so this test does without.
Future<void> noFace(WidgetTester tester) async {
  if (find.byType(CupertinoSwitch).evaluate().isEmpty) return;
  await tester.tap(find.byType(CupertinoSwitch));
  await settle(tester, 200);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('from the first start to a terminal', (tester) async {
    // Errors of the app itself, which the test would only count.
    final before = FlutterError.onError;
    FlutterError.onError = (details) {
      say('ERROR ${details.exceptionAsString()}\n${details.stack}');
      before?.call(details);
    };
    addTearDown(() => FlutterError.onError = before);
    try {
      await switch (_part) {
        'account' => _account(tester),
        'away' => _away(tester),
        'keep' => _keep(tester),
        'again' => _again(tester),
        'pages' => pages(tester),
        'saved' => saved(tester),
        'speed' => speed(tester),
        'boards' => boards(tester),
        _ => _walk(tester),
      };
      expect(_failed, isEmpty);
      say('PASSED');
      say('DONE');
    } on Object catch (e, trace) {
      say('SHOT 99-failed');
      say('FAILED $e\n${trace.toString().split('\n').where((line) => line.contains('phone_test')).take(4).join('\n')}');
      await settle(tester, 2500);
      say('DONE');
      rethrow;
    }
  }, timeout: const Timeout(Duration(minutes: 14)));
}

/// Starts the app as a phone that never had it, in the dark.
Future<void> begin(WidgetTester tester, {Directory? into}) async {
  await RustLib.init();
  final dir = into ?? Directory.systemTemp.createTempSync('somme-phone');
  if (into == null) {
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
  }
  await tester.pumpWidget(PhoneApp(testDir: dir.path));
  final look = tester.platformDispatcher;
  addTearDown(look.clearAllTestValues);
  look.platformBrightnessTestValue = Brightness.dark;
  await see(tester, find.text('Continue with GitHub'));
  _show = core.openPage!;
}

/// The folder of the two parts that need the same phone twice.
Directory get _same => Directory('${Directory.systemTemp.path}/somme-phone-same');

/// A server that holds terminals: the way there is cut, dies silently, and
/// the phone is put away, each while a command prints.
Future<void> _keep(WidgetTester tester) async {
  if (_same.existsSync()) _same.deleteSync(recursive: true);
  _same.createSync();
  await begin(tester, into: _same);
  await tester.tap(find.text('Use Without an Account'));
  await see(tester, find.text('Make a master password'));
  await noFace(tester);
  for (final field in [find.byType(CupertinoTextField).first, find.byType(CupertinoTextField).last]) {
    await type(tester, field, 'correct horse battery');
  }
  await tester.tap(find.text('Make It'));
  await until(tester, () => core.vault.unlocked, 'the vault to open');
  final server = await connect(tester, keep: true);
  expect(server.frame!.held, isTrue);
  await shot(tester, '51-kept');

  String shown() => rs.termBlockText(id: server.id, block: server.blocks.last.id) ?? '';
  int last() => int.tryParse(shown().trim().split('\n').last.split(' ').last) ?? 0;
  Future<void> count(int to) async {
    rs.termRun(id: server.id, text: 'for i in \$(seq 1 $to); do echo line \$i; sleep 1; done');
    await until(tester, () => server.busy && last() >= 3, 'it to count');
  }

  void whole(int to) => expect(shown().trim().split('\n'), [for (var i = 1; i <= to; i++) 'line $i'], reason: 'no line is lost, and none shows twice');

  say('the way is cut');
  await count(70);
  say('CUT');
  await until(tester, () => server.finding, 'the cut to show');
  final cut = DateTime.now();
  await until(tester, () => !server.finding && server.frame!.status == rs.StatusKind.connected, 'the way back');
  say('back after ${DateTime.now().difference(cut).inMilliseconds} ms, at line ${last()}');

  say('the way dies and says nothing');
  final before = DateTime.now();
  say('FREEZE 40');
  await until(tester, () => server.finding, 'the dead way to show', seconds: 45);
  say('it showed after ${DateTime.now().difference(before).inSeconds} s');
  await see(tester, find.text('Try Now'));
  await shot(tester, '52-finding');
  await until(tester, () => !server.finding && server.frame!.status == rs.StatusKind.connected, 'the way back', seconds: 60);
  say('back after ${DateTime.now().difference(before).inSeconds} s, at line ${last()}');
  await settle(tester, 600);
  expect(find.text('Try Now'), findsNothing);
  await until(tester, () => server.frame!.atPrompt, 'it to end', seconds: 100);
  whole(70);
  await shot(tester, '53-found');

  say('the phone is put away');
  final ran = <DateTime>[];
  Timer.periodic(const Duration(seconds: 1), (_) => ran.add(DateTime.now()));
  await count(75);
  say('AWAY 60');
  await settle(tester, 4000);
  await until(tester, () => ran.last.difference(ran.first).inSeconds >= 62, 'being back', seconds: 120);
  final home = DateTime.now();
  await until(tester, () => !server.finding && last() >= 55, 'what it missed');
  say('it showed all ${DateTime.now().difference(home).inMilliseconds} ms after it was back, at line ${last()}');
  await until(tester, () => server.frame!.atPrompt, 'it to end', seconds: 60);
  whole(75);

  say('closing it while something runs');
  await count(300);
  await tester.tap(find.bySemanticsLabel('More'));
  await tester.pump();
  await see(tester, find.text('Close Terminal'));
  await settle(tester, 400);
  await tester.tap(find.text('Close Terminal'));
  await see(tester, find.text('Stop and Close'));
  await shot(tester, '54-still-runs');
  await tester.tap(find.text('Keep It Running'));
  await settle(tester, 600);
  expect(openTerms.all, [server]);
}

/// The same phone, after the system ended Somme.
Future<void> _again(WidgetTester tester) async {
  await RustLib.init();
  addTearDown(() {
    try {
      _same.deleteSync(recursive: true);
    } on FileSystemException {
      // The core may still hold a file.
    }
  });
  await tester.pumpWidget(PhoneApp(testDir: _same.path));
  tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
  await see(tester, find.text('Your master password'));
  await noFace(tester);
  await type(tester, find.byType(CupertinoTextField).last, 'correct horse battery');
  await settle(tester, 200);
  await tester.tap(find.text('Unlock'));
  await until(tester, () => core.vault.unlocked, 'the vault to open');
  await until(tester, () => openTerms.all.isNotEmpty && openTerms.all.single.frame?.status == rs.StatusKind.connected, 'the terminal to come back');
  final server = openTerms.all.single;
  await settle(tester, 1500);
  await shot(tester, '55-came-back');
  await tester.tap(find.text('shop-prod').last);
  await see(tester, find.byType(TerminalPage));
  await until(tester, () => server.busy, 'the command, which still runs');
  final text = rs.termBlockText(id: server.id, block: server.blocks.last.id)!.trim().split('\n');
  say('at ${text.last}');
  expect(text, [for (var i = 1; i <= text.length; i++) 'line $i']);
  expect(text.length, greaterThan(5));
  await shot(tester, '56-its-page');
  await tester.tap(find.bySemanticsLabel('More'));
  await see(tester, find.text('Close Terminal'));
  await settle(tester, 400);
  await tester.tap(find.text('Close Terminal'));
  await see(tester, find.text('Stop and Close'));
  await settle(tester, 400);
  await tester.tap(find.text('Stop and Close'));
  await until(tester, () => openTerms.all.isEmpty && phoneChoices.held.isEmpty, 'it to close');
  await settle(tester, 2500);
  say('LEFT');
  await settle(tester, 1500);
}

/// A new phone, for someone who has an account, a vault and a server.
Future<void> _account(WidgetTester tester) async {
  await begin(tester);

  // The account's server is a real one that does not know it. Its answer
  // means the phone trusts a real certificate and got through.
  say('an account that is not there');
  _github('far');
  await tester.tap(find.text('Continue with GitHub'));
  await until(tester, () => core.notes.showing.isNotEmpty, 'the sign-in to fail', seconds: 45);
  final said = core.notes.showing.last.text;
  say('it says: $said');
  await shot(tester, '30-no-such-account');
  expect(said, contains('404'));
  expect(core.account.value?.signedIn ?? false, isFalse);
  expect(find.text('Continue with GitHub'), findsOneWidget);

  say('signing in');
  _github('near');
  await tester.tap(find.text('Continue with GitHub'));
  await see(tester, find.text('Your master password'), seconds: 45);
  await shot(tester, '31-its-password');
  await noFace(tester);
  await type(tester, find.byType(CupertinoTextField).last, 'correct horse battery');
  await settle(tester, 200);
  await tester.tap(find.text('Unlock'));
  await until(tester, () => core.vault.unlocked, 'the vault to open');
  await see(tester, find.text('Servers'));
  await tester.tap(find.text('Servers').last);
  await see(tester, find.text('shop-prod'));
  await shot(tester, '32-its-servers');
  await alertSteps(tester);
}

/// Puts the phone's app behind another one while a command runs on the
/// server. The command writes the time to a file on the script's side, which
/// tells how long it went on.
Future<void> _away(WidgetTester tester) async {
  await begin(tester);
  await tester.tap(find.text('Use Without an Account'));
  await see(tester, find.text('Make a master password'));
  await noFace(tester);
  for (final field in [find.byType(CupertinoTextField).first, find.byType(CupertinoTextField).last]) {
    await type(tester, field, 'correct horse battery');
  }
  await tester.tap(find.text('Make It'));
  await until(tester, () => core.vault.unlocked, 'the vault to open');
  final server = await connect(tester);
  // When the phone lets the app run, this writes down each second.
  final ran = <DateTime>[];
  Timer.periodic(const Duration(seconds: 1), (_) => ran.add(DateTime.now()));
  rs.termRun(id: server.id, text: r'while sleep 1; do date +%s | tee -a ' + _beat + '; done');
  await until(tester, () => server.busy, 'the command to run');
  for (final seconds in const [45, 240]) {
    ran.clear();
    say('AWAY $seconds');
    await settle(tester, 4000);
    await until(tester, () => ran.isNotEmpty && ran.last.difference(ran.first).inSeconds >= seconds, 'being back', seconds: seconds + 60);
    await settle(tester, 4000);
    var still = Duration.zero;
    for (var i = 1; i < ran.length; i++) {
      final gap = ran[i].difference(ran[i - 1]);
      if (gap > still) still = gap;
    }
    say('back: the app stood still for ${still.inSeconds} s, the terminal is ${server.frame?.status.name}: ${server.frame?.statusText}');
    await shot(tester, '40-back-after-$seconds');
  }
}

/// Saves the script's server and opens a terminal on it.
Future<TermController> connect(WidgetTester tester, {bool shots = false, bool keep = false}) async {
  say('a server');
  final key = await data.keyImport(label: 'test', privateKey: utf8.decode(base64.decode(_key)));
  await data.hostSave(
    draft: data.HostDraft(
      label: 'shop-prod',
      address: _host,
      port: _port,
      username: _user,
      password: const data.SecretChange.keep(),
      keyId: key.id,
      tags: const [],
    ),
  );
  await core.library.reload();
  await tester.tap(find.text('Servers'));
  await see(tester, find.text('shop-prod'));
  await settle(tester, 300);
  if (shots) await shot(tester, '05-servers');
  await tester.tap(find.text('shop-prod'));
  await see(tester, find.text('Keep terminals running'));
  await settle(tester, 700);
  if (shots) await shot(tester, '05a-server');
  await tester.tap(find.text('Terminal'));
  // The first time, the phone asks if Somme may use this network. Until
  // someone taps Allow, nothing gets through.
  for (var i = 0; i < 20 && find.text('Trust and Connect').evaluate().isEmpty; i++) {
    await settle(tester, 4000);
    if (find.text('Try Again').evaluate().isEmpty) continue;
    if (i == 0) await shot(tester, '05b-no-way-there');
    say('waiting for the network');
    await tester.tap(find.text('Try Again'));
  }
  await see(tester, find.text('Trust and Connect'), seconds: 5);
  if (shots) await shot(tester, '06-new-key');
  await tester.tap(find.text('Trust and Connect'));
  if (keep) {
    // Asked only until the server has the small program.
    final asks = find.text('Keep Them Running');
    bool ready() => openTerms.all.isNotEmpty && (openTerms.all.first.frame?.atPrompt ?? false);
    await until(tester, () => asks.evaluate().isNotEmpty || ready(), 'the question or a prompt', seconds: 40);
    if (asks.evaluate().isNotEmpty) {
      await shot(tester, '50-keep');
      await tester.tap(asks);
    }
  }
  await until(tester, () => openTerms.all.isNotEmpty && (openTerms.all.first.frame?.atPrompt ?? false), 'a prompt on the server', seconds: 40);
  return openTerms.all.first;
}

Future<void> _walk(WidgetTester tester) async {
  await begin(tester);
  final look = tester.platformDispatcher;

  say('welcome');
  await shot(tester, '01-welcome');
  look.platformBrightnessTestValue = Brightness.light;
  await shot(tester, '01-welcome-light');
  look.platformBrightnessTestValue = Brightness.dark;

  say('a new vault');
  await tester.tap(find.text('Use Without an Account'));
  await see(tester, find.text('Make a master password'));
  await shot(tester, '02-password');
  await type(tester, find.byType(CupertinoTextField).first, 'correct horse battery');
  await type(tester, find.byType(CupertinoTextField).last, 'correct horse batter');
  await settle(tester, 200);
  await noFace(tester);
  await tester.tap(find.text('Make It'));
  await see(tester, find.text('The two passwords are not the same.'));
  await shot(tester, '03-not-the-same');
  await type(tester, find.byType(CupertinoTextField).last, 'correct horse battery');
  await settle(tester, 200);
  await tester.tap(find.text('Make It'));
  await until(tester, () => core.vault.unlocked, 'the vault to open');
  await see(tester, find.text('Your computers show here'));
  await shot(tester, '04-no-computers');

  final server = await connect(tester, shots: true);
  await shot(tester, '07-first-prompt');

  bool done(TermController term, String command) =>
      (term.frame?.atPrompt ?? false) && term.blocks.any((block) => block.command == command && block.phase == rs.BlockPhase.done);
  String output(TermController term, String command) =>
      rs.termBlockText(id: term.id, block: term.blocks.lastWhere((block) => block.command == command).id) ?? '';
  final box = find.descendant(of: find.byType(TerminalPage), matching: find.byType(CupertinoTextField));
  Future<void> run(TermController term, String command) async {
    await type(tester, box.last, command);
    await settle(tester, 120);
    await enter(tester, box.last);
    await until(tester, () => done(term, command), '“$command” to end');
  }

  say('commands');
  await tester.tap(box.last);
  await settle(tester, 900);
  await shot(tester, '08-typing');
  await run(server, 'echo hello from the phone');
  expect(output(server, 'echo hello from the phone'), 'hello from the phone');
  await run(server, r"printf '\033[1;32mgreen\033[0m and \033[44mblue\033[0m\n'; seq -s' ' 1 60");
  await run(server, 'tput cols; false');
  say('columns ${output(server, 'tput cols; false')}, the page has ${server.frame!.columns}');
  expect(output(server, 'tput cols; false'), '${server.frame!.columns}');
  await shot(tester, '09-ran');

  say('the grey rest of a past command, and Tab takes it');
  await type(tester, box.last, 'echo hel');
  await shot(tester, '10-ghost');
  await tester.tap(find.text('tab'));
  await settle(tester, 300);
  expect(tester.widget<CupertinoTextField>(box.last).controller!.text, 'echo hello from the phone');
  await tester.tap(find.text('esc'));
  await settle(tester, 200);
  expect(tester.widget<CupertinoTextField>(box.last).controller!.text, '');

  say('the four arrows');
  await tester.tap(find.bySemanticsLabel(RegExp('^Arrow keys')));
  await settle(tester, 300);
  await tester.tap(find.text('↑'));
  await settle(tester, 200);
  expect(tester.widget<CupertinoTextField>(box.last).controller!.text, 'tput cols; false');
  await shot(tester, '11-arrows');
  await tester.tap(find.text('↓'));
  await tester.tap(find.bySemanticsLabel('Back to the other keys'));
  await settle(tester, 300);

  expect(find.text('Run a command'), findsOneWidget);

  say('a program that asks');
  await type(tester, box.last, r'read -r "?Go on? " a; echo "you said $a"');
  await settle(tester, 100);
  await enter(tester, box.last);
  await until(tester, () => server.busy, 'the program to run');
  await see(tester, find.text('Type to read'));
  await settle(tester, 600);
  FocusManager.instance.primaryFocus?.unfocus();
  await shot(tester, '12-asks');
  await tester.tap(find.text('1').last);
  await settle(tester, 200);
  await tester.tap(find.bySemanticsLabel('Send'));
  await until(tester, () => server.frame!.atPrompt, 'the answer to arrive');
  expect(rs.termBlockText(id: server.id, block: server.blocks.last.id), contains('you said 1'));

  say('a program that fills the screen');
  await run(server, 'seq 1 200 > /tmp/somme-phone-test.txt');
  await type(tester, box.last, 'less /tmp/somme-phone-test.txt; rm /tmp/somme-phone-test.txt');
  await settle(tester, 100);
  await enter(tester, box.last);
  await until(tester, () => server.frame!.altScreen, 'less to fill the screen');
  await settle(tester, 900);
  await shot(tester, '13-less');
  // The page counts for the program too: its last line is over the box.
  expect(server.frame!.lines, greaterThan(10));
  await tester.tap(box.last);
  await settle(tester, 900);
  await shot(tester, '14-less-typing');
  await type(tester, box.last, '\u200b\u200bq');
  await until(tester, () => server.frame!.atPrompt, 'less to end');
  FocusManager.instance.primaryFocus?.unfocus();
  await settle(tester, 500);

  say('a long output, and back to its end');
  await run(server, 'seq 1 400');
  await settle(tester, 400);
  await tester.fling(find.byType(CustomScrollView).last, const Offset(0, 500), 2500);
  await settle(tester, 1200);
  await shot(tester, '15-scrolled');
  await tester.tap(find.bySemanticsLabel('Go to the newest line'));
  await settle(tester, 600);

  say('the menus');
  await holdOn(tester, find.textContaining('400').last);
  await settle(tester, 500);
  await tester.tapAt(const Offset(20, 300));
  await settle(tester, 500);
  await tester.tap(find.bySemanticsLabel('More'));
  await see(tester, find.text('Copy All'));
  await shot(tester, '16-more');
  await tester.tap(find.text('Bigger Text'));
  await settle(tester, 600);
  expect(phoneChoices.textSize, 13.5);
  look.platformBrightnessTestValue = Brightness.light;
  await shot(tester, '17-light');
  look.platformBrightnessTestValue = Brightness.dark;
  phoneChoices.textSize = 12.5;

  say('a computer of the account');
  await tester.tap(find.bySemanticsLabel('Back'));
  await settle(tester, 700);
  await see(tester, find.text('Open now'));
  await tester.tap(find.bySemanticsLabel('Back'));
  await settle(tester, 700);
  core.account.value = const data.AccountDto(signedIn: true, login: 'octocat', name: 'Mona');
  core.devices.value = const dv.DevicesDto(
    thisName: 'Phone',
    allowed: false,
    others: [
      dv.DeviceDto(id: 'far', name: 'MacBook Pro', os: 'macos', seen: 0),
      dv.DeviceDto(id: 'off', name: 'Mac mini', os: 'macos', seen: 0),
      dv.DeviceDto(id: 'phone', name: 'Old phone', os: 'ios', seen: 0),
    ],
    approved: [],
    visits: [],
  );
  await see(tester, find.text('Now say yes\non your computer'));
  expect(find.text('Old phone'), findsNothing);
  await shot(tester, '18-ask');
  final twin = await dv.devicesTestTwin(name: 'MacBook Pro');
  core.devices.read();
  await until(tester, () => computers.of(twin).tabs != null, 'the terminals open there');
  // The page before still fades out, and takes taps until it is gone.
  await settle(tester, 700);
  await tester.tap(find.text('Terminals').last);
  await see(tester, find.text('MacBook Pro'));
  await settle(tester, 900);
  await shot(tester, '19-terminals');
  look.platformBrightnessTestValue = Brightness.light;
  await shot(tester, '20-terminals-light');
  look.platformBrightnessTestValue = Brightness.dark;

  say('joining one');
  final tab = computers.of(twin).tabs!.single;
  final copy = openTerms.join(twin, 'MacBook Pro', tab.id);
  await until(tester, () => copy.frame?.atPrompt ?? false, 'the same terminal over the link');
  await settle(tester, 500);
  await tester.tap(find.text(tab.name ?? tab.server ?? tab.title).first);
  await see(tester, find.byType(TerminalPage));
  await settle(tester, 900);
  await run(copy, 'echo both see this');
  await until(tester, () => done(server, 'echo both see this'), 'it to show in the first one too');
  await shot(tester, '21-joined');
  // What was just run is not under the box.
  expect(tester.getBottomLeft(find.text('echo both see this').last).dy, lessThan(tester.getTopLeft(box.last).dy - 60));
  // The first window takes the lead with a size of its own.
  rs.termResize(id: server.id, columns: 100, lines: 30, cellWidth: 8, cellHeight: 16);
  rs.termRun(id: server.id, text: 'seq -s" " 1 80');
  await until(tester, () => copy.frame!.sizedFor != null, 'the other window to lead');
  await shot(tester, '22-sized-there');
  await tester.tap(find.text('Fit Here'));
  await until(tester, () => copy.frame!.sizedFor == null, 'the phone to lead again');
  await shot(tester, '23-fits');
  await tester.tap(find.bySemanticsLabel('Back'));
  await settle(tester, 700);

  say('settings, and locking');
  await tester.tap(find.bySemanticsLabel('You and settings'));
  await see(tester, find.text('Lock Now'));
  await shot(tester, '24-you');
  await tester.tap(find.text('Lock Now'));
  await see(tester, find.text('Your master password'));
  await shot(tester, '25-locked');
  await type(tester, find.byType(CupertinoTextField).last, 'wrong');
  await settle(tester, 200);
  await tester.tap(find.text('Unlock'));
  await settle(tester, 1500);
  expect(core.vault.unlocked, isFalse);
  await shot(tester, '26-wrong');
  await type(tester, find.byType(CupertinoTextField).last, 'correct horse battery');
  await settle(tester, 200);
  await tester.tap(find.text('Unlock'));
  await until(tester, () => core.vault.unlocked, 'the vault to open again');
  // The same page as before, and the terminals went on.
  await see(tester, find.text('Lock Now'));
  expect(server.frame!.status, rs.StatusKind.connected);
  if (_cloud == null) return;

  // What is here goes into the new account, for the next part to find.
  say('signing in from here');
  // The lock's page still fades out, and takes taps until it is gone.
  await settle(tester, 900);
  _github('near');
  await tester.tap(find.text('Sign in with GitHub'));
  await until(tester, () => (core.account.value?.signedIn ?? false) || core.notes.showing.isNotEmpty, 'the sign-in', seconds: 45);
  expect(core.notes.showing.map((note) => note.text), isEmpty);
  await see(tester, find.text('Somme Test'));
  await shot(tester, '27-signed-in');
}
