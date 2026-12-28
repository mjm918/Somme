import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../theme/tokens.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import 'board_model.dart';
import 'board_paint.dart';

/// Opens a small panel by [anchor] (in global points), above it when there
/// is no room below. Closes on a click outside or Esc.
Future<T?> showBoardPopover<T>(BuildContext context, {required Rect anchor, required WidgetBuilder builder, double width = 260}) =>
    showPopover<T>(context, anchor: anchor, builder: builder, width: width);

/// What a colour goes to.
enum Paint3 { fill, line, text }

/// Picks a colour for what is picked on the board: swatches first, then any
/// colour by hand, by hex, and the ones used lately.
class ColorPanel extends StatefulWidget {
  const ColorPanel({super.key, required this.board, required this.targets, required this.onPick});
  final Board board;
  final List<Paint3> targets;
  final void Function(Paint3 target, int? argb) onPick;

  /// Colours picked lately, newest first, for as long as the app runs.
  static final recent = <int>[];

  @override
  State<ColorPanel> createState() => _ColorPanelState();
}

class _ColorPanelState extends State<ColorPanel> {
  late Paint3 _target = widget.targets.first;
  HSVColor _hsv = const HSVColor.fromAHSV(1, 210, .9, .94);
  late final _hex = TextEditingController();

  @override
  void initState() {
    super.initState();
    _syncFromPicked();
  }

  void _syncFromPicked() {
    final item = widget.board.item(widget.board.picked.firstOrNull);
    final now = switch (_target) {
      Paint3.fill => item?.fill,
      Paint3.line => item?.stroke,
      Paint3.text => item?.ink,
    };
    if (now != null) _hsv = HSVColor.fromColor(Color(now));
    _hex.text = now == null ? '' : colorHex(now);
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _pick(int? argb, {bool keep = true}) {
    if (argb != null && keep) {
      ColorPanel.recent
        ..remove(argb)
        ..insert(0, argb);
      if (ColorPanel.recent.length > 10) ColorPanel.recent.removeLast();
    }
    widget.onPick(_target, argb);
    setState(() {
      if (argb != null) _hsv = HSVColor.fromColor(Color(argb));
      _hex.text = argb == null ? '' : colorHex(argb);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final sticky = widget.board.picked.map(widget.board.item).any((i) => i?.kind == ItemKind.sticky);
    return Container(
      decoration: BoxDecoration(
        color: t.pop,
        borderRadius: rounded(12),
        border: Border.all(color: t.popRim, width: .5),
        boxShadow: t.popShadow,
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.targets.length > 1) ...[
            _Segments(
              labels: [
                for (final target in widget.targets)
                  switch (target) {
                    Paint3.fill => 'Fill',
                    Paint3.line => 'Line',
                    Paint3.text => 'Text',
                  },
              ],
              index: widget.targets.indexOf(_target),
              onChanged: (i) => setState(() {
                _target = widget.targets[i];
                _syncFromPicked();
              }),
            ),
            const SizedBox(height: 10),
          ],
          if (sticky && _target == Paint3.fill) ...[_SwatchRow(colors: BoardColors.paper, onPick: _pick), const SizedBox(height: 8)],
          _SwatchRow(colors: BoardColors.neutrals, onPick: _pick, none: _target != Paint3.text ? () => _pick(null, keep: false) : null),
          const SizedBox(height: 6),
          for (final by in const [.22, 0.0, -.18]) ...[
            _SwatchRow(colors: [for (final h in BoardColors.hues) by == 0 ? h : BoardColors.shade(h, by)], onPick: _pick),
            const SizedBox(height: 4),
          ],
          const SizedBox(height: 8),
          // Any colour: how much of it and how light on the square, which
          // colour on the strip.
          _SatValue(hsv: _hsv, onChanged: (hsv) => _pick(hsv.toColor().toARGB32(), keep: false)),
          const SizedBox(height: 8),
          _HueStrip(hue: _hsv.hue, onChanged: (h) => _pick(_hsv.withHue(h).toColor().toARGB32(), keep: false)),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: _hsv.toColor(),
                  borderRadius: rounded(7),
                  border: Border.all(color: t.line2, width: .5),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 28,
                  child: TextField(
                    controller: _hex,
                    style: t.body.copyWith(fontFamily: 'JetBrains Mono', fontSize: 12.5),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '#0A6CF0',
                      hintStyle: t.body.copyWith(color: t.t3, fontFamily: 'JetBrains Mono', fontSize: 12.5),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                      filled: true,
                      fillColor: t.f1,
                      border: OutlineInputBorder(borderRadius: rounded(7), borderSide: BorderSide.none),
                    ),
                    onSubmitted: (v) {
                      final c = parseColor(v);
                      if (c != null) _pick(c);
                    },
                  ),
                ),
              ),
            ],
          ),
          if (ColorPanel.recent.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Recent', style: t.caption),
            const SizedBox(height: 5),
            _SwatchRow(colors: ColorPanel.recent, onPick: _pick, fill: false),
          ],
        ],
      ),
    );
  }
}

class _Segments extends StatelessWidget {
  const _Segments({required this.labels, required this.index, required this.onChanged});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      height: 28,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: t.f1, borderRadius: rounded(8)),
      child: Row(
        children: [
          for (final (i, label) in labels.indexed)
            Expanded(
              child: Pressable(
                radius: 6,
                label: label,
                selected: i == index,
                onTap: () => onChanged(i),
                builder: (context, s) => AnimatedContainer(
                  duration: Motion.fast,
                  curve: Motion.smooth,
                  decoration: BoxDecoration(
                    color: i == index ? t.segOn : Colors.transparent,
                    borderRadius: rounded(6),
                    boxShadow: i == index ? [BoxShadow(color: Colors.black.withValues(alpha: .12), blurRadius: 3, offset: const Offset(0, 1))] : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(label, style: t.small.copyWith(color: i == index ? t.tx : t.t2)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SwatchRow extends StatelessWidget {
  const _SwatchRow({required this.colors, required this.onPick, this.none, this.fill = true});
  final List<int> colors;
  final ValueChanged<int?> onPick;
  final VoidCallback? none;

  /// Whether the row spreads across the panel.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget swatch(Widget child, VoidCallback onTap, String label) => Pressable(
      radius: 6,
      label: label,
      pressScale: .9,
      onTap: onTap,
      builder: (context, s) => AnimatedScale(duration: Motion.fast, curve: Motion.smooth, scale: s.hovered ? 1.12 : 1, child: child),
    );
    final items = [
      if (none != null)
        swatch(
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              borderRadius: rounded(5),
              border: Border.all(color: t.line2),
            ),
            child: CustomPaint(painter: _Slash(t.bad)),
          ),
          none!,
          'None',
        ),
      for (final c in colors)
        swatch(
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: Color(c),
              borderRadius: rounded(5),
              border: Border.all(color: Colors.black.withValues(alpha: .12), width: .5),
            ),
          ),
          () => onPick(c),
          colorHex(c),
        ),
    ];
    return fill ? Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: items) : Wrap(spacing: 4, children: items);
  }
}

class _Slash extends CustomPainter {
  _Slash(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawLine(
    Offset(size.width - 3, 3),
    Offset(3, size.height - 3),
    Paint()
      ..color = color
      ..strokeWidth = 1.5,
  );
  @override
  bool shouldRepaint(_Slash old) => false;
}

class _SatValue extends StatelessWidget {
  const _SatValue({required this.hsv, required this.onChanged});
  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        const h = 110.0;
        void at(Offset p) => onChanged(hsv.withSaturation((p.dx / box.maxWidth).clamp(0, 1)).withValue(1 - (p.dy / h).clamp(0.0, 1.0)));
        return GestureDetector(
          onPanDown: (d) => at(d.localPosition),
          onPanUpdate: (d) => at(d.localPosition),
          child: ClipRRect(
            borderRadius: rounded(8),
            child: SizedBox(
              height: h,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.white, HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor()])),
                    ),
                  ),
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black]),
                      ),
                    ),
                  ),
                  Positioned(
                    left: hsv.saturation * box.maxWidth - 7,
                    top: (1 - hsv.value) * h - 7,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 3)],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HueStrip extends StatelessWidget {
  const _HueStrip({required this.hue, required this.onChanged});
  final double hue;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        void at(Offset p) => onChanged((p.dx / box.maxWidth).clamp(0, 1) * 359.9);
        return GestureDetector(
          onPanDown: (d) => at(d.localPosition),
          onPanUpdate: (d) => at(d.localPosition),
          child: SizedBox(
            height: 14,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: rounded(7),
                      gradient: LinearGradient(colors: [for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h % 360 * 1.0, 1, 1).toColor()]),
                    ),
                  ),
                ),
                Positioned(
                  left: hue / 360 * box.maxWidth - 7,
                  top: 0,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 3)],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The colour well on the bar over a pick: the fill, or the line, or the ink.
class ColorWell extends StatelessWidget {
  const ColorWell({super.key, required this.color, required this.onTap, this.size = 18});
  final Color? color;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Tooltip(
      message: 'Colour',
      waitDuration: const Duration(milliseconds: 600),
      child: Pressable(
        radius: 7,
        label: 'Colour',
        onTap: onTap,
        pressScale: .92,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: s.hovered ? t.f1 : Colors.transparent, borderRadius: rounded(7)),
          alignment: Alignment.center,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              gradient: color == null
                  ? const SweepGradient(
                      colors: [Color(0xFFFF3B30), Color(0xFFFFCC00), Color(0xFF34C759), Color(0xFF0A6CF0), Color(0xFFAF52DE), Color(0xFFFF3B30)],
                    )
                  : null,
              border: Border.all(color: t.line2, width: .8),
            ),
            child: color == null ? null : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

/// Icons for what a colour goes to.
IconData paintIcon(Paint3 p) => switch (p) {
  Paint3.fill => LucideIcons300.paintBucket,
  Paint3.line => LucideIcons300.penLine,
  Paint3.text => LucideIcons300.type,
};
