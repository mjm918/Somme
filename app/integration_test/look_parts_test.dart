// What a look can move and add: the side panel, the list, icons, the
// background and stickers. Terminals must go on as if nothing happened.
//
//   flutter drive -d macos --profile --driver test_driver/integration_test.dart \
//     --target integration_test/look_parts_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/looks/looks.dart';
import 'package:somme/features/looks/sticker_layer.dart';
import 'package:somme/features/looks/sticker_tray.dart';
import 'package:somme/features/terminal/tab_view.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/terminal.dart' as rs;
import 'package:somme/shell/rail_item.dart';
import 'package:somme/theme/tokens.dart';
import 'package:somme/widgets/controls.dart';
import 'package:somme/widgets/stickers.dart';
import 'package:somme/widgets/surfaces.dart';

import 'support.dart';

const pink = <String, dynamic>{
  'name': 'Strawberry Milk',
  'colors': {
    'background': '#ffe6f0',
    'surface': '#fff4f8',
    'raised': '#ffffff',
    'text': '#4a1f35',
    'muted': '#8a4f6c',
    'border': '#f5c6da',
    'accent': '#d6367f',
    'onAccent': '#ffffff',
  },
  'terminal': {'background': '#fff0f6', 'text': '#4a1f35', 'cursor': '#d6367f'},
  'corners': 150,
  'glass': 90,
  'sidebar': {
    'place': 'bottom',
    'shape': 'floating',
    'size': 'large',
    'picked': 'accent',
    'color': '#ffc9de',
    'iconStickers': {'terminals': 'kitty', 'notes': 'strawberry'},
  },
  'icons': {'style': 'filled', 'color': '#c2256c'},
  'background': {
    'colors': ['#ffd6e7', '#ffeaf3', '#e9d9ff'],
    'pattern': 'hearts',
    'patternColor': '#ff8fbe',
    'strength': 45,
  },
  'terminalClear': 20,
  'stickers': [
    {'sticker': 'bow-heart', 'x': 100, 'y': 8, 'size': 90, 'tilt': 12, 'move': 'wiggle'},
    {'sticker': 'kitty', 'x': 97, 'y': 88, 'size': 130, 'move': 'float'},
    {'sticker': 'strawberry', 'x': 84, 'y': 97, 'size': 70, 'tilt': -14},
    {'sticker': 'bunny', 'x': 1, 'y': 97, 'size': 110},
  ],
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a look moves the side panel, dresses icons and adds stickers', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-parts');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A left-over temp folder is fine.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.isNotEmpty, why: 'the first terminal');
    final term = core.work.pane!;
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 90, why: 'the first prompt');
    core.settings.set({'motion': 'off'});
    rs.termRun(id: term.id, text: 'printf "\\033[31mred \\033[32mgreen \\033[33myellow \\033[34mblue \\033[35mpink \\033[36mcyan\\033[0m\\n"');
    await settle(tester, 1200);

    Tokens tokens() => Tokens.of(tester.element(find.byType(WindowGround).first));
    final window = tester.getSize(find.byType(WindowGround).first);
    final view = tester.element(find.byType(TermTabView).first);
    final id = term.id;
    Future<void> wear(Map<String, dynamic> parts) async {
      core.settings.endTrial();
      changeLook((look) => look.addAll(parts));
      await settle(tester, 700);
      expect(tester.takeException(), isNull);
      // The terminal is the one it was, not a new one.
      expect(tester.element(find.byType(TermTabView).first), same(view));
      expect(core.work.pane!.id, id);
    }

    await shot(tester, 'p0-as-always');
    final before = tester.getRect(find.byType(TermTabView).first);

    step('the side panel at every edge');
    await wear({
      'sidebar': {'place': 'right'},
    });
    expect(tester.getCenter(rail('Terminals')).dx, greaterThan(window.width - 60));
    expect(find.byKey(const ValueKey('look-trial-bar')), findsOneWidget);
    await shot(tester, 'p1-right');
    await wear({
      'sidebar': {'place': 'top', 'shape': 'bare', 'picked': 'edge'},
    });
    expect(tester.getCenter(rail('Terminals')).dy, lessThan(110));
    await shot(tester, 'p2-top-bare');
    await wear({
      'sidebar': {'place': 'bottom', 'names': true},
    });
    expect(tester.getCenter(rail('Terminals')).dy, greaterThan(window.height - 80));
    await shot(tester, 'p3-bottom-names');
    // Its places work where they are now.
    await tester.tap(rail('SSH'));
    await settle(tester, 700);
    expect(core.work.active, isNull);
    await shot(tester, 'p3-bottom-names-ssh');
    await tester.tap(rail('Notes'));
    await settle(tester, 700);
    await shot(tester, 'p3-bottom-names-notes');
    await tester.tap(rail('Terminals'));
    await settle(tester, 700);
    await wear({
      'sidebar': {'place': 'left', 'shape': 'floating', 'names': true, 'size': 'large'},
      'layout': {'list': 'right', 'spacing': 'roomy'},
    });
    await shot(tester, 'p4-left-floating-list-right');
    await tester.tap(rail('SSH'));
    await settle(tester, 700);
    await shot(tester, 'p4-ssh-list-right');
    await tester.tap(rail('Settings'));
    await settle(tester, 700);
    await shot(tester, 'p4-settings-list-right');
    await tester.tap(rail('Terminals'));
    await settle(tester, 700);

    step('icons');
    await wear({
      'icons': {'style': 'duotone', 'color': '#c05cf0'},
      'sidebar': {
        'iconColors': {'ssh': '#ff9f0a', 'notes': '#30d158', 'secrets': '#ff453a'},
        'order': ['notes', 'terminals'],
        'hide': ['automations'],
      },
    });
    expect(rail('Automations'), findsNothing);
    expect(tester.getCenter(rail('Notes')).dy, lessThan(tester.getCenter(rail('Terminals')).dy));
    await shot(tester, 'p5-duotone');

    step('a whole theme');
    await wear(pink);
    expect(core.look.theme!.background, 0xfff0f6, reason: 'the terminal took the look’s color');
    expect(tokens().dress.stickers.length, 4);
    await shot(tester, 'p6-pink');
    await tester.tap(rail('Settings'));
    await settle(tester, 700);
    await shot(tester, 'p6-pink-settings');
    await tester.tap(rail('Terminals'));
    await settle(tester, 700);

    step('stickers by hand');
    core.settings.endTrial();
    await settle(tester, 600);
    openLookChat();
    await waitFor(tester, find.byKey(const ValueKey('look-chat')));
    await tester.tap(find.text('Stickers'));
    await waitFor(tester, find.byType(StickerTray));
    await shot(tester, 's1-tray');
    await fill(tester, 'Find a sticker', 'kitty');
    await settle(tester, 400);
    final tile = find.descendant(of: find.byType(StickerTray), matching: find.byWidgetPredicate((w) => w is StickerPicture && w.name == 'kitty'));
    expect(tile, findsOneWidget);
    await tester.tap(tile);
    await settle(tester, 600);
    expect(tokens().dress.stickers.single.name, 'kitty');
    expect(find.text('Trying a new look'), findsOneWidget);
    final placed = find.descendant(of: find.byType(StickerLayer), matching: find.byType(StickerView));
    final from = tester.getCenter(placed);

    // A drag takes it along, a drag of its corner makes it bigger.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: from);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(from + const Offset(1, 1));
    await settle(tester, 300);
    await shot(tester, 's2-on-sticker');
    await mouse.down(from);
    for (var i = 0; i < 10; i++) {
      await mouse.moveBy(const Offset(18, -12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    // Let go, it stays right there, also while the theme fades.
    core.settings.set({'motion': 'full'});
    await tester.pump(const Duration(milliseconds: 16));
    final put = tester.getCenter(placed);
    await mouse.up();
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect((tester.getCenter(placed) - put).distance, lessThan(2), reason: 'the sticker jumped');
    }
    core.settings.set({'motion': 'off'});
    await settle(tester, 500);
    final there = tester.getCenter(placed);
    expect(there.dx, closeTo(from.dx + 180, 25));
    expect(there.dy, closeTo(from.dy - 120, 25));
    final size = tokens().dress.stickers.single.size;
    final corner = tester.getRect(placed).bottomRight;
    await mouse.moveTo(there);
    await settle(tester, 200);
    await mouse.moveTo(corner);
    await mouse.down(corner);
    for (var i = 0; i < 8; i++) {
      await mouse.moveBy(const Offset(10, 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await mouse.up();
    await settle(tester, 500);
    expect(tokens().dress.stickers.single.size, greaterThan(size + 40));
    await shot(tester, 's3-bigger');

    step('a picture of the user’s own');
    final picture = File('${dir.path}/my cat.png');
    await tester.runAsync(() async {
      final paint = ui.PictureRecorder();
      Canvas(paint)
        ..drawCircle(const Offset(100, 100), 95, Paint()..color = const Color(0xFF7C4DFF))
        ..drawCircle(const Offset(70, 85), 12, Paint()..color = Colors.white)
        ..drawCircle(const Offset(130, 85), 12, Paint()..color = Colors.white);
      final image = await paint.endRecording().toImage(200, 200);
      picture.writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    });
    await tester.runAsync(() => addOwnPictures([picture.path]));
    await settle(tester, 700);
    expect(ownPictures.names, hasLength(1));
    expect(tokens().dress.stickers.map((spot) => spot.name), ['kitty', ownPictures.names.single]);
    await fill(tester, 'Find a sticker', '');
    await settle(tester, 500);
    expect(find.text('Your pictures'), findsOneWidget);
    await shot(tester, 's4-own-picture');
    // A file that is no picture is turned away.
    final fake = File('${dir.path}/fake.png')..writeAsStringSync('hello');
    await tester.runAsync(() => addOwnPictures([fake.path]));
    await settle(tester, 400);
    expect(ownPictures.names, hasLength(1));

    // While the panel is open no sticker sits on its buttons, not even one
    // at the window's far edge.
    changeStickers((all) => all[0] = all[0].at(x: 100, y: 100));
    await settle(tester, 500);
    expect(tester.getRect(placed.first).right, lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('look-chat'))).left));
    changeStickers((all) => all[0] = all[0].at(x: 50, y: 40));
    await settle(tester, 300);

    // Kept, they stay, and with the panel closed clicks go through them.
    await tester.tap(find.widgetWithText(WButton, 'Keep'));
    await settle(tester, 600);
    expect(core.settings.looks.single['stickers'], hasLength(2));
    lookChatOpen.value = false;
    await settle(tester, 700);
    final at = tester.getCenter(placed.first);
    final hit = HitTestResult();
    tester.binding.hitTestInView(hit, at, tester.view.viewId);
    expect(hit.path.any((entry) => entry.target == tester.renderObject(placed.first)), isFalse);
    await shot(tester, 's5-kept');

    // The ✕ removes one.
    openLookChat();
    await settle(tester, 700);
    await mouse.moveTo(tester.getCenter(placed.first));
    await settle(tester, 300);
    await tester.tap(find.bySemanticsLabel('Remove sticker').first);
    await settle(tester, 500);
    expect(tokens().dress.stickers, hasLength(1));
    lookChatOpen.value = false;
    core.settings.endTrial();
    await settle(tester, 300);
    expect(tester.getRect(find.byType(TermTabView).first), before, reason: 'the terminal is where it was at the start');

    step('a small window');
    await wear({
      ...pink,
      'sidebar': {'place': 'left', 'size': 'large', 'names': true},
    });
    tester.view.physicalSize = Size(900 * tester.view.devicePixelRatio, 420 * tester.view.devicePixelRatio);
    addTearDown(tester.view.reset);
    await settle(tester, 600);
    expect(tester.takeException(), isNull);
    await shot(tester, 'p7-small');

    // A long row of names at the bottom of a narrow window: Settings is
    // still there, and its card is all inside the window.
    await wear({
      ...pink,
      'sidebar': {'place': 'bottom', 'size': 'large', 'names': true},
    });
    const narrow = Size(720, 480);
    tester.view.physicalSize = narrow * tester.view.devicePixelRatio;
    await settle(tester, 600);
    expect(tester.takeException(), isNull);
    final gear = find.byWidgetPredicate((w) => w is SidebarRow && w.label == 'Settings');
    expect(tester.getRect(gear).right, lessThanOrEqualTo(narrow.width));
    expect(tester.getRect(gear).left, greaterThan(narrow.width / 2));
    final name = tester.getRect(find.descendant(of: gear, matching: find.text('Settings')));
    expect(name.bottom, lessThanOrEqualTo(tester.getRect(gear).bottom), reason: 'the name is inside its button');
    await mouse.moveTo(tester.getCenter(gear));
    await settle(tester, 700);
    final card = find.textContaining('Look, terminals, AI');
    expect(card, findsOneWidget);
    expect(tester.getRect(card).left, greaterThanOrEqualTo(8));
    expect(tester.getRect(card).right, lessThanOrEqualTo(narrow.width - 8));
    await shot(tester, 'p8-narrow');
    await mouse.moveTo(const Offset(300, 200));
    await settle(tester, 300);
    resetLook();
    await settle(tester, 300);
  });
}
