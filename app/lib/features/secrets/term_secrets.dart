import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/secrets.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../terminal/term_controller.dart';
import '../terminal/term_tab.dart';
import 'secret_sheets.dart';
import 'secrets_model.dart';

/// The toolbar button of a terminal tab: what is loaded in the terminal in
/// front, like "wren · Production", or a key to load some.
class TermSecretsButton extends StatelessWidget {
  const TermSecretsButton({super.key, required this.tab});
  final TermTab tab;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([tab, secretStore, core.vault]),
      builder: (context, _) {
        final term = tab.pane;
        // PowerShell has no hooks for this yet.
        if (term.replay || (os.isWindows && term.local)) return const SizedBox.shrink();
        final from = secretStore.loadedFrom(term.id);
        void open(BuildContext anchor) {
          final box = anchor.findRenderObject() as RenderBox?;
          if (box == null) return;
          final rect = box.localToGlobal(Offset.zero) & box.size;
          showPopover<void>(context, anchor: rect, width: 316, builder: (_) => TermSecretsPanel(term: term));
        }

        if (from == null) {
          return Builder(
            builder: (context) => WIconButton(
              icon: LucideIcons300.keyRound,
              label: 'Load secrets into this terminal',
              size: 30,
              iconSize: 14,
              onTap: () => open(context),
            ),
          );
        }
        final t = context.tk;
        return Builder(
          builder: (context) => Pressable(
            onTap: () => open(context),
            radius: 7,
            label: 'Secrets in this terminal',
            builder: (context, s) => AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(color: s.hovered ? t.f3 : t.f2, borderRadius: rounded(7)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(LucideIcons300.keyRound, size: 13, color: t.tx),
                  const SizedBox(width: 6),
                  Text(secretStore.labelFor(from.project, from.env), style: t.small.copyWith(color: t.tx)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// What a terminal has loaded, and what to load: a project, an
/// environment, and which of its names.
class TermSecretsPanel extends StatefulWidget {
  const TermSecretsPanel({super.key, required this.term});
  final TermController term;

  @override
  State<TermSecretsPanel> createState() => _TermSecretsPanelState();
}

class _TermSecretsPanelState extends State<TermSecretsPanel> {
  late String? _project;
  late String _env;
  final Set<String> _skip = {};
  bool _busy = false;
  String? _error;

  static const _short = {'development': 'Dev', 'staging': 'Staging', 'production': 'Prod'};

  @override
  void initState() {
    super.initState();
    final from = secretStore.loadedFrom(widget.term.id);
    final folder = secretStore.folderOf(widget.term);
    final here = folder == null ? null : secretStore.projectAt(folder);
    _project = from != null ? from.project : here?.id;
    _env = from?.env ?? here?.auto ?? 'development';
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await secretStore.load(widget.term, project: _project, env: _project == null ? null : _env, skip: [..._skip]);
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = sayError(e);
        });
      }
    }
  }

  void _unload() {
    try {
      secretStore.unload(widget.term);
      Navigator.of(context).pop();
    } on Object catch (e) {
      setState(() => _error = sayError(e));
    }
  }

  Future<void> _setAuto(rs.SecretProjectDto p, bool on) async {
    try {
      await rs.secretProjectSave(
        project: rs.SecretProjectDto(id: p.id, name: p.name, folder: p.folder, auto: on ? _env : null),
      );
      await secretStore.reload();
    } on Object catch (e) {
      setState(() => _error = sayError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([secretStore, core.vault]),
      builder: (context, _) {
        final store = secretStore;
        final loaded = store.loadedFrom(widget.term.id);
        final count = store.loadedNames(widget.term.id).length;
        final project = store.project(_project);
        final names = store.namesFor(project?.id, project == null ? null : _env);
        final shown = names.take(5).toList();
        final same = loaded != null && loaded.project == project?.id && loaded.env == (project == null ? null : _env);
        return PopPanel(
          radius: 12,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Secrets in this terminal', style: t.bodyStrong)),
                    if (count > 0) Text('$count loaded', style: t.caption),
                  ],
                ),
                const SizedBox(height: 10),
                if (!core.vault.unlocked) ...[
                  Text('Unlock Somme to load secrets.', style: t.small),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: WButton(
                      label: 'Unlock…',
                      primary: true,
                      onTap: () {
                        Navigator.of(context).pop();
                        core.work.go(Section.secrets);
                      },
                    ),
                  ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: WSelect<String?>(
                          value: project?.id,
                          height: 26,
                          choices: [const Choice(null, 'Everywhere'), for (final p in store.projects) Choice(p.id, p.name)],
                          onChanged: (v) => setState(() {
                            _project = v;
                            _skip.clear();
                            final auto = store.project(v)?.auto;
                            if (auto != null) _env = auto;
                          }),
                        ),
                      ),
                      if (project != null) ...[
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 156,
                          child: Segmented(
                            items: [for (final env in environments) _short[env]!],
                            index: environments.indexOf(_env),
                            onChanged: (i) => setState(() {
                              _env = environments[i];
                              _skip.clear();
                            }),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: t.f1, borderRadius: rounded(8)),
                    child: names.isEmpty
                        ? SizedBox(
                            height: 28,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text('No secrets here yet.', style: t.small),
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final name in shown)
                                SizedBox(
                                  height: 24,
                                  child: WCheck(
                                    value: !_skip.contains(name),
                                    label: name,
                                    onChanged: (v) => setState(() => v ? _skip.remove(name) : _skip.add(name)),
                                  ),
                                ),
                              if (names.length > shown.length)
                                SizedBox(
                                  height: 24,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text('and ${names.length - shown.length} more', style: t.small),
                                  ),
                                ),
                            ],
                          ),
                  ),
                  if (project?.folder case final folder?) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        WSwitch(
                          value: project!.auto == _env,
                          label: 'Load by itself in $folder',
                          onChanged: (on) => _setAuto(project, on),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('Load by itself in $folder', style: t.small.copyWith(color: t.tx), overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    'Set for this shell only. Never written to history or to a file. Values are hidden in what the terminal prints.',
                    style: t.caption,
                  ),
                  if (_error != null) ...[const SizedBox(height: 8), Text(_error!, style: t.small.copyWith(color: t.bad))],
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (loaded != null) ...[WButton(label: 'Unload', onTap: _busy ? null : _unload), const SizedBox(width: 8)],
                      WButton(
                        label: same ? 'Load Again' : 'Load',
                        primary: true,
                        onTap: _busy || names.length == _skip.length ? null : _load,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Over a terminal, after a token was pasted: offers to keep it.
class SpotBanner extends StatelessWidget {
  const SpotBanner({super.key, required this.term});
  final TermController term;

  void _save(BuildContext context, rs.SpottedDto found) {
    term.spotted.value = null;
    final folder = secretStore.folderOf(term);
    final from = secretStore.loadedFrom(term.id);
    final project = from?.project ?? (folder == null ? null : secretStore.projectAt(folder)?.id);
    final env = from?.env ?? secretStore.project(project)?.auto ?? (project == null ? null : 'development');
    showSheet<void>(context, width: 540, builder: (_) => SecretSheet(project: project, env: env, name: found.name, value: found.value));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ValueListenableBuilder(
      valueListenable: term.spotted,
      builder: (context, found, _) => found == null
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(top: 5),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: PopPanel(
                  radius: 9,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 7, 7, 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(LucideIcons300.keyRound, size: 14, color: t.t2),
                        const SizedBox(width: 9),
                        Flexible(
                          child: Text('That looks like ${found.kind}. Keep it in Secrets?', style: t.small.copyWith(color: t.tx)),
                        ),
                        const SizedBox(width: 10),
                        WButton(label: 'Not Now', onTap: () => secretStore.notNow(term)),
                        const SizedBox(width: 6),
                        WButton(label: 'Save as Secret…', primary: true, onTap: () => _save(context, found)),
                      ],
                    ),
                  ),
                ),
              ).rise(0),
            ),
    );
  }
}
