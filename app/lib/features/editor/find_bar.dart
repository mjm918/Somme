import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../src/rust/api/editor.dart' as ed;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import 'editor_model.dart';

/// How tall one row of a find bar is.
const double findRowHeight = 34;

/// The panel a find bar is in, at the top right of the text.
class FindPanel extends StatelessWidget {
  const FindPanel({super.key, required this.width, required this.child, required this.shortcuts, this.rows = 1, this.bottom = 0});

  /// The most room it takes.
  final double width;

  /// How many rows it has.
  final int rows;

  /// Room between it and the text under it.
  final double bottom;
  final Map<ShortcutActivator, VoidCallback> shortcuts;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topRight,
    child: Padding(
      padding: EdgeInsets.only(top: 6, right: 10, left: 10, bottom: bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: SizedBox(
          height: findRowHeight * rows,
          child: CallbackShortcuts(
            bindings: shortcuts,
            child: PopPanel(
              radius: 10,
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 5), child: child),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Find and replace, on top of a file's text. A JSON file can also be asked
/// with a jq filter here. Both editors have it.
class FindBar extends StatelessWidget {
  const FindBar({
    super.key,
    required this.file,
    required this.find,
    required this.findFocus,
    required this.replacement,
    required this.replacementFocus,
    required this.replacing,
    required this.matchCase,
    required this.pattern,
    required this.status,
    required this.found,
    required this.onReplacing,
    required this.onMatchCase,
    required this.onPattern,
    required this.onNext,
    required this.onPrevious,
    required this.onReplace,
    required this.onReplaceAll,
    required this.onClose,
    this.shortcuts = const {},
    this.bottom = 0,
  });

  final EditorFile file;

  /// What to find, and what to put in its place.
  final TextEditingController find, replacement;
  final FocusNode findFocus, replacementFocus;

  /// The row to replace what is found shows.
  final bool replacing;
  final bool matchCase, pattern;

  /// How it went, beside what is typed.
  final String status;

  /// There is something to step to and to replace.
  final bool found;

  /// Shows or hides the row to replace. Null when the text can't change.
  final VoidCallback? onReplacing;
  final VoidCallback onMatchCase, onPattern, onNext, onPrevious, onReplace, onReplaceAll, onClose;
  final Map<ShortcutActivator, VoidCallback> shortcuts;
  final double bottom;

  static bool _jq(EditorFile file) => file.isJson && file.jq.on;

  /// How many rows the bar has.
  static int rowsOf(EditorFile file, {required bool replacing}) => replacing && !_jq(file) ? 2 : 1;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final json = file.isJson, jq = _jq(file);
    Widget icon(IconData icon, String label, VoidCallback? onTap, {bool on = false}) =>
        WIconButton(icon: icon, label: label, size: 24, iconSize: 13, active: on, onTap: onTap);
    // A click on a button takes the keyboard from the bar: a box takes it back.
    VoidCallback keep(VoidCallback act, [FocusNode? box]) => () {
      act();
      (box ?? findFocus).requestFocus();
    };
    Widget input(TextEditingController text, FocusNode focus, String hint, {VoidCallback? onEnter, VoidCallback? onBack}) => Expanded(
      child: WField(
        controller: text,
        focusNode: focus,
        hint: hint,
        height: 26,
        radius: 7,
        fontSize: 12.5,
        padding: const EdgeInsets.only(left: 8, right: 4),
        onSubmitted: (_) {
          // Shift+Enter goes back to the match before.
          final back = onBack != null && HardwareKeyboard.instance.isShiftPressed;
          (back ? onBack : onEnter)?.call();
          // Enter keeps the keyboard in the box, for the next one.
          focus.requestFocus();
        },
      ),
    );
    // Find in the text, or ask with jq.
    final modes = !json
        ? null
        : Padding(
            padding: const EdgeInsets.only(left: 1, right: 6),
            child: SizedBox(
              width: 84,
              child: Segmented(
                items: const ['Text', 'jq'],
                index: jq ? 1 : 0,
                onChanged: (at) {
                  file.jq.setOn(at == 1);
                  (at == 1 ? file.jq.focus : findFocus).requestFocus();
                },
              ),
            ),
          );
    return FindPanel(
      width: jq ? 640 : (json ? 520 : 430),
      rows: rowsOf(file, replacing: replacing),
      bottom: bottom,
      shortcuts: {const SingleActivator(LogicalKeyboardKey.escape): onClose, ...shortcuts},
      child: jq
          ? _JqRow(jq: file.jq, modes: modes!, onClose: onClose)
          : Column(
              children: [
                SizedBox(
                  height: findRowHeight,
                  child: Row(
                    children: [
                      ?modes,
                      if (onReplacing case final act?)
                        icon(replacing ? LucideIcons300.chevronDown : LucideIcons300.chevronRight, replacing ? 'Hide replace' : 'Replace', keep(act)),
                      input(find, findFocus, 'Find', onEnter: onNext, onBack: onPrevious),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 92,
                        child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                      ),
                      icon(LucideIcons300.caseSensitive, 'Match case', keep(onMatchCase), on: matchCase),
                      icon(LucideIcons300.regex, 'Regular expression', keep(onPattern), on: pattern),
                      icon(LucideIcons300.arrowUp, 'Previous', found ? keep(onPrevious) : null),
                      icon(LucideIcons300.arrowDown, 'Next', found ? keep(onNext) : null),
                      icon(LucideIcons300.x, 'Close find', onClose),
                    ],
                  ),
                ),
                if (replacing)
                  SizedBox(
                    height: findRowHeight,
                    child: Row(
                      children: [
                        SizedBox(width: json ? 115 : 24),
                        input(replacement, replacementFocus, 'Replace with', onEnter: found ? onReplace : null),
                        const SizedBox(width: 6),
                        WButton(label: 'Replace', height: 24, onTap: found ? keep(onReplace, replacementFocus) : null),
                        const SizedBox(width: 4),
                        WButton(label: 'All', height: 24, onTap: found ? keep(onReplaceAll, replacementFocus) : null),
                        const SizedBox(width: 2),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

/// The find bar set to jq: the filter, how it went, and a switch for
/// giving it every value at once.
class _JqRow extends StatefulWidget {
  const _JqRow({required this.jq, required this.modes, required this.onClose});
  final JqRun jq;
  final Widget modes;
  final VoidCallback onClose;

  @override
  State<_JqRow> createState() => _JqRowState();
}

class _JqRowState extends State<_JqRow> {
  static const _slurpTip = 'All as one array, as jq --slurp gives it';

  @override
  void initState() {
    super.initState();
    // The bar opened on jq: the filter takes the keyboard.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.jq.focus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final jq = widget.jq;
    return ListenableBuilder(
      listenable: jq,
      builder: (context, _) {
        final outcome = jq.outcome;
        final (String status, Color color) = switch ((jq.running, jq.invalid, outcome)) {
          (true, _, _) => ('Running…', t.t2),
          (_, final String _, _) => ('The filter is not valid', t.bad),
          (_, _, final ed.JqOutcome out) => ('${out.count == 1 ? '1 result' : '${out.count} results'}${out.cut ? ', more left out' : ''}', t.t2),
          _ => ('', t.t2),
        };
        void slurp() {
          jq.toggleSlurp();
          // The click took the keyboard from the filter.
          jq.focus.requestFocus();
        }

        return SizedBox(
          height: findRowHeight,
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 540;
              return Row(
                children: [
                  widget.modes,
                  Expanded(
                    child: WField(
                      controller: jq.filter,
                      focusNode: jq.focus,
                      hint: 'jq filter, like .items[] | select(.ok) | .name',
                      height: 26,
                      radius: 7,
                      fontSize: 12.5,
                      mono: true,
                      padding: const EdgeInsets.only(left: 8, right: 4),
                      onSubmitted: (_) {
                        jq.run();
                        jq.focus.requestFocus();
                      },
                    ),
                  ),
                  if (status.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(status, maxLines: 1, style: t.caption.copyWith(color: color)),
                    ),
                  const SizedBox(width: 6),
                  // The words when there is room for them, else a sign.
                  if (wide)
                    Tooltip(
                      message: _slurpTip,
                      waitDuration: const Duration(milliseconds: 500),
                      child: Pressable(
                        onTap: slurp,
                        radius: 6,
                        selected: jq.slurp,
                        builder: (context, s) => AnimatedContainer(
                          duration: Motion.fast,
                          curve: Motion.smooth,
                          height: 24,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: jq.slurp ? t.accent.withValues(alpha: t.dark ? .26 : .16) : (s.hovered ? t.f2 : t.f2.withValues(alpha: 0)),
                            borderRadius: rounded(6),
                          ),
                          child: Text('All as one array', maxLines: 1, style: t.caption.copyWith(color: jq.slurp ? t.accentText : t.t2)),
                        ),
                      ),
                    )
                  else
                    WIconButton(icon: LucideIcons300.brackets, label: _slurpTip, size: 24, iconSize: 13, active: jq.slurp, onTap: slurp),
                  const SizedBox(width: 2),
                  WIconButton(icon: LucideIcons300.x, label: 'Close find', size: 24, iconSize: 13, onTap: widget.onClose),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
