import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';

import '../theme/tokens.dart';

extension SommeAnimate on Widget {
  /// Parts of a screen come in one after the other: fade and rise 9px.
  /// With the Mac's Reduce motion on, they only fade.
  Widget rise([int step = 0]) {
    final a = animate(delay: Motion.of(30 * step)).fadeIn(duration: Motion.rise, curve: Motion.smooth);
    return Motion.reduce ? a : a.moveY(begin: 9, end: 0, duration: Motion.rise, curve: Motion.smooth);
  }

  /// Springy pop, used for bubbles and small marks. A fade only with the
  /// Mac's Reduce motion on.
  Widget pop({int delayMs = 0, Alignment origin = Alignment.bottomLeft}) {
    final a = animate(delay: Motion.of(delayMs)).fadeIn(duration: Motion.of(180), curve: Motion.smooth);
    return Motion.reduce ? a : a.scale(begin: const Offset(.82, .82), end: const Offset(1, 1), duration: Motion.pop, curve: Motion.snappy, alignment: origin);
  }
}

/// Fades from one child to the next when the child's key changes.
///
/// Use this and not AnimatedSwitcher with its own fade. That one names each
/// fading child after the child's key, so going back to a child that is
/// still fading out gives two with one name: Flutter takes them for the same
/// child and the old one stays on screen for good.
class Swap extends StatelessWidget {
  const Swap({super.key, required this.child, Duration? duration, this.curve = Motion.smooth}) : _duration = duration;
  final Widget child;
  final Duration? _duration;
  Duration get duration => _duration ?? Motion.fast;

  /// How the new child comes in.
  final Curve curve;

  static Widget _fade(Widget child, Animation<double> animation) => FadeTransition(opacity: animation, child: child);

  @override
  Widget build(BuildContext context) =>
      AnimatedSwitcher(duration: duration, switchInCurve: curve, switchOutCurve: Motion.exit, transitionBuilder: _fade, child: child);
}

/// Remembers what had the keyboard when a sheet opened over the app, to
/// hand it back when the sheet closes.
///
/// A sheet drawn over the app must also wrap itself in a [FocusScope]:
/// without one, a field marked autofocus is passed over while a terminal
/// has the keyboard, and typing goes on into the terminal behind the sheet.
class FocusReturn {
  FocusReturn() : _before = FocusManager.instance.primaryFocus;
  final FocusNode? _before;

  void giveBack() {
    final before = _before;
    if (before != null && before.context != null) before.requestFocus();
  }
}

/// Three dots that bounce, like someone typing.
class TypingDots extends StatefulWidget {
  const TypingDots({super.key, this.color});
  final Color? color;

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.tk.t2;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++)
            Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
              child: Builder(
                builder: (context) {
                  final p = (_c.value - i * .12) % 1.0;
                  final lift = p < .6 ? math.sin(p / .6 * math.pi) : 0.0;
                  return Transform.translate(
                    offset: Offset(0, -4 * lift),
                    child: Opacity(
                      opacity: .45 + .55 * lift,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Sound bars. They move while [playing].
class Waveform extends StatefulWidget {
  const Waveform({super.key, this.bars = 24, this.playing = false, this.color, this.height = 22, this.seed = 7});
  final int bars;
  final bool playing;
  final Color? color;
  final double height;
  final int seed;

  @override
  State<Waveform> createState() => _WaveformState();
}

class _WaveformState extends State<Waveform> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000));
  late final List<double> _base;
  late final List<double> _phase;

  @override
  void initState() {
    super.initState();
    final r = math.Random(widget.seed);
    _base = List.generate(widget.bars, (i) => .28 + .72 * (.5 + .5 * math.sin(i * 1.7 + r.nextDouble() * 2)) * (.6 + .4 * r.nextDouble()));
    _phase = List.generate(widget.bars, (_) => r.nextDouble());
    if (widget.playing) _c.repeat();
  }

  @override
  void didUpdateWidget(Waveform old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_c.isAnimating) _c.repeat();
    if (!widget.playing && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.tk.t2;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => CustomPaint(
        size: Size(widget.bars * 4.5 - 2, widget.height),
        painter: _WavePainter(base: _base, phase: _phase, t: widget.playing ? _c.value : null, color: color),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({required this.base, required this.phase, required this.t, required this.color});
  final List<double> base, phase;
  final double? t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var i = 0; i < base.length; i++) {
      final x = i * 4.5;
      if (x + 2.5 > size.width + .01) break;
      final move = t == null ? 1.0 : .55 + .45 * math.sin((t! + phase[i]) * 2 * math.pi);
      final h = math.max(3.0, size.height * base[i] * move);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, (size.height - h) / 2, 2.5, h), const Radius.circular(2)), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.t != t || old.color != color;
}

/// Text with a light band moving across it, shown while AI is working.
class ShimmerText extends StatelessWidget {
  const ShimmerText(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Text(
      text,
      style: (style ?? t.body).copyWith(color: t.t2, fontWeight: FontWeight.w500),
    ).animate(onPlay: (c) => c.repeat()).shimmer(duration: const Duration(milliseconds: 1300), color: t.tx);
  }
}

/// A blinking text caret, shown at the end of text that is still coming in.
class BlinkCaret extends StatelessWidget {
  const BlinkCaret({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      width: 2,
      height: 14,
      margin: const EdgeInsets.only(left: 2),
      decoration: BoxDecoration(color: t.accentText, borderRadius: rounded(1)),
    ).animate(onPlay: (c) => c.repeat(reverse: true)).fade(begin: 1, end: 0, duration: const Duration(milliseconds: 500), curve: Curves.easeInOut);
  }
}

/// A small dot that breathes, for "live".
class PulseDot extends StatelessWidget {
  const PulseDot({super.key, this.color, this.size = 7});
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.tk.ok;
    return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        )
        .animate(onPlay: (c) => c.repeat(reverse: true))
        .scaleXY(begin: 1, end: .8, duration: const Duration(milliseconds: 1000), curve: Curves.easeInOut)
        .fade(begin: 1, end: .35, duration: const Duration(milliseconds: 1000), curve: Curves.easeInOut);
  }
}
