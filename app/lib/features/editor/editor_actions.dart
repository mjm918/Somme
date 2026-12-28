import 'dart:io' show Platform;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:re_editor/re_editor.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../shell/app_shell.dart' show confirm;
import '../../src/rust/api/big.dart' as bg;
import '../../src/rust/api/editor.dart' as ed;
import '../../src/rust/api/lsp.dart' as ls;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import 'big_model.dart';
import 'editor_model.dart';
import 'languages.dart';

BuildContext? get _context => navKey.currentContext;

String _nameOf(String path) {
  final cut = path.lastIndexOf(RegExp(r'[/\\]'));
  return cut < 0 ? path : path.substring(cut + 1);
}

/// Asks for a secret, like a password. Null when the user stops.
Future<String?> askSecret(BuildContext context, {required String title, required String text, required String hint}) {
  final input = TextEditingController();
  return showSheet<String>(
    context,
    width: 360,
    builder: (context) {
      final t = context.tk;
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: t.title),
            const SizedBox(height: 5),
            Text(text, style: t.small.copyWith(height: 1.45)),
            const SizedBox(height: 12),
            WField(controller: input, hint: hint, obscure: true, autofocus: true, onSubmitted: (value) => Navigator.of(context).pop(value)),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                WButton(label: 'Cancel', height: 28, onTap: () => Navigator.of(context).pop()),
                const SizedBox(width: 8),
                WButton(label: 'Continue', height: 28, primary: true, onTap: () => Navigator.of(context).pop(input.text)),
              ],
            ),
          ],
        ),
      );
    },
  ).whenComplete(input.dispose);
}

/// Runs `work` as root with sudo. Asks for the user's sudo password when
/// sudo wants one, and again when it was wrong. Null when the user stops.
Future<T?> _asRoot<T extends Object>(Future<T> Function(String? password) work) async {
  String? password;
  while (true) {
    try {
      return await work(password);
    } on Object catch (e) {
      final kind = refusalKind(e);
      if (kind != 'password' && kind != 'password-wrong') rethrow;
      final context = _context;
      if (context == null) return null;
      final typed = await askSecret(
        context,
        title: 'Password for sudo',
        text: kind == 'password-wrong' ? 'That password did not work. Try again.' : "sudo on the server asks for your account's password.",
        hint: 'Password',
      );
      if (typed == null) return null;
      password = typed.isEmpty ? null : typed;
    }
  }
}

void _cant(String what, String name, Object error) {
  if (refusalKind(error) == 'cancelled') return;
  core.notes.show("Can't $what $name. ${sayError(error)}", bad: true);
}

/// Opens a file in `group`: the editor shows it when it is open already.
/// Images, PDFs and the like open in the system's app instead. `line`,
/// counted from 1, is where to put the cursor. True when the editor shows
/// the file. `quiet` is for files nobody asked for just now: one that
/// can't be read is left out without a word.
/// `inside` opens it here whatever it is: never in the system's app, which
/// may be Somme and send it back.
Future<bool> openInEditor(
  EditorGroup group, {
  required String path,
  required int disk,
  String? place,
  int? line,
  bool quiet = false,
  bool inside = false,
}) async {
  final name = _nameOf(path);
  if (!inside && ed.editorOpensOutside(path: path)) {
    if (quiet) return false;
    try {
      final local = await ed.editorLocalCopy(disk: disk, path: path);
      await launchUrl(Uri.file(local, windows: Platform.isWindows));
    } on Object catch (e) {
      _cant('open', name, e);
    }
    return false;
  }
  final open = group.find(path, disk);
  if (open != null) {
    group.show(open);
    if (line != null) open.goToLine(line);
    return true;
  }
  ed.FileDoc doc;
  var asRoot = false;
  final scratch = disk == 0 && ed.editorIsScratch(path: path);
  final kind = textKind(scratch ? null : detectLanguage(path));
  try {
    doc = await ed.editorRead(disk: disk, path: path, kind: kind, sudo: false);
  } on Object catch (e) {
    if (quiet) return false;
    if (refusalKind(e) != 'denied') {
      _cant('open', name, e);
      return false;
    }
    final context = _context;
    if (context == null) return false;
    final yes = await confirm(
      context,
      title: 'Open $name with sudo?',
      text: "Your account can't read this file. Somme can open it as root with sudo, and save your changes the same way.",
      action: 'Open with sudo',
      danger: false,
    );
    if (!yes) return false;
    try {
      final read = await _asRoot((password) => ed.editorRead(disk: disk, path: path, kind: kind, sudo: true, password: password));
      if (read == null) return false;
      doc = read;
      asRoot = true;
    } on Object catch (e) {
      _cant('open', name, e);
      return false;
    }
  }
  // It may have been opened while this one was read.
  final late = group.find(path, disk);
  if (late != null) {
    group.show(late);
    return true;
  }
  final file = EditorFile(path: path, disk: disk, place: place, text: doc.text, big: doc.big, asRoot: asRoot, scratch: scratch);
  group.add(file);
  if (line != null) file.goToLine(line);
  return true;
}

/// A new empty file, saved nowhere yet.
Future<EditorFile?> newScratch(EditorGroup group) async {
  try {
    final path = await ed.editorScratchNew();
    final file = EditorFile(path: path, disk: 0, place: null, text: '', asRoot: false, scratch: true);
    group.add(file);
    return file;
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
    return null;
  }
}

/// Saves a file. One that is saved nowhere yet asks where first. True when
/// it was saved.
Future<bool> saveFile(EditorFile file) async {
  if (file.saving) return false;
  if (file.scratch) return _saveScratch(file);
  final big = file.bigDoc?.id;
  final lines = file.code.codeLines;
  final edited = big == null ? file.code.text : '';
  final name = file.name;
  late final String text;
  // A big file's text is written by the core, which has it.
  Future<void> write({required bool sudo, String? password}) => big == null
      ? ed.editorWrite(disk: file.disk, path: file.path, text: text, sudo: sudo, password: password)
      : bg.bigSave(id: big, disk: file.disk, path: file.path, sudo: sudo, password: password);
  void saved() {
    big == null ? file.markSaved(lines, written: text) : file.markBigSaved();
    // Some language servers only look at the code when it is saved.
    file.help?.saved();
  }

  file.saving = true;
  try {
    // Lines nobody touched keep the endings they had.
    text = big == null ? await file.withEndings(edited) : '';
    if (!file.asRoot) {
      try {
        await write(sudo: false);
        saved();
        return true;
      } on Object catch (e) {
        if (refusalKind(e) != 'denied') rethrow;
        final context = _context;
        if (context == null) return false;
        final yes = await confirm(
          context,
          title: 'Save $name with sudo?',
          text: "Your account can't change this file. Somme can save it as root with sudo. It keeps its owner and permissions.",
          action: 'Save with sudo',
          danger: false,
        );
        if (!yes) return false;
      }
    }
    final done = await _asRoot((password) async {
      await write(sudo: true, password: password);
      return true;
    });
    if (done != true) return false;
    file.asRoot = true;
    saved();
    return true;
  } on Object catch (e) {
    _cant('save', name, e);
    return false;
  } finally {
    file.saving = false;
  }
}

/// Asks where to save a file that is saved nowhere yet, then saves it
/// there, where it lives from now on.
Future<bool> _saveScratch(EditorFile file) async {
  final FileSaveLocation? picked;
  try {
    picked = await getSaveLocation(suggestedName: file.name);
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
    return false;
  }
  if (picked == null) return false;
  return moveScratch(file, picked.path);
}

/// Saves a not-saved-anywhere file at `path` on this computer.
Future<bool> moveScratch(EditorFile file, String path) async {
  final big = file.bigDoc?.id;
  final lines = file.code.codeLines;
  try {
    if (big == null) {
      await ed.editorWrite(disk: 0, path: path, text: file.code.text, sudo: false);
    } else {
      await bg.bigSave(id: big, disk: 0, path: path, sudo: false);
    }
  } on Object catch (e) {
    _cant('save', file.name, e);
    return false;
  }
  final old = file.path;
  file.path = path;
  file.scratch = false;
  // The new name may say what language it is. Big files stay plain.
  file.lang = file.big ? null : detectLanguage(path);
  big == null ? file.markSaved(lines) : file.markBigSaved();
  file.renamed();
  // A file with a place may get code help.
  file.startHelp();
  await ed.editorScratchDrop(path: old);
  return true;
}

/// Closes files, asking once when some have changes not saved yet. True
/// when they were closed.
Future<bool> closeFiles(EditorGroup group, List<EditorFile> files) async {
  final changed = [
    for (final file in files)
      // An empty file that is saved nowhere has nothing to lose.
      if (file.dirty || (file.scratch && !file.isEmpty)) file,
  ];
  if (changed.isNotEmpty) {
    final context = _context;
    if (context == null) return false;
    final one = changed.length == 1;
    final yes = await confirm(
      context,
      title: one ? 'Close ${changed.single.name} without saving?' : 'Close ${changed.length} files without saving?',
      text: 'Your changes will be lost.',
      action: 'Close Without Saving',
    );
    if (!yes) return false;
  }
  for (final file in files.toList()) {
    group.remove(file);
  }
  return true;
}

/// The text tools, in the order the palette lists them, with their names.
const textTools = [
  (ed.TextTool.formatJson, 'Format JSON'),
  (ed.TextTool.minifyJson, 'Minify JSON'),
  (ed.TextTool.base64Encode, 'Base64 Encode'),
  (ed.TextTool.base64Decode, 'Base64 Decode'),
  (ed.TextTool.urlEncode, 'URL Encode'),
  (ed.TextTool.urlDecode, 'URL Decode'),
];

/// What the menu of a right click in a file's text offers. `at` is the
/// place in the text that was clicked.
List<MenuEntry> textMenu(EditorFile file, {(int, int)? at}) {
  final big = file.bigDoc;
  final code = file.code;
  final selected = big == null ? !code.selection.isCollapsed : big.state.selected;
  return [
    if (big == null) ...[
      MenuEntry(
        'Go to Definition',
        hint: 'F12',
        onTap: file.help?.doc == null ? null : () => goToDefinition(file, at: at),
      ),
      MenuEntry.divider,
    ],
    MenuEntry('Cut', hint: os.appShortcutLabel('X'), onTap: !selected ? null : (big == null ? code.cut : big.cut)),
    MenuEntry('Copy', hint: os.appShortcutLabel('C'), onTap: !selected ? null : (big == null ? code.copy : big.copy)),
    MenuEntry('Paste', hint: os.appShortcutLabel('V'), onTap: () => pasteInto(file)),
    MenuEntry.divider,
    MenuEntry('Select All', hint: os.appShortcutLabel('A'), onTap: big == null ? code.selectAll : big.selectAll),
    MenuEntry.divider,
    MenuEntry(formatLabel, onTap: () => formatDocument(file)),
    for (final (tool, label) in textTools) MenuEntry(label, onTap: () => runTool(file, tool, label)),
  ];
}

/// Goes to where the name at a place is defined: at the cursor, when no
/// place is given. Another file opens beside this one.
Future<void> goToDefinition(EditorFile file, {(int, int)? at}) async {
  await file.help?.goToDefinition(
    line: at?.$1,
    character: at?.$2,
    open: (path, line, character) async {
      final group = core.work.editors.where((group) => group.files.contains(file)).firstOrNull;
      if (group == null) return;
      if (await openInEditor(group, path: path, disk: 0, inside: true)) group.find(path, 0)?.goToPlace(line, character);
    },
  );
}

const formatLabel = 'Format Document';

/// Tidies the whole file. JSON and plain text are tidied here; code goes
/// to its language server.
Future<void> formatDocument(EditorFile file) async {
  final lang = file.lang;
  final help = file.help;
  final found = help?.help;
  Future<void> asJson() => runTool(file, ed.TextTool.formatJson, formatLabel, whole: true);
  void cant(String why) => core.notes.show("$formatLabel didn't work. ${why.trim()}", bad: true);
  if (file.big || lang?.id == 'json') return asJson();
  final byServer = '${lang?.label ?? 'These'} files are formatted by their language server.';
  switch (found) {
    case null:
      // No help for it here: a file on a server, or one saved nowhere.
      if (help == null) return lang == null ? asJson() : cant('$byServer Code help only works for files on this computer.');
      return cant('$byServer It is still being looked for. Try again.');
    case ls.LspHelp_Nothing(:final reason):
      // No server is made for plain text.
      return reason.isEmpty && lang == null ? asJson() : cant('$byServer $reason');
    case ls.LspHelp_Installable(:final reason):
      return cant('$byServer $reason');
    case ls.LspHelp_Untrusted():
      return cant('$byServer Turn on code help for this folder first.');
    case ls.LspHelp_Server():
  }
  final code = file.code;
  final before = code.codeLines;
  final String? made;
  try {
    made = await help!.tidy();
  } on Object catch (e) {
    return cant('The language server could not format it: ${sayError(e)}');
  }
  if (made == null) return;
  if (!identical(code.codeLines, before)) return cant('The file changed while it ran. Try again.');
  // The cursor stays where it was.
  _replace(code, made, whole: true);
}

/// Runs a text tool on the picked text, or on the whole file when nothing
/// is picked. One undo step takes it back.
Future<void> runTool(EditorFile file, ed.TextTool tool, String label, {bool whole = false}) async {
  if (file.bigDoc case final doc?) {
    if (whole) doc.deselect();
    try {
      await bg.bigTool(id: doc.id, tool: tool);
    } on Object catch (e) {
      core.notes.show("$label didn't work. ${sayError(e)}", bad: true);
      return;
    }
    return doc.refresh(reveal: Reveal.cursor);
  }
  whole = whole || file.code.selection.isCollapsed;
  final made = await _workOut(file, label, whole: whole, tool: tool);
  if (made != null) _replace(file.code, made, whole: whole);
}

/// Pastes into a file. A long text may be too much for the code editor: the
/// file then goes on in the one for big files.
Future<void> pasteInto(EditorFile file) async {
  if (file.bigDoc case final doc?) return doc.paste();
  final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  if (text == null || text.isEmpty || file.big) return;
  final put = text.length < 10000 ? text : await _workOut(file, 'Paste', paste: text);
  if (put != null) file.code.replaceSelection(put);
}

/// Has the core work out a change to the picked text, or to the whole file,
/// away from the screen. Gives what to put there. Null when there is nothing
/// to put: it changes nothing, it didn't work, or it made the file too much
/// for the code editor, and the one for big files shows it already.
Future<String?> _workOut(EditorFile file, String label, {bool whole = false, ed.TextTool? tool, String paste = ''}) async {
  void cant(String why) => core.notes.show("$label didn't work. $why", bad: true);
  final code = file.code;
  final before = code.codeLines, picked = code.selection;
  ed.EditSpot spot(CodeLinePosition at) => ed.EditSpot(line: code.index2lineIndex(at.index), at: at.offset);
  final from = whole ? null : spot(picked.start), to = whole ? null : spot(picked.end), cursor = spot(picked.extent);
  final ed.CodeChanged made;
  try {
    made = await ed.editorChange(
      change: ed.CodeChange(
        text: await file.withEndings(code.text),
        from: from,
        to: to,
        cursor: cursor,
        tool: tool,
        paste: paste,
        kind: textKind(file.lang),
        dirty: file.dirty,
      ),
    );
  } on Object catch (e) {
    cant(sayError(e));
    return null;
  }
  if (file.gone || file.big || !identical(code.codeLines, before)) {
    if (made.big case final id?) bg.bigClose(id: id);
    if (!file.gone) cant('The file changed while it ran. Try again.');
    return null;
  }
  if (made.big case final id?) file.goBig(id);
  return made.text;
}

/// Puts `made` in place of the picked text, or of the whole file, as one
/// change to undo. New text in a selection stays selected; a whole new file
/// keeps the cursor's place.
void _replace(CodeLineEditingController code, String made, {required bool whole}) {
  code.runRevocableOp(() {
    if (whole) {
      final line = code.index2lineIndex(code.selection.extentIndex), offset = code.selection.extentOffset;
      code.selectAll();
      code.replaceSelection(made);
      final at = code.lineIndex2Index(line.clamp(0, code.lineCount - 1));
      code.selection = CodeLineSelection.collapsed(index: at.index, offset: offset.clamp(0, code.codeLines[at.index].text.length));
      return;
    }
    final start = code.selection.start;
    code.replaceSelection(made);
    final end = code.selection.end;
    code.selection = CodeLineSelection(baseIndex: start.index, baseOffset: start.offset, extentIndex: end.index, extentOffset: end.offset);
  });
}

/// Moves the lines the cursor or the selection is on one step of indent
/// right, as whole lines. The cursor moves with its text.
void indentLines(EditorFile file) => _shiftLines(file, out: false);

/// Moves the lines one step of indent left, as far as they have room.
void outdentLines(EditorFile file) => _shiftLines(file, out: true);

void _shiftLines(EditorFile file, {required bool out}) {
  final code = file.code;
  final selection = code.selection;
  final indent = code.options.indent;
  final lines = CodeLines.from(code.codeLines);
  // How far each line's text moved: more for indent, less for outdent.
  final moved = <int, int>{};
  String shift(String text) {
    if (!out) return indent + text;
    var cut = 0;
    while (cut < indent.length && cut < text.length && text[cut] == ' ') {
      cut++;
    }
    if (cut == 0 && text.startsWith('\t')) cut = 1;
    return text.substring(cut);
  }

  // A folded block moves with the line that holds it.
  CodeLine shiftAll(CodeLine line) =>
      line.copyWith(text: shift(line.text), chunks: line.chunks.isEmpty ? null : [for (final chunk in line.chunks) shiftAll(chunk)]);

  for (var i = selection.startIndex; i <= selection.endIndex; i++) {
    // A selection that ends at the very start of a line leaves that line be.
    if (i == selection.endIndex && i != selection.startIndex && selection.endOffset == 0) continue;
    final before = lines[i];
    final after = shiftAll(before);
    final by = after.text.length - before.text.length;
    if (by == 0) continue;
    lines[i] = after;
    moved[i] = by;
  }
  if (moved.isEmpty) return;
  int place(int index, int offset) => (offset + (moved[index] ?? 0)).clamp(0, lines[index].text.length);
  code.runRevocableOp(() {
    code.value = code.value.copyWith(
      codeLines: lines,
      selection: CodeLineSelection(
        baseIndex: selection.baseIndex,
        baseOffset: place(selection.baseIndex, selection.baseOffset),
        extentIndex: selection.extentIndex,
        extentOffset: place(selection.extentIndex, selection.extentOffset),
      ),
    );
  });
}

/// Whether a key, with the main shortcut key held, opens find and replace:
/// ⌘⇧F on the Mac, Ctrl+H elsewhere.
bool replaceKey(LogicalKeyboardKey key, {required bool shift}) => os.isMac ? shift && key == LogicalKeyboardKey.keyF : !shift && key == LogicalKeyboardKey.keyH;

/// Writes every file saved nowhere yet that has text not written down, so
/// what was typed just before quitting is still there next time.
Future<void> keepAllScratch() async {
  await Future.wait([
    for (final group in core.work.editors)
      for (final file in group.files)
        if (file.scratch) file.keepIfUnkept(),
  ]);
}
