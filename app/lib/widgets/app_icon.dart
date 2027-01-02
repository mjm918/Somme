import 'package:flutter/widgets.dart';

import '../theme/dress.dart';
import '../theme/tokens.dart';

/// An icon of the app, drawn as the look wants it: in its lines, thinner,
/// bolder, filled or in two shades, and in the look's one color for icons.
/// It takes the same icon and size as [Icon] does.
///
/// The other styles are fonts with the same codes as the icon font, so one
/// stands in for the other. An icon from another font stays as it is.
class AppIcon extends StatelessWidget {
  const AppIcon(this.icon, {super.key, this.size, this.color, this.tint = true, this.semanticLabel});
  final IconData? icon;
  final double? size;
  final Color? color;

  /// False draws in just [color], whatever color the look has for icons.
  final bool tint;
  final String? semanticLabel;

  static String? _font(IconStyle style) => switch (style) {
    IconStyle.line => null,
    IconStyle.thin => 'SommeThin',
    IconStyle.bold => 'SommeBold',
    IconStyle.filled => 'SommeFill',
    IconStyle.duotone => 'SommeDuo',
  };

  @override
  Widget build(BuildContext context) {
    final t = Tokens.maybeOf(context);
    final glyph = icon;
    if (t == null || glyph == null) return Icon(glyph, size: size, color: color, semanticLabel: semanticLabel);
    final ink = tint ? tinted(t, color) : color;
    final font = glyph.fontFamily == 'Lucide300' ? _font(t.dress.iconStyle) : null;
    if (font == null) return Icon(glyph, size: size, color: ink, semanticLabel: semanticLabel);
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 24;
    final full = (ink ?? theme.color ?? t.tx).withValues(alpha: (ink ?? theme.color ?? t.tx).a * (theme.opacity ?? 1));
    Widget sign(String family, Color color) => RichText(
      overflow: TextOverflow.visible,
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
      text: TextSpan(
        text: String.fromCharCode(glyph.codePoint),
        style: TextStyle(inherit: false, color: color, fontSize: side, fontFamily: family, height: 1, leadingDistribution: TextLeadingDistribution.even),
      ),
    );
    final two = t.dress.iconStyle == IconStyle.duotone;
    return Semantics(
      label: semanticLabel,
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: side,
          child: two
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(child: sign('SommeDuoBack', full.withValues(alpha: full.a * .32))),
                    Center(child: sign(font, full)),
                  ],
                )
              : Center(child: sign(font, full)),
        ),
      ),
    );
  }

  /// [color] as the look's color for icons has it. Only the plain ones
  /// change, lighter or fainter as they were: a sign for an error or a
  /// warning, and an icon on an accent button, keep their own.
  static Color? tinted(Tokens t, Color? color) {
    final own = t.dress.iconColor;
    if (own == null) return color;
    if (color == null || color == t.tx) return own;
    if (color == t.t2) return own.withValues(alpha: .86);
    if (color == t.t3) return own.withValues(alpha: .62);
    return color;
  }
}
