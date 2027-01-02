import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart';
import '../../src/rust/api/data.dart' as data;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/host_icon.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import 'common.dart';

/// Commands saved to run again: in a terminal, or on many hosts at once.
class SnippetsPage extends StatefulWidget {
  const SnippetsPage({super.key});

  @override
  State<SnippetsPage> createState() => _SnippetsPageState();
}

class _SnippetsPageState extends State<SnippetsPage> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _delete(data.SnippetDto s) async {
    if (!await confirm(
      context,
      title: 'Delete "${s.label}"?',
      text: 'Hosts that run it on connect will stop running it. This cannot be undone.',
      action: 'Delete',
    )) {
      return;
    }
    try {
      await data.snippetDelete(id: s.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  /// Runs the snippet in a terminal picked from a menu.
  void _run(BuildContext anchor, data.SnippetDto s) {
    final work = core.work;
    showPopMenuBelow(
      anchor,
      alignRight: true,
      width: 220,
      items: [
        for (final tab in work.termTabs)
          MenuEntry(
            tab.title,
            icon: tab.pane.local ? LucideIcons300.terminal : LucideIcons300.server,
            onTap: () {
              tab.pane.run(s.script);
              work.show(tab);
            },
          ),
        if (work.termTabs.isNotEmpty) MenuEntry.divider,
        MenuEntry(
          'New terminal',
          icon: LucideIcons300.plus,
          onTap: () {
            final made = work.openLocal()?.pane;
            // Give the new shell a moment to reach its prompt.
            if (made != null) Future<void>.delayed(const Duration(milliseconds: 700), () => made.run(s.script));
          },
        ),
      ],
    );
  }

  /// Puts the snippet where typing goes in the terminal used last, and
  /// does not run it.
  void _paste(data.SnippetDto s) {
    final tab = core.work.last;
    if (tab == null) {
      core.notes.show('No terminal open. Connect to a host or open a local terminal first.', bad: true);
      return;
    }
    core.work.show(tab);
    tab.pane.insert(s.script);
  }

  void _copy(data.SnippetDto s) {
    Clipboard.setData(ClipboardData(text: s.script));
    core.notes.show('Snippet copied');
  }

  void _more(BuildContext anchor, data.SnippetDto s) => showPopMenuBelow(
    anchor,
    alignRight: true,
    width: 216,
    items: [
      MenuEntry('Run in terminal', icon: LucideIcons300.play, onTap: () => core.work.runInLast(s.script)),
      MenuEntry('Paste into terminal', icon: LucideIcons300.clipboardPaste, onTap: () => _paste(s)),
      MenuEntry(
        'Run on hosts…',
        icon: LucideIcons300.server,
        onTap: () => showSheet<void>(context, width: 460, builder: (_) => _HostPicker(s)),
      ),
      MenuEntry('Copy', icon: LucideIcons300.copy, onTap: () => _copy(s)),
      MenuEntry.divider,
      MenuEntry('Delete', icon: LucideIcons300.trash2, danger: true, onTap: () => _delete(s)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    void edit(data.SnippetDto? s) => showSheet<void>(context, width: 520, builder: (_) => _SnippetSheet(s));
    return ListenableBuilder(
      listenable: core.library,
      builder: (context, _) {
        final lib = core.library;
        final q = _search.text.trim().toLowerCase();
        final shown = [
          for (final s in lib.snippets)
            if (q.isEmpty || s.label.toLowerCase().contains(q) || s.script.toLowerCase().contains(q)) s,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Snippets',
              actions: [
                WButton(label: 'New snippet', icon: LucideIcons300.plus, primary: true, height: 28, onTap: () => edit(null)),
                PageSearch(controller: _search, hint: 'Search snippets'),
              ],
            ),
            Expanded(
              child: !lib.loaded
                  ? const SizedBox.shrink()
                  : lib.snippets.isEmpty
                  ? EmptyState(
                      icon: LucideIcons300.squareTerminal,
                      title: 'No snippets yet',
                      text: 'Save commands you type often. Run them in a terminal, on many hosts at once, or every time you connect to a host.',
                      actions: [WButton(label: 'New snippet', primary: true, height: 28, onTap: () => edit(null))],
                    )
                  : shown.isEmpty
                  ? const Align(alignment: Alignment.topLeft, child: NoMatch('No snippets match.'))
                  : ColumnList(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                      children: [
                        RowCard(
                          indent: 55,
                          children: [
                            for (final s in shown)
                              ItemRow(
                                key: ValueKey(s.id),
                                icon: LucideIcons300.squareTerminal,
                                title: s.label,
                                text: s.script.trim().split('\n').first,
                                mono: true,
                                onTap: () => edit(s),
                                actions: [
                                  Builder(
                                    builder: (context) => WIconButton(
                                      icon: LucideIcons300.play,
                                      label: 'Run in a terminal',
                                      size: 26,
                                      iconSize: 14,
                                      onTap: () => _run(context, s),
                                    ),
                                  ),
                                  Builder(
                                    builder: (context) =>
                                        WIconButton(icon: LucideIcons300.ellipsis, label: 'More', size: 26, iconSize: 14, onTap: () => _more(context, s)),
                                  ),
                                ],
                              ),
                          ],
                        ).rise(),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// Picks the hosts to run a snippet on. Each one opens in a tab of its own.
class _HostPicker extends StatefulWidget {
  const _HostPicker(this.snippet);
  final data.SnippetDto snippet;

  @override
  State<_HostPicker> createState() => _HostPickerState();
}

class _HostPickerState extends State<_HostPicker> {
  final _search = TextEditingController();
  final _chosen = <String>{};

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    // The order of the saved hosts, so the tabs open in an order that
    // makes sense.
    final hosts = [
      for (final h in core.library.sshHosts)
        if (_chosen.contains(h.id)) h,
    ];
    if (hosts.isEmpty) return;
    Navigator.of(context).pop();
    final script = widget.snippet.script;
    for (final host in hosts) {
      // Connecting may first ask for a user name.
      final tab = await core.work.connect(host);
      tab?.pane.runWhenConnected(script);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final q = _search.text.trim();
    final hosts = [
      for (final h in core.library.sshHosts)
        if (q.isEmpty || hostMatches(h, q)) h,
    ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    final count = _chosen.length;
    return SheetBody(
      title: 'Run ${widget.snippet.label} on…',
      action: 'Run',
      onAction: count == 0 ? null : _go,
      children: [
        WField(
          controller: _search,
          hint: 'Search hosts',
          autofocus: true,
          height: 30,
          radius: 8,
          padding: const EdgeInsets.only(left: 9, right: 6),
          leading: AppIcon(LucideIcons300.search, size: 14, color: t.t2),
        ),
        const SizedBox(height: 10),
        if (hosts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('No hosts.', style: t.small),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 300),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final h in hosts)
                  _PickRow(
                    key: ValueKey(h.id),
                    host: h,
                    on: _chosen.contains(h.id),
                    onTap: () => setState(() {
                      if (!_chosen.remove(h.id)) _chosen.add(h.id);
                    }),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        Text(switch (count) {
          0 => 'Pick at least one host. Each one opens in a new tab.',
          1 => '1 host picked.',
          _ => '$count hosts picked.',
        }, style: t.small),
      ],
    );
  }
}

/// One host in the list to pick from, with a check box.
class _PickRow extends StatelessWidget {
  const _PickRow({super.key, required this.host, required this.on, required this.onTap});
  final data.HostDto host;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final user = core.library.userOf(host);
    return Pressable(
      onTap: onTap,
      radius: 7,
      selected: on,
      label: host.label,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(color: s.hovered ? t.f1 : t.f1.withValues(alpha: 0), borderRadius: rounded(7)),
        child: Row(
          children: [
            AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: on ? t.accent : t.f1,
                borderRadius: rounded(4.5),
                border: Border.all(color: on ? t.accent : t.line2, width: on ? 0 : 1),
              ),
              child: on ? AppIcon(LucideIcons300.check, size: 12, tint: false, color: t.onAccent) : null,
            ),
            const SizedBox(width: 10),
            HostGlyph(host, size: 14),
            const SizedBox(width: 8),
            Flexible(
              child: Text(host.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${user == null ? '' : '$user@'}${host.address}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: t.caption,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SnippetSheet extends StatefulWidget {
  const _SnippetSheet(this.snippet);
  final data.SnippetDto? snippet;

  @override
  State<_SnippetSheet> createState() => _SnippetSheetState();
}

class _SnippetSheetState extends State<_SnippetSheet> with SheetWork {
  late final _label = TextEditingController(text: widget.snippet?.label ?? '');
  late final _script = TextEditingController(text: widget.snippet?.script ?? '');

  @override
  void dispose() {
    _label.dispose();
    _script.dispose();
    super.dispose();
  }

  void _go() => run(() async {
    if (_script.text.trim().isEmpty) throw StateError('Type the command to save.');
    final label = _label.text.trim();
    await data.snippetSave(id: widget.snippet?.id, label: label.isEmpty ? _script.text.trim().split('\n').first : label, script: _script.text);
  });

  @override
  Widget build(BuildContext context) => SheetBody(
    title: widget.snippet == null ? 'New snippet' : 'Edit snippet',
    action: busy ? 'Saving' : 'Save',
    onAction: _go,
    busy: busy,
    error: error,
    children: [
      FieldLabel('Name', child: formField(_label, hint: 'Restart nginx', autofocus: true)),
      const SizedBox(height: 12),
      FieldLabel('Commands', child: formField(_script, hint: 'sudo systemctl restart nginx', mono: true, lines: 9)),
    ],
  );
}
