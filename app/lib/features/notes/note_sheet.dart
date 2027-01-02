import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/notes.dart' as rs;
import '../../src/rust/api/terminal.dart' as term;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../library/common.dart';
import 'note_card.dart';
import 'note_editor.dart';
import 'note_text.dart';
import 'notes_model.dart';

/// Opens a note to change, or a new one when [note] is null. [quote] is
/// text from a terminal, which goes at the end. A new note shows where
/// [place] is: the terminal it was made from.
Future<void> openNote(BuildContext context, {rs.NoteDto? note, String? quote, NotePlace? place, bool floating = false}) => showSheet<void>(
  context,
  width: 520,
  builder: (_) => NoteSheet(note: note, quote: quote, place: place, floating: floating),
);

/// A new note from anywhere, as on Windows: a blank note on screen with
/// the caret in it. Text picked in the terminal in front goes in it, under
/// a line to type about it.
void quickNote({String? quote}) {
  final pane = core.work.pane;
  final picked = (quote ?? (pane == null ? null : term.termSelectionText(id: pane.id)))?.trimRight() ?? '';
  stickies.create(body: picked.isEmpty ? '' : '\n${withQuote('', picked)}');
}

class NoteSheet extends StatefulWidget {
  const NoteSheet({super.key, this.note, this.quote, this.place, this.floating = false});
  final rs.NoteDto? note;
  final String? quote;
  final NotePlace? place;
  final bool floating;

  @override
  State<NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends State<NoteSheet> with SheetWork {
  late final rs.NoteDto _start = widget.note ?? newNote(hosts: [?widget.place?.hostId], folder: widget.place?.folder, floating: widget.floating);
  late final _title = TextEditingController(text: _start.title);
  late final _body = TextEditingController(text: _start.body);
  late final _folder = TextEditingController(text: _start.folder ?? '');
  late bool _floating = _start.floating;
  late List<String> _hosts = [..._start.hosts];
  late String _color = _start.color;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _folder.dispose();
    super.dispose();
  }

  String? get _quote {
    final q = widget.quote?.trimRight();
    return q == null || q.isEmpty ? null : q;
  }

  void _save() => run(() async {
    final body = _quote == null ? _body.text : withQuote(_body.text, _quote!);
    if (_title.text.trim().isEmpty && body.trim().isEmpty) throw StateError('Type something to keep.');
    final folder = _folder.text.trim();
    final note = _start.copyWith(
      title: _title.text,
      body: body,
      color: _color,
      floating: _floating,
      hosts: _hosts,
      folder: () => folder.isEmpty ? null : homeFolder(folder, homeDir),
    );
    if (await stickies.save(note) == null) throw StateError('The note was not saved.');
  });

  void _addHost(BuildContext anchor) {
    final hosts = [
      for (final h in core.library.sshHosts)
        if (!_hosts.contains(h.id)) h,
    ];
    if (hosts.isEmpty) {
      core.notes.show(core.library.hosts.isEmpty ? 'Open the vault to pick from your saved hosts.' : 'It shows on every saved host already.');
      return;
    }
    showPopMenuBelow(
      anchor,
      width: 240,
      items: [
        for (final h in hosts) MenuEntry(h.label, icon: LucideIcons300.server, onTap: () => setState(() => _hosts = [..._hosts, h.id])),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final quote = _quote;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save, const SingleActivator(LogicalKeyboardKey.enter, control: true): _save},
      child: SheetBody(
        title: widget.note == null ? (quote == null ? 'New Note' : 'New Note from the Terminal') : 'Edit Note',
        action: busy ? 'Saving' : 'Save Note',
        onAction: _save,
        busy: busy,
        error: error,
        children: [
          if (quote != null) ...[
            Container(
              constraints: const BoxConstraints(maxHeight: 132),
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
              decoration: BoxDecoration(color: t.f1, borderRadius: rounded(8)),
              child: SingleChildScrollView(
                child: Text(quote, style: t.code.copyWith(color: t.t2)),
              ),
            ),
            const SizedBox(height: 12),
          ],
          FieldLabel(
            'Title',
            child: formField(_title, hint: 'Optional', autofocus: quote == null && widget.note == null),
          ),
          const SizedBox(height: 12),
          FieldLabel(
            'Note',
            note: '- [ ] makes a checklist. A line in `backticks` gets a Run button.',
            child: formField(_body, hint: quote == null ? 'Type your note' : 'What about it?', lines: 7),
          ),
          const SizedBox(height: 14),
          _Row(
            label: 'Float over terminals',
            child: WSwitch(value: _floating, label: 'Float over terminals', onChanged: (v) => setState(() => _floating = v)),
          ),
          _Row(
            label: 'Show on servers',
            child: Expanded(
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final id in _hosts)
                    _Chip(label: core.library.host(id)?.label ?? 'A saved host', onRemove: () => setState(() => _hosts = [..._hosts]..remove(id))),
                  Builder(
                    builder: (context) => WButton(label: 'Add Server', icon: LucideIcons300.plus, height: 26, onTap: () => _addHost(context)),
                  ),
                ],
              ),
            ),
          ),
          _Row(
            label: 'Show in folder',
            child: SizedBox(width: 230, child: formField(_folder, hint: '~/work/app')),
          ),
          _Row(
            label: 'Colour',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final c in ['', ...noteColors]) NoteSwatch(color: c, on: _color == c, onTap: () => setState(() => _color = c)),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text('${os.isMac ? '⌘↩\uFE0E' : 'Ctrl+Enter'} saves', style: t.caption),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 30),
      child: Row(
        children: [
          SizedBox(width: 150, child: Text(label, style: context.tk.body)),
          if (child is Expanded) child else ...[const Spacer(), child],
        ],
      ),
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.onRemove});
  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      height: 26,
      padding: const EdgeInsets.only(left: 9),
      decoration: BoxDecoration(color: t.f1, borderRadius: rounded(7)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(LucideIcons300.server, size: 12, color: t.t2),
          const SizedBox(width: 6),
          Text(label, style: t.small.copyWith(color: t.tx)),
          WIconButton(icon: LucideIcons300.x, label: 'Remove $label', size: 24, iconSize: 11, onTap: onRemove),
        ],
      ),
    );
  }
}
