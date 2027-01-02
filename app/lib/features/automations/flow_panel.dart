import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../src/rust/api/automations.dart' as au;
import '../../src/rust/api/data.dart' as data;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/pick_menu.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../github/github_widgets.dart' show Busy;
import '../settings/agents_settings.dart' show ago;
import 'automations_model.dart';
import 'flow_chat_view.dart';
import 'flow_edit.dart';

const _methods = ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD'];
const _records = ['A', 'AAAA', 'CNAME', 'MX', 'TXT', 'NS'];
const _schedules = [('Every hour', '0 * * * *'), ('Every day at 9:00', '0 9 * * *'), ('Weekdays at 9:00', '0 9 * * 1-5'), ('Mondays at 9:00', '0 9 * * 1')];

/// The most tool calls an agent step may be given.
const _mostAgentSteps = 200;

/// The side of the editor: what is picked, and the runs.
class FlowPanel extends StatelessWidget {
  const FlowPanel({super.key, required this.edit});
  final FlowEdit edit;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: edit,
      builder: (context, _) {
        // The chat's tab shows only while the chat can be used.
        final chat = FlowEdit.chatAllowed;
        final tabs = chat ? const [2, 0, 1] : const [0, 1];
        final tab = edit.shownTab;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Segmented(
                items: chat ? const ['Chat', 'Settings', 'Runs'] : const ['Settings', 'Runs'],
                index: tabs.indexOf(tab),
                onChanged: (index) => edit.showTab(tabs[index]),
              ),
            ),
            const Hairline(),
            Expanded(
              child: Swap(
                child: KeyedSubtree(
                  key: ValueKey(tab),
                  // The fade lays its children out loose: fill the panel, so the
                  // form starts at the top.
                  child: SizedBox.expand(
                    child: tab == 2
                        ? ChatView(chat: edit.chat)
                        : SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),
                            child: tab == 1
                                ? _Runs(edit: edit)
                                : switch (edit.picked) {
                                    PickedStep(:final id) when edit.draft.node(id) != null => _StepForm(
                                      key: ValueKey('step-$id-${edit.formsRead}'),
                                      edit: edit,
                                      id: id,
                                    ),
                                    PickedLine(:final index) when index < edit.draft.edges.length => _LineView(edit: edit, index: index),
                                    _ => _StartForm(key: ValueKey('start-${edit.formsRead}'), edit: edit),
                                  },
                          ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------- small parts

class _Heading extends StatelessWidget {
  const _Heading(this.icon, this.title, {this.trailing});
  final IconData icon;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return SizedBox(
      height: 26,
      child: Row(
        children: [
          AppIcon(icon, size: 15, color: t.t2),
          const SizedBox(width: 8),
          Expanded(child: Text(title, style: t.bodyStrong)),
          ?trailing,
        ],
      ),
    );
  }
}

/// A name over a field.
class _Named extends StatelessWidget {
  const _Named(this.label, this.child);
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 1, bottom: 5),
          child: Text(label, style: t.label.copyWith(color: t.t2)),
        ),
        child,
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.bad = false});
  final String text;
  final bool bad;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Text(text, style: t.caption.copyWith(height: 1.45, color: bad ? t.bad : null));
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle(this.label, this.value, this.onChanged);
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WSwitch(value: value, onChanged: onChanged, label: label),
        const SizedBox(width: 9),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(label, style: t.body.copyWith(height: 1.35)),
          ),
        ),
      ],
    );
  }
}

/// A quiet box around a few lines.
class _Box extends StatelessWidget {
  const _Box({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: rounded(9),
        border: Border.all(color: t.line, width: .5),
      ),
      child: child,
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return _Box(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: AppIcon(LucideIcons300.info, size: 13, color: t.warn),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: t.small.copyWith(color: t.tx, height: 1.4)),
          ),
        ],
      ),
    );
  }
}

/// A small word to press, like a schedule to use or a value to put in.
class _Word extends StatelessWidget {
  const _Word(this.text, {required this.onTap, this.mono = false});
  final String text;
  final VoidCallback onTap;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Pressable(
      radius: 6,
      label: text,
      onTap: onTap,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: s.hovered ? t.f3 : t.f2, borderRadius: rounded(6)),
        child: Text(
          text,
          style: mono ? t.code.copyWith(fontSize: 11 * t.uiScale, height: 1.3) : t.caption.copyWith(color: t.tx, height: 1.3),
        ),
      ),
    );
  }
}

Widget _gap([double height = 12]) => SizedBox(height: height);

/// The text boxes of one form, by name.
class _Texts {
  final _all = <String, TextEditingController>{};
  final _focus = <String, FocusNode>{};

  TextEditingController of(String name, [String Function()? first]) => _all[name] ??= TextEditingController(text: first?.call() ?? '');
  FocusNode focus(String name) => _focus[name] ??= FocusNode();
  String text(String name) => _all[name]?.text ?? '';

  void dispose() {
    for (final one in _all.values) {
      one.dispose();
    }
    for (final one in _focus.values) {
      one.dispose();
    }
  }
}

String _str(Object? value) => value is String ? value : '';

// ---------------------------------------------------------------- the automation

class _StartForm extends StatefulWidget {
  const _StartForm({super.key, required this.edit});
  final FlowEdit edit;

  @override
  State<_StartForm> createState() => _StartFormState();
}

class _StartFormState extends State<_StartForm> {
  var _texts = _Texts();

  FlowEdit get edit => widget.edit;
  FlowDoc get flow => edit.draft;

  @override
  void dispose() {
    _texts.dispose();
    super.dispose();
  }

  /// Reads the boxes again, as when an input was added or removed.
  void _again() {
    final old = _texts;
    setState(() => _texts = _Texts());
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  void _apply() {
    final name = _texts.text('name').trim();
    flow.name = name.isEmpty ? 'Untitled' : name;
    flow.j['description'] = _texts.text('description');
    final schedule = _texts.text('schedule').trim();
    if (schedule.isEmpty) {
      flow.start.remove('schedule');
    } else {
      flow.start['schedule'] = schedule;
    }
    for (final (i, input) in flow.inputs.indexed) {
      if (input is! Map) continue;
      input['name'] = _texts.text('input-$i').trim();
      input['default'] = _texts.text('default-$i');
    }
    edit.changed();
  }

  void _addInput() {
    bool taken(String name) => flow.inputs.any((input) => input is Map && input['name'] == name);
    var name = 'value';
    for (var n = 2; taken(name); n++) {
      name = 'value_$n';
    }
    flow.inputs.add(<String, dynamic>{'name': name});
    edit.changed();
    _again();
  }

  void _removeInput(int index) {
    if (index >= flow.inputs.length) return;
    flow.inputs.removeAt(index);
    edit.changed();
    _again();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final problems = edit.problems;
    final next = edit.next;
    final scope = edit.scope;
    final plan = flow.plan;
    WField box(String name, String Function() first, {String? hint, bool mono = false, int lines = 1}) =>
        WField(controller: _texts.of(name, first), hint: hint, mono: mono, lines: lines, height: 30, radius: 8, onChanged: (_) => _apply());
    Widget part(String title, Object? items) {
      final list = [for (final item in (items as List?) ?? const []) '$item'];
      if (list.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: t.captionStrong),
            for (final item in list)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('• $item', style: t.small.copyWith(color: t.tx, height: 1.4)),
              ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Heading(LucideIcons300.workflow, 'Automation'),
        _gap(8),
        _Named('Name', box('name', () => flow.name, hint: 'Server health')),
        _gap(),
        _Named('Description', box('description', () => flow.description, hint: 'What it does, in a line', lines: 3)),
        _gap(),
        _Named(
          'Inputs',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Note('Values asked for at each run, with a default. Steps use them as {{input.name}}.'),
              for (final (i, input) in flow.inputs.indexed)
                if (input is Map)
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Row(
                      children: [
                        Expanded(child: box('input-$i', () => _str(input['name']), hint: 'name', mono: true)),
                        const SizedBox(width: 6),
                        Expanded(child: box('default-$i', () => _str(input['default']), hint: 'Default')),
                        WIconButton(icon: LucideIcons300.x, label: 'Remove', size: 26, iconSize: 13, onTap: () => _removeInput(i)),
                      ],
                    ),
                  ),
              _gap(7),
              Align(
                alignment: Alignment.centerLeft,
                child: WButton(label: 'Add input', icon: LucideIcons300.plus, height: 26, onTap: _addInput),
              ),
            ],
          ),
        ),
        if (plan.isNotEmpty) ...[
          _gap(),
          _Named(
            'Plan',
            _Box(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_str(plan['goal']).isNotEmpty) Text(_str(plan['goal']), style: t.small.copyWith(color: t.tx, height: 1.4)),
                  part('Done when', plan['done_when']),
                  part('Never', plan['never']),
                  part('Assumes', plan['assumptions']),
                  part('Found by looking', plan['found']),
                ],
              ),
            ),
          ),
        ],
        if (scope != null) ...[
          _gap(),
          _Named(
            'What it may change',
            _Box(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final line in scope.lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(line, style: t.small.copyWith(color: t.tx, height: 1.4)),
                    ),
                  const SizedBox(height: 5),
                  if (scope.approved)
                    Row(
                      children: [
                        AppIcon(LucideIcons300.shieldCheck, size: 12, color: t.ok),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text('You approved this. Runs that go outside it are stopped.', style: t.caption.copyWith(color: t.ok, height: 1.4)),
                        ),
                      ],
                    )
                  else
                    Row(
                      children: [
                        const Expanded(child: _Note("It can't run until you approve this.")),
                        const SizedBox(width: 8),
                        WButton(
                          label: 'Approve',
                          primary: true,
                          height: 26,
                          onTap: () {
                            try {
                              edit.replace(au.autoScopeApprove(document: flow.encode()));
                            } on Object catch (e) {
                              core.notes.show(sayError(e), bad: true);
                            }
                          },
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
        _gap(),
        _Named(
          'Schedule',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              box('schedule', () => flow.schedule ?? '', hint: 'Only by hand, like 0 9 * * 1-5', mono: true),
              _gap(6),
              if (next == null) const _Note('Runs only when you or an agent start it.') else _Note(next.text, bad: next.bad),
              _gap(7),
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  for (final (words, cron) in _schedules)
                    _Word(
                      words,
                      onTap: () {
                        _texts.of('schedule').text = cron;
                        _apply();
                      },
                    ),
                ],
              ),
              if (next != null) ...[
                _gap(),
                _Named(
                  'When the computer slept through a run',
                  WSelect<String>(
                    value: _str(flow.start['missed']).isEmpty ? 'run_once' : _str(flow.start['missed']),
                    choices: const [Choice('run_once', 'Run once when it wakes'), Choice('skip', 'Skip it')],
                    onChanged: (value) {
                      flow.start['missed'] = value;
                      edit.changed();
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        _gap(14),
        _Toggle('AI agents can run this', flow.agents, (on) {
          flow.start['agents'] = on;
          edit.changed();
        }),
        if (problems.isNotEmpty) ...[
          _gap(14),
          _Box(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Before it can run', style: t.bodyStrong),
                for (final problem in problems.take(5))
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(problem, style: t.small.copyWith(color: t.tx, height: 1.4)),
                  ),
              ],
            ),
          ),
        ],
        _gap(14),
        const _Note("Click a step to change it. Drag from a step's dot to another step to join them."),
      ],
    );
  }
}

// ---------------------------------------------------------------- a line

class _LineView extends StatelessWidget {
  const _LineView({required this.edit, required this.index});
  final FlowEdit edit;
  final int index;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final edge = edit.draft.edges[index] as Map;
    final from = edit.draft.node('${edge['from']}'), to = edit.draft.node('${edge['to']}');
    final port = (edge['port'] as String?) ?? automations.ports(from?['type'] as String?).first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Heading(LucideIcons300.spline, 'Line'),
        _gap(8),
        Text(
          'When “${from == null ? edge['from'] : stepTitle(from)}” ends with $port, “${to == null ? edge['to'] : stepTitle(to)}” runs next.',
          style: t.small.copyWith(color: t.tx, height: 1.45),
        ),
        _gap(),
        Align(
          alignment: Alignment.centerLeft,
          child: WButton(label: 'Remove line', icon: LucideIcons300.trash2, height: 28, onTap: edit.removePicked),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- a step

class _StepForm extends StatefulWidget {
  const _StepForm({super.key, required this.edit, required this.id});
  final FlowEdit edit;
  final String id;

  @override
  State<_StepForm> createState() => _StepFormState();
}

class _StepFormState extends State<_StepForm> {
  final _texts = _Texts();

  /// How saving the command as a script went.
  (bool, String)? _scriptSaid;

  FlowEdit get edit => widget.edit;
  Map<String, dynamic> get node => edit.draft.node(widget.id) ?? const {};
  String get type => _str(node['type']);

  @override
  void dispose() {
    _texts.dispose();
    super.dispose();
  }

  /// Keeps a value in the step. An empty text or a null takes it out.
  void _set(String name, Object? value, {bool keepEmpty = false}) {
    final node = edit.draft.node(widget.id);
    if (node == null) return;
    if (value == null || (!keepEmpty && value is String && value.isEmpty)) {
      node.remove(name);
    } else {
      node[name] = value;
    }
    edit.changed();
  }

  void _setCommand(String text) {
    final node = edit.draft.node(widget.id);
    if (node == null) return;
    if (_str(node['command']) != text) {
      // Changing a command an AI wrote counts as reading it.
      node.remove('ai_wrote');
      node.remove('by_ai');
    }
    node['command'] = text;
    edit.changed();
  }

  void _setWhole(String name, String text, {int? least, int? most, bool emptyClears = false}) {
    if (text.trim().isEmpty) {
      if (emptyClears) _set(name, null);
      return;
    }
    final number = int.tryParse(text.trim());
    if (number == null || number < 0) return;
    var kept = number;
    if (least != null && kept < least) kept = least;
    if (most != null && kept > most) kept = most;
    _set(name, kept);
  }

  /// The servers a step picked, to change.
  Map<String, dynamic> _pick(String name) {
    final node = edit.draft.node(widget.id)!;
    final pick = node[name];
    if (pick is Map<String, dynamic>) return pick;
    return node[name] = <String, dynamic>{};
  }

  void _setTag(String name, String text) {
    final pick = _pick(name);
    if (text.trim().isEmpty) {
      pick.remove('tag');
    } else {
      pick['tag'] = text.trim();
    }
    edit.changed();
  }

  WField _box(String name, {String? hint, bool mono = false, int lines = 1, String Function()? first, required ValueChanged<String> onChanged}) => WField(
    controller: _texts.of(name, first ?? () => _str(node[name])),
    focusNode: _texts.focus(name),
    hint: hint,
    mono: mono,
    lines: lines,
    height: 30,
    radius: 8,
    onChanged: onChanged,
  );

  /// A box that keeps its text in the step under the same name.
  WField _plain(String name, {String? hint, bool mono = false, int lines = 1, bool trim = false}) =>
      _box(name, hint: hint, mono: mono, lines: lines, onChanged: (text) => _set(name, trim ? text.trim() : text, keepEmpty: true));

  /// The box `{{…}}` values go into, for each kind of step.
  String? get _mainBox => switch (type) {
    'command' || 'local' => 'command',
    'notify' => 'body',
    'if' => 'value',
    'decide' => 'about',
    'write' => 'prompt',
    'ask' => 'message',
    'agent' => 'goal',
    'copy' => 'remote',
    'http' => 'url',
    'tls' => 'host',
    'dns' => 'name',
    _ => null,
  };

  /// Puts `{{…}}` into the step's main box, where the cursor is.
  void _insert(String value) {
    final name = _mainBox;
    if (name == null) return;
    final box = _texts.of(name);
    final at = box.selection;
    final text = box.text;
    final start = at.isValid ? at.start : text.length, end = at.isValid ? at.end : text.length;
    box.value = TextEditingValue(
      text: text.replaceRange(start, end, value),
      selection: TextSelection.collapsed(offset: start + value.length),
    );
    _texts.focus(name).requestFocus();
    if (name == 'command') {
      _setCommand(box.text);
    } else {
      _set(name, box.text, keepEmpty: true);
    }
  }

  /// The values a step can use: the flow's inputs and every step before it.
  List<String> _values(bool usesAi) {
    final flow = edit.draft;
    final values = <String>[
      for (final input in flow.inputs)
        if (input is Map) '{{input.${input['name']}}}',
    ];
    final before = <String>[];
    final look = [widget.id];
    while (look.isNotEmpty) {
      final at = look.removeLast();
      for (final edge in flow.edges) {
        if (edge is! Map || edge['to'] != at) continue;
        final from = '${edge['from']}';
        if (!before.contains(from)) {
          before.add(from);
          look.add(from);
        }
      }
    }
    values.addAll(before.map((step) => '{{nodes.$step.output}}'));
    // Secrets go only into steps that don't send them to AI.
    if (!usesAi) values.addAll((automations.vaultNames ?? const []).map((name) => '{{vault.$name}}'));
    return values;
  }

  Future<void> _saveScript() async {
    final script = _texts.text('command').trimRight();
    if (script.trim().isEmpty) {
      setState(() => _scriptSaid = (false, 'Write the command first.'));
      return;
    }
    var label = _texts.text('label').trim();
    if (label.isEmpty) {
      final first = script.split('\n').first;
      label = first.length > 40 ? first.substring(0, 40) : first;
    }
    try {
      await data.snippetSave(label: label, script: script);
      await core.library.reload();
      if (mounted) setState(() => _scriptSaid = (true, 'Saved as the script “$label”.'));
    } on Object catch (e) {
      if (mounted) setState(() => _scriptSaid = (false, 'Could not save the script: ${sayError(e)}'));
    }
  }

  Widget _commandField(String hint) {
    final t = context.tk;
    final scripts = core.library.snippets;
    final said = _scriptSaid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: WPick<String>(
                value: null,
                groups: [
                  PickGroup('', [for (final script in scripts) Pick(script.id, script.label)]),
                ],
                hint: scripts.isEmpty ? 'No saved scripts yet' : 'Start from a saved script',
                find: 'Find a script',
                enabled: scripts.isNotEmpty,
                onChanged: (id) {
                  for (final script in scripts) {
                    if (script.id != id) continue;
                    _texts.of('command').text = script.script;
                    setState(() => _scriptSaid = null);
                    _setCommand(script.script);
                  }
                },
              ),
            ),
            const SizedBox(width: 6),
            WButton(label: 'Save as script', icon: LucideIcons300.save, height: 28, onTap: _saveScript),
          ],
        ),
        _gap(7),
        _box('command', hint: hint, mono: true, lines: 5, onChanged: _setCommand),
        if (said != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(said.$2, style: t.caption.copyWith(color: said.$1 ? t.ok : t.bad, height: 1.4)),
          ),
      ],
    );
  }

  Widget _servers(String name, {bool one = false}) {
    // Steps run on servers with a shell, not on FTP servers.
    final hosts = core.library.sshHosts;
    if (hosts.isEmpty) return const _Note('No saved servers yet. Add one under Hosts.');
    final pick = node[name];
    final ids = [for (final id in (pick is Map ? pick['ids'] as List? : null) ?? const []) '$id'];
    final names = [for (final name in (pick is Map ? pick['names'] as List? : null) ?? const []) '$name'];
    void keep(List<String> next) {
      final into = _pick(name);
      into['ids'] = next;
      // Saved servers named by name are picked by id now.
      final saved = {for (final host in hosts) host.label};
      final left = names.where((name) => !saved.contains(name)).toList();
      if (left.isEmpty) {
        into.remove('names');
      } else {
        into['names'] = left;
      }
      edit.changed();
    }

    if (one) {
      return WPick<String>(
        value: ids.firstOrNull,
        groups: [
          PickGroup('', [for (final host in hosts) Pick(host.id, host.label)]),
        ],
        hint: names.firstOrNull ?? 'Pick a server',
        find: 'Find a server',
        onChanged: (id) => keep([id]),
      );
    }
    return _ServerList(
      picked: [for (final id in ids) (id, hosts.where((host) => host.id == id).firstOrNull?.label ?? 'a removed server'), for (final name in names) ('', name)],
      left: [
        for (final host in hosts)
          if (!ids.contains(host.id)) Pick(host.id, host.label),
      ],
      onAdd: (id) => keep([...ids, id]),
      onRemove: (id, label) {
        if (id.isEmpty) {
          final into = _pick(name);
          into['names'] = names.where((name) => name != label).toList();
          if ((into['names'] as List).isEmpty) into.remove('names');
          edit.changed();
        } else {
          keep(ids.where((one) => one != id).toList());
        }
      },
    );
  }

  Widget _kindFields() {
    final node = this.node;
    switch (type) {
      case 'command':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Named('Servers', _servers('hosts')),
            _gap(),
            _Named(
              'And every server tagged',
              _box('tag', hint: 'web', first: () => _str((node['hosts'] as Map?)?['tag']), onChanged: (text) => _setTag('hosts', text)),
            ),
            _gap(),
            _Named('Command', _commandField('df -h /')),
            _gap(),
            _Toggle('One server at a time, stopping at the first failure', node['one_by_one'] == true, (on) => _set('one_by_one', on)),
            _gap(9),
            _Toggle('Run with sudo (works only without a password)', node['sudo'] == true, (on) => _set('sudo', on)),
          ],
        );
      case 'local':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Named('Command', _commandField('./backup.sh')),
            _gap(),
            _Named('In folder', _box('dir', hint: '~', mono: true, onChanged: (text) => _set('dir', text.trim().isEmpty ? null : text.trim()))),
          ],
        );
      case 'if':
        final test = automations.tests.where((test) => test.value == node['test']).firstOrNull;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Named('Value', _plain('value', hint: '{{nodes.check.output}}', mono: true)),
            _gap(),
            _Named(
              'Test',
              WSelect<String>(
                value: _str(node['test']),
                choices: [for (final test in automations.tests) Choice(test.value, test.words)],
                onChanged: (value) => _set('test', value),
              ),
            ),
            if (test?.needsAgainst ?? true) ...[_gap(), _Named('Compare with', _plain('against'))],
            _gap(),
            const _Note("Goes on by yes when the test passes, and by no when it doesn't."),
          ],
        );
      case 'wait':
        return _Named(
          'Seconds',
          _box('seconds', hint: '10', first: () => '${(node['seconds'] as num?)?.toInt() ?? 10}', onChanged: (text) => _setWhole('seconds', text)),
        );
      case 'notify':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Named('Title', _plain('title', hint: 'Backup done')),
            _gap(),
            _Named('Message', _plain('body', hint: '{{nodes.check.output}}', lines: 3)),
          ],
        );
      case 'decide':
        String percent(Object? chance, double or) => '${(((chance as num?)?.toDouble() ?? or) * 100).round()}';
        void chance(String name, String text) {
          final number = double.tryParse(text.trim());
          if (number != null && number >= 0 && number <= 100) _set(name, number / 100);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Named('Question (yes or no)', _plain('yes_no', hint: 'Is any server unhealthy: disk over 90%, or failed services?', lines: 3)),
            _gap(),
            _Named('About', _plain('about', hint: '{{nodes.check.output}}', mono: true, lines: 3)),
            _gap(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _Named(
                    'Sure yes from (%)',
                    _box('yes_from', hint: '80', first: () => percent(node['yes_from'], .8), onChanged: (text) => chance('yes_from', text)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Named(
                    'Sure no up to (%)',
                    _box('no_to', hint: '20', first: () => percent(node['no_to'], .2), onChanged: (text) => chance('no_to', text)),
                  ),
                ),
              ],
            ),
            _gap(),
            const _Note("Jev answers first, then your LLM if Jev isn't sure. Goes on by yes, no, or unsure when neither is sure."),
          ],
        );
      case 'write':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Named('What to write', _plain('prompt', hint: 'Say in 3 short lines what is wrong:\n{{nodes.check.output}}', lines: 5)),
            _gap(),
            const _Note('Your LLM writes it. A command that uses this text asks you before it runs, unless an Ask me step comes first.'),
          ],
        );
      case 'copy':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Named('Server', _servers('host', one: true)),
            _gap(),
            _Named(
              'Copy',
              WSelect<String>(
                value: node['direction'] == 'download' ? 'download' : 'upload',
                choices: const [Choice('upload', 'From this computer to the server'), Choice('download', 'From the server to this computer')],
                onChanged: (value) => _set('direction', value),
              ),
            ),
            _gap(),
            _Named('File on this computer', _plain('local', hint: '~/backups/db.sql.gz', mono: true, trim: true)),
            _gap(),
            _Named('File on the server', _plain('remote', hint: '/var/backups/db.sql.gz', mono: true, trim: true)),
            _gap(),
            const _Note('Copies one file over SFTP and replaces what is there.'),
          ],
        );
      case 'ask':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Named('Question', _plain('title', hint: 'Restart nginx on web-1?')),
            _gap(),
            _Named('Details', _plain('message', hint: '{{nodes.fix.text}}', mono: true, lines: 3)),
            _gap(),
            const _Note('Somme asks you to Allow or Deny, then goes on by allowed or denied. A run that starts while Somme is closed stops here.'),
          ],
        );
      case 'http':
        final method = _str(node['method']).isEmpty ? 'GET' : _str(node['method']).toUpperCase();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                SizedBox(
                  width: 104,
                  child: _Named(
                    'Method',
                    WSelect<String>(
                      value: method,
                      choices: [for (final method in _methods) Choice(method, method)],
                      onChanged: (value) => _set('method', value),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: _Named('Address', _plain('url', hint: 'https://example.com/health', trim: true))),
              ],
            ),
            _gap(),
            _Named('Headers, one Name: value a line', _plain('headers', hint: 'Authorization: Bearer {{vault.API_TOKEN}}', mono: true, lines: 3)),
            _gap(),
            _Named('Body', _plain('body', mono: true, lines: 3)),
            _gap(),
            const _Note('Fails on an answer from 400 up. Later steps use its status, body, and json when the answer is JSON.'),
          ],
        );
      case 'tls':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: _Named('Host', _plain('host', hint: 'example.com', trim: true))),
                const SizedBox(width: 8),
                SizedBox(
                  width: 80,
                  child: _Named(
                    'Port',
                    _box(
                      'port',
                      hint: '443',
                      first: () => '${(node['port'] as num?)?.toInt() ?? 443}',
                      onChanged: (text) => _setWhole('port', text, least: 1, most: 65535),
                    ),
                  ),
                ),
              ],
            ),
            _gap(),
            const _Note('Gives days_left, expires, issuer and trusted. Check days_left with an If step.'),
          ],
        );
      case 'dns':
        final record = _str(node['record']).isEmpty ? 'A' : _str(node['record']).toUpperCase();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: _Named('Name', _plain('name', hint: 'example.com', trim: true))),
                const SizedBox(width: 8),
                SizedBox(
                  width: 96,
                  child: _Named(
                    'Record',
                    WSelect<String>(
                      value: record,
                      choices: [for (final record in _records) Choice(record, record)],
                      onChanged: (value) => _set('record', value),
                    ),
                  ),
                ),
              ],
            ),
            _gap(),
            const _Note('Gives the records, one a line.'),
          ],
        );
      case 'agent':
        final screen = node['computer'] == true;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Named('Goal', _plain('goal', hint: 'Find why nginx answers 502 on web-1 and fix it.', lines: 4)),
            _gap(),
            _Named('Servers it may use', _servers('hosts')),
            _gap(),
            _Named(
              'And every server tagged',
              _box('tag', hint: 'web', first: () => _str((node['hosts'] as Map?)?['tag']), onChanged: (text) => _setTag('hosts', text)),
            ),
            _gap(),
            _Toggle('It may use this computer too', node['local'] == true, (on) => _set('local', on)),
            _gap(9),
            _Toggle("It may use this computer's screen", screen, (on) => _set('computer', on)),
            if (screen) ...[
              _gap(),
              _Named(
                'Apps it may use',
                _box(
                  'apps',
                  hint: 'Safari, Notes',
                  first: () => [for (final app in (node['apps'] as List?) ?? const []) '$app'].join(', '),
                  onChanged: (text) => _set('apps', [
                    for (final app in text.split(RegExp('[,\n]')))
                      if (app.trim().isNotEmpty) app.trim(),
                  ]),
                ),
              ),
              _gap(6),
              const _Note(
                'It sees the screen and clicks and types in these apps only, never in Somme. Screenshots go to your LLM and are not kept. A bar at the top shows when it happens; press Esc to stop.',
              ),
            ],
            _gap(9),
            // Left out of a flow, it asks: that is the safe way round.
            _Toggle('Ask me before each command, change or click', node['ask_first'] != false, (on) => _set('ask_first', on)),
            _gap(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _Named(
                    'Most tool calls',
                    _box(
                      'max_steps',
                      hint: '100',
                      first: () => '${(node['max_steps'] as num?)?.toInt() ?? 100}',
                      onChanged: (text) => _setWhole('max_steps', text, least: 1, most: _mostAgentSteps),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Named(
                    'Most tokens',
                    _box(
                      'max_tokens',
                      hint: '1000000',
                      first: () => '${(node['max_tokens'] as num?)?.toInt() ?? 1000000}',
                      onChanged: (text) => _setWhole('max_tokens', text, least: 1000),
                    ),
                  ),
                ),
              ],
            ),
            _gap(),
            const _Note(
              'Your LLM runs commands, reads files and changes them with patches, only on the places picked here. The guard checks each thing it does. What commands give goes to your LLM. Its answer is in answer, the files it changed in changed.',
            ),
          ],
        );
    }
    return const SizedBox.shrink();
  }

  /// For a step that runs a command: whether it only reports, what it says
  /// it changes, and the commands that preview it and check it.
  Widget _whatItDoes() {
    final t = context.tk;
    final node = this.node;
    final effects = (node['effects'] as Map?) ?? const {};
    String list(Object? items) => [for (final item in (items as List?) ?? const []) '$item'].join(', ');
    final said = <String>[
      if (list(effects['writes']).isNotEmpty) 'Writes ${list(effects['writes'])}',
      if (list(effects['deletes']).isNotEmpty) 'Deletes ${list(effects['deletes'])}${effects['rebuildable'] == true ? ' (can be made again)' : ''}',
      if (list(effects['sends']).isNotEmpty) 'Sends to ${list(effects['sends'])}',
      if (list(effects['services']).isNotEmpty) 'Stops or restarts ${list(effects['services'])}',
      if (effects['sudo'] == true) 'Uses sudo',
      if (effects['repeat_safe'] == true) 'Safe to run again',
      if (_str(effects['undo']).isNotEmpty) 'To undo: ${effects['undo']}',
    ];
    final onlyLooks = au.autoOnlyLooks(command: _str(node['command']));
    final summary = said.isEmpty ? (onlyLooks ? 'It only looks.' : "It doesn't say what it changes. Read the command.") : '${said.join('. ')}.';
    final reporting = node['mode'] == 'report';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Hairline(),
        _gap(),
        Text('What it does', style: t.bodyStrong),
        _gap(5),
        Text(summary, style: t.small.copyWith(height: 1.45)),
        _gap(10),
        _Toggle('Only report what it would do', reporting, (on) => _set('mode', on ? 'report' : null)),
        if (reporting) ...[_gap(6), const _Note('Runs only its preview and changes nothing. Turn this off when the preview shows what you expect.')],
        if (!reporting && node['by_ai'] == true && !onlyLooks) ...[
          _gap(6),
          _Note(
            'Somme stops any change it makes outside what this automation may change. '
            '${effects['rebuildable'] == true ? 'Copies of files it changes stay' : 'What it deletes, and copies of files it changes, stay'}'
            ' in the Somme bin for 7 days (on a server, in ~/.somme/bin there).',
          ),
        ],
        _gap(),
        _Named(
          'Preview: a command that only looks and lists what it would touch',
          _box('preview', hint: 'ls -d ~/app/build', mono: true, onChanged: (text) => _set('preview', text.trim())),
        ),
        _gap(),
        _Named(
          'Check: a command that exits 0 when it worked',
          _box('check', hint: 'test -d ~/app', mono: true, onChanged: (text) => _set('check', text.trim())),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final node = this.node;
    final kind = automations.kind(type);
    final settings = core.settings;
    final ai = settings['ai'];
    bool allowed(String feature) => ai is Map && ai['on'] == true && ai[feature] == true;
    final aiOff = switch (type) {
      'decide' => !allowed('decide'),
      'write' => !allowed('write'),
      'agent' => !allowed('agent') || (node['computer'] == true && !allowed('computer')),
      _ => false,
    };
    final unread = node['ai_wrote'] == true && (kind?.acts ?? false);
    final usesAi = kind?.usesAi ?? false;
    final values = _mainBox == null ? const <String>[] : _values(usesAi);
    final runsCommand = type == 'command' || type == 'local';
    final canRetry = const {'command', 'local', 'copy', 'http', 'tls', 'dns'}.contains(type) || usesAi;
    final usedAs = switch (type) {
      'write' => '{{nodes.${widget.id}.text}}',
      'decide' || 'ask' || 'agent' => '{{nodes.${widget.id}.answer}}',
      'http' => '{{nodes.${widget.id}.status}}',
      'tls' => '{{nodes.${widget.id}.days_left}}',
      _ => '{{nodes.${widget.id}.output}}',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(
          kindIcon(type),
          kind?.name ?? 'Step',
          trailing: WIconButton(icon: LucideIcons300.trash2, label: 'Remove this step', size: 26, iconSize: 14, onTap: edit.removePicked),
        ),
        _gap(8),
        if (aiOff) ...[const _Warning('AI or this kind of step is off, so it will fail. Turn it on in Settings → AI.'), _gap()],
        if (unread) ...[
          const _Warning('An AI set up this step. Read it before it runs.'),
          _gap(7),
          Align(
            alignment: Alignment.centerLeft,
            child: WButton(label: 'Looks right', icon: LucideIcons300.check, height: 28, onTap: () => _set('ai_wrote', null)),
          ),
          _gap(),
        ],
        _Named('Name', _box('label', hint: kind?.name, onChanged: (text) => _set('label', text.trim()))),
        _gap(),
        _kindFields(),
        if (values.isNotEmpty) ...[
          _gap(),
          _Named('Use a value', Wrap(spacing: 5, runSpacing: 5, children: [for (final value in values) _Word(value, mono: true, onTap: () => _insert(value))])),
        ],
        if (runsCommand) ...[_gap(14), _whatItDoes()],
        _gap(14),
        const Hairline(),
        _gap(),
        Text(canRetry ? 'If it fails' : 'Time limit', style: t.bodyStrong),
        _gap(8),
        _Named(
          'Time limit for each try (seconds)',
          _box(
            'timeout_seconds',
            hint: '${kind?.defaultTimeout ?? ''}',
            first: () => node['timeout_seconds'] == null ? '' : '${(node['timeout_seconds'] as num).toInt()}',
            onChanged: (text) => _setWhole('timeout_seconds', text, emptyClears: true),
          ),
        ),
        if (canRetry) ...[
          _gap(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: _Named(
                  'Tries again',
                  _box(
                    'retries',
                    hint: '0',
                    first: () => '${(node['retries'] as num?)?.toInt() ?? 0}',
                    onChanged: (text) => _setWhole('retries', text, most: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Named(
                  'Waiting (seconds)',
                  _box(
                    'retry_wait_seconds',
                    hint: '0',
                    first: () => '${(node['retry_wait_seconds'] as num?)?.toInt() ?? 0}',
                    onChanged: (text) => _setWhole('retry_wait_seconds', text),
                  ),
                ),
              ),
            ],
          ),
        ],
        _gap(),
        _Note('Its id is ${widget.id}. Later steps use it as $usedAs.'),
      ],
    );
  }
}

/// The servers picked for a step, with a way to add one and take one out.
class _ServerList extends StatelessWidget {
  const _ServerList({required this.picked, required this.left, required this.onAdd, required this.onRemove});

  /// Each picked server's id and name. A server named by an AI has no id.
  final List<(String, String)> picked;
  final List<Pick<String>> left;
  final ValueChanged<String> onAdd;
  final void Function(String id, String label) onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: rounded(8),
        border: Border.all(color: t.line2, width: .5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (id, label) in picked)
            SizedBox(
              height: 26,
              child: Row(
                children: [
                  const SizedBox(width: 6),
                  AppIcon(LucideIcons300.server, size: 13, color: t.t2),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.2)),
                  ),
                  WIconButton(icon: LucideIcons300.x, label: 'Take $label out', size: 22, iconSize: 12, onTap: () => onRemove(id, label)),
                ],
              ),
            ),
          Builder(
            builder: (context) => Pressable(
              radius: 6,
              label: 'Add a server',
              onTap: left.isEmpty
                  ? null
                  : () async {
                      final pick = await showPickMenu<String>(context, groups: [PickGroup('', left)], hint: 'Find a server');
                      if (pick != null) onAdd(pick.value);
                    },
              builder: (context, s) => AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.smooth,
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(color: s.hovered ? t.f2 : t.f2.withValues(alpha: 0), borderRadius: rounded(6)),
                child: Row(
                  children: [
                    AppIcon(LucideIcons300.plus, size: 13, color: t.t3),
                    const SizedBox(width: 8),
                    Text(
                      left.isEmpty ? 'Every server is picked' : (picked.isEmpty ? 'Pick one or more servers' : 'Add a server'),
                      style: t.body.copyWith(height: 1.2, color: t.t3),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- runs

IconData _runIcon(String status) => switch (status) {
  'ok' => LucideIcons300.circleCheck,
  'failed' => LucideIcons300.circleX,
  'cancelled' => LucideIcons300.circleMinus,
  _ => LucideIcons300.loaderCircle,
};

Color _runColor(Tokens t, String status) => switch (status) {
  'ok' => t.ok,
  'failed' => t.bad,
  'cancelled' => t.t3,
  _ => t.accentText,
};

class _RunMark extends StatelessWidget {
  const _RunMark(this.run);
  final Run run;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    if (run.status == 'running' && run.live) return const SizedBox(width: 14, height: 14, child: Center(child: Busy(size: 11)));
    return AppIcon(_runIcon(run.status), size: 14, color: _runColor(t, run.status));
  }
}

class _Runs extends StatefulWidget {
  const _Runs({required this.edit});
  final FlowEdit edit;

  @override
  State<_Runs> createState() => _RunsState();
}

class _RunsState extends State<_Runs> {
  final _texts = _Texts();

  FlowEdit get edit => widget.edit;

  @override
  void dispose() {
    _texts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final flow = edit.draft;
    final running = edit.running;
    final runs = edit.runs;
    final shown = edit.shownRun;
    final inputs = [
      for (final input in flow.inputs)
        if (input case {'name': final String name} when name.isNotEmpty) (name, _str(input['default'])),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (name, first) in inputs) ...[
          _Named(
            name,
            WField(
              controller: _texts.of('input-$name', () => edit.runInputs[name] ?? first),
              height: 30,
              radius: 8,
              onChanged: (text) {
                edit.runInputs[name] = text;
                if (edit.dry) edit.touch();
              },
            ),
          ),
          _gap(10),
        ],
        Row(
          children: [
            Expanded(
              child: running
                  ? WButton(label: 'Stop', icon: LucideIcons300.square, outlined: true, height: 30, expand: true, onTap: edit.stop)
                  : WButton(label: 'Run now', icon: LucideIcons300.play, primary: true, height: 30, expand: true, onTap: edit.start),
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: 'Show every step with its values filled in. Runs nothing.',
              waitDuration: const Duration(milliseconds: 600),
              child: WButton(
                label: 'Dry run',
                outlined: true,
                height: 30,
                onTap: () {
                  edit.dry = !edit.dry;
                  edit.touch();
                },
              ),
            ),
          ],
        ),
        if (edit.dry) ...[_gap(), _dry(context)],
        _gap(),
        if (runs.isEmpty)
          const _Note('No runs yet.')
        else
          for (final run in runs)
            Pressable(
              key: ValueKey('run-${run.id}'),
              radius: 7,
              selected: shown?.id == run.id,
              label: '${runWord(run.status)}, ${run.by}',
              onTap: () => edit.showRun(run.id),
              builder: (context, s) => AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.smooth,
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: shown?.id == run.id ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)),
                  borderRadius: rounded(7),
                ),
                child: Row(
                  children: [
                    _RunMark(run),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${run.by} · ${run.started > 0 ? ago(run.started) : 'just now'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.body.copyWith(height: 1.2),
                      ),
                    ),
                    if (run.ended != null) Text(took(run.ended! - run.started), style: t.caption),
                  ],
                ),
              ),
            ),
        if (shown != null) ...[_gap(), const Hairline(), _gap(), _details(context, shown)],
      ],
    );
  }

  Widget _dry(BuildContext context) {
    final t = context.tk;
    List<au.AutoDryDto> steps;
    try {
      steps = au.autoDryRun(document: edit.draft.encode(), inputs: edit.inputsNow);
    } on Object {
      steps = const [];
    }
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Dry run: nothing runs', style: t.bodyStrong),
          if (steps.isEmpty) const Padding(padding: EdgeInsets.only(top: 5), child: _Note('No steps yet.')),
          for (final (i, step) in steps.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${i + 1}. ${step.title}', style: t.body.copyWith(height: 1.3)),
                  const SizedBox(height: 2),
                  Text(
                    step.does,
                    style: t.code.copyWith(fontSize: 11 * t.uiScale, height: 1.4, color: t.t2),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _details(BuildContext context, Run run) {
    final t = context.tk;
    var tokens = 0;
    for (final step in run.steps.values) {
      final used = step is Map && step['result'] is Map ? (step['result'] as Map)['tokens'] : null;
      if (used is num) tokens += used.toInt();
    }
    final error = run.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _RunMark(run),
            const SizedBox(width: 8),
            Text(run.status == 'running' && !run.live ? 'Stopped' : runWord(run.status), style: t.bodyStrong),
            const SizedBox(width: 8),
            Text(run.by, style: t.small),
            const Spacer(),
            if (tokens > 0) Text('AI: $tokens tokens', style: t.caption),
          ],
        ),
        if (error != null && error.isNotEmpty) ...[_gap(6), Text(error, style: t.small.copyWith(color: t.bad, height: 1.4))],
        _gap(10),
        _step(context, run),
      ],
    );
  }

  Widget _step(BuildContext context, Run run) {
    final t = context.tk;
    final picked = switch (edit.picked) {
      PickedStep(:final id) => id,
      _ => null,
    };
    if (picked == null) return const _Note('Click a step on the canvas to see what it said.');
    final node = edit.draft.node(picked);
    final title = node == null ? picked : stepTitle(node);
    final step = run.step(picked);
    if (step == null) return _Note('“$title” did not run.');
    final result = step.result is Map ? step.result as Map : const {};
    final output = _str(result['output']);
    final error = result['error'] is String ? result['error'] as String : null;
    final words = switch (step.status) {
      'running' => 'Running',
      'done' => 'Done, by ${step.port ?? ''}',
      'failed' => 'Failed',
      _ => 'Skipped: no line led here',
    };
    final started = step.started, ended = step.ended;
    final facts = [words, if (started != null && ended != null) took(ended - started), if (step.attempt > 1) 'try ${step.attempt}'];
    final changed = [for (final file in (result['changed'] as List?) ?? const []) '$file'];
    final wanted = [
      for (final item in (result['wanted'] as List?) ?? const [])
        if (item is Map) item,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: t.bodyStrong),
        const SizedBox(height: 2),
        Text(facts.join(' · '), style: t.small),
        if (error != null) ...[_gap(6), Text(error, style: t.small.copyWith(color: t.bad, height: 1.4))],
        if (step.notes.isNotEmpty) ...[
          _gap(10),
          _Named(
            'What it did',
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in step.notes)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          line,
                          style: t.code.copyWith(fontSize: 11 * t.uiScale, height: 1.4, color: line.startsWith('Not done') ? t.tx : t.t2),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
        if (changed.isNotEmpty) ...[_gap(8), _Note('Changed: ${changed.join(', ')}')],
        if (wanted.isNotEmpty) ...[
          _gap(10),
          _Named('Waiting for your OK', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final item in wanted) _wanted(context, item)])),
        ],
        if (output.trim().isNotEmpty) ...[
          _gap(10),
          Container(
            constraints: const BoxConstraints(maxHeight: 320),
            decoration: BoxDecoration(color: t.f1, borderRadius: rounded(8)),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(9),
              child: SizedBox(
                width: double.infinity,
                child: SelectableText(output, style: t.code.copyWith(fontSize: 11 * t.uiScale, height: 1.45)),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: WIconButton(
                icon: LucideIcons300.copy,
                label: 'Copy',
                size: 24,
                iconSize: 13,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: output));
                  core.notes.show('Copied');
                },
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// What an agent wanted to change past what the flow may, with no one
  /// there to say yes.
  Widget _wanted(BuildContext context, Map item) {
    final t = context.tk;
    final widen = item['widen'];
    final kind = widen is Map ? _str(widen['kind']) : '', value = widen is Map ? _str(widen['value']) : '';
    final command = _str(item['command']), host = _str(item['host']);
    au.AutoWantedDto? said;
    try {
      said = au.autoWanted(document: edit.draft.encode(), kind: kind, value: value);
    } on Object {
      said = null;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('It wanted to ${said?.what ?? 'go past what it may change'}, past what it may change.', style: t.small.copyWith(color: t.tx, height: 1.4)),
                Text(
                  host.isEmpty ? command : 'On $host: $command',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.code.copyWith(fontSize: 11 * t.uiScale, color: t.t2),
                ),
              ],
            ),
          ),
          if (widen is Map && said != null && !said.allowed) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: 'Add it to what this automation may change',
              waitDuration: const Duration(milliseconds: 600),
              child: WButton(
                label: 'Allow from now on',
                height: 26,
                onTap: () {
                  try {
                    edit.replace(au.autoScopeWiden(document: edit.draft.encode(), kind: kind, value: value));
                  } on Object catch (e) {
                    core.notes.show(sayError(e), bad: true);
                  }
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
