import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../src/rust/api/settings.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/pick_menu.dart';
import '../../widgets/pressable.dart';
import '../github/github_widgets.dart' show Busy;
import '../library/common.dart';

// Parts the settings pages share: titled cards, small forms and their buttons.

/// How the last thing went: good or bad, and what to say.
typedef Said = (bool ok, String text);

/// Says how something went, as a toast: a form's news, good or bad.
void tell(Said? said) {
  if (said != null) core.notes.show(said.$2, bad: !said.$1);
}

/// A titled card of rows, with a few words under the title.
class SettingGroup extends StatelessWidget {
  const SettingGroup(this.title, {super.key, required this.children, this.note, this.first = false});
  final String title;
  final String? note;
  final List<Widget> children;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupTitle(title, first: first),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 9),
            child: Text(note!, style: t.caption.copyWith(height: 1.45)),
          ),
        RowCard(children: children),
      ],
    );
  }
}

/// Fades its child and keeps clicks from it while [off].
class Dim extends StatelessWidget {
  const Dim({super.key, required this.off, required this.child});
  final bool off;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: off,
    child: ExcludeFocus(
      excluding: off,
      child: AnimatedOpacity(opacity: off ? .45 : 1, duration: Motion.fast, curve: Motion.smooth, child: child),
    ),
  );
}

/// A button that looks off when it has nothing to do.
class SetButton extends StatelessWidget {
  const SetButton(this.label, {super.key, this.onTap, this.primary = false, this.icon, this.quiet = false, this.danger = false});
  final String label;
  final VoidCallback? onTap;
  final bool primary, quiet, danger;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: onTap == null ? .45 : 1,
    duration: Motion.fast,
    curve: Motion.smooth,
    child: WButton(label: label, icon: icon, onTap: onTap, primary: primary, outlined: quiet, danger: danger, height: 28),
  );
}

/// A small text link, for a second way to do the thing over it.
class TextLink extends StatelessWidget {
  const TextLink(this.label, this.onTap, {super.key});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 4, left: 2),
        child: GestureDetector(
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Text(label, style: t.caption.copyWith(color: t.accentText)),
          ),
        ),
      ),
    );
  }
}

/// The buttons of a form and a turning ring while it works. How it went
/// shows as a toast, once, when it comes.
class FormFoot extends StatefulWidget {
  const FormFoot({super.key, required this.buttons, this.busy = false, this.said});
  final List<Widget> buttons;
  final bool busy;
  final Said? said;

  @override
  State<FormFoot> createState() => _FormFootState();
}

class _FormFootState extends State<FormFoot> {
  @override
  Widget build(BuildContext context) {
    final buttons = widget.buttons;
    final busy = widget.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Builder(
          builder: (context) {
            // As a Mac dialog lays its buttons out: the main one last, at
            // the right; quiet ones, like Remove key, at the left.
            bool quiet(Widget b) => b is SetButton && (b.quiet || b.danger);
            bool main(Widget b) => b is SetButton && b.primary;
            final left = [
              for (final b in buttons)
                if (quiet(b)) b,
            ];
            final right = [
              for (final b in buttons)
                if (!quiet(b) && !main(b)) b,
              for (final b in buttons)
                if (main(b)) b,
            ];
            Widget spaced(List<Widget> row) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, b) in row.indexed) ...[if (i > 0) const SizedBox(width: 8), b],
              ],
            );
            return Row(
              children: [
                spaced(left),
                const Spacer(),
                if (busy) const Padding(padding: EdgeInsets.only(right: 9), child: Busy()),
                spaced(right),
              ],
            );
          },
        ),
      ],
    );
  }
}

Widget setField(TextEditingController controller, {String? hint, bool obscure = false, ValueChanged<String>? onChanged, ValueChanged<String>? onSubmitted}) =>
    WField(
      controller: controller,
      hint: hint,
      obscure: obscure,
      height: 30,
      radius: 8,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      onChanged: onChanged,
      onSubmitted: onSubmitted,
    );

Widget twoFields(Widget left, Widget right) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Expanded(child: left),
    const SizedBox(width: 12),
    Expanded(child: right),
  ],
);

const formPad = EdgeInsets.fromLTRB(12, 12, 12, 13);

class ThinLine extends StatelessWidget {
  const ThinLine({super.key});

  @override
  Widget build(BuildContext context) => Container(height: .5, color: context.tk.line);
}

// ---------------------------------------------------------------- shared with the terminal's side panel

Map<String, dynamic>? _defaults;

/// The settings a new install starts with, by the names the settings file
/// uses. Read from the core once.
Map<String, dynamic> get settingDefaults => _defaults ??= jsonDecode(rs.settingsDefaults()) as Map<String, dynamic>;

/// Whether a setting is not what a new install starts with.
bool settingChanged(String name) {
  final now = core.settings[name], start = settingDefaults[name];
  // A size saved as 12 and one read as 12.0 are the same.
  if (now is num && start is num) return (now - start).abs() > 1e-4;
  return now != start;
}

/// Puts settings back to what a new install starts with.
void resetSettings(Iterable<String> names) => core.settings.set({for (final name in names) name: settingDefaults[name]});

/// Makes a theme the one for its mode. Unless the app follows the system,
/// it also switches to that mode, so the pick shows right away.
void chooseAppTheme(String name, {required bool dark}) {
  final s = core.settings;
  s.set({dark ? 'darkTheme' : 'lightTheme': name, if (s.appearance != 'system') 'appearance': dark ? 'dark' : 'light'});
}

/// Uses a terminal color scheme. Picking colors by hand stops them
/// following the app theme.
void chooseTermTheme(String name) => core.settings.set({'terminalTheme': name, 'terminalMatchesTheme': false});

/// Says so when this computer lacks the saved font. Null when it has it.
/// The font follows the account, so it may come from a computer that has it.
String? get fontMissingNote {
  final s = core.settings;
  return s.hasFont(s.savedFont) ? null : "This computer doesn't have ${s.savedFont}, so Somme shows JetBrains Mono.";
}

/// The font for terminals and code, picked from the fixed-width fonts this
/// computer has. The list can be searched, since it is often long.
class FontPick extends StatelessWidget {
  const FontPick({super.key, this.height = 28});
  final double height;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: core.settings,
    builder: (context, _) {
      final s = core.settings;
      final current = s.savedFont;
      final names = s.fonts ?? const <String>[];
      return WPick<String>(
        value: current,
        height: height,
        find: 'Find a font',
        groups: [
          PickGroup('', [
            // The saved font leads the list when this computer lacks it.
            if (!names.contains(current)) Pick(current, current),
            for (final name in names) Pick(name, name),
          ]),
        ],
        onChanged: (name) => s.set({'fontFamily': name}),
      );
    },
  );
}

/// A number with a minus and a plus, that can also be typed. What is typed
/// counts on Enter or when the box is left, and is kept inside [min] and
/// [max].
class NumberField extends StatefulWidget {
  const NumberField({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.step = 1,
    this.decimals = 0,
    this.width = 40,
    this.grouped = false,
  });
  final double value, min, max, step, width;

  /// How many digits show after the point.
  final int decimals;

  /// Writes thousands apart, like 10,000, while it is not being typed in.
  final bool grouped;
  final ValueChanged<double> onChanged;

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField> {
  late final _text = TextEditingController(text: _say(widget.value));
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(NumberField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && _text.text != _say(widget.value)) _text.text = _say(widget.value);
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  String _plain(double value) => widget.decimals == 0 ? value.round().toString() : value.toStringAsFixed(widget.decimals);

  String _say(double value) {
    final plain = _plain(value);
    if (!widget.grouped || plain.contains('.')) return plain;
    final out = StringBuffer();
    for (var i = 0; i < plain.length; i++) {
      if (i > 0 && (plain.length - i) % 3 == 0 && plain[i - 1] != '-') out.write(',');
      out.write(plain[i]);
    }
    return out.toString();
  }

  /// Inside the range, with no more digits than show.
  double _fit(double value) {
    final scale = math.pow(10, widget.decimals);
    return (value.clamp(widget.min, widget.max) * scale).round() / scale;
  }

  void _focusChanged() {
    if (_focus.hasFocus) {
      // Typing starts from the bare number, all of it selected.
      _text.text = _plain(widget.value);
      _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    } else {
      _take();
    }
    setState(() {});
  }

  /// Uses what was typed. Anything that is not a number is dropped.
  void _take() {
    final typed = double.tryParse(_text.text.replaceAll(',', '').trim());
    final next = typed == null ? widget.value : _fit(typed);
    _text.text = _focus.hasFocus ? _plain(next) : _say(next);
    if ((next - widget.value).abs() > 1e-9) widget.onChanged(next);
  }

  void _step(int by) {
    // A number typed and not used yet is what the step starts from.
    final from = double.tryParse(_text.text.replaceAll(',', '').trim()) ?? widget.value;
    final next = _fit(from + by * widget.step);
    _text.text = _focus.hasFocus ? _plain(next) : _say(next);
    if ((next - widget.value).abs() > 1e-9) widget.onChanged(next);
  }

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
    final focused = _focus.hasFocus;
    return AnimatedContainer(
      duration: Motion.fast,
      curve: Motion.smooth,
      height: 28,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: rounded(8),
        border: Border.all(color: focused ? t.accent : t.line2, width: focused ? 1 : .5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          side(LucideIcons300.minus, 'Less', widget.value > widget.min ? () => _step(-1) : null),
          SizedBox(
            width: widget.width,
            child: TextField(
              controller: _text,
              focusNode: _focus,
              textAlign: TextAlign.center,
              maxLines: 1,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))],
              onSubmitted: (_) => _take(),
              cursorColor: t.accentText,
              cursorWidth: 1.5,
              style: t.body.copyWith(height: 1.2, fontFeatures: const [FontFeature.tabularFigures()]),
              decoration: const InputDecoration(isCollapsed: true, border: InputBorder.none),
            ),
          ),
          side(LucideIcons300.plus, 'More', widget.value < widget.max ? () => _step(1) : null),
        ],
      ),
    );
  }
}
