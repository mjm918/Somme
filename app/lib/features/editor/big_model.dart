import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../src/rust/api/big.dart' as bg;

/// What the bar over a big file is for.
enum BigBar { find, line }

/// What the view brings on screen the next time it is laid out.
enum Reveal { cursor, center }

/// A file too big for the code editor. Its text stays in the core: this
/// knows where the cursor is and how far the view is scrolled, and asks
/// the core for the lines on screen.
class BigDoc extends ChangeNotifier {
  BigDoc(this.id, {required this.focus}) : state = bg.bigState(id: id) ?? _none {
    query.addListener(_queryChanged);
  }

  static const _none = bg.BigState(
    lines: 1,
    cursorLine: 0,
    cursorChar: 0,
    cursorColumn: 0,
    selected: false,
    dirty: false,
    canUndo: false,
    canRedo: false,
    changes: 0,
    bytes: 0,
    selectedBytes: 0,
    fromLine: 0,
    toLine: 0,
  );

  /// The number the core knows the text by.
  final int id;

  /// The keyboard's place in the text.
  final FocusNode focus;

  bg.BigState state;
  bool _gone = false;

  // ---- the view

  final vertical = ScrollController();
  final horizontal = ScrollController();

  /// How far the view was scrolled when last laid out, to come back to.
  double top = 0, left = 0;

  /// Sizes from the last layout.
  double lineHeight = 20, cell = 8, viewHeight = 0;

  /// What to bring on screen at the next layout.
  Reveal? pending;

  /// How many rows a page key moves by: a screen less one.
  int get pageRows => math.max(1, (viewHeight / lineHeight).floor() - 1);

  void _took(bg.BigState? next, {Reveal? reveal = Reveal.cursor}) {
    if (next == null || _gone) return;
    final edited = next.changes != state.changes;
    state = next;
    if (reveal != null) {
      pending = reveal;
      _stopScrolling();
    }
    if (edited && finding != null) _count(finding!);
    notifyListeners();
  }

  /// Ends a scroll that still glides, so it does not carry the view away
  /// from what is shown next.
  void _stopScrolling() {
    for (final scroller in [vertical, horizontal]) {
      if (scroller.hasClients) scroller.jumpTo(scroller.offset);
    }
  }

  /// Reads where things are again, after the core changed the text by
  /// itself: a save, or a tool.
  void refresh({Reveal? reveal}) => _took(bg.bigState(id: id), reveal: reveal);

  // ---- keys

  void move(bg.BigMove to, {bool select = false}) => _took(bg.bigMove(id: id, to: to, select: select, page: pageRows));

  void delete(bg.BigDelete how) => _took(bg.bigDelete(id: id, how: how));

  /// Puts text where the cursor or the selection is. Typed text joins what
  /// was typed just before, so one undo takes it all back.
  void insert(String text, {bool typed = false}) {
    if (text.isNotEmpty) _took(bg.bigInsert(id: id, text: text, typed: typed));
  }

  void undo() => _took(bg.bigUndo(id: id));
  void redo() => _took(bg.bigRedo(id: id));
  void selectAll() => _took(bg.bigSelectAll(id: id), reveal: null);
  void deselect() => _took(bg.bigDeselect(id: id));

  Future<void> copy() async {
    final text = await bg.bigCopy(id: id);
    if (text != null) await Clipboard.setData(ClipboardData(text: text));
  }

  Future<void> cut() async {
    final text = await bg.bigCut(id: id);
    if (text == null) return;
    await Clipboard.setData(ClipboardData(text: text));
    refresh(reveal: Reveal.cursor);
  }

  Future<void> paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text != null) insert(text);
  }

  // ---- the mouse

  /// A click at a place in a line as it is laid out. See the core's
  /// `big_click`.
  void click(int line, int at, int skip, int take, {required int count, required bool extend}) =>
      _took(bg.bigClick(id: id, line: line, at: at, skip: skip, take: take, count: count, extend: extend), reveal: null);

  void drag(int line, int at, int skip, int take) => _took(bg.bigDrag(id: id, line: line, at: at, skip: skip, take: take), reveal: null);

  /// Takes hold of one end of the selection, for [drag] to move.
  void hold({required bool start}) => _took(bg.bigHold(id: id, start: start), reveal: null);

  /// Puts the cursor at the start of a line, counted from 1, in the middle
  /// of the view.
  void goToLine(int line) => _took(
    bg.bigGoToLine(id: id, line: line),
    reveal: Reveal.center,
  );

  // ---- finding

  /// The bar on top, for finding text or going to a line. Null when closed.
  BigBar? bar;

  /// What is typed in the bar.
  final query = TextEditingController();
  final queryFocus = FocusNode(debugLabel: 'big file bar');

  /// Capital and small letters are not the same, and what is typed is a
  /// regular expression.
  bool matchCase = false, pattern = false;

  /// What to put in place of a match, and whether the bar has a row for it.
  final replacement = TextEditingController();
  final replacementFocus = FocusNode(debugLabel: 'big file replace');
  bool replacing = false;

  /// How many matches the whole text has, once counted.
  int? count;

  /// The last search found nothing.
  bool missed = false;

  /// What is typed is not a valid pattern.
  bool invalid = false;

  bg.BigQuery? _searched;

  /// What was last looked for, for the next time the find bar opens.
  String _lastFind = '';
  static int _runs = 0;
  int _findRun = 0, _countRun = 0;

  /// What the find bar looks for. Null when it looks for nothing.
  bg.BigQuery? get finding {
    if (bar != BigBar.find) return null;
    final text = query.text;
    return text.isEmpty || text.contains('\n') ? null : bg.BigQuery(text: text, matchCase: matchCase, pattern: pattern);
  }

  void toggleCase() {
    matchCase = !matchCase;
    _queryChanged();
  }

  void togglePattern() {
    pattern = !pattern;
    _queryChanged();
  }

  void toggleReplacing() {
    replacing = !replacing;
    notifyListeners();
  }

  /// Opens the bar, with the row to replace what is found when `replace`.
  void openBar(BigBar mode, {bool replace = false}) {
    if (replace) replacing = true;
    if (bar != mode) {
      if (bar == BigBar.find) _lastFind = query.text;
      bar = mode;
      // A short selection on one line is what to find, else what was
      // found last.
      final text = mode == BigBar.find ? (bg.bigSelectedLine(id: id) ?? _lastFind) : '';
      _searched = null;
      query.text = text;
      _queryChanged();
    }
    query.selection = TextSelection(baseOffset: 0, extentOffset: query.text.length);
    (replace ? replacementFocus : queryFocus).requestFocus();
    notifyListeners();
  }

  void closeBar() {
    if (bar == null) return;
    _stopSearches();
    if (bar == BigBar.find) _lastFind = query.text;
    bar = null;
    _searched = null;
    count = null;
    missed = false;
    invalid = false;
    focus.requestFocus();
    notifyListeners();
  }

  void _stopSearches() {
    for (final run in [_findRun, _countRun]) {
      if (run != 0) bg.bigSearchStop(run: run);
    }
    _findRun = 0;
    _countRun = 0;
  }

  /// Counts the matches of a new query, and selects the first one from the
  /// cursor on.
  void _queryChanged() {
    final now = finding;
    if (now == _searched) return;
    _searched = now;
    _stopSearches();
    count = null;
    missed = false;
    invalid = now != null && !bg.bigQueryOk(query: now);
    notifyListeners();
    if (now == null || invalid) return;
    _count(now);
    find(forward: true, fresh: true);
  }

  Future<void> _count(bg.BigQuery what) async {
    if (_countRun != 0) bg.bigSearchStop(run: _countRun);
    final run = ++_runs;
    _countRun = run;
    final found = await bg.bigCount(id: id, run: run, query: what);
    if (_gone || _countRun != run) return;
    _countRun = 0;
    if (found == null) return;
    count = found;
    notifyListeners();
  }

  /// Selects the next match, or the one before, wrapping around.
  Future<void> find({required bool forward, bool fresh = false}) async {
    final what = finding;
    if (what == null || invalid) return;
    if (_findRun != 0) bg.bigSearchStop(run: _findRun);
    final run = ++_runs;
    _findRun = run;
    final found = await bg.bigFind(id: id, run: run, query: what, forward: forward, fresh: fresh);
    if (_gone || _findRun != run) return;
    _findRun = 0;
    if (found == null) return;
    missed = !found;
    if (found) {
      refresh(reveal: Reveal.center);
    } else {
      notifyListeners();
    }
  }

  /// Puts what is typed in place of the match that is selected, and goes to
  /// the next one.
  void replaceMatch() {
    final what = finding;
    if (what == null || invalid) return;
    _took(bg.bigReplace(id: id, query: what, new_: replacement.text));
    find(forward: true, fresh: true);
  }

  /// Puts what is typed in place of every match, as one change to undo.
  Future<void> replaceAll() async {
    final what = finding;
    if (what == null || invalid) return;
    if (_findRun != 0) bg.bigSearchStop(run: _findRun);
    final run = ++_runs;
    _findRun = run;
    final replaced = await bg.bigReplaceAll(id: id, run: run, query: what, new_: replacement.text);
    if (_gone || _findRun != run) return;
    _findRun = 0;
    if (replaced != null) refresh(reveal: Reveal.cursor);
  }

  /// Finds the next match, or opens the find bar.
  void findOrOpen({required bool forward}) {
    if (bar == BigBar.find) {
      find(forward: forward);
    } else {
      openBar(BigBar.find);
    }
  }

  /// Goes to the line typed in the bar.
  void goToTyped() {
    final line = int.tryParse(query.text.trim());
    if (line == null) return;
    goToLine(line);
    closeBar();
  }

  /// What the bar says beside what is typed.
  String get barStatus {
    if (bar == BigBar.line) return 'of ${state.lines}';
    if (query.text.isEmpty) return '';
    if (invalid) return 'Not valid';
    return switch (count) {
      0 => 'No matches',
      1 => '1 match',
      final int count => '$count matches',
      null => missed ? 'No matches' : 'Counting…',
    };
  }

  @override
  void dispose() {
    _gone = true;
    _stopSearches();
    bg.bigClose(id: id);
    query.dispose();
    queryFocus.dispose();
    replacement.dispose();
    replacementFocus.dispose();
    vertical.dispose();
    horizontal.dispose();
    super.dispose();
  }
}
