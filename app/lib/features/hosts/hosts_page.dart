import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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
import '../../widgets/surfaces.dart';
import '../library/common.dart';
import 'host_editor.dart';

/// Saved servers, in groups that open like folders. A click connects.
class HostsPage extends StatefulWidget {
  const HostsPage({super.key});

  @override
  State<HostsPage> createState() => _HostsPageState();
}

class _HostsPageState extends State<HostsPage> {
  final _search = TextEditingController();

  /// The group being looked at. Null is the top level.
  String? _group;

  /// Only hosts with this tag show. Null shows them all.
  String? _tag;

  /// The host being edited, or a new one. Null when the editor is shut.
  HostEdit? _edit;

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

  String get _query => _search.text.trim();

  /// The group a host is in. A group that is gone counts as none.
  String? _groupOf(data.HostDto h) => core.library.groups.any((g) => g.id == h.groupId) ? h.groupId : null;

  /// The hosts to show: all that fit the search, or all with the picked
  /// tag, or the ones in the group being looked at.
  List<data.HostDto> _visibleHosts() {
    final q = _query;
    final hosts = [
      for (final h in core.library.hosts)
        if (q.isNotEmpty ? hostMatches(h, q) : (_tag != null || _groupOf(h) == _group))
          if (_tag == null || h.tags.contains(_tag)) h,
    ];
    return hosts..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  }

  /// The groups right inside the one being looked at. A search or a tag
  /// looks through every group, so none show then.
  List<data.GroupDto> _visibleGroups() {
    if (_query.isNotEmpty || _tag != null) return const [];
    final groups = [
      for (final g in core.library.groups)
        if (_parentOf(g) == _group) g,
    ];
    return groups..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// The group a group is inside. One that is gone counts as the top level.
  String? _parentOf(data.GroupDto g) => core.library.groups.any((p) => p.id == g.parentId && p.id != g.id) ? g.parentId : null;

  void _newHost() => setState(() => _edit = HostEdit(null, group: _group));

  /// Enter in the search box: opens the first host shown, or connects to
  /// what was typed.
  void _connectFirst() {
    final hosts = _visibleHosts();
    if (hosts.isNotEmpty) {
      core.work.openHost(hosts.first);
      return;
    }
    _quickConnect();
  }

  /// Saves `user@host:port` as a host in the group being looked at, then
  /// connects to it.
  Future<void> _quickConnect() async {
    final text = _query;
    if (text.isEmpty || data.quickTarget(text: text) == null) return;
    try {
      final host = await data.hostQuickSave(text: text, groupId: _group);
      if (mounted) _search.clear();
      core.work.openHost(host);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  Future<void> _import() async {
    try {
      final n = await data.importSshConfig();
      core.notes.show(n == 0 ? 'No new hosts found in ~/.ssh/config' : 'Imported $n ${n == 1 ? 'host' : 'hosts'} from ~/.ssh/config');
    } on Object catch (e) {
      core.notes.show('Import failed: ${sayError(e)}', bad: true);
    }
  }

  Future<void> _delete(data.HostDto h) async {
    final yes = await confirm(
      context,
      title: 'Delete "${h.label}"?',
      text: 'Its port forwarding rules are deleted too. This cannot be undone.',
      action: 'Delete',
    );
    if (!yes) return;
    try {
      await data.hostDelete(id: h.id);
      if (_edit?.host?.id == h.id) setState(() => _edit = null);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _editGroup(data.GroupDto? group) => showSheet<void>(
    context,
    builder: (_) => _GroupSheet(group: group, inside: group == null ? _group : _parentOf(group)),
  );

  Future<void> _deleteGroup(data.GroupDto g) async {
    final yes = await confirm(context, title: 'Delete group "${g.name}"?', text: 'Hosts inside it are kept and moved out of the group.', action: 'Delete');
    if (!yes) return;
    try {
      if (_group == g.id) setState(() => _group = _parentOf(g));
      await data.groupDelete(id: g.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  List<MenuEntry> _hostMenu(data.HostDto h) => [
    // An FTP server has files only.
    if (!h.isFtp) MenuEntry('Connect', icon: LucideIcons300.play, onTap: () => core.work.openHost(h)),
    // Root's shell there: the server's sudo asks for the password in the terminal.
    if (!h.isFtp) MenuEntry('Open as Root', icon: LucideIcons300.shield, onTap: () => core.work.openHostRoot(h)),
    MenuEntry('Open files', icon: LucideIcons300.folderTree, onTap: () => core.work.openFiles(h)),
    MenuEntry('Edit', icon: LucideIcons300.pencil, onTap: () => setState(() => _edit = HostEdit(h))),
    MenuEntry('Duplicate', icon: LucideIcons300.copy, onTap: () => setState(() => _edit = HostEdit.copyOf(h))),
    MenuEntry.divider,
    MenuEntry('Delete', icon: LucideIcons300.trash2, danger: true, onTap: () => _delete(h)),
  ];

  List<MenuEntry> _groupMenu(data.GroupDto g) => [
    MenuEntry('Rename', icon: LucideIcons300.pencil, onTap: () => _editGroup(g)),
    MenuEntry('Delete', icon: LucideIcons300.trash2, danger: true, onTap: () => _deleteGroup(g)),
  ];

  void _more(BuildContext anchor) => showPopMenuBelow(
    anchor,
    alignRight: true,
    width: 216,
    items: [
      MenuEntry('New group', icon: LucideIcons300.folderPlus, onTap: () => _editGroup(null)),
      MenuEntry('Import ~/.ssh/config', icon: LucideIcons300.fileInput, onTap: _import),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: core.library,
      builder: (context, _) {
        final lib = core.library;
        // The group or tag being looked at may be gone: deleted here, or on
        // another device.
        if (_group != null && !lib.groups.any((g) => g.id == _group)) _group = null;
        if (_tag != null && !lib.hosts.any((h) => h.tags.contains(_tag))) _tag = null;
        return Stack(
          fit: StackFit.expand,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  title: 'Hosts',
                  actions: [
                    // The main action last, at the edge, as Mac toolbars have it.
                    Builder(
                      builder: (context) => WIconButton(icon: LucideIcons300.ellipsis, label: 'More', onTap: () => _more(context)),
                    ),
                    WButton(label: 'New host', icon: LucideIcons300.plus, primary: true, height: 28, onTap: _newHost),
                    // The search field last, at the far right, as Mac toolbars have it.
                    PageSearch(controller: _search, hint: 'Search hosts or type user@host to connect', onSubmitted: (_) => _connectFirst()),
                  ],
                ),
                if (lib.loaded)
                  _Filters(
                    group: _group,
                    tag: _tag,
                    onGroup: (id) => setState(() {
                      _group = id;
                      _tag = null;
                    }),
                    onTag: (tag) => setState(() => _tag = tag),
                  ),
                Expanded(child: !lib.loaded ? const SizedBox.shrink() : _body(context)),
              ],
            ),
            // The editor slides in from the right, over the list.
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: 356,
              child: IgnorePointer(
                ignoring: _edit == null,
                child: AnimatedSlide(
                  offset: _edit == null ? const Offset(1.06, 0) : Offset.zero,
                  duration: Motion.slide,
                  curve: Motion.smooth,
                  child: AnimatedOpacity(
                    opacity: _edit == null ? 0 : 1,
                    duration: Motion.medium,
                    curve: Motion.smooth,
                    child: _edit == null
                        ? const SizedBox.shrink()
                        : HostEditor(
                            key: ValueKey(_edit),
                            edit: _edit!,
                            onClose: () => setState(() => _edit = null),
                            onDelete: _edit!.host == null ? null : () => _delete(_edit!.host!),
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

  Widget _body(BuildContext context) {
    final t = context.tk;
    final lib = core.library;
    final q = _query;
    final hosts = _visibleHosts();
    final groups = _visibleGroups();
    // Typed text that is no saved host may be a server to connect to.
    final quick = q.isNotEmpty && hosts.isEmpty ? data.quickTarget(text: q) : null;
    if (lib.hosts.isEmpty && groups.isEmpty && quick == null) {
      return EmptyState(
        icon: LucideIcons300.server,
        title: 'No hosts yet',
        text: 'Add a server to connect to, or import the hosts from your ~/.ssh/config.',
        actions: [
          WButton(label: 'Import ~/.ssh/config', height: 28, onTap: _import),
          WButton(label: 'New host', icon: LucideIcons300.plus, primary: true, height: 28, onTap: _newHost),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final columns = ((box.maxWidth - 8 + gap) / (248 + gap)).floor().clamp(1, 6);
        var n = 0;
        Widget title(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
          child: Text(text, style: t.captionStrong),
        );
        return ListView(
          // Going into a group or picking a tag brings the cards in again.
          key: ValueKey('$_group|$_tag'),
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
          children: [
            if (quick != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _Card(
                  label: 'Connect to ${quick.user == null ? '' : '${quick.user}@'}${quick.address}:${quick.port}',
                  tile: const GlyphTile(icon: LucideIcons300.zap, size: 36, iconSize: 16),
                  title: 'Connect to ${quick.user == null ? '' : '${quick.user}@'}${quick.address}:${quick.port}',
                  text: 'Press Enter. The host is saved so you can reuse it.',
                  onTap: _quickConnect,
                ).rise(),
              ),
            if (groups.isNotEmpty) ...[
              title('Groups'),
              ..._rows(
                [
                  for (final g in groups)
                    _Card(
                      key: ValueKey('group ${g.id}'),
                      label: 'Open the group ${g.name}',
                      tile: const GlyphTile(icon: LucideIcons300.folder, size: 36, iconSize: 16),
                      title: g.name,
                      text: _count(lib.hosts.where((h) => h.groupId == g.id).length),
                      onTap: () => setState(() => _group = g.id),
                      menu: () => _groupMenu(g),
                    ).rise((n++).clamp(0, 14)),
                ],
                columns,
                gap,
              ),
              const SizedBox(height: 10),
            ],
            if (hosts.isNotEmpty) ...[
              title('Hosts'),
              ..._rows(
                [
                  for (final h in hosts)
                    _Card(
                      key: ValueKey('host ${h.id}'),
                      label: h.isFtp ? 'Open files on ${h.label}' : 'Connect to ${h.label}',
                      tile: HostTile(h, size: 36),
                      title: h.label,
                      text: _where(h),
                      tags: h.tags.take(4).toList(),
                      onTap: () => core.work.openHost(h),
                      onEdit: () => setState(() => _edit = HostEdit(h)),
                      menu: () => _hostMenu(h),
                    ).rise((n++).clamp(0, 14)),
                ],
                columns,
                gap,
              ),
            ] else if (quick == null)
              NoMatch(q.isEmpty ? 'No hosts here.' : 'No hosts match.'),
          ],
        );
      },
    );
  }

  static String _count(int n) => n == 1 ? '1 host' : '$n hosts';

  static String _where(data.HostDto h) {
    final user = core.library.userOf(h);
    final usual = switch (h.protocol) {
      'ftp' || 'ftps' => 21,
      'ftps-implicit' => 990,
      _ => 22,
    };
    final where = '${user == null ? '' : '$user@'}${h.address}${h.port == usual ? '' : ':${h.port}'}';
    return h.isFtp ? '${h.protocolName} · $where' : where;
  }

  /// Lays cards out in rows of [columns]. The cards of a row are as tall as
  /// its tallest, so a host with tags does not make the row uneven.
  static List<Widget> _rows(List<Widget> cards, int columns, double gap) => [
    for (var i = 0; i < cards.length; i += columns)
      Padding(
        padding: EdgeInsets.only(bottom: gap),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = 0; j < columns; j++) ...[
                if (j > 0) SizedBox(width: gap),
                Expanded(child: i + j < cards.length ? cards[i + j] : const SizedBox.shrink()),
              ],
            ],
          ),
        ),
      ),
  ];
}

/// Where the list is, as a path of groups to click, and the tags to
/// narrow it down by.
class _Filters extends StatelessWidget {
  const _Filters({required this.group, required this.tag, required this.onGroup, required this.onTag});
  final String? group, tag;
  final ValueChanged<String?> onGroup, onTag;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final lib = core.library;
    final byId = {for (final g in lib.groups) g.id: g};
    final chain = <data.GroupDto>[];
    String? at = group;
    while (at != null && chain.length <= 16) {
      final g = byId[at];
      if (g == null) break;
      chain.insert(0, g);
      at = g.parentId;
    }
    final tags = {for (final h in lib.hosts) ...h.tags}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Wrap(
        spacing: 2,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _Chip(label: 'All hosts', on: chain.isEmpty && tag == null, onTap: () => onGroup(null)),
          for (final (i, g) in chain.indexed) ...[
            AppIcon(LucideIcons300.chevronRight, size: 13, color: t.t3),
            _Chip(label: g.name, on: i == chain.length - 1 && tag == null, onTap: () => onGroup(g.id)),
          ],
          if (tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SizedBox(width: 1, height: 14, child: ColoredBox(color: t.line2)),
            ),
          for (final name in tags) _Chip(label: name, icon: LucideIcons300.tag, on: tag == name, accent: true, onTap: () => onTag(tag == name ? null : name)),
        ],
      ),
    );
  }
}

/// A small button in the row over the list: a group to go to, or a tag.
class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.on, required this.onTap, this.icon, this.accent = false});
  final String label;
  final IconData? icon;
  final bool on;

  /// A picked tag takes the accent color. A group being looked at does not.
  final bool accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Pressable(
      onTap: onTap,
      radius: 6,
      selected: on,
      builder: (context, s) {
        final tint = on && accent;
        final color = tint ? t.accentText : (on || s.hovered ? t.tx : t.t2);
        return AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: tint ? t.accent.withValues(alpha: .2) : (on ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0))),
            borderRadius: rounded(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[AppIcon(icon, size: 12, color: color), const SizedBox(width: 5)],
              Text(label, style: t.small.copyWith(color: color, height: 1.2)),
            ],
          ),
        );
      },
    );
  }
}

/// One card in the grid: a host, a group, or the offer to connect to what
/// was typed.
class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.label,
    required this.tile,
    required this.title,
    required this.text,
    required this.onTap,
    this.tags = const [],
    this.onEdit,
    this.menu,
  });
  final String label, title, text;
  final Widget tile;
  final List<String> tags;
  final VoidCallback onTap;
  final VoidCallback? onEdit;

  /// What a right click and the "more" button offer.
  final List<MenuEntry> Function()? menu;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Listener(
      onPointerDown: (e) {
        if (menu != null && e.buttons & kSecondaryMouseButton != 0) showPopMenu(context, at: e.position, items: menu!());
      },
      child: Pressable(
        onTap: onTap,
        pressScale: .985,
        radius: 12,
        label: label,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.fromLTRB(11, 9, 8, 9),
          decoration: BoxDecoration(
            color: s.hovered ? Color.alphaBlend(t.f1, t.card) : t.card,
            borderRadius: rounded(12),
            border: Border.all(color: s.hovered ? t.line2 : t.cardRim, width: .5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: s.hovered ? (t.dark ? .28 : .1) : 0),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              tile,
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                    if (tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      // Tags that do not fit on the line are left out.
                      SizedBox(
                        height: 17,
                        child: ClipRect(child: Wrap(spacing: 4, runSpacing: 4, children: [for (final tag in tags) _Tag(tag)])),
                      ),
                    ],
                  ],
                ),
              ),
              if (onEdit != null || menu != null)
                AnimatedOpacity(
                  opacity: s.hovered ? 1 : 0,
                  duration: Motion.fast,
                  curve: Motion.smooth,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (onEdit != null) WIconButton(icon: LucideIcons300.pencil, label: 'Edit', size: 26, iconSize: 14, onTap: onEdit),
                      if (menu != null)
                        Builder(
                          builder: (context) => WIconButton(
                            icon: LucideIcons300.ellipsis,
                            label: 'More',
                            size: 26,
                            iconSize: 14,
                            onTap: () => showPopMenuBelow(context, alignRight: true, width: 208, items: menu!()),
                          ),
                        ),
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

/// A host's tag, small, on its card.
class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    // Only as wide as its word: an alignment here would stretch it across the card.
    return Container(
      height: 17,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(color: t.f2, borderRadius: rounded(4)),
      child: Center(widthFactor: 1, child: Text(text, maxLines: 1, style: t.caption.copyWith(height: 1.15))),
    );
  }
}

/// Makes a group or changes one: its name, and the group it is inside.
class _GroupSheet extends StatefulWidget {
  const _GroupSheet({required this.group, required this.inside});

  /// The group to change. Null makes a new one.
  final data.GroupDto? group;

  /// The group it starts inside. Null is the top level.
  final String? inside;

  @override
  State<_GroupSheet> createState() => _GroupSheetState();
}

class _GroupSheetState extends State<_GroupSheet> with SheetWork {
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  late String? _inside = widget.inside;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _go() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    run(() async {
      await data.groupSave(id: widget.group?.id, name: name, parentId: _inside);
    });
  }

  /// True when [id] is the group being changed or a group inside it. A
  /// group cannot be put inside itself.
  bool _own(String id) {
    final self = widget.group?.id;
    if (self == null) return false;
    final byId = {for (final g in core.library.groups) g.id: g};
    String? at = id;
    for (var i = 0; at != null && i <= 16; i++) {
      if (at == self) return true;
      at = byId[at]?.parentId;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: widget.group == null ? 'New group' : 'Rename group',
    action: busy ? 'Saving' : 'Save',
    onAction: _go,
    busy: busy,
    error: error,
    children: [
      formField(_name, hint: 'Group name', autofocus: true, onSubmitted: (_) => _go()),
      const SizedBox(height: 12),
      FieldLabel(
        'Inside',
        child: WSelect<String?>(
          value: _inside,
          choices: [
            const Choice(null, 'Top level'),
            for (final g in groupsByPath())
              if (!_own(g.id)) Choice(g.id, groupPath(g.id)),
          ],
          onChanged: (v) => setState(() => _inside = v),
        ),
      ),
    ],
  );
}
