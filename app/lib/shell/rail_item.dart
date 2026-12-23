import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import '../widgets/motion.dart';
import '../widgets/pressable.dart';
import '../widgets/surfaces.dart';

/// One place on the sidebar rail: an icon only. Held under the pointer for
/// a moment, a card beside it says its name, its shortcut and what it does.
class SidebarRow extends StatefulWidget {
  const SidebarRow({
    super.key,
    required this.icon,
    required this.label,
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
  final _link = LayerLink();
  final _card = OverlayPortalController();
  Timer? _wait;

  void _enter() {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 280), () {
      if (mounted) _card.show();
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
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _card,
        overlayChildBuilder: (context) => Positioned(
          left: 0,
          top: 0,
          child: CompositedTransformFollower(
            link: _link,
            targetAnchor: Alignment.centerRight,
            followerAnchor: Alignment.centerLeft,
            offset: const Offset(12, 0),
            child: IgnorePointer(
              child: _Card(label: w.label, hint: w.hint, shortcut: w.shortcut),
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
            builder: (context, s) => AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              height: 34,
              width: double.infinity,
              decoration: BoxDecoration(color: w.selected ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(7)),
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  w.leading ?? Icon(w.icon, size: 17, color: w.color ?? (w.selected ? t.tx : t.t2)),
                  if (w.badge != null) Positioned(top: 5, right: 5, child: w.badge!),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The card beside a rail icon: its name, shortcut and what it does.
class _Card extends StatelessWidget {
  const _Card({required this.label, this.hint, this.shortcut});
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
      ).pop(origin: Alignment.centerLeft),
    );
  }
}
