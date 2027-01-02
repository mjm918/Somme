import 'dart:async';

import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../features/looks/looks.dart';
import '../features/notes/note_sheet.dart';
import '../features/notes/notes_model.dart';
import '../core/core.dart';
import '../core/work_tab.dart';
import '../features/board/board_keep.dart';
import '../features/editor/editor_actions.dart';
import '../features/editor/editor_model.dart';
import '../features/terminal/term_controller.dart';
import '../features/terminal/term_tab.dart';
import '../platform/platform_info.dart' as os;
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/editor.dart' as ed;
import '../src/rust/api/search.dart' as sr;
import '../src/rust/api/terminal.dart' as rs;
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';
import '../widgets/host_icon.dart';
import '../widgets/motion.dart';
import '../widgets/pressable.dart';
import '../widgets/surfaces.dart';
import 'app_shell.dart' show SectionLook, lockVault, toggleSideList;

/// Long lists slow typing down and nobody scrolls that far.
const _maxRows = 50;
const _hint = 'Search hosts, commands and snippets, or type user@host';

/// A search starts once typing pauses this long, not on every key. Each
/// search on a server runs `find` there, so typing gets longer to stop.
const _searchDelay = Duration(milliseconds: 150);
const _serverSearchDelay = Duration(milliseconds: 350);

/// The folder of the terminal or file in front, where a search looks first.
class _Here {
  const _Here({required this.dir, this.term, this.server, this.home});
  final String dir;

  /// The terminal whose shell is there. Null for a file's folder, which is
  /// on this computer.
  final TermController? term;

  /// The server's name, when the folder is on one.
  final String? server;

  /// The home folder there, to show paths short.
  final String? home;
}

/// Where a search looks.
enum _Scope { here, server, home, computer, folder }

final _slash = RegExp(r'[/\\]');

String _nameOf(String path) => path.substring(path.lastIndexOf(_slash) + 1);

String _parentOf(String path) {
  final cut = path.lastIndexOf(_slash);
  return cut <= 0 ? path.substring(0, cut + 1) : path.substring(0, cut);
}

bool _inside(String path, String dir) =>
    path.length > dir.length && path.startsWith(dir) && (dir.endsWith('/') || dir.endsWith('\\') || _slash.matchAsPrefix(path, dir.length) != null);

/// A path as shown: from `base`, the folder searched, when it is inside
/// it, or else from `home` as `~`.
String _show(String path, {String? base, String? home}) {
  if (base != null && base.isNotEmpty) {
    if (path == base) return '.';
    if (_inside(path, base)) return path.substring(base.endsWith('/') || base.endsWith('\\') ? base.length : base.length + 1);
  }
  if (home != null && home.isNotEmpty) {
    if (path == home) return '~';
    if (_inside(path, home)) return '~${path.substring(home.length)}';
  }
  return path;
}

/// A folder's path for a small label: a long one keeps its end, which is
/// the part that tells folders apart.
String _brief(String shown) {
  if (shown.length <= 34) return shown;
  final parts = shown.split(_slash).where((part) => part.isNotEmpty).toList();
  if (parts.length < 3) return shown;
  return '…/${parts[parts.length - 2]}/${parts.last}';
}

/// One thing the palette can do.
class _Entry {
  const _Entry({
    required this.title,
    required this.kind,
    required this.run,
    this.detail = '',
    this.icon,
    this.host,
    this.stay = false,
    this.code = false,
    String? text,
  }) : text = text ?? title;
  final String title, detail, kind;

  /// Picking it leaves the palette open.
  final bool stay;

  /// The title is a line from a file, shown in the terminal's letters.
  final bool code;

  /// What the search looks at.
  final String text;
  final IconData? icon;

  /// Shows this host's logo in place of [icon].
  final data.HostDto? host;
  final VoidCallback run;
}

/// The search box over everything: hosts, commands and snippets. Typing an
/// address offers to connect to it.
class PaletteLayer extends StatelessWidget {
  const PaletteLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: core.palette,
      builder: (context, open, _) => IgnorePointer(
        ignoring: !open,
        child: Swap(
          child: open ? const _Palette(key: ValueKey('palette')) : const SizedBox.expand(key: ValueKey('none')),
        ),
      ),
    );
  }
}

class _Palette extends StatefulWidget {
  const _Palette({super.key});

  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  /// What had the keyboard before, so it gets it back.
  final _keyboard = FocusReturn();
  List<_Entry> _rows = const [];
  int _at = 0;
  String _query = '';

  /// What was in front when the palette opened.
  _Here? _here;

  /// The file that was being typed in, so its text tools are offered.
  EditorFile? _file;

  // A search for files. Null while the palette lists commands.
  sr.FindKind? _mode;
  _Scope _scope = _Scope.home;

  /// A folder picked to look in.
  String? _folder;
  List<sr.SearchHit> _hits = [];
  bool _busy = false;
  String? _error;
  Timer? _wait;
  StreamSubscription<sr.SearchEvent>? _sub;
  int _running = 0;
  static int _nextSearch = 1;

  double get _rowH => _mode == null ? 36 : 46;

  @override
  void initState() {
    super.initState();
    _focus.onKeyEvent = _onKey;
    _input.addListener(_typed);
    core.library.addListener(_fill);
    _lookAround();
    _rows = _find('');
  }

  @override
  void dispose() {
    _stop();
    core.library.removeListener(_fill);
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Notes the folder and the file in front, before the palette takes the
  /// keyboard from them.
  void _lookAround() {
    final work = core.work;
    final tab = work.active;
    _file = work.editor?.active;
    if (tab is TermTab) {
      final pane = tab.pane;
      final dir = pane.frame?.cwd;
      if (dir == null || dir.isEmpty || pane.replay) return;
      final server = pane.local ? null : pane.label;
      _here = _Here(
        dir: dir,
        term: pane,
        server: server,
        home: server == null ? sr.searchLocalHome() : rs.termHome(id: pane.id),
      );
    } else if (tab is EditorTab) {
      final file = tab.group.active;
      if (file == null || file.disk != 0 || file.scratch) return;
      _here = _Here(dir: _parentOf(file.path), home: sr.searchLocalHome());
    }
  }

  void _typed() {
    if (_input.text == _query) return;
    _query = _input.text;
    _at = 0;
    if (_mode != null) {
      _search();
    } else {
      _fill();
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _fill() {
    if (!mounted || _mode != null) return;
    setState(() {
      _rows = _find(_query.trim());
      _at = _rows.isEmpty ? 0 : _at.clamp(0, _rows.length - 1);
    });
  }

  // ------------------------------------------------------------ search

  /// Turns the palette into a search for files. It stays open.
  void _enter(sr.FindKind find) {
    _stop();
    setState(() {
      _mode = find;
      _scope = _here != null ? _Scope.here : _Scope.home;
      _hits = [];
      _rows = const [];
      _busy = false;
      _error = null;
      _at = 0;
      _query = '';
    });
    _input.clear();
  }

  /// Back to the commands, as Backspace in an empty search box does.
  void _leave() {
    _stop();
    setState(() {
      _mode = null;
      _hits = [];
      _busy = false;
      _error = null;
      _at = 0;
      _query = '';
    });
    _input.clear();
    _fill();
  }

  List<_Scope> get _scopes => [
    if (_here != null) _Scope.here,
    if (_here?.server != null) _Scope.server,
    _Scope.home,
    _Scope.computer,
    if (_folder != null) _Scope.folder,
  ];

  void _setScope(_Scope scope) {
    if (_scope == scope) return;
    setState(() => _scope = scope);
    _search();
  }

  void _cycle(int by) {
    final scopes = _scopes;
    final at = scopes.indexOf(_scope);
    _setScope(scopes[((at < 0 ? 0 : at) + by) % scopes.length]);
  }

  Future<void> _chooseFolder() async {
    String? dir;
    try {
      dir = await picker.getDirectoryPath(confirmButtonText: 'Search Here');
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    if (!mounted) return;
    _focus.requestFocus();
    if (dir == null) return;
    setState(() {
      _folder = dir;
      _scope = _Scope.folder;
    });
    _search();
  }

  void _stop() {
    _wait?.cancel();
    _wait = null;
    _sub?.cancel();
    _sub = null;
    if (_running != 0) sr.searchStop(id: _running);
    _running = 0;
  }

  bool get _onServer => (_scope == _Scope.here || _scope == _Scope.server) && _here?.server != null;

  /// Stops the search running now and starts one for the typed text.
  void _search() {
    final find = _mode;
    if (find == null) return;
    _stop();
    final query = _query.trim();
    setState(() {
      _hits = [];
      _rows = const [];
      _error = null;
      _at = 0;
      _busy = query.isNotEmpty;
    });
    if (query.isEmpty) return;
    final here = _here;
    final place = switch (_scope) {
      _Scope.here when here != null => here.term != null ? sr.SearchPlace.shell(term: here.term!.id, dir: here.dir) : sr.SearchPlace.folder(dir: here.dir),
      _Scope.server when here?.term != null => sr.SearchPlace.shell(term: here!.term!.id, dir: '/'),
      _Scope.computer => const sr.SearchPlace.computer(),
      _Scope.folder when _folder != null => sr.SearchPlace.folder(dir: _folder!),
      _ => const sr.SearchPlace.home(),
    };
    _wait = Timer(_onServer ? _serverSearchDelay : _searchDelay, () {
      final id = _nextSearch++;
      _running = id;
      _sub = sr
          .searchRun(id: id, place: place, find: find, query: query)
          .listen(
            (event) {
              if (!mounted || _running != id) return;
              switch (event) {
                case sr.SearchEvent_Hits(:final field0):
                  _addHits(field0, query);
                case sr.SearchEvent_Done(:final error):
                  _running = 0;
                  setState(() {
                    _busy = false;
                    _error = error;
                  });
              }
            },
            onError: (Object e) {
              if (!mounted || _running != id) return;
              _running = 0;
              setState(() {
                _busy = false;
                _error = sayError(e);
              });
            },
          );
    });
  }

  void _addHits(List<sr.SearchHit> batch, String query) {
    final hits = _hits..addAll(batch);
    final q = query.toLowerCase();
    if (_mode == sr.FindKind.names) {
      // Whole names first, then names that start with the query, then short paths.
      int rank(sr.SearchHit hit) {
        final name = _nameOf(hit.path).toLowerCase();
        return name == q ? 0 : (name.startsWith(q) ? 1 : 2);
      }

      int depth(sr.SearchHit hit) => _slash.allMatches(hit.path).length;
      final keys = {for (final hit in hits) hit: (rank(hit), depth(hit))};
      hits.sort((a, b) {
        final (ra, da) = keys[a]!;
        final (rb, db) = keys[b]!;
        if (ra != rb) return ra - rb;
        if (da != db) return da - db;
        return a.path.compareTo(b.path);
      });
    } else {
      hits.sort((a, b) {
        final byPath = a.path.compareTo(b.path);
        return byPath != 0 ? byPath : (a.line ?? 0) - (b.line ?? 0);
      });
    }
    final most = sr.searchMaxHits();
    if (hits.length > most) hits.removeRange(most, hits.length);
    // Hits on the terminal's own disk open there.
    final onHere = _scope == _Scope.here || _scope == _Scope.server;
    final home = onHere && _here?.server != null ? _here?.home : sr.searchLocalHome();
    final base = switch (_scope) {
      _Scope.here => _here?.dir,
      _Scope.folder => _folder,
      _ => null,
    };
    setState(() {
      _rows = [for (final hit in hits) _hitRow(hit, onHere, base, home)];
      _at = _rows.isEmpty ? 0 : _at.clamp(0, _rows.length - 1);
    });
  }

  _Entry _hitRow(sr.SearchHit hit, bool onHere, String? base, String? home) {
    final name = _nameOf(hit.path);
    final line = hit.line;
    if (line != null) {
      final text = hit.text ?? '';
      return _Entry(
        title: text.isEmpty ? name : text,
        detail: '${_show(hit.path, base: base, home: home)} · line $line',
        kind: 'Text',
        icon: LucideIcons300.fileText,
        code: text.isNotEmpty,
        run: () => _open(hit, onHere),
      );
    }
    return _Entry(
      title: name,
      detail: _show(_parentOf(hit.path), base: base, home: home),
      kind: hit.folder ? 'Folder' : 'File',
      icon: hit.folder ? LucideIcons300.folder : LucideIcons300.file,
      run: () => _open(hit, onHere),
    );
  }

  /// Opens a file or folder a search found. One found in the terminal's
  /// folder opens through that terminal, as it may be on a server.
  void _open(sr.SearchHit hit, bool onHere) {
    final work = core.work;
    final term = onHere ? _here?.term : null;
    if (term != null && hit.folder && !term.local) {
      // A folder on a server: the shell goes there.
      if (term.frame?.atPrompt != true) {
        core.notes.show('The terminal is busy. Go there when it is back at its prompt.', bad: true);
        return;
      }
      rs.termRun(
        id: term.id,
        text: rs.termLinkCd(id: term.id, path: hit.path),
      );
    } else if (term != null && !hit.folder) {
      work.openFile(term, hit.path, line: hit.line);
    } else if (hit.folder) {
      work.openLocal(dir: hit.path);
    } else {
      work.openInTab(hit.path, line: hit.line);
    }
  }

  /// What the line under the list says, and whether it is a warning.
  (String, bool)? get _status {
    if (_mode == null) return null;
    final error = _error;
    if (error != null) return (error, true);
    if (_busy) return ('Searching…', false);
    if (_hits.length >= sr.searchMaxHits()) return ('Showing the first ${sr.searchMaxHits()}. Type more to narrow it down.', false);
    if (_query.trim().isNotEmpty) return ('${_hits.length} found', false);
    return null;
  }

  // ------------------------------------------------------------ commands

  /// The keys that go to a page, where it has them.
  String _goKeys(Section s) => switch (s) {
    Section.hosts => os.appShortcutLabel('H', shift: true),
    Section.automations => os.appShortcutLabel('3', alt: true),
    Section.notes => os.appShortcutLabel('4', alt: true),
    Section.secrets => os.appShortcutLabel('5', alt: true),
    Section.settings => os.appShortcutLabel(','),
    _ => '',
  };

  /// Everything there is to pick, in the order shown before any typing:
  /// hosts, then commands, then snippets.
  List<_Entry> _all() {
    final work = core.work;
    final lib = core.library;
    final hosts = [...lib.hosts]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    final file = _file;
    return [
      // In a file editor its text tools come first.
      if (file != null) ...[
        _Entry(title: formatLabel, kind: 'Editor', icon: LucideIcons300.wandSparkles, run: () => formatDocument(file)),
        for (final (tool, label) in textTools) _Entry(title: label, kind: 'Editor', icon: _toolIcon(tool), run: () => runTool(file, tool, label)),
        if (file.help?.doc != null)
          _Entry(title: 'Go to Definition', detail: 'F12', kind: 'Editor', icon: LucideIcons300.cornerDownRight, run: () => goToDefinition(file)),
      ],
      for (final h in hosts)
        _Entry(
          title: h.label,
          detail: _where(h),
          kind: 'Host',
          host: h,
          text: [h.label, h.address, h.username ?? '', ...h.tags].join(' '),
          run: () => work.openHost(h),
        ),
      _Entry(title: 'Search Files and Folders…', kind: 'Search', icon: LucideIcons300.folderSearch, stay: true, run: () => _enter(sr.FindKind.names)),
      _Entry(title: 'Search Text in Files…', kind: 'Search', icon: LucideIcons300.textSearch, stay: true, run: () => _enter(sr.FindKind.text)),
      // Each command shows its keys, so they can be learned from here.
      _Entry(title: 'New Local Terminal', detail: os.appShortcutLabel('T'), kind: 'Command', icon: LucideIcons300.squareTerminal, run: work.openLocal),
      _Entry(title: 'New Admin Terminal', detail: os.appShortcutLabel('T', alt: true), kind: 'Command', icon: LucideIcons300.shield, run: work.openAdmin),
      _Entry(title: 'New Text Editor', detail: os.appShortcutLabel('N'), kind: 'Command', icon: LucideIcons300.filePen, run: work.newEditor),
      _Entry(title: 'Change the Look by Chat', kind: 'Command', icon: LucideIcons300.palette, text: 'Change the Look by Chat theme colors design AI', run: openLookChat),
      _Entry(title: 'Reset the Look to Somme Dark', detail: resetLookKeys, kind: 'Command', icon: LucideIcons300.undo2, text: 'Reset the Look to Somme Dark theme colors', run: resetLook),
      _Entry(
        title: 'New Board',
        detail: os.appShortcutMoreLabel('N'),
        kind: 'Command',
        icon: LucideIcons300.presentation,
        text: 'New Board whiteboard mind map',
        run: work.newBoard,
      ),
      _Entry(title: 'New Note', detail: quickNoteLabel, kind: 'Command', icon: LucideIcons300.stickyNote, text: 'New Note sticky', run: quickNote),
      _Entry(
        title: 'Show or Hide Sidebar',
        detail: os.isMac ? '⌃⌘S' : os.appShortcutLabel('B'),
        kind: 'Command',
        icon: LucideIcons300.panelLeft,
        run: toggleSideList,
      ),
      for (final s in Section.values) _Entry(title: 'Go to ${s.label}', detail: _goKeys(s), kind: 'Command', icon: s.icon, run: () => work.go(s)),
      if (core.vault.unlocked)
        _Entry(title: 'Lock Saved Servers and Keys', detail: os.appShortcutLabel('L', shift: true), kind: 'Command', icon: LucideIcons300.lock, run: lockVault),
      for (final board in keptBoards.all)
        _Entry(title: board.name, kind: 'Board', icon: LucideIcons300.presentation, run: () => work.openKept(board.id)),
      for (final s in lib.snippets)
        _Entry(
          title: s.label,
          detail: s.script.split('\n').firstWhere((line) => line.trim().isNotEmpty, orElse: () => '').trim(),
          kind: 'Snippet',
          icon: LucideIcons300.squareCode,
          text: '${s.label} ${s.script}',
          run: () => work.runInLast(s.script),
        ),
    ];
  }

  static IconData _toolIcon(ed.TextTool tool) => switch (tool) {
    ed.TextTool.formatJson => LucideIcons300.braces,
    ed.TextTool.minifyJson => LucideIcons300.minimize2,
    ed.TextTool.base64Encode || ed.TextTool.base64Decode => LucideIcons300.binary,
    ed.TextTool.urlEncode || ed.TextTool.urlDecode => LucideIcons300.link,
  };

  static String _where(data.HostDto h) {
    final user = h.username;
    final at = user == null || user.isEmpty ? h.address : '$user@${h.address}';
    return h.port == 22 ? at : '$at:${h.port}';
  }

  List<_Entry> _find(String query) {
    final all = _all();
    final rows = [
      for (final hit in data.rank(query: query, texts: [for (final e in all) e.text]).take(_maxRows)) all[hit.index],
    ];
    // Text that looks like an address is offered as a new connection, unless
    // a saved host has it.
    final target = query.isEmpty ? null : data.quickTarget(text: query);
    final address = query.contains('@') || query.contains('.') || query.contains(':') || query.startsWith('ssh ');
    if (target != null && (address || rows.isEmpty)) {
      final saved = core.library.hosts.any(
        (h) => h.address.toLowerCase() == target.address.toLowerCase() && h.port == target.port && (target.user == null || h.username == target.user),
      );
      if (!saved) {
        rows.insert(0, _Entry(title: 'Connect to $query', detail: 'Saves it as a new host', kind: 'SSH', icon: LucideIcons300.zap, run: () => _connect(query)));
      }
    }
    return rows;
  }

  static Future<void> _connect(String text) async {
    try {
      core.work.openHost(await data.hostQuickSave(text: text));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _close() {
    core.palette.value = false;
    // Back to the terminal or field that was in use.
    _keyboard.giveBack();
  }

  void _pick(_Entry entry) {
    if (entry.stay) return entry.run();
    _close();
    entry.run();
  }

  void _step(int by) {
    if (_rows.isEmpty) return;
    setState(() => _at = (_at + by).clamp(0, _rows.length - 1));
    if (!_scroll.hasClients) return;
    final top = _at * _rowH, p = _scroll.position;
    if (top < p.pixels) {
      _scroll.jumpTo(top);
    } else if (top + _rowH > p.pixels + p.viewportDimension - 12) {
      _scroll.jumpTo(top + _rowH - p.viewportDimension + 12);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // The key that opens the search box also closes it.
    if (key == LogicalKeyboardKey.escape || (key == LogicalKeyboardKey.keyP && os.appShortcut(key).accepts(event, HardwareKeyboard.instance))) {
      _close();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      // Down at the end goes round to the top, and up from the top to the end.
      _step(_at == _rows.length - 1 && event is KeyDownEvent ? -_rows.length : 1);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _step(_at == 0 && event is KeyDownEvent ? _rows.length : -1);
    } else if (key == LogicalKeyboardKey.pageDown) {
      _step(8);
    } else if (key == LogicalKeyboardKey.pageUp) {
      _step(-8);
    } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (_rows.isNotEmpty) _pick(_rows[_at]);
    } else if (_mode != null && key == LogicalKeyboardKey.tab) {
      // Tab changes where the search looks.
      _cycle(HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
    } else if (_mode != null && key == LogicalKeyboardKey.backspace && _input.text.isEmpty) {
      _leave();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final shown = _rows.length.clamp(1, _mode == null ? 9 : 7);
    return FocusScope(child: _content(t, shown));
  }

  Widget _scopeRow(Tokens t) {
    final here = _here;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
      child: Wrap(
        spacing: 5,
        runSpacing: 5,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text('Look in', style: t.caption.copyWith(color: t.t3)),
          ),
          for (final scope in _scopes)
            _ScopeChip(
              on: scope == _scope,
              onTap: () => _setScope(scope),
              icon: switch (scope) {
                _Scope.here => here?.server != null ? LucideIcons300.server : LucideIcons300.folder,
                _Scope.server => LucideIcons300.hardDrive,
                _Scope.home => LucideIcons300.house,
                _Scope.computer => LucideIcons300.monitor,
                _Scope.folder => LucideIcons300.folderOpen,
              },
              label: switch (scope) {
                _Scope.here =>
                  here?.server != null ? '${_brief(_show(here!.dir, home: here.home))} on ${here.server}' : _brief(_show(here?.dir ?? '', home: here?.home)),
                _Scope.server => 'All of ${here?.server ?? ''}',
                _Scope.home => here?.server != null ? 'Home on this computer' : 'Home',
                _Scope.computer => 'Whole computer',
                _Scope.folder => _nameOf(_folder ?? ''),
              },
            ),
          _ScopeChip(on: false, onTap: _chooseFolder, icon: LucideIcons300.folderSearch, label: 'Choose…'),
        ],
      ),
    );
  }

  Widget _content(Tokens t, int shown) {
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _close,
          child: ColoredBox(color: t.scrim.withValues(alpha: t.scrim.a * .55)),
        ),
        // Fixed to the top, so the box stays put while the list under it
        // gets shorter and longer.
        Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 76, 24, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Material(
                type: MaterialType.transparency,
                child: PopPanel(
                  radius: 14,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 46,
                        child: Row(
                          children: [
                            const SizedBox(width: 15),
                            AppIcon(
                              switch (_mode) {
                                null => LucideIcons300.search,
                                sr.FindKind.names => LucideIcons300.folderSearch,
                                sr.FindKind.text => LucideIcons300.textSearch,
                              },
                              size: 16,
                              color: _mode == null ? t.t2 : t.accentText,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: _input,
                                focusNode: _focus,
                                autofocus: true,
                                style: t.body.copyWith(fontSize: 15 * t.uiScale, height: 1.25),
                                cursorColor: t.accent,
                                cursorWidth: 1.5,
                                // A click on a place to look in leaves the keyboard here.
                                onTapOutside: (_) {},
                                decoration: InputDecoration(
                                  isCollapsed: true,
                                  border: InputBorder.none,
                                  hintText: switch (_mode) {
                                    null => _hint,
                                    sr.FindKind.names => 'Find files and folders by name',
                                    sr.FindKind.text => 'Find text in files',
                                  },
                                  hintStyle: t.body.copyWith(fontSize: 15 * t.uiScale, height: 1.25, color: t.t3),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                          ],
                        ),
                      ),
                      const Hairline(),
                      if (_mode != null) ...[_scopeRow(t), const Hairline()],
                      if (_rows.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 26),
                          child: Text(
                            switch (_mode) {
                              null => 'Nothing found',
                              sr.FindKind.names when _query.trim().isEmpty => 'Type part of a file or folder name',
                              sr.FindKind.text when _query.trim().isEmpty => 'Type the text to look for',
                              _ => _busy ? 'Searching…' : 'Nothing found',
                            },
                            textAlign: TextAlign.center,
                            style: t.small,
                          ),
                        )
                      else
                        SizedBox(
                          height: shown * _rowH + 12,
                          child: ListView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.all(6),
                            itemExtent: _rowH,
                            itemCount: _rows.length,
                            itemBuilder: (context, i) => _EntryRow(
                              entry: _rows[i],
                              tall: _mode != null,
                              on: i == _at,
                              onHover: () {
                                if (_at != i) setState(() => _at = i);
                              },
                              onTap: () => _pick(_rows[i]),
                            ),
                          ),
                        ),
                      const Hairline(),
                      SizedBox(
                        height: 30,
                        child: Row(
                          children: [
                            const SizedBox(width: 14),
                            for (final (keys, does) in [
                              ('↑↓', 'Move'),
                              ('↵', 'Open'),
                              if (_mode != null) ('tab', 'Where to look'),
                              if (_mode != null && _query.isEmpty) ('⌫', 'Back'),
                              ('esc', 'Close'),
                            ]) ...[
                              Text(keys, style: t.caption.copyWith(color: t.t2)),
                              const SizedBox(width: 5),
                              Text(does, style: t.caption.copyWith(color: t.t3)),
                              const SizedBox(width: 14),
                            ],
                            if (_status case (final text, final warn)) ...[
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  text,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                  style: t.caption.copyWith(color: warn ? t.warn : t.t3),
                                ),
                              ),
                              const SizedBox(width: 14),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ).pop(origin: Alignment.topCenter),
            ),
          ),
        ),
      ],
    );
  }
}

/// A place a search can look in. The one in use is filled.
class _ScopeChip extends StatelessWidget {
  const _ScopeChip({required this.on, required this.onTap, required this.icon, required this.label});
  final bool on;
  final VoidCallback onTap;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Pressable(
      onTap: onTap,
      radius: 6,
      selected: on,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(color: on ? t.f3 : (s.hovered ? t.f2 : t.f1), borderRadius: rounded(6)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 12, color: on ? t.accentText : t.t3),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.caption.copyWith(color: on ? t.tx : t.t2, height: 1.2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, required this.on, required this.onHover, required this.onTap, this.tall = false});
  final _Entry entry;
  final bool on;

  /// Two lines: what was found, and where.
  final bool tall;
  final VoidCallback onHover, onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final host = entry.host;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      // Only a mouse that moves picks a row, so the arrow keys are not
      // fought by a mouse that rests over the list.
      onHover: (_) => onHover(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(color: on ? t.f3 : const Color(0x00000000), borderRadius: BorderRadius.circular(8)),
          child: Row(
            children: [
              SizedBox(
                width: 20,
                child: Center(
                  child: host == null
                      ? AppIcon(entry.icon, size: 15, color: on ? t.accentText : t.t2)
                      : HostGlyph(host, size: 15, plain: on ? t.accentText : t.t2),
                ),
              ),
              const SizedBox(width: 10),
              if (tall)
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: entry.code ? t.code.copyWith(fontSize: 12.5 * t.uiScale, height: 1.25) : t.body.copyWith(height: 1.25),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        entry.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.caption.copyWith(color: t.t3, height: 1.2),
                      ),
                    ],
                  ),
                )
              else ...[
                Flexible(
                  flex: 0,
                  child: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.2)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(entry.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.small.copyWith(height: 1.2)),
                ),
              ],
              const SizedBox(width: 10),
              Text(entry.kind, style: t.caption.copyWith(color: t.t3)),
            ],
          ),
        ),
      ),
    );
  }
}
