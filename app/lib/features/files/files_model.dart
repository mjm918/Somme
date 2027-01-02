import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show confirm;
import '../../src/rust/api/app.dart' as api;
import '../../src/rust/api/data.dart' as data;
import '../../src/rust/api/editor.dart' as ed;
import '../../src/rust/api/files.dart' as fs;
import '../editor/editor_actions.dart' show askSecret;
import 'conflict_sheet.dart';
import 'trust_certificate.dart';

enum PaneState { picker, connecting, open }

enum SortBy { name, size, type, modified, permissions, owner }

/// The columns a side can show besides the name, in the order they show.
enum FileColumn { size, type, modified, permissions, owner }

/// The kind of error a call failed with, like `denied`.
String? errorKind(Object error) => error is api.ApiError ? error.kind : null;

/// What a file is, by its ending, the way FileZilla's Type column says it.
String typeOf(fs.FileEntry e) {
  if (e.isDir) return e.isSymlink ? 'Folder link' : 'Folder';
  final dot = e.name.lastIndexOf('.');
  if (dot <= 0 || dot == e.name.length - 1) return e.isSymlink ? 'Link' : 'File';
  return '${e.name.substring(dot + 1).toUpperCase()} file';
}

/// The permission bits in what a place gives: `drwxr-xr-x`, `rwxr-xr-x` or
/// `0755`. Null when it can't be read.
int? modeOf(String? text) {
  if (text == null || text.isEmpty) return null;
  if (RegExp(r'^[0-7]{3,4}$').hasMatch(text)) return int.parse(text, radix: 8) & 0x1ff;
  final bits = text.length == 10 ? text.substring(1) : text;
  if (bits.length != 9) return null;
  var mode = 0;
  for (var i = 0; i < 9; i++) {
    final c = bits[i];
    // s and t also mean the x is set.
    if (c != '-' && c != 'S' && c != 'T') mode |= 1 << (8 - i);
  }
  return mode;
}

/// `rwxr-xr-x` for a mode.
String modeText(int mode) {
  const letters = 'rwxrwxrwx';
  return [for (var i = 0; i < 9; i++) mode & (1 << (8 - i)) != 0 ? letters[i] : '-'].join();
}

/// One side of the file screen: a folder on this computer or on a host.
class FilePane extends ChangeNotifier {
  FilePane(this.side, this.files);

  /// 0 is the left side, 1 the right.
  final int side;
  final FilesModel files;

  PaneState state = PaneState.picker;
  fs.Place? place;

  /// "This computer", or the name of the host.
  String label = '';
  String? hostId;
  String home = '/';
  String path = '';

  /// Changes the login user may not make can be made with sudo here.
  bool hasSudo = false;

  List<fs.FileEntry> _all = const [];

  /// What the list shows: sorted, and without hidden files unless asked.
  List<fs.FileEntry> entries = const [];

  /// Paths of the picked rows.
  final Set<String> selected = {};

  /// Where a shift-click range starts.
  String? _anchor;

  /// The row the keyboard is on.
  String? cursor;

  bool loading = false;
  String? error;
  bool showHidden = false;
  SortBy sortBy = SortBy.name;
  bool ascending = true;

  /// The folders above the list, as a tree.
  late final FolderTree tree = FolderTree(this);

  /// Bumped when the source or folder changes, so late answers are dropped.
  int _round = 0;

  bool get isLocal => place is fs.Place_Local;
  bool get isOpen => state == PaneState.open && place != null;
  String? get session => switch (place) {
    fs.Place_Remote(:final session) => session,
    _ => null,
  };
  data.HostDto? get host => isLocal ? null : core.library.host(hostId);

  List<fs.FileEntry> get picked => [
    for (final e in entries)
      if (selected.contains(e.path)) e,
  ];

  /// The columns shown, by default the ones FileZilla shows on each side.
  Set<FileColumn> get columns {
    final saved = core.settings['filesColumns${isLocal ? 'Local' : 'Remote'}'];
    if (saved is List) {
      return {
        for (final name in saved)
          for (final c in FileColumn.values)
            if (c.name == name) c,
      };
    }
    return isLocal
        ? {FileColumn.size, FileColumn.type, FileColumn.modified}
        : {FileColumn.size, FileColumn.type, FileColumn.modified, FileColumn.permissions, FileColumn.owner};
  }

  void openLocal() {
    _leave();
    place = const fs.Place.local();
    label = 'This computer';
    hostId = null;
    hasSudo = false;
    home = fs.filesHome();
    state = PaneState.open;
    go(home);
  }

  Future<void> openHost(data.HostDto host) async {
    _leave();
    final round = _round;
    label = host.label;
    hostId = host.id;
    state = PaneState.connecting;
    error = null;
    notifyListeners();
    try {
      final opened = await fs.filesOpen(hostId: host.id);
      if (round != _round) {
        // The user picked something else while this was connecting.
        fs.filesClose(session: opened.id).ignore();
        return;
      }
      place = fs.Place.remote(session: opened.id);
      home = opened.home;
      hasSudo = opened.hasSudo;
      state = PaneState.open;
      await go(home);
    } on Object catch (e) {
      if (round != _round) return;
      // An FTPS server with a certificate of its own: asked about once, then
      // opened again with it trusted.
      if (untrustedCertificate(e) case final pin?) {
        state = PaneState.picker;
        notifyListeners();
        final trusted = await askTrustCertificate(host, pin);
        if (trusted != null && round == _round) return openHost(trusted);
        if (round != _round) return;
        error = 'Did not connect to ${host.label}: its certificate is not trusted.';
        notifyListeners();
        return;
      }
      state = PaneState.picker;
      error = 'Could not connect to ${host.label}: ${sayError(e)}';
      notifyListeners();
    }
  }

  /// Back to the list of places to open.
  void disconnect() {
    _leave();
    state = PaneState.picker;
    error = null;
    notifyListeners();
  }

  void _leave() {
    _round++;
    final old = place;
    if (old is fs.Place_Remote) {
      files._roots.remove(old.session);
      fs.filesClose(session: old.session).ignore();
    }
    place = null;
    _all = const [];
    entries = const [];
    selected.clear();
    _anchor = cursor = null;
    path = '';
    loading = false;
    hasSudo = false;
    tree.clear();
    files.syncOff();
  }

  /// Opens the folder [to]. [quiet] keeps a failure to itself and gives it
  /// back as the result, for synchronized browsing.
  Future<String?> go(String to, {bool quiet = false, bool follow = true}) async {
    final at = place;
    if (at == null) return 'Nothing is open.';
    final round = ++_round;
    final target = to.trim().isEmpty ? home : to.trim();
    loading = true;
    error = null;
    notifyListeners();
    try {
      final got = await fs.filesList(place: at, path: target);
      if (round != _round) return null;
      final from = path;
      final moved = target != path;
      path = target;
      _all = got;
      loading = false;
      if (moved) {
        selected.clear();
        _anchor = cursor = null;
      }
      _apply();
      tree.showPath(target, [for (final e in got) if (e.isDir) e]);
      if (moved && follow) files._moved(this, from, target);
      return null;
    } on Object catch (e) {
      if (round != _round) return null;
      loading = false;
      // The folder on screen stays. Only say what went wrong.
      if (path.isEmpty) {
        path = target;
        _all = const [];
        entries = const [];
        error = sayError(e);
      } else if (!quiet) {
        core.notes.show('Could not open $target: ${sayError(e)}', bad: true);
      }
      notifyListeners();
      return sayError(e);
    }
  }

  Future<void> reload() async {
    tree.forget(path);
    await go(path, follow: false);
  }

  void up() {
    final at = place;
    if (at == null) return;
    final parent = fs.filesParent(place: at, path: path);
    if (parent != null && parent != path) go(parent);
  }

  void goHome() => go(home);

  /// Whether [e] opens like a folder. A link on a server does not say what
  /// it points to, so it is tried as one.
  bool opens(fs.FileEntry e) => e.isDir || (e.isSymlink && !isLocal);

  /// Opens a folder, or a link on a server that may be one. When the link
  /// is not a folder, a note says so and the folder on screen stays. False
  /// when [e] is a plain file, which nothing was done with.
  bool open(fs.FileEntry e) {
    if (!opens(e)) return false;
    go(e.path);
    return true;
  }

  void toggleHidden() {
    showHidden = !showHidden;
    _apply();
    tree.changed();
  }

  void sort(SortBy by) {
    if (sortBy == by) {
      ascending = !ascending;
    } else {
      sortBy = by;
      ascending = true;
    }
    _apply();
  }

  void toggleColumn(FileColumn column) {
    final now = {...columns};
    if (!now.remove(column)) now.add(column);
    core.settings.set({
      'filesColumns${isLocal ? 'Local' : 'Remote'}': [
        for (final c in FileColumn.values)
          if (now.contains(c)) c.name,
      ],
    });
    notifyListeners();
  }

  void _apply() {
    final list = [
      for (final e in _all)
        if (showHidden || !e.name.startsWith('.')) e,
    ];
    int byName(fs.FileEntry a, fs.FileEntry b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
    list.sort((a, b) {
      // Folders always come first.
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      final c = switch (sortBy) {
        SortBy.name => byName(a, b),
        SortBy.modified => (a.modifiedAt ?? 0).compareTo(b.modifiedAt ?? 0),
        SortBy.size => a.size.compareTo(b.size),
        SortBy.type => typeOf(a).compareTo(typeOf(b)),
        SortBy.permissions => (a.permissions ?? '').compareTo(b.permissions ?? ''),
        SortBy.owner => (a.owner ?? '').compareTo(b.owner ?? ''),
      };
      final ordered = c == 0 ? byName(a, b) : c;
      return ascending ? ordered : -ordered;
    });
    entries = list;
    final there = {for (final e in list) e.path};
    selected.removeWhere((p) => !there.contains(p));
    if (cursor != null && !there.contains(cursor)) cursor = null;
    notifyListeners();
  }

  // ------------------------------------------------------------ picking rows

  int _indexOf(String? path) => path == null ? -1 : entries.indexWhere((e) => e.path == path);

  /// A click on a row. [toggle] is with Cmd or Ctrl, [range] with Shift.
  void pick(fs.FileEntry e, {bool toggle = false, bool range = false}) {
    if (range && _anchor != null) {
      final a = _indexOf(_anchor), b = _indexOf(e.path);
      if (a >= 0 && b >= 0) {
        selected
          ..clear()
          ..addAll([for (var i = a < b ? a : b; i <= (a < b ? b : a); i++) entries[i].path]);
      }
    } else if (toggle) {
      if (!selected.remove(e.path)) selected.add(e.path);
      _anchor = e.path;
    } else {
      selected
        ..clear()
        ..add(e.path);
      _anchor = e.path;
    }
    cursor = e.path;
    notifyListeners();
  }

  /// Picks the row of [path], when it is in the list.
  void pickPath(String path) {
    final i = _indexOf(path);
    if (i >= 0) pick(entries[i]);
  }

  /// Makes sure [e] is picked, for a right click or the start of a drag.
  void include(fs.FileEntry e) {
    if (selected.contains(e.path)) return;
    pick(e);
  }

  void clearPicked() {
    if (selected.isEmpty) return;
    selected.clear();
    notifyListeners();
  }

  void pickAll() {
    selected
      ..clear()
      ..addAll(entries.map((e) => e.path));
    notifyListeners();
  }

  /// Moves the keyboard row up or down. Returns its new index, or -1.
  int step(int by, {bool extend = false}) {
    if (entries.isEmpty) return -1;
    final from = _indexOf(cursor);
    final to = (from < 0 ? (by > 0 ? 0 : entries.length - 1) : from + by).clamp(0, entries.length - 1);
    pick(entries[to], range: extend);
    return to;
  }

  // ------------------------------------------------------------ changes

  /// Null when it worked, else what went wrong. A change the server refuses
  /// to the login user may be made with sudo, once the user says so.
  Future<String?> _do(Future<void> Function(fs.Place at, fs.AsRoot? root) work) async {
    final at = place;
    if (at == null) return 'Open a folder first.';
    try {
      await files.withRoot(at, label, (root) => work(at, root));
      await reload();
      return null;
    } on Object catch (e) {
      if (errorKind(e) == 'cancelled') return null;
      await reload();
      return sayError(e);
    }
  }

  String _here(fs.Place at, String name) => fs.filesJoin(place: at, dir: path, name: name);

  Future<String?> makeFolder(String name, {bool enter = false}) async {
    final at = place;
    final failed = await _do((at, root) => fs.filesMkdir(place: at, path: _here(at, name), asRoot: root));
    if (failed == null && enter && at != null && place == at) await go(_here(at, name));
    return failed;
  }

  Future<String?> makeFile(String name) async {
    final failed = await _do((at, root) => fs.filesCreate(place: at, path: _here(at, name), asRoot: root));
    if (failed == null && place != null) pickPath(_here(place!, name));
    return failed;
  }

  Future<String?> rename(fs.FileEntry e, String name) async {
    final failed = await _do((at, root) => fs.filesRename(place: at, from: e.path, to: _here(at, name), asRoot: root));
    if (failed == null && place != null) pickPath(_here(place!, name));
    return failed;
  }

  Future<String?> delete(List<fs.FileEntry> list) => _do((at, root) async {
    for (final e in list) {
      await fs.filesRemove(place: at, entry: e, asRoot: root);
    }
  });

  Future<String?> chmod(List<fs.FileEntry> list, int mode, {bool recursive = false}) => _do((at, root) async {
    for (final e in list) {
      await fs.filesChmod(place: at, entry: e, mode: mode, recursive: recursive, asRoot: root);
    }
  });

  /// `sftp://user@host:port/path`, or `ftp://`, for a file on a host.
  String? urlOf(fs.FileEntry e) {
    final h = host;
    if (h == null) return null;
    final scheme = switch (h.protocol) {
      'ftp' => 'ftp',
      'ftps' || 'ftps-implicit' => 'ftps',
      _ => 'sftp',
    };
    final standard = switch (scheme) {
      'sftp' => 22,
      'ftps' when h.protocol == 'ftps-implicit' => 990,
      _ => 21,
    };
    final user = core.library.userOf(h);
    final who = user == null || user.isEmpty ? '' : '${Uri.encodeComponent(user)}@';
    final port = h.port == standard ? '' : ':${h.port}';
    final where = e.path.startsWith('/') ? e.path : '/${e.path}';
    return '$scheme://$who${h.address}$port${Uri.encodeFull(where)}';
  }

  /// The editor's number for where this side's files are: 0 for this computer.
  Future<int> editorDisk() async {
    final s = session;
    if (s == null) return 0;
    return ed.editorFilesDisk(session: s);
  }

  @override
  void dispose() {
    _leave();
    tree.dispose();
    super.dispose();
  }
}

/// The folders above a side's list, as a tree from the top folder down to
/// the one open. Folders load when they open.
class FolderTree extends ChangeNotifier {
  FolderTree(this.pane);
  final FilePane pane;

  /// The top folder, like `/` or `C:\`.
  String? root;

  /// The folders in each folder that was read. Missing until read.
  final Map<String, List<fs.FileEntry>> kids = {};

  /// Folders that could not be read.
  final Set<String> failed = {};
  final Set<String> loading = {};

  /// Folders shown open.
  final Set<String> expanded = {};

  /// The open folder and every folder above it.
  Set<String> way = const {};

  void clear() {
    root = null;
    way = const {};
    kids.clear();
    failed.clear();
    loading.clear();
    expanded.clear();
    notifyListeners();
  }

  void changed() => notifyListeners();

  /// The folder was changed: read again next time.
  void forget(String path) {
    kids.remove(path);
    failed.remove(path);
  }

  List<fs.FileEntry> shown(String path) => [
    for (final e in kids[path] ?? const <fs.FileEntry>[])
      if (pane.showHidden || !e.name.startsWith('.')) e,
  ];

  /// The folder [path] was opened, with these folders in it: the tree opens
  /// down to it.
  void showPath(String path, List<fs.FileEntry> folders) {
    final at = pane.place;
    if (at == null) return;
    kids[path] = folders;
    failed.remove(path);
    final chain = <String>[path];
    var walk = path;
    for (var i = 0; i < 64; i++) {
      final up = fs.filesParent(place: at, path: walk);
      if (up == null || up == walk) break;
      chain.add(up);
      walk = up;
    }
    root = chain.last;
    way = chain.toSet();
    expanded.addAll(chain);
    for (final dir in chain.skip(1)) {
      if (!kids.containsKey(dir)) _load(dir);
    }
    notifyListeners();
  }

  Future<void> toggle(String path) async {
    if (!expanded.remove(path)) {
      expanded.add(path);
      if (!kids.containsKey(path)) await _load(path);
    }
    notifyListeners();
  }

  Future<void> _load(String path) async {
    final at = pane.place;
    if (at == null || loading.contains(path)) return;
    loading.add(path);
    notifyListeners();
    try {
      final got = await fs.filesList(place: at, path: path);
      if (pane.place != at) return;
      kids[path] = [for (final e in got) if (e.isDir || (e.isSymlink && !pane.isLocal)) e];
    } on Object {
      if (pane.place != at) return;
      kids[path] = const [];
      failed.add(path);
    } finally {
      loading.remove(path);
      notifyListeners();
    }
  }
}

enum TransferState { queued, running, done, failed, skipped, stopped }

/// One file being copied from one side to the other.
class Transfer extends ChangeNotifier {
  Transfer({
    required this.id,
    required this.name,
    required this.from,
    required this.fromLabel,
    required this.source,
    required this.size,
    required this.modifiedAt,
    required this.to,
    required this.toLabel,
    required this.dir,
    required this.target,
    this.batch,
  });

  final int id;
  final String name;
  final fs.Place from, to;
  final String fromLabel, toLabel;
  final String source;
  final int size;
  final int? modifiedAt;

  /// The folder it goes into, and the whole path it goes to.
  final String dir;
  String target;
  TransferBatch? batch;

  TransferState state = TransferState.queued;
  int bytes = 0;
  String? error;

  /// Said while it runs, or why it was skipped.
  String? note;

  /// Bytes a second, smoothed.
  double speed = 0;
  DateTime? _at;
  int _atBytes = 0;

  bool get running => state == TransferState.queued || state == TransferState.running;
  bool get upload => from is fs.Place_Local && to is fs.Place_Remote;
  bool get download => from is fs.Place_Remote && to is fs.Place_Local;
  double get fraction => size <= 0 ? (state == TransferState.done ? 1 : 0) : (bytes / size).clamp(0, 1);

  /// How many files arrived: 1 once done. Kept for what reads it as a count.
  int? get files => state == TransferState.done ? 1 : null;

  /// Seconds left, when it can be told.
  int? get secondsLeft => speed > 0 && size > bytes ? ((size - bytes) / speed).ceil() : null;

  void _moved(int now) {
    final at = DateTime.now();
    final last = _at;
    if (last != null) {
      final ms = at.difference(last).inMilliseconds;
      if (ms >= 200) {
        final rate = (now - _atBytes) * 1000 / ms;
        speed = speed == 0 ? rate : speed * .7 + rate * .3;
        _at = at;
        _atBytes = now;
      }
    } else {
      _at = at;
      _atBytes = now;
    }
    bytes = now;
    notifyListeners();
  }

  void _set(TransferState to, {String? error, String? note}) {
    state = to;
    this.error = error;
    this.note = note;
    notifyListeners();
  }
}

/// Files sent together. One answer to "replace it?" may count for all.
class TransferBatch {
  final Completer<void> done = Completer();
  int left = 0;
  Conflict? forAll;

  /// What each folder it writes to already holds, read once.
  final Map<String, Future<Map<String, fs.FileEntry>>> known = {};

  void finish() {
    left--;
    if (left <= 0 && !done.isCompleted) done.complete();
  }
}

/// The file screen: two sides and what is being copied between them. It
/// lives in the core, so leaving the screen keeps folders and connections.
class FilesModel extends ChangeNotifier {
  late final panes = [FilePane(0, this), FilePane(1, this)];
  final List<Transfer> transfers = [];
  bool _started = false;
  int _nextJob = 1;

  /// How many files are copied at once.
  static const atOnce = 2;

  /// Folders being looked through before their files are queued.
  int preparing = 0;

  /// Sides compare their files: what differs from the other side shows.
  bool compare = false;

  /// Opening a folder on one side opens the same one on the other. The two
  /// folders it started from, as [_syncBase].
  bool synced = false;
  (String, String)? _syncBase;

  /// sudo the user said yes to, by file session, with the password sudo took.
  final Map<String, fs.AsRoot> _roots = {};
  Future<void> _asking = Future.value();

  FilePane other(FilePane pane) => panes[1 - pane.side];

  /// The first visit opens this computer on the left.
  void start() {
    if (_started) return;
    _started = true;
    panes[0].openLocal();
  }

  /// Opens a host on the right side, the way "Open files" on a host does.
  void openHost(data.HostDto host) {
    start();
    panes[1].openHost(host);
  }

  // ------------------------------------------------------------ compare and sync

  void toggleCompare() {
    compare = !compare;
    notifyListeners();
    for (final p in panes) {
      p.notifyListeners();
    }
  }

  /// How [e] differs from the file of that name on the other side: null when
  /// it doesn't, or compare is off.
  String? differs(FilePane pane, fs.FileEntry e) {
    if (!compare) return null;
    final there = other(pane);
    if (!there.isOpen || !pane.isOpen) return null;
    fs.FileEntry? twin;
    for (final x in there.entries) {
      if (x.name == e.name) {
        twin = x;
        break;
      }
    }
    if (twin == null) return 'Only here';
    if (e.isDir || twin.isDir) return e.isDir == twin.isDir ? null : 'Not the same kind';
    if (e.size != twin.size) return 'Different size';
    final a = e.modifiedAt, b = twin.modifiedAt;
    // Servers round times, so a minute either way is the same time.
    if (a != null && b != null && a - b > 60000) return 'Newer';
    return null;
  }

  void toggleSync() {
    if (synced) return syncOff();
    final a = panes[0], b = panes[1];
    if (!a.isOpen || !b.isOpen) {
      core.notes.show('Open a folder on both sides first.', bad: true);
      return;
    }
    synced = true;
    _syncBase = (a.path, b.path);
    notifyListeners();
  }

  void syncOff() {
    if (!synced) return;
    synced = false;
    _syncBase = null;
    notifyListeners();
  }

  /// Splits [path] into folder names. Both `/` and `\` count.
  List<String> _parts(String path) => path.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty).toList();

  /// A side opened another folder: with synchronized browsing the other
  /// side opens the same one, found from where both started.
  Future<void> _moved(FilePane pane, String from, String to) async {
    final base = _syncBase;
    if (!synced || base == null) return;
    final mine = pane.side == 0 ? base.$1 : base.$2;
    final theirs = pane.side == 0 ? base.$2 : base.$1;
    final there = other(pane);
    final at = there.place;
    if (at == null) return syncOff();
    final mineParts = _parts(mine), toParts = _parts(to);
    String? target;
    var newBase = (base.$1, base.$2);
    final under = toParts.length >= mineParts.length && List.generate(mineParts.length, (i) => toParts[i] == mineParts[i]).every((x) => x);
    if (under) {
      target = theirs;
      for (final name in toParts.skip(mineParts.length)) {
        target = fs.filesJoin(place: at, dir: target!, name: name);
      }
    } else {
      // Above where both started: the other side goes up as far.
      final upBy = mineParts.length - toParts.length;
      final above = toParts.length < mineParts.length && List.generate(toParts.length, (i) => toParts[i] == mineParts[i]).every((x) => x);
      if (!above || upBy <= 0) {
        core.notes.show('Synchronized browsing is off: that folder is outside where it started.');
        return syncOff();
      }
      String? walk = theirs;
      for (var i = 0; i < upBy && walk != null; i++) {
        walk = fs.filesParent(place: at, path: walk);
      }
      if (walk == null) {
        core.notes.show('Synchronized browsing is off: the other side is at its top folder.');
        return syncOff();
      }
      target = walk;
      newBase = pane.side == 0 ? (to, walk) : (walk, to);
    }
    final failed = await there.go(target!, quiet: true, follow: false);
    if (failed != null) {
      core.notes.show('Synchronized browsing is off: ${there.label} has no folder $target.');
      return syncOff();
    }
    _syncBase = newBase;
  }

  // ------------------------------------------------------------ sudo

  /// Runs [work] as the login user. When the server refuses and has sudo,
  /// asks once per connection whether to use it, then runs it as root,
  /// asking for the sudo password when sudo wants one.
  Future<T> withRoot<T>(fs.Place at, String label, Future<T> Function(fs.AsRoot? root) work) async {
    try {
      return await work(null);
    } on Object catch (e) {
      if (errorKind(e) != 'denied' || at is! fs.Place_Remote) rethrow;
      final session = at.session;
      if (!_roots.containsKey(session)) {
        final yes = await _one(() async => _roots.containsKey(session) || await _askSudo(label));
        if (!yes) rethrow;
        _roots.putIfAbsent(session, () => const fs.AsRoot());
      }
      while (true) {
        final root = _roots[session];
        if (root == null) rethrow;
        try {
          return await work(root);
        } on Object catch (e) {
          final kind = errorKind(e);
          if (kind != 'password' && kind != 'password-wrong') rethrow;
          final typed = await _one(() async {
            // Another copy may have asked already.
            final now = _roots[session];
            if (now != null && now.password != root.password) return now.password;
            return _askPassword(wrong: kind == 'password-wrong');
          });
          if (typed == null) throw api.ApiError(kind: 'cancelled', message: 'Cancelled.');
          _roots[session] = fs.AsRoot(password: typed.isEmpty ? null : typed);
        }
      }
    }
  }

  /// Runs [ask] after the questions asked before it, so one shows at a time.
  Future<T> _one<T>(Future<T> Function() ask) {
    final result = _asking.then((_) => ask());
    _asking = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<bool> _askSudo(String label) async {
    final context = navKey.currentContext;
    if (context == null) return false;
    return confirm(
      context,
      title: 'Use sudo on $label?',
      text: "Your account can't change these files. Somme can make changes as root with sudo for as long as this side stays connected. Files it replaces keep their owner.",
      action: 'Use sudo',
      danger: false,
    );
  }

  Future<String?> _askPassword({required bool wrong}) async {
    final context = navKey.currentContext;
    if (context == null) return null;
    return askSecret(
      context,
      title: 'Password for sudo',
      text: wrong ? 'That password did not work. Try again.' : "sudo on the server asks for your account's password.",
      hint: 'Password',
    );
  }

  // ------------------------------------------------------------ transfers

  /// Copies [entries] of [from] into the folder open on the other side.
  /// Done when they all arrived, failed or were skipped.
  Future<void> send(FilePane from, List<fs.FileEntry> entries) async {
    final to = other(from);
    final source = from.place;
    if (source == null || entries.isEmpty) return;
    if (to.place == null || !to.isOpen) {
      core.notes.show('Open this computer or a host on the other side first.', bad: true);
      return;
    }
    await _queue(source, from.label, entries, to);
  }

  /// Copies files and folders of this computer, dropped in from outside
  /// the app, into the folder open in [to].
  Future<void> receive(FilePane to, List<String> paths) async {
    if (!to.isOpen) return;
    final entries = [for (final path in paths) ?fs.filesLocalEntry(path: path)];
    if (entries.isEmpty) return;
    await _queue(const fs.Place.local(), 'This computer', entries, to);
  }

  String _nameIn(String path) {
    final cut = path.lastIndexOf(RegExp(r'[/\\]'));
    return cut < 0 ? path : path.substring(cut + 1);
  }

  Future<void> _queue(fs.Place source, String sourceLabel, List<fs.FileEntry> entries, FilePane toPane) async {
    final target = toPane.place;
    if (target == null) return;
    final dir = toPane.path;
    final batch = TransferBatch();
    final made = <Transfer>[];
    Transfer job(fs.FileEntry e, String intoDir) => Transfer(
      id: _nextJob++,
      name: e.name,
      from: source,
      fromLabel: sourceLabel,
      source: e.path,
      size: e.size,
      modifiedAt: e.modifiedAt,
      to: target,
      toLabel: toPane.label,
      dir: intoDir,
      target: fs.filesJoin(place: target, dir: intoDir, name: e.name),
      batch: batch,
    );
    for (final e in entries) {
      if (!e.isDir) {
        made.add(job(e, dir));
        continue;
      }
      if (fs.filesJoin(place: target, dir: dir, name: e.name) == e.path && _same(source, target)) {
        core.notes.show('${e.name} is already in this folder.', bad: true);
        continue;
      }
      // A folder: made on the other side, then every file in it is queued.
      preparing++;
      notifyListeners();
      try {
        final top = fs.filesJoin(place: target, dir: dir, name: e.name);
        if (_same(source, target) && (top.startsWith('${e.path}/') || top.startsWith('${e.path}\\'))) {
          throw StateError('A folder cannot be copied into itself.');
        }
        await _mkdir(target, toPane.label, top, batch);
        final inside = await fs.filesWalk(place: source, dir: e);
        // Where each folder of the source lands.
        final places = {e.path: top};
        for (final child in inside) {
          final parentPath = child.path.substring(0, child.path.length - child.name.length - 1);
          final into = places[parentPath] ?? places[_trimEnd(parentPath)] ?? top;
          if (child.isDir && child.isSymlink) {
            final skipped = job(child, into)..state = TransferState.skipped;
            skipped.note = 'A link to a folder is not followed.';
            made.add(skipped);
          } else if (child.isDir) {
            final there = fs.filesJoin(place: target, dir: into, name: child.name);
            places[child.path] = there;
            await _mkdir(target, toPane.label, there, batch);
          } else {
            made.add(job(child, into));
          }
        }
      } on Object catch (err) {
        final failed = job(e, dir)..state = TransferState.failed;
        failed.error = sayError(err);
        made.add(failed);
      } finally {
        preparing--;
      }
    }
    batch.left = made.where((t) => t.running).length;
    transfers.addAll(made);
    notifyListeners();
    if (batch.left == 0) {
      _refresh(target, dir);
      return;
    }
    _pump();
    await batch.done.future;
  }

  String _trimEnd(String path) => path.endsWith('/') || path.endsWith('\\') ? path.substring(0, path.length - 1) : path;

  bool _same(fs.Place a, fs.Place b) => switch ((a, b)) {
    (fs.Place_Local(), fs.Place_Local()) => true,
    (fs.Place_Remote(session: final x), fs.Place_Remote(session: final y)) => x == y,
    _ => false,
  };

  /// Makes a folder a copy goes into. One there already is used as it is.
  Future<void> _mkdir(fs.Place at, String label, String path, TransferBatch batch) async {
    final there = await fs.filesStat(place: at, path: path);
    if (there != null) {
      if (!there.isDir) throw StateError('${there.name} is a file on ${label == 'This computer' ? 'this computer' : label}, not a folder.');
      return;
    }
    await withRoot(at, label, (root) => fs.filesMkdir(place: at, path: path, asRoot: root));
    // A new folder holds nothing yet.
    batch.known[path] = Future.value(<String, fs.FileEntry>{});
  }

  int get _runningCount => transfers.where((t) => t.state == TransferState.running).length;

  void _pump() {
    while (_runningCount < atOnce) {
      Transfer? next;
      for (final t in transfers) {
        if (t.state == TransferState.queued) {
          next = t;
          break;
        }
      }
      if (next == null) return;
      next._set(TransferState.running);
      unawaited(_run(next));
    }
  }

  Future<Map<String, fs.FileEntry>> _known(Transfer t) {
    final batch = t.batch ??= TransferBatch();
    return batch.known.putIfAbsent(t.dir, () async {
      try {
        final list = await fs.filesList(place: t.to, path: t.dir);
        return {for (final e in list) e.name: e};
      } on Object {
        return <String, fs.FileEntry>{};
      }
    });
  }

  Future<void> _run(Transfer t) async {
    try {
      final there = await _known(t);
      final existing = there[_nameIn(t.target)];
      var fresh = existing == null;
      if (existing != null) {
        if (existing.isDir) throw StateError('A folder named ${existing.name} is there.');
        final choice = await _choose(t, existing);
        switch (choice) {
          case Conflict.skip:
            return _end(t, TransferState.skipped, note: 'It was there already.');
          case Conflict.replaceIfNewer:
            // The list may be older than the file: its date now is the one that counts.
            final now = await fs.filesStat(place: t.from, path: t.source).catchError((Object _) => null);
            final a = now?.modifiedAt ?? t.modifiedAt, b = existing.modifiedAt;
            if (a != null && b != null && a <= b + 1000) return _end(t, TransferState.skipped, note: 'The one there is not older.');
          case Conflict.keepBoth:
            t.target = fs.filesJoin(place: t.to, dir: t.dir, name: _freeName(t.name, there.keys.toSet()));
            fresh = true;
          case Conflict.replace:
            break;
        }
      }
      if (t.state != TransferState.running) return _end(t, TransferState.stopped);
      // The name is taken now, for a later "Keep both".
      there[_nameIn(t.target)] = fs.FileEntry(name: _nameIn(t.target), path: t.target, isDir: false, isSymlink: false, size: t.size);
      await withRoot(t.to, t.toLabel, (root) => _sendOnce(t, fresh, root));
      _end(t, TransferState.done);
    } on Object catch (e) {
      if (errorKind(e) == 'cancelled' || t.state == TransferState.stopped) return _end(t, TransferState.stopped);
      _end(t, TransferState.failed, error: sayError(e));
    }
  }

  /// Sends the file once. Fails the way the core said, so sudo can be tried.
  Future<void> _sendOnce(Transfer t, bool fresh, fs.AsRoot? root) async {
    if (t.state != TransferState.running) throw api.ApiError(kind: 'cancelled', message: 'Stopped.');
    t.bytes = 0;
    final file = fs.SendFile(from: t.from, source: t.source, size: t.size, to: t.to, target: t.target, fresh: fresh, asRoot: root);
    await for (final event in fs.filesSend(job: t.id, file: file)) {
      switch (event) {
        case fs.SendEvent_Moved(:final bytes):
          t._moved(bytes);
        case fs.SendEvent_Done():
          return;
        case fs.SendEvent_Failed(:final kind, :final message):
          throw api.ApiError(kind: kind, message: message);
      }
    }
  }

  /// `name (2).txt`, or the next number free in [taken].
  String _freeName(String name, Set<String> taken) {
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    for (var n = 2; ; n++) {
      final tried = '$stem ($n)$ext';
      if (!taken.contains(tried)) return tried;
    }
  }

  Future<Conflict> _choose(Transfer t, fs.FileEntry existing) async {
    final batch = t.batch;
    final known = batch?.forAll;
    if (known != null) return known;
    t.note = 'Waiting for your answer';
    t.notifyListeners();
    final answer = await _one(() async {
      // An answer for all may have come while this one waited.
      final now = batch?.forAll;
      if (now != null) return (now, true);
      final context = navKey.currentContext;
      if (context == null || !context.mounted) return (Conflict.skip, false);
      return askConflict(context, name: t.name, where: t.toLabel, mine: t, theirs: existing, more: (batch?.left ?? 1) > 1);
    });
    t.note = null;
    if (answer.$2 && batch != null) batch.forAll = answer.$1;
    return answer.$1;
  }

  void _end(Transfer t, TransferState state, {String? error, String? note}) {
    t._set(state, error: error, note: note);
    t.batch?.finish();
    notifyListeners();
    if (state == TransferState.done) _refresh(t.to, t.dir);
    _pump();
  }

  Timer? _refreshSoon;
  final Set<(String, String)> _toRefresh = {};

  /// Shows what arrived, on a side whose folder it went into. Many files
  /// arriving at once refresh it once.
  void _refresh(fs.Place at, String dir) {
    _toRefresh.add((_placeKey(at), dir));
    _refreshSoon ??= Timer(const Duration(milliseconds: 250), () {
      _refreshSoon = null;
      final due = {..._toRefresh};
      _toRefresh.clear();
      for (final p in panes) {
        final place = p.place;
        if (place != null && due.contains((_placeKey(place), p.path))) p.reload();
      }
    });
  }

  String _placeKey(fs.Place at) => switch (at) {
    fs.Place_Remote(:final session) => session,
    _ => 'local',
  };

  /// Stops a copy, or takes a waiting one out of the queue.
  void stop(Transfer t) {
    switch (t.state) {
      case TransferState.queued:
        _end(t, TransferState.stopped);
      case TransferState.running:
        t.state = TransferState.stopped;
        fs.filesStop(job: t.id);
        t.notifyListeners();
      default:
        transfers.remove(t);
        notifyListeners();
    }
  }

  void stopAll() {
    for (final t in [...transfers]) {
      if (t.running) stop(t);
    }
  }

  /// Puts failed and stopped copies back in the queue.
  void retry([Transfer? one]) {
    final batch = TransferBatch();
    for (final t in one == null ? transfers : [one]) {
      if (t.state != TransferState.failed && t.state != TransferState.stopped) continue;
      t
        ..batch = batch
        ..bytes = 0
        ..speed = 0
        ..state = TransferState.queued
        ..error = null
        ..note = null;
      batch.left++;
      t.notifyListeners();
    }
    notifyListeners();
    _pump();
  }

  /// Takes copies that ended out of the list: the ones of [state], or all.
  void clear([TransferState? state]) {
    // The Failed tab holds stopped copies too, and Done holds skipped ones.
    bool goes(Transfer t) => switch (state) {
      null => true,
      TransferState.failed => t.state == TransferState.failed || t.state == TransferState.stopped,
      TransferState.done => t.state == TransferState.done || t.state == TransferState.skipped,
      _ => t.state == state,
    };
    transfers.removeWhere((t) => !t.running && goes(t));
    notifyListeners();
  }

  void clearFinished() => clear(TransferState.done);

  /// The vault locked: connections close and both sides start over.
  void reset() {
    stopAll();
    for (final p in panes) {
      p.disconnect();
    }
    transfers.clear();
    _roots.clear();
    _started = false;
    notifyListeners();
  }
}
