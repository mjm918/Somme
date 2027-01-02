import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import 'app_icon.dart';
import 'stickers.dart';

/// The window ground: a soft neutral diagonal gradient, and over it what
/// the look puts behind everything.
class WindowGround extends StatelessWidget {
  const WindowGround({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: t.window, stops: const [0, .52, 1]),
      ),
      // The same widgets with any look: a change of shape here would build
      // the whole app again.
      child: Stack(
        fit: StackFit.expand,
        children: [const DressedGround(), child],
      ),
    );
  }
}

/// A floating glass panel: the sidebar and the side inspector.
class GlassPanel extends StatelessWidget {
  const GlassPanel({super.key, required this.child, this.radius = 14, this.padding = EdgeInsets.zero, this.solid = false, this.color});
  final Widget child;
  final double radius;
  final EdgeInsets padding;

  /// Use when the panel floats over busy content, so text stays easy to read.
  final bool solid;

  /// Its own color, in place of the glass.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final r = rounded(radius);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: r, boxShadow: solid ? t.popShadow : t.glassShadow),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color ?? (solid ? t.pop : t.glass),
              borderRadius: r,
              border: Border.all(color: t.glassRim, width: .5),
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// A grouped card, like a Mac settings group.
class WCard extends StatelessWidget {
  const WCard({super.key, required this.child, this.radius = 12, this.padding = EdgeInsets.zero});
  final Widget child;
  final double radius;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: rounded(radius),
        border: Border.all(color: t.cardRim, width: .5),
      ),
      child: child,
    );
  }
}

/// A floating popover or sheet.
class PopPanel extends StatelessWidget {
  const PopPanel({super.key, required this.child, this.radius = 16});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final r = rounded(radius);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: r, boxShadow: t.popShadow),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: t.pop,
              borderRadius: r,
              border: Border.all(color: t.popRim, width: .5),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class Hairline extends StatelessWidget {
  const Hairline({super.key, this.indent = 0, this.vertical = false});
  final double indent;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return vertical
        ? Container(width: 1, color: t.line)
        : Container(
            height: 1,
            margin: EdgeInsets.only(left: indent),
            color: t.line,
          );
  }
}

/// Small rounded-square tile for a channel or a file.
class GlyphTile extends StatelessWidget {
  const GlyphTile({super.key, required this.icon, this.size = 40, this.iconSize, this.onAccent = false, this.strong = false});
  final IconData icon;
  final double size;
  final double? iconSize;
  final bool onAccent, strong;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: onAccent ? const Color(0x38FFFFFF) : t.f2, borderRadius: BorderRadius.circular(size * .275)),
      child: AppIcon(icon, size: iconSize ?? size * .45, tint: !onAccent, color: onAccent ? Colors.white : (strong ? t.tx : t.t2)),
    );
  }
}
