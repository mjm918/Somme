import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import 'board_items.dart';
import 'board_model.dart';

/// A small square button on a board's bars.
class BarButton extends StatelessWidget {
  const BarButton({super.key, required this.icon, required this.label, this.onTap, this.on = false, this.size = 32, this.iconSize = 16, this.color});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool on;
  final double size, iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 500),
      child: Pressable(
        radius: 8,
        label: label,
        selected: on,
        pressScale: .9,
        onTap: onTap,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: on ? t.accent.withValues(alpha: t.dark ? .28 : .14) : (s.hovered ? t.f1 : Colors.transparent),
            borderRadius: rounded(8),
          ),
          alignment: Alignment.center,
          child: AppIcon(icon, size: iconSize, color: onTap == null ? t.t3 : (color ?? (on ? t.accentText : t.tx.withValues(alpha: .85)))),
        ),
      ),
    );
  }
}

class _Gap extends StatelessWidget {
  const _Gap();
  @override
  Widget build(BuildContext context) => Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 5), color: context.tk.line);
}

/// The tools, along the bottom of the board, as Freeform has them.
class ToolPalette extends StatelessWidget {
  const ToolPalette({super.key, required this.board, required this.onAi, required this.keys, required this.onImage});
  final Board board;
  final VoidCallback onAi;

  /// Asks for pictures to put on the board.
  final VoidCallback onImage;

  /// How a shortcut is written on this system.
  final String Function(String key) keys;

  static const shapes = [
    ('round', 'Rounded', LucideIcons300.squareRoundCorner),
    ('rect', 'Rectangle', LucideIcons300.square),
    ('ellipse', 'Ellipse', LucideIcons300.circle),
    ('diamond', 'Diamond', LucideIcons300.diamond),
    ('triangle', 'Triangle', LucideIcons300.triangle),
    ('hexagon', 'Hexagon', LucideIcons300.hexagon),
    ('parallelogram', 'Slanted', LucideIcons300.rectangleHorizontal),
    ('cylinder', 'Database', LucideIcons300.database),
    ('star', 'Star', LucideIcons300.star),
  ];

  static const presets = [
    ('slide', 'Slide 16:9', LucideIcons300.presentation),
    ('phone', 'Phone', LucideIcons300.smartphone),
    ('tablet', 'Tablet', LucideIcons300.tablet),
    ('browser', 'Browser', LucideIcons300.appWindow),
    ('desktop', 'Desktop', LucideIcons300.monitor),
  ];

  @override
  Widget build(BuildContext context) {
    final tool = board.tool;
    Widget b(BoardTool t, IconData icon, String label, String key) =>
        BarButton(icon: icon, label: '$label  ($key)', on: tool == t, onTap: () => board.tool = t);
    return GlassPanel(
      radius: 13,
      solid: true,
      padding: const EdgeInsets.all(5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          b(BoardTool.select, LucideIcons300.mousePointer2, 'Select', 'V'),
          b(BoardTool.hand, LucideIcons300.hand, 'Move the board', 'H'),
          const _Gap(),
          b(BoardTool.sticky, LucideIcons300.stickyNote, 'Sticky note', 'N'),
          b(BoardTool.text, LucideIcons300.type, 'Text', 'T'),
          Builder(
            builder: (context) => _WithMenu(
              tool: b(BoardTool.shape, shapes.firstWhere((s) => s.$1 == board.nextShape, orElse: () => shapes.first).$3, 'Shape', 'R'),
              label: 'Pick a shape',
              onMenu: () => showPopMenuBelow(
                context,
                width: 190,
                items: [
                  for (final (id, name, icon) in shapes)
                    MenuEntry(
                      name,
                      icon: icon,
                      checked: board.nextShape == id,
                      onTap: () {
                        board.nextShape = id;
                        board.tool = BoardTool.shape;
                        board.touch();
                      },
                    ),
                ],
              ),
            ),
          ),
          b(BoardTool.arrow, LucideIcons300.moveUpRight, 'Arrow', 'A'),
          BarButton(
            icon: board.penKind == 'marker' ? LucideIcons300.highlighter : (board.penKind == 'eraser' ? LucideIcons300.eraser : LucideIcons300.penLine),
            label: 'Draw  (P)',
            on: tool == BoardTool.pen,
            onTap: () {
              if (board.penKind == 'eraser') board.penKind = 'pen';
              board.tool = BoardTool.pen;
            },
          ),
          BarButton(icon: LucideIcons300.imagePlus, label: 'Picture  (I)', onTap: onImage),
          const _Gap(),
          b(BoardTool.mind, LucideIcons300.network, 'Mind map', 'M'),
          b(BoardTool.table, LucideIcons300.table, 'Table', 'G'),
          b(BoardTool.chart, LucideIcons300.chartColumn, 'Chart', 'C'),
          const _Gap(),
          Builder(
            builder: (context) => _WithMenu(
              tool: b(BoardTool.frame, LucideIcons300.frame, 'Frame, a slide', 'F'),
              label: 'Pick a frame size',
              onMenu: () => showPopMenuBelow(
                context,
                width: 190,
                items: [
                  for (final (id, name, icon) in presets)
                    MenuEntry(
                      name,
                      icon: icon,
                      checked: board.nextPreset == id,
                      onTap: () {
                        board.nextPreset = id;
                        board.tool = BoardTool.frame;
                        board.touch();
                      },
                    ),
                ],
              ),
            ),
          ),
          Builder(
            builder: (context) => _WithMenu(
              tool: b(BoardTool.widget, LucideIcons300.layoutTemplate, 'Wireframe', 'W'),
              label: 'Pick a part',
              onMenu: () => showPopMenuBelow(
                context,
                width: 190,
                items: [
                  for (final (id, name, icon) in WireItem.kinds)
                    MenuEntry(
                      name,
                      icon: icon,
                      checked: board.nextWidget == id,
                      onTap: () {
                        board.nextWidget = id;
                        board.tool = BoardTool.widget;
                        board.touch();
                      },
                    ),
                ],
              ),
            ),
          ),
          const _Gap(),
          BarButton(icon: LucideIcons300.sparkles, label: 'Draw with AI  (${keys('J')})', onTap: onAi, color: context.tk.accentText),
        ],
      ),
    );
  }
}

/// A tool with a small arrow under it that opens its choices.
class _WithMenu extends StatelessWidget {
  const _WithMenu({required this.tool, required this.label, required this.onMenu});
  final Widget tool;
  final String label;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        tool,
        Positioned(
          right: -1,
          bottom: -1,
          child: Tooltip(
            message: label,
            waitDuration: const Duration(milliseconds: 500),
            child: GestureDetector(
              onTap: onMenu,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: AppIcon(LucideIcons300.chevronDown, size: 9, color: t.t2),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// How big the board is drawn: smaller, the size, bigger, and fit.
class ZoomControl extends StatelessWidget {
  const ZoomControl({
    super.key,
    required this.zoom,
    required this.onZoom,
    required this.onFit,
    required this.onActual,
    required this.mapOn,
    required this.onMap,
  });
  final double zoom;
  final ValueChanged<double> onZoom;
  final VoidCallback onFit, onActual;

  /// Whether the map of the whole board shows, and the switch for it.
  final bool mapOn;
  final VoidCallback onMap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return GlassPanel(
      radius: 11,
      solid: true,
      padding: const EdgeInsets.all(3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BarButton(icon: LucideIcons300.minus, label: 'Smaller', size: 28, iconSize: 14, onTap: () => onZoom(zoom / 1.25)),
          Tooltip(
            message: 'Actual size',
            waitDuration: const Duration(milliseconds: 500),
            child: Pressable(
              radius: 7,
              label: 'Actual size',
              onTap: onActual,
              builder: (context, s) => Container(
                width: 50,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: s.hovered ? t.f1 : Colors.transparent, borderRadius: rounded(7)),
                child: Text('${(zoom * 100).round()}%', style: t.small.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
              ),
            ),
          ),
          BarButton(icon: LucideIcons300.plus, label: 'Bigger', size: 28, iconSize: 14, onTap: () => onZoom(zoom * 1.25)),
          BarButton(icon: LucideIcons300.scan, label: 'Fit everything  (⇧1)', size: 28, iconSize: 14, onTap: onFit),
          BarButton(icon: LucideIcons300.map, label: '${mapOn ? 'Hide' : 'Show'} the map  (⇧M)', size: 28, iconSize: 14, on: mapOn, onTap: onMap),
        ],
      ),
    );
  }
}

/// While drawing: pen, highlighter or eraser, the colour, and how thick.
class PenBar extends StatelessWidget {
  const PenBar({super.key, required this.board});
  final Board board;

  static const colors = [0xFF1C1C1E, 0xFFFFFFFF, 0xFFFF3B30, 0xFFFF9F0A, 0xFFFFCC00, 0xFF34C759, 0xFF0A6CF0, 0xFFAF52DE];
  static const widths = [2.0, 4.0, 8.0];

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    void set(void Function() change) {
      change();
      board.touch();
    }

    return GlassPanel(
      radius: 12,
      solid: true,
      padding: const EdgeInsets.all(4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (kind, icon, label) in const [
            ('pen', LucideIcons300.penLine, 'Pen  (P)'),
            ('marker', LucideIcons300.highlighter, 'Highlighter'),
            ('eraser', LucideIcons300.eraser, 'Eraser  (E)'),
          ])
            BarButton(icon: icon, label: label, size: 30, iconSize: 15, on: board.penKind == kind, onTap: () => set(() => board.penKind = kind)),
          const _Gap(),
          for (final c in colors)
            Tooltip(
              message: colorHex(c),
              waitDuration: const Duration(milliseconds: 500),
              child: Pressable(
                radius: 12,
                label: 'Pen ${colorHex(c)}',
                pressScale: .9,
                onTap: () => set(() {
                  board.penColor = c;
                  if (board.penKind == 'eraser') board.penKind = 'pen';
                }),
                builder: (context, s) => SizedBox(
                  width: 26,
                  height: 30,
                  child: Center(
                    child: AnimatedContainer(
                      duration: Motion.fast,
                      curve: Motion.smooth,
                      width: board.penColor == c ? 20 : (s.hovered ? 18 : 16),
                      height: board.penColor == c ? 20 : (s.hovered ? 18 : 16),
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(color: board.penColor == c ? t.accent : t.line2, width: board.penColor == c ? 2 : .8),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          const _Gap(),
          for (final w in widths)
            Pressable(
              radius: 7,
              label: 'Line ${w.round()}',
              pressScale: .9,
              selected: board.penWidth == w,
              onTap: () => set(() => board.penWidth = w),
              builder: (context, s) => AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.smooth,
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: board.penWidth == w ? t.accent.withValues(alpha: t.dark ? .28 : .14) : (s.hovered ? t.f1 : Colors.transparent),
                  borderRadius: rounded(8),
                ),
                alignment: Alignment.center,
                child: Container(
                  width: 16,
                  height: w.clamp(2, 7),
                  decoration: BoxDecoration(color: t.tx.withValues(alpha: .85), borderRadius: rounded(4)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The whole board, small: each thing in its own colour, and a box for
/// what the view shows. A click or a drag on it moves the view there.
class MiniMap extends StatelessWidget {
  const MiniMap({super.key, required this.board, required this.seen, required this.look, required this.onJump});
  final Board board;

  /// What the view shows, on the board.
  final Rect seen;
  final BoardLook look;

  /// Moves the view so this board point is in its middle.
  final ValueChanged<Offset> onJump;

  static const size = Size(208, 136);

  /// The board points the map spans: everything on the board, and the
  /// middle of the view, so it is clear where the view is even far away.
  Rect get world {
    final all = board.bounds;
    final middle = Rect.fromCenter(center: seen.center, width: seen.width * .3, height: seen.height * .3);
    final box = all == null ? seen : all.expandToInclude(middle);
    return box.inflate(math.max(box.width, box.height) * .06);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    const pad = 6.0;
    final inner = Size(size.width - pad * 2, size.height - pad * 2);
    final w = world;
    final scale = math.min(inner.width / w.width, inner.height / w.height);
    // The map sits in the middle of its panel.
    final offset = Offset((inner.width - w.width * scale) / 2, (inner.height - w.height * scale) / 2);
    Offset toBoard(Offset local) => w.topLeft + (local - offset) / scale;
    return Tooltip(
      message: 'The whole board. Click or drag to go there.',
      waitDuration: const Duration(milliseconds: 900),
      child: GlassPanel(
        radius: 11,
        solid: true,
        padding: const EdgeInsets.all(pad),
        child: SizedBox.fromSize(
          size: inner,
          child: MouseRegion(
            cursor: SystemMouseCursors.move,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanDown: (d) => onJump(toBoard(d.localPosition)),
              onPanUpdate: (d) => onJump(toBoard(d.localPosition)),
              child: ClipRRect(
                borderRadius: rounded(6),
                child: CustomPaint(
                  painter: _MapPainter(board: board, world: w, scale: scale, offset: offset, seen: seen, look: look, accent: t.accent),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.board,
    required this.world,
    required this.scale,
    required this.offset,
    required this.seen,
    required this.look,
    required this.accent,
  });
  final Board board;
  final Rect world, seen;
  final double scale;
  final Offset offset;
  final BoardLook look;
  final Color accent;

  Rect _map(Rect r) => Rect.fromLTWH(offset.dx + (r.left - world.left) * scale, offset.dy + (r.top - world.top) * scale, r.width * scale, r.height * scale);

  @override
  void paint(Canvas canvas, Size size) {
    final soft = look.dark ? const Color(0x33FFFFFF) : const Color(0x22000000);
    for (final item in board.items) {
      if (item.kind == ItemKind.arrow || board.hiddenInMind(item)) continue;
      final r = _map(item.rect);
      // Too small to see is still a dot.
      final box = Rect.fromCenter(center: r.center, width: math.max(r.width, 2), height: math.max(r.height, 2));
      final round = RRect.fromRectAndRadius(box, Radius.circular(math.min(3, box.shortestSide / 3)));
      switch (item.kind) {
        case ItemKind.frame:
          canvas.drawRRect(round, Paint()..color = look.frame.withValues(alpha: .9));
          canvas.drawRRect(
            round,
            Paint()
              ..color = soft
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1,
          );
        case ItemKind.pen:
          final pts = Board.penPoints(item);
          if (pts.length < 2) break;
          final path = Path()..moveTo(_map(Rect.fromLTWH(pts.first.dx, pts.first.dy, 0, 0)).left, _map(Rect.fromLTWH(pts.first.dx, pts.first.dy, 0, 0)).top);
          for (final p in pts.skip(1)) {
            final m = _map(Rect.fromLTWH(p.dx, p.dy, 0, 0));
            path.lineTo(m.left, m.top);
          }
          canvas.drawPath(
            path,
            Paint()
              ..color = Color(item.stroke ?? 0xFFFF3B30).withValues(alpha: item.pen == 'marker' ? .4 : 1)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
          );
        case ItemKind.mind:
          canvas.drawRRect(round, Paint()..color = Color(board.branchColor(item)).withValues(alpha: board.depthOf(item) == 0 ? 1 : .6));
        case ItemKind.image:
          canvas.drawRRect(round, Paint()..color = look.dark ? const Color(0xFF636366) : const Color(0xFFAEAEB2));
        case ItemKind.text:
          canvas.drawRRect(round, Paint()..color = look.ink.withValues(alpha: .35));
        default:
          final fill = look.fillOf(item);
          canvas.drawRRect(round, Paint()..color = fill.a < .1 ? soft : fill);
      }
    }
    // What the view shows.
    final view = _map(seen).intersect(Offset.zero & size);
    if (view.width > 0 && view.height > 0) {
      final box = RRect.fromRectAndRadius(view, const Radius.circular(3));
      canvas.drawRRect(box, Paint()..color = accent.withValues(alpha: .1));
      canvas.drawRRect(
        box,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) => true;
}
