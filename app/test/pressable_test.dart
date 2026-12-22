import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:somme/theme/app_themes.dart';
import 'package:somme/theme/tokens.dart';
import 'package:somme/widgets/pressable.dart';

void main() {
  /// A control with a text box in it, as a tab whose name is being typed.
  Future<(List<String>, FocusNode)> show(WidgetTester tester) async {
    final presses = <String>[];
    final box = FocusNode();
    addTearDown(box.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: sommeTheme(appThemes.first),
        home: Scaffold(
          body: Pressable(
            onTap: () => presses.add('tab'),
            builder: (_, _) => SizedBox(width: 200, child: TextField(focusNode: box)),
          ),
        ),
      ),
    );
    return (presses, box);
  }

  testWidgets('Enter and Space in a text box inside a control go to the box', (tester) async {
    final (presses, box) = await show(tester);
    box.requestFocus();
    await tester.pump();
    // Not taken by the app, so the system hands them to the box: Enter as
    // done, Space as a space.
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isFalse);
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.space), isFalse);
    expect(presses, isEmpty);
  });

  testWidgets('Enter and Space press the control that has the keyboard', (tester) async {
    final (presses, _) = await show(tester);
    // The control itself is the first stop.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(presses, ['tab', 'tab']);
  });
}
