import 'dart:ui';

import 'package:flutter/foundation.dart';

/// What a look says beside its colors and corners: the side panel, the
/// icons, which side things are on, what is behind everything, and the
/// stickers. It is read from the look file, which the core has made safe;
/// a value that can't be read here is Somme's own.
@immutable
class Dress {
  const Dress({
    this.sidebar = const SidebarDress(),
    this.iconStyle = IconStyle.line,
    this.iconColor,
    this.listRight = false,
    this.gap = 1,
    this.ground = const GroundDress(),
    this.terminalClear = 0,
    this.stickers = const [],
  });

  final SidebarDress sidebar;
  final IconStyle iconStyle;

  /// One color for every icon, or null for the normal ones.
  final Color? iconColor;

  /// The list of tabs is at the right.
  final bool listRight;

  /// The gaps between parts of the window, 1 as Somme's own.
  final double gap;
  final GroundDress ground;

  /// How much of the window's background shows through terminals, 0 to .7.
  final double terminalClear;
  final List<StickerSpot> stickers;

  static const plain = Dress();

  factory Dress.fromLook(Map<String, dynamic> look) {
    final icons = _map(look['icons']), layout = _map(look['layout']);
    return Dress(
      sidebar: SidebarDress._(_map(look['sidebar'])),
      iconStyle: _word(IconStyle.values, icons['style'], IconStyle.line),
      iconColor: _color(icons['color']),
      listRight: layout['list'] == 'right',
      gap: switch (layout['spacing']) {
        'tight' => .4,
        'roomy' => 1.9,
        _ => 1,
      },
      ground: GroundDress._(_map(look['background'])),
      terminalClear: _number(look['terminalClear'], 0, 0, 70) / 100,
      stickers: [
        if (look['stickers'] case final List all)
          for (final one in all.take(24))
            if (one is Map && one['sticker'] is String) StickerSpot.read(one),
      ],
    );
  }
}

/// An edge of the window.
enum Place { left, right, top, bottom }

enum SidebarShape { panel, floating, bare }

enum SidebarSize { small, normal, large }

/// How the place in use is marked on the side panel.
enum Picked { soft, accent, edge }

enum IconStyle { line, thin, bold, filled, duotone }

enum Pattern { none, dots, grid, stripes, checks, hearts, stars, paws, flowers, clouds, waves }

enum StickerMove { still, float, wiggle, bounce, spin }

/// The side panel: the bar of icons for the app's places.
@immutable
class SidebarDress {
  const SidebarDress({
    this.place = Place.left,
    this.shape = SidebarShape.panel,
    this.size = SidebarSize.normal,
    this.names = false,
    this.picked = Picked.soft,
    this.color,
    this.iconColors = const {},
    this.iconStickers = const {},
    this.order = const [],
    this.hide = const {},
  });

  final Place place;
  final SidebarShape shape;
  final SidebarSize size;
  final bool names;
  final Picked picked;
  final Color? color;

  /// By place: `terminals`, `ssh`, `notes`…
  final Map<String, Color> iconColors;
  final Map<String, String> iconStickers;
  final List<String> order;
  final Set<String> hide;

  factory SidebarDress._(Map look) {
    final colors = _map(look['iconColors']), stickers = _map(look['iconStickers']);
    return SidebarDress(
      place: _word(Place.values, look['place'], Place.left),
      shape: _word(SidebarShape.values, look['shape'], SidebarShape.panel),
      size: _word(SidebarSize.values, look['size'], SidebarSize.normal),
      names: look['names'] == true,
      picked: _word(Picked.values, look['picked'], Picked.soft),
      color: _color(look['color']),
      iconColors: {
        for (final one in colors.entries)
          if (_color(one.value) case final color?) '${one.key}': color,
      },
      iconStickers: {
        for (final one in stickers.entries)
          if (one.value is String) '${one.key}': one.value as String,
      },
      order: _words(look['order']).toSet().toList(),
      hide: _words(look['hide']).toSet(),
    );
  }

  bool get across => place == Place.top || place == Place.bottom;

  double get iconSize => switch (size) {
    SidebarSize.small => 15,
    SidebarSize.normal => 17,
    SidebarSize.large => 22,
  };

  /// How high one place is. Down the side it is as wide as the panel.
  double get row =>
      switch (size) {
        SidebarSize.small => 29.0,
        SidebarSize.normal => 34.0,
        SidebarSize.large => 43.0,
      } +
      (names ? 15 : 0);

  /// How wide one place is where the panel lies across.
  double get column =>
      switch (size) {
        SidebarSize.small => 34.0,
        SidebarSize.normal => 40.0,
        SidebarSize.large => 50.0,
      } +
      (names ? 28 : 0);

  /// The room the panel takes from the window: 58 as Somme has it.
  double get thick {
    if (across) return row + 20;
    return switch (size) {
          SidebarSize.small => 50.0,
          SidebarSize.normal => 58.0,
          SidebarSize.large => 68.0,
        } +
        (names ? 26 : 0);
  }
}

/// What is behind everything in the window.
@immutable
class GroundDress {
  const GroundDress({this.colors = const [], this.pattern = Pattern.none, this.patternColor, this.picture = '', this.strength = .3});

  /// Up to three, from the top left to the bottom right. None: made from
  /// the window's own color.
  final List<Color> colors;
  final Pattern pattern;
  final Color? patternColor;

  /// One of the user's own pictures, or nothing.
  final String picture;

  /// How strongly the pattern or the picture shows, 0 to 1.
  final double strength;

  factory GroundDress._(Map look) => GroundDress(
    colors: [
      if (look['colors'] case final List all)
        for (final one in all.take(3)) ?_color(one),
    ],
    pattern: _word(Pattern.values, look['pattern'], Pattern.none),
    patternColor: _color(look['patternColor']),
    picture: look['picture'] is String ? look['picture'] as String : '',
    strength: _number(look['strength'], 30, 0, 100) / 100,
  );
}

/// A sticker and where it sits.
@immutable
class StickerSpot {
  const StickerSpot({
    required this.name,
    this.x = 100,
    this.y = 100,
    this.size = 90,
    this.tilt = 0,
    this.move = StickerMove.still,
    this.clear = 0,
    this.behind = false,
  });
  final String name;

  /// In percent of the room there is: at 100 it touches the far edge.
  final double x, y;
  final double size;

  /// In degrees.
  final double tilt;
  final StickerMove move;
  final double clear;

  /// Behind the panels and terminals.
  final bool behind;

  factory StickerSpot.read(Map look) => StickerSpot(
    name: '${look['sticker']}',
    x: _number(look['x'], 100, 0, 100),
    y: _number(look['y'], 100, 0, 100),
    size: _number(look['size'], 90, 24, 400),
    tilt: _number(look['tilt'], 0, -180, 180),
    move: _word(StickerMove.values, look['move'], StickerMove.still),
    clear: _number(look['clear'], 0, 0, 80),
    behind: look['behind'] == true,
  );

  Map<String, dynamic> toLook() => {'sticker': name, 'x': x, 'y': y, 'size': size, 'tilt': tilt, 'move': move.name, 'clear': clear, 'behind': behind};

  StickerSpot at({double? x, double? y, double? size}) =>
      StickerSpot(name: name, x: x ?? this.x, y: y ?? this.y, size: size ?? this.size, tilt: tilt, move: move, clear: clear, behind: behind);

  /// How much smaller stickers are drawn in a small window, so they don't
  /// take it over. From 1100 by 680 on they have their own size.
  static double scale(Size window) => (window.width / 1100).clamp(0.0, window.height / 680).clamp(.45, 1.0);

  /// The sticker's box in a window of this size.
  Rect box(Size window) {
    final side = size * scale(window);
    return Offset((window.width - side) * x / 100, (window.height - side) * y / 100) & Size.square(side);
  }
}

Map _map(Object? value) => value is Map ? value : const {};

List<String> _words(Object? value) => [
  if (value is List)
    for (final one in value)
      if (one is String) one,
];

T _word<T extends Enum>(List<T> words, Object? value, T or) => words.firstWhere((word) => word.name == value, orElse: () => or);

double _number(Object? value, double or, double least, double most) => value is num && value.isFinite ? value.toDouble().clamp(least, most).toDouble() : or;

/// A color as a look file writes it: `#rrggbb`.
Color? _color(Object? value) {
  if (value is! String) return null;
  final digits = value.startsWith('#') ? value.substring(1) : value;
  final number = digits.length == 6 ? int.tryParse(digits, radix: 16) : null;
  return number == null ? null : Color(0xFF000000 | number);
}
