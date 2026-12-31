import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart'
    show ColorScheme, DynamicSchemeVariant, InkWell, Material, MaterialPageRoute, MaterialType, RefreshIndicator, Switch, Theme, ThemeData;

import '../platform/platform_info.dart' show monoFontFallback;
import 'icons.dart';

/// On Android the app looks as Android does, which Google calls Material You:
/// plain shapes in the colours of the phone's wallpaper. Elsewhere it is glass.
bool get you => defaultTargetPlatform == TargetPlatform.android;

/// The phone's colours: Apple's own blue and red, and greys. Everything else
/// is said in words, never by a colour alone. On Android they are the
/// wallpaper's.
@immutable
class Look {
  const Look._({
    required this.dark,
    required this.ground,
    required this.solid,
    required this.tx,
    required this.t2,
    required this.card,
    required this.rim,
    required this.shine,
    required this.fill,
    required this.glass,
    required this.drop,
    required this.focus,
    required this.blue,
    required this.main,
    required this.red,
    required this.selected,
    required this.key,
    this.danger = const Color(0xFFD92C3A),
    this.onDanger = const Color(0xFFFFFFFF),
    this.onMain = const Color(0xFFFFFFFF),
    Color? onFill,
    Color? tile,
    Color? onTile,
    Color? field,
  }) : onFill = onFill ?? tx,
       tile = tile ?? fill,
       onTile = onTile ?? tx,
       field = field ?? card;

  /// Android's roles for colours, put where Somme uses them.
  Look._you(ColorScheme c)
    : this._(
        dark: c.brightness == Brightness.dark,
        ground: [c.surface, c.surface, c.surface],
        solid: c.surfaceContainerLow,
        tx: c.onSurface,
        t2: c.onSurfaceVariant,
        card: c.surfaceContainer,
        rim: const Color(0x00000000),
        shine: const Color(0x00000000),
        fill: c.secondaryContainer,
        glass: c.surfaceContainer,
        drop: const Color(0x00000000),
        focus: c.primary,
        blue: c.primary,
        main: c.primary,
        red: c.error,
        selected: c.secondaryContainer,
        key: c.surfaceContainerHighest,
        danger: c.error,
        onDanger: c.onError,
        onMain: c.onPrimary,
        onFill: c.onSecondaryContainer,
        tile: c.primaryContainer,
        onTile: c.onPrimaryContainer,
        field: c.surfaceContainerHigh,
      );

  final bool dark;

  /// The page behind everything, from top to bottom.
  final List<Color> ground;
  final Color solid;

  /// Words, and quieter words.
  final Color tx, t2;
  final Color card, rim, shine, fill, glass, drop;

  /// The ring around the field in use.
  final Color focus;

  /// Blue for words and small signs, and for buttons with white words.
  final Color blue, main;

  /// Red for words, and for buttons with white words.
  final Color red;
  final Color danger, onDanger, onMain;
  final Color selected, key;

  /// What is on [fill], and the round or square ground of an icon.
  final Color onFill, tile, onTile;

  /// The ground of a field to write in.
  final Color field;

  static const night = Look._(
    dark: true,
    ground: [Color(0xFF202126), Color(0xFF151619), Color(0xFF0F1012)],
    solid: Color(0xFF26272C),
    tx: Color(0xFFFFFFFF),
    t2: Color(0xFFA9AAB2),
    card: Color(0x12FFFFFF),
    rim: Color(0x1AFFFFFF),
    shine: Color(0x1FFFFFFF),
    fill: Color(0x5C787880),
    glass: Color(0x943A3C43),
    drop: Color(0x61000000),
    focus: Color(0xFF0091FF),
    blue: Color(0xFF5CB8FF),
    main: Color(0xFF1E6EF4),
    red: Color(0xFFFF6165),
    selected: Color(0x21FFFFFF),
    key: Color(0x6B787880),
  );

  static const day = Look._(
    dark: false,
    ground: [Color(0xFFFBFBFD), Color(0xFFF5F6FA), Color(0xFFEFF0F5)],
    solid: Color(0xFFFAFAFC),
    tx: Color(0xFF000000),
    t2: Color(0xFF5F6068),
    card: Color(0xFFFFFFFF),
    rim: Color(0x1C000000),
    shine: Color(0xE6FFFFFF),
    fill: Color(0x2E787880),
    glass: Color(0xA8FFFFFF),
    drop: Color(0x2E141828),
    focus: Color(0xFF0088FF),
    blue: Color(0xFF1E6EF4),
    main: Color(0xFF1E6EF4),
    red: Color(0xFFE9152D),
    selected: Color(0x14000000),
    key: Color(0x33787880),
  );

  static Look of(BuildContext context) {
    final brightness = MediaQuery.platformBrightnessOf(context);
    if (you) return _made[brightness] ??= Look._you(scheme(brightness));
    return brightness == Brightness.dark ? night : day;
  }

  /// The wallpaper's colour, once the phone told it, and Somme's blue before.
  static Color _seed = const Color(0xFF0A6CF0);
  static set seed(Color seed) {
    _seed = seed;
    _made.clear();
  }

  static final _made = <Brightness, Look>{};

  /// All of Android's colours, made from one the way Android makes them.
  static ColorScheme scheme(Brightness brightness) => ColorScheme.fromSeed(
    seedColor: _seed,
    brightness: brightness,
    // A phone set to greys stays grey.
    dynamicSchemeVariant: HSVColor.fromColor(_seed).saturation < .06 ? DynamicSchemeVariant.monochrome : DynamicSchemeVariant.tonalSpot,
  );
}

/// Apple's spacing between letters at each size, which Flutter leaves out.
double _tracking(double size) => switch (size) {
  <= 11 => .06,
  <= 12 => 0,
  <= 13 => -.08,
  <= 14 => -.15,
  <= 15 => -.23,
  <= 16 => -.31,
  <= 17 => -.43,
  <= 20 => -.45,
  <= 24 => .07,
  <= 28 => .38,
  _ => .4,
};

/// The core's words for an error, as a sentence of their own. The name of a
/// server or a file at the start stays as it is written.
String sentence(String said) {
  final first = said.split(' ').first;
  final named = first.contains(RegExp(r'[0-9/_@]|\.\w'));
  return said.isEmpty || named ? said : said[0].toUpperCase() + said.substring(1);
}

/// Text in the system's own font.
TextStyle sys(double size, Color color, {FontWeight weight = FontWeight.w400, double? line}) => TextStyle(
  fontFamily: you ? 'Roboto' : (size >= 20 ? 'CupertinoSystemDisplay' : 'CupertinoSystemText'),
  fontSize: size,
  height: (line ?? size * 1.29) / size,
  letterSpacing: you ? 0 : _tracking(size),
  // Android sets names and buttons in medium, never in bold.
  fontWeight: you && weight.value > 500 ? FontWeight.w500 : weight,
  color: color,
  decoration: TextDecoration.none,
);

/// Text of terminals.
TextStyle mono(double size, Color color, {FontWeight weight = FontWeight.w400, double? line}) => TextStyle(
  fontFamily: 'JetBrains Mono',
  fontFamilyFallback: monoFontFallback,
  fontSize: size,
  height: (line ?? size * 1.45) / size,
  fontWeight: weight,
  color: color,
  fontFeatures: const [ui.FontFeature.disable('liga'), ui.FontFeature.disable('calt')],
  decoration: TextDecoration.none,
);

/// The page behind a screen.
class Ground extends StatelessWidget {
  const Ground({super.key, required this.child, this.color});
  final Widget child;

  /// One plain colour instead, as behind a terminal.
  final Color? color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      gradient: color != null
          ? null
          : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: const [0, .48, 1], colors: Look.of(context).ground),
    ),
    child: child,
  );
}

/// A sheet of glass: what is behind shows through, soft and a little
/// stronger in colour.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, required this.radius});
  final Widget child;
  final double radius;

  static const _strong = ColorFilter.matrix(<double>[
    1.63, -.572, -.058, 0, 0, //
    -.17, 1.228, -.058, 0, 0,
    -.17, -.572, 1.742, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final shape = BorderRadius.circular(radius);
    if (you) {
      return DecoratedBox(
        decoration: BoxDecoration(color: l.glass, borderRadius: shape),
        child: ClipRRect(borderRadius: shape, child: child),
      );
    }
    return CustomPaint(
      painter: _Drop(l.drop, radius),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ui.ImageFilter.compose(
            outer: _strong,
            inner: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22, tileMode: TileMode.mirror),
          ),
          child: CustomPaint(
            foregroundPainter: _Rim(l.rim, l.shine, radius),
            child: ColoredBox(color: l.glass, child: child),
          ),
        ),
      ),
    );
  }
}

/// The shadow under glass. It is left out behind the glass itself, which
/// would show it.
class _Drop extends CustomPainter {
  const _Drop(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect((Offset.zero & size).inflate(60))
          ..addRRect(shape),
      )
      ..drawRRect(
        shape.shift(const Offset(0, 8)),
        Paint()
          ..color = color
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 13),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_Drop old) => old.color != color || old.radius != radius;
}

/// A hairline around glass, brighter along the top where light falls on it.
class _Rim extends CustomPainter {
  const _Rim(this.rim, this.shine, this.radius);
  final Color rim, shine;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius((Offset.zero & size).deflate(.33), Radius.circular(radius));
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .66
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [Color.alphaBlend(shine, rim), rim], const [0, .5]),
    );
  }

  @override
  bool shouldRepaint(_Rim old) => old.rim != rim || old.shine != shine || old.radius != radius;
}

/// Something to tap: it gives a little under the finger.
class Tap extends StatefulWidget {
  const Tap({super.key, required this.child, required this.onTap, this.label, this.onLong, this.scale = .97, this.selected, this.round});
  final Widget child;
  final VoidCallback? onTap, onLong;

  /// What a screen reader says, when the child has no words of its own.
  final String? label;
  final double scale;
  final bool? selected;

  /// How round its corners are, for the wave Android shows under a finger.
  final double? round;

  @override
  State<Tap> createState() => _TapState();
}

class _TapState extends State<Tap> {
  bool _down = false;

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null || widget.onLong != null;
    final still = MediaQuery.disableAnimationsOf(context);
    final round = widget.round;
    // The label is all a screen reader says, not the words in the child again.
    final child = widget.label == null ? widget.child : ExcludeSemantics(child: widget.child);
    return Semantics(
      button: true,
      enabled: on,
      label: widget.label,
      selected: widget.selected,
      onTap: you && round != null ? widget.onTap : null,
      onLongPress: you && round != null ? widget.onLong : null,
      child: you && round != null
          ? Opacity(
              opacity: on ? 1 : .45,
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  child,
                  Positioned.fill(
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(borderRadius: BorderRadius.circular(round), excludeFromSemantics: true, onTap: widget.onTap, onLongPress: widget.onLong),
                    ),
                  ),
                ],
              ),
            )
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              onLongPress: widget.onLong,
              onTapDown: on ? (_) => _set(true) : null,
              onTapUp: on ? (_) => _set(false) : null,
              onTapCancel: on ? () => _set(false) : null,
              child: AnimatedOpacity(
                duration: Duration(milliseconds: _down ? 60 : 220),
                opacity: on ? (_down ? .72 : 1) : .45,
                child: AnimatedScale(
                  duration: Duration(milliseconds: _down ? 90 : 260),
                  curve: Curves.easeOutCubic,
                  scale: _down && !still ? widget.scale : 1,
                  child: child,
                ),
              ),
            ),
    );
  }
}

/// A round glass button, as in the bar at the top.
class RoundButton extends StatelessWidget {
  const RoundButton(this.icon, {super.key, required this.label, required this.onTap, this.floats = false});
  final PhIcon icon;
  final String label;
  final VoidCallback? onTap;

  /// It lies over what scrolls, away from the bar: it keeps its ground on
  /// Android too.
  final bool floats;

  @override
  Widget build(BuildContext context) {
    final sign = SizedBox.square(
      dimension: you ? 48 : 44,
      child: Center(
        child: Ph(icon, size: you ? 24 : 21, color: Look.of(context).tx),
      ),
    );
    return Tap(
      label: label,
      onTap: onTap,
      scale: .92,
      round: 24,
      child: you && !floats ? sign : Glass(radius: you ? 16 : 22, child: sign),
    );
  }
}

/// Buttons side by side on one piece of glass.
class ButtonPair extends StatelessWidget {
  const ButtonPair(this.items, {super.key});
  final List<(PhIcon, String, VoidCallback?)> items;

  @override
  Widget build(BuildContext context) => you
      ? Row(
          mainAxisSize: MainAxisSize.min,
          children: [for (final (icon, label, onTap) in items) RoundButton(icon, label: label, onTap: onTap)],
        )
      : Glass(
          radius: 22,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (icon, label, onTap) in items)
                  Tap(
                    label: label,
                    onTap: onTap,
                    scale: .9,
                    child: SizedBox.square(
                      dimension: 44,
                      child: Center(child: Ph(icon, size: 21, color: Look.of(context).tx)),
                    ),
                  ),
              ],
            ),
          ),
        );
}

/// A solid button with words on it.
class SolidButton extends StatelessWidget {
  const SolidButton(
    this.label, {
    super.key,
    required this.onTap,
    this.main = false,
    this.icon,
    this.height = 48,
    this.busy = false,
    this.round = false,
    this.size = 17,
    this.danger = false,
  });
  final String label;
  final VoidCallback? onTap;

  /// The one thing most people come to do: blue.
  final bool main;

  /// It deletes something, or can't be taken back: red.
  final bool danger;
  final PhIcon? icon;
  final double height, size;
  final bool busy, round;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final ink = danger ? l.onDanger : (main ? l.onMain : l.onFill);
    return Tap(
      onTap: busy ? null : onTap,
      round: 40,
      child: Container(
        constraints: BoxConstraints(minHeight: height),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: ShapeDecoration(
          color: danger ? l.danger : (main ? l.main : l.fill),
          shape: round || you ? const StadiumBorder() : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(15)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy) ...[
              Spinner(size: size + 2, color: ink),
              const SizedBox(width: 8),
            ] else if (icon != null) ...[
              Ph(icon!, size: size + 4, color: ink),
              const SizedBox(width: 9),
            ],
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: sys(size, ink, weight: FontWeight.w600, line: size * 1.29),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A turning ring: something is going on.
class Spinner extends StatefulWidget {
  const Spinner({super.key, this.size = 20, this.color});
  final double size;
  final Color? color;

  @override
  State<Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<Spinner> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return RepaintBoundary(
      child: RotationTransition(
        turns: _turn,
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _RingPainter(widget.color ?? l.blue, widget.color == null ? l.fill : widget.color!.withValues(alpha: .3)),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.color, this.track);
  final Color color, track;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * .12;
    final box = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(box, paint..color = track);
    canvas.drawArc(box, -1.57, 1.57, false, paint..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color || old.track != track;
}

/// A raised card.
class RaisedCard extends StatelessWidget {
  const RaisedCard({super.key, required this.child, this.radius = 18, this.padding = EdgeInsets.zero, this.color});
  final Widget child;
  final double radius;
  final EdgeInsets padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      padding: padding,
      decoration: ShapeDecoration(
        color: color ?? l.card,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(you ? radius + 4 : radius),
          side: you ? BorderSide.none : BorderSide(color: l.rim, width: .5),
        ),
      ),
      child: child,
    );
  }
}

/// A square with an icon, at the start of a row.
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.size = 34});
  final PhIcon icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: l.tile,
        shape: you ? const CircleBorder() : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(size * .3)),
      ),
      child: Ph(icon, size: size * .52, color: l.onTile),
    );
  }
}

/// One row of a list: an icon, a name, a few words under it.
class ListRow extends StatelessWidget {
  const ListRow({
    super.key,
    required this.title,
    this.sub,
    this.icon,
    this.lead,
    this.end,
    this.onTap,
    this.chevron = false,
    this.color,
    this.subLines = 1,
    this.code = false,
  });
  final String title;
  final String? sub;
  final PhIcon? icon;

  /// In place of the icon on its tile.
  final Widget? lead;
  final Widget? end;
  final VoidCallback? onTap;
  final bool chevron;
  final Color? color;
  final int subLines;

  /// What is under the title is something exact, like a command.
  final bool code;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final row = Container(
      constraints: BoxConstraints(minHeight: you ? 60 : 52),
      padding: EdgeInsets.symmetric(horizontal: you ? 12 : 11, vertical: 6),
      child: Row(
        children: [
          if (lead != null) ...[
            SizedBox(width: 32, child: Center(child: lead)),
            const SizedBox(width: 10),
          ] else if (icon != null) ...[
            IconTile(icon!),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sys(17, color ?? l.tx, weight: FontWeight.w500, line: 22),
                ),
                if (sub != null) ...[
                  const SizedBox(height: 1),
                  Text(sub!, maxLines: subLines, overflow: TextOverflow.ellipsis, style: code ? mono(13, l.t2, line: 18) : sys(14, l.t2, line: 18)),
                ],
              ],
            ),
          ),
          if (end != null) ...[const SizedBox(width: 8), end!],
          if (chevron && !you) ...[const SizedBox(width: 8), Ph(PhIcon.caretRight, size: 15, color: l.t2)],
        ],
      ),
    );
    return onTap == null ? row : Tap(onTap: onTap, scale: .985, round: 4, child: row);
  }
}

/// Rows on one card.
class RowCard extends StatelessWidget {
  const RowCard(this.rows, {super.key});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    // Android parts the rows of a list by a small gap.
    if (you) {
      final color = Look.of(context).card;
      return ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 2,
          children: [
            for (final row in rows)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: ColoredBox(color: color, child: row),
              ),
          ],
        ),
      );
    }
    return RaisedCard(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
    );
  }
}

/// The name over a part of a page.
class PartHead extends StatelessWidget {
  const PartHead(this.title, {super.key, this.icon, this.end});
  final String title;
  final PhIcon? icon;
  final Widget? end;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          if (icon != null) ...[Ph(icon!, size: 19, color: l.t2), const SizedBox(width: 8)],
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sys(20, l.tx, weight: FontWeight.w700, line: 25),
              ),
            ),
          ),
          ?end,
        ],
      ),
    );
  }
}

/// The bar at the top of a page that was opened from another one.
class TopBar extends StatelessWidget {
  const TopBar({super.key, this.title, this.sub, this.end, this.onBack, this.close = false});
  final String? title, sub;
  final Widget? end;
  final VoidCallback? onBack;
  final bool close;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return SizedBox(
      height: you ? 48 : 44,
      child: NavigationToolbar(
        middleSpacing: you ? 4 : 10,
        centerMiddle: !you,
        leading: RoundButton(
          close ? PhIcon.x : (you ? PhIcon.arrowLeft : PhIcon.caretLeft),
          label: close ? 'Close' : 'Back',
          onTap: onBack ?? () => Navigator.maybePop(context),
        ),
        middle: title == null
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: you ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sys(you ? 20 : 17, l.tx, weight: FontWeight.w600, line: you ? 25 : 22),
                    ),
                  ),
                  if (sub != null)
                    Text(
                      sub!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sys(you ? 13 : 12, l.t2, line: you ? 17 : 16),
                    ),
                ],
              ),
        trailing: end,
      ),
    );
  }
}

/// A field for one line of text.
class LineField extends StatefulWidget {
  const LineField({
    super.key,
    required this.controller,
    required this.hint,
    this.secret = false,
    this.autofocus = false,
    this.onDone,
    this.focus,
    this.done = TextInputAction.done,
    this.onChanged,
  });
  final TextEditingController controller;
  final String hint;

  /// Dots instead of letters, until the eye is tapped.
  final bool secret;
  final bool autofocus;
  final VoidCallback? onDone;
  final FocusNode? focus;
  final TextInputAction done;
  final ValueChanged<String>? onChanged;

  @override
  State<LineField> createState() => _LineFieldState();
}

class _LineFieldState extends State<LineField> {
  late final FocusNode _focus = widget.focus ?? FocusNode();
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_drawn);
  }

  void _drawn() => setState(() {});

  @override
  void dispose() {
    _focus.removeListener(_drawn);
    if (widget.focus == null) _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      height: 48,
      padding: EdgeInsets.only(left: 6, right: widget.secret ? 5 : 6),
      decoration: ShapeDecoration(
        color: l.field,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: _focus.hasFocus ? l.focus : l.rim, width: _focus.hasFocus || you ? 2 : .5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: CupertinoTextField(
              controller: widget.controller,
              focusNode: _focus,
              autofocus: widget.autofocus,
              obscureText: widget.secret && !_shown,
              placeholder: widget.hint,
              placeholderStyle: sys(17, l.t2),
              style: sys(17, l.tx),
              cursorColor: l.blue,
              decoration: const BoxDecoration(),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
              autocorrect: false,
              enableSuggestions: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              autofillHints: widget.secret ? const [AutofillHints.password] : null,
              textInputAction: widget.done,
              onChanged: widget.onChanged,
              onSubmitted: (_) => widget.onDone?.call(),
            ),
          ),
          if (widget.secret)
            Tap(
              label: _shown ? 'Hide the password' : 'Show the password',
              onTap: () => setState(() => _shown = !_shown),
              child: SizedBox.square(
                dimension: 44,
                child: Center(child: Ph(_shown ? PhIcon.eyeSlash : PhIcon.eye, size: 22, color: l.t2)),
              ),
            ),
        ],
      ),
    );
  }
}

/// One thing to choose in a [showMenuOf].
class MenuChoice {
  const MenuChoice(this.label, this.icon, this.onTap, {this.danger = false});
  final String label;
  final PhIcon icon;
  final VoidCallback onTap;
  final bool danger;
}

/// Shows a small glass menu that grows out of [at], the widget tapped.
Future<void> showMenuOf(BuildContext at, List<MenuChoice> choices, {String? title}) async {
  final box = at.findRenderObject();
  final navigator = Navigator.of(at, rootNavigator: true);
  final over = navigator.overlay?.context.findRenderObject();
  if (box is! RenderBox || over is! RenderBox) return;
  final from = box.localToGlobal(Offset.zero, ancestor: over) & box.size;
  await _menu(at, navigator, from, choices, title);
}

/// The same, out of a place on the screen, like where a finger stayed.
Future<void> showMenuAt(BuildContext context, Rect from, List<MenuChoice> choices, {String? title}) =>
    _menu(context, Navigator.of(context, rootNavigator: true), from, choices, title);

Future<void> _menu(BuildContext context, NavigatorState navigator, Rect from, List<MenuChoice> choices, String? title) async {
  final chosen = await navigator.push<MenuChoice>(_MenuRoute(from, choices, title, MediaQuery.disableAnimationsOf(context)));
  chosen?.onTap();
}

class _MenuRoute extends PopupRoute<MenuChoice> {
  _MenuRoute(this.from, this.choices, this.title, this.still);
  final Rect from;
  final List<MenuChoice> choices;
  final String? title;
  final bool still;

  @override
  Color? get barrierColor => const Color(0x33000000);
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Close the menu';
  @override
  Duration get transitionDuration => Duration(milliseconds: still ? 0 : 240);
  @override
  Duration get reverseTransitionDuration => Duration(milliseconds: still ? 0 : 160);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondary) {
    final l = Look.of(context);
    final size = MediaQuery.sizeOf(context), safe = MediaQuery.paddingOf(context);
    const width = 264.0;
    final right = from.center.dx > size.width / 2;
    final guess = choices.length * 44.0 + (title == null ? 12 : 42);
    final under = from.bottom + 8 + guess < size.height - safe.bottom - 8;
    final curve = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return Stack(
      children: [
        Positioned(
          left: right ? null : from.left.clamp(12.0, size.width - width - 12),
          right: right ? (size.width - from.right).clamp(12.0, size.width - width - 12) : null,
          top: under ? from.bottom + 8 : null,
          bottom: under ? null : (size.height - from.top + 8).clamp(safe.bottom + 8, size.height - safe.top - guess),
          width: width,
          child: FadeTransition(
            opacity: curve,
            child: ScaleTransition(
              scale: Tween(begin: .86, end: 1.0).animate(curve),
              alignment: Alignment(right ? 1 : -1, under ? -1 : 1),
              child: Glass(
                radius: you ? 16 : 24,
                child: ColoredBox(
                  color: you ? l.key : l.solid.withValues(alpha: .55),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (title != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                            child: Text(title!, maxLines: 2, overflow: TextOverflow.ellipsis, style: mono(12.5, l.t2, line: 17)),
                          ),
                        for (final choice in choices)
                          Tap(
                            onTap: () => Navigator.of(context).pop(choice),
                            scale: .98,
                            round: 4,
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 44),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              child: Row(
                                children: [
                                  Ph(choice.icon, size: 21, color: choice.danger ? l.red : l.tx),
                                  const SizedBox(width: 10),
                                  Expanded(child: Text(choice.label, style: sys(17, choice.danger ? l.red : l.tx, line: 22))),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shows a sheet that comes up from the bottom, over the keyboard too. With
/// [mayDismiss] a tap beside it puts it away: not for one that is written in.
Future<T?> showSheetOf<T>(BuildContext context, WidgetBuilder builder, {bool mayDismiss = true}) => showCupertinoModalPopup<T>(
  context: context,
  barrierDismissible: mayDismiss,
  barrierColor: const Color(0x73000000),
  builder: (context) {
    final l = Look.of(context);
    final media = MediaQuery.of(context);
    if (you) {
      return AnimatedPadding(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(top: media.padding.top + 20, bottom: media.viewInsets.bottom),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            // What scrolls inside ends at the round corners.
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: l.solid,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.fromLTRB(24, 16, 24, 24 + (media.viewInsets.bottom > 0 ? 0 : media.padding.bottom)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 32,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(color: l.t2, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    builder(context),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return AnimatedPadding(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.fromLTRB(6, media.padding.top + 20, 6, 6 + media.viewInsets.bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: ShapeDecoration(
            color: l.solid,
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(32),
              side: BorderSide(color: l.rim, width: .5),
            ),
          ),
          child: SingleChildScrollView(
            child: Padding(padding: const EdgeInsets.fromLTRB(16, 18, 16, 16), child: builder(context)),
          ),
        ),
      ),
    );
  },
);

/// A row's place in a list too long for a [RowCard]: Android gives each row a
/// ground of its own, and a small gap to the next.
class RowPlace extends StatelessWidget {
  const RowPlace({super.key, required this.first, required this.last, required this.child});
  final bool first, last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!you) return child;
    final top = Radius.circular(first ? 20 : 4), bottom = Radius.circular(last ? 20 : 4);
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 2),
      child: ClipRRect(
        borderRadius: BorderRadius.vertical(top: top, bottom: bottom),
        child: ColoredBox(color: Look.of(context).card, child: child),
      ),
    );
  }
}

/// A page that comes in the way the phone's own pages do.
PageRoute<T> pageOf<T>(WidgetBuilder builder, {bool over = false}) =>
    you ? MaterialPageRoute<T>(fullscreenDialog: over, builder: builder) : CupertinoPageRoute<T>(fullscreenDialog: over, builder: builder);

/// How far lists go past their end.
ScrollPhysics get listPhysics => AlwaysScrollableScrollPhysics(parent: you ? const ClampingScrollPhysics() : const BouncingScrollPhysics());

/// Pulling a list down reads it again, with Android's own sign there.
class Pull extends StatelessWidget {
  const Pull({super.key, required this.onPull, required this.child, this.under = 0});
  final Future<void> Function()? onPull;
  final Widget child;

  /// What lies over the top of the list, like a bar.
  final double under;

  @override
  Widget build(BuildContext context) => you && onPull != null
      ? RefreshIndicator(edgeOffset: under, color: Look.of(context).onTile, backgroundColor: Look.of(context).tile, onRefresh: onPull!, child: child)
      : child;
}

/// A switch.
class OnOff extends StatelessWidget {
  const OnOff(this.on, {super.key, required this.onChanged});
  final bool on;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => you
      ? Theme(
          data: ThemeData(colorScheme: Look.scheme(MediaQuery.platformBrightnessOf(context))),
          child: Material(
            type: MaterialType.transparency,
            child: Switch(value: on, onChanged: onChanged),
          ),
        )
      : CupertinoSwitch(value: on, activeTrackColor: Look.of(context).main, onChanged: onChanged);
}
