import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../platform/platform_info.dart' as os;
import 'app_themes.dart';
import 'dress.dart';

/// Design tokens. One look on every system: a soft window ground, glass
/// panels, the system font and one accent. Every value comes from the app
/// theme's small palette, so all fifteen themes share the same shapes.
@immutable
class Tokens extends ThemeExtension<Tokens> {
  const Tokens({
    required this.theme,
    required this.dark,
    required this.accent,
    required this.onAccent,
    required this.tx,
    required this.t2,
    required this.t3,
    required this.accentText,
    required this.ok,
    required this.warn,
    required this.bad,
    required this.f1,
    required this.f2,
    required this.f3,
    required this.f4,
    required this.line,
    required this.line2,
    required this.window,
    required this.windowBase,
    required this.glass,
    required this.glassRim,
    required this.glassShadow,
    required this.card,
    required this.cardRim,
    required this.bubble,
    required this.segOn,
    required this.pop,
    required this.popRim,
    required this.popShadow,
    required this.scrim,
    required this.ring,
    required this.uiScale,
    required this.mono,
  });

  final AppTheme theme;

  /// What the look says beside its colors: icons, side panel, stickers.
  Dress get dress => theme.dress;
  final bool dark;
  final Color accent;

  /// Text and glyphs on an accent fill.
  final Color onAccent;

  /// Text: main, second, third.
  final Color tx, t2, t3;

  /// Accent used for text and glyphs on the window.
  final Color accentText;
  final Color ok, warn, bad;

  /// Fills, from soft to strong.
  final Color f1, f2, f3, f4;
  final Color line, line2;
  final List<Color> window;
  final Color windowBase;
  final Color glass, glassRim;
  final List<BoxShadow> glassShadow;
  final Color card, cardRim;
  final Color bubble;
  final Color segOn;
  final Color pop, popRim;
  final List<BoxShadow> popShadow;
  final Color scrim;
  final Color ring;

  /// Text sizes follow the "app text size" setting. 1 is 13 px body text.
  final double uiScale;

  /// The fixed-width font, for code, paths and keys.
  final String mono;

  factory Tokens.from(AppTheme theme, {double uiScale = 1, String mono = 'JetBrains Mono'}) {
    // Somme's own two themes look as Wren does, value for value. The other
    // themes, and the looks a user keeps, make the same shapes from their
    // own palettes.
    final isLook = theme.look != null;
    if (theme.name == defaultDark && !isLook) return Tokens._wrenDark(theme, uiScale, mono);
    if (theme.name == defaultLight && !isLook) return Tokens._wrenLight(theme, uiScale, mono);
    final dark = theme.dark;
    final bg = theme.background;
    final ink = dark ? Colors.white : Colors.black;
    // A look's text is made readable where the look is made. This is the
    // last guard, for a file changed by hand: no look may hide the app.
    final fg = isLook ? readable(theme.foreground, ink, ink, [bg, theme.surface]) : theme.foreground;
    final onAccent = !isLook || contrast(theme.onPrimary, theme.primary) >= 4
        ? theme.onPrimary
        : (contrast(Colors.white, theme.primary) >= contrast(Colors.black, theme.primary) ? Colors.white : Colors.black);
    Color a(Color c, double alpha) => c.withValues(alpha: alpha);
    final muted = readable(theme.muted, fg, ink, [bg, theme.surface]);
    final accentText = readable(theme.primary, fg, ink, [bg, theme.surface], wanted: 4.2);
    // Less glass moves a panel toward a solid sheet. More thins its fill.
    final g = theme.glass;
    Color glassOf(Color clear, Color solid) => g < .5 ? Color.lerp(solid, clear, g * 2)! : a(clear, clear.a * (1 - (g - .5) * 1.3));
    return Tokens(
      theme: theme,
      dark: dark,
      accent: theme.primary,
      onAccent: onAccent,
      tx: fg,
      t2: muted,
      t3: Color.lerp(muted, bg, dark ? .22 : .12)!,
      accentText: accentText,
      ok: readable(theme.green, fg, ink, [bg], wanted: 3),
      warn: readable(theme.yellow, fg, ink, [bg], wanted: 3),
      bad: readable(theme.red, fg, ink, [bg], wanted: 3.4),
      f1: a(fg, dark ? .055 : .04),
      f2: a(fg, dark ? .095 : .07),
      f3: a(fg, dark ? .14 : .105),
      f4: a(fg, dark ? .19 : .145),
      line: a(fg, dark ? .085 : .09),
      line2: a(fg, dark ? .15 : .15),
      window: switch (theme.dress.ground.colors) {
        [final one] => [one, one, one],
        [final one, final two] => [one, Color.lerp(one, two, .5)!, two],
        [final one, final two, final three] => [one, two, three],
        _ => dark
          ? [Color.lerp(bg, Colors.black, .22)!, Color.lerp(bg, theme.surface, .55)!, Color.lerp(theme.surface, theme.raised, .55)!]
          : [Color.lerp(bg, Colors.white, .6)!, Color.lerp(bg, theme.surface, .7)!, Color.lerp(theme.surface, theme.raised, .9)!],
      },
      windowBase: switch (theme.dress.ground.colors) {
        [] => Color.lerp(bg, theme.surface, .5)!,
        final own => own[own.length ~/ 2],
      },
      glass: glassOf(
        dark ? a(Color.lerp(fg, Colors.white, .5)!, .052) : a(Colors.white, .62),
        dark ? Color.lerp(theme.surface, theme.raised, .35)! : Color.lerp(theme.surface, Colors.white, .5)!,
      ),
      glassRim: dark ? a(Colors.white, .13) : a(Colors.black, .1),
      glassShadow: dark
          ? const [BoxShadow(color: Color(0x47000000), blurRadius: 32, offset: Offset(0, 12))]
          : const [BoxShadow(color: Color(0x14000000), blurRadius: 28, offset: Offset(0, 10))],
      card: dark ? a(Color.lerp(fg, Colors.white, .5)!, .055) : a(Colors.white, .74),
      cardRim: dark ? a(Colors.white, .1) : a(Colors.black, .09),
      bubble: Color.lerp(theme.raised, fg, dark ? .08 : .04)!,
      segOn: dark ? a(Colors.white, .2) : Colors.white,
      pop: (dark ? Color.lerp(theme.surface, theme.raised, .6)! : Color.lerp(theme.background, Colors.white, .6)!).withValues(alpha: .955),
      popRim: dark ? a(Colors.white, .2) : a(Colors.black, .18),
      popShadow: dark
          ? const [BoxShadow(color: Color(0x8C000000), blurRadius: 64, offset: Offset(0, 24))]
          : const [BoxShadow(color: Color(0x42000000), blurRadius: 64, offset: Offset(0, 24))],
      scrim: dark ? const Color(0x6B000000) : const Color(0x33000000),
      ring: a(accentText, dark ? .5 : .4),
      uiScale: uiScale,
      mono: mono,
    );
  }

  /// Wren's blue.
  static const wrenBlue = Color(0xFF0A6CF0);

  factory Tokens._wrenDark(AppTheme theme, double uiScale, String mono) => Tokens(
    theme: theme,
    dark: true,
    accent: wrenBlue,
    onAccent: Colors.white,
    tx: const Color(0xFFF5F5F7),
    t2: const Color(0xFFA8A8AE),
    t3: const Color(0xFF8E8E93),
    accentText: Color.lerp(wrenBlue, Colors.white, .42)!,
    ok: const Color(0xFF30D158),
    warn: const Color(0xFFFFB340),
    bad: const Color(0xFFFF8A82),
    f1: const Color(0x0FFFFFFF),
    f2: const Color(0x1AFFFFFF),
    f3: const Color(0x26FFFFFF),
    f4: const Color(0x33FFFFFF),
    line: const Color(0x17FFFFFF),
    line2: const Color(0x29FFFFFF),
    window: const [Color(0xFF18181A), Color(0xFF212225), Color(0xFF2B2D32)],
    windowBase: const Color(0xFF222326),
    glass: const Color(0x0EFFFFFF),
    glassRim: const Color(0x24FFFFFF),
    glassShadow: const [BoxShadow(color: Color(0x47000000), blurRadius: 32, offset: Offset(0, 12))],
    card: const Color(0x0FFFFFFF),
    cardRim: const Color(0x1AFFFFFF),
    bubble: const Color(0xFF3A3A3D),
    segOn: const Color(0x33FFFFFF),
    pop: const Color(0xF22C2C2F),
    popRim: const Color(0x3DFFFFFF),
    popShadow: const [BoxShadow(color: Color(0x8C000000), blurRadius: 64, offset: Offset(0, 24))],
    scrim: const Color(0x6B000000),
    ring: const Color(0x806FB0FF),
    uiScale: uiScale,
    mono: mono,
  );

  factory Tokens._wrenLight(AppTheme theme, double uiScale, String mono) => Tokens(
    theme: theme,
    dark: false,
    accent: wrenBlue,
    onAccent: Colors.white,
    tx: const Color(0xFF1D1D1F),
    t2: const Color(0xFF5B5B60),
    t3: const Color(0xFF6E6E73),
    accentText: Color.lerp(wrenBlue, Colors.black, .2)!,
    ok: const Color(0xFF1E9E4A),
    warn: const Color(0xFFA86200),
    bad: const Color(0xFFB3261E),
    f1: const Color(0x0A000000),
    f2: const Color(0x11000000),
    f3: const Color(0x1A000000),
    f4: const Color(0x24000000),
    line: const Color(0x17000000),
    line2: const Color(0x26000000),
    window: const [Color(0xFFF7F7F9), Color(0xFFEFEFF2), Color(0xFFE5E6EB)],
    windowBase: const Color(0xFFF0F0F3),
    glass: const Color(0xA8FFFFFF),
    glassRim: const Color(0x1A000000),
    glassShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 28, offset: Offset(0, 10))],
    card: const Color(0xB8FFFFFF),
    cardRim: const Color(0x17000000),
    bubble: const Color(0xFFE6E6EA),
    segOn: Colors.white,
    pop: const Color(0xF5FAFAFC),
    popRim: const Color(0x33000000),
    popShadow: const [BoxShadow(color: Color(0x42000000), blurRadius: 64, offset: Offset(0, 24))],
    scrim: const Color(0x33000000),
    ring: const Color(0x660A6CF0),
    uiScale: uiScale,
    mono: mono,
  );

  static Tokens of(BuildContext context) => Theme.of(context).extension<Tokens>()!;
  static Tokens? maybeOf(BuildContext context) => Theme.of(context).extension<Tokens>();

  double _s(double size) => size * uiScale;

  // Text styles. 13 body, 11 caption, 15 bold title.
  TextStyle get body => TextStyle(fontSize: _s(13), height: 1.4, color: tx, fontWeight: FontWeight.w400, letterSpacing: sfTracking(13));
  TextStyle get bodyStrong => body.copyWith(fontWeight: FontWeight.w500);
  TextStyle get small => TextStyle(fontSize: _s(12), height: 1.35, color: t2, letterSpacing: sfTracking(12));
  TextStyle get caption =>
      TextStyle(fontSize: _s(11), height: 1.35, color: t2, letterSpacing: sfTracking(11), fontFeatures: const [FontFeature.tabularFigures()]);
  TextStyle get captionStrong => caption.copyWith(fontWeight: FontWeight.w500);
  TextStyle get title => TextStyle(fontSize: _s(14), height: 1.25, color: tx, fontWeight: FontWeight.w600, letterSpacing: sfTracking(14));
  TextStyle get largeTitle => TextStyle(fontSize: _s(20), height: 1.2, color: tx, fontWeight: FontWeight.w600, letterSpacing: sfTracking(20));
  TextStyle get label => TextStyle(fontSize: _s(12), height: 1.2, color: tx, fontWeight: FontWeight.w500, letterSpacing: sfTracking(12));

  /// Fixed-width text, for paths, keys and codes.
  TextStyle get code => TextStyle(
    fontSize: _s(12),
    height: 1.4,
    color: tx,
    fontFamily: mono,
    fontFamilyFallback: os.monoFontFallback,
    fontFeatures: const [FontFeature.disable('liga'), FontFeature.disable('calt')],
  );

  @override
  Tokens copyWith() => this;

  @override
  Tokens lerp(ThemeExtension<Tokens>? other, double t) => t < .5 || other is! Tokens ? this : other;
}

extension TokensContext on BuildContext {
  Tokens get tk => Tokens.of(this);
}

/// How round the app's corners are. A look can change it.
abstract final class Shape {
  /// 1 is Somme's own. 0 is square.
  static double corner = 1;
}

/// A corner that is [radius] at Somme's own shape, as round as the look in
/// use wants it.
BorderRadius rounded(double radius) => BorderRadius.circular(radius * Shape.corner);

/// Motion, as the Mac moves: springs, not ease curves. Apple's apps and
/// SwiftUI move with springs set by how long they take and how much they
/// bounce; these are the same three SwiftUI offers.
abstract final class Motion {
  /// No bounce: what nearly everything uses, as SwiftUI's `.smooth`. It
  /// starts quick and comes to rest softly.
  static const smooth = SpringCurve(bounce: 0);

  /// A little bounce, as SwiftUI's `.snappy`: for presses, switches and
  /// small things that pop. Not for fades: it goes a little past the end.
  static const snappy = SpringCurve(bounce: .15);

  /// More bounce, as SwiftUI's `.bouncy`, for a few playful moments.
  static const bouncy = SpringCurve(bounce: .3);

  /// How things leave: quickly from the start, then gone. A curve for the
  /// way back, as a reverse or out curve.
  static const exit = FlippedCurve(smooth);

  // How long each move runs until it is at rest. A spring is most of the way
  // there in the first third, so it looks quicker than these.

  /// How much the app moves, as picked in Settings.
  static MotionLevel level = MotionLevel.full;

  /// Whether the Mac's "Reduce motion" is on.
  static bool systemReduce = false;

  /// Whether things only fade, and do not slide or grow: the Mac's Reduce
  /// motion is on, or Settings asks for fades only or no motion.
  static bool get reduce => systemReduce || level.index >= MotionLevel.fades.index;

  /// Whether things may slide and grow, here.
  static bool moves(BuildContext context) => !reduce && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  /// A move's time at the level picked. With no motion it is one
  /// millisecond, so a change lands on the next frame.
  static Duration of(int ms) => switch (level) {
    MotionLevel.full => Duration(milliseconds: ms),
    MotionLevel.quick || MotionLevel.fades => Duration(microseconds: ms * 500),
    MotionLevel.off => const Duration(milliseconds: 1),
  };

  static Duration get fast => of(200);
  static Duration get medium => of(340);
  static Duration get slide => of(460);
  static Duration get rise => of(560);
  static Duration get pop => of(500);
}

/// How much the app moves. Settings › Look › Motion.
enum MotionLevel {
  /// Springs, slides and fades, as on a Mac.
  full,

  /// The same moves in half the time.
  quick,

  /// Quick fades only: nothing slides or grows.
  fades,

  /// Changes land at once.
  off;

  /// The level a setting names; an unknown one is full.
  static MotionLevel named(String name) => values.firstWhere((level) => level.name == name, orElse: () => full);
}

/// A spring as a curve, so the animated widgets can move with it. It is
/// SwiftUI's spring(duration:bounce:), run until it is at rest; the
/// animation's own duration says how long that takes.
class SpringCurve extends Curve {
  const SpringCurve({this.bounce = 0});

  /// From 0, none, to under 1. Above 0 it goes a little past the end and
  /// comes back.
  final double bounce;

  /// How long the spring with a duration of 1 takes to be at rest, within a
  /// thousandth.
  double get _settle {
    const omega = 2 * math.pi;
    if (bounce <= 0) return 9.23 / omega;
    return math.log(1000) / ((1 - bounce) * omega);
  }

  @override
  double transformInternal(double t) {
    final spring = SpringDescription.withDurationAndBounce(duration: const Duration(seconds: 1), bounce: bounce);
    return SpringSimulation(spring, 0, 1, 0).x(t * _settle);
  }
}

/// The Mac system font is drawn a little tighter or looser at each size.
/// macOS does this by itself for native apps; Flutter does not, so the same
/// numbers (from Apple's type guide) are set here.
double sfTracking(double size) {
  if (!Platform.isMacOS) return 0;
  if (size <= 11) return .06;
  if (size <= 12) return 0;
  if (size <= 13) return -.08;
  if (size <= 14) return -.15;
  if (size <= 15) return -.23;
  if (size <= 16) return -.31;
  if (size <= 17) return -.43;
  if (size <= 20) return -.45;
  return -.26;
}

/// How far apart two colors are in light, as WCAG counts it: 1 to 21.
double contrast(Color a, Color b) {
  double light(Color c) {
    double ch(double v) => v <= .03928 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
    return .2126 * ch(c.r) + .7152 * ch(c.g) + .0722 * ch(c.b);
  }

  final la = light(a), lb = light(b);
  return (math.max(la, lb) + .05) / (math.min(la, lb) + .05);
}

/// [color] moved toward [toward], then on toward [last] if that is not
/// enough, just far enough to read on each of [on].
Color readable(Color color, Color toward, Color last, List<Color> on, {double wanted = 4.5}) {
  bool reads(Color c) => on.every((back) => contrast(c, back) >= wanted);
  for (var i = 0; i <= 20; i++) {
    final c = Color.lerp(color, toward, i / 20)!;
    if (reads(c)) return c;
  }
  for (var i = 0; i <= 20; i++) {
    final c = Color.lerp(toward, last, i / 20)!;
    if (reads(c)) return c;
  }
  return last;
}

String? systemFontFamily() => os.uiFontFamily;

ThemeData sommeTheme(AppTheme theme, {double uiScale = 1, String mono = 'JetBrains Mono', String? fontFamily}) {
  final t = Tokens.from(theme, uiScale: uiScale, mono: mono);
  final base = ThemeData(
    useMaterial3: true,
    brightness: theme.dark ? Brightness.dark : Brightness.light,
    fontFamily: fontFamily ?? systemFontFamily(),
    fontFamilyFallback: os.uiFontFallback,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    scaffoldBackgroundColor: t.windowBase,
    colorScheme: ColorScheme.fromSeed(
      seedColor: t.accent,
      brightness: theme.dark ? Brightness.dark : Brightness.light,
      primary: t.accent,
      surface: t.windowBase,
    ),
    textSelectionTheme: TextSelectionThemeData(cursorColor: t.accentText, selectionColor: t.accent.withValues(alpha: .35)),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 600),
      decoration: BoxDecoration(
        color: t.pop,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: t.popRim, width: .5),
        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, 4))],
      ),
      textStyle: TextStyle(fontSize: 11.5 * uiScale, color: t.tx, height: 1.3),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(7),
      radius: const Radius.circular(4),
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => t.tx.withValues(alpha: states.contains(WidgetState.hovered) || states.contains(WidgetState.dragged) ? .38 : .22),
      ),
      crossAxisMargin: 2,
      mainAxisMargin: 4,
    ),
    extensions: [t],
  );
  return base.copyWith(
    // Material adds its own wide letter spacing. Turn it off.
    textTheme: _noSpacing(base.textTheme.apply(bodyColor: t.tx, displayColor: t.tx)),
  );
}

TextTheme _noSpacing(TextTheme t) {
  TextStyle? f(TextStyle? s) => s?.copyWith(letterSpacing: 0);
  return TextTheme(
    displayLarge: f(t.displayLarge),
    displayMedium: f(t.displayMedium),
    displaySmall: f(t.displaySmall),
    headlineLarge: f(t.headlineLarge),
    headlineMedium: f(t.headlineMedium),
    headlineSmall: f(t.headlineSmall),
    titleLarge: f(t.titleLarge),
    titleMedium: f(t.titleMedium),
    titleSmall: f(t.titleSmall),
    bodyLarge: f(t.bodyLarge),
    bodyMedium: f(t.bodyMedium),
    bodySmall: f(t.bodySmall),
    labelLarge: f(t.labelLarge),
    labelMedium: f(t.labelMedium),
    labelSmall: f(t.labelSmall),
  );
}

/// What we call this device in the app: "this Mac", "this PC".
String get deviceWord => Platform.isMacOS ? 'Mac' : (Platform.isWindows ? 'PC' : 'computer');
