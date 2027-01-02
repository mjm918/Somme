import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:somme/features/looks/looks.dart';
import 'package:somme/shell/rail_item.dart';
import 'package:somme/theme/app_themes.dart';
import 'package:somme/theme/dress.dart';
import 'package:somme/theme/tokens.dart';
import 'package:somme/widgets/app_icon.dart';
import 'package:somme/widgets/controls.dart';
import 'package:somme/widgets/stickers.dart';

/// What a look says beside its colors: the side panel, icons, background
/// and stickers.
void main() {
  test('a look without these is as Somme has always been', () {
    final dress = Dress.fromLook({'name': 'Old', 'corners': 120});
    expect(dress.sidebar.place, Place.left);
    expect(dress.sidebar.thick, 58);
    expect(dress.iconStyle, IconStyle.line);
    expect(dress.iconColor, isNull);
    expect(dress.gap, 1);
    expect(dress.terminalClear, 0);
    expect(dress.stickers, isEmpty);
  });

  test('a look’s side panel, icons and layout are read', () {
    final dress = Dress.fromLook({
      'sidebar': {
        'place': 'bottom',
        'shape': 'floating',
        'size': 'large',
        'names': true,
        'picked': 'edge',
        'color': '#ffc0d9',
        'iconColors': {'ssh': '#ff0000', 'notes': 'nonsense'},
        'iconStickers': {'terminals': 'kitty'},
        'order': ['notes', 'ssh', 'notes'],
        'hide': ['automations'],
      },
      'icons': {'style': 'duotone', 'color': '#e0559a'},
      'layout': {'list': 'right', 'spacing': 'roomy'},
      'background': {
        'colors': ['#ffe3ef', '#ffd0e4'],
        'pattern': 'hearts',
        'strength': 40,
      },
      'terminalClear': 25,
    });
    final bar = dress.sidebar;
    expect((bar.place, bar.shape, bar.size, bar.picked), (Place.bottom, SidebarShape.floating, SidebarSize.large, Picked.edge));
    expect(bar.across, isTrue);
    expect(bar.color, const Color(0xFFFFC0D9));
    expect(bar.iconColors, {'ssh': const Color(0xFFFF0000)});
    expect(bar.iconStickers['terminals'], 'kitty');
    expect(bar.order, ['notes', 'ssh'], reason: 'a place is there once');
    expect(bar.hide, {'automations'});
    expect(dress.iconStyle, IconStyle.duotone);
    expect(dress.listRight, isTrue);
    expect(dress.gap, greaterThan(1));
    expect(dress.ground.pattern, Pattern.hearts);
    expect(dress.terminalClear, .25);
  });

  test('values that make no sense are Somme’s own', () {
    final dress = Dress.fromLook({
      'sidebar': {'place': 'middle', 'size': 9, 'order': 'ssh'},
      'icons': 'big',
      'stickers': [
        {'sticker': 7},
        'kitty',
        {'sticker': 'kitty', 'x': 900, 'size': 2, 'move': 'dance'},
      ],
    });
    expect(dress.sidebar.place, Place.left);
    expect(dress.sidebar.size, SidebarSize.normal);
    expect(dress.sidebar.order, isEmpty);
    final sticker = dress.stickers.single;
    expect((sticker.x, sticker.size, sticker.move), (100, 24, StickerMove.still));
  });

  test('a sticker stays inside the window, and is written as it is read', () {
    const window = Size(1200, 700);
    const spot = StickerSpot(name: 'kitty', size: 100, move: StickerMove.float);
    expect(spot.box(window), const Rect.fromLTWH(1100, 600, 100, 100));
    expect(spot.at(x: 0, y: 50).box(window), const Rect.fromLTWH(0, 300, 100, 100));
    // In a small window it is smaller, and still inside.
    final small = spot.box(const Size(550, 700));
    expect(small, const Rect.fromLTWH(500, 650, 50, 50));
    final again = StickerSpot.read(spot.toLook());
    expect(again.toLook(), spot.toLook());
  });

  test('every sticker has its picture, and every picture its name', () {
    final files = {
      for (final file in Directory('assets/stickers').listSync())
        if (file.path.endsWith('.webp')) file.uri.pathSegments.last.replaceAll('.webp', ''),
    };
    expect(stickerNames.difference(files), isEmpty);
    expect(files.difference(stickerNames), isEmpty);
    expect(stickerKinds.values.expand((names) => names).length, stickerNames.length, reason: 'none is in two kinds');
  });

  test('the other icon styles have every icon the app uses', () {
    // The codes of the icons, from the icon package's own list.
    final config = File('.dart_tool/package_config.json').readAsStringSync();
    final root = RegExp(r'"rootUri":\s*"(file://[^"]*lucide_icons_flutter[^"]*)"').firstMatch(config)![1]!;
    final list = File.fromUri(Uri.parse('$root/lib/lucide_icons_300.dart')).readAsStringSync();
    final codes = {
      for (final m in RegExp(r'IconData (\w+)\s*=\s*(?:const )?(?:Lucide)?IconData\w*\(\s*(0x[0-9a-fA-F]+|\d+)').allMatches(list)) m[1]!: int.parse(m[2]!),
    };
    expect(codes.length, greaterThan(1000));
    final used = <String>{};
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.contains('/phone/')) continue;
      used.addAll([for (final m in RegExp(r'LucideIcons300\.(\w+)').allMatches(file.readAsStringSync())) m[1]!]);
    }
    for (final font in ['Thin', 'Bold', 'Fill', 'Duo', 'DuoBack']) {
      final has = _codes(File('assets/fonts/Icons/Somme$font.ttf').readAsBytesSync());
      final missing = [
        for (final name in used)
          if (codes[name] case final code? when !has.contains(code)) name,
      ];
      // The back of a two-shade icon is empty for plain signs.
      expect(missing, isEmpty, reason: 'Somme$font.ttf');
    }
  });

  test('only plain icons take the look’s color', () {
    final theme = AppTheme.fromLook({
      'name': 'Pink',
      'colors': {
        'background': '#fff0f6',
        'surface': '#ffffff',
        'raised': '#ffffff',
        'text': '#4a2136',
        'muted': '#7a4a62',
        'border': '#f3cadd',
        'accent': '#d6367f',
      },
      'icons': {'color': '#c2256c'},
    });
    final t = Tokens.from(theme);
    expect(AppIcon.tinted(t, t.tx), const Color(0xFFC2256C));
    expect(AppIcon.tinted(t, null), const Color(0xFFC2256C));
    expect(AppIcon.tinted(t, t.bad), t.bad, reason: 'a warning keeps its color');
    expect(AppIcon.tinted(t, t.onAccent), t.onAccent);
  });

  test('a card beside an icon stays inside the window', () {
    const window = Size(900, 600), card = Size(240, 60);
    for (final place in Place.values) {
      for (final at in const [Offset(4, 4), Offset(860, 4), Offset(4, 560), Offset(860, 560), Offset(440, 300)]) {
        final spot = CardSpot(at & const Size(36, 34), place).getPositionForChild(window, card) & card;
        expect(const Rect.fromLTWH(8, 8, 884, 584).expandToInclude(spot), const Rect.fromLTWH(8, 8, 884, 584), reason: '$place $at');
      }
    }
    // In the middle it is right beside its icon.
    expect(CardSpot(const Offset(440, 560) & const Size(36, 34), Place.bottom).getPositionForChild(window, card), const Offset(338, 488));
  });

  test('stickers put down while the model was thinking stay', () {
    Map<String, dynamic> look(List<Map<String, dynamic>> stickers) => {'name': 'A', 'stickers': stickers};
    List<String> names(List<Map<String, dynamic>> all) => [for (final one in all) '${one['sticker']}'];
    final one = {'sticker': 'kitty', 'x': 10}, two = {'sticker': 'ribbon', 'x': 50}, three = {'sticker': 'star', 'x': 90};
    // The model left them alone: what the hand did counts, also a removal.
    expect(names(stickersAfter(asked: look([one]), now: look([one, two]), made: look([one]))), ['kitty', 'ribbon']);
    expect(names(stickersAfter(asked: look([one]), now: look([]), made: look([one]))), isEmpty);
    // It changed them too: both are there.
    expect(names(stickersAfter(asked: look([one]), now: look([one, two]), made: look([three]))), ['star', 'ribbon']);
    expect(names(stickersAfter(asked: look([one]), now: look([one]), made: look([three]))), ['star']);
  });

  testWidgets('an icon on a main button keeps the button’s text color', (tester) async {
    final theme = AppTheme.fromLook({
      'name': 'Pink',
      'dark': true,
      'colors': {'background': '#1e1f22', 'text': '#ffffff', 'onAccent': '#ffffff', 'accent': '#c2306e'},
      'icons': {'style': 'filled', 'color': '#c2306e'},
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: sommeTheme(theme),
        home: Row(
          children: [
            WButton(label: 'Main', icon: LucideIcons300.check, primary: true, onTap: () {}),
            WButton(label: 'Other', icon: LucideIcons300.x, onTap: () {}),
          ],
        ),
      ),
    );
    Color? ink(IconData icon) =>
        (tester.widget<RichText>(find.descendant(of: find.byWidgetPredicate((w) => w is AppIcon && w.icon == icon), matching: find.byType(RichText)).first).text
                as TextSpan)
            .style
            ?.color;
    expect(ink(LucideIcons300.check), const Color(0xFFFFFFFF));
    expect(ink(LucideIcons300.x), const Color(0xFFC2306E));
  });
}

/// The character codes a font file has.
Set<int> _codes(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final found = <int>{};
  for (var i = 0; i < data.getUint16(4); i++) {
    final at = 12 + i * 16;
    if (String.fromCharCodes(bytes.sublist(at, at + 4)) != 'cmap') continue;
    final table = data.getUint32(at + 8);
    for (var k = 0; k < data.getUint16(table + 2); k++) {
      final sub = table + data.getUint32(table + 4 + k * 8 + 4);
      if (data.getUint16(sub) == 4) {
        final count = data.getUint16(sub + 6) ~/ 2;
        for (var s = 0; s < count; s++) {
          final end = data.getUint16(sub + 14 + s * 2), start = data.getUint16(sub + 16 + count * 2 + s * 2);
          for (var c = start; c <= end && c != 0xFFFF; c++) {
            found.add(c);
          }
        }
      } else if (data.getUint16(sub) == 12) {
        for (var g = 0; g < data.getUint32(sub + 12); g++) {
          for (var c = data.getUint32(sub + 16 + g * 12); c <= data.getUint32(sub + 20 + g * 12); c++) {
            found.add(c);
          }
        }
      }
    }
  }
  return found;
}
