import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../features/board/board_keep.dart';
import '../features/notes/notes_model.dart';
import '../features/secrets/secrets_model.dart';
import '../features/terminal/term_controller.dart';
import '../src/rust/api/data.dart' as data;
import 'board_page.dart';
import 'computers.dart';
import 'files_page.dart' show FindBar;
import 'home.dart';
import 'icons.dart';
import 'look.dart';
import 'notes_page.dart';
import 'open_terms.dart';
import 'parts.dart';
import 'secrets_page.dart';
import 'server_page.dart';
import 'snippets_page.dart';
import 'terminal_page.dart';

void openSearch(BuildContext context) => unawaited(
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (_, _, _) => const SearchPage(),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    ),
  ),
);

/// One thing that can be found: what it is called, and what else it is
/// known by.
class _Found {
  const _Found(this.kind, this.icon, this.title, this.sub, this.words, this.open, {this.code = false});
  final String kind;
  final PhIcon icon;
  final String title, sub, words;
  final VoidCallback open;
  final bool code;
}

/// Finds a server, a terminal, or anything saved, and connects to an address
/// that is not saved yet.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _field = TextEditingController();

  @override
  void initState() {
    super.initState();
    _field.addListener(_redraw);
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  List<_Found> _all(BuildContext context) => [
    for (final host in core.library.hosts)
      _Found(
        'Servers',
        PhIcon.hardDrives,
        host.label,
        addressOf(host),
        '${host.label} ${addressOf(host)} ${host.tags.join(' ')}',
        () => openServer(context, host),
      ),
    for (final TermController term in openTerms.all)
      _Found(
        'Open now',
        PhIcon.terminalWindow,
        term.hostId != null ? term.label : folderName(term.frame?.cwdShort ?? term.title),
        computers.all.where((device) => device.id == term.deviceId).firstOrNull?.name ?? 'On a server',
        '${term.label} ${term.frame?.cwd ?? ''}',
        () => unawaited(Navigator.of(context).push(pageOf<void>((_) => TerminalPage(term, place: term.label)))),
      ),
    for (final snippet in core.library.snippets)
      _Found(
        'Snippets',
        PhIcon.codeBlock,
        snippet.label,
        oneLine(snippet.script),
        '${snippet.label} ${snippet.script}',
        () => openSnippet(context, snippet),
        code: true,
      ),
    for (final note in stickies.live)
      _Found('Notes', PhIcon.note, note.line, placeOfNote(note) ?? 'Note', '${note.title} ${note.body}', () => openNote(context, note)),
    for (final board in keptBoards.all)
      _Found('Boards', PhIcon.chalkboard, board.name, whenWasAlone(board.updatedAt), board.name, () => openBoard(context, board.id)),
    for (final secret in secretStore.all)
      _Found(
        'Secrets',
        PhIcon.lockKey,
        secret.name,
        secretStore.project(secret.project)?.name ?? 'Everywhere',
        '${secret.name} ${secret.note}',
        () => openSecrets(context, at: secret),
      ),
  ];

  /// An address typed whole, that no saved server has.
  data.QuickTarget? _target(String text) {
    // A plain word is more likely a name to find.
    if (!text.contains(RegExp(r'[@.:]')) || text.endsWith('.') || text.endsWith('@')) return null;
    final target = data.quickTarget(text: text);
    if (target == null) return null;
    final known = core.library.hosts.any(
      (host) => host.address == target.address && host.port == target.port && (target.user == null || core.library.userOf(host) == target.user),
    );
    return known ? null : target;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([core.library, stickies, secretStore, openTerms, keptBoards]),
    builder: (context, _) {
      final l = Look.of(context);
      final safe = MediaQuery.paddingOf(context), keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final text = _field.text.trim();
      final all = _all(context);
      final found = text.isEmpty
          ? const <_Found>[]
          : [
              for (final one in data.rank(query: text, texts: [for (final one in all) one.words]).take(24)) all[one.index],
            ];
      final parts = <String, List<_Found>>{};
      for (final one in text.isEmpty ? all.where((one) => one.kind == 'Servers' || one.kind == 'Open now') : found) {
        (parts[one.kind] ??= []).add(one);
      }
      final target = text.isEmpty ? null : _target(text);
      return Ground(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(12, safe.top + 6, 12, (keyboard > 0 ? keyboard : safe.bottom) + 72),
              children: [
                if (target != null) ...[
                  RowCard([
                    ListRow(
                      icon: PhIcon.plugs,
                      title: 'Connect to ${target.address}',
                      sub: target.user == null ? 'It is not saved yet' : 'As ${target.user}, not saved yet',
                      end: SolidButton('Add', main: true, round: true, height: 40, size: 16, onTap: () => unawaited(addServer(context, address: text))),
                    ),
                  ]),
                  const SizedBox(height: 16),
                ],
                if (text.isNotEmpty && found.isEmpty && target == null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 60, 18, 0),
                    child: Text(
                      'Nothing is called “$text”. Type an address like deploy@10.0.0.7 to connect to it.',
                      textAlign: TextAlign.center,
                      style: sys(16, l.t2, line: 21),
                    ),
                  ),
                for (final MapEntry(key: kind, value: some) in parts.entries) ...[
                  Part(
                    kind,
                    RowCard([for (final one in some.take(6)) ListRow(icon: one.icon, title: one.title, sub: one.sub, code: one.code, onTap: one.open)]),
                  ),
                  const SizedBox(height: 16),
                ],
              ],
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: keyboard > 0 ? keyboard + 8 : safe.bottom + 6,
              child: FindBar(
                controller: _field,
                hint: 'Servers, notes, commands',
                onClose: () => Navigator.of(context).pop(),
                onDone: () => found.isNotEmpty ? found.first.open() : (target != null ? unawaited(addServer(context, address: text)) : null),
              ),
            ),
          ],
        ),
      );
    },
  );
}
