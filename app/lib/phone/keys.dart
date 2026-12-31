import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import 'icons.dart';
import 'look.dart';

/// The keys a phone's keyboard lacks.
enum TermKey {
  escape('esc', 'Escape', name_: 'escape'),
  tab('tab', 'Tab: take the suggestion', name_: 'tab'),
  shiftTab('⇧tab', 'Shift Tab', name_: 'tab'),
  ctrl('ctrl', 'Control, for the next letter'),
  stop('stop', 'Stop what runs: Control C', name_: 'c'),
  pipe('|', 'Pipe', text: '|'),
  slash('/', 'Slash', text: '/'),
  one('1', 'One', text: '1'),
  two('2', 'Two', text: '2'),
  three('3', 'Three', text: '3'),
  arrows('', 'Arrow keys: slide on it, or tap for all four'),
  up('↑', 'Up', name_: 'up'),
  down('↓', 'Down', name_: 'down'),
  left('←', 'Left', name_: 'left'),
  right('→', 'Right', name_: 'right'),
  keyboard('', 'Hide the keyboard');

  const TermKey(this.face, this.says, {this.name_, this.text});

  /// What is on it, and what a screen reader says.
  final String face, says;

  /// Its name in the core.
  final String? name_;

  /// What it types, when it is a letter.
  final String? text;

  /// While the phone's keyboard is up.
  static const typing = [escape, tab, ctrl, arrows, pipe, slash, keyboard];

  /// While a program runs and the keyboard is down: enough to answer it.
  static const answering = [one, two, three, escape, shiftTab, stop, arrows];
}

/// A row of keys over the box.
class KeyRow extends StatefulWidget {
  const KeyRow(this.keys, {super.key, required this.onKey, this.held});
  final List<TermKey> keys;
  final ValueChanged<TermKey> onKey;

  /// A key that is held down until the next letter.
  final TermKey? held;

  @override
  State<KeyRow> createState() => _KeyRowState();
}

class _KeyRowState extends State<KeyRow> {
  /// The four arrows show in place of the row.
  bool _four = false;

  static const _arrows = [TermKey.left, TermKey.up, TermKey.down, TermKey.right];

  void _press(TermKey key) {
    HapticFeedback.selectionClick();
    widget.onKey(key);
  }

  @override
  Widget build(BuildContext context) {
    final keys = _four ? _arrows : widget.keys;
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          for (final (i, key) in keys.indexed) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: key == TermKey.arrows
                  ? _Pad(onArrow: _press, onTap: () => setState(() => _four = true))
                  : _Key(key, held: widget.held == key, onTap: () => _press(key)),
            ),
          ],
          if (_four) ...[
            const SizedBox(width: 6),
            Expanded(
              child: Tap(
                label: 'Back to the other keys',
                onTap: () => setState(() => _four = false),
                child: const _Cap(child: _Sign(PhIcon.x)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Sign extends StatelessWidget {
  const _Sign(this.icon);
  final PhIcon icon;

  @override
  Widget build(BuildContext context) => Ph(icon, size: 20, color: Look.of(context).tx);
}

class _Cap extends StatelessWidget {
  const _Cap({required this.child, this.on = false});
  final Widget child;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Container(
      height: 44,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: on ? l.main : l.key,
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(14)),
      ),
      child: child,
    );
  }
}

class _Key extends StatelessWidget {
  const _Key(this.face, {required this.held, required this.onTap});
  final TermKey face;
  final bool held;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Tap(
      label: face.says,
      selected: held ? true : null,
      onTap: onTap,
      scale: .93,
      child: _Cap(
        on: held,
        child: face == TermKey.keyboard
            ? const _Sign(PhIcon.keyboard)
            : ExcludeSemantics(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    face.face,
                    maxLines: 1,
                    textScaler: TextScaler.noScaling,
                    style: mono(15, held ? l.onMain : l.tx, weight: FontWeight.w500, line: 20),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Arrow keys under one finger: each step it slides is one press.
class _Pad extends StatefulWidget {
  const _Pad({required this.onArrow, required this.onTap});
  final ValueChanged<TermKey> onArrow;
  final VoidCallback onTap;

  @override
  State<_Pad> createState() => _PadState();
}

class _PadState extends State<_Pad> {
  static const _step = 13.0;
  Offset _gone = Offset.zero;
  bool _on = false;

  void _slide(DragUpdateDetails drag) {
    _gone += drag.delta;
    // One way at a time: the one the finger goes most.
    while (_gone.distance >= _step && (_gone.dx.abs() >= _step || _gone.dy.abs() >= _step)) {
      final across = _gone.dx.abs() > _gone.dy.abs();
      if (across) {
        widget.onArrow(_gone.dx < 0 ? TermKey.left : TermKey.right);
        _gone = Offset(_gone.dx - _step * _gone.dx.sign, 0);
      } else {
        widget.onArrow(_gone.dy < 0 ? TermKey.up : TermKey.down);
        _gone = Offset(0, _gone.dy - _step * _gone.dy.sign);
      }
    }
  }

  void _end() => setState(() {
    _on = false;
    _gone = Offset.zero;
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: TermKey.arrows.says,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onPanStart: (_) => setState(() => _on = true),
      onPanUpdate: _slide,
      onPanEnd: (_) => _end(),
      onPanCancel: _end,
      child: _Cap(
        on: _on,
        child: Ph(PhIcon.arrowsOutCardinal, size: 20, color: _on ? Look.of(context).onMain : Look.of(context).tx),
      ),
    ),
  );
}
