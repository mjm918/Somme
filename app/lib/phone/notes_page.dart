import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../features/notes/notes_model.dart';
import '../src/rust/api/notes.dart' as rs;
import 'icons.dart';
import 'look.dart';
import 'note_paper.dart';
import 'parts.dart';
import 'server_page.dart';
import 'snippets_page.dart';

void openNotes(BuildContext context) => unawaited(Navigator.of(context).push(pageOf<void>((_) => const NotesPage())));

/// Opens a note to write in. One without an id is new.
void openNote(BuildContext context, rs.NoteDto note) => unawaited(Navigator.of(context).push(pageOf<void>(over: true, (_) => NotePage(note))));

/// Where a note belongs, in a few words.
String? placeOfNote(rs.NoteDto note) {
  final names = [
    for (final host in core.library.hosts)
      if (note.hosts.contains(host.id)) host.label,
  ];
  if (names.isNotEmpty) return 'On ${names.length > 2 ? '${names.first} and ${names.length - 1} more' : names.join(' and ')}';
  final folder = note.folder;
  return folder == null ? null : 'In ${folder.split('/').where((part) => part.isNotEmpty).lastOrNull ?? folder}';
}

/// Runs a note's command on the server the note is on, or asks where.
void runFromNote(BuildContext at, rs.NoteDto note, String command) {
  final on = [
    for (final host in core.library.sshHosts)
      if (note.hosts.contains(host.id)) host,
  ];
  on.length == 1 ? openTerminalOn(at, on.single, run: command) : unawaited(runSomewhere(at, command));
}

/// All notes, two in a row.
class NotesPage extends StatefulWidget {
  const NotesPage({super.key});

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  bool _put = false;

  void _menu(BuildContext at, rs.NoteDto note) => unawaited(
    showMenuOf(at, [
      MenuChoice(note.pinned ? 'Unpin' : 'Pin', PhIcon.pushPin, () => unawaited(stickies.save(note.copyWith(pinned: !note.pinned)))),
      MenuChoice(note.archived ? 'Bring Back' : 'Put Away', PhIcon.archive, () => unawaited(stickies.save(note.copyWith(archived: !note.archived)))),
      MenuChoice('Delete', PhIcon.trash, () => unawaited(deleteNote(context, note)), danger: true),
    ]),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([stickies, core.library]),
    builder: (context, _) {
      final shown = [...(_put ? stickies.archived : stickies.live)]
        ..sort((a, b) => a.pinned == b.pinned ? b.updatedAt.compareTo(a.updatedAt) : (a.pinned ? -1 : 1));
      return PhonePage(
        title: _put ? 'Put Away' : 'Notes',
        onPull: stickies.reload,
        end: ButtonPair([
          (PhIcon.notePencil, 'New note', () => openNote(context, newNote(color: 'yellow'))),
          (_put ? PhIcon.note : PhIcon.archive, _put ? 'Show the notes in use' : 'Show those put away', () => setState(() => _put = !_put)),
        ]),
        children: [
          if (shown.isEmpty)
            _put
                ? const NothingYet(PhIcon.archive, 'Nothing put away', 'Hold a note to put it away. It stays here until you need it.')
                : NothingYet(
                    PhIcon.note,
                    'No notes yet',
                    'Write down what you must not forget. A note can belong to a server, and hold commands to run.',
                    action: 'New Note',
                    onAction: () => openNote(context, newNote(color: 'yellow')),
                  )
          else
            _Columns([
              for (final note in shown)
                Builder(
                  key: ValueKey(note.id),
                  builder: (at) => NotePaper(
                    note,
                    onTap: () => openNote(context, note),
                    onLong: (at) => _menu(at, note),
                    onRun: (command) => runFromNote(at, note, command),
                    foot: [if (note.pinned) 'Pinned', ?placeOfNote(note)].join(' · ').nothing,
                  ),
                ),
            ]),
        ],
      );
    },
  );
}

extension on String {
  String? get nothing => isEmpty ? null : this;
}

/// Papers of any height in two columns, one after the other.
class _Columns extends StatelessWidget {
  const _Columns(this.papers);
  final List<Widget> papers;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Large words need the whole width.
      final across = MediaQuery.textScalerOf(context).scale(10) > 13 ? 1 : (box.maxWidth > 560 ? 3 : 2);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var column = 0; column < across; column++) ...[
            if (column > 0) const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = column; i < papers.length; i += across) ...[papers[i], const SizedBox(height: 8)],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

/// True when it is gone.
Future<bool> deleteNote(BuildContext context, rs.NoteDto note) async {
  final yes = await askSheet(context, title: 'Delete this note?', text: 'It goes from all your devices.', yes: 'Delete', danger: true);
  if (yes) await stickies.delete(note.id);
  return yes;
}

/// One note, to write in. What is typed is saved by itself.
class NotePage extends StatefulWidget {
  const NotePage(this.note, {super.key});
  final rs.NoteDto note;

  @override
  State<NotePage> createState() => _NotePageState();
}

class _NotePageState extends State<NotePage> with WidgetsBindingObserver {
  late rs.NoteDto _note = widget.note;
  late final _title = TextEditingController(text: _note.title);
  late final _body = TextEditingController(text: _note.body);
  Timer? _soon;
  Future<void> _saving = Future.value();
  bool _gone = false;

  /// A new note can come with words in it: those are kept too when nothing
  /// more is written.
  late bool _kept = _note.id.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _title.addListener(_typed);
    _body.addListener(_typed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _save();
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  /// The phone may end Somme at any time once it is put away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) _save();
  }

  void _typed() {
    if (_title.text == _note.title && _body.text == _note.body) return;
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 900), _save);
  }

  void _change(rs.NoteDto note) {
    setState(() => _note = note);
    _write(note);
  }

  void _save() {
    _soon?.cancel();
    if (_gone || (_kept && _title.text == _note.title && _body.text == _note.body)) return;
    // A new note with nothing in it is not kept.
    if (_note.id.isEmpty && _title.text.trim().isEmpty && _body.text.trim().isEmpty) return;
    _write(_note = _note.copyWith(title: _title.text, body: _body.text));
  }

  /// One after the other: a new note has its id only once it was saved.
  void _write(rs.NoteDto note) {
    if (note.id.isEmpty && note.title.trim().isEmpty && note.body.trim().isEmpty) return;
    _kept = true;
    _saving = _saving.then((_) async {
      final saved = await stickies.save(note.id.isEmpty && _note.id.isNotEmpty ? _withId(note, _note) : note);
      if (saved != null && _note.id.isEmpty) _note = _withId(_note, saved);
    });
  }

  static rs.NoteDto _withId(rs.NoteDto note, rs.NoteDto from) => rs.NoteDto(
    id: from.id,
    title: note.title,
    body: note.body,
    color: note.color,
    pinned: note.pinned,
    floating: note.floating,
    folded: note.folded,
    archived: note.archived,
    hosts: note.hosts,
    folder: note.folder,
    createdAt: from.createdAt,
    updatedAt: from.updatedAt,
  );

  Future<void> _delete() async {
    if (_note.id.isEmpty) {
      _gone = true;
      return Navigator.of(context).pop();
    }
    if (!await deleteNote(context, _note) || !mounted) return;
    _gone = true;
    Navigator.of(context).pop();
  }

  void _more(BuildContext at) => unawaited(
    showMenuOf(at, [
      MenuChoice(_note.pinned ? 'Unpin' : 'Pin', PhIcon.pushPin, () => _change(_note.copyWith(pinned: !_note.pinned))),
      MenuChoice('Belongs to a Server', PhIcon.hardDrives, () => unawaited(_pickHosts())),
      MenuChoice('Delete', PhIcon.trash, () => unawaited(_delete()), danger: true),
    ]),
  );

  Future<void> _pickHosts() => showSheetOf<void>(
    context,
    (context) => StatefulBuilder(
      builder: (context, redraw) {
        final l = Look.of(context);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Which servers?',
              textAlign: TextAlign.center,
              style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
            ),
            const SizedBox(height: 4),
            Text('The note shows on their pages.', textAlign: TextAlign.center, style: sys(16, l.t2, line: 21)),
            const SizedBox(height: 14),
            RowCard([
              for (final host in core.library.hosts)
                ListRow(
                  icon: PhIcon.hardDrives,
                  title: host.label,
                  end: Ph(_note.hosts.contains(host.id) ? PhIcon.checkCircle : PhIcon.circle, size: 24, color: _note.hosts.contains(host.id) ? l.blue : l.t2),
                  onTap: () {
                    final has = _note.hosts.contains(host.id);
                    _change(_note.copyWith(hosts: has ? [..._note.hosts.where((id) => id != host.id)] : [..._note.hosts, host.id]));
                    redraw(() {});
                  },
                ),
            ]),
            const SizedBox(height: 14),
            SolidButton('Done', main: true, onTap: () => Navigator.of(context).pop()),
          ],
        );
      },
    ),
  );

  /// Puts a mark at the start of the line the cursor is in.
  void _mark(String mark) {
    final text = _body.text;
    final at = _body.selection.isValid ? _body.selection.start : text.length;
    final start = at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;
    if (text.startsWith(mark, start)) return;
    _body.value = TextEditingValue(
      text: text.replaceRange(start, start, mark),
      selection: TextSelection.collapsed(offset: at + mark.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final colour = noteColour(l, _note.color);
    final place = placeOfNote(_note);
    return PhonePage(
      title: _note.id.isEmpty ? 'New Note' : 'Note',
      sub: place,
      close: true,
      spaced: 4,
      end: Builder(
        builder: (at) => RoundButton(PhIcon.dotsThree, label: 'Pin, server or delete', onTap: () => _more(at)),
      ),
      under: Glass(
        radius: 24,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              _Sign(PhIcon.list, 'Something to tick off', () => _mark('- [ ] ')),
              _Sign(PhIcon.terminal, 'A command to run', () => _mark(r'$ ')),
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  children: [
                    for (final name in ['', ...noteColours.keys].reversed)
                      Tap(
                        label: name.isEmpty ? 'No colour' : name,
                        selected: _note.color == name,
                        onTap: () => _change(_note.copyWith(color: name)),
                        child: SizedBox(
                          width: 34,
                          child: Center(
                            child: Container(
                              width: 24,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: noteColour(l, name) ?? l.fill, shape: BoxShape.circle),
                              child: _note.color == name ? Ph(PhIcon.check, size: 13, color: name.isEmpty ? l.tx : const Color(0xFF000000)) : null,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
      children: [
        Container(
          constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).height * .42),
          decoration: ShapeDecoration(
            color: colour == null ? l.card : Color.alphaBlend(colour.withValues(alpha: l.dark ? .13 : .16), l.card),
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(26),
              side: BorderSide(color: colour?.withValues(alpha: .3) ?? l.rim, width: .5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CupertinoTextField(
                controller: _title,
                decoration: const BoxDecoration(),
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                style: sys(20, l.tx, weight: FontWeight.w700, line: 26),
                placeholder: 'Title',
                placeholderStyle: sys(20, l.t2, weight: FontWeight.w700, line: 26),
                cursorColor: l.blue,
                textInputAction: TextInputAction.next,
                textCapitalization: TextCapitalization.sentences,
                keyboardAppearance: l.dark ? Brightness.dark : Brightness.light,
              ),
              CupertinoTextField(
                controller: _body,
                autofocus: widget.note.id.isEmpty,
                decoration: const BoxDecoration(),
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                minLines: 10,
                maxLines: null,
                style: sys(17, l.tx, line: 25),
                placeholder: 'Write something',
                placeholderStyle: sys(17, l.t2, line: 25),
                cursorColor: l.blue,
                keyboardType: TextInputType.multiline,
                // A note holds commands as often as words.
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                textCapitalization: TextCapitalization.sentences,
                keyboardAppearance: l.dark ? Brightness.dark : Brightness.light,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Sign extends StatelessWidget {
  const _Sign(this.icon, this.says, this.onTap);
  final PhIcon icon;
  final String says;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
    label: says,
    onTap: onTap,
    child: SizedBox(
      width: 52,
      height: 48,
      child: Center(child: Ph(icon, size: 21, color: Look.of(context).tx)),
    ),
  );
}
