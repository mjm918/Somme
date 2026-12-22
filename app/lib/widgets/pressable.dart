import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/tokens.dart';

/// What a control looks like right now.
class PressState {
  const PressState({this.hovered = false, this.pressed = false, this.focused = false});
  final bool hovered, pressed, focused;
}

/// The base of every clickable thing: hover, press, keyboard focus, a focus
/// ring and a small press scale.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.builder, this.onTap, this.pressScale = 1, this.radius = 7, this.label, this.selected});

  final Widget Function(BuildContext context, PressState state) builder;
  final VoidCallback? onTap;
  final double pressScale;
  final double radius;
  final String? label;
  final bool? selected;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _hover = false, _down = false, _focus = false;
  final _node = FocusNode(debugLabel: 'Pressable');
  late final _press = _Press(_node, () => widget.onTap?.call());

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final enabled = widget.onTap != null;
    final state = PressState(hovered: _hover && enabled, pressed: _down && enabled, focused: _focus);
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      selected: widget.selected,
      child: FocusableActionDetector(
        focusNode: _node,
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        shortcuts: const {SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.space): ActivateIntent()},
        actions: {ActivateIntent: _press},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => setState(() => _down = true) : null,
          onTapUp: enabled ? (_) => setState(() => _down = false) : null,
          onTapCancel: enabled ? () => setState(() => _down = false) : null,
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: state.pressed ? widget.pressScale : 1,
            duration: Motion.of(120),
            curve: Motion.smooth,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(widget.radius + 1),
                border: _focus ? Border.all(color: t.ring, width: 3, strokeAlign: BorderSide.strokeAlignOutside) : null,
              ),
              child: widget.builder(context, state),
            ),
          ),
        ),
      ),
    );
  }
}

/// Enter and Space press a control only while it has the keyboard itself. In
/// a text box inside it, like a tab's name being typed, they belong to the
/// box: Enter is done there, and Space is a space.
class _Press extends Action<ActivateIntent> {
  _Press(this.node, this.press);
  final FocusNode node;
  final VoidCallback press;

  @override
  bool isEnabled(ActivateIntent intent) => node.hasPrimaryFocus;

  @override
  void invoke(ActivateIntent intent) => press();
}
