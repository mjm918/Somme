import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/files.dart' as files;
import 'editor_page.dart';
import 'file_way.dart';
import 'icons.dart';
import 'look.dart';
import 'parts.dart';

/// Opens a server's files, beginning in the folder it starts in.
void openFiles(BuildContext context, data.HostDto host, {String? at}) => unawaited(Navigator.of(context).push(pageOf<void>((_) => _FilesOf(host, at: at))));

/// Holds the way to the files for as long as any of their pages is open.
class _FilesOf extends StatefulWidget {
  const _FilesOf(this.host, {this.at});
  final data.HostDto host;
  final String? at;

  @override
  State<_FilesOf> createState() => _FilesOfState();
}

class _FilesOfState extends State<_FilesOf> {
  late final _way = FileWay(widget.host);

  @override
  void dispose() {
    _way.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FolderPage(_way, widget.at);
}

String _nameOf(String path) => path.split('/').where((part) => part.isNotEmpty).lastOrNull ?? '/';

/// One folder on a server.
class FolderPage extends StatefulWidget {
  const FolderPage(this.way, this.path, {super.key});
  final FileWay way;

  /// Null for the one the server starts in.
  final String? path;

  @override
  State<FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<FolderPage> {
  late String? _path = widget.path;
  List<files.FileEntry>? _all;
  String? _problem;
  bool _reading = false;
  bool _finding = false;
  final _find = TextEditingController();
  final _crumbs = ScrollController();

  FileWay get way => widget.way;

  @override
  void initState() {
    super.initState();
    way.changed.addListener(_somethingChanged);
    _find.addListener(_redraw);
    unawaited(_read());
  }

  @override
  void dispose() {
    way.changed.removeListener(_somethingChanged);
    _find.dispose();
    _crumbs.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _somethingChanged() {
    if (way.changed.value.$1 == _path) unawaited(_read());
  }

  Future<void> _read() async {
    if (_reading) return;
    setState(() {
      _reading = true;
      _problem = null;
    });
    try {
      final (path, got) = await way.run((session, place) async {
        final path = _path ?? session.home;
        return (path, await files.filesList(place: place, path: path));
      });
      if (!mounted) return;
      setState(() {
        _path = path;
        _all = got;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_crumbs.hasClients) _crumbs.jumpTo(_crumbs.position.maxScrollExtent);
      });
    } on Object catch (e) {
      if (mounted) setState(() => _problem = sayError(e));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  void _open(files.FileEntry entry) {
    if (entry.isDir) {
      unawaited(Navigator.of(context).push(pageOf<void>((_) => FolderPage(way, entry.path))));
    } else {
      unawaited(openInEditor(context, way, entry));
    }
  }

  /// Goes to a folder on the way here. It may be on the pages below.
  void _to(String path) => unawaited(Navigator.of(context).push(pageOf<void>((_) => FolderPage(way, path))));

  String _in(files.Place place, String name) => files.filesJoin(place: place, dir: _path!, name: name);

  bool _taken(String name) => _all?.any((entry) => entry.name == name) ?? false;

  Future<void> _make({required bool folder}) async {
    final name = await askText(
      context,
      title: folder ? 'New Folder' : 'New File',
      text: 'In ${_nameOf(_path!)}',
      hint: folder ? 'Name' : 'name.txt',
      yes: folder ? 'Make Folder' : 'Make File',
    );
    if (name == null || !mounted) return;
    final made = await way.change(context, 'Could not make “$name”', (session, place, root) async {
      final path = _in(place, name);
      folder ? await files.filesMkdir(place: place, path: path, asRoot: root) : await files.filesCreate(place: place, path: path, asRoot: root);
      return path;
    });
    if (made == null || !mounted) return;
    await _read();
    // A new file is made to write in it.
    final entry = _all?.where((entry) => entry.path == made).firstOrNull;
    if (entry != null && mounted && !folder) _open(entry);
  }

  Future<void> _rename(files.FileEntry entry) async {
    final name = await askText(context, title: 'Rename', text: entry.name, start: entry.name, pickName: !entry.isDir, yes: 'Rename');
    if (name == null || name == entry.name || !mounted) return;
    final done = await way.change(context, 'Could not rename “${entry.name}”', (session, place, root) async {
      await files.filesRename(place: place, from: entry.path, to: _in(place, name), asRoot: root);
      return true;
    });
    if (done ?? false) unawaited(_read());
  }

  Future<void> _delete(files.FileEntry entry) async {
    final yes = await askSheet(
      context,
      title: 'Delete “${entry.name}”?',
      text: entry.isDir && !entry.isSymlink
          ? 'Everything in this folder goes too. A server has no Trash, so it can’t be brought back.'
          : 'A server has no Trash, so it can’t be brought back.',
      yes: 'Delete',
      danger: true,
    );
    if (!yes || !mounted) return;
    final done = await way.change(context, 'Could not delete “${entry.name}”', (session, place, root) async {
      await files.filesRemove(place: place, entry: entry, asRoot: root);
      return true;
    });
    if (done ?? false) {
      if (way.copied?.path == entry.path) way.copied = null;
      unawaited(_read());
    }
  }

  Future<void> _paste() async {
    final from = way.copied!;
    // Beside itself, or next to one with its name, a copy gets a name of its own.
    var name = from.name;
    final dot = from.isDir ? -1 : name.lastIndexOf('.');
    final (stem, ending) = dot > 0 ? (name.substring(0, dot), name.substring(dot)) : (name, '');
    for (var i = 1; _taken(name); i++) {
      name = '$stem copy${i == 1 ? '' : ' $i'}$ending';
    }
    core.notes.show('Copying “${from.name}”');
    final done = await way.change(context, 'Could not copy “${from.name}”', (session, place, root) async {
      await files.filesCopy(place: place, from: from.path, to: _in(place, name), asRoot: root);
      return true;
    });
    if (done ?? false) {
      core.notes.show(name == from.name ? '“$name” is here now' : 'Copied as “$name”');
      unawaited(_read());
    }
  }

  void _menuOf(BuildContext at, files.FileEntry entry) {
    unawaited(HapticFeedback.mediumImpact());
    unawaited(
      showMenuOf(at, title: entry.name, [
        MenuChoice('Rename', PhIcon.pencilSimple, () => unawaited(_rename(entry))),
        if (way.copies) MenuChoice('Copy', PhIcon.copy, () => way.copied = entry),
        MenuChoice('Copy Its Path', PhIcon.textT, () {
          unawaited(Clipboard.setData(ClipboardData(text: entry.path)));
          core.notes.show('Path copied');
        }),
        MenuChoice('Delete', PhIcon.trash, () => unawaited(_delete(entry)), danger: true),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final safe = MediaQuery.paddingOf(context), keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final path = _path;
    final wanted = _finding ? _find.text.trim().toLowerCase() : '';
    final shown = [
      for (final entry in _all ?? const <files.FileEntry>[])
        if (wanted.isEmpty || entry.name.toLowerCase().contains(wanted)) entry,
    ];
    return Ground(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Pull(
            onPull: _read,
            under: safe.top + 48,
            child: CustomScrollView(
              physics: listPhysics,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(padding: EdgeInsets.only(top: safe.top + 48)),
                if (!you) CupertinoSliverRefreshControl(onRefresh: _read),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 44,
                    child: path == null ? null : _Crumbs(way.host.label, path, controller: _crumbs, onTo: _to),
                  ),
                ),
                if (_problem != null)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    sliver: SliverToBoxAdapter(
                      child: NothingYet(
                        PhIcon.plugs,
                        'Could not open this folder',
                        sentence(_problem!),
                        action: 'Try Again',
                        onAction: () => unawaited(_read()),
                      ),
                    ),
                  )
                else if (_all == null)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    sliver: SliverToBoxAdapter(
                      child: RowCard([ListRow(icon: PhIcon.folder, title: 'Opening', sub: way.host.label, end: const Spinner())]),
                    ),
                  )
                else if (shown.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 40, 24, 0),
                      child: Text(
                        wanted.isEmpty ? 'This folder is empty.' : 'Nothing here is called “${_find.text.trim()}”.',
                        textAlign: TextAlign.center,
                        style: sys(16, l.t2, line: 21),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    sliver: DecoratedSliver(
                      decoration: you
                          ? const BoxDecoration()
                          : ShapeDecoration(
                              color: l.card,
                              shape: RoundedSuperellipseBorder(
                                borderRadius: BorderRadius.circular(22),
                                side: BorderSide(color: l.rim, width: .5),
                              ),
                            ),
                      sliver: SliverPadding(
                        padding: EdgeInsets.symmetric(vertical: you ? 0 : 4),
                        sliver: SliverList.builder(
                          itemCount: shown.length,
                          itemBuilder: (context, i) => RowPlace(
                            key: ValueKey(shown[i].path),
                            first: i == 0,
                            last: i == shown.length - 1,
                            child: _FileRow(shown[i], onTap: () => _open(shown[i]), onMenu: (at) => _menuOf(at, shown[i])),
                          ),
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(34, 18, 34, (keyboard > 0 ? keyboard : safe.bottom) + (_finding ? 84 : 28)),
                    child: _all == null
                        ? null
                        : Text(
                            'Files stay on the server. Hold one to rename${way.copies ? ', copy' : ''} or delete it.',
                            textAlign: TextAlign.center,
                            style: sys(14, l.t2, line: 19),
                          ),
                  ),
                ),
              ],
            ),
          ),
          const TopFade(),
          Positioned(
            top: safe.top + (you ? 6 : 2),
            left: you ? 4 : 12,
            right: you ? 4 : 12,
            child: TopBar(
              title: path == null ? 'Files' : _nameOf(path),
              sub: way.host.label,
              end: ListenableBuilder(
                listenable: way,
                builder: (at, _) => ButtonPair([
                  (PhIcon.magnifyingGlass, 'Find in this folder', _all == null ? null : () => setState(() => _finding = true)),
                  (
                    PhIcon.plus,
                    'New file or folder',
                    _all == null
                        ? null
                        : () => unawaited(
                            showMenuOf(at, [
                              MenuChoice('New File', PhIcon.filePlus, () => unawaited(_make(folder: false))),
                              MenuChoice('New Folder', PhIcon.folderPlus, () => unawaited(_make(folder: true))),
                              if (way.copied case final copied?) MenuChoice('Paste “${copied.name}” Here', PhIcon.clipboard, () => unawaited(_paste())),
                            ]),
                          ),
                  ),
                ]),
              ),
            ),
          ),
          if (_finding)
            Positioned(
              left: 12,
              right: 12,
              bottom: keyboard > 0 ? keyboard + 8 : safe.bottom + 6,
              child: FindBar(
                controller: _find,
                hint: 'Find in ${path == null ? 'this folder' : _nameOf(path)}',
                onClose: () => setState(() {
                  _finding = false;
                  _find.clear();
                }),
              ),
            ),
        ],
      ),
    );
  }
}

/// The folders on the way to this one.
class _Crumbs extends StatelessWidget {
  const _Crumbs(this.host, this.path, {required this.controller, required this.onTo});
  final String host, path;
  final ScrollController controller;
  final ValueChanged<String> onTo;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final parts = path.split('/').where((part) => part.isNotEmpty).toList();
    Widget part(String name, String? to) => Tap(
      onTap: to == null ? () {} : () => onTo(to),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Text(name, style: sys(15, to == null ? l.tx : l.t2, weight: to == null ? FontWeight.w500 : FontWeight.w400, line: 20)),
      ),
    );
    return Semantics(
      label: 'Folder',
      container: true,
      child: ListView(
        controller: controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          part(host, parts.isEmpty ? null : '/'),
          for (final (i, name) in parts.indexed) ...[
            Center(child: Ph(PhIcon.caretRight, size: 11, color: l.t2)),
            part(name, i == parts.length - 1 ? null : '/${parts.take(i + 1).join('/')}'),
          ],
        ],
      ),
    );
  }
}

const _code = {
  'c', 'cc', 'cpp', 'cs', 'css', 'dart', 'go', 'h', 'hpp', 'html', 'java', 'js', 'json', 'jsx', 'kt', 'lua', 'php', 'pl', 'py', 'rb', 'rs', 'scss', 'sh', //
  'sql', 'swift', 'toml', 'ts', 'tsx', 'vue', 'xml', 'yaml', 'yml', 'zig', 'conf', 'ini', 'service', 'env',
};
const pictures = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg'};

String endingOf(String name) => name.contains('.') ? name.split('.').last.toLowerCase() : '';

PhIcon fileIcon(files.FileEntry entry) {
  if (entry.isDir) return PhIcon.folder;
  final ending = endingOf(entry.name);
  if (pictures.contains(ending)) return PhIcon.image;
  if (_code.contains(ending)) return PhIcon.fileCode;
  return PhIcon.fileText;
}

class _FileRow extends StatelessWidget {
  const _FileRow(this.entry, {required this.onTap, required this.onMenu});
  final files.FileEntry entry;
  final VoidCallback onTap;
  final ValueChanged<BuildContext> onMenu;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final changed = entry.modifiedAt;
    final sub = [
      if (entry.isSymlink) 'A link',
      if (!entry.isDir) howBig(entry.size.toInt()),
      if (changed != null && changed > 0) entry.isDir && !entry.isSymlink ? whenWasAlone(changed) : whenWas(changed),
    ].join(' · ');
    return Tap(
      onTap: onTap,
      onLong: () => onMenu(context),
      scale: .985,
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.fromLTRB(11, 7, 11, 7),
        child: Row(
          children: [
            SizedBox(
              width: 34,
              child: Center(child: Ph(fileIcon(entry), size: 27, color: entry.isDir ? l.blue : l.t2)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sys(17, l.tx, weight: FontWeight.w500, line: 22),
                  ),
                  if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: sys(14, l.t2, line: 18)),
                ],
              ),
            ),
            if (entry.isDir) ...[const SizedBox(width: 8), Ph(PhIcon.caretRight, size: 15, color: l.t2)],
          ],
        ),
      ),
    );
  }
}

/// A field on glass over the keyboard, to find something, and its way out.
class FindBar extends StatelessWidget {
  const FindBar({super.key, required this.controller, required this.hint, required this.onClose, this.onDone, this.focus});
  final TextEditingController controller;
  final String hint;
  final VoidCallback onClose;
  final VoidCallback? onDone;
  final FocusNode? focus;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Row(
      children: [
        Expanded(
          child: Glass(
            radius: 23,
            child: SizedBox(
              height: 46,
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Ph(PhIcon.magnifyingGlass, size: 19, color: l.t2),
                  Expanded(
                    child: CupertinoTextField(
                      controller: controller,
                      focusNode: focus,
                      autofocus: true,
                      decoration: const BoxDecoration(),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                      style: sys(17, l.tx, line: 22),
                      placeholder: hint,
                      placeholderStyle: sys(17, l.t2, line: 22),
                      cursorColor: l.blue,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      keyboardAppearance: l.dark ? Brightness.dark : Brightness.light,
                      textInputAction: TextInputAction.search,
                      clearButtonMode: OverlayVisibilityMode.never,
                      onEditingComplete: () {},
                      onSubmitted: (_) => onDone?.call(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Tap(
          label: 'Close search',
          onTap: onClose,
          scale: .92,
          child: Glass(
            radius: 23,
            child: SizedBox.square(
              dimension: 46,
              child: Center(child: Ph(PhIcon.x, size: 20, color: l.tx)),
            ),
          ),
        ),
      ],
    );
  }
}
