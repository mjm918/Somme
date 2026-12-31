import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../src/rust/api/app.dart' show ApiError;
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/files.dart' as files;
import 'parts.dart';
import 'system.dart';

/// The way to the files on one server.
///
/// The phone cuts its connections while it is put away. So before it is used
/// again it is looked at, and opened anew when it is gone: a page of files
/// stays as it was.
class FileWay extends ChangeNotifier {
  FileWay(this.host);
  final data.HostDto host;

  files.FileSession? _session;
  Future<files.FileSession>? _opening;
  DateTime _good = DateTime.now();
  bool _shut = false;

  /// The folder it starts in. Known once it was open.
  String get home => _session?.home ?? '/';

  /// A server with a shell copies files by itself. One with only FTP can't.
  bool get copies => host.protocol == 'ssh';

  /// What was last copied here, to paste.
  files.FileEntry? _copied;
  files.FileEntry? get copied => _copied;
  set copied(files.FileEntry? entry) {
    _copied = entry;
    notifyListeners();
  }

  /// What sudo was told to be let in, for as long as these files are open.
  String? _password;

  /// Rings when something in a folder changed, with the folder's path.
  final changed = ValueNotifier<(String, int)>(('', 0));
  int _changes = 0;
  void tell(String folder) => changed.value = (folder, ++_changes);

  Future<files.FileSession> open() => _opening ??= () async {
    try {
      final session = await files.filesOpen(hostId: host.id);
      if (_shut) {
        unawaited(files.filesClose(session: session.id));
        throw const ApiError(kind: 'cancelled', message: 'These files were closed.');
      }
      final before = _session;
      _session = session;
      _good = DateTime.now();
      if (before != null) unawaited(files.filesClose(session: before.id).catchError((Object _) {}));
      notifyListeners();
      return session;
    } finally {
      _opening = null;
    }
  }();

  /// The session, checked when the phone was away since it last worked.
  Future<files.FileSession> _now() async {
    final session = _session;
    if (session == null) return open();
    if (!_good.isBefore(cameBack)) return session;
    return await _works(session) ? session : open();
  }

  Future<bool> _works(files.FileSession session) async {
    final place = files.Place.remote(session: session.id);
    // It says nothing is there both when nothing is and when it can't look,
    // but its first folder is there for certain.
    final there = await files
        .filesStat(place: place, path: session.home)
        .timeout(const Duration(seconds: 4), onTimeout: () => null)
        .catchError((Object _) => null);
    if (there != null) _good = DateTime.now();
    return there != null;
  }

  /// Does something with the files. When the way there turns out to be gone,
  /// it is opened again and the thing is done once more.
  Future<T> run<T>(Future<T> Function(files.FileSession session, files.Place place) work) async {
    final session = await _now();
    try {
      final done = await work(session, files.Place.remote(session: session.id));
      _good = DateTime.now();
      return done;
    } on ApiError catch (e) {
      if (const {'denied', 'password', 'password-wrong', 'cancelled'}.contains(e.kind) || await _works(session)) rethrow;
      final next = await open();
      return work(next, files.Place.remote(session: next.id));
    }
  }

  /// Makes a change. When the user's own account may not, it can be made as
  /// root: that is asked first, and the password when sudo wants it. Gives
  /// null when it was not made.
  Future<T?> change<T>(BuildContext context, String cant, Future<T> Function(files.FileSession session, files.Place place, files.AsRoot? root) work) async {
    try {
      return await run((session, place) => work(session, place, null));
    } on ApiError catch (e) {
      if (e.kind != 'denied') {
        core.notes.show('$cant: ${sayError(e)}', bad: true);
        return null;
      }
    }
    if (!context.mounted) return null;
    final yes = await askSheet(
      context,
      title: 'Your account may not do this',
      text: 'It can be done as root, the server’s administrator.',
      yes: 'Do It as Root',
    );
    if (!yes) return null;
    var wrong = false;
    while (true) {
      try {
        return await run((session, place) => work(session, place, files.AsRoot(password: _password)));
      } on ApiError catch (e) {
        if (e.kind != 'password' && e.kind != 'password-wrong') {
          core.notes.show('$cant: ${sayError(e)}', bad: true);
          return null;
        }
        wrong = e.kind == 'password-wrong';
      }
      if (!context.mounted) return null;
      final given = await askText(
        context,
        title: 'Your password on ${host.label}',
        text: wrong ? 'That was not it. The server asks for it before something is done as root.' : 'The server asks for it before something is done as root.',
        hint: 'Password',
        secret: true,
        yes: 'Go On',
      );
      if (given == null || !context.mounted) return null;
      _password = given;
    }
  }

  @override
  void dispose() {
    _shut = true;
    final session = _session;
    if (session != null) unawaited(files.filesClose(session: session.id).catchError((Object _) {}));
    changed.dispose();
    super.dispose();
  }
}
