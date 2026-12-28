import 'dart:async';

import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/core.dart';
import '../../core/work_tab.dart';
import '../../src/rust/api/editor.dart' as ed;
import 'board_model.dart';

/// A board in a tab: mind maps, notes, tables, charts, wireframes and
/// slides on one endless canvas. Saved as a `.board` file, which is plain
/// JSON and sits well in a git repository.
class BoardTab extends WorkTab {
  BoardTab({Board? board, this.path}) : board = board ?? Board() {
    this.board.addListener(_changed);
  }

  final Board board;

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
  String get autoTitle => _fileName ?? 'Untitled board';

  bool get dirty => board.dirty;

  /// Asks the board view to show the AI box, at a point on the board.
  final aiAsk = ValueNotifierInt();

  Timer? _autosave;
  bool _saving = false;
  bool _wasDirty = false;

  void _changed() {
    // Once a board has a file, changes go to it a moment after they stop,
    // as Freeform and Notes do.
    if (path != null && board.dirty) {
      _autosave?.cancel();
      _autosave = Timer(const Duration(milliseconds: 1200), () => unawaited(save(auto: true)));
    }
    if (board.dirty != _wasDirty) {
      _wasDirty = board.dirty;
      notifyListeners();
    }
  }

  /// Opens a board file.
  static Future<BoardTab> open(String path) async {
    final doc = await ed.editorRead(disk: 0, path: path, kind: ed.TextKind.whole, sudo: false);
    final board = doc.text.trim().isEmpty ? Board() : Board.parse(doc.text);
    return BoardTab(board: board, path: path);
  }

  /// Saves the board. A new one asks where first; false when that was
  /// cancelled or the file could not be written.
  Future<bool> save({bool askWhere = false, bool auto = false}) async {
    if (_saving) return false;
    var where = path;
    final wasScratch = scratch;
    // Saved by hand, a board kept in the app's folder asks where it goes.
    if (where == null || askWhere || (wasScratch && !auto)) {
      final picked = await picker.getSaveLocation(
        suggestedName: '${_fileName ?? 'Untitled'}.$extension',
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
      final text = board.encode();
      await ed.editorWrite(disk: 0, path: where, text: text, sudo: false);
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
