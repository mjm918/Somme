import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show barLayout, fullScreen, sideList;
import '../../theme/dress.dart';
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/stickers.dart';
import 'looks.dart';

/// The look's stickers, over the window. Clicks go through them to what is
/// under them. Only while the look panel is open can they be taken: dragged,
/// made bigger by the corner, or removed. They then share the room beside
/// that panel, so none sits on its buttons.
class StickerLayer extends StatefulWidget {
  const StickerLayer({super.key});

  @override
  State<StickerLayer> createState() => _StickerLayerState();
}

class _StickerLayerState extends State<StickerLayer> with InFront {
  /// The sticker under the pointer, by its place in the list.
  int? _over;

  /// The one being moved or resized, as it is now. The look takes it when
  /// the pointer lets go.
  ({int index, StickerSpot spot})? _held;

  /// Where the pointer went from the start, and the box it started with.
  Offset _gone = Offset.zero;
  Rect _was = Rect.zero;

  void _start(int index, StickerSpot spot, Size window) => setState(() {
    _gone = Offset.zero;
    _was = spot.box(window);
    _held = (index: index, spot: spot);
  });

  void _move(Offset by, Size window) {
    final held = _held;
    if (held == null) return;
    _gone += by;
    final at = _was.topLeft + _gone;
    double part(double from, double room) => room <= 0 ? 0 : (from / room * 100).clamp(0.0, 100.0);
    setState(() => _held = (index: held.index, spot: held.spot.at(x: part(at.dx, window.width - _was.width), y: part(at.dy, window.height - _was.height))));
  }

  void _resize(Offset by, Size window) {
    final held = _held;
    if (held == null) return;
    _gone += by;
    final scale = StickerSpot.scale(window);
    final size = ((_was.width + math.max(_gone.dx, _gone.dy)) / scale).clamp(24.0, 400.0).roundToDouble(), side = size * scale;
    // Its top left corner stays where it is.
    double part(double from, double room) => room <= 0 ? 0 : (from / room * 100).clamp(0.0, 100.0);
    setState(
      () => _held = (index: held.index, spot: held.spot.at(size: size, x: part(_was.left, window.width - side), y: part(_was.top, window.height - side))),
    );
  }

  void _drop() {
    final held = _held;
    if (held == null) return;
    setState(() => _held = null);
    changeStickers((all) => all[held.index] = held.spot);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final moves = stickersMove(context, inFront);
    return ListenableBuilder(
      listenable: Listenable.merge([core.settings, lookChatOpen, sideList, fullScreen, core.work]),
      builder: (context, _) {
        // Read from the look itself. The theme fades from one look to the
        // next, and a sticker just put down would jump back while it does.
        final stickers = core.settings.theme(WidgetsBinding.instance.platformDispatcher.platformBrightness).dress.stickers;
        if (stickers.every((spot) => spot.behind)) return const SizedBox.shrink();
        final open = lookChatOpen.value;
        return IgnorePointer(
          ignoring: !open,
          child: Padding(
            padding: EdgeInsets.only(right: open ? _taken(t.dress) : 0),
            child: LayoutBuilder(
              builder: (context, box) {
                final window = box.biggest;
                return Stack(
                  children: [
                    for (final (index, saved) in stickers.indexed)
                      if (!saved.behind) _sticker(t, index, _held?.index == index ? _held!.spot : saved, window, open: open, moves: moves),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  /// What the look panel, and all that is right of it, takes of the window.
  double _taken(Dress dress) => lookChatWidth + 14 + barLayout(fullScreen.value, dress).right + (dress.sidebar.place == Place.right ? dress.sidebar.thick : 0);

  Widget _sticker(Tokens t, int index, StickerSpot spot, Size window, {required bool open, required bool moves}) {
    final held = _held?.index == index, marked = open && (held || (_held == null && _over == index));
    final view = StickerView(spot, moves: moves && !held, beat: index);
    // The handles sit half outside the sticker, so its box takes them in.
    const room = 11.0;
    return Positioned.fromRect(
      key: ValueKey('sticker $index'),
      rect: spot.box(window).inflate(room),
      child: MouseRegion(
        opaque: false,
        onEnter: (_) => setState(() => _over = index),
        onExit: (_) => setState(() => _over = _over == index ? null : _over),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              left: room,
              top: room,
              right: room,
              bottom: room,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => _start(index, spot, window),
                onPanUpdate: (e) => _move(e.delta, window),
                onPanEnd: (_) => _drop(),
                onPanCancel: () => setState(() => _held = null),
                child: MouseRegion(
                  cursor: held ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: rounded(8),
                      border: marked ? Border.all(color: t.accent, width: 1.5) : null,
                    ),
                    child: view,
                  ),
                ),
              ),
            ),
            if (marked) ...[
              Positioned(
                left: 0,
                top: 0,
                child: _Handle(
                  label: 'Remove sticker',
                  cursor: SystemMouseCursors.click,
                  onTap: () {
                    setState(() => _over = null);
                    changeStickers((all) => all.removeAt(index));
                  },
                  child: AppIcon(LucideIcons300.x, size: 11, tint: false, color: t.onAccent),
                ),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  onPanStart: (_) => _start(index, spot, window),
                  onPanUpdate: (e) => _resize(e.delta, window),
                  onPanEnd: (_) => _drop(),
                  onPanCancel: () => setState(() => _held = null),
                  child: _Handle(
                    label: 'Drag to make it bigger',
                    cursor: SystemMouseCursors.resizeUpLeftDownRight,
                    child: AppIcon(LucideIcons300.maximize2, size: 10, tint: false, color: t.onAccent),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A round handle on a sticker's corner.
class _Handle extends StatelessWidget {
  const _Handle({required this.label, required this.cursor, required this.child, this.onTap});
  final String label;
  final MouseCursor cursor;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: MouseRegion(
      cursor: cursor,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: context.tk.accent,
            shape: BoxShape.circle,
            border: Border.all(color: context.tk.onAccent, width: 1.5),
          ),
          child: child,
        ),
      ),
    ),
  );
}
