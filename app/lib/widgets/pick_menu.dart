import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/tokens.dart';
import 'app_icon.dart';
import 'menu.dart';
import 'pressable.dart';
import 'surfaces.dart';

/// One thing to pick. [shown] is what the button says once it is picked,
/// when that is more than the row's own text.
class Pick<T> {
  const Pick(this.value, this.label, {this.shown});
  final T value;
  final String label;
  final String? shown;
}

/// Picks under one heading. An empty [title] has no heading.
class PickGroup<T> {
  const PickGroup(this.title, this.items);
  final String title;
  final List<Pick<T>> items;
}

/// Opens a list to pick from under the widget of [context], with a box to
/// find a row by typing. Gives the pick, or null when closed.
Future<Pick<T>?> showPickMenu<T>(BuildContext context, {required List<PickGroup<T>> groups, T? value, String hint = 'Find', double? width}) {
  final rect = popupAnchorOf(context);
  return Navigator.of(
    context,
    rootNavigator: true,
  ).push(_PickRoute<T>(anchor: rect, groups: groups, value: value, hint: hint, width: width ?? rect.width.clamp(220, 420)));
}

/// A pop-up button for a long list: shows the pick made, opens a list that
/// can be searched.
class WPick<T> extends StatelessWidget {
  const WPick({
    super.key,
    required this.value,
    required this.groups,
    required this.onChanged,
    this.height = 28,
    this.hint = 'None',
    this.find = 'Find',
    this.enabled = true,
    this.bare = false,
  });

  final T? value;
  final List<PickGroup<T>> groups;
  final ValueChanged<T> onChanged;
  final double height;

  /// Shown when nothing is picked.
  final String hint;

  /// Shown in the empty search box.
  final String find;
  final bool enabled;

  /// Small and without a box, to sit under a chat's input. As wide as its words.
  final bool bare;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Pick<T>? picked;
    for (final group in groups) {
      for (final item in group.items) {
        if (item.value == value) picked ??= item;
      }
    }
    return Builder(
      builder: (context) => Pressable(
        radius: 8,
        label: picked?.label ?? hint,
        onTap: !enabled
            ? null
            : () async {
                final pick = await showPickMenu<T>(context, groups: groups, value: value, hint: find, width: bare ? 300 : null);
                if (pick != null) onChanged(pick.value);
              },
        builder: (context, s) {
          final words = Text(
            picked == null ? hint : (picked.shown ?? picked.label),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: bare
                ? t.small.copyWith(height: 1.2, color: picked != null ? t.t2 : t.t3)
                : t.body.copyWith(height: 1.2, color: picked != null ? t.tx : t.t3),
          );
          if (bare) {
            return AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              height: 24,
              padding: const EdgeInsets.only(left: 7, right: 4),
              decoration: BoxDecoration(
                color: t.f2.withValues(alpha: s.hovered ? t.f2.a : 0),
                borderRadius: rounded(7),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: words),
                  const SizedBox(width: 3),
                  AppIcon(Icons.unfold_more_rounded, size: 13, color: t.t3),
                ],
              ),
            );
          }
          return AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            height: height,
            padding: const EdgeInsets.only(left: 10, right: 7),
            decoration: BoxDecoration(
              color: s.hovered ? t.f2 : t.f1,
              borderRadius: rounded(8),
              border: Border.all(color: t.line2, width: .5),
            ),
            child: Row(
              children: [
                Expanded(child: words),
                AppIcon(Icons.unfold_more_rounded, size: 15, color: t.t2),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PickRoute<T> extends PopupRoute<Pick<T>> {
  _PickRoute({required this.anchor, required this.groups, required this.value, required this.hint, required this.width});

  final Rect anchor;
  final List<PickGroup<T>> groups;
  final T? value;
  final String hint;
  final double width;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'List';
  @override
  Duration get transitionDuration => Motion.of(180);
  @override
  Duration get reverseTransitionDuration => Motion.of(110);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final curved = CurvedAnimation(parent: animation, curve: Motion.smooth, reverseCurve: Motion.exit);
    return CustomSingleChildLayout(
      delegate: _PickLayout(anchor),
      child: FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween(begin: Motion.reduce ? 1.0 : .96, end: 1.0).animate(curved),
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: PopPanel(
              radius: 10,
              child: Material(
                type: MaterialType.transparency,
                child: _PickList<T>(groups: groups, value: value, hint: hint),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PickLayout extends SingleChildLayoutDelegate {
  _PickLayout(this.anchor);
  final Rect anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var x = anchor.left;
    var y = anchor.bottom + 5;
    // Open upward when there is no room under.
    if (y + childSize.height > size.height - 8) y = anchor.top - childSize.height - 5;
    x = x.clamp(8.0, (size.width - childSize.width - 8).clamp(8.0, double.infinity));
    y = y.clamp(8.0, (size.height - childSize.height - 8).clamp(8.0, double.infinity));
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_PickLayout oldDelegate) => oldDelegate.anchor != anchor;
}

/// A heading or a pick, as the list shows them.
class _Line<T> {
  const _Line.title(this.title) : pick = null;
  const _Line.pick(Pick<T> this.pick) : title = '';
  final String title;
  final Pick<T>? pick;
}

class _PickList<T> extends StatefulWidget {
  const _PickList({required this.groups, required this.value, required this.hint});
  final List<PickGroup<T>> groups;
  final T? value;
  final String hint;

  @override
  State<_PickList<T>> createState() => _PickListState<T>();
}

class _PickListState<T> extends State<_PickList<T>> {
  static const _rowHeight = 26.0, _titleHeight = 24.0, _maxHeight = 300.0;

  final _find = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  late List<_Line<T>> _lines;

  /// The row the keys are on, as a place in [_lines].
  int _at = -1;

  @override
  void initState() {
    super.initState();
    _focus.onKeyEvent = _key;
    _fill();
    _at = _lines.indexWhere((line) => line.pick != null && line.pick!.value == widget.value);
    if (_at < 0) _at = _lines.indexWhere((line) => line.pick != null);
    WidgetsBinding.instance.addPostFrameCallback((_) => _show(jump: true));
  }

  @override
  void dispose() {
    _find.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The rows that hold every word typed.
  void _fill() {
    final words = _find.text.toLowerCase().split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();
    _lines = [];
    for (final group in widget.groups) {
      final found = [
        for (final item in group.items)
          if (words.every((word) => item.label.toLowerCase().contains(word) || group.title.toLowerCase().contains(word))) item,
      ];
      if (found.isEmpty) continue;
      if (group.title.isNotEmpty) _lines.add(_Line.title(group.title));
      _lines.addAll(found.map(_Line.pick));
    }
  }

  void _typed(String _) {
    setState(() {
      _fill();
      _at = _lines.indexWhere((line) => line.pick != null);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _show(jump: true));
  }

  double _top(int index) {
    var top = 0.0;
    for (var i = 0; i < index; i++) {
      top += _lines[i].pick == null ? _titleHeight : _rowHeight;
    }
    return top;
  }

  /// Scrolls so the row the keys are on can be seen.
  void _show({bool jump = false}) {
    if (!_scroll.hasClients || _at < 0) return;
    final top = _top(_at), view = _scroll.position.viewportDimension, now = _scroll.offset;
    var to = now;
    if (top < now) to = top - _titleHeight;
    if (top + _rowHeight > now + view) to = top + _rowHeight - view;
    to = to.clamp(0.0, _scroll.position.maxScrollExtent);
    if (to == now) return;
    jump ? _scroll.jumpTo(to) : _scroll.animateTo(to, duration: Motion.fast, curve: Motion.smooth);
  }

  void _step(int by) {
    if (_lines.isEmpty) return;
    var at = _at;
    for (var i = 0; i < _lines.length; i++) {
      at = (at + by) % _lines.length;
      if (at < 0) at += _lines.length;
      if (_lines[at].pick != null) break;
    }
    setState(() => _at = at);
    _show();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _step(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _step(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (_at >= 0 && _at < _lines.length && _lines[_at].pick != null) Navigator.of(context).pop(_lines[_at].pick);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final height = _lines.isEmpty ? 0.0 : _top(_lines.length);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(11, 9, 11, 8),
          child: Row(
            children: [
              AppIcon(Icons.search_rounded, size: 15, color: t.t3),
              const SizedBox(width: 7),
              Expanded(
                child: TextField(
                  controller: _find,
                  focusNode: _focus,
                  autofocus: true,
                  onChanged: _typed,
                  autocorrect: false,
                  enableSuggestions: false,
                  cursorColor: t.accentText,
                  cursorWidth: 1.5,
                  style: TextStyle(fontSize: 13 * t.uiScale, height: 1.3, color: t.tx),
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    hintText: widget.hint,
                    hintStyle: TextStyle(fontSize: 13 * t.uiScale, height: 1.3, color: t.t3),
                  ),
                ),
              ),
            ],
          ),
        ),
        Container(height: .5, color: t.line),
        if (_lines.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 13),
            child: Text('Nothing found', style: t.caption),
          )
        else
          SizedBox(
            height: (height + 10).clamp(0.0, _maxHeight),
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.all(5),
              itemCount: _lines.length,
              itemBuilder: (context, index) {
                final line = _lines[index];
                final pick = line.pick;
                if (pick == null) {
                  return Container(
                    height: _titleHeight,
                    alignment: Alignment.bottomLeft,
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                    child: Text(
                      line.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.caption.copyWith(color: t.t3, height: 1.2),
                    ),
                  );
                }
                final on = index == _at;
                return MouseRegion(
                  onHover: (_) {
                    if (_at != index) setState(() => _at = index);
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).pop(pick),
                    child: Container(
                      height: _rowHeight,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(color: on ? t.accent : Colors.transparent, borderRadius: rounded(6)),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              pick.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13 * t.uiScale, height: 1.2, color: on ? t.onAccent : t.tx),
                            ),
                          ),
                          if (pick.value == widget.value) AppIcon(Icons.check_rounded, size: 14, tint: !on, color: on ? t.onAccent : t.accentText),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
