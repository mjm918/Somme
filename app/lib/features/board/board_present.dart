import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/platform_info.dart' as os;
import '../../theme/tokens.dart';
import '../../widgets/canvas_camera.dart';
import 'board_items.dart';
import 'board_model.dart';
import 'board_paint.dart';

/// The board's frames as slides, one at a time, filling the window. The
/// arrow keys and a click move on; Esc ends it. With no frames, the whole
/// board is the one slide.
///
/// A slide can be looked at up close: a pinch, or the wheel with ⌘ or Ctrl
/// held, makes it bigger, and two fingers or a drag move it about. A click
/// then shows the whole slide again, and the next one moves on.
class Present extends StatefulWidget {
  const Present({super.key, required this.board, this.start = 0, this.close});
  final Board board;
  final int start;

  /// What ends it where there is no Esc key. Swipes move on there too.
  final Widget? close;

  @override
  State<Present> createState() => _PresentState();
}

class _PresentState extends State<Present> with TickerProviderStateMixin {
  late int _at = widget.start;
  final _focus = FocusNode(debugLabel: 'present');
  bool _forward = true;

  /// How the slide in front is looked at. Each slide has its own, so one
  /// that fades away stays as it was.
  late SlideCamera _camera;
  late CanvasMotion _motion;
  bool _near = false;
  Size _size = Size.zero;

  void _look() {
    _near = false;
    _camera = SlideCamera()..addListener(_moved);
    _motion = CanvasMotion(_camera, this);
  }

  void _unlook() {
    _camera.removeListener(_moved);
    _motion.dispose();
  }

  /// The pointer and the words in the corner follow whether it is zoomed.
  void _moved() {
    if (_camera.near != _near) setState(() => _near = _camera.near);
  }

  List<Rect> get _slides {
    final frames = widget.board.frames;
    if (frames.isNotEmpty) return [for (final f in frames) f.rect];
    final all = widget.board.bounds;
    return all == null ? const [] : [all.inflate(40)];
  }

  @override
  void initState() {
    super.initState();
    _look();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _unlook();
    _focus.dispose();
    super.dispose();
  }

  void _go(int by) => _show(_at + by);

  void _show(int slide) {
    final next = slide.clamp(0, math.max(0, _slides.length - 1)).toInt();
    if (next == _at) return;
    _unlook();
    setState(() {
      _forward = next > _at;
      _at = next;
      _look();
    });
  }

  // ------------------------------------------------------------ up close

  void _whole() => _motion.flyTo(Offset.zero, 1, _size);
  void _zoomBy(double by) => _motion.zoomBy(_size.center(Offset.zero), by);

  void _tap(Offset at) {
    // Up close, a click shows the whole slide again: nothing moves on by
    // mistake while someone looks at a part of it.
    if (_near) return _whole();
    // Under a finger the left of the screen goes back.
    _go(widget.close != null && at.dx < _size.width * .3 ? -1 : 1);
  }

  void _signal(PointerSignalEvent e) {
    switch (e) {
      case PointerScrollInertiaCancelEvent():
        _motion.stop();
      case PointerScrollEvent():
        final keys = HardwareKeyboard.instance;
        if (keys.isMetaPressed || keys.isControlPressed) {
          _motion.zoomBy(e.localPosition, math.exp(-e.scrollDelta.dy / 300));
        } else if (_near) {
          _motion.wheelPan(e.scrollDelta);
        }
      case PointerScaleEvent():
        _motion.zoomBy(e.localPosition, e.scale);
      default:
        break;
    }
  }

  /// The most fingers this touch had: a swipe is one alone.
  int _fingers = 0;
  bool _wasNear = false;

  /// The mouse button that went down last, and where a drag began and is now.
  int _button = 0;
  Offset _from = Offset.zero, _to = Offset.zero;

  void _dragStart(ScaleStartDetails e) {
    if (_fingers == 0) _wasNear = _near;
    if (_fingers == 0) _from = _to = e.localFocalPoint;
    _fingers = math.max(_fingers, e.pointerCount);
    _motion.touchStart(e.localFocalPoint);
  }

  void _dragMove(ScaleUpdateDetails e) {
    if ((e.localFocalPoint - _from).distance > (_to - _from).distance) _to = e.localFocalPoint;
    _motion.touchMove(e.localFocalPoint, e.focalPointDelta, e.scale, e.sourceTimeStamp ?? Duration.zero);
  }

  void _dragEnd(ScaleEndDetails e) {
    _motion.touchEnd();
    if (e.pointerCount > 0) return;
    final one = _fingers < 2;
    final swipe = one && !_wasNear && widget.close != null;
    _fingers = 0;
    // A mouse is a drag after two pixels. A hand that shakes that little
    // while it clicks still means a click.
    if (one && widget.close == null && (_to - _from).distance < (_wasNear ? 6 : kTouchSlop)) {
      return _button & kSecondaryButton != 0 ? _go(-1) : _tap(_from);
    }
    final speed = e.velocity.pixelsPerSecond;
    if (swipe && speed.dx.abs() > 80 && speed.dx.abs() > speed.dy.abs()) _go(speed.dx < 0 ? 1 : -1);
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
        _show(0);
      case LogicalKeyboardKey.end:
        _show(_slides.length - 1);
      case LogicalKeyboardKey.equal || LogicalKeyboardKey.add || LogicalKeyboardKey.numpadAdd:
        _zoomBy(1.25);
      case LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract:
        _zoomBy(1 / 1.25);
      case LogicalKeyboardKey.digit0 || LogicalKeyboardKey.numpad0:
        _whole();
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
        child: LayoutBuilder(
          builder: (context, box) {
            _size = box.biggest;
            return Listener(
              onPointerDown: (e) => _button = e.buttons,
              onPointerPanZoomStart: (e) => _motion.pinchStart(e),
              onPointerPanZoomUpdate: (e) => _motion.pinchUpdate(e),
              onPointerPanZoomEnd: (e) => _motion.pinchEnd(e),
              onPointerSignal: _signal,
              child: GestureDetector(
                // The trackpad's two fingers are followed above, from the
                // first bit they move.
                supportedDevices: const {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.mouse,
                  PointerDeviceKind.stylus,
                  PointerDeviceKind.invertedStylus,
                  PointerDeviceKind.unknown,
                },
                onTapUp: (e) => _tap(e.localPosition),
                onSecondaryTap: () => _go(-1),
                onScaleStart: _dragStart,
                onScaleUpdate: _dragMove,
                onScaleEnd: _dragEnd,
                child: MouseRegion(cursor: _near ? SystemMouseCursors.grab : MouseCursor.defer, child: _stage(context, t, slides, look)),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _stage(BuildContext context, Tokens t, List<Rect> slides, BoardLook look) => ColoredBox(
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
                  child: _Slide(key: ValueKey(_at), board: widget.board, area: slides[_at], look: look, camera: _camera),
                ),
        ),
        if (widget.close case final close?) ...[
          Positioned(top: MediaQuery.paddingOf(context).top + 2, left: 12, child: close),
          if (slides.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(context).bottom + 12,
              child: Text(
                '${_at + 1} of ${slides.length}',
                textAlign: TextAlign.center,
                style: t.small.copyWith(fontSize: 14, color: Colors.white70),
              ),
            ),
        ] else
          Positioned(
            right: 20,
            bottom: 16,
            child: Text(
              [
                '${slides.isEmpty ? 0 : _at + 1} / ${slides.length}',
                if (_near) 'Click for the whole slide' else if (slides.isNotEmpty) os.isMac ? 'Pinch to zoom' : 'Pinch or Ctrl + wheel to zoom',
                'Esc to end',
              ].join('   '),
              style: t.small.copyWith(color: Colors.white38),
            ),
          ),
      ],
    ),
  );
}

/// How one slide is looked at: whole, at a zoom of 1, or up close. What is
/// behind the slide never comes further into view than it does when whole.
class SlideCamera extends CanvasCamera {
  SlideCamera() : super(smallest: 1, biggest: 8);

  /// The window, and where the slide sits in it when it is whole.
  Size view = Size.zero;
  Rect slide = Rect.zero;

  /// Whether it is bigger than whole.
  bool get near => zoom > 1.01;

  @override
  void place(Offset pan, double zoom) =>
      super.place(Offset(_held(pan.dx, zoom, view.width, slide.left, slide.right), _held(pan.dy, zoom, view.height, slide.top, slide.bottom)), zoom);

  /// One way, across or down: in the middle while the slide fits, and else
  /// with its edges no further in than the margin they had.
  static double _held(double pan, double zoom, double view, double from, double to) {
    if (view == 0 || to <= from) return pan;
    final margin = math.min(from, view - to);
    if ((to - from) * zoom <= view - margin * 2) return view / 2 - (from + to) / 2 * zoom;
    return pan.clamp(view - margin - to * zoom, margin - from * zoom).toDouble();
  }
}

/// One part of the board, as big as fits the window.
class _Slide extends StatelessWidget {
  const _Slide({super.key, required this.board, required this.area, required this.look, required this.camera});
  final Board board;
  final Rect area;
  final BoardLook look;
  final SlideCamera camera;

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
        camera
          ..view = box.biggest
          ..slide = Rect.fromCenter(center: box.biggest.center(Offset.zero), width: w, height: h);
        final slide = Center(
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
        return CameraPlane(
          camera: camera,
          area: Offset.zero & box.biggest,
          children: [Positioned.fill(child: slide)],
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
