import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/core.dart';
import '../../src/rust/api/boards.dart' as rs;
import 'board_merge.dart';
import 'board_model.dart';

/// The boards kept in Somme, on every device of the account.
final keptBoards = KeptBoards();

class KeptBoards extends ChangeNotifier {
  /// The last changed first. Empty while the vault is shut: they are sealed.
  List<rs.KeptBoardDto> all = const [];
  bool loaded = false;
  int _round = 0;

  final Map<String, KeptBoard> _open = {};

  /// Those that were closed and still save what waited.
  final Map<String, Future<void>> _closing = {};

  /// Those on screen now.
  Iterable<KeptBoard> get open => _open.values;

  rs.KeptBoardDto? byId(String id) {
    for (final board in all) {
      if (board.id == id) return board;
    }
    return null;
  }

  /// Reads the list again, and what changed on the open ones.
  Future<void> reload() async {
    final round = ++_round;
    for (final board in [..._open.values]) {
      board.look();
    }
    if (!core.vault.unlocked) {
      if (all.isEmpty && !loaded) return;
      all = const [];
      loaded = false;
      return notifyListeners();
    }
    try {
      final got = await rs.boardsList();
      // A newer read is on its way: let it win.
      if (round != _round) return;
      all = got;
      loaded = true;
      notifyListeners();
    } on Object {
      // The next change reads again.
    }
  }

  void _changed(rs.KeptBoardDto board) {
    _round++;
    all = [board, ...all.where((one) => one.id != board.id)];
    notifyListeners();
  }

  Future<void> delete(String id) async {
    await rs.boardDelete(id: id);
    _round++;
    all = [...all.where((one) => one.id != id)];
    notifyListeners();
  }

  Future<void> rename(String id, String name) async {
    final open = _open[id];
    if (open != null) return open.rename(name);
    final got = await rs.boardOpen(id: id);
    if (got == null) return;
    _changed(await rs.boardChange(id: id, name: name, order: _orderOf(got.items), put: const [], drop: const []));
  }

  /// Opens a kept board. Null when it was deleted.
  Future<KeptBoard?> read(String id) async {
    await _closing[id];
    final open = _open[id];
    if (open != null) return open;
    final got = await rs.boardOpen(id: id);
    if (got == null) return null;
    return _open[id] ??= KeptBoard._(id, got.board.name, Board(), BoardBase.empty, known: true).._take(_read(got.items));
  }

  /// Keeps a board from now on: a new one, or with [id] and [base] one that
  /// was kept before and may have changed on both sides since.
  KeptBoard keep(Board board, {required String name, String? id, BoardBase base = BoardBase.empty}) {
    final kept = KeptBoard._(id ?? rs.boardNewId(), name, board, base, known: id != null);
    _open[kept.id] = kept;
    id == null ? kept._soon() : kept.look();
    return kept;
  }

  /// Everything that waits goes to the account now, as when the phone is put
  /// away.
  Future<void> flush() => Future.wait([
    for (final board in [..._open.values]) board.save(),
  ]);
}

String? _idOf(String json) => switch (jsonDecode(json)) {
  {'id': final String id} => id,
  _ => null,
};

List<String> _orderOf(List<String> items) => [for (final item in items) ?_idOf(item)];

BoardThings _read(List<String> items) {
  final things = <String, String>{}, order = <String>[];
  for (final json in items) {
    final id = _idOf(json);
    if (id == null || things.containsKey(id)) continue;
    things[id] = thingAsWritten(json);
    order.add(id);
  }
  return (things: things, order: order);
}

/// A board with these things on it, to look at.
Board boardOf(List<String> items) => Board(items: [for (final json in items) ?BoardItem.fromJson(jsonDecode(json))]);

/// One kept board that is open. What is changed on it goes to the account a
/// moment later, and what other devices change comes in by itself.
class KeptBoard extends ChangeNotifier {
  KeptBoard._(this.id, this._name, this.board, this._base, {required this._known}) {
    board.addListener(_soon);
  }

  /// The account has it, or had it once.
  bool _known;

  final String id;
  final Board board;

  String get name => _name;
  String _name;

  /// What the account and this device last had the same.
  BoardBase get base => _base;
  BoardBase _base;

  /// Things of kinds this Somme doesn't know. They stay on the board.
  final Map<String, String> _strange = {};

  /// Another device deleted it. What is on it is still here.
  bool gone = false;

  /// Nothing is on its way to the account.
  bool get saved => !_waiting;
  bool _waiting = false;

  /// The account has everything that is on the board now.
  bool get allSaved {
    final here = _here;
    return !gone && (_known || here.things.isEmpty) && _new(here).isEmpty && _dropped(here).isEmpty && listEquals(here.order, _base.order);
  }

  /// Something on it is being moved or typed in: nothing else changes under
  /// the finger until that is done.
  bool get _busy => held || board.editing != null;
  bool get held => _held;
  bool _held = false;
  set held(bool now) {
    if (_held == now) return;
    _held = now;
    if (!now) _soon();
  }

  Timer? _timer;
  bool _shut = false, _looks = false;
  Future<void> _turn = Future.value();

  /// One thing at a time: what is read has to be what was written before it.
  Future<void> _inTurn(Future<void> Function() does) => _turn = _turn.then((_) => does()).catchError((Object e) {
    // The vault is shut, or the disk is full. It is tried again with the
    // next change here or there.
    debugPrint('A board waits: $e');
  });

  BoardThings get _here {
    final things = {for (final item in board.items) item.id: jsonEncode(item.toJson())};
    final order = [for (final item in board.items) item.id];
    if (_strange.isEmpty) return (things: things, order: order);
    // Strange ones go back over what they were over.
    final all = {...things, ..._strange};
    final was = _base.order;
    for (final id in _strange.keys) {
      final at = was.indexOf(id);
      final under = at <= 0 ? -1 : order.indexOf(was[at - 1]);
      under < 0 && at > 0 ? order.add(id) : order.insert(under + 1, id);
    }
    return (things: all, order: order);
  }

  /// Saves a moment after the last change.
  void _soon() {
    if (_shut || gone) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 600), () => unawaited(_looks && !_busy ? _inTurn(_look) : save()));
  }

  /// Another device may have changed it.
  void look() {
    if (_shut || gone) return;
    _looks = true;
    if (!_busy) unawaited(_inTurn(_look));
  }

  Future<void> save() => _inTurn(_save);

  Future<void> rename(String name) => _inTurn(() async {
    final here = _here;
    final saved = await rs.boardChange(id: id, name: name, order: here.order, put: _new(here), drop: _dropped(here));
    _done(here, saved);
  });

  List<rs.BoardThingDto> _new(BoardThings here) => [
    for (final e in here.things.entries)
      if (_base.marks[e.key] != thingMark(e.value)) rs.BoardThingDto(id: e.key, json: e.value),
  ];
  List<String> _dropped(BoardThings here) => [
    for (final id in _base.marks.keys)
      if (!here.things.containsKey(id)) id,
  ];

  Future<void> _save() async {
    if (gone) return;
    final here = _here;
    final put = _new(here), drop = _dropped(here);
    if (put.isEmpty && drop.isEmpty && listEquals(here.order, _base.order)) return _wait(false);
    _wait(true);
    await _sendPictures();
    _done(here, await rs.boardChange(id: id, name: _known ? null : _name, order: here.order, put: put, drop: drop));
  }

  void _done(BoardThings here, rs.KeptBoardDto saved) {
    _base = BoardBase.of(here.things, here.order);
    _name = saved.name;
    _known = true;
    keptBoards._changed(saved);
    _wait(false);
    notifyListeners();
  }

  void _wait(bool now) {
    if (_waiting == now) return;
    _waiting = now;
    notifyListeners();
  }

  Set<String> get _shown => {for (final item in board.items) ?item.src};

  /// Pictures go before the things that show them.
  Future<void> _sendPictures() async {
    final have = [
      for (final picture in _shown)
        if (board.assets.containsKey(picture)) picture,
    ];
    if (have.isEmpty) return;
    for (final picture in await rs.boardMissingPictures(id: id, pictures: have)) {
      if (_refused.contains(picture)) continue;
      try {
        await rs.boardPutPicture(id: id, picture: picture, data: board.assets[picture]!);
      } on Object catch (e) {
        _refused.add(picture);
        core.notes.show(sayError(e), bad: true);
      }
    }
  }

  final Set<String> _refused = {};

  Future<void> _readPictures() async {
    var came = false;
    for (final picture in _shown) {
      if (board.assets.containsKey(picture)) continue;
      final data = await rs.boardPicture(id: id, picture: picture);
      if (data == null || _shut) continue;
      board.assets[picture] = data;
      came = true;
    }
    if (came) board.touch();
  }

  Future<void> _look() async {
    // Something began to move meanwhile: after that.
    if (_busy || _shut) return;
    final got = await rs.boardOpen(id: id);
    if (_busy || _shut) return;
    _looks = false;
    if (got == null) {
      if (!_known) return _save();
      gone = true;
      _timer?.cancel();
      return notifyListeners();
    }
    _name = got.board.name;
    _take(_read(got.items));
    notifyListeners();
    await _readPictures();
    // What was changed here meanwhile is on it now, and goes back.
    await _save();
  }

  /// Puts what the account has on the board, with what was changed here.
  void _take(BoardThings there) {
    final here = _here;
    final all = mergeBoards(base: _base, here: here, there: there);
    _base = BoardBase.of(there.things, there.order);
    _strange.clear();
    if (mapEquals(all.things, here.things) && listEquals(all.order, here.order)) return;
    final items = <BoardItem>[];
    for (final id in all.order) {
      final json = all.things[id]!;
      final item = BoardItem.fromJson(jsonDecode(json));
      item == null ? _strange[id] = json : items.add(item);
    }
    BoardThings plain(List<BoardItem> items) =>
        (things: {for (final item in items) item.id: jsonEncode(item.toJson())}, order: [for (final item in items) item.id]);
    final was = plain(board.items), now = plain(items);
    board.takeFrom(
      items,
      carry: (step) => carryStep(step, was: was, now: now),
    );
    if (_shown.any((picture) => !board.assets.containsKey(picture))) unawaited(_inTurn(_readPictures));
  }

  /// It is not on screen any more. What waits is saved first.
  Future<void> shut() async {
    if (_shut) return;
    _shut = true;
    board.removeListener(_soon);
    _timer?.cancel();
    if (identical(keptBoards._open[id], this)) keptBoards._open.remove(id);
    if (allSaved) return;
    final last = keptBoards._closing[id] = save();
    await last;
    if (identical(keptBoards._closing[id], last)) keptBoards._closing.remove(id);
  }
}
