import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

import '../theme/dress.dart';
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';
import '../widgets/motion.dart';
import '../widgets/pressable.dart';
import '../widgets/stickers.dart';
import '../widgets/surfaces.dart';

/// The colors on the side panel: the app's own, or when a look gives the
/// panel a color, ones that read on it.
class RailInk {
  const RailInk._(this.strong, this.soft, this.line, this.hover, this.fill);
  final Color strong, soft, line, hover, fill;

  factory RailInk.of(Tokens t) {
    final back = t.dress.sidebar.color;
    if (back == null) return RailInk._(t.tx, t.t2, t.line, t.f1, t.f2);
    final ink = contrast(t.tx, back) >= 4.5 ? t.tx : (contrast(Colors.white, back) >= contrast(Colors.black, back) ? Colors.white : Colors.black);
    return RailInk._(
      ink,
      readable(Color.lerp(ink, back, .28)!, ink, ink, [back], wanted: 3.6),
      ink.withValues(alpha: .16),
      ink.withValues(alpha: .08),
      ink.withValues(alpha: .15),
    );
  }
}

/// One place on the sidebar rail: an icon, with its name under it when the
/// look says so. Held under the pointer for a moment, a card beside it says
/// its name, its shortcut and what it does.
class SidebarRow extends StatefulWidget {
  const SidebarRow({
    super.key,
    required this.icon,
    required this.label,
    this.place = '',
    this.short,
    this.hint,
    this.shortcut,
    this.selected = false,
    this.quiet = false,
    this.onTap,
    this.badge,
    this.leading,
    this.color,
  });

  final IconData icon;

  /// Its name, on the card and for screen readers.
  final String label;

  /// What a look calls it, to give it a color or a sticker of its own.
  final String place;

  /// A shorter name, for under the icon.
  final String? short;

  /// What it does, in a few words, under the name.
  final String? hint;
  final String? shortcut;
  final bool selected;

  /// Drawn in the quieter color: the places that are not pages of saved things.
  final bool quiet;
  final VoidCallback? onTap;

  /// A small mark on the icon's corner, like a dot for something new.
  final Widget? badge;

  /// Drawn instead of the icon, like a profile picture.
  final Widget? leading;

  /// The icon's color, when it says something, like a warning.
  final Color? color;

  @override
  State<SidebarRow> createState() => _SidebarRowState();
}

class _SidebarRowState extends State<SidebarRow> {
  final _card = OverlayPortalController();
  Timer? _wait;

  /// Where the row was when its card opened.
  Rect _at = Rect.zero;

  void _enter() {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      final row = context.findRenderObject()! as RenderBox;
      setState(() => _at = row.localToGlobal(Offset.zero, ancestor: Overlay.of(context).context.findRenderObject()) & row.size);
      _card.show();
    });
  }

  void _leave() {
    _wait?.cancel();
    if (_card.isShowing) _card.hide();
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final w = widget;
    final bar = t.dress.sidebar;
    final ink = RailInk.of(t);
    // The card opens into the window, away from the panel's edge.
    final origin = switch (bar.place) {
      Place.left => Alignment.centerLeft,
      Place.right => Alignment.centerRight,
      Place.top => Alignment.topCenter,
      Place.bottom => Alignment.bottomCenter,
    };
    return OverlayPortal(
      controller: _card,
      overlayChildBuilder: (context) => Positioned.fill(
        child: IgnorePointer(
          child: CustomSingleChildLayout(
            delegate: CardSpot(_at, bar.place),
            child: _Card(label: w.label, hint: w.hint, shortcut: w.shortcut, origin: origin),
          ),
        ),
      ),
      child: MouseRegion(
        onEnter: (_) => _enter(),
        onExit: (_) => _leave(),
        child: Pressable(
          onTap: w.onTap == null
              ? null
              : () {
                  _leave();
                  w.onTap!();
                },
          radius: 7,
          selected: w.selected,
          label: w.label,
          builder: (context, s) {
            final filled = w.selected && bar.picked == Picked.accent;
            final back = filled ? t.accent : (w.selected && bar.picked == Picked.soft ? ink.fill : (s.hovered ? ink.hover : ink.hover.withValues(alpha: 0)));
            return AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              height: bar.row,
              width: bar.across ? bar.column : double.infinity,
              decoration: BoxDecoration(color: back, borderRadius: rounded(7)),
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  // A row that grows for a new look is too low for its name at
                  // first: both stay in its middle meanwhile.
                  OverflowBox(
                    maxHeight: double.infinity,
                    fit: OverflowBoxFit.deferToChild,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _sign(t, bar, ink, filled),
                        if (bar.names)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              w.short ?? w.label,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 9.5 * t.uiScale, height: 1.2, color: filled ? t.onAccent : (w.selected ? ink.strong : ink.soft)),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (w.badge != null) Positioned(top: 5, right: 5, child: w.badge!),
                  if (w.selected && bar.picked == Picked.edge) _edge(t, bar.place),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// The icon, as the look has it: a sticker in its place, its own color,
  /// or the look's one color for icons.
  Widget _sign(Tokens t, SidebarDress bar, RailInk ink, bool filled) {
    final w = widget;
    if (w.leading case final leading?) return leading;
    final sticker = bar.iconStickers[w.place];
    if (sticker != null && (stickerNames.contains(sticker) || ownPictures[sticker] != null)) return StickerPicture(sticker, size: bar.iconSize + 7);
    final own = bar.iconColors[w.place] ?? (bar.color == null ? t.dress.iconColor : null);
    return AppIcon(w.icon, size: bar.iconSize, tint: false, color: w.color ?? (filled ? t.onAccent : own ?? (w.selected ? ink.strong : ink.soft)));
  }

  /// A small bar at the panel's outer edge.
  Widget _edge(Tokens t, Place place) {
    final across = place == Place.top || place == Place.bottom;
    return Positioned(
      left: place == Place.left ? -3.5 : (across ? 0 : null),
      right: place == Place.right ? -3.5 : (across ? 0 : null),
      top: place == Place.top ? -3.5 : (across ? null : 0),
      bottom: place == Place.bottom ? -3.5 : (across ? null : 0),
      child: Center(
        child: Container(
          width: across ? 16 : 3,
          height: across ? 3 : 16,
          decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(2)),
        ),
      ),
    );
  }
}

/// Puts a card beside its icon, on the side away from the panel's edge, and
/// keeps all of it inside the window.
class CardSpot extends SingleChildLayoutDelegate {
  const CardSpot(this.icon, this.place);
  final Rect icon;
  final Place place;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size card) {
    final x = switch (place) {
      Place.left => icon.right + 12,
      Place.right => icon.left - 12 - card.width,
      _ => icon.center.dx - card.width / 2,
    };
    final y = switch (place) {
      Place.top => icon.bottom + 12,
      Place.bottom => icon.top - 12 - card.height,
      _ => icon.center.dy - card.height / 2,
    };
    double within(double at, double room) => room <= 16 ? 8 : at.clamp(8, room - 8);
    return Offset(within(x, size.width - card.width), within(y, size.height - card.height));
  }

  @override
  bool shouldRelayout(CardSpot old) => old.icon != icon || old.place != place;
}

/// The card beside a rail icon: its name, shortcut and what it does.
class _Card extends StatelessWidget {
  const _Card({required this.label, this.hint, this.shortcut, this.origin = Alignment.centerLeft});
  final Alignment origin;
  final String label;
  final String? hint;
  final String? shortcut;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260),
        child: PopPanel(
          radius: 10,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(11, 8, 11, 9),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(label, style: t.body.copyWith(fontWeight: FontWeight.w500, height: 1.25)),
                    ),
                    if (shortcut != null) ...[const SizedBox(width: 10), Text(shortcut!, style: t.caption.copyWith(color: t.t3))],
                  ],
                ),
                if (hint != null) ...[const SizedBox(height: 2), Text(hint!, style: t.small.copyWith(color: t.t2))],
              ],
            ),
          ),
        ),
      ).pop(origin: origin),
    );
  }
}
