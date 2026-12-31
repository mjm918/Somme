import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../features/automations/automations_model.dart';
import '../features/board/board_keep.dart';
import '../features/notes/notes_model.dart';
import '../features/secrets/secrets_model.dart';
import 'big_page.dart';
import 'board_page.dart';
import 'boards_page.dart';
import 'flows_page.dart';
import 'icons.dart';
import 'keys_page.dart';
import 'look.dart';
import 'notes_page.dart';
import 'parts.dart';
import 'secrets_page.dart';
import 'snippets_page.dart';

/// What the user saved, on any of their devices.
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([core.library, stickies, secretStore, automations, keptBoards]),
    builder: (context, _) {
      final library = core.library;
      final last = [
        for (final note in stickies.live)
          (
            note.updatedAt,
            ListRow(
              icon: PhIcon.note,
              title: note.line,
              sub: ['Note', ?placeOfNote(note)?.toLowerCaseFirst, whenWas(note.updatedAt)].join(' · '),
              onTap: () => openNote(context, note),
            ),
          ),
        for (final board in keptBoards.all)
          (
            board.updatedAt,
            ListRow(icon: PhIcon.chalkboard, title: board.name, sub: 'Board · ${whenWas(board.updatedAt)}', onTap: () => openBoard(context, board.id)),
          ),
      ]..sort((a, b) => b.$1.compareTo(a.$1));
      final tiles = [
        _Tile(PhIcon.note, 'Notes', stickies.live.length, () => openNotes(context)),
        _Tile(PhIcon.chalkboard, 'Boards', keptBoards.all.length, () => openBoards(context)),
        _Tile(PhIcon.lockKey, 'Secrets', secretStore.all.length, () => openSecrets(context)),
        _Tile(PhIcon.flowArrow, 'Automations', automations.saved.length, () => openFlows(context)),
        _Tile(PhIcon.codeBlock, 'Snippets', library.snippets.length, () => openSnippets(context)),
        _Tile(PhIcon.key, 'Keys', library.keys.length, () => openKeys(context)),
      ];
      return BigPage(
        title: 'Library',
        onPull: () async {
          await Future.wait([library.reload(), stickies.reload(), secretStore.reload(), automations.reload(), keptBoards.reload()]);
        },
        buttons: Builder(
          builder: (at) => RoundButton(
            PhIcon.plus,
            label: 'New note, board, secret or snippet',
            onTap: () => showMenuOf(at, [
              MenuChoice('New Note', PhIcon.notePencil, () => openNote(context, newNote(color: 'yellow'))),
              MenuChoice('New Board', PhIcon.chalkboard, () => openBoard(context)),
              MenuChoice('New Secret', PhIcon.lockKey, () => openSecrets(context, fresh: true)),
              MenuChoice('New Snippet', PhIcon.codeBlock, () => openSnippet(context, null)),
            ]),
          ),
        ),
        children: [
          CardGrid(tiles),
          if (last.isNotEmpty) ...[
            const SizedBox(height: 16),
            Part('Last changed', RowCard([for (final (_, row) in last.take(4)) row])),
          ],
        ],
      );
    },
  );
}

extension on String {
  String get toLowerCaseFirst => isEmpty ? this : this[0].toLowerCase() + substring(1);
}

class _Tile extends StatelessWidget {
  const _Tile(this.icon, this.name, this.count, this.onTap);
  final PhIcon icon;
  final String name;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Tap(
      onTap: onTap,
      child: RaisedCard(
        padding: const EdgeInsets.all(11),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Ph(icon, size: 28, color: l.tx),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sys(17, l.tx, weight: FontWeight.w600, line: 22),
                    ),
                  ),
                  Text('$count', style: sys(15, l.t2, line: 20)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
