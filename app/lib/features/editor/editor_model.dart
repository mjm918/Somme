import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:re_editor/re_editor.dart';

import '../../core/core.dart';
import '../../src/rust/api/app.dart' as api;
import '../../src/rust/api/big.dart' as bg;
import '../../src/rust/api/editor.dart' as ed;
import 'big_model.dart';
import 'code_find.dart';
import 'code_help.dart';
import 'languages.dart';

/// How a Markdown file shows.
enum MdView {
  /// Its Markdown only.
  source,

  /// Its Markdown and the preview, side by side.
  split,

  /// The preview, which is also edited in place.
  preview,
}

/// What the core calls a text in `lang`, to know how much of it is too much
/// for the code editor.
ed.TextKind textKind(Lang? lang) => switch (lang?.id) {
  null || 'json' => ed.TextKind.plain,
  'markdown' => ed.TextKind.markdown,
  _ => ed.TextKind.code,
};

/// One file open in an editor: where it is, its text, and whether the text
/// has changes not saved yet.
class EditorFile extends ChangeNotifier {
  EditorFile({required this.path, required this.disk, required this.place, required String text, required this.asRoot, required this.scratch, int? big}) {
    // The editor ends every line the same way. A file that mixes endings
    // keeps its text as read, so the lines nobody touched keep their own.
    final cr = text.contains('\r');
    final lineBreak = text.contains('\r\n') ? TextLineBreak.crlf : (cr ? TextLineBreak.cr : TextLineBreak.lf);
    if (cr && big == null && ed.editorMixedEndings(text: text)) _asRead = text;
    code = CodeLineEditingController.fromText(text, CodeLineOptions(lineBreak: lineBreak, indentSize: _indentOf(text)));
    find = CodeFind(code);
    _saved = code.codeLines;
    _seen = _saved;
    lang = big != null || scratch ? null : detectLanguage(path);
    if (isMarkdown) _view = lastMdView;
    code.addListener(_changed);
    if (big != null) _takeBig(big);
    _blameOn = core.settings.flag('lineBlame');
    core.settings.addListener(_settingsChanged);
    blameSoon(Duration.zero);
    startHelp();
  }

  static int _next = 1;

  /// Names the file for as long as it is open, even if it moves.
  final int id = _next++;

  String path;

  /// Where the file is: 0 for this computer, else the number the core
  /// knows a server by.
  final int disk;

  /// The server's name. Null on this computer.
  final String? place;

  /// Too big or too long for the code editor: the text stays in the core.
  bool get big => bigDoc != null;

  /// The text of a big file, and where its cursor is.
  BigDoc? bigDoc;
  int _bigChanges = 0;

  void _takeBig(int id) {
    final doc = bigDoc = BigDoc(id, focus: focus);
    _bigChanges = doc.state.changes;
    doc.addListener(_bigChanged);
  }

  /// Goes on in the editor for big files, after a change that made the file
  /// too much for the code editor. `id` is its text, changed, in the core.
  void goBig(int id) {
    if (big) return;
    find.close();
    _takeBig(id);
    lang = null;
    // The big editor has the text now. There is no code help for it.
    code
      ..text = ''
      ..clearHistory();
    _saved = _seen = code.codeLines;
    _asRead = null;
    final had = help;
    help = null;
    // Its widgets are still on screen for this frame.
    if (had != null) WidgetsBinding.instance.addPostFrameCallback((_) => had.dispose());
    blameSoon(Duration.zero);
    _edited();
    _setDirty(bigDoc!.state.dirty);
    _tell();
  }

  /// Read with sudo, so it is saved the same way.
  bool asRoot;

  /// Not saved anywhere yet: it lives in the app's own folder.
  bool scratch;

  Lang? lang;

  late final CodeLineEditingController code;
  late final CodeFind find;
  final scroll = CodeScrollController();
  final focus = FocusNode(debugLabel: 'editor');

  /// The keyboard's place in a Markdown file's preview.
  final previewFocus = FocusNode(debugLabel: 'markdown preview');

  // ---- markdown

  /// How the last Markdown file was shown, for the next one.
  static MdView lastMdView = MdView.preview;

  MdView _view = MdView.source;

  bool get isMarkdown => lang?.id == 'markdown';

  /// How the file shows. Only a Markdown file has more than its source.
  MdView get view => isMarkdown ? _view : MdView.source;
  set view(MdView to) {
    if (!isMarkdown || _view == to) return;
    _view = to;
    lastMdView = to;
    _tell();
    shownFocus.requestFocus();
  }

  /// What takes the keyboard for this file: the preview, when only it shows.
  FocusNode get shownFocus => view == MdView.preview ? previewFocus : focus;

  /// The keyboard is in the file: in its code or in its preview.
  bool get hasKeys => focus.hasFocus || previewFocus.hasFocus;

  late CodeLines _saved;
  late CodeLines _seen;

  /// The text as it was read or last saved, for a file whose lines end in
  /// more than one way. Null for the rest.
  String? _asRead;

  /// The text to write for `edited`, the editor's text now: with the line
  /// endings the file had, where it mixes them.
  Future<String> withEndings(String edited) async {
    final original = _asRead;
    if (original == null) return edited;
    try {
      return await ed.editorKeepEndings(original: original, edited: edited);
    } on Object {
      return edited;
    }
  }

  /// Changes to a file saved nowhere, and how many of them are written down.
  int _edits = 0, _keptAt = 0;

  bool _dirty = false;
  bool _saving = false;
  bool _gone = false;
  bool _telling = false;
  Timer? _keep;

  /// Rings when what a file's tab shows may have changed: its name, or
  /// whether it has changes. The file itself rings far more often, with
  /// every move of the cursor.
  final marks = ValueNotifier<int>(0);

  /// It was closed.
  bool get gone => _gone;

  bool get dirty => _dirty;

  bool get saving => _saving;
  set saving(bool on) {
    if (_saving == on) return;
    _saving = on;
    _tell();
  }

  /// Something beside the text changed that the file's screen shows.
  void ring() => _tell();

  /// A new name, or a change of what the file is, to show.
  void renamed() {
    marks.value++;
    _tell();
  }

  /// Tells the listeners. The editor also changes its text and cursor
  /// while it is being built, when no widget may be told to build again:
  /// then they are told right after.
  void _tell() {
    if (_gone) return;
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) return notifyListeners();
    if (_telling) return;
    _telling = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _telling = false;
      if (!_gone) notifyListeners();
    });
  }

  void _setDirty(bool dirty) {
    if (_dirty == dirty) return;
    _dirty = dirty;
    // A value changed in a build is told after it, like the rest.
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) {
      marks.value++;
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_gone) marks.value++;
      });
    }
  }

  String get name {
    final cut = path.lastIndexOf(RegExp(r'[/\\]'));
    return cut < 0 ? path : path.substring(cut + 1);
  }

  /// Where the cursor is, counted from 1. Folded lines count too.
  int get line => bigDoc == null ? code.codeLines.index2lineIndex(code.selection.extentIndex) + 1 : bigDoc!.state.cursorLine + 1;
  int get column => bigDoc == null ? code.selection.extentOffset + 1 : bigDoc!.state.cursorChar + 1;

  /// No text at all.
  bool get isEmpty => bigDoc == null ? code.isEmpty : bigDoc!.state.bytes == 0;

  // ---- who changed each line

  /// Typing pauses this long before git is asked again.
  static const _blamePause = Duration(milliseconds: 800);

  /// Who last changed each line, when git knows and the setting is on.
  ed.Blame? blame;
  bool _blameOn = false;
  Timer? _blameTimer;
  int _blameRun = 0;

  /// Git can only tell about a file on this computer that has a place.
  bool get canBlame => disk == 0 && !scratch && !big;

  /// The change behind the cursor's line.
  ed.BlameChange? get lineChange {
    final found = blame;
    if (found == null) return null;
    final at = line - 1;
    if (at < 0 || at >= found.lines.length) return null;
    final change = found.lines[at];
    return change < 0 || change >= found.changes.length ? null : found.changes[change];
  }

  /// Asks git who changed each line, after `delay`.
  void blameSoon([Duration delay = _blamePause]) {
    _blameTimer?.cancel();
    _blameTimer = null;
    if (!canBlame || !_blameOn) {
      _blameRun++;
      if (blame != null) {
        blame = null;
        _tell();
      }
      return;
    }
    _blameTimer = Timer(delay, _readBlame);
  }

  Future<void> _readBlame() async {
    final run = ++_blameRun;
    ed.Blame? found;
    try {
      found = await ed.editorBlame(path: path, text: code.text);
    } on Object {
      found = null;
    }
    if (_gone || run != _blameRun) return;
    blame = found;
    _tell();
  }

  void _settingsChanged() {
    final on = core.settings.flag('lineBlame');
    if (on == _blameOn) return;
    _blameOn = on;
    blameSoon(Duration.zero);
  }

  // ---- code help

  /// Help from a language server: for a file on this computer that has a
  /// place and fits the code editor. It tells its own listeners.
  CodeHelp? help;

  /// Looks for what helps with the file, by the name it has now.
  void startHelp() {
    if (disk != 0 || big || scratch) return;
    if (help case final had?) return had.moved();
    help = CodeHelp(this);
    _tell();
  }

  // ---- jq

  /// The jq filter of a JSON file, made when first asked for.
  JqRun? _jq;
  JqRun get jq => _jq ??= JqRun(this);

  /// JSON, or a JSON value per line.
  bool get isJson => (big ? detectLanguage(path) : lang)?.id == 'json';

  /// The find bar is open.
  bool get finding => bigDoc == null ? find.value != null : bigDoc!.bar == BigBar.find;

  /// The find bar is open and set to jq.
  bool get jqShown => isJson && (_jq?.on ?? false) && finding;

  /// How many spaces one step of indent is, as the file itself does it.
  static int _indentOf(String text) {
    // The first lines tell, however long the file is.
    for (var seen = 0, start = 0; seen <= 400 && start < text.length; seen++) {
      var at = start;
      while (at < text.length && text.codeUnitAt(at) == 0x20) {
        at++;
      }
      final spaces = at - start;
      if (spaces == 2 || spaces == 4 || spaces == 8) return spaces;
      final end = text.indexOf('\n', at);
      if (end < 0) break;
      start = end + 1;
    }
    return 4;
  }

  /// The text changed: writes it down when it is saved nowhere, and asks
  /// jq again.
  void _edited() {
    if (scratch) {
      _edits++;
      _keep?.cancel();
      _keep = Timer(const Duration(milliseconds: 800), keepScratch);
    }
    _jq?.textChanged();
  }

  void _changed() {
    if (big) return;
    final now = code.codeLines;
    // The cursor moved, the text did not.
    if (identical(now, _seen)) return _tell();
    _seen = now;
    _setDirty(!now.equals(_saved));
    blameSoon();
    _edited();
    _tell();
  }

  /// A big file's text, cursor or bar changed.
  void _bigChanged() {
    final state = bigDoc!.state;
    _setDirty(state.dirty);
    if (state.changes != _bigChanges) {
      _bigChanges = state.changes;
      _edited();
    }
    _tell();
  }

  /// Writes a not-saved-anywhere file to the app's own folder, so its text
  /// is still there after a restart.
  Future<void> keepScratch() async {
    _keep?.cancel();
    _keep = null;
    if (!scratch) return;
    final at = _edits;
    try {
      if (bigDoc case final doc?) {
        await bg.bigSave(id: doc.id, disk: 0, path: path, sudo: false);
        doc.refresh();
      } else {
        await ed.editorWrite(disk: 0, path: path, text: code.text, sudo: false);
      }
      _keptAt = at;
    } on Object {
      // It is tried again with the next change, and at quit.
    }
  }

  /// Writes a not-saved-anywhere file now when it has text not written
  /// down yet, as when the app quits.
  Future<void> keepIfUnkept() async {
    if (scratch && !_gone && _keptAt != _edits) await keepScratch();
  }

  /// The text was saved as it is now. `written` is what went to the disk.
  void markSaved(CodeLines saved, {String? written}) {
    _saved = saved;
    if (_asRead != null && written != null) _asRead = written;
    _setDirty(!code.codeLines.equals(saved));
    blameSoon(Duration.zero);
    _tell();
  }

  /// A big file was saved as it is now.
  void markBigSaved() {
    bigDoc?.refresh();
    _tell();
  }

  /// Puts the cursor at a line, counted from 1, and shows it.
  void goToLine(int line) {
    if (bigDoc case final doc?) return doc.goToLine(line);
    final at = (line - 1).clamp(0, code.lineCount - 1);
    code.selection = CodeLineSelection.collapsed(index: at, offset: 0);
    code.makeCursorCenterIfInvisible();
  }

  /// Puts the cursor at a place in the text, both counted from 0, and
  /// shows it.
  void goToPlace(int line, int character) {
    if (bigDoc != null) return goToLine(line + 1);
    final lines = code.lineCount;
    if (lines == 0) return;
    final at = code.lineIndex2Index(line.clamp(0, lines - 1));
    final text = code.codeLines[at.index].text;
    // A place inside folded lines is where they are folded.
    final offset = at.chunkIndex >= 0 ? text.length : character.clamp(0, text.length);
    code.selection = CodeLineSelection.collapsed(index: at.index, offset: offset);
    code.makeCursorCenterIfInvisible();
    focus.requestFocus();
  }

  @override
  void dispose() {
    _gone = true;
    _keep?.cancel();
    _blameTimer?.cancel();
    core.settings.removeListener(_settingsChanged);
    _jq?.dispose();
    help?.dispose();
    marks.dispose();
    bigDoc?.dispose();
    code.removeListener(_changed);
    find.dispose();
    code.dispose();
    scroll.dispose();
    focus.dispose();
    previewFocus.dispose();
    super.dispose();
  }
}

/// A jq filter over a JSON file, and what it gave.
class JqRun extends ChangeNotifier {
  JqRun(this.file) {
    filter.addListener(_typed);
  }

  final EditorFile file;

  /// Typing pauses this long before a filter runs.
  static const _pause = Duration(milliseconds: 250);
  static int _next = 1;

  final filter = TextEditingController();
  final focus = FocusNode(debugLabel: 'jq filter');

  /// What the filter gave, to read and copy.
  final results = CodeLineEditingController();

  /// The find bar shows jq, not find.
  bool on = false;

  /// Every value in one array, as `jq --slurp`.
  bool slurp = false;
  bool running = false;
  ed.JqOutcome? outcome;

  /// Why the filter is not valid.
  String? invalid;

  String _last = '';
  Timer? _timer;
  int? _run;
  bool _gone = false;

  /// Something to show under the file.
  bool get hasResult => outcome != null || invalid != null;

  @override
  void notifyListeners() {
    super.notifyListeners();
    // The find bar and the room under the code follow this too.
    if (!_gone) file.ring();
  }

  void setOn(bool value) {
    if (on == value) return;
    on = value;
    if (!value) _stop();
    notifyListeners();
    if (value) run();
  }

  void toggleSlurp() {
    slurp = !slurp;
    notifyListeners();
    run();
  }

  void _typed() {
    if (filter.text == _last) return;
    _last = filter.text;
    _soon();
  }

  /// The file's text changed: what the filter gave is old.
  void textChanged() {
    if (on && file.finding && filter.text.trim().isNotEmpty) _soon();
  }

  void _soon() {
    _stop();
    _timer = Timer(_pause, run);
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    if (_run case final id?) ed.editorJqStop(run: id);
    _run = null;
    if (running) {
      running = false;
      notifyListeners();
    }
  }

  /// Runs the filter now, off the screen's thread, and shows what it gives.
  Future<void> run() async {
    _stop();
    final text = filter.text;
    if (text.trim().isEmpty) {
      outcome = null;
      invalid = null;
      notifyListeners();
      return;
    }
    final id = _next++;
    _run = id;
    running = true;
    notifyListeners();
    ed.JqOutcome? found;
    String? why;
    try {
      found = switch (file.bigDoc) {
        final BigDoc doc => await bg.bigJq(id: doc.id, run: id, filter: text, slurp: slurp),
        null => await ed.editorJq(run: id, filter: text, input: file.code.text, slurp: slurp),
      };
    } on Object catch (e) {
      why = e is api.ApiError ? e.message : '$e';
    }
    if (_gone || _run != id) return;
    _run = null;
    running = false;
    outcome = found;
    invalid = found == null ? why : null;
    if (found != null) results.text = found.text;
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    _stop();
    filter.dispose();
    focus.dispose();
    results.dispose();
    super.dispose();
  }
}

/// Why a file could not be read or saved, when it is one of the reasons the
/// app can do something about.
String? refusalKind(Object error) => error is api.ApiError ? error.kind : null;

/// The files open in one editor: beside a tab's terminals, or in a tab of
/// their own. One of them is in front.
class EditorGroup extends ChangeNotifier {
  final List<EditorFile> files = [];
  EditorFile? _active;

  EditorFile? get active => _active;
  bool get isEmpty => files.isEmpty;
  bool get hasChanges => files.any((file) => file.dirty);

  // A file's own changes are not passed on: its tab and its status line
  // listen to the file. This rings when files come, go or change places.

  /// The file at `path` on `disk`, when it is open here.
  EditorFile? find(String path, int disk) {
    for (final file in files) {
      if (file.path == path && file.disk == disk) return file;
    }
    return null;
  }

  void add(EditorFile file) {
    files.add(file);
    _active = file;
    notifyListeners();
  }

  void show(EditorFile file) {
    if (_active == file || !files.contains(file)) return;
    _active = file;
    notifyListeners();
  }

  /// Steps to the file after or before the one in front.
  void step(int by) {
    final at = _active == null ? -1 : files.indexOf(_active!);
    if (at < 0 || files.length < 2) return;
    show(files[(at + by) % files.length]);
  }

  /// Takes a file out, without asking. The one beside it comes in front.
  void remove(EditorFile file) {
    final at = files.indexOf(file);
    if (at < 0) return;
    files.removeAt(at);
    if (_active == file) _active = files.isEmpty ? null : files[at > 0 ? at - 1 : 0];
    notifyListeners();
    final disk = file.disk;
    // The file's widgets are still on screen for this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => file.dispose());
    if (file.scratch) unawaited(ed.editorScratchDrop(path: file.path));
    if (disk != 0 && !files.any((other) => other.disk == disk)) onDiskFree?.call(disk);
  }

  /// Called when the last file from a server is closed here.
  void Function(int disk)? onDiskFree;

  @override
  void dispose() {
    for (final file in files) {
      file.dispose();
    }
    files.clear();
    super.dispose();
  }
}
