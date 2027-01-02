import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/agents.dart' as ag;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/surfaces.dart';
import '../agents/agents_model.dart';
import '../agents/script_log.dart';
import '../github/github_widgets.dart' show Busy;
import 'ai_settings.dart' show aiModel;
import 'parts.dart';
import 'settings_page.dart';

/// How long ago a time was, in a few words.
String ago(int ms) {
  final seconds = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms)).inSeconds;
  if (seconds < 60) return 'just now';
  if (seconds < 3600) return '${seconds ~/ 60} min ago';
  if (seconds < 86400) return '${seconds ~/ 3600} h ago';
  if (seconds < 172800) return '1 day ago';
  return '${seconds ~/ 86400} days ago';
}

/// Settings → Agents: the MCP server agents connect to, the background
/// service, and the guard that checks what they do.
class AgentsSettings extends StatefulWidget {
  const AgentsSettings({super.key});

  @override
  State<AgentsSettings> createState() => _AgentsSettingsState();
}

class _AgentsSettingsState extends State<AgentsSettings> {
  @override
  void initState() {
    super.initState();
    // After this frame: both tell their listeners, which may not be built now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      agentsModel.refresh();
      aiModel.refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([core.settings, agentsModel, aiModel]),
      builder: (context, _) {
        final s = core.settings;
        final ready = aiModel.state?.configured ?? false;
        const levels = ['relaxed', 'normal', 'strict'];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingGroup(
              'MCP server',
              first: true,
              note:
                  'Let AI agents, like Claude Code, run scripts on your saved servers through MCP. They reach only servers whose key you already trust, with the passwords and keys saved in Somme. Every script is logged. They can also add servers, secrets and automations, and Somme asks you each time. A board they draw opens in a new tab.',
              children: [
                SettingRow(
                  title: 'Let agents run scripts',
                  note: 'Turning it off disconnects every agent and stops the scripts they are running.',
                  control: WSwitch(value: s.flag('agentAccess'), label: 'Let agents run scripts', onChanged: (v) => s.set({'agentAccess': v})),
                ),
                SettingRow(
                  title: 'Keep working when Somme is closed',
                  note:
                      'Starts Somme in the background when you log in, so agents can run scripts while the app is closed. It can unlock only if you chose to remember the master password.',
                  control: WSwitch(value: s.flag('agentService'), label: 'Keep working when Somme is closed', onChanged: (v) => s.set({'agentService': v})),
                ),
                const _AgentSetup(key: Key('agents-setup')),
              ],
            ).rise(),
            SettingGroup(
              'Automations',
              children: [
                SettingRow(
                  title: 'Run schedules when Somme is closed',
                  note:
                      'Starts Somme in the background when you log in, so scheduled automations run while the app is closed. It can unlock only if you chose to remember the master password.',
                  control: WSwitch(
                    value: s.flag('automationService'),
                    label: 'Run schedules when Somme is closed',
                    onChanged: (v) => s.set({'automationService': v, 'automationServiceAsked': true}),
                  ),
                ),
              ],
            ).rise(1),
            SettingGroup(
              'Guard',
              note:
                  'Somme checks every agent command against these rules before it runs. A quick check on this ${os.deviceWord} catches deletes, config changes and production servers, and Jev or your LLM checks every rule.',
              children: [
                if (!ready) const _SetUpAi(),
                Dim(
                  off: !ready,
                  child: const _GuardSetup(key: Key('guard-setup')),
                ),
                Dim(
                  off: !ready,
                  child: SettingRow(
                    title: 'Strictness',
                    note: 'Strict stops more, and asks you more often.',
                    control: SizedBox(
                      width: 230,
                      child: Segmented(
                        items: const ['Relaxed', 'Normal', 'Strict'],
                        index: levels.indexOf(s.text('guardStrictness', 'normal')).clamp(0, 2),
                        onChanged: (i) => s.set({'guardStrictness': levels[i]}),
                      ),
                    ),
                  ),
                ),
              ],
            ).rise(2),
          ],
        );
      },
    );
  }
}

/// Shown over the rules until AI is set up.
class _SetUpAi extends StatelessWidget {
  const _SetUpAi();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Row(
        children: [
          AppIcon(LucideIcons300.sparkles, size: 16, color: t.t2),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Set up AI to use the guard', style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text(
                  'The guard needs AI to read your rules. Turn on Use AI and add an LLM or a Jev key in Settings › AI. Until then, only the quick check on this ${os.deviceWord} runs.',
                  style: t.caption.copyWith(height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SetButton('Set up AI', onTap: () => settingsTab.value = 1),
        ],
      ),
    );
  }
}

/// The status, the connect steps and the log button. Redraws as agents work.
class _AgentSetup extends StatelessWidget {
  const _AgentSetup({super.key});

  // It listens for itself: a widget that never changes is not built again
  // when the page around it is.
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: agentsModel, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final t = context.tk;
    final state = agentsModel.state;
    final problem = state?.problem;
    final on = state?.on_ ?? false;
    final (Color dot, String status) = switch ((problem, on, state?.connections ?? 0)) {
      (final String problem, _, _) => (t.bad, problem),
      (_, false, _) => (t.t3, 'Off. Agents can not connect.'),
      (_, true, 0) => (t.ok, 'On. No agent is connected.'),
      (_, true, 1) => (t.ok, 'On. 1 agent is connected.'),
      (_, true, final count) => (t.ok, 'On. $count agents are connected.'),
    };
    final runs = state?.runs ?? 0;
    final last = state?.lastStarted;
    final summary = last == null
        ? 'Agents have not run any scripts yet.'
        : runs == 1
        ? '1 script, ${ago(last)}.'
        : '$runs scripts. The last one ran ${ago(last)}.';
    final (String? service, bool serviceBad) = switch ((state?.serviceProblem, state?.serviceBusy ?? false)) {
      (_, true) => ('Setting up the background service…', false),
      (final String problem, false) => (problem, true),
      _ => ((state?.serviceOn ?? false) ? 'Agents keep working when Somme is closed.' : null, false),
    };
    final connect = ag.agentsConnect();
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Text(text, style: t.body.copyWith(fontWeight: FontWeight.w600, height: 1.25)),
    );
    Widget hint(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text, style: t.caption),
    );
    return Padding(
      padding: formPad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.smooth,
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 9),
              Expanded(child: Text(status, style: t.body.copyWith(height: 1.3))),
              if (state?.serviceBusy ?? false) const Busy(),
            ],
          ),
          if (service != null)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(service, style: t.caption.copyWith(height: 1.4, color: serviceBad ? t.bad : null)),
            ),
          heading('Script log'),
          Row(
            children: [
              Expanded(child: Text(summary, style: t.caption)),
              const SizedBox(width: 12),
              SetButton('Logs', icon: LucideIcons300.scrollText, onTap: () => showScriptLog(context)),
            ],
          ),
          heading('Connect Claude Code'),
          hint('Run this in a terminal:'),
          _CodeBox(connect.claude),
          heading('Connect another agent'),
          hint("Add this to the agent's MCP settings:"),
          _CodeBox(connect.json),
        ],
      ),
    );
  }
}

/// Text to paste somewhere else, with a button to copy it.
class _CodeBox extends StatelessWidget {
  const _CodeBox(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 5, 7),
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: rounded(8),
        border: Border.all(color: t.line2, width: .5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: SelectableText(text, style: t.code.copyWith(fontSize: 11.5 * t.uiScale, height: 1.45)),
            ),
          ),
          const SizedBox(width: 6),
          WIconButton(
            icon: LucideIcons300.copy,
            label: 'Copy',
            size: 26,
            iconSize: 13,
            onTap: () {
              Clipboard.setData(ClipboardData(text: text));
              core.notes.show('Copied');
            },
          ),
        ],
      ),
    );
  }
}

/// The guard's rules and a place to try them, as Mac settings lay out a
/// list: a box of rules, each with a pop-up for Block or Ask, + and − under
/// it, and Restore Defaults. Every change is saved at once.
class _GuardSetup extends StatefulWidget {
  const _GuardSetup({super.key});

  @override
  State<_GuardSetup> createState() => _GuardSetupState();
}

class _GuardSetupState extends State<_GuardSetup> {
  final _tried = TextEditingController();
  List<ag.GuardRuleDto> _saved = const [];
  bool _checking = false;
  ag.GuardVerdictDto? _verdict;

  /// The rule picked in the list, for − to take away.
  int? _picked;

  /// The rule being written: its place, or the end for a new one.
  int? _editing;
  final _edit = TextEditingController();
  final _editFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    try {
      _saved = ag.guardRules();
    } on Object {
      _saved = const [];
    }
    _editFocus.addListener(() {
      if (!_editFocus.hasFocus && _editing != null) _endEdit(save: true);
    });
  }

  @override
  void dispose() {
    _tried.dispose();
    _edit.dispose();
    _editFocus.dispose();
    super.dispose();
  }

  static String _text(List<String> rules) => rules.where((rule) => rule.trim().isNotEmpty).join('\n');

  void _do(List<ag.GuardRuleDto> Function() work) {
    try {
      final rules = work();
      core.settings.load();
      setState(() {
        _saved = rules;
        if (_picked != null && _picked! >= rules.length) _picked = null;
      });
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  /// Saves the rules with one changed, added or taken away.
  void _save(List<String> rules) => _do(() => ag.guardSave(text: _text(rules)));

  void _startEdit(int at) {
    setState(() {
      _editing = at;
      _picked = at < _saved.length ? at : null;
      _edit.text = at < _saved.length ? _saved[at].text : '';
      _edit.selection = TextSelection(baseOffset: 0, extentOffset: _edit.text.length);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _editFocus.requestFocus();
    });
  }

  void _endEdit({required bool save}) {
    final at = _editing;
    if (at == null) return;
    setState(() => _editing = null);
    final text = _edit.text.trim();
    if (!save) return;
    final rules = [for (final rule in _saved) rule.text];
    if (at < rules.length) {
      if (text == rules[at]) return;
      // Emptied: the rule goes.
      if (text.isEmpty) {
        rules.removeAt(at);
      } else {
        rules[at] = text;
      }
    } else {
      if (text.isEmpty) return;
      rules.add(text);
    }
    _save(rules);
  }

  void _remove() {
    final at = _picked;
    if (at == null || at >= _saved.length) return;
    _save([
      for (final (i, rule) in _saved.indexed)
        if (i != at) rule.text,
    ]);
    setState(() => _picked = null);
  }

  /// Checks a command against the rules, as an agent's would be.
  Future<void> _check() async {
    final command = _tried.text.trim();
    if (command.isEmpty || _checking) return;
    setState(() {
      _checking = true;
      _verdict = null;
    });
    ag.GuardVerdictDto? verdict;
    try {
      verdict = await ag.guardCheck(command: command, rules: _text([for (final rule in _saved) rule.text]));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _verdict = verdict;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final ai = (core.settings['ai'] as Map?) ?? const {};
    final checksOff = !(ai['on'] == true && ai['guard'] == true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: formPad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Rules', style: t.body.copyWith(height: 1.25)),
              const SizedBox(height: 2),
              Text(
                'In your own words. Ask lets you say yes first; Block stops the command. Double-click a rule to change it.',
                style: t.caption.copyWith(height: 1.4),
              ),
              const SizedBox(height: 10),
              _rulesBox(t),
              if (checksOff)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Guard checks are off in Settings › AI, so only the quick check runs.', style: t.caption),
                ),
            ],
          ),
        ),
        const Hairline(indent: 12),
        Padding(padding: formPad, child: _tryBox(t)),
      ],
    );
  }

  /// The rules, as a Mac list box: rows, and the + and − bar under them.
  Widget _rulesBox(Tokens t) {
    final rows = <Widget>[
      for (final (i, rule) in _saved.indexed) _ruleRow(t, i, rule),
      if (_editing == _saved.length) _editRow(t, 'A new rule, like: Block all deletes'),
    ];
    return Container(
      decoration: BoxDecoration(
        color: t.dark ? t.f1 : Colors.white.withValues(alpha: .7),
        borderRadius: rounded(8),
        border: Border.all(color: t.line2, width: .5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
              child: Text('No rules. Agents run what they ask.', style: t.small),
            ),
          for (final (i, row) in rows.indexed) ...[if (i > 0) Hairline(indent: 10), row],
          Container(height: .5, color: t.line2),
          SizedBox(
            height: 30,
            child: Row(
              children: [
                const SizedBox(width: 4),
                WIconButton(icon: LucideIcons300.plus, label: 'Add a rule', size: 24, iconSize: 14, onTap: () => _startEdit(_saved.length)),
                Container(width: .5, height: 14, color: t.line2),
                WIconButton(icon: LucideIcons300.minus, label: 'Remove the picked rule', size: 24, iconSize: 14, onTap: _picked == null ? null : _remove),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: WButton(label: 'Restore Defaults', height: 22, onTap: () => _do(ag.guardReset)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _ruleRow(Tokens t, int i, ag.GuardRuleDto rule) {
    if (_editing == i) return _editRow(t, 'A rule, like: Block all deletes');
    final picked = _picked == i;
    return AnimatedContainer(
      duration: Motion.fast,
      curve: Motion.smooth,
      color: picked ? t.f2 : t.f2.withValues(alpha: 0),
      padding: const EdgeInsets.only(right: 6),
      child: Row(
        children: [
          // Clicks on the rule pick it, a double-click changes it. The
          // pop-up has its own, so it opens at once.
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _picked = picked ? null : i),
              onDoubleTap: () => _startEdit(i),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
                child: Row(
                  children: [
                    AppIcon(rule.asks ? LucideIcons300.circleQuestionMark : LucideIcons300.shieldX, size: 14, color: rule.asks ? t.warn : t.bad),
                    const SizedBox(width: 9),
                    Expanded(child: Text(rule.text, style: t.body.copyWith(height: 1.3))),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            width: 92,
            child: WSelect<bool>(
              key: ValueKey('guard-rule-$i'),
              value: rule.asks,
              height: 24,
              choices: const [Choice(false, 'Block'), Choice(true, 'Ask')],
              onChanged: (asks) {
                if (asks != rule.asks) _do(() => ag.guardFlip(index: i));
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _editRow(Tokens t, String hint) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
    child: CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => _endEdit(save: false)},
      child: WField(controller: _edit, focusNode: _editFocus, hint: hint, height: 28, radius: 6, onSubmitted: (_) => _endEdit(save: true)),
    ),
  );

  /// A command tried on the rules, and what would happen to it.
  Widget _tryBox(Tokens t) {
    final verdict = _verdict;
    final (IconData icon, String word, Color tint) = switch (verdict?.decision) {
      'run' => (LucideIcons300.circleCheck, 'Would run.', t.ok),
      'ask' => (LucideIcons300.circleQuestionMark, 'Would ask you first.', t.warn),
      _ => (LucideIcons300.shieldX, 'Would be blocked.', t.bad),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Try a command', style: t.body.copyWith(height: 1.25)),
        const SizedBox(height: 2),
        Text('See what the guard would do with it, as if an agent asked.', style: t.caption.copyWith(height: 1.4)),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: setField(_tried, hint: 'Try a command, like: DROP TABLE users', onSubmitted: (_) => _check()),
            ),
            const SizedBox(width: 8),
            SetButton('Check', icon: LucideIcons300.shield, onTap: _checking ? null : _check),
            if (_checking) const Padding(padding: EdgeInsets.only(left: 9), child: Busy()),
          ],
        ),
        AnimatedSize(
          duration: Motion.fast,
          curve: Motion.smooth,
          alignment: Alignment.topLeft,
          child: verdict == null
              ? const SizedBox(width: double.infinity)
              : Container(
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.fromLTRB(10, 9, 12, 10),
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: t.dark ? .12 : .08),
                    borderRadius: rounded(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: AppIcon(icon, size: 16, color: tint),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              word,
                              style: t.body.copyWith(fontWeight: FontWeight.w600, color: tint, height: 1.25),
                            ),
                            if (verdict.reason.isNotEmpty) ...[const SizedBox(height: 3), Text(verdict.reason, style: t.body.copyWith(height: 1.4))],
                            const SizedBox(height: 2),
                            Text(verdict.by, style: t.caption),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
