import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/core.dart';
import '../../core/work_tab.dart';
import '../../src/rust/api/editor.dart' as ed;
import 'board_keep.dart';
import 'board_merge.dart';
import 'board_model.dart';

/// A board in a tab: mind maps, notes, tables, charts, wireframes and
/// slides on one endless canvas. Saved as a `.board` file, which is plain
/// JSON and sits well in a git repository.
///
/// Until it is saved as a file it is kept in Somme, on every device of the
/// account. The app's own folder then has a copy of it, with what was not
/// sent yet, so it is there after a restart too.
class BoardTab extends WorkTab {
  BoardTab({Board? board, this.path, this._kept}) : board = board ?? Board() {
    this.board.addListener(_changed);
    _kept?.addListener(_keptChanged);
  }

  final Board board;

  /// How it is kept in Somme. Null for one that is a file, and for a new one
  /// with nothing on it.
  KeptBoard? get kept => _kept;
  KeptBoard? _kept;

  /// It was kept, and deleted on another device: not kept again by itself.
  bool _dropped = false;

  /// Where it is saved. Null until it is saved the first time.
  String? path;

  static const extension = 'board';
  static bool isBoard(String path) => path.toLowerCase().endsWith('.$extension');

  /// Whether it is kept in the app's own folder, not saved anywhere yet.
  bool get scratch => path != null && ed.editorIsScratch(path: path!);

  /// Its file's name. None for one the app named itself, like `untitled-2`.
  String? get _fileName {
    if (path == null) return null;
    final name = p.basenameWithoutExtension(path!);
    return scratch && RegExp(r'^untitled-\d+$').hasMatch(name) ? null : name;
  }

  @override
  String get autoTitle => _kept?.name ?? _fileName ?? _untitled;
  static const _untitled = 'Untitled board';

  bool get dirty => board.dirty;

  /// Closing the tab would lose something: changes a file doesn't have, or a
  /// board that is kept nowhere.
  bool get losesOnClose => switch (_kept) {
    final kept? => !kept.allSaved,
    null => dirty || ((path == null || scratch) && board.items.isNotEmpty),
  };

  /// A kept board has its name everywhere, so a new one goes there.
  @override
  void rename(String text) {
    final kept = _kept, name = text.trim();
    if (kept == null) return super.rename(text);
    if (name.isNotEmpty && name != kept.name) unawaited(kept.rename(name));
  }

  /// Keeps a new board in Somme once something is on it. With the vault shut
  /// it waits: what is kept is sealed with it.
  void keep() {
    if (_kept != null || _dropped || board.items.isEmpty || !core.vault.unlocked || !scratch) return;
    _kept = keptBoards.keep(board, name: name ?? autoTitle)..addListener(_keptChanged);
    super.rename('');
  }

  void _keptChanged() {
    final kept = _kept;
    if (kept == null) return;
    if (kept.gone) {
      _letGo();
      _dropped = true;
      core.notes.show('“${kept.name}” was deleted on another device. It is still open here, and kept nowhere else.');
    }
    // Its copy here says what was sent.
    _saveSoon();
    notifyListeners();
  }

  void _letGo() {
    _kept?.removeListener(_keptChanged);
    _kept = null;
  }

  /// Sends what waits, before its tab closes.
  Future<void> settle() async => _kept?.save();

  /// Asks the board view to show the AI box, at a point on the board.
  final aiAsk = ValueNotifierInt();

  Timer? _autosave;
  bool _saving = false;
  bool _wasDirty = false;

  void _saveSoon() {
    if (path == null) return;
    _autosave?.cancel();
    _autosave = Timer(const Duration(milliseconds: 1200), () => unawaited(save(auto: true)));
  }

  void _changed() {
    keep();
    // Once a board has a file, changes go to it a moment after they stop,
    // as Freeform and Notes do.
    if (board.dirty) _saveSoon();
    if (board.dirty != _wasDirty) {
      _wasDirty = board.dirty;
      notifyListeners();
    }
  }

  /// Opens a board file.
  static Future<BoardTab> open(String path) async {
    final doc = await ed.editorRead(disk: 0, path: path, kind: ed.TextKind.whole, sudo: false);
    if (doc.text.trim().isEmpty) return BoardTab(path: path);
    final board = Board.parse(doc.text);
    final tab = BoardTab(board: board, path: path);
    if (!tab.scratch) return tab;
    // It goes on being kept, with what was changed here and not sent.
    final said = jsonDecode(doc.text);
    if (said case {'kept': false}) tab._dropped = true;
    if (said case {'kept': {'id': final String id, 'name': final String name, 'base': final Object base}}) {
      final open = keptBoards.open.any((kept) => kept.id == id);
      if (!open) tab._kept = keptBoards.keep(board, name: name, id: id, base: BoardBase.fromJson(base))..addListener(tab._keptChanged);
    }
    return tab;
  }

  /// Opens a board that is kept in Somme. Null when it was deleted.
  static Future<BoardTab?> openKept(String id) async {
    final kept = await keptBoards.read(id);
    if (kept == null) return null;
    final tab = BoardTab(board: kept.board, path: await ed.editorScratchBoard(name: kept.name), kept: kept);
    await tab.save(auto: true);
    return tab;
  }

  /// Saves the board. A new one asks where first; false when that was
  /// cancelled or the file could not be written.
  Future<bool> save({bool askWhere = false, bool auto = false}) async {
    if (_saving) return false;
    // A kept board is saved already. Save As makes a file of it.
    if (_kept case final kept? when !askWhere && !auto) {
      await kept.save();
      if (!kept.allSaved) return false;
      core.notes.show('Saved in Somme. Save As makes a file of it.');
      return true;
    }
    var where = path;
    final wasScratch = scratch;
    // Saved by hand, a board kept in the app's folder asks where it goes.
    if (where == null || askWhere || (wasScratch && !auto)) {
      final picked = await picker.getSaveLocation(
        suggestedName: '${(_kept?.name ?? _fileName ?? 'Untitled').replaceAll(RegExp(r'[/\\:]'), '-')}.$extension',
        acceptedTypeGroups: const [
          picker.XTypeGroup(label: 'Boards', extensions: [extension]),
        ],
        confirmButtonText: 'Save',
      );
      if (picked == null) return false;
      where = picked.path;
      if (!isBoard(where)) where = '$where.$extension';
    }
    _saving = true;
    try {
      final kept = _kept;
      final copy = kept != null && !auto;
      final text = board.encode({
        if (kept != null && !copy) 'kept': {'id': kept.id, 'name': kept.name, 'base': kept.base.toJson()},
        if (_dropped && scratch && where == path) 'kept': false,
      });
      await ed.editorWrite(disk: 0, path: where, text: text, sudo: false);
      if (copy) {
        core.notes.show('Saved as ${p.basename(where)}. The board itself stays in Somme.');
        return true;
      }
      final renamed = where != path;
      final old = path;
      path = where;
      board.markSaved();
      if (renamed) {
        if (wasScratch && old != null) unawaited(ed.editorScratchDrop(path: old));
        notifyListeners();
        core.work.saveOpenFiles();
      }
      return true;
    } catch (e) {
      core.notes.show(sayError(e), bad: true);
      return false;
    } finally {
      _saving = false;
    }
  }

  @override
  void dispose() {
    _autosave?.cancel();
    board.removeListener(_changed);
    final kept = _kept;
    _letGo();
    if (kept != null) unawaited(kept.shut());
    board.dispose();
    aiAsk.dispose();
    super.dispose();
  }
}

/// A counter that rings each time it is bumped.
class ValueNotifierInt extends ChangeNotifier {
  int value = 0;
  void bump() {
    value++;
    notifyListeners();
  }
}
