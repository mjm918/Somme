import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/terminal.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/filled_icons.dart';
import '../../widgets/pressable.dart';
import '../settings/ai_settings.dart' show aiModel;
import 'terminal_view.dart' show Pane;

/// Whether a question typed after `>` in a command box can be answered:
/// AI is on, asking is on, and an LLM is ready. It follows the settings.
class AskAi extends ChangeNotifier {
  /// The model that answers. Null when asking can't work, and `>` is then
  /// plain text, as it always was.
  String? model;
  bool _started = false;
  Timer? _soon;

  bool get ready => model != null;

  /// Starts following the settings. Safe to call many times.
  void start() {
    if (_started) return;
    _started = true;
    core.settings.addListener(_later);
    aiModel.addListener(_later);
    unawaited(refresh());
  }

  void _later() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 400), refresh);
  }

  Future<void> refresh() async {
    String? found;
    try {
      found = await rs.termAskModel();
    } on Object {
      found = null;
    }
    if (found == model) return;
    model = found;
    notifyListeners();
  }
}

final askAi = AskAi();

/// The key that copies, as its label says it.
String get askCopyKey => os.isMac ? '⌘C' : 'Ctrl+Shift+C';

/// One question and what came back.
class Ask {
  Ask(this.question);
  final String question;
  rs.AskAnswer? answer;
  String? error;
  Duration? took;

  bool get waiting => answer == null && error == null;

  /// The command that came back. Null while waiting and when there is none.
  String? get script {
    final script = answer?.script ?? '';
    return script.isEmpty ? null : script;
  }

  /// A command that only looks: Enter may run it.
  bool get runsOnEnter => script != null && (answer?.looksOnly ?? false);
}

/// The answer to a question, above the command box: the command, and what
/// to do with it. Nothing here runs by itself.
class AskCard extends StatelessWidget {
  const AskCard({
    super.key,
    required this.ask,
    required this.pane,
    required this.mono,
    required this.onRun,
    required this.onBox,
    required this.onCopy,
    required this.onAgain,
    required this.onClose,
  });

  final Ask ask;
  final Pane pane;

  /// The terminal's own font, for the command.
  final TextStyle mono;
  final VoidCallback onRun, onBox, onCopy, onAgain, onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final text = TextStyle(fontSize: 12.5 * t.uiScale, height: 1.4, color: pane.fg.withValues(alpha: .92));
    final small = TextStyle(fontSize: 11.5 * t.uiScale, height: 1.3, color: pane.dim);
    final script = ask.script;
    final answer = ask.answer;
    final List<Widget> body;
    if (ask.waiting) {
      body = [
        Row(
          children: [
            Expanded(child: Text(askAi.model == null ? 'Asking…' : 'Asking ${askAi.model}…', style: text.copyWith(color: pane.dim))),
            AskButton('Stop', hint: 'esc', pane: pane, onTap: onClose),
          ],
        ),
      ];
    } else if (ask.error case final String error) {
      body = [
        Text(error, style: text.copyWith(color: pane.bad)),
        const SizedBox(height: 10),
        Row(
          children: [
            AskButton('Try Again', pane: pane, primary: true, onTap: onAgain),
            const SizedBox(width: 8),
            AskButton('Close', hint: 'esc', pane: pane, onTap: onClose),
          ],
        ),
      ];
    } else if (script == null) {
      body = [
        Text(answer?.said ?? '', style: text),
        const SizedBox(height: 10),
        Row(children: [AskButton('Close', hint: 'esc', pane: pane, onTap: onClose)]),
      ];
    } else {
      final safe = ask.runsOnEnter;
      final warning = answer?.warning ?? '';
      body = [
        // A long command scrolls. It is never cut short: what runs is what shows.
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: SingleChildScrollView(
            child: Text(script, key: const Key('ask-script'), style: mono.copyWith(fontSize: (mono.fontSize ?? 13) + 1)),
          ),
        ),
        if (!safe && warning.isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: FilledIcon(FilledShape.warning, size: 14, color: pane.fg),
              ),
              const SizedBox(width: 7),
              Expanded(child: Text('$warning Read it before you run it.', style: text)),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: safe
                    ? [
                        AskButton('Run', hint: '↩', pane: pane, primary: true, onTap: onRun),
                        AskButton('Put in Box', hint: '⇥', pane: pane, onTap: onBox),
                        AskButton('Copy', hint: askCopyKey, pane: pane, onTap: onCopy),
                      ]
                    : [
                        AskButton('Put in Box', hint: '↩', pane: pane, primary: true, onTap: onBox),
                        AskButton('Copy', hint: askCopyKey, pane: pane, onTap: onCopy),
                        AskButton('Run', pane: pane, onTap: onRun),
                      ],
              ),
            ),
            const SizedBox(width: 12),
            Text(safe ? 'Only looks. Changes nothing.' : 'Enter never runs this one.', style: small),
          ],
        ),
      ];
    }
    final took = ask.took;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FilledIcon(FilledShape.spark, size: 12, color: pane.dim),
              const SizedBox(width: 7),
              Expanded(
                child: Text(ask.question, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.copyWith(color: pane.dim)),
              ),
              if (took != null) ...[
                const SizedBox(width: 10),
                Text('${(took.inMilliseconds / 1000).toStringAsFixed(1)}s', style: mono.copyWith(fontSize: 11.5, color: pane.faint)),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Container(
            key: const Key('ask-card'),
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: pane.fill,
              borderRadius: rounded(10),
              // The answer has the keys: the ring says so.
              border: Border.all(color: script == null ? pane.line : pane.accent.withValues(alpha: .6), width: script == null ? .5 : 1.5),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: body),
          ),
        ],
      ),
    );
  }
}

/// A solid button on the terminal's own colors, with the key that does the
/// same beside its name.
class AskButton extends StatelessWidget {
  const AskButton(this.label, {super.key, required this.pane, required this.onTap, this.hint, this.primary = false});
  final String label;
  final String? hint;
  final Pane pane;
  final VoidCallback onTap;
  final bool primary;

  /// White or the pane's own ground, whichever reads better on `fill`.
  static Color inkOn(Color fill, Color ground) {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return (la > lb ? la + .05 : lb + .05) / (la > lb ? lb + .05 : la + .05);
    }

    const white = Color(0xFFFFFFFF);
    return contrast(white, fill) >= contrast(ground, fill) ? white : ground;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final ink = primary ? inkOn(pane.accent, pane.bg) : pane.fg.withValues(alpha: .92);
    return Pressable(
      onTap: onTap,
      radius: 7,
      label: label,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.of(110),
        curve: Motion.smooth,
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: primary ? pane.accent.withValues(alpha: s.pressed ? .8 : (s.hovered ? .92 : 1)) : pane.fg.withValues(alpha: s.hovered ? .15 : .1),
          borderRadius: rounded(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 12.5 * t.uiScale, height: 1.2, color: ink, fontWeight: FontWeight.w500),
            ),
            if (hint case final String hint) ...[
              const SizedBox(width: 7),
              Text(
                hint,
                style: TextStyle(fontSize: 11 * t.uiScale, height: 1.2, color: primary ? ink : pane.dim),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A key and what it does, at the end of the command box while a question
/// is typed.
class AskKey extends StatelessWidget {
  const AskKey(this.keyName, this.does, {super.key, required this.pane});
  final String keyName, does;
  final Pane pane;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(color: pane.fg.withValues(alpha: .1), borderRadius: rounded(4)),
          child: Text(
            keyName,
            style: TextStyle(fontSize: 10.5 * t.uiScale, height: 1.3, color: pane.fg.withValues(alpha: .92)),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          does,
          style: TextStyle(fontSize: 11.5 * t.uiScale, height: 1.3, color: pane.dim),
        ),
      ],
    );
  }
}
