import 'dart:async';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:re_editor/re_editor.dart';

/// Find and replace in the code editor. It does what the editor package's
/// own does, but stays quick in long files: the places of all matches are
/// worked out in one pass, and only those near the screen are drawn.
class CodeFind extends ValueNotifier<CodeFindValue?> implements CodeFindController {
  CodeFind(this._code) : super(null) {
    _code.addListener(_look);
    findInputController.addListener(_typed);
  }

  final CodeLineEditingController _code;

  @override
  final findInputController = TextEditingController();
  @override
  final replaceInputController = TextEditingController();
  @override
  final findInputFocusNode = FocusNode(debugLabel: 'find');
  @override
  final replaceInputFocusNode = FocusNode(debugLabel: 'replace');

  /// Folded lines are being opened: the text stays the same.
  bool _opening = false;

  /// A match is being replaced: the next one is wanted after it.
  bool _replacing = false;

  @override
  void dispose() {
    _stop();
    _code.removeListener(_look);
    findInputController.dispose();
    replaceInputController.dispose();
    findInputFocusNode.dispose();
    replaceInputFocusNode.dispose();
    super.dispose();
  }

  // ---- the bar

  @override
  void findMode() => _open(findInputFocusNode, replace: false);

  @override
  void replaceMode() => _open(replaceInputFocusNode, replace: true);

  void _open(FocusNode focus, {required bool replace}) {
    focus.requestFocus();
    // A selection on one line is what to find.
    final picked = _code.selection;
    final text = picked.isCollapsed || !picked.isSameLine ? findInputController.text : _code.selectedText;
    findInputController.removeListener(_typed);
    findInputController.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    findInputController.addListener(_typed);
    final was = value ?? const CodeFindValue.empty();
    _set(was.option.copyWith(pattern: text), replace: replace || was.replaceMode);
  }

  static void _focusOn(FocusNode focus, TextEditingController text) {
    focus.requestFocus();
    text.selection = TextSelection(baseOffset: 0, extentOffset: text.text.length);
  }

  @override
  void focusOnFindInput() => _focusOn(findInputFocusNode, findInputController);

  @override
  void focusOnReplaceInput() => _focusOn(replaceInputFocusNode, replaceInputController);

  @override
  void toggleMode() {
    if (value case final now?) value = now.copyWith(replaceMode: !now.replaceMode, result: now.result);
  }

  @override
  void close() {
    _stop();
    value = null;
  }

  @override
  void toggleRegex() {
    if (value?.option case final option?) _set(option.copyWith(regex: !option.regex));
  }

  @override
  void toggleCaseSensitive() {
    if (value?.option case final option?) _set(option.copyWith(caseSensitive: !option.caseSensitive));
  }

  void _typed() {
    final option = value?.option;
    if (option != null && option.pattern != findInputController.text) _set(option.copyWith(pattern: findInputController.text));
  }

  void _set(CodeFindOption option, {bool? replace}) {
    value = (value ?? const CodeFindValue.empty()).copyWith(option: option, replaceMode: replace, result: null, searching: true);
    _look();
  }

  // ---- searching

  /// The text that was last searched, and the lines it was made of.
  String _text = '';
  CodeLines? _textOf;

  Isolate? _search;
  ReceivePort? _answer;

  void _stop() {
    _search?.kill(priority: Isolate.immediate);
    _answer?.close();
    _search = null;
    _answer = null;
  }

  /// Looks for the matches when the text or what to find changed.
  void _look() {
    final now = value;
    if (now == null || _opening) return;
    final option = now.option, lines = _code.codeLines, known = now.result;
    if (option.pattern.isEmpty) {
      _stop();
      value = now.copyWith(result: null, searching: false);
      return;
    }
    final fresh = known?.option != option;
    if (!fresh && (identical(lines, known!.codeLines) || lines.equals(known.codeLines))) {
      _stop();
      value = now.copyWith(result: known, searching: false);
      return;
    }
    if (!identical(lines, _textOf)) {
      _text = lines.asString(TextLineBreak.lf);
      _textOf = lines;
    }
    unawaited(_find(option, lines, fresh: fresh));
  }

  Future<void> _find(CodeFindOption option, CodeLines lines, {required bool fresh}) async {
    // What is still being looked for is not wanted any more.
    _stop();
    final answer = _answer = ReceivePort();
    final job = (to: answer.sendPort, text: _text, option: option, from: _code.unfoldLineSelection, after: _replacing);
    final search = await Isolate.spawn(_findAll, job, onError: answer.sendPort);
    if (!identical(answer, _answer)) return search.kill(priority: Isolate.immediate);
    _search = search;
    final Object? found;
    try {
      found = await answer.first;
    } on StateError {
      // It was stopped.
      return;
    }
    if (!identical(answer, _answer)) return;
    _search = null;
    _answer = null;
    final now = value;
    if (now == null) return;
    final next = now.copyWith(
      searching: false,
      result: found is _Found && found.matches.isNotEmpty
          ? CodeFindResult(index: found.index, matches: found.matches, option: option, codeLines: lines, dirty: false)
          : null,
    );
    if (fresh) _show(next);
    value = next;
  }

  // ---- stepping and replacing

  @override
  void nextMatch() => _step((result) => result.next);

  @override
  void previousMatch() => _step((result) => result.previous);

  void _step(CodeFindResult Function(CodeFindResult result) to) {
    final result = value?.result;
    if (result == null || result.dirty) return;
    final next = value!.copyWith(result: to(result));
    _show(next);
    value = next;
    // With one match nothing changes, so nothing would bring it on screen.
    if (result.matches.length > 1) return;
    if (currentMatchSelection case final only?) _code.makePositionCenterIfInvisible(only.start);
  }

  @override
  void replaceMatch() {
    final result = value?.result;
    if (result == null || result.dirty) return;
    if (currentMatchSelection == null) _show(value!);
    final match = currentMatchSelection;
    if (match == null) return;
    _replacing = true;
    final before = _code.codeLines;
    _code.replaceSelection(replaceInputController.text, match);
    final next = value!.copyWith(result: result.next.copyWith(dirty: !before.equals(_code.codeLines)));
    _show(next);
    value = next;
    _replacing = false;
  }

  @override
  void replaceAllMatches() {
    final result = value?.result;
    final pattern = value?.option.regExp;
    if (result == null || result.dirty || pattern == null) return;
    _replacing = true;
    final before = _code.codeLines;
    _code.replaceAll(pattern, replaceInputController.text);
    value = value?.copyWith(result: result.copyWith(dirty: !before.equals(_code.codeLines)));
    _replacing = false;
  }

  /// Opens the folded lines the current match is in, from the outside in.
  void _show(CodeFindValue found) {
    final match = found.result?.currentMatch;
    if (match == null) return;
    _opening = true;
    while (true) {
      final start = _code.lineIndex2Index(match.startIndex);
      final folded = start.chunkIndex >= 0 ? start : _code.lineIndex2Index(match.endIndex);
      if (folded.chunkIndex < 0) break;
      _code.expandChunk(folded.index);
    }
    _opening = false;
  }

  // ---- marks on screen

  /// How many lines over and under the screen have their matches marked, so
  /// that scrolling a little needs no new marks.
  static const _around = 200;

  /// The lines whose matches are marked, as the editor counts them: a fold
  /// is one line.
  int _from = 0, _to = _around * 2;

  /// The marks made last, and what they were made of.
  List<CodeLineSelection> _marks = const [];
  (List<CodeLineSelection>, CodeLines, int, int)? _marksOf;

  /// The editor shows the lines from `first` to `last` now. True when it has
  /// to be built again to mark the matches there.
  bool showing(int first, int last) {
    if (first >= _from && last <= _to) return false;
    _from = first - _around;
    _to = last + _around;
    return value?.result != null;
  }

  /// The matches near the screen: it takes the editor long to look through
  /// all of them for each frame it draws.
  @override
  List<CodeLineSelection>? get allMatchSelections {
    final result = value?.result;
    if (result == null || result.dirty) return null;
    final matches = result.matches, lines = _code.codeLines;
    if (_marksOf case (final of, final had, final from, final to) when identical(of, matches) && identical(had, lines) && from == _from && to == _to) {
      return _marks;
    }
    _marksOf = (matches, lines, _from, _to);
    if (lines.isEmpty) return _marks = const [];
    final first = lines.index2lineIndex(_from.clamp(0, lines.length - 1));
    final last = _to >= lines.length ? lines.lineCount : lines.index2lineIndex(_to);
    // Matches are in order, so the first one is found by halves.
    var low = 0, high = matches.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      matches[middle].endIndex < first ? low = middle + 1 : high = middle;
    }
    final marks = <CodeLineSelection>[];
    for (; low < matches.length && matches[low].startIndex <= last; low++) {
      if (convertMatchToSelection(matches[low]) case final mark?) marks.add(mark);
    }
    return _marks = marks;
  }

  @override
  CodeLineSelection? get currentMatchSelection {
    final result = value?.result;
    final match = result?.currentMatch;
    return match == null || result!.dirty ? null : convertMatchToSelection(match);
  }

  /// Where a match is among the lines the editor shows. Null when it is in
  /// folded lines.
  @override
  CodeLineSelection? convertMatchToSelection(CodeLineSelection match) {
    final base = _code.lineIndex2Index(match.baseIndex);
    final extent = match.isSameLine ? base : _code.lineIndex2Index(match.extentIndex);
    if (base.chunkIndex >= 0 || extent.chunkIndex >= 0) return null;
    return match.copyWith(baseIndex: base.index, extentIndex: extent.index);
  }
}

typedef _Job = ({SendPort to, String text, CodeFindOption option, CodeLineSelection from, bool after});
typedef _Found = ({List<CodeLineSelection> matches, int index});

/// Finds every match, away from the screen's thread, and the one to go to.
void _findAll(_Job job) => Isolate.exit(job.to, findAll(job.text, job.option, from: job.from, after: job.after));

/// Every match in `text`, whose lines end in `\n`, and which of them to go
/// to: the one at the selection `from` or the last before it, or with
/// `after` the first one after it.
@visibleForTesting
({List<CodeLineSelection> matches, int index}) findAll(String text, CodeFindOption option, {required CodeLineSelection from, required bool after}) {
  final matches = <CodeLineSelection>[];
  // The line that was reached, where it starts and where it ends. Matches
  // come in order, so it never goes back.
  var line = 0, start = 0;
  int endOf(int start) {
    final at = text.indexOf('\n', start);
    return at < 0 ? text.length : at;
  }

  var end = endOf(0);
  void reach(int offset) {
    while (offset > end) {
      start = end + 1;
      end = endOf(start);
      line++;
    }
  }

  final Iterable<Match> found = option.regExp?.allMatches(text) ?? const [];
  for (final match in found) {
    reach(match.start);
    final baseIndex = line, baseOffset = match.start - start;
    reach(match.end);
    matches.add(CodeLineSelection(baseIndex: baseIndex, baseOffset: baseOffset, extentIndex: line, extentOffset: match.end - start));
  }
  if (matches.isEmpty) return (matches: matches, index: -1);
  final int index;
  if (after) {
    index = matches.indexWhere(
      (match) => match.contains(from) || match.startIndex > from.endIndex || (match.startIndex == from.endIndex && match.startOffset >= from.endOffset),
    );
    return (matches: matches, index: index < 0 ? matches.length - 1 : index);
  }
  index = matches.lastIndexWhere(
    (match) => match.contains(from) || match.endIndex < from.startIndex || (match.endIndex == from.startIndex && match.endOffset <= from.startOffset),
  );
  return (matches: matches, index: index < 0 ? 0 : index);
}
