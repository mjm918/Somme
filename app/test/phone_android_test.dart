// The phone app as it looks on Android, drawn without the core and with
// made-up servers. SHOTS=<folder> keeps pictures of the pages.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show DefaultMaterialLocalizations, InkWell, Switch;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/phone/home.dart';
import 'package:somme/phone/icons.dart';
import 'package:somme/phone/look.dart';
import 'package:somme/phone/parts.dart';
import 'package:somme/src/rust/api/data.dart' as data;

final _shots = Platform.environment['SHOTS'];
final _whole = GlobalKey();

Future<void> _fonts() async {
  final flutter = Platform.environment['FLUTTER_ROOT']!;
  final roboto = FontLoader('Roboto');
  for (final weight in ['Regular', 'Medium']) {
    final file = File('$flutter/bin/cache/artifacts/material_fonts/Roboto-$weight.ttf');
    roboto.addFont(file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)));
  }
  await roboto.load();
}

Future<void> _shot(WidgetTester tester, String name) async {
  final folder = _shots;
  if (folder == null) return;
  await tester.runAsync(() async {
    final drawn = _whole.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await drawn.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$folder/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
}

/// What moves starts with one frame, and is over after a second.
Future<void> _still(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(milliseconds: 100));
}

/// The wave under a finger lies over the words, so they are not what it meets.
Future<void> _tap(WidgetTester tester, String words) => tester.tap(find.text(words), warnIfMissed: false);

Future<void> _show(WidgetTester tester, Widget page, {Brightness brightness = Brightness.dark}) async {
  tester.view
    ..physicalSize = const Size(412 * 2, 915 * 2)
    ..devicePixelRatio = 2
    ..padding = const FakeViewPadding(top: 80, bottom: 48)
    ..viewPadding = const FakeViewPadding(top: 80, bottom: 48);
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _whole,
      child: CupertinoApp(debugShowCheckedModeBanner: false, localizationsDelegates: const [DefaultMaterialLocalizations.delegate], home: page),
    ),
  );
  await _still(tester);
}

data.HostDto _host(String label, String address) => data.HostDto(
  id: label,
  label: label,
  address: address,
  port: 22,
  username: 'deploy',
  hasPassword: false,
  tags: const [],
  createdAt: 0,
  updatedAt: 0,
  protocol: 'ssh',
);

/// Flutter wants the platform back before each test is over.
void _onAndroid(String what, Future<void> Function(WidgetTester tester) body) => testWidgets(what, (tester) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  try {
    await body(tester);
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
});

void main() {
  test('an error becomes a sentence, and names stay as they are', () {
    expect(sentence('the server hung up.'), 'The server hung up.');
    expect(sentence('shop.test did not answer.'), 'shop.test did not answer.');
    expect(sentence('/etc/motd is not yours.'), '/etc/motd is not yours.');
    expect(sentence('stopped.'), 'Stopped.');
    expect(sentence(''), '');
  });

  setUpAll(_fonts);

  _onAndroid('the pages, and the way between them', (tester) async {
    core.phone = true;
    core.library
      ..loaded = true
      ..hosts = [_host('web-1', '10.0.0.5'), _host('web-2', '10.0.0.6'), _host('db-primary', 'db.internal')];
    await _show(tester, const PhoneHome());
    expect(find.text('Terminals'), findsNWidgets(2));
    await _shot(tester, '1-terminals');
    await tester.tap(find.text('Servers'));
    await _still(tester);
    expect(find.text('web-1'), findsOneWidget);
    await _shot(tester, '2-servers');
    await tester.tap(find.text('Library'));
    await _still(tester);
    await _shot(tester, '3-library');
    await tester.tap(find.text('Activity'));
    await _still(tester);
    await _shot(tester, '4-activity');
    // Search is a button of each page here, not one beside the ways.
    expect(find.bySemanticsLabel('Search').hitTestable(), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    _onAndroid('rows, fields, switches and buttons in the ${brightness.name}', (tester) async {
      var on = true, taps = 0;
      final name = TextEditingController(text: 'web-1');
      await _show(
        tester,
        brightness: brightness,
        StatefulBuilder(
          builder: (context, draw) => PhonePage(
            title: 'web-1',
            sub: 'deploy@10.0.0.5',
            end: ButtonPair([(PhIcon.magnifyingGlass, 'Find', () {}), (PhIcon.dotsThree, 'More', () {})]),
            children: [
              Part(
                'This server',
                RowCard([
                  FieldRow('Name', name),
                  SwitchRow('Keep terminals running', sub: 'Also while the phone sleeps', on: on, onChanged: (now) => draw(() => on = now)),
                  PickRow('Lock after', value: 5, choices: const [(5, '5 minutes', PhIcon.check), (15, '15 minutes', PhIcon.check)], onPick: (_) {}),
                ]),
              ),
              Part(
                'Open now',
                RowCard([
                  ListRow(icon: PhIcon.terminalWindow, title: 'journalctl -fu shop-api', sub: '38 min', chevron: true, onTap: () => taps++),
                  ListRow(icon: PhIcon.folder, title: 'Files', sub: 'Opened yesterday', chevron: true, onTap: () {}),
                ]),
              ),
              LineField(controller: TextEditingController(), hint: 'A name for it'),
              Row(
                spacing: 8,
                children: [
                  Expanded(child: SolidButton('Deny', height: 48, onTap: () {})),
                  Expanded(child: SolidButton('Look at It', height: 48, main: true, onTap: () {})),
                ],
              ),
              Builder(
                builder: (context) => SolidButton(
                  'Delete',
                  danger: true,
                  onTap: () => askSheet(context, title: 'Delete web-1?', text: 'Its terminals close. The server itself stays.', yes: 'Delete', danger: true),
                ),
              ),
            ],
          ),
        ),
      );
      await _shot(tester, '5-parts-${brightness.name}');
      await tester.tap(find.byType(Switch));
      await _still(tester);
      expect(on, isFalse);
      await _tap(tester, 'journalctl -fu shop-api');
      expect(taps, 1);
      expect(find.byType(InkWell), findsWidgets);
      await _tap(tester, 'Lock after');
      await _still(tester);
      await _shot(tester, '6-menu-${brightness.name}');
      await _tap(tester, '15 minutes');
      await _still(tester);
      await _tap(tester, 'Delete');
      await _still(tester);
      await _shot(tester, '7-sheet-${brightness.name}');
      await _tap(tester, 'Cancel');
      await _still(tester);
      expect(find.text('Cancel'), findsNothing);
    });
  }

  _onAndroid('its colours come from the wallpaper', (tester) async {
    Look.seed = const Color(0xFF2E7D32);
    addTearDown(() => Look.seed = const Color(0xFF0A6CF0));
    late Look look;
    await _show(
      tester,
      Builder(
        builder: (context) {
          look = Look.of(context);
          return const SizedBox();
        },
      ),
    );
    expect(HSVColor.fromColor(look.main).hue, inInclusiveRange(90, 170), reason: 'green, like the wallpaper');
    // Words are easy to read on every button.
    double contrast(Color a, Color b) {
      final light = [a.computeLuminance(), b.computeLuminance()]..sort();
      return (light[1] + .05) / (light[0] + .05);
    }

    expect(contrast(look.main, look.onMain), greaterThan(4.5));
    expect(contrast(look.fill, look.onFill), greaterThan(4.5));
    expect(contrast(look.danger, look.onDanger), greaterThan(4.5));
    expect(contrast(look.card, look.t2), greaterThan(4.5));
  });
}
