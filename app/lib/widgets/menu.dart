import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import 'app_icon.dart';
import 'surfaces.dart';

/// One row of a pop-up menu. [MenuEntry.divider] is a thin line.
class MenuEntry {
  const MenuEntry(this.label, {this.icon, this.onTap, this.danger = false, this.hint, this.checked = false});
  const MenuEntry._divider() : label = '', icon = null, onTap = null, danger = false, hint = null, checked = false;

  static const divider = MenuEntry._divider();

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool danger;

  /// Shown on the right, like a shortcut.
  final String? hint;
  final bool checked;

  bool get isDivider => label.isEmpty && onTap == null;
}

/// Opens a menu at a point in the window, like a right click menu.
Future<void> showPopMenu(BuildContext context, {required Offset at, required List<MenuEntry> items, double width = 208}) {
  final point = inPopupSpace(context, at & Size.zero).topLeft;
  return Navigator.of(context, rootNavigator: true).push(_MenuRoute(at: point, anchor: null, items: items, width: width));
}

/// Opens a menu just under the widget of [context].
Future<void> showPopMenuBelow(BuildContext context, {required List<MenuEntry> items, double? width, bool alignRight = false}) {
  final rect = popupAnchorOf(context);
  return Navigator.of(
    context,
    rootNavigator: true,
  ).push(_MenuRoute(at: null, anchor: rect, items: items, width: width ?? rect.width.clamp(168, 360), alignRight: alignRight));
}

/// [rect], given in the window, where pop-ups on the root navigator place
/// it. On Windows and Linux they start under Somme's own title bar, not at
/// the top of the window.
Rect inPopupSpace(BuildContext context, Rect rect) {
  final overlay = Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject()! as RenderBox;
  return overlay.globalToLocal(rect.topLeft) & rect.size;
}

/// The widget of [context], where pop-ups place it.
Rect popupAnchorOf(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return inPopupSpace(context, box.localToGlobal(Offset.zero) & box.size);
}

class _MenuRoute extends PopupRoute<void> {
  _MenuRoute({required this.at, required this.anchor, required this.items, required this.width, this.alignRight = false});

  final Offset? at;
  final Rect? anchor;
  final List<MenuEntry> items;
  final double width;
  final bool alignRight;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Menu';
  @override
  Duration get transitionDuration => Motion.of(180);
  @override
  Duration get reverseTransitionDuration => Motion.of(110);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final curved = CurvedAnimation(parent: animation, curve: Motion.smooth, reverseCurve: Motion.exit);
    return CustomSingleChildLayout(
      delegate: _MenuLayout(at: at, anchor: anchor, alignRight: alignRight),
      child: FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween(begin: Motion.reduce ? 1.0 : .95, end: 1.0).animate(curved),
          alignment: alignRight ? Alignment.topRight : Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: PopPanel(
              radius: 10,
              // Text outside a Material gets a debug underline. This gives
              // the menu the app's own text style.
              child: Material(
                type: MaterialType.transparency,
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final item in items)
                        if (item.isDivider)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                            child: Container(height: 1, color: context.tk.line),
                          )
                        else
                          _MenuRow(item),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuLayout extends SingleChildLayoutDelegate {
  _MenuLayout({required this.at, required this.anchor, required this.alignRight});
  final Offset? at;
  final Rect? anchor;
  final bool alignRight;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var x = at?.dx ?? (alignRight ? anchor!.right - childSize.width : anchor!.left);
    var y = at?.dy ?? anchor!.bottom + 5;
    // Open upward when there is no room under.
    if (y + childSize.height > size.height - 8 && anchor != null) y = anchor!.top - childSize.height - 5;
    x = x.clamp(8.0, (size.width - childSize.width - 8).clamp(8.0, double.infinity));
    y = y.clamp(8.0, (size.height - childSize.height - 8).clamp(8.0, double.infinity));
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_MenuLayout oldDelegate) => oldDelegate.at != at || oldDelegate.anchor != anchor;
}

class _MenuRow extends StatefulWidget {
  const _MenuRow(this.item);
  final MenuEntry item;

  @override
  State<_MenuRow> createState() => _MenuRowState();
}

class _MenuRowState extends State<_MenuRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final item = widget.item;
    final on = _hover && item.onTap != null;
    final fg = on ? t.onAccent : (item.onTap == null ? t.t3 : (item.danger ? t.bad : t.tx));
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: item.onTap == null
            ? null
            : () {
                Navigator.of(context).pop();
                item.onTap!();
              },
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: on ? t.accent : Colors.transparent, borderRadius: rounded(6)),
          child: Row(
            children: [
              if (item.icon != null) ...[AppIcon(item.icon, size: 14, tint: !on, color: on ? t.onAccent : (item.danger ? t.bad : t.t2)), const SizedBox(width: 8)],
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13 * t.uiScale, height: 1.2, color: fg),
                ),
              ),
              if (item.checked) AppIcon(Icons.check_rounded, size: 14, tint: !on, color: on ? t.onAccent : t.accentText),
              if (item.hint != null)
                Text(
                  item.hint!,
                  style: TextStyle(fontSize: 12 * t.uiScale, height: 1.2, color: on ? t.onAccent.withValues(alpha: .8) : t.t3),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens a sheet in the middle of the window, over a dimmed app.
Future<T?> showSheet<T>(BuildContext context, {required WidgetBuilder builder, double width = 420, bool dismissible = true}) {
  return Navigator.of(context, rootNavigator: true).push<T>(_SheetRoute<T>(builder: builder, width: width, dismissible: dismissible));
}

class _SheetRoute<T> extends PopupRoute<T> {
  _SheetRoute({required this.builder, required this.width, required this.dismissible});
  final WidgetBuilder builder;
  final double width;
  final bool dismissible;

  @override
  Color? get barrierColor => const Color(0x52000000);
  @override
  bool get barrierDismissible => dismissible;
  @override
  String? get barrierLabel => 'Sheet';
  @override
  Duration get transitionDuration => Motion.of(320);
  @override
  Duration get reverseTransitionDuration => Motion.of(160);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final fade = CurvedAnimation(
      parent: animation,
      curve: const Interval(0, .5, curve: Motion.smooth),
      reverseCurve: Motion.exit,
    );
    final spring = CurvedAnimation(parent: animation, curve: Motion.snappy, reverseCurve: Motion.exit);
    return Center(
      child: FadeTransition(
        opacity: fade,
        child: ScaleTransition(
          scale: Tween(begin: Motion.reduce ? 1.0 : .94, end: 1.0).animate(spring),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width, maxHeight: MediaQuery.sizeOf(context).height - 80),
            child: Material(
              type: MaterialType.transparency,
              child: PopPanel(radius: 14, child: builder(context)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a small panel by [anchor] (in global points), above it when there
/// is no room below. Closes on a click outside or Esc.
Future<T?> showPopover<T>(BuildContext context, {required Rect anchor, required WidgetBuilder builder, double width = 260}) {
  final at = inPopupSpace(context, anchor);
  return Navigator.of(context, rootNavigator: true).push(_PopoverRoute<T>(anchor: at, builder: builder, width: width));
}

class _PopoverRoute<T> extends PopupRoute<T> {
  _PopoverRoute({required this.anchor, required this.builder, required this.width});
  final Rect anchor;
  final WidgetBuilder builder;
  final double width;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Close';
  @override
  Duration get transitionDuration => Motion.fast;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final screen = MediaQuery.sizeOf(context);
    final below = screen.height - anchor.bottom > 330;
    final left = (anchor.center.dx - width / 2).clamp(8.0, screen.width - width - 8);
    return Stack(
      children: [
        Positioned(
          left: left,
          top: below ? anchor.bottom + 8 : null,
          bottom: below ? null : screen.height - anchor.top + 8,
          width: width,
          child: FadeTransition(
            opacity: CurvedAnimation(parent: animation, curve: Motion.smooth, reverseCurve: Motion.exit),
            child: ScaleTransition(
              alignment: below ? Alignment.topCenter : Alignment.bottomCenter,
              scale: Tween(
                begin: Motion.reduce ? 1.0 : .96,
                end: 1.0,
              ).animate(CurvedAnimation(parent: animation, curve: Motion.smooth, reverseCurve: Motion.exit)),
              child: Material(type: MaterialType.transparency, child: builder(context)),
            ),
          ),
        ),
      ],
    );
  }
}
