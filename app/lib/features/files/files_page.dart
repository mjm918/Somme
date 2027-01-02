import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../shell/app_shell.dart';
import '../../src/rust/api/data.dart' as data;
import '../../src/rust/api/editor.dart' as ed;
import '../../src/rust/api/files.dart' as fs;
import '../../src/rust/api/terminal.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/host_icon.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../editor/file_menu.dart' show revealLabel;
import '../library/common.dart';
import 'file_text.dart';
import 'files_model.dart';
import 'permissions_sheet.dart';

export 'file_text.dart' show sizeText, modifiedText;

const double _rowH = 28;

/// The narrowest the Name column gets before the list scrolls sideways.
const double _nameMin = 180;

/// The space before each column after Name, so a right-aligned size never
/// runs into the type after it.
const double _gap = 14;

double _widthOf(FileColumn c) =>
    _gap +
    switch (c) {
      FileColumn.size => 64,
      FileColumn.type => 92,
      FileColumn.modified => 112,
      FileColumn.permissions => 88,
      FileColumn.owner => 104,
    };

String _titleOf(FileColumn c) => switch (c) {
  FileColumn.size => 'Size',
  FileColumn.type => 'Type',
  FileColumn.modified => 'Modified',
  FileColumn.permissions => 'Permissions',
  FileColumn.owner => 'Owner',
};

SortBy _sortOf(FileColumn c) => switch (c) {
  FileColumn.size => SortBy.size,
  FileColumn.type => SortBy.type,
  FileColumn.modified => SortBy.modified,
  FileColumn.permissions => SortBy.permissions,
  FileColumn.owner => SortBy.owner,
};

/// Files on this computer and on hosts, side by side, with what is being
/// copied under them, the way FileZilla lays it out.
class FilesPage extends StatefulWidget {
  const FilesPage({super.key});

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  bool _shown = true;

  @override
  void initState() {
    super.initState();
    core.files.start();
    core.work.addListener(_seen);
  }

  @override
  void dispose() {
    core.work.removeListener(_seen);
    super.dispose();
  }

  /// Back on the page, say from a file saved in the editor: both sides read
  /// their folders again.
  void _seen() {
    final shown = core.work.section == Section.files && core.work.active == null;
    if (shown && !_shown) {
      for (final p in core.files.panes) {
        if (p.isOpen && !p.loading) p.reload();
      }
    }
    _shown = shown;
  }

  @override
  Widget build(BuildContext context) {
    final files = core.files;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: 'Files',
          note: 'Drag files from one side to the other to copy them.',
          actions: [
            ListenableBuilder(
              listenable: files,
              builder: (context, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WIconButton(
                    icon: LucideIcons300.gitCompareArrows,
                    label: files.compare ? 'Stop comparing the two sides' : 'Compare the two sides: marks files only on one side, newer or of another size',
                    active: files.compare,
                    onTap: files.toggleCompare,
                  ),
                  WIconButton(
                    icon: LucideIcons300.link2,
                    label: files.synced ? 'Stop synchronized browsing' : 'Synchronized browsing: opening a folder on one side opens the same one on the other',
                    active: files.synced,
                    onTap: files.toggleSync,
                  ),
                ],
              ),
            ),
          ],
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _PaneView(files.panes[0]).rise()),
                const SizedBox(width: 10),
                Expanded(child: _PaneView(files.panes[1]).rise(1)),
              ],
            ),
          ),
        ),
        _Queue(files),
        const SizedBox(height: 10),
      ],
    );
  }
}

bool _validName(String name) => name.isNotEmpty && name != '.' && name != '..' && !name.contains('/') && !name.contains('\\');

/// "3 files and 2 folders", for the line under a list.
String _countText(List<fs.FileEntry> list) {
  final folders = list.where((e) => e.isDir).length;
  final files = list.length - folders;
  String n(int count, String one) => '$count $one${count == 1 ? '' : 's'}';
  if (folders == 0 && files == 0) return 'Nothing';
  if (folders == 0) return n(files, 'file');
  if (files == 0) return n(folders, 'folder');
  return '${n(files, 'file')} and ${n(folders, 'folder')}';
}

/// One side: where it looks, the folder tree, the folder, and its rows.
class _PaneView extends StatefulWidget {
  const _PaneView(this.pane);
  final FilePane pane;

  @override
  State<_PaneView> createState() => _PaneViewState();
}

class _PaneViewState extends State<_PaneView> {
  FilePane get pane => widget.pane;
  final _focus = FocusNode(debugLabel: 'file pane');
  final _scroll = ScrollController();
  final _sideways = ScrollController();
  final _path = TextEditingController();
  final _pathFocus = FocusNode(debugLabel: 'file path');
  bool _over = false;
  String? _lastDown;
  Duration _lastDownAt = Duration.zero;
  double _treeH = 150;

  /// The pointer whose press landed on a row, so the list behind the row
  /// does not also read it as a press on empty space.
  int _rowPointer = -1;

  @override
  void initState() {
    super.initState();
    pane.addListener(_changed);
    _path.text = pane.path;
  }

  @override
  void dispose() {
    pane.removeListener(_changed);
    _focus.dispose();
    _scroll.dispose();
    _sideways.dispose();
    _path.dispose();
    _pathFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (!_pathFocus.hasFocus && _path.text != pane.path) _path.text = pane.path;
  }

  String get _otherSide => pane.side == 0 ? 'right' : 'left';
  FilePane get _other => core.files.other(pane);
  bool get _showTree => core.settings['filesTree'] != false;

  // ------------------------------------------------------------ actions

  void _send(List<fs.FileEntry> list) => core.files.send(pane, list);

  /// "Upload", "Download" or "Copy to the right", for where the files go.
  (String, IconData) _sendWords(int count) {
    final there = _other;
    final many = count > 1 ? ' $count items' : '';
    if (there.isOpen && pane.isLocal && !there.isLocal) return ('Upload$many', LucideIcons300.arrowUp);
    if (there.isOpen && !pane.isLocal && there.isLocal) return ('Download$many', LucideIcons300.arrowDown);
    return (count > 1 ? 'Copy $count items to the $_otherSide' : 'Copy to the $_otherSide', pane.side == 0 ? LucideIcons300.arrowRight : LucideIcons300.arrowLeft);
  }

  /// Opens a file in Somme's editor. On a host it is read from there and
  /// saved straight back. Pictures and the like open in the system's app.
  Future<void> _edit(fs.FileEntry e) async {
    if (pane.open(e)) return;
    try {
      final disk = await pane.editorDisk();
      await core.work.openInTab(e.path, disk: disk, place: pane.isLocal ? null : pane.label);
    } on Object catch (err) {
      core.notes.show('Could not open ${e.name}: ${sayError(err)}', bad: true);
    }
  }

  /// Opens a file in the app the system picks for it. A file on a host is
  /// copied here first.
  Future<void> _openOutside(fs.FileEntry e) async {
    try {
      final local = pane.isLocal ? e.path : await ed.editorLocalCopy(disk: await pane.editorDisk(), path: e.path);
      await launchUrl(Uri.file(local, windows: Platform.isWindows));
    } on Object catch (err) {
      core.notes.show('Could not open ${e.name}: ${sayError(err)}', bad: true);
    }
  }

  /// A double click: a folder opens, a file is copied to the other side or
  /// edited, as the settings say.
  void _double(fs.FileEntry e) {
    if (pane.open(e)) return;
    if (core.settings.flag('editOnDoubleClick')) {
      _edit(e);
    } else {
      _send([e]);
    }
  }

  Future<void> _newFolder() async {
    await showSheet<void>(
      context,
      width: 360,
      builder: (_) => _NameSheet(title: 'New folder', action: 'Create', hint: 'Folder name', enterLabel: 'Open it', onDone: (name, enter) => pane.makeFolder(name, enter: enter)),
    );
  }

  Future<void> _newFile() async {
    await showSheet<void>(
      context,
      width: 360,
      builder: (_) => _NameSheet(title: 'New file', action: 'Create', hint: 'File name', onDone: (name, _) => pane.makeFile(name)),
    );
  }

  Future<void> _rename(fs.FileEntry e) async {
    await showSheet<void>(
      context,
      width: 360,
      builder: (_) => _NameSheet(
        title: 'Rename',
        action: 'Rename',
        hint: 'New name',
        initial: e.name,
        onDone: (name, _) async => name == e.name ? null : pane.rename(e, name),
      ),
    );
  }

  Future<void> _delete(List<fs.FileEntry> list) async {
    if (list.isEmpty) return;
    final what = list.length == 1 ? '“${list.single.name}”' : '${list.length} items';
    final local = pane.isLocal;
    final ok = await confirm(
      context,
      title: local ? 'Move $what to the Trash?' : 'Delete $what?',
      text: local ? 'You can put it back from the Trash.' : "Folders are deleted with everything in them. A server has no Trash: it can't be undone.",
      action: local ? 'Move to Trash' : 'Delete',
    );
    if (!ok) return;
    final failed = await pane.delete(list);
    if (failed != null) core.notes.show('Could not delete: $failed', bad: true);
  }

  void _copyText(String text, String said) {
    Clipboard.setData(ClipboardData(text: text));
    core.notes.show(said);
  }

  Future<void> _reveal(String path) async {
    try {
      await rs.revealPath(path: path);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  bool get _hasModes => !pane.isLocal || !os.isWindows;

  void _rowMenu(Offset at, fs.FileEntry e) {
    pane.include(e);
    final picked = pane.picked;
    final many = picked.length > 1;
    final (sendLabel, sendIcon) = _sendWords(picked.length);
    final mod = os.isMac ? '⌘' : 'Ctrl+';
    showPopMenu(
      context,
      at: at,
      width: 248,
      items: [
        if (!many && pane.opens(e)) MenuEntry('Open', icon: LucideIcons300.folderOpen, hint: '$mod↓', onTap: () => pane.open(e)),
        if (!many && !pane.opens(e)) MenuEntry('Edit', icon: LucideIcons300.filePen, hint: '${mod}E', onTap: () => _edit(e)),
        MenuEntry(sendLabel, icon: sendIcon, hint: '↩\uFE0E', onTap: () => _send(picked)),
        // From a server, only kinds that can't run anything, as in the editor.
        if (!many && !e.isDir && (pane.isLocal || ed.editorOpensOutside(path: e.name)))
          MenuEntry('Open With Default App', icon: LucideIcons300.externalLink, onTap: () => _openOutside(e)),
        if (!many && pane.isLocal) MenuEntry(revealLabel, icon: LucideIcons300.folderSearch, onTap: () => _reveal(e.path)),
        MenuEntry.divider,
        MenuEntry('New Folder…', icon: LucideIcons300.folderPlus, onTap: _newFolder),
        MenuEntry('New File…', icon: LucideIcons300.filePlus, onTap: _newFile),
        if (!many) MenuEntry('Rename…', icon: LucideIcons300.pencil, hint: 'F2', onTap: () => _rename(e)),
        if (_hasModes) MenuEntry('Permissions…', icon: LucideIcons300.fileLock, hint: '${mod}I', onTap: () => showPermissions(context, pane, picked)),
        if (!many) MenuEntry('Copy Path', icon: LucideIcons300.copy, onTap: () => _copyText(e.path, 'Path copied')),
        if (!many && !pane.isLocal)
          if (pane.urlOf(e) case final url?) MenuEntry('Copy URL', icon: LucideIcons300.link, onTap: () => _copyText(url, 'URL copied')),
        MenuEntry.divider,
        MenuEntry(
          pane.isLocal ? (many ? 'Move ${picked.length} Items to Trash' : 'Move to Trash') : (many ? 'Delete ${picked.length} Items…' : 'Delete…'),
          icon: LucideIcons300.trash2,
          danger: true,
          onTap: () => _delete(picked),
        ),
      ],
    );
  }

  void _spaceMenu(Offset at) {
    pane.clearPicked();
    showPopMenu(
      context,
      at: at,
      width: 224,
      items: [
        MenuEntry('New Folder…', icon: LucideIcons300.folderPlus, onTap: _newFolder),
        MenuEntry('New File…', icon: LucideIcons300.filePlus, onTap: _newFile),
        MenuEntry('Refresh', icon: LucideIcons300.refreshCw, hint: 'F5', onTap: pane.reload),
        if (pane.isLocal) MenuEntry(revealLabel, icon: LucideIcons300.folderSearch, onTap: () => _reveal(pane.path)),
        MenuEntry.divider,
        MenuEntry('Show Hidden Files', icon: LucideIcons300.eye, checked: pane.showHidden, onTap: pane.toggleHidden),
        MenuEntry('Show Folder Tree', icon: LucideIcons300.listTree, checked: _showTree, onTap: _toggleTree),
      ],
    );
  }

  void _toggleTree() => core.settings.set({'filesTree': !_showTree});

  void _columnsMenu(Offset at) {
    final on = pane.columns;
    showPopMenu(
      context,
      at: at,
      width: 180,
      items: [for (final c in FileColumn.values) MenuEntry(_titleOf(c), checked: on.contains(c), onTap: () => pane.toggleColumn(c))],
    );
  }

  void _sourceMenu(BuildContext anchor) {
    final hosts = [...core.library.hosts]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    showPopMenuBelow(
      anchor,
      width: 240,
      items: [
        MenuEntry('This computer', icon: LucideIcons300.laptop, checked: pane.isLocal, onTap: pane.openLocal),
        if (hosts.isNotEmpty) MenuEntry.divider,
        for (final h in hosts)
          MenuEntry(
            h.label,
            icon: h.isFtp ? LucideIcons300.folderSync : LucideIcons300.server,
            checked: pane.hostId == h.id && !pane.isLocal,
            onTap: () => pane.openHost(h),
          ),
        if (pane.state != PaneState.picker) ...[
          MenuEntry.divider,
          MenuEntry(pane.isLocal ? 'Close' : 'Disconnect', icon: LucideIcons300.unplug, onTap: pane.disconnect),
        ],
      ],
    );
  }

  // ------------------------------------------------------------ keys

  void _reveal1(int index) {
    if (index < 0 || !_scroll.hasClients) return;
    final top = index * _rowH, bottom = top + _rowH;
    final p = _scroll.position;
    if (top < p.pixels) {
      _scroll.jumpTo(top);
    } else if (bottom > p.pixels + p.viewportDimension) {
      _scroll.jumpTo(bottom - p.viewportDimension);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !pane.isOpen) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final mod = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
    final key = event.logicalKey;
    final picked = pane.picked;
    if (key == LogicalKeyboardKey.arrowDown && mod) {
      if (picked.length == 1) _edit(picked.single);
    } else if (key == LogicalKeyboardKey.arrowUp && mod) {
      pane.up();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _reveal1(pane.step(1, extend: keys.isShiftPressed));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _reveal1(pane.step(-1, extend: keys.isShiftPressed));
    } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (picked.length == 1 && pane.opens(picked.single)) {
        pane.open(picked.single);
      } else if (picked.isNotEmpty) {
        _send(picked);
      }
    } else if ((key == LogicalKeyboardKey.keyE && mod) || key == LogicalKeyboardKey.f4) {
      if (picked.length == 1) _edit(picked.single);
    } else if (key == LogicalKeyboardKey.keyI && mod) {
      if (_hasModes && picked.isNotEmpty) showPermissions(context, pane, picked);
    } else if (key == LogicalKeyboardKey.backspace && mod || key == LogicalKeyboardKey.delete) {
      _delete(picked);
    } else if (key == LogicalKeyboardKey.backspace) {
      pane.up();
    } else if (key == LogicalKeyboardKey.keyA && mod) {
      pane.pickAll();
    } else if ((key == LogicalKeyboardKey.keyR && mod) || key == LogicalKeyboardKey.f5) {
      pane.reload();
    } else if (key == LogicalKeyboardKey.f2) {
      if (picked.length == 1) _rename(picked.single);
    } else if (key == LogicalKeyboardKey.escape) {
      pane.clearPicked();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _rowDown(PointerDownEvent event, fs.FileEntry e) {
    _rowPointer = event.pointer;
    _focus.requestFocus();
    if (event.buttons & kSecondaryMouseButton != 0) {
      _rowMenu(event.position, e);
      return;
    }
    if (event.buttons & kPrimaryMouseButton == 0) return;
    final keys = HardwareKeyboard.instance;
    final toggle = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
    final again = _lastDown == e.path && event.timeStamp - _lastDownAt < const Duration(milliseconds: 350);
    _lastDown = e.path;
    _lastDownAt = event.timeStamp;
    if (again && !toggle && !keys.isShiftPressed) {
      _lastDown = null;
      _double(e);
      return;
    }
    // A press on a row that is already picked keeps the others, so a group
    // can be dragged. The click that ends without a drag narrows it down.
    if (pane.selected.contains(e.path) && !toggle && !keys.isShiftPressed) {
      pane.cursor = e.path;
      return;
    }
    pane.pick(e, toggle: toggle, range: keys.isShiftPressed);
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([pane, core.library, core.work, core.settings, _other]),
      builder: (context, _) {
        // Files dragged in from outside the app are copied into this folder.
        return DropTarget(
          enable: pane.isOpen && core.work.active == null && core.work.section == Section.files,
          onDragEntered: (_) => setState(() => _over = true),
          onDragExited: (_) => setState(() => _over = false),
          onDragDone: (drop) {
            setState(() => _over = false);
            core.files.receive(pane, [for (final file in drop.files) file.path]);
          },
          child: _body(t),
        );
      },
    );
  }

  Widget _body(Tokens t) {
    return DragTarget<FilePane>(
      onWillAcceptWithDetails: (d) {
        final ok = d.data != pane && pane.isOpen;
        if (ok != _over) setState(() => _over = ok);
        return ok;
      },
      onLeave: (_) => setState(() => _over = false),
      onAcceptWithDetails: (d) {
        setState(() => _over = false);
        core.files.send(d.data, d.data.picked);
      },
      builder: (context, _, _) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: rounded(12),
          border: Border.all(color: t.cardRim, width: .5),
        ),
        // Drawn over the pane, so showing it moves nothing.
        foregroundDecoration: BoxDecoration(
          borderRadius: rounded(12),
          border: Border.all(color: _over ? t.accent : t.accent.withValues(alpha: 0), width: 1.5),
        ),
        child: Focus(
          focusNode: _focus,
          onKeyEvent: _onKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(t),
              const Hairline(),
              Expanded(
                child: Swap(
                  duration: Motion.medium,
                  curve: Motion.smooth,
                  child: switch (pane.state) {
                    PaneState.picker => _Picker(key: const ValueKey('picker'), pane: pane),
                    PaneState.connecting => _Waiting(key: const ValueKey('wait'), text: 'Connecting to ${pane.label}'),
                    PaneState.open => KeyedSubtree(key: const ValueKey('files'), child: _opened(t)),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(Tokens t) {
    final open = pane.isOpen;
    final title = switch (pane.state) {
      PaneState.picker => 'Choose a place',
      _ => pane.label,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Column(
        children: [
          Row(
            children: [
              Builder(
                builder: (anchor) => Pressable(
                  onTap: () => _sourceMenu(anchor),
                  label: 'Where this side looks',
                  builder: (context, s) => AnimatedContainer(
                    duration: Motion.fast,
                    curve: Motion.smooth,
                    height: 28,
                    padding: const EdgeInsets.only(left: 8, right: 6),
                    decoration: BoxDecoration(color: s.pressed ? t.f3 : (s.hovered ? t.f2 : t.f1), borderRadius: rounded(7)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(
                          pane.isLocal
                              ? LucideIcons300.laptop
                              : (pane.state == PaneState.picker
                                    ? LucideIcons300.hardDrive
                                    : (core.library.host(pane.hostId)?.isFtp ?? false ? LucideIcons300.folderSync : LucideIcons300.server)),
                          size: 14,
                          color: t.t2,
                        ),
                        const SizedBox(width: 7),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 190),
                          child: Text(title, style: t.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        const SizedBox(width: 5),
                        AppIcon(LucideIcons300.chevronsUpDown, size: 12, color: t.t3),
                      ],
                    ),
                  ),
                ),
              ),
              const Spacer(),
              if (open) ...[
                WIconButton(icon: LucideIcons300.arrowUp, label: 'Up one folder', size: 28, iconSize: 15, onTap: pane.up),
                WIconButton(icon: LucideIcons300.house, label: 'Home folder', size: 28, iconSize: 15, onTap: pane.goHome),
                WIconButton(icon: LucideIcons300.refreshCw, label: 'Refresh (F5)', size: 28, iconSize: 14, onTap: pane.reload),
                WIconButton(icon: LucideIcons300.folderPlus, label: 'New folder', size: 28, iconSize: 15, onTap: _newFolder),
                WIconButton(
                  icon: LucideIcons300.listTree,
                  label: _showTree ? 'Hide the folder tree' : 'Show the folder tree',
                  size: 28,
                  iconSize: 15,
                  active: _showTree,
                  onTap: _toggleTree,
                ),
                WIconButton(
                  icon: pane.showHidden ? LucideIcons300.eye : LucideIcons300.eyeOff,
                  label: pane.showHidden ? 'Hide hidden files' : 'Show hidden files',
                  size: 28,
                  iconSize: 15,
                  active: pane.showHidden,
                  onTap: pane.toggleHidden,
                ),
              ],
            ],
          ),
          if (open) ...[
            const SizedBox(height: 7),
            WField(
              controller: _path,
              focusNode: _pathFocus,
              hint: 'Path',
              height: 28,
              radius: 7,
              fontSize: 12,
              mono: true,
              padding: const EdgeInsets.only(left: 9, right: 4),
              onSubmitted: (text) {
                pane.go(text);
                _focus.requestFocus();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _opened(Tokens t) {
    if (!_showTree) return _files(t);
    return LayoutBuilder(
      builder: (context, box) {
        final double h = _treeH.clamp(56.0, math.max(56.0, box.maxHeight * .6));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: h, child: _TreeView(pane: pane)),
            // Dragged to give the tree or the list more room.
            MouseRegion(
              cursor: SystemMouseCursors.resizeRow,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (d) => setState(() => _treeH = (h + d.delta.dy).clamp(56.0, math.max(56.0, box.maxHeight * .6))),
                child: const SizedBox(height: 5, child: Center(child: Hairline())),
              ),
            ),
            Expanded(child: _files(t)),
          ],
        );
      },
    );
  }

  Widget _files(Tokens t) {
    if (pane.error != null && pane.entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(pane.error!, style: t.small.copyWith(color: t.bad), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              WButton(label: 'Try again', height: 28, onTap: pane.reload),
            ],
          ),
        ),
      );
    }
    final entries = pane.entries;
    final columns = [for (final c in FileColumn.values) if (pane.columns.contains(c)) c];
    final picked = pane.picked;
    final status = picked.isNotEmpty
        ? 'Picked ${_countText(picked)}. Total size: ${sizeText(picked.where((e) => !e.isDir).fold(0, (sum, e) => sum + e.size))}'
        : (entries.isEmpty ? 'Empty folder' : '${_countText(entries)}. Total size: ${sizeText(entries.where((e) => !e.isDir).fold(0, (sum, e) => sum + e.size))}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final need = _nameMin + 26 + 23 + columns.fold<double>(0, (sum, c) => sum + _widthOf(c));
              final wide = math.max(box.maxWidth, need);
              final table = SizedBox(
                width: wide,
                height: box.maxHeight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Listener(
                      onPointerDown: (e) {
                        if (e.buttons & kSecondaryMouseButton != 0) _columnsMenu(e.position);
                      },
                      child: _ColumnTitles(pane: pane, columns: columns),
                    ),
                    const Hairline(),
                    Expanded(child: _list(t, entries, columns)),
                  ],
                ),
              );
              if (wide <= box.maxWidth) return table;
              return Scrollbar(
                controller: _sideways,
                child: SingleChildScrollView(controller: _sideways, scrollDirection: Axis.horizontal, child: table),
              );
            },
          ),
        ),
        const Hairline(),
        Padding(
          padding: const EdgeInsets.fromLTRB(13, 6, 13, 7),
          child: Row(
            children: [
              Expanded(child: Text(status, style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis)),
              AnimatedOpacity(
                duration: Motion.fast,
                curve: Motion.smooth,
                opacity: pane.loading ? 1 : 0,
                child: SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.4, color: t.t3)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _list(Tokens t, List<fs.FileEntry> entries, List<FileColumn> columns) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        // Rows hear a press first. What they did not take is a press
        // on the empty space around them.
        if (e.pointer == _rowPointer) return;
        _focus.requestFocus();
        if (e.buttons & kSecondaryMouseButton != 0) {
          _spaceMenu(e.position);
        } else {
          pane.clearPicked();
        }
      },
      child: entries.isEmpty
          ? SizedBox.expand(
              child: Center(child: Text(pane.loading ? 'Loading' : 'This folder is empty', style: t.small)),
            )
          : SizedBox.expand(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(5, 4, 5, 6),
                itemExtent: _rowH,
                itemCount: entries.length,
                itemBuilder: (context, i) {
                  final e = entries[i];
                  return _FileRow(
                    key: ValueKey(e.path),
                    pane: pane,
                    entry: e,
                    columns: columns,
                    mark: core.files.differs(pane, e),
                    selected: pane.selected.contains(e.path),
                    onDown: (event) => _rowDown(event, e),
                    onUp: () {
                      // A plain click on one row of a picked group picks just that row.
                      final keys = HardwareKeyboard.instance;
                      final toggle = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
                      if (!toggle && !keys.isShiftPressed && pane.selected.length > 1 && pane.selected.contains(e.path)) pane.pick(e);
                    },
                  );
                },
              ),
            ),
    );
  }
}

class _ColumnTitles extends StatelessWidget {
  const _ColumnTitles({required this.pane, required this.columns});
  final FilePane pane;
  final List<FileColumn> columns;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget title(String text, SortBy by, {double? width, bool right = false}) {
      final on = pane.sortBy == by;
      final child = Pressable(
        onTap: () => pane.sort(by),
        radius: 5,
        builder: (context, s) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: right ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(text, style: t.caption.copyWith(color: on || s.hovered ? t.t2 : t.t3), maxLines: 1, overflow: TextOverflow.clip, softWrap: false),
              ),
              const SizedBox(width: 3),
              AnimatedOpacity(
                duration: Motion.fast,
                curve: Motion.smooth,
                opacity: on ? 1 : 0,
                child: AnimatedRotation(
                  duration: Motion.fast,
                  curve: Motion.smooth,
                  turns: pane.ascending ? 0 : .5,
                  child: AppIcon(LucideIcons300.chevronUp, size: 11, color: t.t3),
                ),
              ),
            ],
          ),
        ),
      );
      return width == null
          ? Expanded(child: child)
          : SizedBox(
              width: width,
              child: Padding(padding: const EdgeInsets.only(left: _gap), child: child),
            );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(13 + 23, 0, 13, 0),
      child: Row(
        children: [
          title('Name', SortBy.name),
          for (final c in columns) title(_titleOf(c), _sortOf(c), width: _widthOf(c), right: c == FileColumn.size),
        ],
      ),
    );
  }
}

class _FileRow extends StatefulWidget {
  const _FileRow({
    super.key,
    required this.pane,
    required this.entry,
    required this.columns,
    required this.mark,
    required this.selected,
    required this.onDown,
    required this.onUp,
  });
  final FilePane pane;
  final fs.FileEntry entry;
  final List<FileColumn> columns;

  /// How it differs from the other side, when the sides are compared.
  final String? mark;
  final bool selected;
  final void Function(PointerDownEvent) onDown;
  final VoidCallback onUp;

  @override
  State<_FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<_FileRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final e = widget.entry;
    final on = widget.selected;
    final hidden = e.name.startsWith('.');
    Widget cell(FileColumn c) {
      final text = switch (c) {
        FileColumn.size => e.isDir ? '' : sizeText(e.size),
        FileColumn.type => typeOf(e),
        FileColumn.modified => modifiedText(e.modifiedAt),
        FileColumn.permissions => switch (modeOf(e.permissions)) {
          final int mode => modeText(mode),
          _ => e.permissions ?? '',
        },
        FileColumn.owner => e.owner ?? '',
      };
      return Container(
        width: _widthOf(c),
        padding: const EdgeInsets.only(left: _gap),
        child: Text(
          text,
          style: c == FileColumn.permissions ? t.caption.copyWith(fontFamily: core.settings.fontFamily, fontSize: 11 * t.uiScale) : t.caption,
          textAlign: c == FileColumn.size ? TextAlign.right : TextAlign.left,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
        ),
      );
    }

    final row = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Listener(
        onPointerDown: widget.onDown,
        onPointerUp: (_) => widget.onUp(),
        child: AnimatedContainer(
          duration: Motion.of(90),
          curve: Motion.smooth,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: on ? t.accent.withValues(alpha: t.dark ? .26 : .16) : (_hover ? t.f1 : Colors.transparent),
            borderRadius: rounded(6),
          ),
          child: Row(
            children: [
              AppIcon(iconFor(e), size: 15, color: e.isDir ? t.accentText : t.t2),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        e.name,
                        style: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2, color: hidden ? t.t2 : t.tx),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (widget.mark case final mark?) ...[
                      const SizedBox(width: 7),
                      Text(mark, style: t.caption.copyWith(color: t.accentText), maxLines: 1),
                    ],
                  ],
                ),
              ),
              for (final c in widget.columns) cell(c),
            ],
          ),
        ),
      ),
    );
    return Draggable<FilePane>(
      data: widget.pane,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => widget.pane.include(e),
      feedback: _DragChip(pane: widget.pane, entry: e),
      child: row,
    );
  }
}

/// What follows the pointer while files are dragged.
class _DragChip extends StatelessWidget {
  const _DragChip({required this.pane, required this.entry});
  final FilePane pane;
  final fs.FileEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final count = pane.selected.contains(entry.path) ? pane.selected.length : 1;
    return Transform.translate(
      offset: const Offset(12, 10),
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          padding: const EdgeInsets.fromLTRB(9, 6, 11, 6),
          decoration: BoxDecoration(
            color: t.pop,
            borderRadius: rounded(8),
            border: Border.all(color: t.popRim, width: .5),
            boxShadow: t.popShadow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(count > 1 ? LucideIcons300.files : iconFor(entry), size: 14, color: t.t2),
              const SizedBox(width: 7),
              Text(count > 1 ? '$count items' : entry.name, style: t.label),
            ],
          ),
        ),
      ),
    );
  }
}

/// The folders from the top down to the one open, like FileZilla's tree.
class _TreeView extends StatefulWidget {
  const _TreeView({required this.pane});
  final FilePane pane;

  @override
  State<_TreeView> createState() => _TreeViewState();
}

class _TreeViewState extends State<_TreeView> {
  final _scroll = ScrollController();
  String? _shownPath;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Brings row [at] into view. The list may not know its new rows until a
  /// frame later, so it tries again for a few frames.
  void _scrollTo(int at, [int tries = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final p = _scroll.position;
      final top = 4 + at * 24.0;
      if (top + 24 > p.maxScrollExtent + p.viewportDimension && tries < 5) {
        WidgetsBinding.instance.scheduleFrame();
        return _scrollTo(at, tries + 1);
      }
      if (top < p.pixels || top + 24 > p.pixels + p.viewportDimension) {
        _scroll.jumpTo((top - p.viewportDimension / 2).clamp(0.0, p.maxScrollExtent));
      }
    });
  }

  /// The rows to show: each open folder's folders under it.
  List<(String path, String name, int depth)> _rows(FolderTree tree) {
    final root = tree.root;
    if (root == null) return const [];
    final rows = <(String, String, int)>[];
    void add(String path, String name, int depth) {
      rows.add((path, name, depth));
      // In a very long tree only the way to the open folder still opens.
      if (!tree.expanded.contains(path) || (rows.length > 5000 && !tree.way.contains(path))) return;
      for (final e in tree.shown(path)) {
        add(e.path, e.name, depth + 1);
      }
    }

    add(root, root, 0);
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final pane = widget.pane;
    return ListenableBuilder(
      listenable: Listenable.merge([pane.tree, pane]),
      builder: (context, _) {
        final tree = pane.tree;
        final rows = _rows(tree);
        // The open folder scrolls into view once its row is there: the
        // folders above it may still be loading.
        // Showing hidden folders moves rows, so it counts as a change too.
        final want = '${pane.showHidden} ${pane.path}';
        final at = _shownPath == want ? -1 : rows.indexWhere((r) => r.$1 == pane.path);
        if (at >= 0) {
          _shownPath = want;
          _scrollTo(at);
        }
        return ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(5, 4, 5, 4),
          itemExtent: 24,
          itemCount: rows.length,
          itemBuilder: (context, i) {
            final (path, name, depth) = rows[i];
            final open = tree.expanded.contains(path);
            final known = tree.kids.containsKey(path);
            final empty = known && tree.shown(path).isEmpty && !tree.failed.contains(path);
            final here = path == pane.path;
            return Pressable(
              // Keyed by the count too: when rows come or go out of sight,
              // Flutter only measures the list again if a row in sight changed.
              key: ValueKey((path, rows.length)),
              onTap: () => pane.go(path),
              radius: 5,
              builder: (context, s) => AnimatedContainer(
                duration: Motion.of(90),
                curve: Motion.smooth,
                padding: EdgeInsets.only(left: 4 + depth * 14.0, right: 6),
                decoration: BoxDecoration(
                  color: here ? t.accent.withValues(alpha: t.dark ? .26 : .16) : (s.hovered ? t.f1 : Colors.transparent),
                  borderRadius: rounded(5),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 16,
                      child: empty
                          ? null
                          : Pressable(
                              onTap: () => tree.toggle(path),
                              radius: 4,
                              builder: (context, _) => AnimatedRotation(
                                duration: Motion.fast,
                                curve: Motion.smooth,
                                turns: open ? .25 : 0,
                                child: AppIcon(LucideIcons300.chevronRight, size: 12, color: t.t3),
                              ),
                            ),
                    ),
                    const SizedBox(width: 2),
                    AppIcon(open && !empty ? LucideIcons300.folderOpen : LucideIcons300.folder, size: 14, color: t.accentText),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        name,
                        style: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2, color: tree.failed.contains(path) ? t.t3 : t.tx),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (tree.loading.contains(path)) SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.2, color: t.t3)),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Shown before a side looks anywhere: this computer, or a host.
class _Picker extends StatefulWidget {
  const _Picker({super.key, required this.pane});
  final FilePane pane;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final pane = widget.pane;
    final q = _search.text.trim().toLowerCase();
    final all = [...core.library.hosts]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    bool matches(data.HostDto h) =>
        q.isEmpty || h.label.toLowerCase().contains(q) || h.address.toLowerCase().contains(q) || h.tags.any((tag) => tag.toLowerCase().contains(q));
    final hosts = all.where(matches).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
      children: [
        if (pane.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Text(pane.error!, style: t.small.copyWith(color: t.bad)),
          ),
        if (all.length > 6) ...[
          WField(
            controller: _search,
            hint: 'Search hosts',
            height: 30,
            radius: 8,
            leading: AppIcon(LucideIcons300.search, size: 14, color: t.t3),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
        ],
        _PlaceRow(icon: LucideIcons300.laptop, title: 'This computer', text: 'Files on this computer', onTap: pane.openLocal),
        for (final h in hosts)
          _PlaceRow(
            key: ValueKey(h.id),
            icon: LucideIcons300.server,
            host: h,
            title: h.label,
            text: '${core.library.userOf(h) ?? ''}${core.library.userOf(h) == null ? '' : '@'}${h.address}',
            onTap: () => pane.openHost(h),
          ),
        if (all.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
            child: Text('Add a host on the Hosts page to see its files here.', style: t.small),
          ),
      ],
    );
  }
}

class _PlaceRow extends StatelessWidget {
  const _PlaceRow({super.key, required this.icon, required this.title, required this.text, required this.onTap, this.host});
  final IconData icon;

  /// Shows this host's logo in place of [icon].
  final data.HostDto? host;
  final String title, text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Pressable(
      onTap: onTap,
      radius: 9,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        padding: const EdgeInsets.fromLTRB(8, 7, 10, 7),
        decoration: BoxDecoration(color: s.pressed ? t.f2 : (s.hovered ? t.f1 : Colors.transparent), borderRadius: rounded(9)),
        child: Row(
          children: [
            host == null ? GlyphTile(icon: icon, size: 30, iconSize: 15) : HostTile(host!, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t.body.copyWith(fontWeight: FontWeight.w500), maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(text, style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            AnimatedOpacity(
              duration: Motion.fast,
              curve: Motion.smooth,
              opacity: s.hovered ? 1 : 0,
              child: AppIcon(LucideIcons300.chevronRight, size: 14, color: t.t3),
            ),
          ],
        ),
      ),
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.6, color: t.t2)),
          const SizedBox(height: 12),
          ShimmerText(text, style: t.small),
        ],
      ),
    );
  }
}

enum _QueueTab { queued, failed, done }

/// The transfer queue under the two sides, as in FileZilla: what waits and
/// runs, what failed, and what is done. Hidden when there is nothing.
class _Queue extends StatefulWidget {
  const _Queue(this.files);
  final FilesModel files;

  @override
  State<_Queue> createState() => _QueueState();
}

class _QueueState extends State<_Queue> {
  _QueueTab _tab = _QueueTab.queued;
  double _h = 170;
  int _seen = 0;

  bool _in(Transfer x, _QueueTab tab) => switch (tab) {
    _QueueTab.queued => x.running,
    _QueueTab.failed => x.state == TransferState.failed || x.state == TransferState.stopped,
    _QueueTab.done => x.state == TransferState.done || x.state == TransferState.skipped,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final files = widget.files;
    return ListenableBuilder(
      listenable: files,
      builder: (context, _) {
        final all = files.transfers;
        // New copies bring the queue to the front.
        if (all.length > _seen && all.skip(_seen).any((x) => x.running)) _tab = _QueueTab.queued;
        _seen = all.length;
        final counts = {for (final tab in _QueueTab.values) tab: all.where((x) => _in(x, tab)).length};
        final list = all.where((x) => _in(x, _tab)).toList();
        final show = all.isNotEmpty || files.preparing > 0;
        final running = all.where((x) => x.state == TransferState.running).toList();
        final speed = running.fold<double>(0, (sum, x) => sum + x.speed);
        return AnimatedSize(
          duration: Motion.medium,
          curve: Motion.smooth,
          alignment: Alignment.topCenter,
          child: !show
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Dragged to make the queue taller or shorter.
                      MouseRegion(
                        cursor: SystemMouseCursors.resizeRow,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onVerticalDragUpdate: (d) => setState(() => _h = (_h - d.delta.dy).clamp(96.0, 420.0)),
                          child: const SizedBox(height: 10),
                        ),
                      ),
                      SizedBox(
                        height: _h,
                        child: WCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 330,
                                      child: Segmented(
                                        items: ['Queued ${counts[_QueueTab.queued]}', 'Failed ${counts[_QueueTab.failed]}', 'Done ${counts[_QueueTab.done]}'],
                                        index: _tab.index,
                                        onChanged: (i) => setState(() => _tab = _QueueTab.values[i]),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        [
                                          if (files.preparing > 0) 'Looking through folders…',
                                          if (running.isNotEmpty) '${running.length} copying${speed > 0 ? ' · ${sizeText(speed.round())}/s' : ''}',
                                        ].join('  ·  '),
                                        style: t.caption,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (_tab == _QueueTab.queued && counts[_QueueTab.queued]! > 0)
                                      WButton(label: 'Stop All', height: 24, onTap: files.stopAll),
                                    if (_tab == _QueueTab.failed && counts[_QueueTab.failed]! > 0) ...[
                                      WButton(label: 'Retry All', height: 24, onTap: files.retry),
                                      const SizedBox(width: 6),
                                      WButton(label: 'Clear', height: 24, onTap: () => files.clear(TransferState.failed)),
                                    ],
                                    if (_tab == _QueueTab.done && counts[_QueueTab.done]! > 0) WButton(label: 'Clear', height: 24, onTap: files.clearFinished),
                                  ],
                                ),
                              ),
                              const Hairline(),
                              Expanded(
                                child: list.isEmpty
                                    ? Center(
                                        child: Text(switch (_tab) {
                                          _QueueTab.queued => 'Nothing waiting',
                                          _QueueTab.failed => 'Nothing failed',
                                          _QueueTab.done => 'Nothing done yet',
                                        }, style: t.small),
                                      )
                                    : ListView.builder(
                                        padding: const EdgeInsets.symmetric(vertical: 3),
                                        itemExtent: 30,
                                        itemCount: list.length,
                                        itemBuilder: (context, i) => _TransferRow(key: ValueKey(list[i].id), job: list[i], files: files),
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _TransferRow extends StatefulWidget {
  const _TransferRow({super.key, required this.job, required this.files});
  final Transfer job;
  final FilesModel files;

  @override
  State<_TransferRow> createState() => _TransferRowState();
}

class _TransferRowState extends State<_TransferRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: widget.job,
      builder: (context, _) {
        final job = widget.job;
        final (IconData icon, String tip) = job.upload
            ? (LucideIcons300.arrowUp, 'Upload')
            : job.download
            ? (LucideIcons300.arrowDown, 'Download')
            : (LucideIcons300.arrowRight, 'Copy');
        final String status;
        Color color = t.t2;
        switch (job.state) {
          case TransferState.queued:
            status = 'Waiting';
          case TransferState.running:
            final left = job.secondsLeft;
            status =
                job.note ??
                [
                  '${(job.fraction * 100).floor()}%',
                  if (job.speed > 0) '${sizeText(job.speed.round())}/s',
                  if (left != null) '${durationText(left)} left',
                ].join(' · ');
          case TransferState.done:
            status = 'Done · ${sizeText(job.size)}';
          case TransferState.skipped:
            status = 'Skipped${job.note == null ? '' : ': ${job.note}'}';
          case TransferState.stopped:
            status = 'Stopped';
          case TransferState.failed:
            status = job.error ?? 'Failed';
            color = t.bad;
        }
        return MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
            child: Row(
              children: [
                Tooltip(message: tip, child: AppIcon(icon, size: 13, color: t.t2)),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Text(job.name, style: t.body.copyWith(fontSize: 12.5 * t.uiScale), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 10),
                // Where it goes: the side and the folder there.
                Expanded(
                  child: Text('${job.fromLabel}  →  ${job.toLabel}: ${job.dir}', style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 12),
                if (job.state == TransferState.running) ...[
                  SizedBox(
                    width: 110,
                    child: ClipRRect(
                      borderRadius: rounded(2),
                      child: LinearProgressIndicator(value: job.size <= 0 ? null : job.fraction, minHeight: 4, backgroundColor: t.f2, color: t.accent),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 300),
                  child: Text(status, style: t.caption.copyWith(color: color), textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 6),
                if (job.state == TransferState.failed || job.state == TransferState.stopped)
                  WIconButton(icon: LucideIcons300.rotateCcw, label: 'Try again', size: 22, iconSize: 12, onTap: () => widget.files.retry(job)),
                AnimatedOpacity(
                  duration: Motion.fast,
                  curve: Motion.smooth,
                  opacity: _hover || job.running ? 1 : 0,
                  child: WIconButton(
                    icon: LucideIcons300.x,
                    label: job.running ? 'Stop' : 'Remove from the list',
                    size: 22,
                    iconSize: 12,
                    onTap: () => widget.files.stop(job),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Asks for one file name. [enterLabel] adds a box to open what was made.
class _NameSheet extends StatefulWidget {
  const _NameSheet({required this.title, required this.action, required this.hint, required this.onDone, this.initial = '', this.enterLabel});
  final String title, action, hint, initial;
  final String? enterLabel;

  /// Returns what went wrong, or null when it worked.
  final Future<String?> Function(String name, bool enter) onDone;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> with SheetWork {
  late final _name = TextEditingController(text: widget.initial);
  bool _enter = false;

  @override
  void initState() {
    super.initState();
    // Picks the name without its ending, the part people change.
    final dot = widget.initial.lastIndexOf('.');
    _name.selection = TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : widget.initial.length);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _go() => run(() async {
    final name = _name.text.trim();
    if (!_validName(name)) throw StateError('Type a name without slashes.');
    final failed = await widget.onDone(name, _enter);
    if (failed != null) throw StateError(failed);
  });

  @override
  Widget build(BuildContext context) => SheetBody(
    title: widget.title,
    action: widget.action,
    onAction: _go,
    busy: busy,
    error: error,
    children: [
      formField(_name, hint: widget.hint, autofocus: true, onSubmitted: (_) => _go()),
      if (widget.enterLabel case final label?) ...[
        const SizedBox(height: 12),
        WCheck(value: _enter, label: label, onChanged: (v) => setState(() => _enter = v)),
      ],
    ],
  );
}
