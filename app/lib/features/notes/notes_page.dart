import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show EmptyState, PageHeader, confirm, sideList;
import '../../src/rust/api/notes.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../library/common.dart';
import 'note_card.dart';
import 'note_sheet.dart';
import 'notes_model.dart';

enum _View { all, floating, servers, folders, archive }

extension on _View {
  String get label => switch (this) {
    _View.all => 'All Notes',
    _View.floating => 'Floating',
    _View.servers => 'On Servers',
    _View.folders => 'In Folders',
    _View.archive => 'Archive',
  };

  IconData get icon => switch (this) {
    _View.all => LucideIcons300.stickyNote,
    _View.floating => LucideIcons300.pin,
    _View.servers => LucideIcons300.server,
    _View.folders => LucideIcons300.folder,
    _View.archive => LucideIcons300.archive,
  };

  List<rs.NoteDto> of(StickyNotes s) => switch (this) {
    _View.all => [...s.live],
    _View.floating => s.floating,
    _View.servers => s.onServers,
    _View.folders => s.inFolders,
    _View.archive => s.archived,
  };
}

/// Notes to keep beside the work: checklists, commands to run, and what to
/// know about a server, shown on it or floating over every terminal.
class NotesPage extends StatefulWidget {
  const NotesPage({super.key});

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  final _search = TextEditingController();
  _View _view = _View.all;

  /// Cards in one column, as a list, rather than side by side.
  static final _asList = ValueNotifier<bool>(false);

  static const _listWidth = 224.0;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    if (!stickies.loaded) stickies.reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// A blank card first on the page, with the caret in it.
  void _new() {
    _search.clear();
    if (_view != _View.floating && _view != _View.all) setState(() => _view = _View.all);
    stickies.create(floating: _view == _View.floating);
  }

  @override
  void deactivate() {
    // A new note never typed in goes with the page.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final d = stickies.draft;
      if (d != null && !d.floating && core.work.section != Section.notes) stickies.drop();
    });
    super.deactivate();
  }

  Future<void> _delete(rs.NoteDto n) async {
    if (!await confirm(context, title: 'Delete "${n.line}"?', text: 'It goes from every computer you use Somme on. This cannot be undone.', action: 'Delete')) {
      return;
    }
    await stickies.delete(n.id);
  }

  void _more(BuildContext anchor, rs.NoteDto n) => showPopMenuBelow(
    anchor,
    alignRight: true,
    width: 220,
    items: [
      MenuEntry(
        'More Options…',
        icon: LucideIcons300.slidersHorizontal,
        onTap: () => openNote(context, note: n),
      ),
      if (!n.archived) ...[
        MenuEntry(
          n.pinned ? 'Unpin' : 'Pin to Top',
          icon: n.pinned ? LucideIcons300.pinOff : LucideIcons300.arrowUpToLine,
          onTap: () => stickies.save(n.copyWith(pinned: !n.pinned)),
        ),
        MenuEntry(
          n.floating ? 'Stop Floating' : 'Float over Terminals',
          icon: n.floating ? LucideIcons300.pinOff : LucideIcons300.pin,
          onTap: () => stickies.save(n.copyWith(floating: !n.floating, folded: false)),
        ),
        MenuEntry.divider,
        MenuEntry('Archive', icon: LucideIcons300.archive, onTap: () => stickies.save(n.copyWith(archived: true, floating: false, pinned: false))),
      ] else
        MenuEntry('Move Out of Archive', icon: LucideIcons300.archiveRestore, onTap: () => stickies.save(n.copyWith(archived: false))),
      MenuEntry('Delete…', icon: LucideIcons300.trash2, danger: true, onTap: () => _delete(n)),
    ],
  );

  bool _matches(rs.NoteDto n, String q) {
    if (q.isEmpty) return true;
    final text = '${n.title} ${n.body} ${n.folder ?? ''}'.toLowerCase();
    return q.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).every(text.contains);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([stickies, core.library, _asList, core.work]),
      builder: (context, _) {
        final q = _search.text.trim().toLowerCase();
        // The page stays built under the tabs: the new note is drawn here
        // only while the page is in sight, else it floats.
        final inSight = core.work.active == null && core.work.section == Section.notes;
        final draft = inSight ? stickies.draft : null;
        final notes = [
          if (draft != null && (_view == _View.all || _view == _View.floating)) draft,
          for (final n in _view.of(stickies))
            if (_matches(n, q)) n,
        ];
        final header = PageHeader(
          title: _view.label,
          listTitle: 'Notes',
          listWidth: _listWidth,
          listActions: [WIconButton(icon: LucideIcons300.plus, label: 'New Note', onTap: _new)],
          actions: [
            _ViewSwitch(asList: _asList.value, onChanged: (v) => _asList.value = v),
            WButton(label: 'New Note', icon: LucideIcons300.plus, primary: true, height: 28, onTap: _new),
            PageSearch(controller: _search, hint: 'Search notes', width: 220),
          ],
        );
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
                          padding: const EdgeInsets.only(top: 6, right: 8, left: 2),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final v in _View.values) ...[
                                if (v == _View.archive) ...[const SizedBox(height: 4), const Hairline(), const SizedBox(height: 6)],
                                _Place(view: v, count: v.of(stickies).length, on: _view == v, onTap: () => setState(() => _view = v)),
                              ],
                            ],
                          ),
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
                        key: ValueKey(_view),
                        child: !stickies.loaded
                            ? const SizedBox.expand()
                            : notes.isEmpty
                            ? (q.isNotEmpty ? const Align(alignment: Alignment.topLeft, child: NoMatch('No notes match.')) : _empty())
                            : _grid(notes),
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

  Widget _empty() => switch (_view) {
    _View.all => EmptyState(
      icon: LucideIcons300.stickyNote,
      title: 'No notes yet',
      text: 'Keep checklists, commands to run, and what to know about a server. A note can float over your terminals, or show when you connect to a server.',
      actions: [WButton(label: 'New Note', icon: LucideIcons300.plus, primary: true, height: 28, onTap: _new)],
    ),
    _View.floating => const EmptyState(
      icon: LucideIcons300.pin,
      title: 'Nothing floating',
      text: 'A floating note stays over every terminal tab, and its Run buttons run in the terminal in front.',
    ),
    _View.servers => const EmptyState(
      icon: LucideIcons300.server,
      title: 'No notes on servers',
      text: 'A note on a server shows each time you open a terminal on it.',
    ),
    _View.folders => const EmptyState(
      icon: LucideIcons300.folder,
      title: 'No notes in folders',
      text: 'A note in a folder shows in terminals on this computer while they are in that folder.',
    ),
    _View.archive => const EmptyState(icon: LucideIcons300.archive, title: 'Archive is empty', text: 'Notes you archive wait here, out of the way.'),
  };

  Widget _grid(List<rs.NoteDto> notes) {
    final pinned = _view == _View.all ? [...notes.where((n) => n.pinned)] : const <rs.NoteDto>[];
    final rest = _view == _View.all ? [...notes.where((n) => !n.pinned)] : notes;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0;
        final width = box.maxWidth - 24 - 24;
        final columns = _asList.value ? 1 : ((width + gap) / (250 + gap)).floor().clamp(1, 6);
        final cardWidth = _asList.value ? width.clamp(0, 720).toDouble() : (width - gap * (columns - 1)) / columns;
        Widget cards(List<rs.NoteDto> list) => Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final n in list)
              SizedBox(
                key: ValueKey(stickies.paperKey(n)),
                width: cardWidth,
                child: NoteCard(
                  note: n,
                  onMore: (anchor) => _more(anchor, n),
                  onRun: core.work.runInLast,
                ),
              ),
          ],
        );
        final t = context.tk;
        return ListView(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
          children: [
            if (pinned.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 6, 0, 8),
                child: Text('Pinned', style: t.captionStrong),
              ),
              cards(pinned),
              if (rest.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 20, 0, 8),
                  child: Text('Recent', style: t.captionStrong),
                ),
            ],
            if (pinned.isEmpty) const SizedBox(height: 6),
            cards(rest),
          ],
        ).rise();
      },
    );
  }
}

class _Place extends StatelessWidget {
  const _Place({required this.view, required this.count, required this.on, required this.onTap});
  final _View view;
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
        label: view.label,
        onTap: onTap,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(color: on ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(8)),
          child: Row(
            children: [
              AppIcon(view.icon, size: 16, color: on ? t.tx : t.t2),
              const SizedBox(width: 9),
              Expanded(
                child: Text(view.label, style: t.body.copyWith(fontWeight: on ? FontWeight.w500 : FontWeight.w400)),
              ),
              if (count > 0) Text('$count', style: t.caption),
            ],
          ),
        ),
      ),
    );
  }
}

/// Grid or list.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.asList, required this.onChanged});
  final bool asList;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      height: 28,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: t.f1, borderRadius: rounded(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          WIconButton(icon: LucideIcons300.layoutGrid, label: 'Show as Grid', size: 24, iconSize: 14, active: !asList, onTap: () => onChanged(false)),
          WIconButton(icon: LucideIcons300.list, label: 'Show as List', size: 24, iconSize: 14, active: asList, onTap: () => onChanged(true)),
        ],
      ),
    );
  }
}
