import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:somme/phone/big_page.dart';

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('the title stays at the top as a page scrolls, on ${platform.name}', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(top: 47, bottom: 34);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        CupertinoApp(
          home: BigPage(
            title: 'Terminals',
            children: [for (var i = 0; i < 40; i++) SizedBox(height: 50, child: Text('row $i'))],
          ),
        ),
      );
      final title = find.text('Terminals');
      expect(title, findsOneWidget);
      expect(tester.widget<Text>(title).style!.fontSize, 33);

      Finder small() => find.byWidgetPredicate((it) => it is Text && it.data == 'Terminals' && it.style!.fontSize! < 33);
      for (final far in [60.0, 900.0]) {
        await tester.drag(find.byType(CustomScrollView), Offset(0, -far));
        await tester.pumpAndSettle();
        expect(small(), findsOneWidget);
        final at = tester.getRect(small());
        expect(at.top, greaterThanOrEqualTo(47), reason: 'under the clock');
        expect(at.bottom, lessThanOrEqualTo(47 + 56));
        platform == TargetPlatform.iOS ? expect(at.center.dx, closeTo(195, 1)) : expect(at.left, 16);
      }

      await tester.fling(find.byType(CustomScrollView), const Offset(0, 600), 6000);
      await tester.pumpAndSettle();
      expect(small(), findsNothing);
      expect(tester.widget<AnimatedOpacity>(find.ancestor(of: title, matching: find.byType(AnimatedOpacity)).first).opacity, 1);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
