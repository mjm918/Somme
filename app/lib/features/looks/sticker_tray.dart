import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show confirm;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/pressable.dart';
import '../../widgets/stickers.dart';
import 'looks.dart';

/// Takes pictures in, to use as stickers or behind the window. A copy goes
/// in Somme's own folder on this computer.
Future<void> addOwnPictures(List<String> paths, {bool place = true}) async {
  for (final path in paths.take(20)) {
    try {
      final name = await ownPictures.add(path);
      if (place && paths.length == 1) addSticker(name);
    } on Object catch (e) {
      core.notes.show(e is String ? e : sayError(e), bad: true);
    }
  }
}

Future<void> pickOwnPictures() async {
  final files = await picker.openFiles(
    acceptedTypeGroups: [const picker.XTypeGroup(label: 'Pictures', extensions: OwnPictures.kinds)],
    confirmButtonText: 'Add',
  );
  await addOwnPictures([for (final file in files) file.path]);
}

/// Every sticker, by kind, and the user's own pictures first. A click puts
/// one on the window.
class StickerTray extends StatefulWidget {
  const StickerTray({super.key});

  @override
  State<StickerTray> createState() => _StickerTrayState();
}

class _StickerTrayState extends State<StickerTray> {
  final _find = TextEditingController();
  bool _dropOver = false;

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return DropTarget(
      onDragEntered: (_) => setState(() => _dropOver = true),
      onDragExited: (_) => setState(() => _dropOver = false),
      onDragDone: (drop) {
        setState(() => _dropOver = false);
        addOwnPictures([for (final file in drop.files) file.path]);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: WField(
              controller: _find,
              hint: 'Find a sticker',
              radius: 10,
              height: 30,
              fontSize: 12.5,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              leading: AppIcon(LucideIcons300.search, size: 13, color: t.t3),
              onChanged: (_) => setState(() {}),
            ),
          ),
          Expanded(
            child: ListenableBuilder(listenable: ownPictures, builder: (context, _) => _list(t)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: WButton(
              label: _dropOver ? 'Drop It Here' : 'Add Your Picture…',
              icon: LucideIcons300.imagePlus,
              primary: true,
              expand: true,
              height: 30,
              onTap: pickOwnPictures,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 12, 10),
            child: Text('PNG, JPEG, WebP or GIF, also by dropping it here. Drag a sticker in the window to move it.', style: t.caption),
          ),
        ],
      ),
    );
  }

  Widget _list(Tokens t) {
    final words = _find.text.trim().toLowerCase();
    bool fits(String name, String kind) => words.isEmpty || name.contains(words) || kind.toLowerCase().contains(words);
    final own = [
      for (final name in ownPictures.names.reversed)
        if (fits(name, 'your pictures')) name,
    ];
    final kinds = {
      for (final MapEntry(key: kind, value: names) in stickerKinds.entries)
        kind: [
          for (final name in names)
            if (fits(name, kind)) name,
        ],
    }..removeWhere((_, names) => names.isEmpty);
    if (own.isEmpty && kinds.isEmpty) {
      return Center(child: Text('No sticker by that name', style: t.small));
    }
    return CustomScrollView(
      slivers: [
        if (own.isNotEmpty) ..._kind(t, 'Your pictures', own, mine: true),
        for (final MapEntry(key: kind, value: names) in kinds.entries) ..._kind(t, kind, names),
        const SliverPadding(padding: EdgeInsets.only(bottom: 6)),
      ],
    );
  }

  List<Widget> _kind(Tokens t, String kind, List<String> names, {bool mine = false}) => [
    SliverPadding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 5),
      sliver: SliverToBoxAdapter(child: Text(kind, style: t.captionStrong)),
    ),
    SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 9),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 5, mainAxisExtent: 54),
        delegate: SliverChildBuilderDelegate(
          (context, index) => _Tile(key: ValueKey(names[index]), name: names[index], mine: mine),
          childCount: names.length,
        ),
      ),
    ),
  ];
}

class _Tile extends StatefulWidget {
  const _Tile({super.key, required this.name, required this.mine});
  final String name;
  final bool mine;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  bool _over = false;

  Future<void> _delete() async {
    final yes = await confirm(
      context,
      title: 'Delete “${widget.name}” from Somme?',
      text: 'Looks that use it will show nothing in its place. The file it came from stays.',
      action: 'Delete',
    );
    if (!yes) return;
    try {
      await ownPictures.remove(widget.name);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: Tooltip(
        message: widget.name,
        waitDuration: const Duration(milliseconds: 600),
        child: Stack(
          children: [
            Positioned.fill(
              child: Pressable(
                onTap: () => addSticker(widget.name),
                radius: 9,
                label: 'Add ${widget.name}',
                builder: (context, s) => Container(
                  decoration: BoxDecoration(color: s.hovered ? t.f2 : null, borderRadius: rounded(9)),
                  alignment: Alignment.center,
                  // They stand still until the pointer is on one.
                  child: TickerMode(enabled: _over && Motion.moves(context), child: StickerPicture(widget.name, size: 40)),
                ),
              ),
            ),
            if (widget.mine && _over)
              Positioned(
                right: 0,
                top: 0,
                child: WIconButton(icon: LucideIcons300.trash2, label: 'Delete this picture', size: 20, iconSize: 11, onTap: _delete),
              ),
          ],
        ),
      ),
    );
  }
}
