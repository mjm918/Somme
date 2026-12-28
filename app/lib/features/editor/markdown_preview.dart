import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:re_editor/re_editor.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/editor.dart' as ed;
import '../../theme/tokens.dart';
import '../../widgets/markdown_text.dart';
import '../../widgets/picture.dart';
import 'editor_model.dart';

/// A place in a text: its line and how far into the line, both from 0.
typedef _Spot = ({int line, int column});

/// Where `offset` is in `text`, whose lines end with `\n`.
_Spot _spotOf(String text, int offset) {
  var line = 0, start = 0;
  for (var at = text.indexOf('\n'); at >= 0 && at < offset; at = text.indexOf('\n', at + 1)) {
    line++;
    start = at + 1;
  }
  return (line: line, column: offset - start);
}

/// The block being edited: its Markdown in a text box, and where that text
/// is in the file as it changes.
class _Editing {
  _Editing(this.start, this.end, String text) : controller = TextEditingController(text: text), last = text;

  int start, end;
  String last;
  final TextEditingController controller;
  final focus = FocusNode(debugLabel: 'markdown block');

  void dispose() {
    controller.dispose();
    focus.dispose();
  }
}

/// The Markdown preview, which is also an editor: clicking a block turns it
/// back into its Markdown, and every change goes straight into the file.
/// Mermaid diagrams are drawn, and images load from the web, from this
/// computer, or from the server the file is on.
class MarkdownPreview extends StatefulWidget {
  const MarkdownPreview({super.key, required this.file});
  final EditorFile file;

  @override
  State<MarkdownPreview> createState() => _MarkdownPreviewState();
}

class _MarkdownPreviewState extends State<MarkdownPreview> {
  EditorFile get _file => widget.file;

  /// The blocks, the text they were read from, and where the block being
  /// edited was in that text.
  ed.MdDoc? _doc;
  String _docText = '';
  (int, int)? _docEdit;

  _Editing? _editing;
  CodeLines? _seen;
  int _run = 0;
  final _scroll = ScrollController();

  /// Pictures and diagrams asked for once, by what names them.
  final Map<String, Future<Uint8List?>> _files = {};
  final Map<String, bool> _drawn = {};
  final Map<(String, bool), Future<ed.MdDiagram>> _diagrams = {};

  /// The file's text with every line ending as `\n`, which is how the
  /// places of its blocks are counted.
  String get _text => _file.code.codeLines.asString(TextLineBreak.lf);

  @override
  void initState() {
    super.initState();
    _file.code.addListener(_changed);
    _parse();
  }

  @override
  void didUpdateWidget(MarkdownPreview old) {
    super.didUpdateWidget(old);
    if (old.file == widget.file) return;
    old.file.code.removeListener(_changed);
    _stop();
    widget.file.code.addListener(_changed);
    _parse();
  }

  @override
  void dispose() {
    _run++;
    _file.code.removeListener(_changed);
    _editing?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    // The cursor moved, the text did not.
    if (identical(_file.code.codeLines, _seen)) return;
    _parse();
  }

  Future<void> _parse() async {
    _seen = _file.code.codeLines;
    final run = ++_run;
    final text = _text;
    final ed.MdDoc doc;
    try {
      doc = await ed.editorMdParse(text: text);
    } on Object {
      return;
    }
    if (!mounted || run != _run) return;
    // Pictures of diagrams no longer in the text go: typing in a diagram
    // makes a new one with each change.
    final shown = {
      for (final block in doc.blocks)
        if (block.kind == ed.MdKind.mermaid) block.text,
    };
    _diagrams.removeWhere((key, _) => !shown.contains(key.$1));
    setState(() {
      _doc = doc;
      _docText = text;
      // No change came since, so the box is where it says it is.
      _docEdit = _editing == null ? null : (_editing!.start, _editing!.end);
    });
  }

  // ---- editing

  /// Turns block `ix` back into Markdown to edit.
  void _edit(int ix) {
    final doc = _doc;
    // The blocks on screen are of an older text: they are read again soon.
    if (doc == null || ix >= doc.blocks.length || _docText != _text) return;
    final block = doc.blocks[ix];
    var end = block.end.clamp(0, _docText.length);
    final start = block.start.clamp(0, end);
    // The line break after a block is not part of what is typed.
    while (end > start && _docText[end - 1] == '\n') {
      end--;
    }
    _start(start, end, _docText.substring(start, end));
  }

  /// Starts a new block at the end of the document.
  void _append() {
    if (_docText != _text && _doc != null) return;
    final text = _text;
    final gap = text.trim().isEmpty || text.endsWith('\n\n') ? '' : (text.endsWith('\n') ? '\n' : '\n\n');
    final end = text.length;
    if (gap.isNotEmpty) _write(end, end, gap);
    _start(end + gap.length, end + gap.length, '');
  }

  void _start(int start, int end, String text) {
    final old = _editing;
    final editing = _Editing(start, end, text);
    editing.controller.addListener(() => _typed(editing));
    // A click away ends it.
    editing.focus.addListener(() {
      if (!editing.focus.hasFocus && _editing == editing) _stop();
    });
    setState(() {
      _editing = editing;
      _docEdit = (start, end);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old?.dispose();
      if (mounted && _editing == editing) editing.focus.requestFocus();
    });
  }

  void _typed(_Editing editing) {
    final text = editing.controller.text;
    if (_editing != editing || text == editing.last) return;
    _write(editing.start, editing.end, text);
    editing.end = editing.start + text.length;
    editing.last = text;
  }

  void _stop() {
    final editing = _editing;
    if (editing == null) return;
    _editing = null;
    if (mounted) setState(() => _docEdit = null);
    // Its text box is still on screen for this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => editing.dispose());
  }

  /// Puts `text` in place of what is from `start` to `end` in the file, as
  /// typing there would.
  void _write(int start, int end, String text) {
    final whole = _text;
    end = end.clamp(0, whole.length);
    start = start.clamp(0, end);
    final code = _file.code;
    final from = _spotOf(whole, start), to = _spotOf(whole, end);
    final a = code.codeLines.lineIndex2Index(from.line), b = code.codeLines.lineIndex2Index(to.line);
    if (a.index >= 0 && b.index >= 0 && a.chunkIndex < 0 && b.chunkIndex < 0) {
      code.replaceSelection(text, CodeLineSelection(baseIndex: a.index, baseOffset: from.column, extentIndex: b.index, extentOffset: to.column));
      return;
    }
    // One end is inside folded lines, which can't be picked: the whole text
    // is put back with the change in it.
    final changed = whole.replaceRange(start, end, text);
    code.text = code.options.lineBreak == TextLineBreak.crlf ? changed.replaceAll('\n', '\r\n') : changed;
  }

  // ---- pictures

  String? get _folder {
    final cut = _file.path.lastIndexOf(RegExp(r'[/\\]'));
    return cut <= 0 ? null : _file.path.substring(0, cut);
  }

  Future<Uint8List?> _load(String key, Future<ed.MdImage?> Function() read) => _files[key] ??= read().then<Uint8List?>((image) {
    if (image == null) return null;
    _drawn[key] = image.drawn;
    return image.bytes;
  }, onError: (Object _) => null);

  Widget _picture(Uri uri, String? alt) {
    final t = context.tk;
    final url = '$uri';
    final words = Text(alt != null && alt.isNotEmpty ? alt : '', style: t.small);
    switch (ed.editorMdPlace(url: url, folder: _folder)) {
      case ed.MdPlace_Web():
        return WebPicture(uri, alt: alt);
      case ed.MdPlace_Inline():
        return BytesPicture(
          _load(url, () => ed.editorMdInline(url: url)),
          alt: alt,
          drawn: _drawn[url],
        );
      case ed.MdPlace_File(:final path):
        final key = '${_file.disk}:$path';
        return BytesPicture(
          _load(key, () => ed.editorMdImage(disk: _file.disk, path: path)),
          alt: alt,
          drawn: _drawn[key],
        );
      case ed.MdPlace_Blocked():
        return words;
    }
  }

  // ---- drawing

  Widget _block(Tokens t, int ix, ed.MdBlock block, String definitions) {
    final Widget body;
    switch (block.kind) {
      case ed.MdKind.markdown:
        body = MarkdownText(definitions.isEmpty ? block.text : '${block.text}\n\n$definitions', size: 13.5, picture: _picture);
      case ed.MdKind.source:
        body = Text(
          block.text,
          style: t.code.copyWith(fontSize: 11.5 * t.uiScale, color: t.t3, height: 1.45),
        );
      case ed.MdKind.mermaid:
        final dark = t.dark;
        body = FutureBuilder(
          future: _diagrams[(block.text, dark)] ??= ed.editorMermaid(code: block.text, dark: dark),
          builder: (context, drawn) {
            final diagram = drawn.data;
            if (diagram != null) {
              return Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: diagram.width),
                  child: AspectRatio(
                    aspectRatio: diagram.width / diagram.height,
                    child: Image.memory(diagram.png, fit: BoxFit.contain, gaplessPlayback: true, filterQuality: FilterQuality.medium),
                  ),
                ),
              );
            }
            if (drawn.hasError) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Mermaid: ${sayError(drawn.error!)}', style: t.caption.copyWith(color: t.bad)),
                  const SizedBox(height: 4),
                  MarkdownText('```mermaid\n${block.text}\n```', size: 13.5),
                ],
              );
            }
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text('Drawing the diagram…', style: t.small),
            );
          },
        );
    }
    return _Clickable(key: ValueKey('md-block-$ix'), onTap: () => _edit(ix), child: body);
  }

  Widget _editor(Tokens t, _Editing editing) {
    final size = core.settings.fontSize;
    return Container(
      key: ObjectKey(editing),
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: rounded(7),
        border: Border.all(color: t.accent.withValues(alpha: .75), width: 1.2),
      ),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            _stop();
            _file.previewFocus.requestFocus();
          },
        },
        child: TextField(
          controller: editing.controller,
          focusNode: editing.focus,
          maxLines: null,
          minLines: 1,
          cursorColor: t.accentText,
          cursorWidth: 1.5,
          style: TextStyle(fontFamily: t.mono, fontFamilyFallback: os.monoFontFallback, fontSize: size, height: 1.5, color: t.tx),
          decoration: const InputDecoration(isCollapsed: true, border: InputBorder.none),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final doc = _doc;
    final editing = _editing;
    final edit = editing == null ? null : _docEdit;
    final children = <Widget>[];
    var shown = false;
    if (doc != null) {
      for (var ix = 0; ix < doc.blocks.length; ix++) {
        final block = doc.blocks[ix];
        if (edit != null) {
          final (start, end) = edit;
          // Blocks the edit touches show as the text being edited.
          if (block.start < end && start < block.end) continue;
          if (block.start >= end && !shown) {
            children.add(_editor(t, editing!));
            shown = true;
          }
        }
        children.add(_block(t, ix, block, doc.definitions));
      }
    }
    if (editing != null && !shown) children.add(_editor(t, editing));
    final empty = doc != null && doc.blocks.isEmpty && editing == null;
    return Focus(
      focusNode: _file.previewFocus,
      child: ListenableBuilder(
        listenable: core.settings,
        builder: (context, _) => Scrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            controller: _scroll,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 16, 14, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...children,
                      // Room to click under the last block, to write on.
                      MouseRegion(
                        cursor: SystemMouseCursors.text,
                        child: GestureDetector(
                          key: const ValueKey('md-end'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _append,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 160),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            alignment: Alignment.topLeft,
                            child: empty ? Text('Click to start writing.', style: t.small) : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One block of the preview: a click on it turns it into its Markdown.
class _Clickable extends StatefulWidget {
  const _Clickable({super.key, required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_Clickable> createState() => _ClickableState();
}

class _ClickableState extends State<_Clickable> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: _over ? t.f1 : t.f1.withValues(alpha: 0), borderRadius: rounded(7)),
          child: widget.child,
        ),
      ),
    );
  }
}
