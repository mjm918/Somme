import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../src/rust/api/notes.dart' as rs;
import '../../theme/tokens.dart';
import '../../shell/app_shell.dart' show confirm;
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../terminal/term_controller.dart';
import 'note_card.dart';
import 'note_editor.dart';
import 'note_sheet.dart';
import 'note_text.dart';
import 'notes_model.dart';

/// Runs a note's command in the terminal in front, or the one used last.
void runFromNote(String command) {
  final pane = core.work.pane;
  if (pane != null) {
    pane.run(command);
  } else {
    core.work.runInLast(command);
  }
}

/// The notes over the tabs: floating ones over every tab, and the ones on
/// the front terminal's server or folder over it. Sits over the tabs, under
/// the app's sheets.
class FloatingNotes extends StatefulWidget {
  const FloatingNotes({super.key});

  @override
  State<FloatingNotes> createState() => _FloatingNotesState();
}

class _FloatingNotesState extends State<FloatingNotes> {
  TermController? _pane;
  NotePlace? _place;

  /// Where each moved note was put, from the top right.
  static final Map<String, Offset> _moved = {};

  final _stack = GlobalKey();

  /// Notes on a place that are opened up, by id.
  final Set<String> _open = {};

  @override
  void initState() {
    super.initState();
    core.work.addListener(_follow);
    _follow();
  }

  @override
  void dispose() {
    core.work.removeListener(_follow);
    _pane?.removeListener(_where);
    super.dispose();
  }

  void _follow() {
    final pane = core.work.pane;
    if (pane != _pane) {
      _pane?.removeListener(_where);
      _pane = pane;
      pane?.addListener(_where);
    }
    _where();
    // The tab in front changed: what shows over it may too.
    if (mounted) setState(() {});
  }

  /// The front terminal moved, maybe: a new folder, or connected.
  void _where() {
    final pane = _pane;
    final place = pane == null ? null : stickies.placeOf(pane);
    if (place?.hostId == _place?.hostId && place?.folder == _place?.folder) return;
    if (mounted) setState(() => _place = place);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([stickies, core.library]),
      builder: (context, _) {
        // Over every tab and page, as Windows' notes stay on screen; the
        // Notes page has them as cards.
        if (core.work.active == null && core.work.section == Section.notes) return const SizedBox.shrink();
        final place = core.work.termTab == null ? null : _place;
        final here = stickies.at(place);
        final draft = stickies.draft;
        final floating = [if (draft != null && draft.floating) draft, ...stickies.floating];
        if (here.isEmpty && floating.isEmpty) return const SizedBox.shrink();
        final stacked = [
          for (final n in floating)
            if (!_moved.containsKey(stickies.paperKey(n))) n,
        ];
        return LayoutBuilder(
          builder: (context, box) => Stack(
            key: _stack,
            children: [
              Positioned(
                top: 10,
                right: 18,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight - 20, maxWidth: 320),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final n in here)
                          Padding(
                            key: ValueKey('here ${n.id}'),
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _PlaceNote(
                              note: n,
                              where: place!.label,
                              open: _open.contains(n.id),
                              onOpen: () => setState(() => _open.contains(n.id) ? _open.remove(n.id) : _open.add(n.id)),
                              onClose: () => stickies.dismiss(n, place),
                            ),
                          ),
                        for (final n in stacked)
                          Padding(
                            key: ValueKey('float ${stickies.paperKey(n)}'),
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _FloatNote(
                              note: n,
                              place: place,
                              onMove: (d, from) => setState(() => _moved[stickies.paperKey(n)] = _clamp(_spot(from) - Offset(d.dx, -d.dy), box)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              for (final n in floating)
                if (_moved[stickies.paperKey(n)] case final at?)
                  Positioned(
                    key: ValueKey('moved ${stickies.paperKey(n)}'),
                    top: at.dy,
                    right: at.dx,
                    child: _FloatNote(
                      note: n,
                      place: place,
                      onMove: (d, _) => setState(() => _moved[stickies.paperKey(n)] = _clamp(at - Offset(d.dx, -d.dy), box)),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }

  /// Where a note in the stack is now, from the top right.
  Offset _spot(BuildContext note) {
    final box = note.findRenderObject();
    final stack = _stack.currentContext?.findRenderObject();
    if (box is! RenderBox || stack is! RenderBox) return const Offset(18, 10);
    final at = box.localToGlobal(Offset.zero, ancestor: stack);
    return Offset(stack.size.width - at.dx - box.size.width, at.dy);
  }

  /// Keeps a moved note in the window, measured from the top right.
  static Offset _clamp(Offset at, BoxConstraints box) =>
      Offset(at.dx.clamp(0, (box.maxWidth - 120).clamp(0, double.infinity)), at.dy.clamp(0, (box.maxHeight - 40).clamp(0, double.infinity)));
}

/// A note's panel: its paper, a bar on top, and its text.
class _Panel extends StatelessWidget {
  const _Panel({required this.note, required this.bar, this.child});
  final rs.NoteDto note;
  final Widget bar;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (fill, rim) = notePaper(t, note.color);
    return TextFieldTapRegion(
      child: Container(
      width: 300,
      decoration: BoxDecoration(
        // Over a terminal the paper must hide what is under it.
        color: Color.alphaBlend(fill, t.windowBase),
        borderRadius: rounded(12),
        border: Border.all(color: rim, width: .5),
        boxShadow: t.popShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          bar,
          AnimatedSize(
            duration: Motion.medium,
            curve: Motion.smooth,
            alignment: Alignment.topCenter,
            child: child == null
                ? const SizedBox(width: double.infinity)
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 340),
                    child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(12, 0, 10, 10), child: child),
                  ),
          ),
        ],
      ),
      ),
    );
  }
}

/// A floating note, as on Windows: typed straight in, + makes another,
/// moved by its bar, folded to its first line, and its Run buttons run in
/// the terminal in front.
class _FloatNote extends StatefulWidget {
  const _FloatNote({required this.note, required this.place, required this.onMove});
  final rs.NoteDto note;

  /// Where the terminal in front is, for "Show Only Here".
  final NotePlace? place;

  /// The bar was dragged this far, from here.
  final void Function(Offset delta, BuildContext from) onMove;

  @override
  State<_FloatNote> createState() => _FloatNoteState();
}

class _FloatNoteState extends State<_FloatNote> {
  final _editor = GlobalKey<NoteEditorState>();

  rs.NoteDto get note => widget.note;

  /// What is typed, kept first.
  Future<rs.NoteDto> _kept() async => await _editor.currentState?.flush() ?? note;

  /// Shuts it: a new note never typed in goes, a kept one stays in Notes.
  Future<void> _close() async {
    final now = await _kept();
    if (now.id.isEmpty) {
      stickies.drop();
      return;
    }
    await stickies.save(now.copyWith(floating: false));
    core.notes.show('Closed. It is in Notes.');
  }

  Future<void> _delete() async {
    final now = await _kept();
    if (now.id.isEmpty) {
      stickies.drop();
      return;
    }
    if (!mounted) return;
    if (!await confirm(context, title: 'Delete "${now.line}"?', text: 'It goes from every computer you use Somme on. This cannot be undone.', action: 'Delete')) {
      return;
    }
    await stickies.delete(now.id);
  }

  Future<void> _showHere(NotePlace place) async {
    final now = await _kept();
    if (now.id.isEmpty) return;
    await stickies.save(now.copyWith(floating: false, hosts: [?place.hostId], folder: () => place.folder));
    core.notes.show('It shows on ${place.label} now');
  }

  void _more(BuildContext anchor) {
    final place = widget.place;
    final kept = note.id.isNotEmpty;
    showPopMenuBelow(
      anchor,
      alignRight: true,
      width: 240,
      items: [
        if (place != null && kept) MenuEntry('Show Only on ${place.label}', icon: place.hostId != null ? LucideIcons300.server : LucideIcons300.folder, onTap: () => _showHere(place)),
        if (kept)
          MenuEntry(
            'More Options…',
            icon: LucideIcons300.slidersHorizontal,
            onTap: () async {
              final now = await _kept();
              if (mounted) unawaited(openNote(context, note: now));
            },
          ),
        MenuEntry('All Notes', icon: LucideIcons300.stickyNote, onTap: () => core.work.go(Section.notes)),
        MenuEntry.divider,
        MenuEntry('Delete Note', icon: LucideIcons300.trash2, danger: true, onTap: _delete),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (done, checks) = checkCount(note.body);
    return _Panel(
      note: note,
      bar: GestureDetector(
        onPanUpdate: (d) => widget.onMove(d.delta, context),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            color: const Color(0x00000000),
            child: Row(
              children: [
                WIconButton(icon: LucideIcons300.plus, label: 'New Note ($quickNoteLabel)', size: 24, iconSize: 14, onTap: () => stickies.create()),
                const SizedBox(width: 4),
                Expanded(
                  child: note.folded ? Text(note.line, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.label) : const SizedBox.shrink(),
                ),
                if (checks > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Text('$done of $checks', style: t.caption),
                  ),
                if (note.id.isNotEmpty)
                  WIconButton(
                    icon: note.folded ? LucideIcons300.chevronDown : LucideIcons300.chevronUp,
                    label: note.folded ? 'Unfold' : 'Fold',
                    size: 24,
                    iconSize: 13,
                    onTap: () async => stickies.save((await _kept()).copyWith(folded: !note.folded)),
                  ),
                Builder(
                  builder: (context) => WIconButton(icon: LucideIcons300.ellipsis, label: 'More', size: 24, iconSize: 13, onTap: () => _more(context)),
                ),
                WIconButton(icon: LucideIcons300.x, label: 'Close Note', size: 24, iconSize: 13, onTap: _close),
              ],
            ),
          ),
        ),
      ),
      child: note.folded ? null : NoteEditor(key: _editor, note: note, onRun: runFromNote),
    );
  }
}

/// A note on the front terminal's server or folder: one line until opened.
class _PlaceNote extends StatelessWidget {
  const _PlaceNote({required this.note, required this.where, required this.open, required this.onOpen, required this.onClose});
  final rs.NoteDto note;
  final String where;
  final bool open;
  final VoidCallback onOpen, onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final hasTitle = note.title.trim().isNotEmpty;
    return _Panel(
      note: note,
      bar: Container(
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.only(left: 12, right: 4),
        child: Row(
          children: [
            AppIcon(note.hosts.isNotEmpty ? LucideIcons300.server : LucideIcons300.folder, size: 13, color: t.t2),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: 'Note for $where. ', style: t.small),
                    TextSpan(
                      text: hasTitle ? note.title.trim() : note.line,
                      style: t.small.copyWith(color: t.tx),
                    ),
                  ],
                ),
                maxLines: open ? 2 : 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            WButton(label: open ? 'Less' : 'Open', height: 24, onTap: onOpen),
            WIconButton(icon: LucideIcons300.x, label: 'Hide Here', size: 24, iconSize: 13, onTap: onClose),
          ],
        ),
      ),
      child: !open ? null : NoteEditor(key: ValueKey('place ${note.id}'), note: note, onRun: runFromNote),
    );
  }
}
