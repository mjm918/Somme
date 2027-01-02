import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:re_highlight/re_highlight.dart';

import '../../core/core.dart';
import '../../src/rust/api/git.dart' as git;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/pressable.dart';
import '../editor/code_theme.dart';
import '../editor/languages.dart';

/// Files with more changed lines than this start folded.
const _foldLines = 1000;

/// Files with more diff lines than this show without code colors.
const _maxColorLines = 20000;

/// Which files of a diff are folded. A file the user did not touch folds by
/// itself when it is deleted or very long.
class DiffFolds extends ChangeNotifier {
  final Map<String, bool> _set = {};

  bool folded(git.FileDiff file) => _set[file.path] ?? (file.status == git.FileStatus.deleted || file.added + file.removed > _foldLines);

  void fold(git.FileDiff file, bool folded) {
    _set[file.path] = folded;
    notifyListeners();
  }
}

enum _Kind { gap, file, hunk, line, note, pair }

/// One line of the long list of diffs.
class _Row {
  const _Row(this.kind, [this.f = 0, this.h = 0, this.l = 0, this.r = -1]);
  final _Kind kind;
  final int f, h, l;

  /// Side by side, the line on the new side; [l] is the one on the old
  /// side. -1 when a side has no line.
  final int r;
}

/// Code colors for one file: by hunk, then line, the colored pieces of the
/// line. Null for a line that has none.
typedef _FileColors = List<List<List<InlineSpan>?>>;

final _highlighter = Highlight();
final _known = <String>{};

/// Tabs as four spaces, so code lines up.
String _tabs(String text) => text.replaceAll('\t', '    ');

/// The lines of `code`, each as its colored pieces.
List<List<InlineSpan>> _colorLines(String code, Lang lang, Map<String, TextStyle> theme) {
  final mode = lang.mode;
  if (mode == null) return const [];
  if (_known.add(lang.id)) _highlighter.registerLanguage(lang.id, mode);
  final result = _highlighter.highlight(code: code, language: lang.id);
  final renderer = TextSpanRenderer(null, theme);
  result.render(renderer);
  final lines = <List<InlineSpan>>[[]];
  void walk(InlineSpan span, TextStyle? inherited) {
    if (span is! TextSpan) return;
    final style = span.style ?? inherited;
    final text = span.text;
    if (text != null && text.isNotEmpty) {
      final parts = text.split('\n');
      for (var i = 0; i < parts.length; i++) {
        if (i > 0) lines.add([]);
        if (parts[i].isNotEmpty) lines.last.add(TextSpan(text: parts[i], style: style));
      }
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      walk(child, style);
    }
  }

  final span = renderer.span;
  if (span != null) walk(span, null);
  return lines;
}

/// Colors a file's diff. Each side is read as one text: the old side has
/// the removed lines, the new side the added ones, and both keep the lines
/// around them that did not change, so the code still makes sense.
_FileColors? _colorFile(git.FileDiff file, Map<String, TextStyle> theme) {
  final lang = detectLanguage(file.path);
  if (lang == null || lang.mode == null) return null;
  if (file.hunks.fold<int>(0, (n, hunk) => n + hunk.lines.length) > _maxColorLines) return null;
  final before = StringBuffer(), after = StringBuffer();
  var beforeAt = 0, afterAt = 0;
  // By hunk, then line: the side it shows from, and its line there.
  final where = <List<(bool, int)?>>[];
  for (final hunk in file.hunks) {
    final at = <(bool, int)?>[];
    for (final line in hunk.lines) {
      final text = _tabs(line.text);
      switch (line.kind) {
        case git.LineKind.removed:
          before.writeln(text);
          at.add((false, beforeAt++));
        case git.LineKind.added:
          after.writeln(text);
          at.add((true, afterAt++));
        case git.LineKind.context:
          before.writeln(text);
          beforeAt++;
          after.writeln(text);
          at.add((true, afterAt++));
        case git.LineKind.note:
          at.add(null);
      }
    }
    where.add(at);
  }
  try {
    final old = _colorLines(before.toString(), lang, theme), fresh = _colorLines(after.toString(), lang, theme);
    return [
      for (final hunk in where)
        [
          for (final at in hunk)
            if (at == null) null else (at.$1 ? fresh : old).elementAtOrNull(at.$2),
        ],
    ];
  } on Object {
    // Code the highlighter can't read shows plain.
    return null;
  }
}

(String, Color) statusMark(git.FileStatus status, Tokens t) => switch (status) {
  git.FileStatus.modified => ('M', t.warn),
  git.FileStatus.added => ('A', t.ok),
  git.FileStatus.untracked => ('U', t.ok),
  git.FileStatus.deleted => ('D', t.bad),
  git.FileStatus.renamed => ('R', t.accentText),
};

IconData _statusIcon(git.FileStatus status) => switch (status) {
  git.FileStatus.modified => LucideIcons300.filePen,
  git.FileStatus.added || git.FileStatus.untracked => LucideIcons300.filePlus,
  git.FileStatus.deleted => LucideIcons300.fileMinus,
  git.FileStatus.renamed => LucideIcons300.arrowRightLeft,
};

/// `src/ui/` and `main.rs` from `src/ui/main.rs`.
(String, String) splitPath(String path) {
  final cut = path.lastIndexOf('/');
  return cut < 0 ? ('', path) : (path.substring(0, cut + 1), path.substring(cut + 1));
}

/// Lines longer than this are not compared word by word, like the old app.
const _maxMarkLength = 1000;

final _wordRe = RegExp(r'[\p{L}\p{N}_]+|\s+|[^\p{L}\p{N}_\s]', unicode: true);

/// The parts of a removed line and of the added line it became that differ,
/// as start and end offsets on each side. Words with only spaces between
/// them make one part. Lines with too little in common get none: then the
/// whole line changed, and its tint says so already.
(List<(int, int)>, List<(int, int)>) changedRuns(String old, String fresh) {
  const none = (<(int, int)>[], <(int, int)>[]);
  if (old == fresh || old.length > _maxMarkLength || fresh.length > _maxMarkLength) return none;
  final a = _wordRe.allMatches(old).toList(), b = _wordRe.allMatches(fresh).toList();
  final n = a.length, m = b.length;
  if (n == 0 || m == 0 || n * m > 250000) return none;
  final aw = [for (final w in a) w[0]!], bw = [for (final w in b) w[0]!];
  // How many words match from here on, at best.
  final same = List.generate(n + 1, (_) => Uint16List(m + 1));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      same[i][j] = aw[i] == bw[j] ? same[i + 1][j + 1] + 1 : math.max(same[i + 1][j], same[i][j + 1]);
    }
  }
  if (2 * same[0][0] / (n + m) < .25) return none;
  final gone = <(int, int)>[], added = <(int, int)>[];
  void push(List<(int, int)> runs, String text, Match word) {
    if (runs.isNotEmpty && text.substring(runs.last.$2, word.start).trim().isEmpty) {
      runs.last = (runs.last.$1, word.end);
    } else {
      runs.add((word.start, word.end));
    }
  }

  var i = 0, j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && aw[i] == bw[j]) {
      i++;
      j++;
    } else if (j >= m || (i < n && same[i + 1][j] >= same[i][j + 1])) {
      push(gone, old, a[i++]);
    } else {
      push(added, fresh, b[j++]);
    }
  }
  // Spaces at the ends of a part are not a change worth marking.
  List<(int, int)> trim(List<(int, int)> runs, String text) {
    final out = <(int, int)>[];
    for (var (start, end) in runs) {
      while (start < end && text[start].trim().isEmpty) {
        start++;
      }
      while (end > start && text[end - 1].trim().isEmpty) {
        end--;
      }
      if (start < end) out.add((start, end));
    }
    return out;
  }

  return (trim(gone, old), trim(added, fresh));
}

/// The removed lines of a hunk that became added ones, by line: a run of
/// removed lines right before a run of added ones pairs up in order.
List<(int, int)> _pairs(List<git.DiffLine> lines) {
  final out = <(int, int)>[];
  var i = 0;
  while (i < lines.length) {
    if (lines[i].kind != git.LineKind.removed) {
      i++;
      continue;
    }
    final start = i;
    while (i < lines.length && lines[i].kind == git.LineKind.removed) {
      i++;
    }
    final mid = i;
    while (i < lines.length && lines[i].kind == git.LineKind.added) {
      i++;
    }
    for (var k = 0; k < math.min(mid - start, i - mid); k++) {
      out.add((start + k, mid + k));
    }
  }
  return out;
}

/// By hunk, then line, the parts of each changed line that differ from the
/// line it pairs with. Null for a line that has none.
typedef _FileMarks = List<List<List<(int, int)>?>>;

_FileMarks _markFile(git.FileDiff file) {
  // Very long diffs show without them, like without colors.
  if (file.hunks.fold<int>(0, (n, hunk) => n + hunk.lines.length) > _maxColorLines) return const [];
  return [for (final hunk in file.hunks) _markHunk(hunk.lines)];
}

List<List<(int, int)>?> _markHunk(List<git.DiffLine> lines) {
  final marks = List<List<(int, int)>?>.filled(lines.length, null);
  for (final (old, fresh) in _pairs(lines)) {
    final (a, b) = changedRuns(_tabs(lines[old].text), _tabs(lines[fresh].text));
    if (a.isNotEmpty) marks[old] = a;
    if (b.isNotEmpty) marks[fresh] = b;
  }
  return marks;
}

/// A line's text as its colored pieces, with the parts that changed on
/// [mark].
InlineSpan _lineSpan(String text, List<InlineSpan>? spans, List<(int, int)>? marks, Color? mark) {
  final pieces = spans != null && spans.isNotEmpty ? spans : <InlineSpan>[TextSpan(text: text)];
  if (marks == null || marks.isEmpty || mark == null) return TextSpan(children: pieces);
  final out = <InlineSpan>[];
  var at = 0, next = 0;
  for (final piece in pieces) {
    final words = piece is TextSpan ? piece.text : null;
    if (piece is! TextSpan || words == null) {
      out.add(piece);
      continue;
    }
    var from = 0;
    while (from < words.length) {
      while (next < marks.length && marks[next].$2 <= at + from) {
        next++;
      }
      final on = next < marks.length && marks[next].$1 <= at + from;
      final to = next >= marks.length ? words.length : math.min(words.length, (on ? marks[next].$2 : marks[next].$1) - at);
      out.add(
        TextSpan(
          text: words.substring(from, to),
          style: on ? (piece.style ?? const TextStyle()).copyWith(backgroundColor: mark) : piece.style,
        ),
      );
      from = to;
    }
    at += words.length;
  }
  return TextSpan(children: out);
}

/// The height of a line of a diff, and the size of its letters.
(double, double) diffMetrics() {
  final size = core.settings.fontSize.clamp(6, 72) * .9;
  return (size, (size * 1.6).roundToDouble());
}

/// Diffs of files in one long list: a bar for each file, then its changed
/// lines with their numbers.
class DiffList extends StatefulWidget {
  const DiffList({super.key, required this.files, required this.folds, this.version = 0, this.split = false, this.selectable = false});
  final List<git.FileDiff> files;
  final DiffFolds folds;

  /// Goes up when the files were read anew.
  final int version;

  /// The old lines on the left and the new ones on the right, not one under
  /// the other.
  final bool split;

  /// The code can be picked with the mouse and copied, and the keys scroll
  /// the list.
  final bool selectable;

  @override
  State<DiffList> createState() => DiffListState();
}

class DiffListState extends State<DiffList> {
  final _down = ScrollController();
  final _across = ScrollController();
  List<_Row> _rows = const [];

  /// The most characters a line has, which sets how wide the list scrolls.
  int _widest = 0;
  int _version = -1;

  /// Code colors and changed words by file, made the first time a file's
  /// lines show.
  final Map<int, _FileColors?> _colors = {};
  final Map<int, _FileMarks> _marks = {};
  final Set<int> _coloring = {};

  /// Side by side, the new side is the one text is picked from. A click
  /// on the old side picks from that one instead.
  bool _newSide = true;

  List<git.FileDiff> get _list => widget.files;
  DiffFolds get _folds => widget.folds;

  @override
  void initState() {
    super.initState();
    _folds.addListener(_changed);
    _build();
  }

  @override
  void didUpdateWidget(DiffList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.folds != widget.folds) {
      oldWidget.folds.removeListener(_changed);
      widget.folds.addListener(_changed);
    }
    if (oldWidget.files != widget.files || oldWidget.version != widget.version || oldWidget.folds != widget.folds || oldWidget.split != widget.split) _build();
  }

  @override
  void dispose() {
    _folds.removeListener(_changed);
    _down.dispose();
    _across.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(_build);
  }

  void _build() {
    if (_version != widget.version) {
      _version = widget.version;
      _colors.clear();
      _marks.clear();
      _coloring.clear();
    }
    final rows = <_Row>[];
    var widest = 0;
    for (final (f, file) in _list.indexed) {
      if (f > 0) rows.add(const _Row(_Kind.gap));
      rows.add(_Row(_Kind.file, f));
      if (_folds.folded(file)) continue;
      if (file.binary || file.hunks.isEmpty) {
        rows.add(_Row(_Kind.note, f));
        continue;
      }
      for (final (h, hunk) in file.hunks.indexed) {
        rows.add(_Row(_Kind.hunk, f, h));
        widest = math.max(widest, hunk.header.length);
        final lines = hunk.lines;
        for (final line in lines) {
          final length = line.text.length + 3 * '\t'.allMatches(line.text).length;
          if (length > widest) widest = length;
        }
        if (!widget.split) {
          for (var l = 0; l < lines.length; l++) {
            rows.add(_Row(_Kind.line, f, h, l));
          }
          continue;
        }
        // Side by side: a line that stayed shows on both sides, and removed
        // lines face the added lines that follow them.
        var i = 0;
        while (i < lines.length) {
          final kind = lines[i].kind;
          if (kind != git.LineKind.removed && kind != git.LineKind.added) {
            rows.add(_Row(_Kind.pair, f, h, i, i));
            i++;
            continue;
          }
          final gone = <int>[], added = <int>[];
          while (i < lines.length && lines[i].kind == git.LineKind.removed) {
            gone.add(i++);
          }
          while (i < lines.length && lines[i].kind == git.LineKind.added) {
            added.add(i++);
          }
          for (var k = 0; k < math.max(gone.length, added.length); k++) {
            rows.add(_Row(_Kind.pair, f, h, k < gone.length ? gone[k] : -1, k < added.length ? added[k] : -1));
          }
        }
      }
    }
    _rows = rows;
    _widest = widest;
  }

  /// Unfolds a file and scrolls its diff to the top.
  void show(int f) {
    final file = _list.elementAtOrNull(f);
    if (file == null) return;
    if (_folds.folded(file)) _folds.fold(file, false);
    final at = _rows.indexWhere((row) => row.kind == _Kind.file && row.f == f);
    if (at < 0) return;
    final (_, rowH) = diffMetrics();
    // The list is as long as its rows say only after it is laid out again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_down.hasClients) return;
      _down.animateTo(math.min(at * rowH, _down.position.maxScrollExtent), duration: Motion.medium, curve: Motion.smooth);
    });
  }

  /// The colored pieces of a line, once its file has been read. Reading
  /// starts when a line of the file first shows.
  List<InlineSpan>? _spans(int f, int h, int l, Map<String, TextStyle> theme) {
    if (!_colors.containsKey(f)) {
      if (_coloring.add(f)) {
        final version = _version;
        final file = _list[f];
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || version != _version) return;
          final made = _colorFile(file, theme);
          final marks = _markFile(file);
          setState(() {
            _colors[f] = made;
            _marks[f] = marks;
          });
        });
      }
      return null;
    }
    return _colors[f]?.elementAtOrNull(h)?.elementAtOrNull(l);
  }

  /// Arrows, Page Up and Down, Space, Home and End move through the diff,
  /// as they did in the old app. Shift with an arrow is left to grow the
  /// picked text.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_down.hasClients) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final (_, rowH) = diffMetrics();
    final down = _down.position;
    final page = down.viewportDimension * .9;
    double? to, across;
    if (keys.isControlPressed || keys.isAltPressed) return KeyEventResult.ignored;
    if (keys.isMetaPressed) {
      // Command with up or down goes to the top or the end, as on a Mac.
      if (key == LogicalKeyboardKey.arrowUp) to = down.minScrollExtent;
      if (key == LogicalKeyboardKey.arrowDown) to = down.maxScrollExtent;
    } else if (key == LogicalKeyboardKey.space) {
      to = down.pixels + (keys.isShiftPressed ? -page : page);
    } else if (!keys.isShiftPressed) {
      if (key == LogicalKeyboardKey.arrowDown) to = down.pixels + rowH;
      if (key == LogicalKeyboardKey.arrowUp) to = down.pixels - rowH;
      if (key == LogicalKeyboardKey.pageDown) to = down.pixels + page;
      if (key == LogicalKeyboardKey.pageUp) to = down.pixels - page;
      if (key == LogicalKeyboardKey.home) to = down.minScrollExtent;
      if (key == LogicalKeyboardKey.end) to = down.maxScrollExtent;
      if (key == LogicalKeyboardKey.arrowRight) across = rowH * 3;
      if (key == LogicalKeyboardKey.arrowLeft) across = -rowH * 3;
    }
    if (to != null) {
      to = to.clamp(down.minScrollExtent, down.maxScrollExtent);
      // One line moves at once; a page glides.
      if ((to - down.pixels).abs() <= rowH) {
        _down.jumpTo(to);
      } else {
        _down.animateTo(to, duration: Motion.fast, curve: Motion.smooth);
      }
      return KeyEventResult.handled;
    }
    if (across != null && _across.hasClients) {
      final side = _across.position;
      _across.jumpTo((side.pixels + across).clamp(side.minScrollExtent, side.maxScrollExtent));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (size, rowH) = diffMetrics();
    final diffs = _diffs(t, size, rowH);
    if (!widget.selectable) return diffs;
    // Key presses reach this from the picked text, which holds the focus.
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _key,
      child: SelectionArea(child: diffs),
    );
  }

  Widget _diffs(Tokens t, double size, double rowH) {
    final code = t.code.copyWith(fontSize: size, height: 1.2);
    final painter = TextPainter(
      text: TextSpan(text: 'MMMMMMMMMM', style: code),
      textDirection: TextDirection.ltr,
    )..layout();
    final charW = painter.width / 10;
    painter.dispose();
    final numberW = (size * 3.6).roundToDouble(), signW = (size * 1.4).roundToDouble();
    final theme = syntaxTheme(t);
    final look = _Look(t: t, code: code, theme: theme, numberW: numberW, signW: signW, rowH: rowH);
    return LayoutBuilder(
      builder: (context, box) {
        final width = widget.split
            ? math.max(box.maxWidth, 2 * (numberW + signW + _widest * charW + 16) + 1)
            : math.max(box.maxWidth, numberW * 2 + signW + _widest * charW + 32);
        Widget list = ListView.builder(
          controller: _down,
          itemExtent: rowH,
          itemCount: _rows.length,
          itemBuilder: (context, i) {
            final row = _rows[i];
            final drawn = _row(look, row);
            // Only the code is picked and copied, not the bars and numbers.
            return widget.selectable && row.kind != _Kind.line && row.kind != _Kind.pair ? SelectionContainer.disabled(child: drawn) : drawn;
          },
        );
        if (widget.split && widget.selectable) {
          list = Listener(
            onPointerDown: (event) {
              final onNew = event.localPosition.dx >= width / 2;
              if (onNew != _newSide) setState(() => _newSide = onNew);
            },
            child: list,
          );
        }
        return SingleChildScrollView(
          controller: _across,
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: width, child: list),
        );
      },
    );
  }

  Widget _row(_Look look, _Row row) {
    final t = look.t;
    final files = _list;
    switch (row.kind) {
      case _Kind.gap:
        return const SizedBox.shrink();
      case _Kind.file:
        final file = files[row.f];
        final folded = _folds.folded(file);
        final (dir, name) = splitPath(file.path);
        final (_, color) = statusMark(file.status, t);
        final old = file.oldPath;
        return Pressable(
          onTap: () => _folds.fold(file, !folded),
          radius: 0,
          builder: (context, s) => AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            decoration: BoxDecoration(
              color: s.hovered ? t.f2 : t.f1,
              border: Border(
                top: BorderSide(color: t.line),
                bottom: BorderSide(color: t.line),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: folded ? 0 : .25,
                  duration: Motion.fast,
                  curve: Motion.smooth,
                  child: AppIcon(LucideIcons300.chevronRight, size: 13, color: t.t3),
                ),
                const SizedBox(width: 7),
                AppIcon(_statusIcon(file.status), size: 13, color: color),
                const SizedBox(width: 8),
                if (old != null) Text('$old → ', style: t.small.copyWith(height: 1.2)),
                Text(dir, style: t.small.copyWith(height: 1.2)),
                Text(
                  name,
                  style: t.body.copyWith(fontSize: 12.5 * t.uiScale, fontWeight: FontWeight.w600, height: 1.2),
                ),
                const SizedBox(width: 10),
                Text('+${file.added}', style: t.caption.copyWith(color: t.ok, height: 1.2)),
                const SizedBox(width: 5),
                Text('−${file.removed}', style: t.caption.copyWith(color: t.bad, height: 1.2)),
              ],
            ),
          ),
        );
      case _Kind.hunk:
        return Container(
          color: t.accentText.withValues(alpha: .07),
          padding: EdgeInsets.only(left: (widget.split ? look.numberW : look.numberW * 2) + 8),
          alignment: Alignment.centerLeft,
          child: Text(files[row.f].hunks[row.h].header, maxLines: 1, softWrap: false, style: look.code.copyWith(color: t.t2)),
        );
      case _Kind.note:
        final file = files[row.f];
        final note = file.binary
            ? 'Binary or large file not shown'
            : switch (file.status) {
                git.FileStatus.renamed => 'Renamed without changes',
                git.FileStatus.untracked || git.FileStatus.added => 'Empty file',
                _ => 'Only the file mode changed',
              };
        return Container(
          padding: EdgeInsets.only(left: (widget.split ? look.numberW : look.numberW * 2) + 8),
          alignment: Alignment.centerLeft,
          child: Text(note, style: t.small.copyWith(height: 1.2)),
        );
      case _Kind.line:
        final line = files[row.f].hunks[row.h].lines[row.l];
        final tint = _tint(line, t);
        final gutter = Row(mainAxisSize: MainAxisSize.min, children: [_number(look, line.old, tint), _number(look, line.new_, tint), _sign(look, line, tint)]);
        return ColoredBox(
          color: tint?.withValues(alpha: .11) ?? const Color(0x00000000),
          child: Row(
            children: [
              widget.selectable ? SelectionContainer.disabled(child: gutter) : gutter,
              Expanded(child: _code(look, line, row.f, row.h, row.l)),
            ],
          ),
        );
      case _Kind.pair:
        final lines = files[row.f].hunks[row.h].lines;
        Widget side(int l, bool isNew) {
          if (l < 0) return Expanded(child: ColoredBox(color: t.f1));
          final line = lines[l];
          final tint = _tint(line, t);
          final gutter = Row(mainAxisSize: MainAxisSize.min, children: [_number(look, isNew ? line.new_ : line.old, tint), _sign(look, line, tint)]);
          final Widget drawn = Row(
            children: [
              widget.selectable ? SelectionContainer.disabled(child: gutter) : gutter,
              Expanded(child: _code(look, line, row.f, row.h, l)),
            ],
          );
          return Expanded(
            child: ColoredBox(
              color: tint?.withValues(alpha: .11) ?? const Color(0x00000000),
              // Text is picked from one side at a time, so a copy has only
              // old lines or only new ones.
              child: widget.selectable && isNew != _newSide ? SelectionContainer.disabled(child: drawn) : drawn,
            ),
          );
        }
        return Row(
          children: [
            side(row.l, false),
            Container(width: 1, color: t.line),
            side(row.r, true),
          ],
        );
    }
  }

  Color? _tint(git.DiffLine line, Tokens t) => switch (line.kind) {
    git.LineKind.added => t.ok,
    git.LineKind.removed => t.bad,
    _ => null,
  };

  Widget _number(_Look look, int? n, Color? tint) => Container(
    width: look.numberW,
    color: tint?.withValues(alpha: .08),
    padding: const EdgeInsets.only(right: 8),
    alignment: Alignment.centerRight,
    child: Text(n?.toString() ?? '', style: look.code.copyWith(color: look.t.t3)),
  );

  Widget _sign(_Look look, git.DiffLine line, Color? tint) => SizedBox(
    width: look.signW,
    child: Padding(
      padding: const EdgeInsets.only(left: 5),
      child: Text(switch (line.kind) {
        git.LineKind.added => '+',
        git.LineKind.removed => '−',
        git.LineKind.context => ' ',
        git.LineKind.note => '',
      }, style: look.code.copyWith(color: tint ?? look.t.t3)),
    ),
  );

  /// A line's code, in its colors, with the words that changed marked.
  Widget _code(_Look look, git.DiffLine line, int f, int h, int l) {
    final t = look.t;
    final note = line.kind == git.LineKind.note;
    final spans = note ? null : _spans(f, h, l, look.theme);
    final marks = note ? null : _marks[f]?.elementAtOrNull(h)?.elementAtOrNull(l);
    final mark = switch (line.kind) {
      git.LineKind.added => t.ok.withValues(alpha: .3),
      git.LineKind.removed => t.bad.withValues(alpha: .3),
      _ => null,
    };
    final span = _lineSpan(_tabs(line.text), spans, marks, mark);
    final style = look.code.copyWith(color: note ? t.t2 : t.tx);
    if (!widget.selectable) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text.rich(span, maxLines: 1, softWrap: false, style: style),
      );
    }
    // Each line starts with a line break, kept one line up out of sight, so
    // lines copied together come out one under the other.
    final lineH = (look.code.fontSize ?? 12) * (look.code.height ?? 1.2);
    return ClipRect(
      child: OverflowBox(
        maxHeight: double.infinity,
        alignment: Alignment.bottomLeft,
        child: Padding(
          padding: EdgeInsets.only(bottom: math.max(0, (look.rowH - lineH) / 2)),
          child: Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: '\n'),
                span,
              ],
            ),
            softWrap: false,
            style: style,
          ),
        ),
      ),
    );
  }
}

/// What every row of one drawing of the list shares.
class _Look {
  const _Look({required this.t, required this.code, required this.theme, required this.numberW, required this.signW, required this.rowH});
  final Tokens t;
  final TextStyle code;
  final Map<String, TextStyle> theme;
  final double numberW, signW, rowH;
}
