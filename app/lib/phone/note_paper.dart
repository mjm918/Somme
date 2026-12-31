import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../features/notes/note_text.dart';
import '../features/notes/notes_model.dart';
import '../src/rust/api/notes.dart' as rs;
import 'icons.dart';
import 'look.dart';

/// The colours a note can have, as Apple's system colours: dark, then light.
const noteColours = {
  'yellow': (Color(0xFFFFD60A), Color(0xFFFFCC00)),
  'orange': (Color(0xFFFF9F0A), Color(0xFFFF9500)),
  'green': (Color(0xFF30D158), Color(0xFF34C759)),
  'blue': (Color(0xFF0A84FF), Color(0xFF007AFF)),
  'purple': (Color(0xFFBF5AF2), Color(0xFFAF52DE)),
  'pink': (Color(0xFFFF375F), Color(0xFFFF2D55)),
};

Color? noteColour(Look l, String name) => switch (noteColours[name]) {
  null => null,
  (final dark, final light) => l.dark ? dark : light,
};

/// A note on its coloured paper. Its checks can be ticked, and its commands
/// run, without opening it.
class NotePaper extends StatelessWidget {
  const NotePaper(this.note, {super.key, required this.onTap, this.onLong, this.onRun, this.foot, this.most = 12});
  final rs.NoteDto note;
  final VoidCallback onTap;
  final ValueChanged<BuildContext>? onLong;

  /// Runs one of its commands. Without it they are only text.
  final ValueChanged<String>? onRun;
  final String? foot;

  /// How many lines show.
  final int most;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final colour = noteColour(l, note.color);
    final title = note.title.trim();
    final blocks = parseNote(note.body);
    return Tap(
      onTap: onTap,
      onLong: onLong == null ? null : () => onLong!(context),
      scale: .98,
      child: Container(
        padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
        decoration: ShapeDecoration(
          color: colour == null ? l.card : Color.alphaBlend(colour.withValues(alpha: l.dark ? .13 : .16), l.card),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: colour?.withValues(alpha: .3) ?? l.rim, width: .5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title.isNotEmpty)
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: sys(17, l.tx, weight: FontWeight.w600, line: 22),
              ),
            for (final (i, block) in blocks.take(most).indexed)
              if (block.kind == NoteBlockKind.gap)
                const SizedBox(height: 5)
              else
                Padding(
                  padding: EdgeInsets.only(top: i == 0 && title.isEmpty ? 0 : 5),
                  child: _Block(note, block, onRun: onRun),
                ),
            if (blocks.isEmpty && title.isEmpty) Text('Empty note', style: sys(16, l.t2, line: 21)),
            if (blocks.length > most) Text('…', style: sys(16, l.t2, line: 21)),
            if (foot != null) ...[const SizedBox(height: 6), Text(foot!, maxLines: 1, overflow: TextOverflow.ellipsis, style: sys(13, l.t2, line: 17))],
          ],
        ),
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block(this.note, this.block, {this.onRun});
  final rs.NoteDto note;
  final NoteBlock block;
  final ValueChanged<String>? onRun;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    switch (block.kind) {
      case NoteBlockKind.check:
        void tick() {
          unawaited(HapticFeedback.selectionClick());
          unawaited(stickies.save(note.copyWith(body: toggleCheck(note.body, block.line))));
        }
        return Semantics(
          checked: block.done,
          child: Tap(
            label: block.text,
            onTap: tick,
            scale: .98,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Ph(block.done ? PhIcon.checkCircle : PhIcon.circle, size: 20, color: l.t2),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      block.text,
                      style: sys(
                        15,
                        block.done ? l.t2 : l.tx,
                        line: 20,
                      ).copyWith(decoration: block.done ? TextDecoration.lineThrough : null, decorationColor: l.t2),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      case NoteBlockKind.command:
        return Container(
          padding: EdgeInsets.fromLTRB(8, 4, onRun == null ? 8 : 0, 4),
          decoration: BoxDecoration(color: l.fill, borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              Expanded(
                child: Text(block.text, maxLines: 3, overflow: TextOverflow.ellipsis, style: mono(12, l.tx, line: 17)),
              ),
              if (onRun != null)
                Tap(
                  label: 'Run ${block.text}',
                  onTap: () => onRun!(block.text),
                  child: SizedBox.square(
                    dimension: 40,
                    child: Center(child: Ph(PhIcon.play, size: 17, color: l.blue)),
                  ),
                ),
            ],
          ),
        );
      case NoteBlockKind.code:
        return Text(block.text, maxLines: 8, overflow: TextOverflow.ellipsis, style: mono(12, l.tx, line: 17));
      case NoteBlockKind.bullet:
        // Longer lines go on under their own words, not under the dot.
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 15, child: Text('•', style: sys(16, l.t2, line: 22))),
            Expanded(child: Text(block.text, style: sys(16, l.tx, line: 22))),
          ],
        );
      case NoteBlockKind.text || NoteBlockKind.gap:
        return Text(block.text, style: sys(16, l.tx, line: 22));
    }
  }
}
