import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../src/rust/api/notes.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/pressable.dart';
import 'note_editor.dart';
import 'note_text.dart';
import 'notes_model.dart';

/// The colours a note can have, by name, as Apple's system colours.
const noteColors = ['yellow', 'orange', 'green', 'blue', 'purple', 'pink'];

Color noteColor(Tokens t, String name) => switch (name) {
  'yellow' => t.dark ? const Color(0xFFFFD60A) : const Color(0xFFFFCC00),
  'orange' => t.dark ? const Color(0xFFFF9F0A) : const Color(0xFFFF9500),
  'green' => t.dark ? const Color(0xFF30D158) : const Color(0xFF34C759),
  'blue' => t.dark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF),
  'purple' => t.dark ? const Color(0xFFBF5AF2) : const Color(0xFFAF52DE),
  'pink' => t.dark ? const Color(0xFFFF375F) : const Color(0xFFFF2D55),
  _ => t.t3,
};

/// A note's paper and edge: a card, tinted by its colour.
(Color fill, Color rim) notePaper(Tokens t, String color) {
  if (!noteColors.contains(color)) return (t.card, t.cardRim);
  final c = noteColor(t, color);
  return (Color.alphaBlend(c.withValues(alpha: t.dark ? .10 : .13), t.card), c.withValues(alpha: t.dark ? .22 : .35));
}

/// A note's text as it is drawn: checklists that tick, and commands with
/// a Run button.
class NoteBody extends StatelessWidget {
  const NoteBody({super.key, required this.note, required this.onRun, this.maxBlocks});
  final rs.NoteDto note;

  /// Runs a command. Null where nothing can run it.
  final ValueChanged<String>? onRun;

  /// Shows only this many blocks, then says how many more.
  final int? maxBlocks;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final blocks = parseNote(note.body);
    final shown = maxBlocks == null || blocks.length <= maxBlocks! ? blocks : blocks.sublist(0, maxBlocks);
    final text = t.body.copyWith(height: 1.45);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final b in shown)
          switch (b.kind) {
            NoteBlockKind.gap => const SizedBox(height: 6),
            NoteBlockKind.text => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(b.text, style: text),
            ),
            NoteBlockKind.bullet => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 14,
                    child: Text('•', style: text.copyWith(color: t.t2)),
                  ),
                  Expanded(child: Text(b.text, style: text)),
                ],
              ),
            ),
            NoteBlockKind.check => _Check(note: note, block: b),
            NoteBlockKind.command => _Command(command: b.text, onRun: onRun),
            NoteBlockKind.code => Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Container(
                padding: const EdgeInsets.fromLTRB(9, 6, 9, 6),
                decoration: BoxDecoration(color: t.f1, borderRadius: BorderRadius.circular(7)),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Text(b.text, style: t.code.copyWith(height: 1.55)),
                ),
              ),
            ),
          },
        if (shown.length < blocks.length)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('${blocks.length - shown.length} more lines', style: t.caption),
          ),
      ],
    );
  }
}

class _Check extends StatelessWidget {
  const _Check({required this.note, required this.block});
  final rs.NoteDto note;
  final NoteBlock block;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final done = block.done;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Pressable(
        radius: 6,
        label: done ? 'Untick "${block.text}"' : 'Tick "${block.text}"',
        selected: done,
        onTap: () => stickies.save(note.copyWith(body: toggleCheck(note.body, block.line))),
        builder: (context, s) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 3, right: 8),
              child: AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.smooth,
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: done ? t.accent : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: done ? t.accent : t.t3, width: 1.2),
                ),
                child: done ? AppIcon(LucideIcons300.check, size: 11, tint: false, color: t.onAccent) : null,
              ),
            ),
            Expanded(
              child: Text(
                block.text,
                style: t.body.copyWith(height: 1.45, color: done ? t.t2 : t.tx, decoration: done ? TextDecoration.lineThrough : null, decorationColor: t.t2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Command extends StatelessWidget {
  const _Command({required this.command, required this.onRun});
  final String command;
  final ValueChanged<String>? onRun;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final run = onRun;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Container(
        padding: const EdgeInsets.fromLTRB(9, 2, 3, 2),
        constraints: const BoxConstraints(minHeight: 30),
        decoration: BoxDecoration(color: t.f1, borderRadius: BorderRadius.circular(7)),
        child: Row(
          children: [
            Expanded(
              child: Text(command, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.code),
            ),
            WIconButton(
              icon: LucideIcons300.copy,
              label: 'Copy',
              size: 24,
              iconSize: 13,
              onTap: () {
                Clipboard.setData(ClipboardData(text: command));
                core.notes.show('Command copied');
              },
            ),
            if (run != null)
              WIconButton(icon: LucideIcons300.play, label: 'Run in terminal', size: 24, iconSize: 13, color: t.accentText, onTap: () => run(command)),
          ],
        ),
      ),
    );
  }
}

/// Where a note shows, in a few words, with its glyph.
(IconData?, String) noteWhere(rs.NoteDto note) {
  final hosts = [
    for (final id in note.hosts)
      if (core.library.host(id) case final h?) h.label,
  ];
  if (note.hosts.isNotEmpty) {
    final names = hosts.isEmpty ? '${note.hosts.length} servers' : hosts.join(', ');
    return (LucideIcons300.server, 'Shows on $names');
  }
  if (note.folder case final folder?) return (LucideIcons300.folder, 'Shows in $folder');
  if (note.floating) return (LucideIcons300.pin, 'Floating');
  return (null, 'Not attached');
}

/// A day, the way a list of notes says it.
String noteDay(int at) {
  if (at <= 0) return '';
  final then = DateTime.fromMillisecondsSinceEpoch(at);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(then.year, then.month, then.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return then.year == now.year ? '${then.day} ${months[then.month - 1]}' : '${then.day} ${months[then.month - 1]} ${then.year}';
}

/// One note on the Notes page: its text, typed straight in, and where it
/// shows.
class NoteCard extends StatefulWidget {
  const NoteCard({super.key, required this.note, required this.onMore, required this.onRun});
  final rs.NoteDto note;
  final void Function(BuildContext anchor) onMore;
  final ValueChanged<String> onRun;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  bool _hover = false;
  final _editor = GlobalKey<NoteEditorState>();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final note = widget.note;
    final (fill, rim) = notePaper(t, note.color);
    final (done, checks) = checkCount(note.body);
    final (icon, where) = noteWhere(note);
    final title = note.title.trim();
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _editor.currentState?.edit(),
        child: AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 11),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _hover ? Color.alphaBlend(t.line2, rim) : rim, width: .5),
          ),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // The corner's buttons sit over the first line's end.
                  const SizedBox(height: 3),
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: NoteEditor(key: _editor, note: note, onRun: widget.onRun, maxBlocks: 12, dropEmpty: true),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Row(
                      children: [
                        if (icon != null)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: AppIcon(icon, size: 12, color: t.t2),
                          ),
                        Expanded(
                          child: Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                        ),
                        if (note.floating && note.folded)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Text('Folded', style: t.caption),
                          ),
                        Text(noteDay(note.updatedAt), style: t.caption),
                      ],
                    ),
                  ),
                ],
              ),
              Positioned(
                top: 0,
                right: 0,
                child: _hover && note.id.isEmpty
                    // A new note not typed in yet: it can only go.
                    ? WIconButton(icon: LucideIcons300.x, label: 'Discard Note', size: 24, iconSize: 13, onTap: stickies.drop)
                    : _hover && note.id.isNotEmpty
                    ? Container(
                        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(7)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            WIconButton(
                              icon: note.floating ? LucideIcons300.pinOff : LucideIcons300.pin,
                              label: note.floating ? 'Stop floating' : 'Float over terminals',
                              size: 24,
                              iconSize: 13,
                              onTap: () => stickies.save(note.copyWith(floating: !note.floating, folded: false)),
                            ),
                            Builder(
                              builder: (context) =>
                                  WIconButton(icon: LucideIcons300.ellipsis, label: 'More', size: 24, iconSize: 13, onTap: () => widget.onMore(context)),
                            ),
                          ],
                        ),
                      )
                    : checks > 0 && title.isNotEmpty
                    ? Padding(
                        padding: const EdgeInsets.only(top: 5, right: 6),
                        child: Text('$done of $checks', style: t.caption),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
