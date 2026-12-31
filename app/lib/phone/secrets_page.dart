import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../features/secrets/secrets_model.dart';
import '../src/rust/api/secrets.dart' as rs;
import 'icons.dart';
import 'look.dart';
import 'parts.dart';
import 'system.dart';

/// Opens the secrets: with [at], where that one is, and with [fresh] to write
/// down a new one.
void openSecrets(BuildContext context, {bool fresh = false, rs.SecretDto? at}) =>
    unawaited(Navigator.of(context).push(pageOf<void>((_) => SecretsPage(fresh: fresh, at: at))));

/// The secrets of one project, and those kept for every one.
class SecretsPage extends StatefulWidget {
  const SecretsPage({super.key, this.fresh = false, this.at});
  final bool fresh;
  final rs.SecretDto? at;

  @override
  State<SecretsPage> createState() => _SecretsPageState();
}

class _SecretsPageState extends State<SecretsPage> {
  late String? _project = widget.at?.project;
  late String _env = widget.at?.envs.firstOrNull ?? environments.first;
  late bool _picked = widget.at != null;

  /// The values that show now, by secret. They hide again by themselves.
  final _shown = <String, String>{};
  final _hide = <String, Timer>{};

  @override
  void initState() {
    super.initState();
    unawaited(
      secretStore.reload().then((_) {
        if (widget.fresh && mounted) _edit(null);
      }),
    );
  }

  @override
  void dispose() {
    for (final timer in _hide.values) {
      timer.cancel();
    }
    super.dispose();
  }

  Future<void> _see(rs.SecretDto secret) async {
    if (_shown.containsKey(secret.id)) {
      _hide.remove(secret.id)?.cancel();
      return setState(() => _shown.remove(secret.id));
    }
    if (!await PhoneSystem.confirm('Show ${secret.name}')) return;
    try {
      final value = await rs.secretValue(id: secret.id);
      if (!mounted) return;
      setState(() => _shown[secret.id] = value);
      _hide[secret.id] = Timer(const Duration(seconds: 30), () {
        if (mounted) setState(() => _shown.remove(secret.id));
      });
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  Future<void> _copy(rs.SecretDto secret) async {
    if (!await PhoneSystem.confirm('Copy ${secret.name}')) return;
    try {
      await secretStore.copy(secret.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _pickProject(BuildContext at) => unawaited(
    showMenuOf(at, [
      for (final project in secretStore.projects)
        MenuChoice(project.name, project.id == _project ? PhIcon.check : PhIcon.folder, () => setState(() => _project = project.id)),
      MenuChoice('Everywhere', _project == null ? PhIcon.check : PhIcon.globe, () => setState(() => _project = null)),
      MenuChoice('New Project', PhIcon.plus, () => unawaited(_newProject())),
    ]),
  );

  Future<void> _newProject() async {
    final name = await askText(
      context,
      title: 'New Project',
      text: 'Its secrets are kept for development, staging and production.',
      hint: 'shop-api',
      yes: 'Make Project',
    );
    if (name == null) return;
    try {
      final made = await rs.secretProjectSave(
        project: rs.SecretProjectDto(id: '', name: name),
      );
      await secretStore.reload();
      if (mounted) setState(() => _project = made.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _edit(rs.SecretDto? secret) =>
      unawaited(showSheetOf<void>(context, (_) => _SecretSheet(secret, project: secret == null ? _project : secret.project, env: _env), mayDismiss: false));

  Widget _rows(List<rs.SecretDto> secrets) => RowCard([
    for (final secret in secrets)
      _SecretRow(secret, value: _shown[secret.id], onSee: () => unawaited(_see(secret)), onCopy: () => unawaited(_copy(secret)), onTap: () => _edit(secret)),
  ]);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: secretStore,
    builder: (context, _) {
      final l = Look.of(context);
      if (!_picked && secretStore.loaded) {
        _picked = true;
        _project = secretStore.projects.firstOrNull?.id;
      }
      final project = secretStore.project(_project);
      final own = project == null ? const <rs.SecretDto>[] : ([...secretStore.inProject(project.id, _env)]..sort((a, b) => a.name.compareTo(b.name)));
      final everywhere = [...secretStore.everywhere]..sort((a, b) => a.name.compareTo(b.name));
      return PhonePage(
        title: 'Secrets',
        onPull: secretStore.reload,
        end: RoundButton(PhIcon.plus, label: 'New secret', onTap: () => _edit(null)),
        children: [
          Builder(
            builder: (at) => RowCard([
              ListRow(
                icon: project == null ? PhIcon.globe : PhIcon.folder,
                title: project?.name ?? 'Everywhere',
                sub: project == null ? 'For every project' : null,
                end: Ph(PhIcon.caretUpDown, size: 16, color: l.t2),
                onTap: () => _pickProject(at),
              ),
            ]),
          ),
          if (project != null) _Envs(_env, onPick: (env) => setState(() => _env = env)),
          if (project != null)
            own.isEmpty
                ? NothingYet(
                    PhIcon.lockKey,
                    'Nothing for ${envLabel(_env)}',
                    'Keep keys and passwords here. Scripts and agents use them by name, and never see the value.',
                    action: 'New Secret',
                    onAction: () => _edit(null),
                  )
                : _rows(own),
          if (everywhere.isNotEmpty)
            project == null ? _rows(everywhere) : Part('From Everywhere', _rows(everywhere))
          else if (project == null)
            NothingYet(
              PhIcon.lockKey,
              'No secrets yet',
              'Keep keys and passwords here. Scripts and agents use them by name, and never see the value.',
              action: 'New Secret',
              onAction: () => _edit(null),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text(
              'A value hides again after 30 seconds, and a copied one leaves the clipboard then.',
              textAlign: TextAlign.center,
              style: sys(14, l.t2, line: 19),
            ),
          ),
        ],
      );
    },
  );
}

/// Development, staging or production.
class _Envs extends StatelessWidget {
  const _Envs(this.env, {required this.onPick});
  final String env;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return CupertinoSlidingSegmentedControl<String>(
      groupValue: env,
      backgroundColor: l.fill,
      thumbColor: l.dark ? const Color(0xFF6A6B73) : const Color(0xFFFFFFFF),
      padding: const EdgeInsets.all(3),
      onValueChanged: (picked) => onPick(picked!),
      children: {
        for (final one in environments)
          one: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Text(
              envLabel(one),
              maxLines: 1,
              textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
              style: sys(15, l.tx, weight: one == env ? FontWeight.w600 : FontWeight.w400, line: 20),
            ),
          ),
      },
    );
  }
}

class _SecretRow extends StatelessWidget {
  const _SecretRow(this.secret, {required this.value, required this.onSee, required this.onCopy, required this.onTap});
  final rs.SecretDto secret;
  final String? value;
  final VoidCallback onSee, onCopy, onTap;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    Widget sign(PhIcon icon, String says, VoidCallback onTap) => Tap(
      label: says,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 44,
        child: Center(child: Ph(icon, size: 21, color: l.tx)),
      ),
    );
    return Row(
      children: [
        Expanded(
          child: Tap(
            onTap: onTap,
            scale: .985,
            child: Container(
              constraints: const BoxConstraints(minHeight: 54),
              padding: const EdgeInsets.fromLTRB(12, 7, 4, 7),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    secret.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: mono(14, l.tx, weight: FontWeight.w600, line: 20),
                  ),
                  Text(value ?? '••••••••••••', maxLines: value == null ? 1 : 6, overflow: TextOverflow.ellipsis, style: mono(13, l.t2, line: 19)),
                ],
              ),
            ),
          ),
        ),
        sign(value == null ? PhIcon.eye : PhIcon.eyeSlash, '${value == null ? 'Show' : 'Hide'} ${secret.name}', onSee),
        sign(PhIcon.copy, 'Copy ${secret.name}', onCopy),
        const SizedBox(width: 6),
      ],
    );
  }
}

/// Makes a secret, or changes one. Its value never shows here: a new one is
/// typed over it.
class _SecretSheet extends StatefulWidget {
  const _SecretSheet(this.secret, {required this.project, required this.env});
  final rs.SecretDto? secret;
  final String? project;
  final String env;

  @override
  State<_SecretSheet> createState() => _SecretSheetState();
}

class _SecretSheetState extends State<_SecretSheet> {
  late final _name = TextEditingController(text: widget.secret?.name);
  late final _value = TextEditingController();
  late final _note = TextEditingController(text: widget.secret?.note);
  late List<String> _envs = widget.secret?.envs ?? [widget.env];
  late bool _agents = widget.secret?.agents ?? false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name.addListener(_redraw);
    _value.addListener(_redraw);
  }

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    _note.dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  Future<void> _save() async {
    setState(() => _saving = true);
    final had = widget.secret;
    try {
      await rs.secretSave(
        secret: rs.SecretDto(
          id: had?.id ?? '',
          name: _name.text.trim(),
          project: widget.project,
          envs: widget.project == null ? const [] : _envs,
          note: _note.text.trim(),
          remindAt: had?.remindAt,
          agents: _agents,
          createdAt: had?.createdAt ?? 0,
          updatedAt: had?.updatedAt ?? 0,
        ),
        value: _value.text.isEmpty ? null : _value.text,
      );
      await secretStore.reload();
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final yes = await askSheet(
      context,
      title: 'Delete ${widget.secret!.name}?',
      text: 'It goes from all your devices, and scripts that use it stop working.',
      yes: 'Delete',
      danger: true,
    );
    if (!yes) return;
    try {
      await rs.secretDelete(id: widget.secret!.id);
      await secretStore.reload();
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final had = widget.secret;
    final ready = _name.text.trim().isNotEmpty && (had != null || _value.text.isNotEmpty) && (widget.project == null || _envs.isNotEmpty);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          had?.name ?? 'New Secret',
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
        ),
        const SizedBox(height: 4),
        Text(
          widget.project == null ? 'For every project' : 'In ${secretStore.project(widget.project)?.name ?? 'this project'}',
          textAlign: TextAlign.center,
          style: sys(16, l.t2, line: 21),
        ),
        const SizedBox(height: 14),
        RowCard([
          FieldRow('Name', _name, hint: 'DATABASE_URL', code: true),
          FieldRow('Value', _value, hint: had == null ? 'Paste or type it' : 'As it is', secret: true),
          FieldRow('Note', _note, hint: 'What it is for', next: false),
        ]),
        const SizedBox(height: 10),
        RowCard([
          if (widget.project != null)
            for (final env in environments)
              SwitchRow(
                envLabel(env),
                on: _envs.contains(env),
                onChanged: (on) => setState(() => _envs = on ? [..._envs, env] : [..._envs.where((one) => one != env)]),
              ),
          SwitchRow('Agents may ask for it', sub: 'You are asked each time', on: _agents, onChanged: (on) => setState(() => _agents = on)),
        ]),
        const SizedBox(height: 14),
        SolidButton('Save', main: true, busy: _saving, onTap: ready ? () => unawaited(_save()) : null),
        const SizedBox(height: 8),
        if (had != null) SolidButton('Delete Secret', onTap: () => unawaited(_delete())) else SolidButton('Cancel', onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}
