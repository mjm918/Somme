import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/canvas_camera.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import '../github/github_widgets.dart' show Busy;
import 'automations_model.dart';
import 'flow_edit.dart';

const _smallest = .3, _biggest = 2.0;

/// Where a way out sits on its card, at 100%, from the card's top left.
Offset _portAt(int ports, int index) => Offset(stepWidth * (index + 1) / (ports + 1), stepHeight);

/// The steps as cards with lines between them. Cards move, lines are
/// pulled from a card's dots, and the whole of it pans and zooms.
class FlowCanvas extends StatefulWidget {
  const FlowCanvas({super.key, required this.edit});
  final FlowEdit edit;

  @override
  State<FlowCanvas> createState() => FlowCanvasState();
}

class FlowCanvasState extends State<FlowCanvas> with SingleTickerProviderStateMixin {
  final _focus = FocusNode(debugLabel: 'flow canvas');
  final _box = GlobalKey();

  /// Where the flow is looked at. Panning and pinching move only it: the
  /// cards sit on a layer it moves, and are not built again.
  final _camera = CanvasCamera(smallest: _smallest, biggest: _biggest);
  late final _motion = CanvasMotion(_camera, this);
  Size _size = Size.zero;
  bool _fitSoon = true;

  /// A line being pulled out of a step, and where its loose end is.
  ({String from, String port, Offset at})? _pull;

  /// The pointer's last place while a card moves.
  Offset? _held;

  FlowEdit get edit => widget.edit;
  double get zoom => _camera.zoom;

  @override
  void initState() {
    super.initState();
    edit.fit.addListener(_fitAsked);
  }

  @override
  void didUpdateWidget(FlowCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.edit != edit) {
      oldWidget.edit.fit.removeListener(_fitAsked);
      edit.fit.addListener(_fitAsked);
      _fitSoon = true;
    }
  }

  @override
  void dispose() {
    edit.fit.removeListener(_fitAsked);
    _motion.dispose();
    _camera.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _fitAsked() => setState(() => _fitSoon = true);

  Offset toView(Offset at) => _camera.toView(at);
  Offset toFlow(Offset at) => _camera.toCanvas(at);

  /// Puts every step in view, no bigger than 100%. Flies there when
  /// [glide], or is there at once.
  void fit({bool glide = false}) {
    final nodes = edit.draft.nodes;
    if (_size.isEmpty) return;
    void go(Offset pan, double zoom) {
      if (glide) {
        _motion.flyTo(pan, zoom, _size);
      } else {
        _motion.stop();
        _camera
          ..pan = pan
          ..zoom = zoom;
      }
    }

    if (nodes.isEmpty) {
      go(Offset(_size.width / 2 - stepWidth / 2, 56), 1);
      return;
    }
    var bounds = stepAt(nodes.first as Map<String, dynamic>) & const Size(stepWidth, stepHeight);
    for (final node in nodes) {
      bounds = bounds.expandToInclude(stepAt(node as Map<String, dynamic>) & const Size(stepWidth, stepHeight));
    }
    const edge = 56.0;
    final room = Size(math.max(_size.width - edge * 2, 80), math.max(_size.height - edge * 2, 80));
    final zoom = math.min(1.0, math.min(room.width / bounds.width, room.height / bounds.height)).clamp(_smallest, _biggest).toDouble();
    final middle = Offset(_size.width / 2 - bounds.center.dx * zoom, _size.height / 2 - bounds.center.dy * zoom);
    // A short flow starts near the top, not in the middle.
    go(bounds.height * zoom < room.height ? Offset(middle.dx, edge - bounds.top * zoom) : middle, zoom);
  }

  void _scrolled(PointerSignalEvent event) {
    switch (event) {
      // A finger back on the trackpad stops the coast.
      case PointerScrollInertiaCancelEvent():
        _motion.stop();
      case PointerScrollEvent():
        final keys = HardwareKeyboard.instance;
        if (keys.isControlPressed || keys.isMetaPressed) {
          _motion.zoomBy(event.localPosition, math.exp(-event.scrollDelta.dy / 300));
        } else {
          _motion.wheelPan(event.scrollDelta);
        }
      case PointerScaleEvent():
        _motion.zoomBy(event.localPosition, event.scale);
      default:
        break;
    }
  }

  Offset _local(Offset global) {
    final box = _box.currentContext?.findRenderObject();
    return box is RenderBox ? box.globalToLocal(global) : global;
  }

  /// The step under a place of the view.
  String? _stepUnder(Offset view) {
    final at = toFlow(view);
    for (final node in edit.draft.nodes.reversed) {
      final rect = stepAt(node as Map<String, dynamic>) & const Size(stepWidth, stepHeight);
      if (rect.inflate(6).contains(at)) return node['id'] as String?;
    }
    return null;
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) {
      if (edit.picked is PickedNothing) return KeyEventResult.ignored;
      edit.removePicked();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_pull == null && edit.picked is PickedNothing) return KeyEventResult.ignored;
      setState(() => _pull = null);
      edit.pick(const PickedNothing());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        if (size != _size) {
          // The middle stays in the middle when the room changes.
          if (!_size.isEmpty && !_fitSoon) _camera.pan += Offset((size.width - _size.width) / 2, 0);
          _size = size;
        }
        if (_fitSoon && !size.isEmpty) {
          _fitSoon = false;
          fit();
        }
        return ListenableBuilder(
          listenable: edit,
          builder: (context, _) {
            final flow = edit.draft;
            final run = edit.shownRun;
            final lines = _lines(flow);
            final over = _pull == null ? null : _stepUnder(_pull!.at);
            final area = _area(flow);
            return Focus(
              focusNode: _focus,
              onKeyEvent: _key,
              child: Listener(
                // A click stops a coast or glide where it is.
                onPointerDown: (_) => _motion.stop(),
                onPointerSignal: _scrolled,
                onPointerPanZoomStart: _motion.pinchStart,
                onPointerPanZoomUpdate: _motion.pinchUpdate,
                onPointerPanZoomEnd: _motion.pinchEnd,
                child: ClipRect(
                  child: Stack(
                    key: _box,
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            _focus.requestFocus();
                            edit.pick(const PickedNothing());
                          },
                          onPanUpdate: (details) => _camera.place(_camera.pan + details.delta, _camera.zoom),
                          child: CustomPaint(
                            painter: _Ground(
                              camera: _camera,
                              dots: t.f3,
                              lines: lines,
                              line: t.t3,
                              picked: t.accent,
                              pull: _pull == null ? null : (_pullFrom(flow), _pull!.at),
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: CameraPlane(
                          camera: _camera,
                          area: area,
                          children: [
                            for (final line in lines) _chip(context, line, area.topLeft),
                            for (final node in flow.nodes)
                              _card(
                                context,
                                node as Map<String, dynamic>,
                                area.topLeft,
                                run?.step(node['id'] as String),
                                skippedRun: run != null,
                                target: over == node['id'],
                              ),
                            for (final node in flow.nodes) ..._ports(context, node as Map<String, dynamic>, area.topLeft),
                          ],
                        ),
                      ),
                      if (flow.nodes.isEmpty)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Center(child: Text('Press “Add a step” to begin.', style: t.small)),
                          ),
                        ),
                      Positioned(left: 12, top: 12, child: _AddStep(edit: edit)),
                      Positioned(right: 12, bottom: 12, child: _zoomBar(context)),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Where a pulled line starts, on the flow.
  Offset _pullFrom(FlowDoc flow) {
    final pull = _pull!;
    final node = flow.node(pull.from);
    if (node == null) return toFlow(pull.at);
    final ports = automations.ports(node['type'] as String?);
    final index = math.max(0, ports.indexOf(pull.port));
    return stepAt(node) + _portAt(ports.length, index);
  }

  /// The part of the flow the cards, dots and line marks sit in.
  Rect _area(FlowDoc flow) {
    Rect? box;
    for (final node in flow.nodes) {
      final card = stepAt(node as Map<String, dynamic>) & const Size(stepWidth, stepHeight);
      box = box == null ? card : box.expandToInclude(card);
    }
    return (box ?? Rect.zero).inflate(160);
  }

  /// Every line, with where it starts and ends on the flow.
  List<_Line> _lines(FlowDoc flow) {
    final found = <_Line>[];
    for (final (index, edge) in flow.edges.indexed) {
      if (edge is! Map) continue;
      final from = flow.node('${edge['from']}'), to = flow.node('${edge['to']}');
      if (from == null || to == null) continue;
      final ports = automations.ports(from['type'] as String?);
      final port = (edge['port'] as String?) ?? ports.first;
      final at = math.max(0, ports.indexOf(port));
      found.add(
        _Line(
          index: index,
          a: stepAt(from) + _portAt(ports.length, at),
          b: stepAt(to) + const Offset(stepWidth / 2, 0),
          port: ports.length > 1 ? port : null,
          picked: edit.picked == PickedLine(index),
        ),
      );
    }
    return found;
  }

  /// The mark in the middle of a line: its way out's name, and the way to
  /// pick the line.
  Widget _chip(BuildContext context, _Line line, Offset origin) {
    final t = context.tk;
    final mid = (line.a + line.b) / 2 - origin;
    final label = line.port;
    return Positioned(
      key: ValueKey('line-${line.index}'),
      left: mid.dx - 60,
      top: mid.dy - 12,
      width: 120,
      height: 24,
      child: Center(
        child: Pressable(
          radius: 6,
          label: line.picked ? 'Remove line' : 'Line',
          onTap: () {
            _focus.requestFocus();
            if (line.picked) {
              edit.removePicked();
            } else {
              edit.pick(PickedLine(line.index));
              edit.showTab(0);
            }
          },
          builder: (context, s) {
            final on = line.picked || s.hovered;
            final fill = Color.alphaBlend(on ? t.f3 : t.f1, t.pop.withValues(alpha: 1));
            if (label == null && !line.picked) {
              return AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.smooth,
                width: on ? 14 : 10,
                height: on ? 14 : 10,
                decoration: BoxDecoration(
                  color: fill,
                  shape: BoxShape.circle,
                  border: Border.all(color: on ? t.t2 : t.line2, width: 1),
                ),
              );
            }
            return AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              height: 18,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: line.picked ? t.accent : t.line2, width: line.picked ? 1 : .5),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label ?? 'line', style: t.caption.copyWith(fontSize: 10.5, height: 1.1, color: line.picked ? t.tx : t.t2)),
                  if (line.picked) ...[const SizedBox(width: 4), AppIcon(LucideIcons300.x, size: 10, color: t.t2)],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> node, Offset origin, StepRun? step, {required bool skippedRun, required bool target}) {
    final id = node['id'] as String;
    final at = stepAt(node) - origin;
    final picked = edit.picked == PickedStep(id);
    return Positioned(
      key: ValueKey('card-$id'),
      left: at.dx,
      top: at.dy,
      child: GestureDetector(
        onTap: () {
          _focus.requestFocus();
          edit.pick(PickedStep(id));
          // A click on a step shows its form, not the chat. A drag only moves it.
          if (edit.tab == 2) edit.showTab(0);
        },
        onPanStart: (details) {
          _focus.requestFocus();
          _held = details.globalPosition;
          edit.pick(PickedStep(id));
        },
        onPanUpdate: (details) {
          final held = _held;
          if (held == null) return;
          final moved = (details.globalPosition - held) / _camera.zoom;
          _held = details.globalPosition;
          final was = stepAt(node);
          node['at'] = [was.dx + moved.dx, was.dy + moved.dy];
          edit.touch();
        },
        onPanEnd: (_) {
          _held = null;
          // Whole numbers keep the saved flow short.
          final was = stepAt(node);
          node['at'] = [was.dx.roundToDouble(), was.dy.roundToDouble()];
          edit.changed();
        },
        child: StepCard(node: node, step: step, picked: picked, target: target, dim: skippedRun && step == null),
      ),
    );
  }

  /// The dots lines leave from and arrive at.
  List<Widget> _ports(BuildContext context, Map<String, dynamic> node, Offset origin) {
    final t = context.tk;
    final id = node['id'] as String;
    final ports = automations.ports(node['type'] as String?);
    const size = 12.0;
    Widget dot(Offset flowAt, {String? port}) {
      final at = flowAt - origin;
      final mark = Pressable(
        radius: size,
        label: port == null ? 'Lines come in here' : 'Drag to another step to join them',
        onTap: () {},
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          decoration: BoxDecoration(
            color: s.hovered && port != null ? t.accent : t.pop.withValues(alpha: 1),
            shape: BoxShape.circle,
            border: Border.all(color: s.hovered && port != null ? t.accent : t.t3, width: 1.2),
          ),
        ),
      );
      return Positioned(
        key: ValueKey('port-$id-${port ?? 'in'}'),
        left: at.dx - size / 2,
        top: at.dy - size / 2,
        width: size,
        height: size,
        child: port == null
            ? IgnorePointer(child: mark)
            : GestureDetector(
                onPanStart: (details) => setState(() => _pull = (from: id, port: port, at: _local(details.globalPosition))),
                onPanUpdate: (details) => setState(() => _pull = (from: id, port: port, at: _local(details.globalPosition))),
                onPanCancel: () => setState(() => _pull = null),
                onPanEnd: (_) {
                  final pull = _pull;
                  setState(() => _pull = null);
                  if (pull == null) return;
                  final to = _stepUnder(pull.at);
                  if (to != null) edit.connect(pull.from, pull.port, to);
                },
                child: MouseRegion(cursor: SystemMouseCursors.precise, child: mark),
              ),
      );
    }

    final at = stepAt(node);
    return [dot(at + const Offset(stepWidth / 2, 0)), for (final (index, port) in ports.indexed) dot(at + _portAt(ports.length, index), port: port)];
  }

  Widget _zoomBar(BuildContext context) {
    final t = context.tk;
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: t.pop,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: t.cardRim, width: .5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          WIconButton(icon: LucideIcons300.minus, label: 'Zoom out', size: 24, iconSize: 13, onTap: () => _motion.zoomBy(_size.center(Offset.zero), 1 / 1.2)),
          SizedBox(
            width: 40,
            child: ListenableBuilder(
              listenable: _camera,
              builder: (context, _) => Text(
                '${(_camera.zoom * 100).round()}%',
                textAlign: TextAlign.center,
                style: t.caption.copyWith(color: t.t2),
              ),
            ),
          ),
          WIconButton(icon: LucideIcons300.plus, label: 'Zoom in', size: 24, iconSize: 13, onTap: () => _motion.zoomBy(_size.center(Offset.zero), 1.2)),
          WIconButton(icon: LucideIcons300.maximize, label: 'Show every step', size: 24, iconSize: 13, onTap: () => fit(glide: true)),
        ],
      ),
    );
  }
}

class _Line {
  const _Line({required this.index, required this.a, required this.b, required this.port, required this.picked});
  final int index;
  final Offset a, b;

  /// The way out's name, when the step has more than one.
  final String? port;
  final bool picked;
}

/// The dotted ground and the lines between steps. It follows the camera
/// on its own: lines are kept on the flow and drawn in view points, so they
/// stay thin at any size.
class _Ground extends CustomPainter {
  _Ground({required this.camera, required this.dots, required this.lines, required this.line, required this.picked, this.pull}) : super(repaint: camera);
  final CanvasCamera camera;
  final Color dots, line, picked;
  final List<_Line> lines;

  /// A line being pulled: from a dot on the flow to the pointer in the view.
  final (Offset, Offset)? pull;

  static Path _wire(Offset a, Offset b, double zoom) {
    final bend = math.max((b.dy - a.dy).abs() / 2, 40 * zoom);
    return Path()
      ..moveTo(a.dx, a.dy)
      ..cubicTo(a.dx, a.dy + bend, b.dx, b.dy - bend, b.dx, b.dy);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final zoom = camera.zoom, pan = camera.pan;
    // Dots every 24 at 100%, thinned out when small, drawn in one go.
    var gap = 24 * zoom;
    while (gap < 14) {
      gap *= 2;
    }
    final start = Offset(pan.dx % gap, pan.dy % gap);
    final cols = ((size.width - start.dx) / gap).ceil().clamp(0, 4000), rows = ((size.height - start.dy) / gap).ceil().clamp(0, 4000);
    final points = Float32List(cols * rows * 2);
    var i = 0;
    for (var c = 0; c < cols; c++) {
      for (var r = 0; r < rows; r++) {
        points[i++] = start.dx + c * gap;
        points[i++] = start.dy + r * gap;
      }
    }
    canvas.drawRawPoints(
      ui.PointMode.points,
      points,
      Paint()
        ..color = dots
        ..strokeWidth = zoom.clamp(.6, 1.2) * 1.8
        ..strokeCap = StrokeCap.round,
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final one in lines) {
      stroke
        ..color = one.picked ? picked : line
        ..strokeWidth = (one.picked ? 2 : 1.5) * zoom.clamp(.7, 1.3);
      canvas.drawPath(_wire(camera.toView(one.a), camera.toView(one.b), zoom), stroke);
    }
    final pull = this.pull;
    if (pull != null) {
      stroke
        ..color = picked
        ..strokeWidth = 2 * zoom.clamp(.7, 1.3);
      canvas.drawPath(_wire(camera.toView(pull.$1), pull.$2, zoom), stroke);
    }
  }

  @override
  bool shouldRepaint(_Ground old) => true;
}

/// One step's card.
class StepCard extends StatelessWidget {
  const StepCard({super.key, required this.node, this.step, this.picked = false, this.target = false, this.dim = false});
  final Map<String, dynamic> node;

  /// What it did in the run shown.
  final StepRun? step;
  final bool picked;

  /// A line being pulled is over it.
  final bool target;

  /// A run is shown and this step was not part of it.
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final type = node['type'] as String?;
    final kind = automations.kind(type);
    final ports = automations.ports(type);
    final line = stepLine(node);
    final status = step?.status;
    final (Color rim, Widget? badge) = switch (status) {
      'running' => (t.accent, const Busy(size: 12)),
      'done' => (t.ok.withValues(alpha: .7), AppIcon(LucideIcons300.circleCheck, size: 14, color: t.ok)),
      'failed' => (t.bad, AppIcon(LucideIcons300.circleX, size: 14, color: t.bad)),
      'skipped' => (t.cardRim, AppIcon(LucideIcons300.circleMinus, size: 14, color: t.t3)),
      _ => (picked || target ? t.accent : t.cardRim, null),
    };
    final started = step?.started, ended = step?.ended;
    final time = started != null && ended != null ? took(ended - started) : null;
    final unread = node['ai_wrote'] == true && (kind?.acts ?? false);
    final strong = picked || target || status == 'running' || status == 'failed';
    return AnimatedOpacity(
      duration: Motion.fast,
      curve: Motion.smooth,
      opacity: dim || status == 'skipped' ? .55 : 1,
      child: AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        width: stepWidth,
        height: stepHeight,
        decoration: BoxDecoration(
          color: t.pop.withValues(alpha: 1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: picked && status != null ? t.accent : rim, width: strong ? 1.5 : .5),
          boxShadow: [BoxShadow(color: Color(t.dark ? 0x40000000 : 0x1A000000), blurRadius: picked ? 22 : 14, offset: Offset(0, picked ? 8 : 5))],
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 11, 11, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      AppIcon(kindIcon(type), size: 14, color: t.t2),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          stepTitle(node),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.body.copyWith(fontWeight: FontWeight.w600, height: 1.2),
                        ),
                      ),
                      if (time != null) ...[const SizedBox(width: 6), Text(time, style: t.caption.copyWith(height: 1.2))],
                      // An AI set it up and no one has read it yet.
                      if (unread) ...[const SizedBox(width: 6), AppIcon(LucideIcons300.sparkles, size: 12, color: t.warn)],
                      if (badge != null) ...[const SizedBox(width: 6), badge],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    line.isEmpty ? 'Not set up yet' : line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.small.copyWith(height: 1.25, color: line.isEmpty ? t.t3 : t.t2, fontStyle: line.isEmpty ? FontStyle.italic : FontStyle.normal),
                  ),
                ],
              ),
            ),
            // Each way out's name sits over its dot.
            if (ports.length > 1)
              for (final (index, port) in ports.indexed)
                Positioned(
                  left: _portAt(ports.length, index).dx - 44,
                  width: 88,
                  bottom: 9,
                  child: Text(
                    port,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: t.caption.copyWith(fontSize: 10.5, height: 1.1, color: step?.port == port ? t.tx : t.t3),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// The button at the canvas's top left that adds a step of a picked kind.
class _AddStep extends StatelessWidget {
  const _AddStep({required this.edit});
  final FlowEdit edit;

  /// The kinds, in the groups the menu shows them in.
  static const _groups = [
    ['command', 'local', 'copy'],
    ['if', 'wait', 'ask', 'notify'],
    ['http', 'tls', 'dns'],
    ['decide', 'write', 'agent'],
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.pop,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: t.cardRim, width: .5),
        boxShadow: [BoxShadow(color: Color(t.dark ? 0x33000000 : 0x14000000), blurRadius: 14, offset: const Offset(0, 5))],
      ),
      child: Builder(
        builder: (context) => WButton(
          label: 'Add a step',
          icon: LucideIcons300.plus,
          height: 28,
          radius: 9,
          onTap: () {
            // AI kinds follow the settings, which may have changed since.
            automations.readKinds();
            final items = <MenuEntry>[];
            for (final group in _groups) {
              final kinds = group.map(automations.kind).nonNulls.where((kind) => kind.offered).toList();
              if (kinds.isEmpty) continue;
              if (items.isNotEmpty) items.add(MenuEntry.divider);
              for (final kind in kinds) {
                items.add(MenuEntry(kind.name, icon: kindIcon(kind.kind), onTap: () => edit.addStep(kind.kind)));
              }
            }
            showPopMenuBelow(context, width: 216, items: items);
          },
        ),
      ),
    );
  }
}
