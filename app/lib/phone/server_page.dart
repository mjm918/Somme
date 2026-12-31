import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../features/notes/notes_model.dart';
import '../features/terminal/term_controller.dart';
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/terminal.dart' as rs;
import 'files_page.dart';
import 'home.dart';
import 'icons.dart';
import 'look.dart';
import 'note_paper.dart';
import 'notes_page.dart';
import 'open_terms.dart';
import 'parts.dart';
import 'running.dart';
import 'server_edit.dart';
import 'snippets_page.dart';
import 'terminal_page.dart';
import 'tunnels_page.dart';

String addressOf(data.HostDto host) => [?core.library.userOf(host), host.address].join('@');

void openServer(BuildContext context, data.HostDto host) => unawaited(Navigator.of(context).push(pageOf<void>((_) => ServerPage(host.id))));

/// A new terminal on a server. With [run] it runs that once it is there.
void openTerminalOn(BuildContext context, data.HostDto host, {String? run}) {
  if (!core.work.canOpen(host)) {
    return core.notes.show('This server has no user name yet. Add one with Edit.', bad: true);
  }
  openTerminal(context, () {
    final term = openTerms.openHost(host);
    if (run != null) term.runWhenConnected(run);
    return term;
  }, addressOf(host));
}

/// Adds a server, and goes to it when that was asked for.
Future<void> addServer(BuildContext context, {String? address}) async {
  final done = await ServerEdit.show(context, address: address);
  if (done == null || !context.mounted) return;
  final (host, connect) = done;
  connect ? openTerminalOn(context, host) : openServer(context, host);
}

/// Everything about one server.
class ServerPage extends StatelessWidget {
  const ServerPage(this.id, {super.key});
  final String id;

  Future<void> _delete(BuildContext context, data.HostDto host) async {
    final yes = await askSheet(
      context,
      title: 'Delete “${host.label}”?',
      text: 'It goes from Somme on all your devices. Nothing changes on the server itself.',
      yes: 'Delete',
      danger: true,
    );
    if (!yes || !context.mounted) return;
    try {
      await data.hostDelete(id: host.id);
      await core.library.reload();
      if (context.mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([core.library, openTerms, stickies]),
    builder: (context, _) {
      final host = core.library.hosts.where((host) => host.id == id).firstOrNull;
      if (host == null)
        return const PhonePage(title: 'Server', children: [NothingYet(PhIcon.hardDrives, 'This server is gone', 'It was deleted on one of your devices.')]);
      final shell = host.protocol == 'ssh';
      final open = openTerms.onHost(id);
      final snippets = core.library.snippets;
      final notes = [...stickies.live.where((note) => note.hosts.contains(id))];
      void files() => openFiles(context, host);
      return PhonePage(
        title: host.label,
        sub: addressOf(host),
        end: Builder(
          builder: (at) => RoundButton(
            PhIcon.dotsThree,
            label: 'Edit, copy or delete',
            onTap: () => unawaited(
              showMenuOf(at, [
                MenuChoice('Edit', PhIcon.pencilSimple, () => unawaited(ServerEdit.show(context, host: host))),
                MenuChoice('Copy Address', PhIcon.copy, () {
                  unawaited(Clipboard.setData(ClipboardData(text: host.address)));
                  core.notes.show('Address copied');
                }),
                MenuChoice('Delete', PhIcon.trash, () => unawaited(_delete(context, host)), danger: true),
              ]),
            ),
          ),
        ),
        children: [
          if (shell)
            Row(
              children: [
                Expanded(child: _Big(PhIcon.terminalWindow, 'Terminal', main: true, onTap: () => openTerminalOn(context, host))),
                const SizedBox(width: 8),
                Expanded(child: _Big(PhIcon.folder, 'Files', onTap: files)),
                const SizedBox(width: 8),
                Expanded(child: _Big(PhIcon.arrowsLeftRight, 'Tunnels', onTap: () => openTunnels(context, host))),
              ],
            )
          else
            _Big(PhIcon.folder, 'Files', main: true, onTap: files),
          if (open.isNotEmpty) Part('Open now', RowCard([for (final term in open) _OpenRow(term)])),
          if (shell && snippets.isNotEmpty)
            Part(
              'Snippets',
              RowCard([
                for (final snippet in snippets.take(4))
                  ListRow(
                    title: snippet.label,
                    sub: oneLine(snippet.script),
                    code: true,
                    end: SolidButton('Run', round: true, height: 36, size: 16, onTap: () => openTerminalOn(context, host, run: snippet.script)),
                    onTap: () => openSnippet(context, snippet),
                  ),
                if (snippets.length > 4)
                  ListRow(
                    title: 'All ${snippets.length} snippets',
                    chevron: true,
                    onTap: () => openSnippets(context, on: host),
                  ),
              ]),
            ),
          Part(
            notes.length > 1 ? 'Notes' : 'Note',
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final note in notes) ...[
                  NotePaper(
                    note,
                    onTap: () => openNote(context, note),
                    onRun: shell ? (command) => openTerminalOn(context, host, run: command) : null,
                  ),
                  const SizedBox(height: 8),
                ],
                RowCard([
                  ListRow(
                    icon: PhIcon.notePencil,
                    title: notes.isEmpty ? 'Write a note about it' : 'New Note',
                    onTap: () => openNote(context, newNote(hosts: [id], color: 'yellow')),
                  ),
                ]),
              ],
            ),
          ),
          if (shell) _Keeps(host),
        ],
      );
    },
  );
}

/// The first line that does something.
String oneLine(String script) =>
    script.split('\n').map((line) => line.trim()).firstWhere((line) => line.isNotEmpty && !line.startsWith('#'), orElse: () => script.trim());

class _Big extends StatelessWidget {
  const _Big(this.icon, this.name, {this.main = false, required this.onTap});
  final PhIcon icon;
  final String name;
  final bool main;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final ink = main ? l.onMain : (you ? l.onFill : l.tx);
    return Tap(
      onTap: onTap,
      child: Container(
        height: 66,
        decoration: ShapeDecoration(
          color: main ? l.main : (you ? l.fill : l.card),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(you && main ? 33 : 18),
            side: main || you ? BorderSide.none : BorderSide(color: l.rim, width: .5),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Ph(icon, size: 24, color: ink),
            const SizedBox(height: 4),
            Text(
              name,
              textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
              style: sys(16, ink, weight: FontWeight.w600, line: 21),
            ),
          ],
        ),
      ),
    );
  }
}

/// A terminal that is open on this server.
class _OpenRow extends StatelessWidget {
  const _OpenRow(this.term);
  final TermController term;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: term,
    builder: (context, _) => ListRow(
      icon: PhIcon.terminalWindow,
      title: folderName(term.frame?.cwdShort ?? term.title),
      sub: termDoing(term),
      chevron: true,
      onTap: () => unawaited(Navigator.of(context).push(pageOf<void>((_) => TerminalPage(term, place: term.label)))),
    ),
  );
}

/// Whether terminals go on there while this phone is away.
class _Keeps extends StatefulWidget {
  const _Keeps(this.host);
  final data.HostDto host;

  @override
  State<_Keeps> createState() => _KeepsState();
}

class _KeepsState extends State<_Keeps> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  /// A terminal that was opened may have asked in between.
  @override
  void didUpdateWidget(_Keeps old) {
    super.didUpdateWidget(old);
    unawaited(_read());
  }

  Future<void> _read() async {
    try {
      final on = await rs.termKeeps(hostId: widget.host.id);
      if (mounted && on != _on) setState(() => _on = on);
    } on Object {
      // A server without a user name is asked about none of this.
    }
  }

  Future<void> _set(bool on) async {
    setState(() => _on = on);
    try {
      await rs.termSetKeeps(hostId: widget.host.id, keeps: on);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      unawaited(_read());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RowCard([SwitchRow('Keep terminals running', on: _on ?? false, onChanged: (on) => unawaited(_set(on)))]),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Text(
            'What runs there goes on when this phone sleeps or loses its connection. Somme puts a small program on the server for that. It counts for new terminals.',
            style: sys(14, l.t2, line: 19),
          ),
        ),
      ],
    );
  }
}
