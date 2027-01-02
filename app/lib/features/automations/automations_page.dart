import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show EmptyState, PageHeader, confirm, sideList;
import '../../src/rust/api/automations.dart' as au;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../library/common.dart';
import '../settings/agents_settings.dart' show ago;
import 'automations_model.dart';
import 'flow_canvas.dart';
import 'flow_edit.dart';
import 'flow_panel.dart';

enum _Shown { flow, templates, vault }

/// Saved automations on the left, and the open one on the right.
class AutomationsPage extends StatefulWidget {
  const AutomationsPage({super.key});

  @override
  State<AutomationsPage> createState() => _AutomationsPageState();
}

class _AutomationsPageState extends State<AutomationsPage> {
  FlowEdit? _edit;
  _Shown _shown = _Shown.flow;
  bool _making = false;

  @override
  void initState() {
    super.initState();
    automations.addListener(_listChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => automations.reload());
    _listChanged();
  }

  @override
  void dispose() {
    automations.removeListener(_listChanged);
    final edit = _edit;
    if (edit != null) _letGo(edit);
    super.dispose();
  }

  /// Saves what an editor has left, and frees it once it has faded away.
  static void _letGo(FlowEdit edit, {bool save = true}) {
    if (save) {
      edit.close();
    } else {
      edit.retire();
    }
    Future<void>.delayed(const Duration(seconds: 2), edit.dispose);
  }

  void _listChanged() {
    final edit = _edit;
    if (edit != null && automations.loaded && automations.get(edit.id) == null) {
      // It was deleted.
      _edit = null;
      _letGo(edit, save: false);
    }
    // Open the first one when nothing is open yet.
    if (_edit == null && !_making && automations.saved.isNotEmpty) _edit = FlowEdit(automations.saved.first);
    if (mounted) setState(() {});
  }

  void _show(Saved saved) {
    final old = _edit;
    if (old?.id == saved.id) {
      setState(() => _shown = _Shown.flow);
      return;
    }
    if (old != null) _letGo(old);
    setState(() {
      _edit = FlowEdit(saved);
      _shown = _Shown.flow;
    });
  }

  /// Saves a new flow under a name no other has, and opens it.
  Future<void> _create(FlowDoc flow) async {
    if (_making) return;
    _making = true;
    flow.name = automations.freeName(flow.name.trim().isEmpty ? 'New automation' : flow.name);
    flow.j.remove('id');
    try {
      final id = await automations.save(flow);
      final saved = automations.get(id);
      _making = false;
      if (saved != null && mounted) _show(saved);
    } on Object catch (e) {
      core.notes.show("Can't make an automation: ${sayError(e)}", bad: true);
    }
    _making = false;
  }

  void _new() => _create(FlowDoc.parse(au.autoNew(name: 'New automation')));

  Future<void> _delete() async {
    final edit = _edit;
    if (edit == null) return;
    final yes = await confirm(
      context,
      title: 'Delete “${edit.draft.name}”?',
      text: "Its steps and its run history go too. This can't be undone.",
      action: 'Delete',
    );
    if (!yes) return;
    try {
      // Nothing of it is saved again from here on.
      edit.retire();
      await automations.delete(edit.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final edit = _edit;
    // As Mail and Notes have it: the list's name and + in the toolbar over
    // the list, and the open one's name and buttons over it.
    final header = switch (_shown) {
      _Shown.templates => _header(title: 'Templates'),
      _Shown.vault => _header(title: 'Vault values'),
      _Shown.flow when edit != null => ListenableBuilder(
        listenable: edit,
        builder: (context, _) => _header(
          title: edit.draft.name,
          note: edit.statusWords,
          actions: [
            // Delete, Tidy, Run: the main action last, at the edge.
            WIconButton(icon: LucideIcons300.trash2, label: 'Delete this automation', iconSize: 15, onTap: _delete),
            Tooltip(
              message: 'Line the steps up',
              waitDuration: const Duration(milliseconds: 600),
              child: AnimatedOpacity(
                duration: Motion.fast,
                curve: Motion.smooth,
                opacity: edit.draft.nodes.isEmpty ? .45 : 1,
                child: WButton(label: 'Tidy', icon: LucideIcons300.layoutGrid, height: 28, onTap: edit.draft.nodes.isEmpty ? null : edit.tidy),
              ),
            ),
            if (edit.running)
              WButton(label: 'Stop', icon: LucideIcons300.square, outlined: true, height: 28, onTap: edit.stop)
            else
              WButton(label: 'Run', icon: LucideIcons300.play, primary: true, height: 28, onTap: edit.start),
          ],
        ),
      ),
      _Shown.flow => _header(title: ''),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: sideList,
          builder: (context, _) => AnimatedSize(
            duration: Motion.medium,
            curve: Motion.smooth,
            alignment: Alignment.centerLeft,
            child: !sideList.value
                ? const SizedBox(height: double.infinity)
                : SizedBox(
                    width: _listWidth,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6, right: 8),
                      child: _List(edit: _shown == _Shown.flow ? edit : null, shown: _shown, onOpen: _show, onShow: (shown) => setState(() => _shown = shown)),
                    ),
                  ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Expanded(
                child: Swap(
                  child: KeyedSubtree(
                    key: ValueKey(switch (_shown) {
                      _Shown.templates => 'templates',
                      _Shown.vault => 'vault',
                      _Shown.flow => edit == null ? 'empty' : 'flow-${edit.id}',
                    }),
                    child: switch (_shown) {
                      _Shown.templates => _Templates(onPick: _create),
                      _Shown.vault => const VaultValues(),
                      _Shown.flow =>
                        !automations.loaded
                            ? const SizedBox.expand()
                            : edit == null
                            ? EmptyState(
                                icon: LucideIcons300.workflow,
                                title: 'Automate the jobs you repeat',
                                text: 'Run commands on your servers or this computer, check what they say, and get told when something is wrong.',
                                actions: [
                                  WButton(label: 'Start from a template', height: 28, onTap: () => setState(() => _shown = _Shown.templates)),
                                  WButton(label: 'New automation', icon: LucideIcons300.plus, primary: true, height: 28, onTap: _new),
                                ],
                              )
                            : FlowEditor(edit: edit),
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static const _listWidth = 244.0;

  Widget _header({required String title, String? note, List<Widget> actions = const []}) => PageHeader(
    title: title,
    note: note,
    actions: actions,
    listTitle: 'Automations',
    listWidth: _listWidth,
    listActions: [WIconButton(icon: LucideIcons300.plus, label: 'New automation', onTap: _new)],
  );
}

/// The saved automations, and the ways to the templates and vault values.
class _List extends StatelessWidget {
  const _List({required this.edit, required this.shown, required this.onOpen, required this.onShow});

  /// The open one, when it is the one on screen.
  final FlowEdit? edit;
  final _Shown shown;
  final ValueChanged<Saved> onOpen;
  final ValueChanged<_Shown> onShow;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([automations, edit]),
      builder: (context, _) {
        final unreadable = automations.unreadable;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(left: 2, bottom: 8),
                children: [
                  for (final saved in automations.saved)
                    _Row(
                      key: ValueKey(saved.id),
                      // The open one shows its name as it is typed.
                      name: edit?.id == saved.id ? edit!.draft.name : saved.flow.name,
                      run: automations.latest[saved.id],
                      on: edit?.id == saved.id,
                      onTap: () => onOpen(saved),
                    ),
                ],
              ),
            ),
            if (unreadable > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 8, 8),
                child: Text(
                  unreadable == 1
                      ? '1 automation is from a newer Somme. Update to open it.'
                      : '$unreadable automations are from a newer Somme. Update to open them.',
                  style: t.caption.copyWith(height: 1.4),
                ),
              ),
            const Padding(padding: EdgeInsets.only(left: 2), child: Hairline()),
            const SizedBox(height: 6),
            _Link(icon: LucideIcons300.layoutTemplate, label: 'Templates', on: shown == _Shown.templates, onTap: () => onShow(_Shown.templates)),
            _Link(icon: LucideIcons300.keyRound, label: 'Vault values', on: shown == _Shown.vault, onTap: () => onShow(_Shown.vault)),
          ],
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.name, required this.run, required this.on, required this.onTap});
  final String name;
  final Run? run;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final run = this.run;
    final when = run == null || run.started <= 0 ? 'just now' : ago(run.started);
    final live = run != null && run.status == 'running' && run.live;
    final (Color dot, String words) = switch (run?.status) {
      null => (t.t3.withValues(alpha: .45), 'Never run'),
      'running' => live ? (t.accent, 'Running now') : (t.t3, 'Stopped $when'),
      'ok' => (t.ok, 'Done $when'),
      'failed' => (t.bad, 'Failed $when'),
      _ => (t.t3, 'Stopped $when'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Pressable(
        radius: 9,
        selected: on,
        label: name,
        onTap: onTap,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: on ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(9)),
          child: Row(
            children: [
              SizedBox(
                width: 8,
                child: live
                    ? PulseDot(color: dot, size: 8)
                    : Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({required this.icon, required this.label, required this.on, required this.onTap});
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 2),
      child: Pressable(
        radius: 8,
        selected: on,
        label: label,
        onTap: onTap,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: on ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(8)),
          child: Row(
            children: [
              AppIcon(icon, size: 14, color: on ? t.tx : t.t2),
              const SizedBox(width: 9),
              Text(label, style: t.body.copyWith(height: 1.2, color: on || s.hovered ? t.tx : t.t2)),
            ],
          ),
        ),
      ),
    );
  }
}

/// One automation: its bar, the canvas, and the side panel.
class FlowEditor extends StatelessWidget {
  const FlowEditor({super.key, required this.edit});
  final FlowEdit edit;

  @override
  Widget build(BuildContext context) {
    return WCard(
      radius: 12,
      child: ClipRRect(
        borderRadius: rounded(12),
        child: LayoutBuilder(
          builder: (context, box) {
            final side = (box.maxWidth * .4).clamp(260.0, 340.0);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: FlowCanvas(edit: edit)),
                const Hairline(vertical: true),
                SizedBox(
                  width: side,
                  child: FlowPanel(edit: edit),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Flows to start from. Each opens as the user's own copy.
class _Templates extends StatelessWidget {
  const _Templates({required this.onPick});
  final ValueChanged<FlowDoc> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final templates = au.autoTemplates();
    return ListView(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 20),
      children: [
        Text(
          'Each one opens as your own copy. Its steps use servers by tag, like web or db: tag your servers, or pick them in each step.',
          style: t.small.copyWith(height: 1.45),
        ).rise(),
        const SizedBox(height: 16),
        // As many cards a row as fit, each a little wider to fill the row.
        LayoutBuilder(
          builder: (context, box) {
            const gap = 10.0, least = 250.0;
            final columns = ((box.maxWidth + gap) / (least + gap)).floor().clamp(1, 4);
            final width = (box.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (i, template) in templates.indexed)
                  SizedBox(
                    width: width.floorToDouble(),
                    child: Pressable(
                      radius: 12,
                      label: template.name,
                      onTap: () => onPick(FlowDoc.parse(template.document)),
                      builder: (context, s) => AnimatedContainer(
                        duration: Motion.fast,
                        curve: Motion.smooth,
                        height: 118,
                        padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
                        decoration: BoxDecoration(
                          color: s.hovered ? Color.alphaBlend(t.f1, t.card) : t.card,
                          borderRadius: rounded(12),
                          border: Border.all(color: s.hovered ? t.line2 : t.cardRim, width: .5),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(template.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                            const SizedBox(height: 4),
                            Expanded(
                              child: Text(template.description, maxLines: 3, overflow: TextOverflow.ellipsis, style: t.small.copyWith(height: 1.4)),
                            ),
                            Text(
                              template.meta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.caption.copyWith(color: t.t3),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ).rise(1 + i ~/ columns),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Passwords and tokens automations use, by name. Only names are shown.
class VaultValues extends StatefulWidget {
  const VaultValues({super.key});

  @override
  State<VaultValues> createState() => _VaultValuesState();
}

class _VaultValuesState extends State<VaultValues> {
  final _name = TextEditingController(), _value = TextEditingController();
  List<String>? _names;
  String? _problem;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _change(au.autoVaultNames);
  }

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    super.dispose();
  }

  /// Changes the values and shows the names left.
  Future<bool> _change(Future<List<String>> Function() change) async {
    if (_busy) return false;
    setState(() => _busy = true);
    var ok = false;
    try {
      final names = await change();
      _names = names;
      _problem = null;
      ok = true;
      automations.readVault();
    } on Object catch (e) {
      _problem = sayError(e);
    }
    if (mounted) setState(() => _busy = false);
    return ok;
  }

  Future<void> _add() async {
    final name = _name.text.trim(), value = _value.text;
    if (await _change(() => au.autoVaultSet(name: name, value: value))) {
      _name.clear();
      _value.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final names = _names ?? const <String>[];
    final problem = _problem;
    return ListView(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 20),
      children: [
        Text(
          'Passwords and tokens your automations use, like {{vault.DB_PASSWORD}}. Sealed with your master password, hidden in run logs, and never sent to AI.',
          style: t.small.copyWith(height: 1.45),
        ).rise(),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: RowCard(
              children: [
                if (names.isEmpty && _names != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                    child: Text('No values yet.', style: t.small),
                  ),
                for (final name in names)
                  SizedBox(
                    key: ValueKey(name),
                    height: 38,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12, right: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '{{vault.$name}}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.code.copyWith(fontSize: 12 * t.uiScale),
                            ),
                          ),
                          WIconButton(
                            icon: LucideIcons300.trash2,
                            label: 'Remove',
                            size: 26,
                            iconSize: 14,
                            onTap: () => _change(() => au.autoVaultRemove(name: name)),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 180,
                        child: WField(controller: _name, hint: 'DB_PASSWORD', mono: true, height: 30, radius: 8),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: WField(controller: _value, hint: 'Value', obscure: true, height: 30, radius: 8, onSubmitted: (_) => _add()),
                      ),
                      const SizedBox(width: 8),
                      AnimatedOpacity(
                        duration: Motion.fast,
                        curve: Motion.smooth,
                        opacity: _busy ? .45 : 1,
                        child: WButton(label: 'Add', icon: LucideIcons300.plus, primary: true, height: 30, onTap: _busy ? null : _add),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ).rise(1),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
            child: Text(problem, style: t.small.copyWith(color: t.bad, height: 1.4)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
          child: Text('Adding a name that is already here replaces its value.', style: t.caption),
        ),
      ],
    );
  }
}
