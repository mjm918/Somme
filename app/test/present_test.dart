import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show PointerScrollEvent, kPrimaryButton, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:somme/features/board/board_model.dart';
import 'package:somme/features/board/board_present.dart';
import 'package:somme/theme/app_themes.dart';
import 'package:somme/theme/tokens.dart';
import 'package:somme/widgets/canvas_camera.dart';

/// Presenting a board: slides can be looked at up close.
void main() {
  Board three() {
    final board = Board();
    for (var i = 0; i < 3; i++) {
      board.add(BoardItem(id: 'f$i', kind: ItemKind.frame, x: i * 1000, y: 0, w: 800, h: 450, text: 'Slide ${i + 1}'));
    }
    return board;
  }

  Future<void> show(WidgetTester tester, {bool touch = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: sommeTheme(appThemes.first),
        home: Present(board: three(), close: touch ? const SizedBox(width: 40, height: 40) : null),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  SlideCamera camera(WidgetTester tester) => tester.widgetList<CameraPlane>(find.byType(CameraPlane)).last.camera as SlideCamera;
  Future<void> settle(WidgetTester tester) => tester.pumpAndSettle(const Duration(milliseconds: 16));

  testWidgets('a pinch on the trackpad makes the slide bigger, and a click shows it whole again', (tester) async {
    await show(tester);
    expect(camera(tester).zoom, 1);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(const Offset(300, 250));
    for (var i = 1; i <= 10; i++) {
      await pad.panZoomUpdate(
        const Offset(300, 250),
        scale: 1 + i * .15,
        timeStamp: Duration(milliseconds: i * 16),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pad.panZoomEnd();
    await settle(tester);
    expect(camera(tester).zoom, greaterThan(2));
    expect(find.textContaining('Click for the whole slide'), findsOneWidget);
    expect(find.textContaining('1 / 3'), findsOneWidget);

    // The first click doesn't move on.
    await tester.tapAt(const Offset(400, 300));
    await settle(tester);
    expect(camera(tester).zoom, closeTo(1, .001));
    expect(find.textContaining('1 / 3'), findsOneWidget);
    await tester.tapAt(const Offset(400, 300));
    await settle(tester);
    expect(find.textContaining('2 / 3'), findsOneWidget);
  });

  testWidgets('a click with a shaking hand is still a click', (tester) async {
    await show(tester);
    Future<void> shaky(int button, Offset by) async {
      final hand = await tester.startGesture(const Offset(400, 300), kind: PointerDeviceKind.mouse, buttons: button);
      for (var i = 0; i < 4; i++) {
        await hand.moveBy(by / 4);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await hand.up();
      await hand.removePointer();
      await settle(tester);
    }

    await shaky(kPrimaryButton, const Offset(8, 3));
    expect(find.textContaining('2 / 3'), findsOneWidget);
    await shaky(kSecondaryButton, const Offset(8, 3));
    expect(find.textContaining('1 / 3'), findsOneWidget, reason: 'the other button goes back');
    await shaky(kPrimaryButton, const Offset(120, 0));
    expect(find.textContaining('1 / 3'), findsOneWidget, reason: 'a real drag is no click');
  });

  testWidgets('up close a drag moves the slide, and it can not be lost', (tester) async {
    await show(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await settle(tester);
    final near = camera(tester);
    expect(near.zoom, greaterThan(2));
    final before = near.pan;
    await tester.dragFrom(const Offset(400, 300), const Offset(-80, 40), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(near.pan.dx, lessThan(before.dx - 40));
    expect(near.pan.dy, greaterThan(before.dy + 10));
    expect(find.textContaining('1 / 3'), findsOneWidget, reason: 'a drag is no click');

    // However far it is dragged, the slide fills the window.
    for (var i = 0; i < 12; i++) {
      await tester.dragFrom(const Offset(700, 500), const Offset(-600, -400), kind: PointerDeviceKind.mouse);
      await settle(tester);
    }
    final right = near.pan.dx + near.slide.right * near.zoom;
    expect(right, greaterThanOrEqualTo(800 - 33));

    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await settle(tester);
    expect(near.zoom, closeTo(1, .001));
  });

  testWidgets('the wheel zooms with Ctrl, moves when up close, and does nothing to a whole slide', (tester) async {
    await show(tester);
    Future<void> wheel(Offset by) async {
      tester.binding.handlePointerEvent(PointerScrollEvent(position: const Offset(400, 300), scrollDelta: by));
      await settle(tester);
    }

    await wheel(const Offset(0, 60));
    expect(camera(tester).zoom, 1);
    expect(camera(tester).pan, Offset.zero);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await wheel(const Offset(0, -300));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(camera(tester).zoom, greaterThan(2));
    final before = camera(tester).pan;
    await wheel(const Offset(0, 50));
    expect(camera(tester).pan.dy, lessThan(before.dy));
  });

  testWidgets('the keys and the right button still change slides, each slide whole', (tester) async {
    await show(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(find.textContaining('2 / 3'), findsOneWidget);
    expect(camera(tester).zoom, 1);
    await tester.tapAt(const Offset(400, 300), buttons: kSecondaryButton);
    await settle(tester);
    expect(find.textContaining('1 / 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await settle(tester);
    expect(find.textContaining('3 / 3'), findsOneWidget);
  });

  testWidgets('with fingers: a swipe moves on, a pinch zooms, and a swipe up close only moves the slide', (tester) async {
    await show(tester, touch: true);
    await tester.flingFrom(const Offset(600, 300), const Offset(-300, 0), 900);
    await settle(tester);
    expect(find.text('2 of 3'), findsOneWidget);

    final a = await tester.startGesture(const Offset(350, 300), pointer: 11);
    final b = await tester.startGesture(const Offset(450, 300), pointer: 12);
    for (var i = 0; i < 10; i++) {
      await a.moveBy(const Offset(-12, 0));
      await b.moveBy(const Offset(12, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await settle(tester);
    expect(camera(tester).zoom, greaterThan(1.8));
    expect(find.text('2 of 3'), findsOneWidget, reason: 'a pinch is no swipe');

    await tester.flingFrom(const Offset(600, 300), const Offset(-200, 0), 900);
    await settle(tester);
    expect(find.text('2 of 3'), findsOneWidget);
    expect(camera(tester).zoom, greaterThan(1.8));
  });
}
