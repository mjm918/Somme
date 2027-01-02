import 'package:flutter/widgets.dart';

import 'dress.dart';

/// An app color theme: a small palette that becomes the whole look, so the
/// sidebar, menus, buttons and lists all follow it.
@immutable
class AppTheme {
  AppTheme(
    this.name,
    this.dark,
    int background,
    int surface,
    int raised,
    int foreground,
    int muted,
    int border,
    int primary,
    int onPrimary,
    int red,
    int green,
    int yellow,
    int blue,
    int magenta,
    int cyan, {
    this.glass = .5,
    this.corners = 1,
    this.dress = Dress.plain,
    this.look,
  }) : background = Color(0xFF000000 | background),
      surface = Color(0xFF000000 | surface),
      raised = Color(0xFF000000 | raised),
      foreground = Color(0xFF000000 | foreground),
      muted = Color(0xFF000000 | muted),
      border = Color(0xFF000000 | border),
      primary = Color(0xFF000000 | primary),
      onPrimary = Color(0xFF000000 | onPrimary),
      red = Color(0xFF000000 | red),
      green = Color(0xFF000000 | green),
      yellow = Color(0xFF000000 | yellow),
      blue = Color(0xFF000000 | blue),
      magenta = Color(0xFF000000 | magenta),
      cyan = Color(0xFF000000 | cyan);

  final String name;
  final bool dark;

  /// Main content.
  final Color background;

  /// Sidebar, title bar and menus.
  final Color surface;

  /// Hovered and selected rows, secondary buttons.
  final Color raised;
  final Color foreground;
  final Color muted;
  final Color border;

  /// Buttons, links, focus rings and selections.
  final Color primary;
  final Color onPrimary;
  final Color red, green, yellow, blue, magenta, cyan;

  /// How see-through panels are, 0 to 1. A half is Somme's own.
  final double glass;

  /// How round corners are. 1 is Somme's own, 0 is square.
  final double corners;

  /// The side panel, the icons, what is behind everything, and stickers.
  final Dress dress;

  /// The look file this theme was made from: one the user keeps, or one on
  /// trial. Null for the themes Somme comes with.
  final Map<String, dynamic>? look;

  /// A look as a theme. A color the file leaves out is Somme Dark's.
  factory AppTheme.fromLook(Map<String, dynamic> look) {
    final colors = look['colors'] is Map ? look['colors'] as Map : const {};
    int color(String name, int or) => _hex(colors[name]) ?? or;
    double number(String name, double or) => look[name] is num ? (look[name] as num).toDouble() : or;
    final corners = number('corners', 100).clamp(0, 200) / 100;
    return AppTheme(
      look['name'] is String ? look['name'] as String : 'My Look',
      look['dark'] != false,
      color('background', 0x1e1f22),
      color('surface', 0x222326),
      color('raised', 0x2b2d32),
      color('text', 0xf5f5f7),
      color('muted', 0xa8a8ae),
      color('border', 0x38393d),
      color('accent', 0x0a6cf0),
      color('onAccent', 0xffffff),
      color('red', 0xff8a82),
      color('green', 0x30d158),
      color('yellow', 0xffb340),
      color('blue', 0x0a84ff),
      color('magenta', 0xbf5af2),
      color('cyan', 0x64d2ff),
      glass: number('glass', 50).clamp(0, 100) / 100,
      // Past Somme's own, corners grow slowly: a button must not turn
      // into a pill.
      corners: corners <= 1 ? corners : 1 + (corners - 1) * .4,
      dress: Dress.fromLook(look),
      look: look,
    );
  }

  /// This theme as a look file. A look gives its own file back.
  Map<String, dynamic> toLook() =>
      look ??
      {
        'name': name,
        'dark': dark,
        'colors': {
          'background': hexOf(background),
          'surface': hexOf(surface),
          'raised': hexOf(raised),
          'text': hexOf(foreground),
          'muted': hexOf(muted),
          'border': hexOf(border),
          'accent': hexOf(primary),
          'onAccent': hexOf(onPrimary),
          'red': hexOf(red),
          'green': hexOf(green),
          'yellow': hexOf(yellow),
          'blue': hexOf(blue),
          'magenta': hexOf(magenta),
          'cyan': hexOf(cyan),
        },
        'glass': 50,
        'corners': 100,
      };
}

/// A color as a look file writes it: `#rrggbb`.
String hexOf(Color color) => '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

int? _hex(Object? value) {
  if (value is! String) return null;
  final digits = value.startsWith('#') ? value.substring(1) : value;
  return digits.length == 6 ? int.tryParse(digits, radix: 16) : null;
}

const defaultDark = 'Somme Dark';
const defaultLight = 'Somme Light';

/// The same themes, with the same names, as Somme has always had. Settings
/// saved by older versions name them.
final appThemes = <AppTheme>[
  AppTheme(
    'Somme Dark',
    true,
    0x1e1f22,
    0x222326,
    0x2b2d32,
    0xf5f5f7,
    0xa8a8ae,
    0x38393d,
    0x0a6cf0,
    0xffffff,
    0xff8a82,
    0x30d158,
    0xffb340,
    0x0a84ff,
    0xbf5af2,
    0x64d2ff,
  ),
  AppTheme(
    'Default Dark',
    true,
    0x0a0a0a,
    0x171717,
    0x262626,
    0xfafafa,
    0xa3a3a3,
    0x262626,
    0xfafafa,
    0x171717,
    0xf87171,
    0x4ade80,
    0xfacc15,
    0x60a5fa,
    0xc084fc,
    0x22d3ee,
  ),
  AppTheme(
    'Nord',
    true,
    0x2e3440,
    0x3b4252,
    0x434c5e,
    0xeceff4,
    0x9ea7b8,
    0x4c566a,
    0x88c0d0,
    0x2e3440,
    0xbf616a,
    0xa3be8c,
    0xebcb8b,
    0x81a1c1,
    0xb48ead,
    0x8fbcbb,
  ),
  AppTheme(
    'Dracula',
    true,
    0x282a36,
    0x21222c,
    0x44475a,
    0xf8f8f2,
    0xa3a8c3,
    0x3a3c4e,
    0xbd93f9,
    0x282a36,
    0xff5555,
    0x50fa7b,
    0xf1fa8c,
    0x8be9fd,
    0xff79c6,
    0x8be9fd,
  ),
  AppTheme(
    'Monokai',
    true,
    0x272822,
    0x1e1f1c,
    0x3e3d32,
    0xf8f8f2,
    0xa59f85,
    0x49483e,
    0xa6e22e,
    0x272822,
    0xf92672,
    0xa6e22e,
    0xe6db74,
    0x66d9ef,
    0xae81ff,
    0xa1efe4,
  ),
  AppTheme(
    'One Dark',
    true,
    0x282c34,
    0x21252b,
    0x2c313c,
    0xabb2bf,
    0x7f848e,
    0x3e4451,
    0x61afef,
    0x282c34,
    0xe06c75,
    0x98c379,
    0xe5c07b,
    0x61afef,
    0xc678dd,
    0x56b6c2,
  ),
  AppTheme(
    'Tokyo Night',
    true,
    0x1a1b26,
    0x16161e,
    0x292e42,
    0xc0caf5,
    0x787c99,
    0x2f3549,
    0x7aa2f7,
    0x1a1b26,
    0xf7768e,
    0x9ece6a,
    0xe0af68,
    0x7aa2f7,
    0xbb9af7,
    0x7dcfff,
  ),
  AppTheme(
    'Gruvbox Dark',
    true,
    0x282828,
    0x1d2021,
    0x3c3836,
    0xebdbb2,
    0xa89984,
    0x504945,
    0xfabd2f,
    0x282828,
    0xfb4934,
    0xb8bb26,
    0xfabd2f,
    0x83a598,
    0xd3869b,
    0x8ec07c,
  ),
  AppTheme(
    'Catppuccin Mocha',
    true,
    0x1e1e2e,
    0x181825,
    0x313244,
    0xcdd6f4,
    0xa6adc8,
    0x45475a,
    0xcba6f7,
    0x1e1e2e,
    0xf38ba8,
    0xa6e3a1,
    0xf9e2af,
    0x89b4fa,
    0xf5c2e7,
    0x94e2d5,
  ),
  AppTheme(
    'Solarized Dark',
    true,
    0x002b36,
    0x073642,
    0x0b3d4a,
    0x93a1a1,
    0x6c8288,
    0x0f4654,
    0x268bd2,
    0xfdf6e3,
    0xdc322f,
    0x859900,
    0xb58900,
    0x268bd2,
    0xd33682,
    0x2aa198,
  ),
  AppTheme(
    'Somme Light',
    false,
    0xf7f7f9,
    0xefeff2,
    0xe5e6eb,
    0x1d1d1f,
    0x5b5b60,
    0xd8d9de,
    0x0a6cf0,
    0xffffff,
    0xb3261e,
    0x1e9e4a,
    0xa86200,
    0x0a6cf0,
    0x8944ab,
    0x0e8a99,
  ),
  AppTheme(
    'Default Light',
    false,
    0xffffff,
    0xfafafa,
    0xf5f5f5,
    0x0a0a0a,
    0x737373,
    0xe5e5e5,
    0x171717,
    0xfafafa,
    0xef4444,
    0x22c55e,
    0xeab308,
    0x3b82f6,
    0xa855f7,
    0x06b6d4,
  ),
  AppTheme(
    'GitHub Light',
    false,
    0xffffff,
    0xf6f8fa,
    0xeaeef2,
    0x1f2328,
    0x656d76,
    0xd0d7de,
    0x0969da,
    0xffffff,
    0xcf222e,
    0x1a7f37,
    0x9a6700,
    0x0969da,
    0x8250df,
    0x1b7c83,
  ),
  AppTheme(
    'Catppuccin Latte',
    false,
    0xeff1f5,
    0xe6e9ef,
    0xdce0e8,
    0x4c4f69,
    0x6c6f85,
    0xccd0da,
    0x8839ef,
    0xeff1f5,
    0xd20f39,
    0x40a02b,
    0xdf8e1d,
    0x1e66f5,
    0xea76cb,
    0x179299,
  ),
  AppTheme(
    'Solarized Light',
    false,
    0xfdf6e3,
    0xeee8d5,
    0xe6dfc8,
    0x586e75,
    0x839496,
    0xddd6c1,
    0x268bd2,
    0xfdf6e3,
    0xdc322f,
    0x859900,
    0xb58900,
    0x268bd2,
    0xd33682,
    0x2aa198,
  ),
];

/// The theme with this name: one Somme comes with, or one of [looks], the
/// looks the user keeps. A name neither has gives the default for that mode.
AppTheme appThemeNamed(String name, {required bool dark, List<AppTheme> looks = const []}) {
  for (final theme in appThemes) {
    if (theme.name == name) return theme;
  }
  for (final theme in looks) {
    if (theme.name == name) return theme;
  }
  return appThemes.firstWhere((theme) => theme.name == (dark ? defaultDark : defaultLight));
}
