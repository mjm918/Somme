import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/tokens.dart';
import 'board_items.dart';
import 'board_model.dart';
import 'board_paint.dart';

/// The board's frames as slides, one at a time, filling the window. The
/// arrow keys and a click move on; Esc ends it. With no frames, the whole
/// board is the one slide.
class Present extends StatefulWidget {
  const Present({super.key, required this.board, this.start = 0, this.close});
  final Board board;
  final int start;

  /// What ends it where there is no Esc key. Swipes move on there too.
  final Widget? close;

  @override
  State<Present> createState() => _PresentState();
}

class _PresentState extends State<Present> {
  late int _at = widget.start;
  final _focus = FocusNode(debugLabel: 'present');
  bool _forward = true;

  List<Rect> get _slides {
    final frames = widget.board.frames;
    if (frames.isNotEmpty) return [for (final f in frames) f.rect];
    final all = widget.board.bounds;
    return all == null ? const [] : [all.inflate(40)];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _go(int by) {
    final n = _slides.length;
    final next = (_at + by).clamp(0, math.max(0, n - 1)).toInt();
    if (next == _at) return;
    setState(() {
      _forward = by > 0;
      _at = next;
    });
  }

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.escape:
        Navigator.of(context).pop();
      case LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.space || LogicalKeyboardKey.pageDown || LogicalKeyboardKey.enter:
        _go(1);
      case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.pageUp:
        _go(-1);
      case LogicalKeyboardKey.home:
        setState(() => _at = 0);
      case LogicalKeyboardKey.end:
        setState(() => _at = math.max(0, _slides.length - 1));
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final slides = _slides;
    final look = BoardLook(t);
    return Focus(
      focusNode: _focus,
      onKeyEvent: _key,
      child: Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          // Under a finger the left of the screen goes back.
          onTapUp: (e) => _go(widget.close != null && e.globalPosition.dx < MediaQuery.sizeOf(context).width * .3 ? -1 : 1),
          onSecondaryTap: () => _go(-1),
          onHorizontalDragEnd: widget.close == null
              ? null
              : (e) {
                  final speed = e.primaryVelocity ?? 0;
                  if (speed.abs() > 80) _go(speed < 0 ? 1 : -1);
                },
          child: ColoredBox(
            color: t.dark ? Colors.black : const Color(0xFF1C1C1E),
            child: Stack(
              children: [
                Positioned.fill(
                  child: slides.isEmpty
                      ? Center(
                          child: Text('Add a frame to present it.', style: t.body.copyWith(color: Colors.white70)),
                        )
                      : AnimatedSwitcher(
                          duration: Motion.slide,
                          switchInCurve: Motion.smooth,
                          switchOutCurve: Motion.exit,
                          transitionBuilder: (child, a) => FadeTransition(
                            opacity: a,
                            child: SlideTransition(
                              position: Tween(begin: Motion.reduce ? Offset.zero : Offset(_forward ? .04 : -.04, 0), end: Offset.zero).animate(a),
                              child: child,
                            ),
                          ),
                          child: _Slide(key: ValueKey(_at), board: widget.board, area: slides[_at], look: look),
                        ),
                ),
                if (widget.close case final close?) ...[
                  Positioned(top: MediaQuery.paddingOf(context).top + 2, left: 12, child: close),
                  if (slides.length > 1)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: MediaQuery.paddingOf(context).bottom + 12,
                      child: Text('${_at + 1} of ${slides.length}', textAlign: TextAlign.center, style: t.small.copyWith(fontSize: 14, color: Colors.white70)),
                    ),
                ] else
                  Positioned(
                    right: 20,
                    bottom: 16,
                    child: Text('${slides.isEmpty ? 0 : _at + 1} / ${slides.length}   Esc to end', style: t.small.copyWith(color: Colors.white38)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One part of the board, as big as fits the window.
class _Slide extends StatelessWidget {
  const _Slide({super.key, required this.board, required this.area, required this.look});
  final Board board;
  final Rect area;
  final BoardLook look;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final pad = box.maxWidth < 600 ? 12.0 : 32.0;
        final scale = math.min((box.maxWidth - pad * 2) / area.width, (box.maxHeight - pad * 2) / area.height);
        final w = area.width * scale, h = area.height * scale;
        final things = [
          for (final item in board.items)
            if (item.kind != ItemKind.arrow && !board.hiddenInMind(item) && item.rect.overlaps(area)) item,
        ];
        return Center(
          child: ClipRRect(
            borderRadius: rounded(10 * scale.clamp(.5, 2)),
            child: SizedBox(
              width: w,
              height: h,
              child: Stack(
                children: [
                  for (final item in things.where((i) => i.kind == ItemKind.frame)) _put(item, scale),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _Lines(board: board, area: area, scale: scale, ink: look.line, accent: look.t.accent),
                    ),
                  ),
                  for (final item in things.where((i) => i.kind != ItemKind.frame)) _put(item, scale),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _put(BoardItem item, double scale) {
    return Positioned(
      left: (item.x - area.left) * scale,
      top: (item.y - area.top) * scale,
      width: item.w * scale,
      height: item.h * scale,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: item.w,
        maxWidth: item.w,
        minHeight: item.h,
        maxHeight: item.h,
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: item.w,
            height: item.h,
            child: IgnorePointer(
              child: ItemView(board: board, item: item, look: look, onEditEnd: (_, _, _) {}),
            ),
          ),
        ),
      ),
    );
  }
}

class _Lines extends CustomPainter {
  _Lines({required this.board, required this.area, required this.scale, required this.ink, required this.accent});
  final Board board;
  final Rect area;
  final double scale;
  final Color ink, accent;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(scale)
      ..translate(-area.left, -area.top);
    // Nothing is picked while presenting.
    final picked = {...board.picked};
    board.picked.clear();
    LinesPainter(board: board, ink: ink, accent: accent, revision: 0).paint(canvas, size);
    board.picked.addAll(picked);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Lines old) => old.area != area || old.scale != scale;
}
