import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/agents.dart' as ag;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/surfaces.dart';
import 'agents_model.dart';

/// Characters of a script shown in the question.
const _shownScript = 1200;

/// The guard's questions, one at a time, over everything else: an agent or
/// an automation wants to do something the rules say to ask about first.
class GuardLayer extends StatelessWidget {
  const GuardLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: agentsModel,
      builder: (context, _) {
        final ask = agentsModel.asking;
        return IgnorePointer(
          ignoring: ask == null,
          child: Swap(
            duration: Motion.medium,
            child: ask == null ? const SizedBox.expand(key: ValueKey('none')) : _AskSheet(key: ValueKey(ask.id), ask: ask),
          ),
        );
      },
    );
  }
}

class _AskSheet extends StatefulWidget {
  const _AskSheet({super.key, required this.ask});
  final ag.GuardAskDto ask;

  @override
  State<_AskSheet> createState() => _AskSheetState();
}

class _AskSheetState extends State<_AskSheet> {
  /// What had the keyboard before, so it gets it back.
  final _keyboard = FocusReturn();

  void _answer(bool allow, {bool always = false}) {
    agentsModel.answer(widget.ask, allow: allow, always: always);
    _keyboard.giveBack();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final ask = widget.ask;
    final question = ask.question;
    var shown = ask.script.trim();
    // What a question is about shows whole: it scrolls, and the end of it may
    // be what the user would say no to.
    if (question == null && shown.characters.length > _shownScript) shown = '${shown.characters.take(_shownScript)}\n[…]';
    final secrets = ask.secrets;
    final title = secrets != null ? '${ask.who} asks for ${secrets.names.join(', ')}' : question ?? 'Allow this command?';
    final said = secrets != null
        ? 'From ${secrets.from}, for a script it wants to run on ${ask.host}.'
        : question != null
        ? '${ask.who} asks.'
        : '${ask.who} wants to run this on ${ask.host}.';
    // Deny is the one Return and Esc pick, so nothing is allowed by accident.
    return FocusScope(
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => _answer(false),
          const SingleActivator(LogicalKeyboardKey.enter): () => _answer(false),
        },
        child: Focus(
          autofocus: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: t.scrim),
              Center(
                child: SizedBox(
                  width: 460,
                  child: Material(
                    type: MaterialType.transparency,
                    child: PopPanel(
                      radius: 14,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(color: t.f2, borderRadius: rounded(9)),
                                  child: AppIcon(
                                    secrets != null ? LucideIcons300.keyRound : LucideIcons300.shieldQuestionMark,
                                    size: 17,
                                    color: secrets != null ? t.tx : t.warn,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(title, style: t.title),
                                      const SizedBox(height: 3),
                                      Text(said, style: t.small),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (shown.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Container(
                                constraints: const BoxConstraints(maxHeight: 220),
                                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                                decoration: BoxDecoration(color: t.f1, borderRadius: rounded(8)),
                                child: SingleChildScrollView(
                                  child: SelectableText(
                                    shown,
                                    style: TextStyle(
                                      fontFamily: t.mono,
                                      fontFamilyFallback: os.monoFontFallback,
                                      fontSize: 12 * t.uiScale,
                                      height: 1.45,
                                      color: t.tx,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            if (question == null && ask.reason.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(ask.reason, style: t.small.copyWith(height: 1.45)),
                            ],
                            if (secrets != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                'Allow gives this script the value. Somme hides it in the output, but the script can still send it somewhere else, so read the script first. '
                                'Always lets this agent have secrets from ${secrets.from} without asking, until it disconnects.',
                                style: t.small.copyWith(height: 1.45),
                              ),
                            ],
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (secrets != null) ...[
                                  WButton(
                                    label: 'Always for ${secrets.project ?? 'Everywhere'}',
                                    height: 28,
                                    onTap: () => _answer(true, always: true),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                WButton(label: secrets != null ? 'Allow Once' : 'Allow', height: 28, onTap: () => _answer(true)),
                                const SizedBox(width: 8),
                                // Deny is the safe default, so it is the main button, last.
                                WButton(label: 'Deny', height: 28, primary: true, onTap: () => _answer(false)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ).pop(origin: Alignment.center),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
