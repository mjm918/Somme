import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';

/// Where an endless canvas is looked at: [pan] is where the canvas's own
/// 0,0 sits in the view, [zoom] how big the canvas is drawn.
///
/// Moving it tells only what listens to it: the layer the canvas's things
/// sit on, and what is drawn in view points over it. The things themselves
/// are not built, laid out or drawn again, which keeps panning and pinching
/// at the screen's full frame rate however much is on the canvas.
class CanvasCamera extends ChangeNotifier {
  CanvasCamera({required this.smallest, required this.biggest, this.pan = Offset.zero, this.zoom = 1});

  /// How small and how big the canvas may be drawn.
  final double smallest, biggest;

  Offset pan;
  double zoom;

  Offset toView(Offset at) => at * zoom + pan;
  Offset toCanvas(Offset at) => (at - pan) / zoom;
  Rect rectToView(Rect r) => Rect.fromPoints(toView(r.topLeft), toView(r.bottomRight));

  /// The part of the canvas a view of [size] shows.
  Rect seen(Size size) => Rect.fromPoints(toCanvas(Offset.zero), toCanvas(size.bottomRight(Offset.zero)));

  void place(Offset pan, double zoom) {
    if (pan == this.pan && zoom == this.zoom) return;
    this.pan = pan;
    this.zoom = zoom;
    notifyListeners();
  }

  /// [zoom] with the canvas point under [focal] staying under it.
  void zoomAt(Offset focal, double zoom, {bool clamp = true}) {
    final z = clamp ? zoom.clamp(smallest, biggest).toDouble() : zoom;
    place(focal - (focal - pan) * (z / this.zoom), z);
  }

  /// Tells the listeners after [pan] or [zoom] were set by hand.
  void moved() => notifyListeners();
}

/// How a canvas moves under hands, as a Mac's own views do:
///
/// - two fingers and pinches follow the fingers exactly;
/// - a flick coasts on and slows to a stop;
/// - a pinch past the smallest or biggest size gives a little, then springs
///   back;
/// - a mouse wheel, the zoom keys and buttons glide instead of jumping;
/// - going to a place (fit, show this) flies there.
///
/// A touch on the trackpad or a click stops whatever is moving.
class CanvasMotion {
  CanvasMotion(this.camera, TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick);
  }

  final CanvasCamera camera;
  late final Ticker _ticker;
  Duration _last = Duration.zero;

  /// How fast a coast slows: its speed falls by e every 1/[_friction]
  /// seconds. Close to a Mac's own scrolling.
  static const _friction = 2.4;

  /// How quickly glides close in: the gap falls by e every this many seconds.
  static const _glide = .07;

  // A coast, in view points per second.
  Offset _speed = Offset.zero;

  // A glide of the zoom to [_zoomTo] about [_focal], and of the pan by what
  // is [_panLeft].
  double? _zoomTo;
  Offset _focal = Offset.zero;
  Offset _panLeft = Offset.zero;

  // A flight to a place: the canvas point in the middle of the view, and
  // the zoom, from and to.
  ({Offset from, Offset to, double zoomFrom, double zoomTo, Size view, Duration start, Duration length})? _fly;

  // Two fingers on the trackpad.
  double _pinchFrom = 1;
  bool _pinched = false;
  Offset _pinchAt = Offset.zero;
  VelocityTracker _tracker = VelocityTracker.withKind(PointerDeviceKind.trackpad);

  bool get moving => _ticker.isActive;

  void dispose() => _ticker.dispose();

  /// Stops a coast, glide or flight where it is.
  void stop() {
    _speed = Offset.zero;
    _panLeft = Offset.zero;
    _zoomTo = null;
    _fly = null;
    if (_ticker.isActive) _ticker.stop();
  }

  // ---------------------------------------------------------------- fingers

  void pinchStart(PointerPanZoomStartEvent e) => _start(e.localPosition, PointerDeviceKind.trackpad);

  void pinchUpdate(PointerPanZoomUpdateEvent e) {
    _pinchAt = e.localPosition;
    _follow(e.scale, e.localPanDelta, e.timeStamp, e.pan);
  }

  void pinchEnd(PointerPanZoomEndEvent e) => _end();

  /// Fingers on the glass itself: [at] is the middle of them. Call it again
  /// when one more comes or one goes.
  void touchStart(Offset at) => _start(at, PointerDeviceKind.touch);

  /// They moved [by] since the last time, and are [scale] times as far apart
  /// as when they came.
  void touchMove(Offset at, Offset by, double scale, Duration time) {
    // The zoom is about where they were: what is under them moves with them.
    _pinchAt = at - by;
    _follow(scale, by, time, at);
    _pinchAt = at;
  }

  void touchEnd() => _end();

  void _start(Offset at, PointerDeviceKind kind) {
    stop();
    _pinchFrom = camera.zoom;
    _pinched = false;
    _pinchAt = at;
    _tracker = VelocityTracker.withKind(kind);
  }

  void _follow(double scale, Offset by, Duration time, Offset way) {
    if ((scale - 1).abs() > .01) _pinched = true;
    _tracker.addPosition(time, way);
    final z = _soft(_pinchFrom * scale);
    final pan = _pinchAt - (_pinchAt - camera.pan) * (z / camera.zoom) + by;
    camera.place(pan, z);
  }

  void _end() {
    final z = camera.zoom.clamp(camera.smallest, camera.biggest).toDouble();
    if (z != camera.zoom) {
      // Past the end: back to it.
      _zoomTo = z;
      _focal = _pinchAt;
      _run();
      return;
    }
    if (_pinched) return;
    final speed = _tracker.getVelocity().pixelsPerSecond;
    if (speed.distance < 60) return;
    _speed = speed.distance > 8000 ? speed / speed.distance * 8000 : speed;
    _run();
  }

  /// A zoom past the ends gives less and less: at most about a fifth more.
  double _soft(double zoom) {
    double give(double over) => .18 * (1 - math.exp(-over / .18));
    if (zoom > camera.biggest) return camera.biggest * math.exp(give(math.log(zoom / camera.biggest)));
    if (zoom < camera.smallest) return camera.smallest / math.exp(give(math.log(camera.smallest / zoom)));
    return zoom;
  }

  // ---------------------------------------------------------------- wheels, keys, buttons

  /// A mouse wheel's step, glided. The canvas moves against [delta], as a
  /// page under a wheel does.
  void wheelPan(Offset delta) {
    _speed = Offset.zero;
    _fly = null;
    _panLeft -= delta;
    _run();
  }

  /// Zooms by [factor] about [focal], glided. Steps that come quickly add up.
  void zoomBy(Offset focal, double factor) => zoomTo(focal, (_zoomTo ?? camera.zoom) * factor);

  void zoomTo(Offset focal, double zoom) {
    _speed = Offset.zero;
    _fly = null;
    _zoomTo = zoom.clamp(camera.smallest, camera.biggest).toDouble();
    _focal = focal;
    if (Motion.reduce) {
      camera.zoomAt(focal, _zoomTo!);
      _zoomTo = null;
      return;
    }
    _run();
  }

  /// Flies to [pan] and [zoom], for a view of [view]. Straight there with
  /// less motion asked for.
  void flyTo(Offset pan, double zoom, Size view) {
    stop();
    if (Motion.reduce || view.isEmpty) {
      camera.place(pan, zoom);
      return;
    }
    final middle = view.center(Offset.zero);
    _fly = (
      from: camera.toCanvas(middle),
      to: (middle - pan) / zoom,
      zoomFrom: camera.zoom,
      zoomTo: zoom,
      view: view,
      start: Duration.zero,
      length: Motion.of(420),
    );
    _run();
  }

  // ---------------------------------------------------------------- frames

  void _run() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration now) {
    // The first frame moves as much as one frame at 120 a second would.
    final dt = now == Duration.zero ? 1 / 120 : ((now - _last).inMicroseconds / 1e6).clamp(0.0, .05);
    _last = now;
    var pan = camera.pan, zoom = camera.zoom;
    var busy = false;

    if (_fly case final fly?) {
      final t = fly.length == Duration.zero ? 1.0 : (now - fly.start).inMicroseconds / fly.length.inMicroseconds;
      final e = Motion.smooth.transform(t.clamp(0.0, 1.0));
      zoom = math.exp(_mix(math.log(fly.zoomFrom), math.log(fly.zoomTo), e));
      final at = Offset.lerp(fly.from, fly.to, e)!;
      pan = fly.view.center(Offset.zero) - at * zoom;
      if (t >= 1) {
        _fly = null;
      } else {
        busy = true;
      }
    }

    if (_zoomTo case final target?) {
      final from = math.log(zoom), to = math.log(target);
      var next = to + (from - to) * math.exp(-dt / _glide);
      if ((next - to).abs() < .0004) {
        next = to;
        _zoomTo = null;
      } else {
        busy = true;
      }
      final z = math.exp(next);
      pan = _focal - (_focal - pan) * (z / zoom);
      zoom = z;
    }

    if (_panLeft != Offset.zero) {
      var step = _panLeft * (1 - math.exp(-dt / _glide));
      if (_panLeft.distance < .3) step = _panLeft;
      pan += step;
      _panLeft -= step;
      if (_panLeft != Offset.zero) busy = true;
    }

    if (_speed != Offset.zero) {
      pan += _speed * dt;
      _speed *= math.exp(-dt * _friction);
      if (_speed.distance < 12) {
        _speed = Offset.zero;
      } else {
        busy = true;
      }
    }

    camera.place(pan, zoom);
    if (!busy) _ticker.stop();
  }

  static double _mix(double a, double b, double t) => a + (b - a) * t;
}

/// The canvas's things, laid out once in canvas points and moved as one
/// picture.
///
/// [area] is the part of the canvas they sit in, and each child is
/// Positioned from its top left. A pan only changes the layer's matrix:
/// nothing inside is built, laid out or drawn again.
///
/// Text is drawn again at each new size, which is costly. So while the zoom
/// moves, a picture of what is in view is taken once and scaled, as
/// Freeform and Figma do, and the things are drawn sharp at the new size a
/// moment after the zoom stops. A new picture is taken only after twice the
/// zoom, or when the view goes past the picture's edge. Clicks still reach
/// the things themselves, which stay at their exact places.
class CameraPlane extends StatefulWidget {
  const CameraPlane({super.key, required this.camera, required this.area, required this.children});
  final CanvasCamera camera;
  final Rect area;
  final List<Widget> children;

  @override
  State<CameraPlane> createState() => _CameraPlaneState();
}

class _CameraPlaneState extends State<CameraPlane> {
  final _boundary = GlobalKey();

  /// The picture shown while the zoom moves: of [_shotRect], from the
  /// area's top left in canvas points, drawn at [_shotZoom].
  ui.Image? _shot;
  Rect _shotRect = Rect.zero;
  double _shotZoom = 1;

  late double _lastZoom;
  Timer? _sharpen;

  @override
  void initState() {
    super.initState();
    _lastZoom = widget.camera.zoom;
    widget.camera.addListener(_moved);
  }

  @override
  void didUpdateWidget(CameraPlane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.camera != widget.camera) {
      oldWidget.camera.removeListener(_moved);
      widget.camera.addListener(_moved);
      _lastZoom = widget.camera.zoom;
    }
  }

  @override
  void dispose() {
    widget.camera.removeListener(_moved);
    _sharpen?.cancel();
    _shot?.dispose();
    super.dispose();
  }

  void _moved() {
    final camera = widget.camera, zoom = camera.zoom, was = _lastZoom;
    _lastZoom = zoom;
    if (zoom == was && _shot == null) return;
    if (zoom != was) {
      _sharpen?.cancel();
      _sharpen = Timer(const Duration(milliseconds: 150), _sharp);
    }
    final size = context.size;
    if (size == null || size.isEmpty) return;
    final seen = camera.seen(size).shift(-widget.area.topLeft);
    if (_shot != null && zoom / _shotZoom <= 2 && _shotRect.contains(seen.topLeft) && _shotRect.contains(seen.bottomRight)) return;
    // The first picture is drawn at the size the things were last drawn
    // at, so it needs no text drawn anew. Zooming out, it takes in twice
    // the view, for room to come into sight.
    final at = _shot == null ? was : zoom;
    final out = zoom < was;
    final rect = seen.inflate(math.max(seen.width, seen.height) * (out ? .5 : .12));
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final ratio = math.min(at * dpr, 8192 / math.max(rect.width, rect.height));
    final boundary = _boundary.currentContext?.findRenderObject();
    if (boundary is! _RenderShots) return;
    final image = boundary.shot(rect, ratio);
    if (image == null) return;
    setState(() {
      _shot?.dispose();
      _shot = image;
      _shotRect = rect;
      _shotZoom = ratio / dpr;
    });
  }

  void _sharp() {
    if (!mounted || _shot == null) return;
    setState(() {
      _shot?.dispose();
      _shot = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final camera = widget.camera, area = widget.area;
    return OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: 0,
      minHeight: 0,
      maxWidth: double.infinity,
      maxHeight: double.infinity,
      child: ListenableBuilder(
        listenable: camera,
        builder: (context, child) {
          final zoom = camera.zoom, shot = _shot;
          Matrix4 place(Offset topLeft) {
            final at = camera.toView(topLeft);
            return Matrix4.translationValues(at.dx, at.dy, 0)..scaleByDouble(zoom, zoom, 1, 1);
          }

          return Stack(
            clipBehavior: Clip.none,
            children: [
              // Not drawn while the picture shows, but still where clicks go.
              Opacity(
                opacity: shot == null ? 1 : 0,
                child: Transform(transform: place(area.topLeft), child: child),
              ),
              if (shot != null)
                IgnorePointer(
                  child: Transform(
                    transform: place(area.topLeft + _shotRect.topLeft),
                    child: SizedBox(
                      width: _shotRect.width,
                      height: _shotRect.height,
                      child: RawImage(image: shot, fit: BoxFit.fill, filterQuality: FilterQuality.low),
                    ),
                  ),
                ),
            ],
          );
        },
        child: _Shots(
          key: _boundary,
          child: SizedBox(
            width: area.width,
            height: area.height,
            child: Stack(clipBehavior: Clip.none, children: widget.children),
          ),
        ),
      ),
    );
  }
}

/// A repaint boundary that can give a picture of a part of itself.
class _Shots extends SingleChildRenderObjectWidget {
  const _Shots({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderShots();
}

class _RenderShots extends RenderRepaintBoundary {
  /// A picture of [rect], from this box's top left, [ratio] pixels to a point.
  ui.Image? shot(Rect rect, double ratio) {
    final layer = this.layer;
    if (layer is! OffsetLayer || !attached) return null;
    return layer.toImageSync(rect, pixelRatio: ratio);
  }
}
