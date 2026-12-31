import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Theme, ThemeData;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:re_editor/re_editor.dart';

import '../core/core.dart';
import '../features/editor/big_view.dart';
import '../features/editor/code_theme.dart';
import '../features/editor/editor_model.dart';
import '../platform/platform_info.dart' show monoFontFallback;
import '../src/rust/api/big.dart' as bg;
import '../src/rust/api/editor.dart' as ed;
import '../src/rust/api/files.dart' as files;
import '../theme/app_themes.dart';
import '../theme/tokens.dart';
import 'big_text.dart';
import 'file_way.dart';
import 'files_page.dart';
import 'icons.dart';
import 'look.dart';
import 'parts.dart';
import 'system.dart';

/// A file is held in memory only, so there is an end to it.
const _most = 200 * 1000 * 1000;

/// Something bigger shows how much of it is here while it comes.
const _mostUnseen = 1000 * 1000;

/// Colours take long on a long text.
const _mostInColour = 400 * 1000;

/// Reads a file of a server and shows it. It is never written to the phone.
Future<void> openInEditor(BuildContext context, FileWay way, files.FileEntry entry) async {
  final picture = pictures.contains(endingOf(entry.name));
  if (entry.size.toInt() > _most) {
    return core.notes.show('“${entry.name}” is ${howBig(entry.size.toInt())}. Up to 200 MB can be opened here.', bad: true);
  }
  if (!picture && ed.editorOpensOutside(path: entry.path)) {
    return core.notes.show('“${entry.name}” is not text, so it can’t be opened here.', bad: true);
  }
  unawaited(Navigator.of(context).push(pageOf<void>(over: true, (_) => picture ? _Picture(way, entry) : EditorPage(way, entry))));
}

/// The number the core knows the files of this session by.
Future<int> _disk(files.FileSession session) => ed.editorFilesDisk(session: session.id);

/// The colours the terminals have too.
Tokens _tokens(BuildContext context) {
  final dark = Look.of(context).dark, settings = core.settings;
  return Tokens.from(appThemeNamed(settings.text(dark ? 'darkTheme' : 'lightTheme'), dark: dark, looks: settings.lookThemes));
}

class EditorPage extends StatefulWidget {
  const EditorPage(this.way, this.entry, {super.key});
  final FileWay way;
  final files.FileEntry entry;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  EditorFile? _file;
  String? _problem;

  /// When the file was last changed, as far as this page knows.
  int? _changedAt;
  bool _saving = false;

  /// How much of a big file came so far, and what asks for that.
  final int _watch = ++_watches;
  static int _watches = 0;
  Timer? _looking;
  int _came = 0;

  FileWay get way => widget.way;
  files.FileEntry get entry => widget.entry;

  @override
  void initState() {
    super.initState();
    _changedAt = entry.modifiedAt;
    WidgetsBinding.instance.addPostFrameCallback((_) => _read());
  }

  @override
  void dispose() {
    _looking?.cancel();
    if (_file == null) ed.editorReadStop(watch: _watch);
    _file?.removeListener(_redraw);
    _file?.focus.removeListener(_redraw);
    _file?.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  Future<void> _read() async {
    if (_problem != null) setState(() => _problem = null);
    var asRoot = false;
    // From about a megabyte on, or with a very long line, it opens in the
    // editor made for big files, code too: a phone takes long to lay it out.
    Future<ed.FileDoc> read(files.FileSession session, files.AsRoot? root) async =>
        ed.editorRead(disk: await _disk(session), path: entry.path, kind: ed.TextKind.plain, sudo: root != null, password: root?.password, watch: _watch);
    if (entry.size.toInt() > _mostUnseen) {
      _looking = Timer.periodic(const Duration(milliseconds: 100), (_) {
        final came = ed.editorReadSoFar(watch: _watch);
        if (came != _came && mounted) setState(() => _came = came);
      });
    }
    final ed.FileDoc? doc;
    try {
      doc = await way.change(context, 'Could not open “${entry.name}”', (session, place, root) async {
        asRoot = root != null;
        return read(session, root);
      });
    } on Object catch (e) {
      if (mounted) setState(() => _problem = sayError(e));
      return;
    } finally {
      _looking?.cancel();
    }
    if (!mounted) {
      // It was closed while the last of it came.
      if (doc?.big case final big?) bg.bigClose(id: big);
      return;
    }
    if (doc == null) return Navigator.of(context).pop();
    final file = EditorFile(path: entry.path, disk: -1, place: way.host.label, text: doc.text, big: doc.big, asRoot: asRoot, scratch: false);
    if (doc.text.length > _mostInColour) file.lang = null;
    file.addListener(_redraw);
    file.focus.addListener(_redraw);
    setState(() => _file = file);
  }

  /// True when it is on the server now.
  Future<bool> _save() async {
    final file = _file;
    if (file == null || _saving) return false;
    setState(() => _saving = true);
    try {
      // Someone else may have changed it since it was opened here.
      final there = await way.run((session, place) => files.filesStat(place: place, path: entry.path)).catchError((Object _) => null);
      if (!mounted) return false;
      if (there != null && _changedAt != null && there.modifiedAt != null && there.modifiedAt != _changedAt) {
        final yes = await askSheet(
          context,
          title: 'It changed on the server',
          text: 'Someone or something changed “${entry.name}” after you opened it. Saving puts yours in its place.',
          yes: 'Save Mine Over It',
          no: 'Keep Editing',
          danger: true,
        );
        if (!yes || !mounted) return false;
      }
      final big = file.bigDoc?.id;
      final lines = file.code.codeLines;
      final text = big == null ? await file.withEndings(file.code.text) : '';
      if (!mounted) return false;
      final done = await way.change(context, 'Could not save “${entry.name}”', (session, place, root) async {
        final disk = await _disk(session), sudo = root != null;
        // The core has a big file's text already.
        await (big == null
            ? ed.editorWrite(disk: disk, path: entry.path, text: text, sudo: sudo, password: root?.password)
            : bg.bigSave(id: big, disk: disk, path: entry.path, sudo: sudo, password: root?.password));
        final now = await files.filesStat(place: place, path: entry.path).catchError((Object _) => null);
        return (now?.modifiedAt,);
      });
      if (done == null || !mounted) return false;
      _changedAt = done.$1;
      big == null ? file.markSaved(lines, written: text) : file.markBigSaved();
      unawaited(HapticFeedback.lightImpact());
      final cut = entry.path.lastIndexOf('/');
      way.tell(cut <= 0 ? '/' : entry.path.substring(0, cut));
      return true;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _close() async {
    if (_file?.dirty ?? false) {
      final what = await showSheetOf<String>(context, (context) {
        final l = Look.of(context);
        void say(String what) => Navigator.of(context).pop(what);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Save “${entry.name}”?',
              textAlign: TextAlign.center,
              style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
            ),
            const SizedBox(height: 4),
            Text('What you changed is not on the server yet.', textAlign: TextAlign.center, style: sys(16, l.t2, line: 21)),
            const SizedBox(height: 14),
            SolidButton('Save', main: true, onTap: () => say('save')),
            const SizedBox(height: 8),
            SolidButton('Close Without Saving', onTap: () => say('drop')),
            const SizedBox(height: 8),
            SolidButton('Keep Editing', onTap: () => say('stay')),
          ],
        );
      });
      if (what == null || what == 'stay' || !mounted) return;
      if (what == 'save' && !await _save()) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _type(String text) {
    unawaited(HapticFeedback.selectionClick());
    final file = _file;
    file?.bigDoc == null ? file?.code.replaceSelection(text) : file!.bigDoc!.insert(text, typed: true);
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final media = MediaQuery.of(context);
    final t = _tokens(context);
    final file = _file;
    final ground = t.theme.background;
    final keyboard = media.viewInsets.bottom;
    final keys = keyboard > 0 && (file?.focus.hasFocus ?? false);
    final mode = file?.lang?.mode;
    final size = phoneChoices.textSize;
    final ink = t.theme.foreground;
    final numbers = mono(size - 1, ink.withValues(alpha: .5), line: size * 1.6);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_close());
      },
      child: Ground(
        color: ground,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              top: media.padding.top + 50,
              bottom: keyboard + (keys ? 68 : 0),
              child: file == null
                  ? Center(
                      child: _problem == null
                          ? _Coming(_came, entry.size.toInt())
                          : Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              child: Text(sentence(_problem!), textAlign: TextAlign.center, style: sys(16, l.t2, line: 21)),
                            ),
                    )
                  : file.big
                  ? BigText(
                      file: file,
                      under: keys ? 10 : media.padding.bottom + 40,
                      look: BigLook(
                        text: mono(size, ink, line: size * 1.6),
                        number: numbers,
                        numberNow: ink.withValues(alpha: .8),
                        line: ink.withValues(alpha: .06),
                        selection: l.main.withValues(alpha: l.dark ? .45 : .25),
                        hit: l.main.withValues(alpha: .3),
                        caret: l.blue,
                        thumb: ink.withValues(alpha: .4),
                        json: file.isJson ? syntaxTheme(t) : null,
                      ),
                    )
                  : Theme(
                      // The keyboard takes its dark or light from here.
                      data: ThemeData(brightness: l.dark ? Brightness.dark : Brightness.light),
                      child: CodeEditor(
                        controller: file.code,
                        scrollController: file.scroll,
                        focusNode: file.focus,
                        autofocus: false,
                        wordWrap: true,
                        padding: EdgeInsets.fromLTRB(2, 6, 10, keys ? 10 : media.padding.bottom + 40),
                        toolbarController: MobileSelectionToolbarController(builder: _menu),
                        style: CodeEditorStyle(
                          fontSize: size,
                          fontFamily: 'JetBrains Mono',
                          fontFamilyFallback: monoFontFallback,
                          fontHeight: 1.6,
                          textColor: ink,
                          backgroundColor: const Color(0x00000000),
                          selectionColor: l.main.withValues(alpha: l.dark ? .45 : .25),
                          cursorColor: l.blue,
                          cursorWidth: 2,
                          cursorLineColor: ink.withValues(alpha: .06),
                          codeTheme: mode == null
                              ? null
                              : CodeHighlightTheme(
                                  languages: {file.lang!.id: CodeHighlightThemeMode(mode: mode)},
                                  theme: syntaxTheme(t),
                                ),
                        ),
                        indicatorBuilder: (context, editing, chunks, notifier) => Padding(
                          padding: const EdgeInsets.only(left: 6, right: 6),
                          child: DefaultCodeLineNumber(
                            controller: editing,
                            notifier: notifier,
                            textStyle: numbers,
                            focusedTextStyle: numbers.copyWith(color: ink.withValues(alpha: .8)),
                            minNumberCount: 3,
                          ),
                        ),
                      ),
                    ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: media.padding.top + 50,
              child: ColoredBox(color: ground),
            ),
            Positioned(
              top: media.padding.top + 2,
              left: 12,
              right: 12,
              child: TopBar(
                title: entry.name,
                sub: '${way.host.label}${file?.dirty ?? false ? ' · not saved' : ''}${file?.asRoot ?? false ? ' · as root' : ''}',
                close: true,
                onBack: () => unawaited(_close()),
                end: CodeEditorTapRegion(
                  child: SolidButton('Save', main: true, round: true, height: 44, busy: _saving, onTap: file?.dirty ?? false ? () => unawaited(_save()) : null),
                ),
              ),
            ),
            if (keys)
              Positioned(
                left: 8,
                right: 8,
                bottom: keyboard + 6,
                // A tap here is still a tap in the editor: the keyboard stays.
                child: CodeEditorTapRegion(child: _Keys(file!, onType: _type)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _menu({
    required BuildContext context,
    required TextSelectionToolbarAnchors anchors,
    required CodeLineEditingController controller,
    required VoidCallback onDismiss,
    required VoidCallback onRefresh,
  }) {
    ContextMenuButtonItem item(ContextMenuButtonType type, VoidCallback does) => ContextMenuButtonItem(
      type: type,
      onPressed: () {
        does();
        onDismiss();
      },
    );
    final some = !controller.selection.isCollapsed;
    return CupertinoAdaptiveTextSelectionToolbar.buttonItems(
      anchors: anchors,
      buttonItems: [
        if (some) item(ContextMenuButtonType.cut, controller.cut),
        if (some) item(ContextMenuButtonType.copy, () => unawaited(controller.copy())),
        item(ContextMenuButtonType.paste, controller.paste),
        ContextMenuButtonItem(
          type: ContextMenuButtonType.selectAll,
          onPressed: () {
            controller.selectAll();
            onRefresh();
          },
        ),
      ],
    );
  }
}

/// How much of a file is here. A small one is here before that says much.
class _Coming extends StatelessWidget {
  const _Coming(this.came, this.size);
  final int came, size;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    if (size <= _mostUnseen) return const Spinner(size: 28);
    final part = (came / size).clamp(0.0, 1.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 180,
          height: 6,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: ColoredBox(
              color: l.key,
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: part,
                child: ColoredBox(color: l.main),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        // Digits of one width, so the words don't shake.
        Text(
          part < 1 ? '${howBig(came)} of ${howBig(size)}' : 'Opening…',
          style: sys(15, l.t2, line: 20).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ],
    );
  }
}

/// The keys code needs and a phone's keyboard hides.
class _Keys extends StatelessWidget {
  const _Keys(this.file, {required this.onType});
  final EditorFile file;
  final ValueChanged<String> onType;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    Widget key(String says, Widget face, VoidCallback? onTap) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Tap(
        label: says,
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: l.key,
            shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(14)),
          ),
          child: ExcludeSemantics(child: face),
        ),
      ),
    );
    Widget sign(PhIcon icon) => Ph(icon, size: 19, color: l.tx);
    Widget letter(String face) => Text(
      face,
      textScaler: TextScaler.noScaling,
      style: mono(face.length > 1 ? 13 : 17, l.tx, weight: FontWeight.w500, line: 22),
    );
    final code = file.code, big = file.bigDoc;
    final VoidCallback? undo, redo;
    final VoidCallback tab;
    final ValueChanged<AxisDirection> move;
    if (big == null) {
      undo = code.canUndo ? code.undo : null;
      redo = code.canRedo ? code.redo : null;
      tab = code.applyIndent;
      move = code.moveCursor;
    } else {
      undo = big.state.canUndo ? big.undo : null;
      redo = big.state.canRedo ? big.redo : null;
      tab = () => big.insert('\t');
      move = (to) => big.move(to == AxisDirection.left ? bg.BigMove.left : bg.BigMove.right);
    }
    return Glass(
      radius: 24,
      child: SizedBox(
        height: 56,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(6, 6, 2, 6),
          children: [
            key('Undo', sign(PhIcon.arrowUUpLeft), undo),
            key('Redo', sign(PhIcon.arrowUUpRight), redo),
            key('Tab', letter('tab'), tab),
            key('Left', sign(PhIcon.caretLeft), () => move(AxisDirection.left)),
            key('Right', sign(PhIcon.caretRight), () => move(AxisDirection.right)),
            for (final (face, says) in const [
              ('{', 'Open brace'),
              ('}', 'Close brace'),
              (';', 'Semicolon'),
              ('/', 'Slash'),
              ('=', 'Equals'),
              ('"', 'Quote'),
              ("'", 'Single quote'),
              ('(', 'Open bracket'),
              (')', 'Close bracket'),
              ('[', 'Open square bracket'),
              (']', 'Close square bracket'),
              (r'$', 'Dollar'),
              ('#', 'Hash'),
              ('_', 'Underscore'),
              ('<', 'Less than'),
              ('>', 'Greater than'),
              ('|', 'Pipe'),
              (r'\', 'Backslash'),
            ])
              key(says, letter(face), () => onType(face)),
            key('Hide the keyboard', sign(PhIcon.keyboard), file.focus.unfocus),
          ],
        ),
      ),
    );
  }
}

/// A picture on a server, to look at.
class _Picture extends StatefulWidget {
  const _Picture(this.way, this.entry);
  final FileWay way;
  final files.FileEntry entry;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  ed.MdImage? _picture;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    try {
      final got = await widget.way.run((session, place) async => ed.editorMdImage(disk: await _disk(session), path: widget.entry.path));
      if (mounted) setState(() => got == null ? _problem = 'This picture can’t be shown.' : _picture = got);
    } on Object catch (e) {
      if (mounted) setState(() => _problem = sayError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final picture = _picture;
    Widget words(String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Text(sentence(text), textAlign: TextAlign.center, style: sys(16, l.t2, line: 21)),
    );
    return Ground(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: _problem != null
                ? words(_problem!)
                : picture == null
                ? const Spinner(size: 28)
                : InteractiveViewer(
                    maxScale: 8,
                    child: SizedBox.expand(
                      child: picture.drawn
                          ? SvgPicture.memory(picture.bytes)
                          : Image.memory(picture.bytes, errorBuilder: (_, _, _) => Center(child: words('This picture can’t be shown.'))),
                    ),
                  ),
          ),
          const TopFade(),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 2,
            left: 12,
            right: 12,
            child: TopBar(title: widget.entry.name, sub: '${widget.way.host.label} · ${howBig(widget.entry.size.toInt())}', close: true),
          ),
        ],
      ),
    );
  }
}
