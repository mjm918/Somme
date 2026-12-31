import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:somme/phone/activity.dart';
import 'package:somme/phone/activity_page.dart';
import 'package:somme/src/rust/api/devices.dart' as dv;
import 'package:somme/src/rust/api/news.dart' as nw;

void main() {
  testWidgets('a script too long to show whole can be denied here, not allowed', (tester) async {
    const laptop = dv.DeviceDto(id: 'laptop', name: 'MacBook Pro', os: 'macos', seen: 0);
    Map<String, Object> ask(int id, bool cut) => {
      'id': id,
      'who': 'Claude Code',
      'host': 'web-1',
      'script': 'ls -la',
      'reason': 'It changes files.',
      'since': id,
      'cut': cut,
    };
    activity.pretend(
      laptop,
      nw.NewsEvent.news(
        json: jsonEncode({
          'asks': [ask(1, false), ask(2, true)],
          'runs': <Object>[],
        }),
      ),
    );
    expect(activity.asks.map((asked) => asked.cut), [false, true]);
    const tooLong = 'It is too long to show whole here. Read it and allow it on MacBook Pro.';
    for (final asked in activity.asks) {
      await tester.pumpWidget(
        CupertinoApp(
          home: SingleChildScrollView(child: AskSheet(asked, key: ValueKey(asked.id))),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Allow Once'), asked.cut ? findsNothing : findsOneWidget);
      expect(find.text(tooLong), asked.cut ? findsOneWidget : findsNothing);
      expect(find.text('Deny'), findsOneWidget);
    }
  });
}
