import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../platform/platform_info.dart' as os;
import '../theme/tokens.dart';
import 'app_icon.dart';
import 'menu.dart';
import 'motion.dart';
import 'pressable.dart';

/// Push button. Grey fill by default, blue when [primary].
class WButton extends StatelessWidget {
  const WButton({
    super.key,
    required this.label,
    this.icon,
    this.trailing,
    this.onTap,
    this.primary = false,
    this.outlined = false,
    this.danger = false,
    this.height = 26,
    this.radius = 7,
    this.expand = false,
    this.fontWeight = FontWeight.w500,
  });

  final String label;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool primary, outlined, danger, expand;
  final double height, radius;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final big = height >= 30;
    return Pressable(
      onTap: onTap,
      pressScale: .97,
      radius: radius,
      builder: (context, s) {
        Color bg;
        if (primary) {
          bg = s.hovered ? Color.lerp(t.accent, t.onAccent, .1)! : t.accent;
        } else if (outlined) {
          bg = s.pressed ? t.f2 : (s.hovered ? t.f1 : Colors.transparent);
        } else {
          bg = s.pressed ? t.f4 : (s.hovered ? t.f3 : t.f2);
        }
        final fg = primary ? t.onAccent : (danger ? t.bad : t.tx);
        return AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          height: height,
          padding: EdgeInsets.symmetric(horizontal: big ? 14 : 11),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: rounded(radius),
            border: outlined ? Border.all(color: t.line2, width: .5) : null,
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[AppIcon(icon, size: big ? 15 : 14, tint: !primary, color: fg), SizedBox(width: big ? 7 : 6)],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: (big ? 13 : 12) * t.uiScale, height: 1.2, fontWeight: fontWeight, color: fg),
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 5), trailing!],
            ],
          ),
        );
      },
    );
  }
}

/// Small square glyph button.
class WIconButton extends StatelessWidget {
  const WIconButton({super.key, required this.icon, required this.label, this.onTap, this.size = 28, this.iconSize = 16, this.active = false, this.color});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size, iconSize;
  final bool active;

  /// The icon's color, for a button on a colored fill.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 600),
      child: Pressable(
        onTap: onTap,
        pressScale: .92,
        label: label,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: s.hovered || active ? (color == null ? t.f2 : color!.withValues(alpha: .18)) : Colors.transparent,
            borderRadius: rounded(7),
          ),
          child: AppIcon(icon, size: iconSize, color: color ?? (s.hovered || active ? t.tx : t.t2)),
        ),
      ),
    );
  }
}

/// Mac segmented control with a thumb that slides.
class Segmented extends StatelessWidget {
  const Segmented({super.key, required this.items, required this.index, required this.onChanged});

  final List<String> items;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      height: 26,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: rounded(8),
        border: Border.all(color: t.line, width: .5),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth / items.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: Motion.of(320),
                curve: Motion.snappy,
                left: w * index,
                top: 0,
                bottom: 0,
                width: w,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.segOn,
                    borderRadius: rounded(6),
                    boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 2.5, offset: Offset(0, 1))],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: Pressable(
                        onTap: () => onChanged(i),
                        radius: 6,
                        selected: i == index,
                        builder: (context, s) => Center(
                          child: AnimatedDefaultTextStyle(
                            duration: Motion.fast,
                            curve: Motion.smooth,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.2,
                              fontWeight: FontWeight.w500,
                              color: i == index || s.hovered ? t.tx : t.t2,
                              fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                            ),
                            child: Text(items[i]),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Mac toggle switch.
class WSwitch extends StatelessWidget {
  const WSwitch({super.key, required this.value, required this.onChanged, this.label});

  final bool value;
  final ValueChanged<bool> onChanged;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Pressable(
      onTap: () => onChanged(!value),
      radius: 11,
      label: label,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.of(200),
        curve: Motion.smooth,
        width: 36,
        height: 22,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(color: value ? t.accent : t.f4, borderRadius: BorderRadius.circular(11)),
        child: AnimatedAlign(
          duration: Motion.of(260),
          curve: Motion.snappy,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 18,
            height: 18,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: Color(0x4D000000), blurRadius: 3, offset: Offset(0, 1))],
            ),
          ),
        ),
      ),
    );
  }
}

/// Mac check box, with its label beside it. The label clicks it too.
class WCheck extends StatelessWidget {
  const WCheck({super.key, required this.value, required this.onChanged, required this.label, this.mixed = false});

  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;

  /// Some of what it stands for is on, some off: a dash shows.
  final bool mixed;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final on = value || mixed;
    return Pressable(
      onTap: () => onChanged(!value),
      radius: 4,
      label: label,
      builder: (context, s) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            width: 15,
            height: 15,
            decoration: BoxDecoration(
              color: on ? t.accent : (s.hovered ? t.f3 : t.f2),
              borderRadius: rounded(4),
              border: on ? null : Border.all(color: t.line2, width: .5),
            ),
            child: AnimatedOpacity(
              duration: Motion.fast,
              curve: Motion.smooth,
              opacity: on ? 1 : 0,
              child: AppIcon(mixed && !value ? LucideIcons300.minus : LucideIcons300.check, size: 11, tint: false, color: t.onAccent),
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(label, style: TextStyle(fontSize: 12.5 * t.uiScale, height: 1.2, color: t.tx), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

/// Text field shell with the soft fill and a blue ring on focus.
class WField extends StatefulWidget {
  const WField({
    super.key,
    this.controller,
    this.focusNode,
    this.hint,
    this.leading,
    this.trailing = const [],
    this.height = 36,
    this.radius = 11,
    this.onSubmitted,
    this.onChanged,
    this.fontSize = 13,
    this.autofocus = false,
    this.padding = const EdgeInsets.only(left: 12, right: 4),
    this.bare = false,
    this.obscure = false,
    this.formatters,
    this.mono = false,
    this.lines = 1,
    this.most,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? hint;
  final Widget? leading;
  final List<Widget> trailing;
  final double height, radius, fontSize;
  final ValueChanged<String>? onSubmitted, onChanged;

  /// [obscure] hides what is typed, for passwords and keys. Such a field
  /// gets a button that shows the text and hides it again.
  final bool autofocus, bare, obscure;
  final EdgeInsets padding;
  final List<TextInputFormatter>? formatters;

  /// Fixed-width text, for keys and scripts.
  final bool mono;

  /// More than one makes a box that many lines tall. [height] is not used then.
  final int lines;

  /// Grows with its text, up to this many lines. [height] is not used then.
  final int? most;

  @override
  State<WField> createState() => _WFieldState();
}

class _WFieldState extends State<WField> {
  FocusNode? _own;
  FocusNode get _node => widget.focusNode ?? (_own ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _node.addListener(_changed);
  }

  void _changed() => setState(() {});

  /// True while a hidden field shows its text.
  bool _shown = false;

  @override
  void dispose() {
    _node.removeListener(_changed);
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final focused = _node.hasFocus && !widget.bare;
    final field = TextField(
      controller: widget.controller,
      focusNode: _node,
      autofocus: widget.autofocus,
      obscureText: widget.obscure && !_shown,
      onSubmitted: widget.onSubmitted,
      onChanged: widget.onChanged,
      inputFormatters: widget.formatters,
      minLines: widget.lines,
      maxLines: widget.most ?? widget.lines,
      autocorrect: !widget.mono,
      enableSuggestions: !widget.mono,
      cursorColor: t.accentText,
      cursorWidth: 1.5,
      style: widget.mono
          ? TextStyle(
              fontSize: (widget.fontSize - 1) * t.uiScale,
              height: 1.45,
              color: t.tx,
              fontFamily: t.mono,
              fontFamilyFallback: os.monoFontFallback,
              fontFeatures: const [FontFeature.disable('liga'), FontFeature.disable('calt')],
            )
          : TextStyle(fontSize: widget.fontSize * t.uiScale, height: 1.3, color: t.tx),
      decoration: InputDecoration(
        isCollapsed: true,
        border: InputBorder.none,
        hintText: widget.hint,
        hintStyle: TextStyle(fontSize: widget.fontSize * t.uiScale, height: 1.3, color: t.t3),
      ),
    );
    final many = widget.lines > 1 || (widget.most ?? 1) > 1;
    final row = Row(
      crossAxisAlignment: many ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        if (widget.leading != null) ...[widget.leading!, const SizedBox(width: 8)],
        Expanded(child: field),
        ...widget.trailing,
        if (widget.obscure)
          WIconButton(
            icon: _shown ? LucideIcons300.eyeOff : LucideIcons300.eye,
            label: _shown ? 'Hide' : 'Show',
            size: (widget.height - 8).clamp(20.0, 28.0),
            iconSize: 14,
            onTap: () => setState(() => _shown = !_shown),
          ),
      ],
    );
    if (widget.bare) return SizedBox(height: widget.height, child: row);
    return AnimatedContainer(
      duration: Motion.of(200),
      curve: Motion.smooth,
      height: many ? null : widget.height,
      padding: many ? widget.padding.copyWith(top: 8, bottom: 8) : widget.padding,
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: rounded(widget.radius),
        border: Border.all(color: focused ? t.accent : t.line2, width: focused ? 1 : .5),
      ),
      // The focus ring is drawn outside the field, so it never tints the fill.
      foregroundDecoration: BoxDecoration(
        borderRadius: rounded(widget.radius),
        border: Border.all(color: focused ? t.ring : t.ring.withValues(alpha: 0), width: 3.5, strokeAlign: BorderSide.strokeAlignOutside),
      ),
      child: row,
    );
  }
}

/// Small blue-tinted token, like a Mac token field.
class TokenChip extends StatelessWidget {
  const TokenChip({super.key, required this.label, this.icon});
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(color: t.accent.withValues(alpha: .2), borderRadius: rounded(6)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[AppIcon(icon, size: 13, color: t.accentText), const SizedBox(width: 5)],
          Text(
            label,
            style: TextStyle(fontSize: 12, height: 1.2, fontWeight: FontWeight.w500, color: t.accentText),
          ),
        ],
      ),
    );
  }
}

/// Keyboard hint, like "esc".
class Kbd extends StatelessWidget {
  const Kbd(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(color: t.f2, borderRadius: rounded(5)),
      child: Text(text, style: TextStyle(fontSize: 11, height: 1.3, color: t.t2)),
    );
  }
}

/// A small label over a form field.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key, required this.child, this.note});
  final String text;
  final Widget child;

  /// A quiet line under the field.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 5),
          child: Text(text, style: t.caption),
        ),
        child,
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 5),
            child: Text(note!, style: t.caption.copyWith(color: t.t3)),
          ),
      ],
    );
  }
}

/// One choice of a [WSelect].
class Choice<T> {
  const Choice(this.value, this.label);
  final T value;
  final String label;
}

/// A pop-up button, like a Mac one: shows the choice made, opens a menu.
class WSelect<T> extends StatelessWidget {
  const WSelect({super.key, required this.value, required this.choices, required this.onChanged, this.height = 30, this.hint = 'None'});
  final T value;
  final List<Choice<T>> choices;
  final ValueChanged<T> onChanged;
  final double height;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    var label = hint;
    var found = false;
    for (final c in choices) {
      if (c.value == value) {
        label = c.label;
        found = true;
      }
    }
    return Builder(
      builder: (context) => Pressable(
        radius: 8,
        onTap: () => showPopMenuBelow(
          context,
          items: [for (final c in choices) MenuEntry(c.label, checked: c.value == value, onTap: () => onChanged(c.value))],
        ),
        builder: (context, s) => AnimatedContainer(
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
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.body.copyWith(height: 1.2, color: found ? t.tx : t.t3),
                ),
              ),
              AppIcon(Icons.unfold_more_rounded, size: 15, color: t.t2),
            ],
          ),
        ),
      ),
    );
  }
}

/// A number with a minus and a plus.
class NumberStepper extends StatelessWidget {
  const NumberStepper({super.key, required this.text, required this.onLess, required this.onMore});
  final String text;
  final VoidCallback? onLess, onMore;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget side(IconData icon, String label, VoidCallback? onTap) => Pressable(
      onTap: onTap,
      radius: 6,
      label: label,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        width: 28,
        height: 24,
        decoration: BoxDecoration(color: s.pressed ? t.f3 : (s.hovered ? t.f2 : t.f2.withValues(alpha: 0)), borderRadius: rounded(6)),
        child: AppIcon(icon, size: 13, color: onTap == null ? t.t3 : t.tx),
      ),
    );
    return Container(
      height: 28,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: rounded(8),
        border: Border.all(color: t.line2, width: .5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          side(LucideIcons300.minus, 'Less', onLess),
          SizedBox(
            width: 40,
            child: Swap(
              child: Text(
                text,
                key: ValueKey(text),
                textAlign: TextAlign.center,
                style: t.body.copyWith(height: 1.2, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
          ),
          side(LucideIcons300.plus, 'More', onMore),
        ],
      ),
    );
  }
}
