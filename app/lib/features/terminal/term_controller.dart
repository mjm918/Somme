import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../../src/rust/api/app.dart' show ApiError, TermSignal;
import '../../src/rust/api/secrets.dart' show SpottedDto;
import '../../src/rust/api/terminal.dart' as rs;
import '../secrets/secrets_model.dart';

/// One terminal, as the app sees it. The core says "something changed"; this
/// reads the new state once per drawn frame, however often that is said.
/// What a menu or a key can ask of the terminal in front.
enum TermCommand {
  copy,
  paste,
  selectAll,
  clear,
  find,
  findNext,
  findPrevious,
  zoomIn,
  zoomOut,
  zoomReset,
  scrollTop,
  scrollBottom,
  copyLastCommand,
  copyLastOutput,
}

/// How something told over a terminal is going.
enum NoteState { busy, done, failed }

/// A few words shown over a terminal for a while, like an upload going on.
class PaneNote {
  const PaneNote(this.id, this.text, this.state);
  final int id;
  final String text;
  final NoteState state;
}

String _items(int count) => count == 1 ? '1 item' : '$count items';

class TermController extends ChangeNotifier {
  TermController(this.id, {required this.label, required this.local, this.hostId, this.deviceId, this.joinedTab, this.replay = false, this.admin = false});

  final int id;
  final String label;
  final bool local;
  final String? hostId;

  /// Its shell has administrator rights: root's on a Mac, on Linux and on
  /// a server, an elevated one on Windows.
  final bool admin;

  /// The other computer of the user's this terminal runs on.
  final String? deviceId;

  /// The terminal there it joined, by its number. Null when it has a shell
  /// of its own. A joined one goes on there when it is closed here.
  final int? joinedTab;
  bool get joined => joinedTab != null;

  /// A recorded session being played back. Nothing can be typed into it.
  final bool replay;

  /// Set by the view that shows this terminal: puts text where typing
  /// goes, without running it.
  void Function(String text)? inserter;

  /// Set by the view that shows this terminal: puts text in the command
  /// box and nowhere else. It answers false when the box is not showing,
  /// as a program has the keyboard.
  bool Function(String text)? boxer;

  /// Puts text where the keyboard types: the command box at a prompt, the
  /// running program else.
  ///
  /// With administrator rights it goes to the command box or nowhere. A
  /// program that runs as root, or the password question, never gets text
  /// from a click elsewhere.
  void insert(String text) {
    if (admin) {
      _toBox(text);
      return;
    }
    final put = inserter;
    if (put != null) {
      put(text);
    } else {
      rs.termPaste(id: id, text: text);
    }
  }

  /// Set by the view that shows this terminal. It answers false when the
  /// command is not for it now, like a copy while another field has the
  /// keyboard.
  bool Function(TermCommand command)? commander;

  bool command(TermCommand what) => commander?.call(what) ?? false;

  /// Set by the tab that holds this terminal: the tab's other terminals,
  /// when what goes to one goes to all of them. Empty with broadcast off.
  List<int> Function()? mirrors;

  /// Shows a note about an administrator terminal. Set by the app.
  static void Function(String note, {bool bad})? says;

  /// Puts text in an administrator terminal's box. False, with a note,
  /// when the box is not showing: nothing was sent.
  bool _toBox(String text) {
    if (boxer?.call(text) ?? false) return true;
    says?.call('This terminal has administrator rights and is busy, so nothing was sent to it.', bad: true);
    return false;
  }

  /// Runs a script, as if it was typed and Enter pressed. With broadcast
  /// on, it runs in the tab's other terminals too.
  ///
  /// With administrator rights nothing runs from a click elsewhere, be it
  /// a snippet, a note or a list: the script waits in the box for Enter,
  /// and this answers false.
  bool run(String script) {
    if (admin) {
      if (_toBox(script)) says?.call('This terminal has administrator rights, so the script waits in the box. Press Enter to run it.');
      return false;
    }
    rs.termRun(id: id, text: script);
    for (final other in mirrors?.call() ?? const <int>[]) {
      rs.termRun(id: other, text: script);
    }
    return true;
  }

  String? _whenConnected;

  /// Runs a script once the session is connected: at once when it is.
  void runWhenConnected(String script) {
    if (frame?.status == rs.StatusKind.connected) {
      run(script);
    } else {
      _whenConnected = script;
    }
  }

  /// A token just pasted, offered to keep as a secret.
  final spotted = ValueNotifier<SpottedDto?>(null);

  // ---- notes and dropped files

  /// How long a note about something finished stays.
  static const _noteTime = Duration(seconds: 6);

  /// What is told over the terminal now, oldest first.
  final notes = ValueNotifier<List<PaneNote>>(const []);
  int _nextNote = 0;

  /// Tells something that is going on. The number names it for [endNote].
  int addNote(String text) {
    final id = ++_nextNote;
    notes.value = [...notes.value, PaneNote(id, text, NoteState.busy)];
    return id;
  }

  /// Takes a note away at once.
  void dropNote(int id) {
    if (_disposed) return;
    notes.value = [...notes.value.where((note) => note.id != id)];
  }

  /// Says how it ended. The note goes after a while.
  void endNote(int id, String text, NoteState state) {
    if (_disposed) return;
    notes.value = [
      for (final note in notes.value)
        if (note.id == id) PaneNote(id, text, state) else note,
    ];
    Timer(_noteTime, () {
      if (!_disposed) notes.value = [...notes.value.where((note) => note.id != id)];
    });
  }

  /// A live shell takes dropped files; a recording or a closed one doesn't.
  bool get takesDrops => !replay && frame?.status == rs.StatusKind.connected;

  /// Files and folders dragged onto the terminal. On this computer, a text
  /// file goes to `openFile` and a folder becomes the shell's folder;
  /// anything else is typed in as a path. On a server, all of it is copied
  /// into the shell's folder there.
  Future<void> dropped(List<String> paths, {required void Function(String path) openFile}) async {
    if (paths.isEmpty || !takesDrops) return;
    focusAsk.value++;
    if (!local) return _upload(paths);
    final sorted = await rs.termDropSort(paths: paths);
    if (_disposed) return;
    final rest = <(bool, String)>[];
    var skipped = 0;
    for (final item in sorted) {
      if (item.kind == rs.DropKind.text) {
        openFile(item.path);
        continue;
      }
      final word = item.word;
      if (word == null) {
        skipped++;
      } else {
        rest.add((item.kind == rs.DropKind.folder, word));
      }
    }
    if (skipped > 0) {
      endNote(addNote(''), "Didn't type ${_items(skipped)}. The name has characters the shell would act on.", NoteState.failed);
    }
    // One folder becomes the shell's folder, when the shell waits for a command.
    if (rest.length == 1 && rest.first.$1 && skipped == 0 && rs.termShellWaits(id: id)) {
      run(rs.termCdCommand(word: rest.first.$2));
      return;
    }
    if (rest.isNotEmpty) insert('${[for (final (_, word) in rest) word].join(' ')} ');
  }

  Future<void> _upload(List<String> paths) async {
    final note = addNote('Uploading ${_items(paths.length)}…');
    try {
      final done = await rs.termUpload(id: id, paths: paths);
      endNote(note, 'Uploaded ${done.files == 1 ? '1 file' : '${done.files} files'} to ${done.dir}', NoteState.done);
    } on Object catch (e) {
      endNote(note, 'Upload failed. ${e is ApiError ? e.message : e}', NoteState.failed);
    }
  }

  rs.Frame? frame;

  /// Every block, oldest first. Finished ones are read once and kept.
  final List<rs.BlockInfo> blocks = [];

  /// When each running block started, by its id, for a clock that ticks.
  final Map<int, DateTime> started = {};

  /// Rings once for each bell, so views can flash.
  final bell = ValueNotifier<int>(0);

  /// Rings when this terminal should take the keyboard: panes moved
  /// around it, and the keyboard may have been left with none of them.
  final focusAsk = ValueNotifier<int>(0);

  /// Rings when the shell takes a command, starts it, or is back at its
  /// prompt. The frame that shows it comes right after.
  final phase = ValueNotifier<int>(0);

  bool _scheduled = false;
  bool _disposed = false;
  final Map<int, _Screen> _screens = {};

  /// How many blocks' rows are kept read: enough for a screenful and some
  /// scrolling, not every command the shell ever ran.
  static const _keptScreens = 24;

  /// Bumped when terminal colors or the font change: every kept row is old.
  int _look = 0;

  String get title {
    final t = frame?.title ?? '';
    return t.isEmpty ? label : t;
  }

  /// The core has something new. Read it with the next frame.
  void changed() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _scheduled = false;
      if (!_disposed) refresh();
    });
  }

  String? _kept;

  /// The name a shell on this computer goes on under when Somme ends
  /// without being quit. Null while there is none.
  String? get kept => _kept ??= local && !replay && !admin ? rs.termKept(id: id) : null;

  void signal(TermSignal signal) {
    // It may have ended, or be a new one.
    if (signal == TermSignal.statusChanged) _kept = null;
    if (signal == TermSignal.bell) bell.value++;
    if (signal == TermSignal.phaseChanged) phase.value++;
    changed();
  }

  void refresh() {
    final old = frame;
    var from = blocks.indexWhere((b) => b.phase != rs.BlockPhase.done);
    if (from < 0) from = blocks.length;
    var next = rs.termFrame(id: id, fromBlock: from);
    if (next == null) return;
    // Blocks were cleared or laid out again: everything kept is old.
    if (next.blocksLen < from || (old != null && next.layoutEpoch != old.layoutEpoch)) {
      from = 0;
      _screens.clear();
      next = rs.termFrame(id: id, fromBlock: 0) ?? next;
    }
    if (from < blocks.length) blocks.removeRange(from, blocks.length);
    blocks.addAll(next.blocks);
    final now = DateTime.now();
    for (final b in next.blocks) {
      if (b.phase == rs.BlockPhase.done) {
        started.remove(b.id);
      } else {
        started.putIfAbsent(b.id, () => now.subtract(Duration(milliseconds: b.tookMs)));
      }
    }
    frame = next;
    secretStore.watch(this);
    final waiting = _whenConnected;
    if (waiting != null && next.status == rs.StatusKind.connected) {
      _whenConnected = null;
      run(waiting);
    }
    notifyListeners();
  }

  /// Terminal colors or the font changed.
  void lookChanged() {
    _look++;
    _screens.clear();
    notifyListeners();
  }

  rs.BlockInfo? block(int id) {
    for (var i = blocks.length - 1; i >= 0; i--) {
      if (blocks[i].id == id) return blocks[i];
    }
    return null;
  }

  /// Rows `first..first + count` of a block, or of the main screen when
  /// [block] is null. Rows already read are kept until they can change.
  List<rs.RowData?> rows(int? block, int first, int count) {
    final f = frame;
    if (f == null || count <= 0) return const [];
    final done = block != null && this.block(block)?.phase == rs.BlockPhase.done;
    // A finished block never changes. A live screen may, with every change.
    final stamp = done ? -1 : f.generation;
    // The screens read last are kept, the newest last: an old block's rows
    // are read again if it is scrolled back to.
    final screen = _screens.remove(block ?? -1) ?? _Screen();
    _screens[block ?? -1] = screen;
    while (_screens.length > _keptScreens) {
      _screens.remove(_screens.keys.first);
    }
    if (screen.stamp != stamp || screen.look != _look) {
      screen.rows.clear();
      screen.stamp = stamp;
      screen.look = _look;
    }
    var missing = false;
    for (var i = first; i < first + count; i++) {
      if (!screen.rows.containsKey(i)) {
        missing = true;
        break;
      }
    }
    if (missing) {
      final got = rs.termRows(id: id, block: block, first: first, count: count);
      for (var i = 0; i < got.length; i++) {
        screen.rows[first + i] = got[i];
      }
      // Keep what is near the view, not a whole long history.
      if (screen.rows.length > 2400) {
        screen.rows.removeWhere((row, _) => row < first - 600 || row > first + count + 600);
      }
    }
    return [for (var i = first; i < first + count; i++) screen.rows[i]];
  }

  @override
  void dispose() {
    _disposed = true;
    secretStore.forget(id);
    bell.dispose();
    focusAsk.dispose();
    phase.dispose();
    notes.dispose();
    super.dispose();
  }
}

class _Screen {
  int stamp = -2;
  int look = -1;
  final Map<int, rs.RowData> rows = {};
}
