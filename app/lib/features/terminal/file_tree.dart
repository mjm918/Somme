import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../editor/file_menu.dart' show revealLabel;
import '../../platform/platform_info.dart' as os;
import '../../shell/app_shell.dart' show confirm;
import '../../src/rust/api/auto_chat.dart' as ac;
import '../../src/rust/api/terminal.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/surfaces.dart';
import 'term_controller.dart';
import 'term_tab.dart';

const double _rowH = 24;

/// How far each level of folders is pushed in.
const double _indent = 12;

/// One line of the tree as shown.
class _Line {
  const _Line(this.path, this.name, this.depth, {required this.dir, this.open = false, this.fresh = false});
  final String path, name;
  final int depth;
  final bool dir, open;

  /// The box for a new file's name, not a file.
  final bool fresh;
}

/// A name being typed in the tree: a new one for [rename], or that of a
/// new file or folder made in [newIn].
class _Edit {
  const _Edit.rename(String path) : rename = path, newIn = null, folder = false;
  const _Edit.make(String dir, {required this.folder}) : rename = null, newIn = dir;
  final String? rename, newIn;
  final bool folder;
}

/// The files beside the terminals, as an editor's file tree shows them. It
/// shows the folder of the shell that has the keyboard, on this computer or
/// on the server, follows the shell when it changes folder, and keeps
/// itself up to date: it reads the open folders again every few seconds and
/// after each command.
class FileTree extends StatefulWidget {
  const FileTree({super.key, required this.tab, required this.front});
  final TermTab tab;

  /// The tab is the one in front. Behind another, the tree does not read.
  final bool front;

  @override
  State<FileTree> createState() => _FileTreeState();
}

class _FileTreeState extends State<FileTree> {
  TermTab get _tab => widget.tab;
  TermController get _term => _tab.pane;

  String? _root;

  /// Folders shown open.
  final _open = <String>{};

  /// What each folder holds. A folder that is being read for the first
  /// time is here with nothing yet.
  final _folders = <String, List<rs.TreeEntry>?>{};
  final _failed = <String>{};

  /// Folders being read now, so reads do not pile up.
  final _reading = <String>{};
  String? _selected;

  _Edit? _edit;
  final _name = TextEditingController();
  final _nameFocus = FocusNode(debugLabel: 'file name');
  final _focus = FocusNode(debugLabel: 'file tree');
  final _scroll = ScrollController();
  Timer? _poll;
  (int, rs.BlockPhase)? _lastBlock;

  bool get _local => _term.local;
  String get _sep => _local && os.isWindows ? r'\' : '/';

  @override
  void initState() {
    super.initState();
    _tab.addListener(_follow);
    _nameFocus.addListener(() {
      // A click elsewhere drops the name being typed.
      if (!_nameFocus.hasFocus && _edit != null) _stopEdit();
    });
    _follow();
    _poll = Timer.periodic(Duration(seconds: _local ? 2 : 3), (_) {
      if (widget.front && WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) _reloadShown();
    });
  }

  @override
  void didUpdateWidget(FileTree old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab) {
      old.tab.removeListener(_follow);
      widget.tab.addListener(_follow);
      _follow();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tab.removeListener(_follow);
    _name.dispose();
    _nameFocus.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ paths

  String _join(String dir, String name) => dir.endsWith(_sep) ? '$dir$name' : '$dir$_sep$name';

  String? _parent(String path) {
    final at = path.lastIndexOf(_sep);
    if (at < 0) return null;
    return at == 0 ? _sep : path.substring(0, at);
  }

  String _nameOf(String path) {
    final at = path.lastIndexOf(_sep);
    final name = at < 0 ? path : path.substring(at + 1);
    return name.isEmpty ? path : name;
  }

  bool _under(String path, String dir) => path == dir || path.startsWith(dir.endsWith(_sep) ? dir : '$dir$_sep');

  // ------------------------------------------------------------ reading

  /// The shell moved, or a command ended in it.
  void _follow() {
    if (!mounted) return;
    final cwd = _term.frame?.cwd;
    if (cwd != null && cwd.isNotEmpty && cwd != _root) {
      setState(() => _root = cwd);
      _read(_shown());
    }
    // A command may have made or removed files: look again at once.
    final last = _term.blocks.lastOrNull;
    final mark = last == null ? null : (last.id, last.phase);
    if (mark != _lastBlock) {
      _lastBlock = mark;
      if (last?.phase == rs.BlockPhase.done) _reloadShown();
    }
  }

  /// The folders shown: the top one and every open one under it.
  List<String> _shown() {
    final root = _root;
    if (root == null) return const [];
    return [
      root,
      for (final dir in _open)
        if (dir != root && _under(dir, root)) dir,
    ];
  }

  void _reloadShown() {
    if (_root != null) _read(_shown());
  }

  /// Reads folders, keeping what each showed until its new list comes.
  Future<void> _read(Iterable<String> dirs) async {
    final want = [
      for (final dir in dirs)
        if (_reading.add(dir)) dir,
    ];
    if (want.isEmpty) return;
    for (final dir in want) {
      _folders.putIfAbsent(dir, () => null);
    }
    List<rs.TreeFolder> got;
    try {
      got = await rs.termTreeRead(id: _term.id, dirs: want);
    } on Object {
      got = const [];
    }
    if (!mounted) return;
    _reading.removeAll(want);
    final read = {for (final folder in got) folder.dir: folder.entries};
    var changed = false;
    for (final dir in want) {
      final entries = read[dir];
      if (entries == null) {
        // A server that did not answer this once keeps what it showed.
        if (_folders[dir] == null && _failed.add(dir)) changed = true;
        continue;
      }
      if (_failed.remove(dir)) changed = true;
      final old = _folders[dir];
      if (old != null && _same(old, entries)) continue;
      _folders[dir] = entries;
      // Folders gone from it are no longer open.
      final kept = {
        for (final entry in entries)
          if (entry.dir) _join(dir, entry.name),
      };
      _open.removeWhere((open) => _parent(open) == dir && !kept.contains(open));
      changed = true;
    }
    if (changed) setState(() {});
  }

  static bool _same(List<rs.TreeEntry> a, List<rs.TreeEntry> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].name != b[i].name || a[i].dir != b[i].dir) return false;
    }
    return true;
  }

  void _toggle(String dir) {
    setState(() {
      if (!_open.remove(dir)) _open.add(dir);
    });
    if (_open.contains(dir)) _read([dir]);
  }

  /// Reads every shown folder again, from nothing.
  void _refresh() {
    setState(() {
      _folders.clear();
      _failed.clear();
    });
    _read(_shown());
  }

  void _collapse() => setState(_open.clear);

  void _close() {
    _tab.toggleTree();
  }

  List<_Line> _lines() {
    final out = <_Line>[];
    final edit = _edit;
    void add(String dir, int depth) {
      if (edit != null && edit.newIn == dir) out.add(_Line('$dir\u0000new', '', depth, dir: edit.folder, fresh: true));
      final entries = _folders[dir];
      if (entries == null) return;
      for (final entry in entries) {
        final path = _join(dir, entry.name);
        final open = entry.dir && _open.contains(path);
        out.add(_Line(path, entry.name, depth, dir: entry.dir, open: open));
        if (open) add(path, depth + 1);
      }
    }

    final root = _root;
    if (root != null) add(root, 0);
    return out;
  }

  bool _isDir(String path) {
    if (_folders.containsKey(path)) return true;
    final parent = _parent(path);
    final entries = parent == null ? null : _folders[parent];
    final name = _nameOf(path);
    return entries?.any((entry) => entry.dir && entry.name == name) ?? false;
  }

  // ------------------------------------------------------------ what the menu does

  void _startRename(String path) {
    final name = _nameOf(path);
    // The name without its ending is picked, ready to be typed over.
    final dot = name.lastIndexOf('.');
    _name.value = TextEditingValue(
      text: name,
      selection: TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : name.length),
    );
    setState(() {
      _selected = path;
      _edit = _Edit.rename(path);
    });
    _nameFocus.requestFocus();
  }

  void _startNew(String dir, {required bool folder}) {
    if (dir != _root && !_open.contains(dir)) _toggle(dir);
    _name.clear();
    setState(() => _edit = _Edit.make(dir, folder: folder));
    _nameFocus.requestFocus();
  }

  void _stopEdit() {
    if (_edit == null) return;
    setState(() => _edit = null);
  }

  Future<void> _finishEdit() async {
    final edit = _edit;
    if (edit == null) return;
    final name = _name.text.trim();
    setState(() => _edit = null);
    _focus.requestFocus();
    if (name.isEmpty) return;
    final id = _term.id;
    try {
      final from = edit.rename;
      if (from != null) {
        if (_nameOf(from) == name) return;
        final to = await rs.termTreeRename(id: id, from: from, name: name);
        if (!mounted) return;
        // Open folders inside it stay open under the new name.
        final moved = [
          for (final dir in _open)
            if (_under(dir, from)) dir,
        ];
        for (final old in moved) {
          _open.remove(old);
          _open.add('$to${old.substring(from.length)}');
        }
        setState(() => _selected = to);
        final parent = _parent(from);
        if (parent != null) _read([parent, ..._shown()]);
      } else {
        final dir = edit.newIn!;
        final made = await rs.termTreeCreate(id: id, dir: dir, name: name, folder: edit.folder);
        if (!mounted) return;
        setState(() => _selected = made);
        _read([dir]);
        if (!edit.folder) core.work.openFile(_term, made);
      }
    } on Object catch (e) {
      core.notes.show('${edit.rename != null ? "Can't rename it" : "Can't make it"}. ${sayError(e)}', bad: true);
    }
  }

  Future<void> _delete(String path) async {
    final name = _nameOf(path);
    final dir = _isDir(path);
    final bool yes;
    if (_local) {
      final bin = os.isMac ? 'Trash' : 'Recycle Bin';
      yes = await confirm(context, title: 'Move “$name” to the $bin?', text: 'You can bring it back from the $bin.', action: 'Move to $bin');
    } else {
      final what = dir ? 'this folder and everything in it' : 'this file';
      yes = await confirm(context, title: 'Delete “$name”?', text: "This deletes $what from the server. It can't be undone.", action: 'Delete');
    }
    if (!yes || !mounted) return;
    try {
      await rs.termTreeRemove(id: _term.id, path: path, dir: dir);
    } on Object catch (e) {
      core.notes.show("Can't delete it. ${sayError(e)}", bad: true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _open.removeWhere((open) => _under(open, path));
      if (_selected != null && _under(_selected!, path)) _selected = null;
    });
    final parent = _parent(path);
    if (parent != null) _read([parent]);
  }

  /// Shows it in Finder, or on a server, saves a copy in Downloads.
  Future<void> _reveal(String path) async {
    try {
      if (_local) {
        await rs.revealPath(path: path);
        return;
      }
      final saved = await rs.termTreeDownload(id: _term.id, path: path);
      core.notes.show('Saved to $saved');
      await rs.revealPath(path: saved);
    } on Object catch (e) {
      core.notes.show(_local ? sayError(e) : "Can't download it. ${sayError(e)}", bad: true);
    }
  }

  void _copy(String text, String said) {
    Clipboard.setData(ClipboardData(text: text));
    core.notes.show(said);
  }

  /// Goes to a folder in the terminal, when it is at its prompt.
  void _cd(String dir) {
    final term = _term;
    if (term.frame?.atPrompt != true) {
      core.notes.show('The terminal is busy. Try again at the prompt.');
      return;
    }
    term.run(rs.termLinkCd(id: term.id, path: dir));
    term.focusAsk.value++;
  }

  void _open1(_Line line) {
    setState(() => _selected = line.path);
    _focus.requestFocus();
    if (line.dir) {
      _toggle(line.path);
    } else {
      core.work.openFile(_term, line.path);
    }
  }

  /// Keeps a file to go with the next AI chat message.
  Future<void> _attach(String path, String name) async {
    try {
      await ac.autoChatAttach(term: _term.id, path: path);
      core.notes.show('Attached $name. It goes with your next AI chat.');
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _menu(Offset at, _Line line) {
    final root = _root;
    if (root == null) return;
    final path = line.path;
    final relative = path != root && _under(path, root) ? path.substring(root.endsWith(_sep) ? root.length : root.length + 1) : path;
    final revealAs = _local ? revealLabel : 'Download';
    // The shell's own folder is not renamed or deleted from here.
    final top = path == root;
    showPopMenu(
      context,
      at: at,
      width: 216,
      items: [
        if (line.dir) ...[
          MenuEntry('New File', icon: LucideIcons300.filePlus, onTap: () => _startNew(path, folder: false)),
          MenuEntry('New Folder', icon: LucideIcons300.folderPlus, onTap: () => _startNew(path, folder: true)),
          MenuEntry.divider,
          MenuEntry('cd to Folder', icon: LucideIcons300.squareTerminal, onTap: () => _cd(path)),
          MenuEntry('Open in New Tab', icon: LucideIcons300.plus, onTap: () => core.work.openAt(_term, path)),
        ] else ...[
          MenuEntry('Open in Pane', icon: LucideIcons300.panelRight, onTap: () => core.work.openFile(_term, path)),
          MenuEntry('Open in New Tab', icon: LucideIcons300.plus, onTap: () => core.work.openFileInTab(_term, path)),
        ],
        // A server's folder is not saved here as one file.
        if (_local || !line.dir) MenuEntry(revealAs, icon: _local ? LucideIcons300.folderSearch : LucideIcons300.download, onTap: () => _reveal(path)),
        if (!top) ...[
          MenuEntry.divider,
          MenuEntry('Rename', icon: LucideIcons300.pencil, hint: 'F2', onTap: () => _startRename(path)),
          MenuEntry('Delete', icon: LucideIcons300.trash2, danger: true, onTap: () => _delete(path)),
        ],
        // A file goes to an AI chat as words, so a folder can't.
        if (!line.dir && (core.settings['ai'] as Map?)?['on'] == true) ...[
          MenuEntry.divider,
          MenuEntry('Attach as Context', icon: LucideIcons300.sparkles, onTap: () => _attach(path, line.name)),
        ],
        MenuEntry.divider,
        MenuEntry('Copy Path', icon: LucideIcons300.copy, onTap: () => _copy(path, 'Copied the path')),
        MenuEntry('Copy Relative Path', icon: LucideIcons300.copy, onTap: () => _copy(relative, 'Copied the path')),
      ],
    );
  }

  // ------------------------------------------------------------ keys

  void _select(List<_Line> lines, int at) {
    if (at < 0 || at >= lines.length) return;
    setState(() => _selected = lines[at].path);
    // Keep the picked row in view.
    if (!_scroll.hasClients) return;
    final top = at * _rowH, p = _scroll.position;
    if (top < p.pixels) {
      p.jumpTo(top);
    } else if (top + _rowH > p.pixels + p.viewportDimension - 8) {
      p.jumpTo((top + _rowH - p.viewportDimension + 8).clamp(p.minScrollExtent, p.maxScrollExtent));
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || _edit != null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    final plain = !keys.isMetaPressed && !keys.isControlPressed && !keys.isAltPressed;
    final lines = _lines();
    final at = lines.indexWhere((line) => line.path == _selected);
    if (plain && key == LogicalKeyboardKey.arrowDown) {
      _select(lines, at < 0 ? 0 : at + 1);
      return KeyEventResult.handled;
    }
    if (plain && key == LogicalKeyboardKey.arrowUp) {
      _select(lines, at < 0 ? lines.length - 1 : at - 1);
      return KeyEventResult.handled;
    }
    if (at < 0) return KeyEventResult.ignored;
    final line = lines[at];
    if (plain && key == LogicalKeyboardKey.arrowRight) {
      if (line.dir && !line.open) {
        _toggle(line.path);
      } else if (line.dir) {
        _select(lines, at + 1);
      }
      return KeyEventResult.handled;
    }
    if (plain && key == LogicalKeyboardKey.arrowLeft) {
      if (line.dir && line.open) {
        _toggle(line.path);
      } else {
        final parent = _parent(line.path);
        _select(lines, lines.indexWhere((l) => l.path == parent));
      }
      return KeyEventResult.handled;
    }
    if (plain && (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter)) {
      _open1(line);
      return KeyEventResult.handled;
    }
    if (plain && key == LogicalKeyboardKey.f2) {
      _startRename(line.path);
      return KeyEventResult.handled;
    }
    if ((plain && key == LogicalKeyboardKey.delete) || (os.isMac && keys.isMetaPressed && key == LogicalKeyboardKey.backspace)) {
      _delete(line.path);
      return KeyEventResult.handled;
    }
    final command = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
    if (command && !keys.isShiftPressed && !keys.isAltPressed && key == LogicalKeyboardKey.keyC) {
      _copy(line.path, 'Copied the path');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ------------------------------------------------------------ drawing

  Widget _row(BuildContext context, _Line line) {
    final t = context.tk;
    final edit = _edit;
    final typing = line.fresh || (edit != null && edit.rename == line.path);
    final selected = !line.fresh && _selected == line.path;
    final icon = line.dir ? (line.open ? LucideIcons300.folderOpen : LucideIcons300.folder) : LucideIcons300.file;
    Widget body(bool hovered) => AnimatedContainer(
      duration: Motion.fast,
      curve: Motion.smooth,
      height: _rowH,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: EdgeInsets.only(left: 4 + _indent * line.depth, right: 6),
      decoration: BoxDecoration(
        color: selected ? t.accent.withValues(alpha: _focus.hasFocus ? .22 : .13) : (hovered ? t.f2 : t.f2.withValues(alpha: 0)),
        borderRadius: rounded(6),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 14,
            child: line.dir && !line.fresh
                ? AnimatedRotation(
                    turns: line.open ? .25 : 0,
                    duration: Motion.fast,
                    curve: Motion.smooth,
                    child: AppIcon(LucideIcons300.chevronRight, size: 13, color: t.t3),
                  )
                : null,
          ),
          const SizedBox(width: 3),
          AppIcon(icon, size: 14, color: line.dir ? t.accentText : t.t3),
          const SizedBox(width: 7),
          Expanded(
            child: typing
                ? TextField(
                    controller: _name,
                    focusNode: _nameFocus,
                    style: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2),
                    cursorColor: t.accent,
                    cursorWidth: 1.5,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      isCollapsed: true,
                      filled: true,
                      fillColor: t.f3,
                      hintText: line.fresh ? (line.dir ? 'Folder name' : 'File name') : null,
                      hintStyle: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2, color: t.t3),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                      border: OutlineInputBorder(borderRadius: rounded(5), borderSide: BorderSide.none),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: rounded(5),
                        borderSide: BorderSide(color: t.ring, width: 1.5),
                      ),
                    ),
                    onSubmitted: (_) => _finishEdit(),
                  )
                : Text(
                    line.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2),
                  ),
          ),
        ],
      ),
    );
    if (typing) return body(false);
    return _TreeRow(
      onTap: () => _open1(line),
      onMenu: (at) {
        setState(() => _selected = line.path);
        _menu(at, line);
      },
      builder: body,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final root = _root;
    final rootRead = root == null ? null : _folders[root];
    final Widget body;
    if (root == null || (rootRead == null && !_failed.contains(root))) {
      body = const _Note('Reading the folder…');
    } else if (rootRead == null) {
      body = const _Note("This folder can't be read.");
    } else if (rootRead.isEmpty && _edit == null) {
      body = const _Note('This folder is empty.');
    } else {
      final lines = _lines();
      body = ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemExtent: _rowH,
        itemCount: lines.length,
        itemBuilder: (context, i) => KeyedSubtree(key: ValueKey(lines[i].path), child: _row(context, lines[i])),
      );
    }
    return GlassPanel(
      radius: 12,
      child: Focus(
        focusNode: _focus,
        onKeyEvent: _onKey,
        onFocusChange: (_) => setState(() {}),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (_edit != null) {
                _stopEdit();
                _focus.requestFocus();
              }
            },
            // Enter in the name box. Without a name being typed, the tree's
            // own key handler has taken it already.
            const SingleActivator(LogicalKeyboardKey.enter): () {
              if (_edit != null) _finishEdit();
            },
            const SingleActivator(LogicalKeyboardKey.numpadEnter): () {
              if (_edit != null) _finishEdit();
            },
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(11, 7, 6, 7),
                child: Row(
                  children: [
                    AppIcon(LucideIcons300.folderTree, size: 14, color: t.t2),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Tooltip(
                        message: root ?? '',
                        waitDuration: const Duration(milliseconds: 700),
                        child: Text(root == null ? 'Files' : _nameOf(root), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                      ),
                    ),
                    WIconButton(icon: LucideIcons300.refreshCw, label: 'Refresh', size: 26, iconSize: 13, onTap: _refresh),
                    WIconButton(icon: LucideIcons300.chevronsDownUp, label: 'Collapse folders', size: 26, iconSize: 13, onTap: _collapse),
                    WIconButton(icon: LucideIcons300.x, label: 'Close files', size: 26, iconSize: 13, onTap: _close),
                  ],
                ),
              ),
              Container(height: 1, color: t.line),
              Expanded(
                // A right click on the empty room is one on the shell's folder.
                child: _TreeRow(
                  onTap: () => _focus.requestFocus(),
                  onMenu: (at) {
                    if (root != null) _menu(at, _Line(root, '', 0, dir: true, open: true));
                  },
                  builder: (_) => body,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row that takes a click and a right click, and knows when the mouse is
/// over it.
class _TreeRow extends StatefulWidget {
  const _TreeRow({required this.onTap, required this.onMenu, required this.builder});
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;
  final Widget Function(bool hovered) builder;

  @override
  State<_TreeRow> createState() => _TreeRowState();
}

class _TreeRowState extends State<_TreeRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
        child: widget.builder(_hover),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Text(text, style: t.small),
      ),
    );
  }
}
