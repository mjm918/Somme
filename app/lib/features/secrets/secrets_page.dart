import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show EmptyState, PageHeader, confirm, sideList;
import '../../src/rust/api/secrets.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../library/common.dart';
import '../notes/notes_model.dart' show homeDir;
import 'secret_sheets.dart';
import 'secrets_model.dart';

/// API keys, tokens and passwords, kept Everywhere or in a project with a
/// value for each environment. Values show only when asked, one at a time.
class SecretsPage extends StatefulWidget {
  const SecretsPage({super.key});

  @override
  State<SecretsPage> createState() => SecretsPageState();
}

class SecretsPageState extends State<SecretsPage> {
  /// The page on screen, for a sheet that adds a project to show it.
  static SecretsPageState? shown;

  final _search = TextEditingController();

  /// The project in sight; none is Everywhere. Kept while the app runs.
  static String? _project;
  static String _env = 'development';

  String? _picked;

  /// Values shown, by secret id, each for 30 seconds.
  final Map<String, String> _shownValues = {};
  final Map<String, Timer> _hide = {};

  static const _listWidth = 224.0;

  @override
  void initState() {
    super.initState();
    shown = this;
    _search.addListener(() => setState(() {}));
    if (!secretStore.loaded) secretStore.reload();
  }

  @override
  void dispose() {
    if (shown == this) shown = null;
    for (final timer in _hide.values) {
      timer.cancel();
    }
    _shownValues.clear();
    _search.dispose();
    _table.dispose();
    super.dispose();
  }

  /// Shows a project, or Everywhere, and [env] of it when given.
  void showProject(String? id, {String? env}) => setState(() {
    _project = id;
    if (env != null) _env = env;
    _picked = null;
  });

  /// The table takes ⌫ for the secret picked.
  final _table = FocusNode(debugLabel: 'secrets table');

  void _pick(rs.SecretDto s) {
    setState(() => _picked = s.id);
    _table.requestFocus();
  }

  Future<void> _reveal(rs.SecretDto s) async {
    if (_shownValues.containsKey(s.id)) {
      _hideValue(s.id);
      return;
    }
    try {
      final value = await rs.secretValue(id: s.id);
      if (!mounted) return;
      setState(() => _shownValues[s.id] = value);
      _hide[s.id]?.cancel();
      _hide[s.id] = Timer(const Duration(seconds: 30), () => _hideValue(s.id));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _hideValue(String id) {
    _hide.remove(id)?.cancel();
    if (mounted) setState(() => _shownValues.remove(id));
  }

  Future<void> _copy(rs.SecretDto s) async {
    try {
      await secretStore.copy(s.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _new() => showSheet<void>(context, width: 540, builder: (_) => SecretSheet(project: _project, env: _project == null ? null : _env));

  void _edit(rs.SecretDto s) => showSheet<void>(context, width: 540, builder: (_) => SecretSheet(secret: s));

  Future<void> _delete(rs.SecretDto s) async {
    final where = s.project == null ? 'Everywhere' : (s.envs.length == 1 ? envLabel(s.envs.first) : 'every environment it is in');
    if (!await confirm(
      context,
      title: 'Delete ${s.name}?',
      text: 'It goes from $where, and from your other computers. Terminals that have it loaded keep it until they close.',
      action: 'Delete',
    )) {
      return;
    }
    try {
      await rs.secretDelete(id: s.id);
      if (_picked == s.id) setState(() => _picked = null);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  Future<void> _deleteProject(rs.SecretProjectDto p) async {
    final n = secretStore.count(p.id);
    if (!await confirm(
      context,
      title: 'Delete the project ${p.name}?',
      text: n == 0 ? 'It has no secrets.' : 'Its $n ${n == 1 ? 'secret goes' : 'secrets go'} too, in every environment. This cannot be undone.',
      action: 'Delete',
    )) {
      return;
    }
    try {
      await rs.secretProjectDelete(id: p.id);
      showProject(null);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  /// Deletes every secret in sight: Everywhere's, or the project's in the
  /// environment shown.
  Future<void> _deleteAll(rs.SecretProjectDto? p) async {
    final n = p == null ? secretStore.everywhere.length : secretStore.inProject(p.id, _env).length;
    if (n == 0) return;
    final where = p == null ? 'Everywhere' : '${p.name} · ${envLabel(_env)}';
    if (!await confirm(
      context,
      title: 'Delete all $n ${n == 1 ? 'secret' : 'secrets'} in $where?',
      text: p == null
          ? 'They go from your other computers too. Projects keep their own. This cannot be undone.'
          : 'A secret also kept for another environment stays there. This cannot be undone.',
      action: 'Delete All',
    )) {
      return;
    }
    try {
      final gone = await rs.secretsDeleteAll(project: p?.id, env: p == null ? null : _env);
      if (mounted) setState(() => _picked = null);
      core.notes.show('Deleted $gone ${gone == 1 ? 'secret' : 'secrets'}');
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  MenuEntry _changeProject(rs.SecretProjectDto p) =>
      MenuEntry('Change Project…', icon: LucideIcons300.pencil, onTap: () => showSheet<void>(context, width: 540, builder: (_) => ProjectSheet(project: p)));

  MenuEntry _removeProject(rs.SecretProjectDto p) => MenuEntry('Delete Project…', icon: LucideIcons300.trash2, danger: true, onTap: () => _deleteProject(p));

  /// The toolbar's … menu, for Everywhere or the project in sight.
  void _more(BuildContext anchor, rs.SecretProjectDto? p) {
    final shown = p == null ? secretStore.everywhere.length : secretStore.inProject(p.id, _env).length;
    showPopMenuBelow(
      anchor,
      width: 240,
      alignRight: true,
      items: [
        if (p != null) ...[_changeProject(p), MenuEntry.divider],
        MenuEntry('Paste a .env…', icon: LucideIcons300.clipboardPaste, onTap: _paste),
        MenuEntry('Import .env…', icon: LucideIcons300.fileInput, onTap: () => importEnvFile(p?.id, p == null ? null : _env)),
        MenuEntry('Export .env…', icon: LucideIcons300.fileOutput, onTap: () => exportEnvFile(p?.id, p == null ? null : _env)),
        if (shown > 0 || p != null) MenuEntry.divider,
        if (shown > 0)
          MenuEntry(
            p == null ? 'Delete All in Everywhere…' : 'Delete All in ${envLabel(_env)}…',
            icon: LucideIcons300.trash,
            danger: true,
            onTap: () => _deleteAll(p),
          ),
        if (p != null) _removeProject(p),
      ],
    );
  }

  void _paste() => showSheet<void>(context, width: 560, builder: (_) => EnvPasteSheet(project: _project, env: _project == null ? null : _env));

  void _rowMenu(Offset at, rs.SecretDto s) => showPopMenu(
    context,
    at: at,
    items: [
      MenuEntry(_shownValues.containsKey(s.id) ? 'Hide Value' : 'Show Value', icon: LucideIcons300.eye, onTap: () => _reveal(s)),
      MenuEntry('Copy Value', icon: LucideIcons300.copy, onTap: () => _copy(s)),
      MenuEntry('Change…', icon: LucideIcons300.pencil, onTap: () => _edit(s)),
      MenuEntry.divider,
      MenuEntry('Delete…', icon: LucideIcons300.trash2, danger: true, hint: '⌫', onTap: () => _delete(s)),
    ],
  );

  bool _matches(rs.SecretDto s, String q) {
    if (q.isEmpty) return true;
    final text = '${s.name} ${s.note}'.toLowerCase();
    return q.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).every(text.contains);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: secretStore,
      builder: (context, _) {
        final store = secretStore;
        final project = store.project(_project);
        if (_project != null && project == null && store.loaded) _project = null;
        final q = _search.text.trim().toLowerCase();
        final own = project == null ? store.everywhere : store.inProject(project.id, _env);
        final ownNames = {for (final s in own) s.name};
        final inherited = project == null ? const <rs.SecretDto>[] : [for (final s in store.everywhere) if (!ownNames.contains(s.name)) s];
        final rows = [for (final s in own) if (_matches(s, q)) s]..sort((a, b) => a.name.compareTo(b.name));
        final from = [for (final s in inherited) if (_matches(s, q)) s]..sort((a, b) => a.name.compareTo(b.name));
        final picked = rows.where((s) => s.id == _picked).firstOrNull;
        final header = PageHeader(
          title: project?.name ?? 'Everywhere',
          listTitle: 'Secrets',
          listWidth: _listWidth,
          listActions: [
            WIconButton(icon: LucideIcons300.plus, label: 'New Project', onTap: () => showSheet<void>(context, width: 540, builder: (_) => const ProjectSheet())),
          ],
          actions: [
            if (project != null) ...[
              SizedBox(
                width: 280,
                child: Segmented(
                  items: [for (final env in environments) envLabel(env)],
                  index: environments.indexOf(_env),
                  onChanged: (i) => setState(() {
                    _env = environments[i];
                    _picked = null;
                  }),
                ),
              ),
            ],
            Builder(
              builder: (context) => WIconButton(icon: LucideIcons300.ellipsis, label: 'More', size: 28, iconSize: 15, onTap: () => _more(context, project)),
            ),
            WButton(label: 'New Secret', icon: LucideIcons300.plus, primary: true, height: 28, onTap: _new),
            PageSearch(controller: _search, hint: 'Search secrets', width: 200),
          ],
        );
        final nothing = store.loaded && store.all.isEmpty && store.projects.isEmpty;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListenableBuilder(
              listenable: sideList,
              builder: (context, _) => AnimatedSize(
                duration: Motion.medium,
                curve: Motion.smooth,
                alignment: Alignment.centerLeft,
                child: !sideList.value ? const SizedBox(height: double.infinity) : SizedBox(width: _listWidth, child: _places(store)),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  Expanded(
                    child: !store.loaded
                        ? const SizedBox.expand()
                        : nothing
                        ? EmptyState(
                            icon: LucideIcons300.keyRound,
                            title: 'No secrets yet',
                            text:
                                'Keep API keys, tokens and passwords here, locked with your master password. Load them into a terminal without them showing on screen.',
                            actions: [
                              WButton(
                                label: 'New Project',
                                height: 28,
                                onTap: () => showSheet<void>(context, width: 540, builder: (_) => const ProjectSheet()),
                              ),
                              WButton(label: 'New Secret', icon: LucideIcons300.plus, primary: true, height: 28, onTap: _new),
                            ],
                          )
                        : Swap(
                            child: KeyedSubtree(
                              key: ValueKey('${project?.id} $_env'),
                              child: _body(project, rows, from, picked, q),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _places(SecretStore store) => Padding(
    padding: const EdgeInsets.only(top: 6, right: 8, left: 2),
    child: ListView(
      children: [
        _Place(icon: LucideIcons300.globe, label: 'Everywhere', count: store.count(null), on: _project == null, onTap: () => showProject(null)),
        if (store.projects.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(9, 12, 8, 4),
            child: Text('Projects', style: context.tk.captionStrong),
          ),
        for (final p in store.projects)
          GestureDetector(
            onSecondaryTapUp: (d) => showPopMenu(context, at: d.globalPosition, items: [_changeProject(p), MenuEntry.divider, _removeProject(p)]),
            child: _Place(icon: LucideIcons300.folder, label: p.name, count: store.count(p.id), on: _project == p.id, onTap: () => showProject(p.id)),
          ),
      ],
    ),
  );

  Widget _body(rs.SecretProjectDto? project, List<rs.SecretDto> rows, List<rs.SecretDto> from, rs.SecretDto? picked, String q) {
    final t = context.tk;
    final folder = project?.folder;
    final auto = project?.auto;
    return LayoutBuilder(
      builder: (context, box) {
        final rest = (box.maxWidth - 1020).clamp(0.0, double.infinity);
        return ListView(
          padding: EdgeInsets.fromLTRB(24, 2, 24 + rest, 24),
          children: [
            if (folder != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12, left: 2),
                child: Row(
                  children: [
                    AppIcon(LucideIcons300.folder, size: 13, color: t.t2),
                    const SizedBox(width: 6),
                    LinkText(folder, onTap: () => core.work.openLocal(dir: folder.startsWith('~') ? '${homeDir ?? ''}${folder.substring(1)}' : folder)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        auto == null
                            ? '· Terminals opened there can load these with one click.'
                            : '· Terminals opened there load ${envLabel(auto)} by themselves.',
                        style: t.small,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            // ⌫ deletes the secret picked, as in Finder.
            Focus(
              focusNode: _table,
              onKeyEvent: (node, event) {
                final key = event.logicalKey;
                if (event is! KeyDownEvent || picked == null) return KeyEventResult.ignored;
                if (key != LogicalKeyboardKey.backspace && key != LogicalKeyboardKey.delete) return KeyEventResult.ignored;
                _delete(picked);
                return KeyEventResult.handled;
              },
              child: WCard(
              radius: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Row(
                    cells: [
                      Text('Name', style: t.captionStrong),
                      Text('Value', style: t.captionStrong),
                      Text('Used by', style: t.captionStrong),
                      Text('Changed', style: t.captionStrong),
                    ],
                    height: 30,
                  ),
                  for (final s in rows) ...[const Hairline(), _secretRow(s)],
                  if (rows.isEmpty)
                    ...[
                      const Hairline(),
                      SizedBox(
                        height: 44,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 14),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              q.isNotEmpty
                                  ? 'No secrets match.'
                                  : project == null
                                  ? 'Nothing kept for every project yet.'
                                  : 'No secrets in ${envLabel(_env)} yet.',
                              style: t.small,
                            ),
                          ),
                        ),
                      ),
                    ],
                  for (final s in from) ...[const Hairline(), _inheritedRow(s)],
                ],
              ),
            ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _AddRemove(onAdd: _new, onRemove: picked == null ? null : () => _delete(picked)),
                const Spacer(),
                WButton(label: 'Import .env…', onTap: () => importEnvFile(project?.id, project == null ? null : _env)),
                const SizedBox(width: 6),
                WButton(label: 'Export .env…', onTap: () => exportEnvFile(project?.id, project == null ? null : _env)),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: AppIcon(LucideIcons300.lock, size: 13, color: t.t3),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Locked with your master password. Sent to your other computers only after it is encrypted. Copied values leave the clipboard after 30 seconds.',
                    style: t.caption,
                  ),
                ),
              ],
            ),
          ],
        ).rise();
      },
    );
  }

  Widget _secretRow(rs.SecretDto s) {
    final t = context.tk;
    final value = _shownValues[s.id];
    final used = secretStore.usedBy(s.name);
    final remind = s.remindAt;
    final due = remind != null && remind <= DateTime.now().millisecondsSinceEpoch;
    return GestureDetector(
      onDoubleTap: () => _edit(s),
      onSecondaryTapUp: (d) {
        _pick(s);
        _rowMenu(d.globalPosition, s);
      },
      child: Pressable(
        radius: 0,
        label: s.name,
        selected: _picked == s.id,
        onTap: () => _pick(s),
        builder: (context, st) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          color: _picked == s.id ? t.f2 : (st.hovered ? t.f1 : t.f1.withValues(alpha: 0)),
          child: _Row(
            cells: [
              Tooltip(
                message: s.note.isEmpty ? '' : s.note,
                child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.code.copyWith(color: t.tx)),
              ),
              Row(
                children: [
                  Expanded(
                    child: value == null
                        ? Text('••••••••••••••••', maxLines: 1, style: t.body.copyWith(color: t.t2, letterSpacing: 1))
                        : SelectableText(value, maxLines: 1, style: t.code.copyWith(color: t.tx)),
                  ),
                  AnimatedOpacity(
                    opacity: st.hovered || value != null ? 1 : 0,
                    duration: Motion.fast,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        WIconButton(
                          icon: value == null ? LucideIcons300.eye : LucideIcons300.eyeOff,
                          label: value == null ? 'Show value' : 'Hide value',
                          size: 22,
                          iconSize: 13,
                          onTap: () => _reveal(s),
                        ),
                        WIconButton(icon: LucideIcons300.copy, label: 'Copy value', size: 22, iconSize: 13, onTap: () => _copy(s)),
                        WIconButton(icon: LucideIcons300.trash2, label: 'Delete', size: 22, iconSize: 13, onTap: () => _delete(s)),
                      ],
                    ),
                  ),
                ],
              ),
              Text(
                used == 0 ? '—' : '$used ${used == 1 ? 'terminal' : 'terminals'}',
                style: t.caption,
              ),
              Text(
                remind == null ? secretDate(s.updatedAt) : (due ? 'Change it now' : 'Change by ${secretDate(remind)}'),
                style: t.caption.copyWith(color: due ? t.bad : null),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _inheritedRow(rs.SecretDto s) {
    final t = context.tk;
    final used = secretStore.usedBy(s.name);
    return GestureDetector(
      onDoubleTap: () => _edit(s),
      child: _Row(
        cells: [
          Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.code.copyWith(color: t.t2)),
          Text('From Everywhere', style: t.caption),
          Text(used == 0 ? '—' : '$used ${used == 1 ? 'terminal' : 'terminals'}', style: t.caption),
          Text(secretDate(s.updatedAt), style: t.caption),
        ],
      ),
    );
  }
}

/// Four cells of a secrets table row.
class _Row extends StatelessWidget {
  const _Row({required this.cells, this.height = 40});
  final List<Widget> cells;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 10, 0),
      child: Row(
        children: [
          Expanded(flex: 11, child: cells[0]),
          const SizedBox(width: 12),
          Expanded(flex: 14, child: cells[1]),
          const SizedBox(width: 12),
          SizedBox(width: 110, child: cells[2]),
          const SizedBox(width: 12),
          SizedBox(width: 120, child: cells[3]),
        ],
      ),
    ),
  );
}

/// The + and − buttons under a table, as on a Mac.
class _AddRemove extends StatelessWidget {
  const _AddRemove({required this.onAdd, required this.onRemove});
  final VoidCallback onAdd;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      decoration: BoxDecoration(color: t.f1, borderRadius: rounded(6)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          WIconButton(icon: LucideIcons300.plus, label: 'New Secret', size: 24, iconSize: 12, onTap: onAdd),
          Container(width: 1, height: 14, color: t.line),
          WIconButton(icon: LucideIcons300.minus, label: 'Delete the secret picked', size: 24, iconSize: 12, onTap: onRemove),
        ],
      ),
    );
  }
}

class _Place extends StatelessWidget {
  const _Place({required this.icon, required this.label, required this.count, required this.on, required this.onTap});
  final IconData icon;
  final String label;
  final int count;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Pressable(
        radius: 8,
        selected: on,
        label: label,
        onTap: onTap,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(color: on ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(8)),
          child: Row(
            children: [
              AppIcon(icon, size: 16, color: on ? t.tx : t.t2),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.body.copyWith(fontWeight: on ? FontWeight.w500 : FontWeight.w400),
                ),
              ),
              if (count > 0) Text('$count', style: t.caption),
            ],
          ),
        ),
      ),
    );
  }
}
