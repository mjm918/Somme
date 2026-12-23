import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/languages/json.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/editor.dart' as ed;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../git/graph.dart' show ago;
import 'big_editor.dart';
import 'code_help_view.dart';
import 'code_theme.dart';
import 'editor_actions.dart';
import 'editor_model.dart';
import 'file_menu.dart';
import 'markdown_preview.dart';

/// Files open beside a terminal or in their own tab: a tab per file, the
/// code, and a status line.
class EditorPane extends StatefulWidget {
  const EditorPane({super.key, required this.group, required this.front, this.ownTab = false, this.maximized = false, this.onMinimize, this.onMaximize});
  final EditorGroup group;

  /// The editor is a tab of its own. With one file in it, the tab already
  /// names the file, so the row of file tabs is left out.
  final bool ownTab;

  /// The pane is on screen in the tab in front, so it may take the keyboard.
  final bool front;

  /// It fills the tab now.
  final bool maximized;

  /// Puts the editor away, or makes it fill the tab. Null where there is
  /// nothing beside it to make room for.
  final VoidCallback? onMinimize, onMaximize;

  @override
  State<EditorPane> createState() => _EditorPaneState();
}

class _EditorPaneState extends State<EditorPane> {
  EditorGroup get _group => widget.group;
  EditorFile? _shown;

  @override
  void initState() {
    super.initState();
    _group.addListener(_changed);
    _shown = _group.active;
    _focusSoon();
    _showTab();
  }

  @override
  void didUpdateWidget(EditorPane old) {
    super.didUpdateWidget(old);
    if (old.group != widget.group) {
      old.group.removeListener(_changed);
      widget.group.addListener(_changed);
      _shown = _group.active;
    }
    // Moved to fill the tab or back beside the terminals, it lost the
    // keyboard on the way.
    if ((widget.front && !old.front) || widget.maximized != old.maximized) _focusSoon();
  }

  @override
  void dispose() {
    _group.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    // Another file came in front: it takes the keyboard.
    if (_group.active != _shown) {
      _shown = _group.active;
      _focusSoon();
    }
    // A new or moved tab may be past the end of the row.
    _showTab();
    setState(() {});
  }

  /// Scrolls the row of tabs so the tab of the file in front is on screen.
  void _showTab() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final file = _group.active;
      final tab = file == null ? null : GlobalObjectKey(file).currentContext;
      final box = tab?.findRenderObject();
      if (!mounted || tab == null || box == null) return;
      final position = Scrollable.maybeOf(tab)?.position;
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (position == null || viewport == null) return;
      // Where the row must be for the tab to touch each end of it.
      final start = viewport.getOffsetToReveal(box, 0).offset, end = viewport.getOffsetToReveal(box, 1).offset;
      final at = position.pixels;
      final to = (at > start ? start : (at < end ? end : at)).clamp(position.minScrollExtent, position.maxScrollExtent);
      if (to != at) position.animateTo(to, duration: Motion.fast, curve: Motion.smooth);
    });
  }

  void _focusSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final file = _group.active;
      if (mounted && widget.front && file != null && !file.hasKeys) file.shownFocus.requestFocus();
    });
  }

  void _save() {
    final file = _group.active;
    if (file != null) saveFile(file);
  }

  void _close(EditorFile file) => closeFiles(_group, [file]);

  void _tabMenu(Offset at, EditorFile file) {
    final files = _group.files;
    final ix = files.indexOf(file);
    void close(Iterable<EditorFile> which) => closeFiles(_group, which.toList());
    MenuEntry item(String label, Iterable<EditorFile> which) {
      final list = which.toList();
      return MenuEntry(label, onTap: list.isEmpty ? null : () => close(list));
    }

    showPopMenu(
      context,
      at: at,
      width: 216,
      items: [
        MenuEntry('Close', icon: LucideIcons300.x, hint: os.appShortcutLabel('W'), onTap: () => _close(file)),
        item('Close Others', files.where((f) => f != file)),
        item('Close to the Left', files.take(ix)),
        item('Close to the Right', files.skip(ix + 1)),
        // A file saved nowhere has nothing to lose while it is empty.
        item('Close Saved', files.where((f) => f.scratch ? f.isEmpty : !f.dirty)),
        item('Close All', files),
        // A file saved nowhere has no path worth copying.
        if (!file.scratch) ...[MenuEntry.divider, ...fileEntries(file.path, local: file.disk == 0)],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final active = _group.active;
    return GlassPanel(
      radius: 12,
      child: CallbackShortcuts(
        bindings: {
          os.appShortcut(LogicalKeyboardKey.keyW): () {
            if (active != null) _close(active);
          },
          os.appShortcut(LogicalKeyboardKey.keyS): _save,
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.ownTab || _group.files.length > 1) ...[
              SizedBox(
                height: 36,
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(5, 5, 5, 5),
                        child: Row(
                          children: [
                            for (final file in _group.files)
                              _FileTab(
                                key: GlobalObjectKey(file),
                                file: file,
                                active: file == active,
                                onTap: () => _group.show(file),
                                onClose: () => _close(file),
                                onMenu: (at) => _tabMenu(at, file),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.onMinimize != null)
                      WIconButton(icon: LucideIcons300.minus, label: 'Minimize editor', size: 26, iconSize: 13, onTap: widget.onMinimize),
                    if (widget.onMaximize != null)
                      WIconButton(
                        icon: widget.maximized ? LucideIcons300.minimize2 : LucideIcons300.maximize2,
                        label: widget.maximized ? 'Restore editor' : 'Maximize editor',
                        size: 26,
                        iconSize: 12,
                        onTap: widget.onMaximize,
                      ),
                    const SizedBox(width: 5),
                  ],
                ),
              ),
              Container(height: 1, color: t.line),
            ],
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Every file keeps its editor, so each comes back as it
                  // was left: scrolled, folded and with its undo steps.
                  for (final file in _group.files)
                    Offstage(
                      key: ValueKey(file.id),
                      offstage: file != active,
                      child: TickerMode(
                        enabled: file == active,
                        child: _FileBody(file: file, onSave: _save),
                      ),
                    ),
                ],
              ),
            ),
            Container(height: 1, color: t.line),
            if (active != null) _Status(file: active),
          ],
        ),
      ),
    );
  }
}

/// One file's tab: its name, a dot while it has changes, and a close button.
class _FileTab extends StatelessWidget {
  const _FileTab({super.key, required this.file, required this.active, required this.onTap, required this.onClose, required this.onMenu});
  final EditorFile file;
  final bool active;
  final VoidCallback onTap, onClose;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final where = file.scratch ? 'Not saved anywhere yet' : (file.place == null ? file.path : '${file.place}: ${file.path}');
    return Padding(
      padding: const EdgeInsets.only(right: 3),
      child: Tooltip(
        message: where,
        waitDuration: const Duration(milliseconds: 800),
        child: GestureDetector(
          onSecondaryTapUp: (d) => onMenu(d.globalPosition),
          // A click with the wheel closes, as in a browser.
          onTertiaryTapUp: (_) => onClose(),
          child: Pressable(
            onTap: onTap,
            radius: 7,
            builder: (context, s) => ListenableBuilder(
              listenable: file.marks,
              builder: (context, _) {
                final unsaved = file.dirty && !file.scratch;
                return AnimatedContainer(
                  duration: Motion.fast,
                  curve: Motion.smooth,
                  height: 26,
                  padding: const EdgeInsets.only(left: 9, right: 4),
                  decoration: BoxDecoration(color: active ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(7)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(file.scratch ? LucideIcons300.filePen : LucideIcons300.fileCode, size: 13, color: active ? t.accentText : t.t3),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          // Same weight in front or not: only the fill changes.
                          style: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2, color: active ? t.tx : t.t2),
                        ),
                      ),
                      const SizedBox(width: 4),
                      SizedBox(
                        width: 18,
                        height: 18,
                        // The dot says there are changes. Under the mouse it
                        // makes room for the close button.
                        child: unsaved && !s.hovered
                            ? Center(
                                child: Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(color: t.t2, shape: BoxShape.circle),
                                ),
                              )
                            : AnimatedOpacity(
                                opacity: active || s.hovered ? 1 : 0,
                                duration: Motion.fast,
                                curve: Motion.smooth,
                                child: Pressable(
                                  onTap: onClose,
                                  radius: 5,
                                  label: 'Close file',
                                  builder: (context, c) => AnimatedContainer(
                                    duration: Motion.fast,
                                    curve: Motion.smooth,
                                    decoration: BoxDecoration(color: c.hovered ? t.f3 : t.f3.withValues(alpha: 0), borderRadius: rounded(5)),
                                    child: Icon(LucideIcons300.x, size: 11, color: c.hovered ? t.tx : t.t3),
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Who changed a line and when, in a few words.
String _whoWhen(ed.BlameChange change) => change.sha == null ? 'You, not committed yet' : '${change.author}, ${ago(change.time)}';

/// One file: its code, and under it what a jq filter gave.
class _FileBody extends StatelessWidget {
  const _FileBody({required this.file, required this.onSave});
  final EditorFile file;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      // Closing the find bar puts a jq filter's results away too.
      listenable: Listenable.merge([file, file.find]),
      builder: (context, _) {
        final results = file.jqShown && file.jq.hasResult;
        final view = file.view;
        final t = context.tk;
        // The code keeps its place in the tree, so it keeps the keyboard.
        return LayoutBuilder(
          builder: (context, box) {
            // A Markdown file shows as its source, its preview, or both.
            final codeWidth = switch (view) {
              MdView.source => box.maxWidth,
              MdView.split => (box.maxWidth - 1) / 2,
              MdView.preview => 0.0,
            };
            final laidWidth = math.max(1.0, view == MdView.preview ? box.maxWidth : codeWidth);
            return Column(
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: codeWidth,
                        child: Offstage(
                          offstage: view == MdView.preview,
                          // The code is laid out even when it is not shown,
                          // and it can't be with no width.
                          child: OverflowBox(
                            alignment: Alignment.topLeft,
                            minWidth: laidWidth,
                            maxWidth: laidWidth,
                            child: file.big ? BigEditor(file: file, onSave: onSave) : _Code(file: file, onSave: onSave),
                          ),
                        ),
                      ),
                      if (view == MdView.split) Container(width: 1, color: t.line),
                      if (view != MdView.source) Expanded(child: MarkdownPreview(file: file)),
                    ],
                  ),
                ),
                if (results)
                  SizedBox(
                    height: (box.maxHeight * .45).clamp(90.0, box.maxHeight),
                    child: _JqResults(jq: file.jq),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

/// What a jq filter gave, under the file.
class _JqResults extends StatelessWidget {
  const _JqResults({required this.jq});
  final JqRun jq;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([jq, core.settings]),
      builder: (context, _) {
        final outcome = jq.outcome;
        final failed = outcome?.error;
        final note = failed == null ? null : (outcome!.errors == 1 ? '1 input failed: $failed' : '${outcome.errors} inputs failed. The first: $failed');
        final size = core.settings.fontSize;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(height: 1, color: t.line),
            Container(
              height: 30,
              color: t.f1,
              padding: const EdgeInsets.only(left: 11, right: 6),
              child: Row(
                children: [
                  Icon(LucideIcons300.braces, size: 12, color: t.t3),
                  const SizedBox(width: 7),
                  Text('jq results', style: t.label),
                  const SizedBox(width: 10),
                  Expanded(
                    child: note == null
                        ? const SizedBox.shrink()
                        : Text(
                            note,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.caption.copyWith(color: t.warn),
                          ),
                  ),
                  if (outcome != null)
                    WButton(
                      label: 'Copy',
                      icon: LucideIcons300.copy,
                      height: 22,
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: jq.results.text));
                        core.notes.show('Copied the results');
                      },
                    ),
                ],
              ),
            ),
            Container(height: 1, color: t.line),
            Expanded(
              child: outcome == null
                  ? SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        jq.invalid ?? '',
                        style: t.code.copyWith(fontSize: 12 * t.uiScale, color: t.bad, height: 1.45),
                      ),
                    )
                  : CodeEditor(
                      controller: jq.results,
                      readOnly: true,
                      autofocus: false,
                      // Long lines wrap, as in the code.
                      wordWrap: true,
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                      style: CodeEditorStyle(
                        fontSize: size,
                        fontFamily: t.mono,
                        fontFamilyFallback: os.monoFontFallback,
                        fontHeight: 1.5,
                        textColor: t.tx,
                        backgroundColor: Colors.transparent,
                        selectionColor: t.accent.withValues(alpha: t.dark ? .32 : .22),
                        cursorColor: t.accentText,
                        cursorWidth: 1.5,
                        codeTheme: CodeHighlightTheme(
                          languages: {'json': CodeHighlightThemeMode(mode: langJson)},
                          theme: syntaxTheme(t),
                        ),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// The code of one file.
class _Code extends StatefulWidget {
  const _Code({required this.file, required this.onSave});
  final EditorFile file;
  final VoidCallback onSave;

  @override
  State<_Code> createState() => _CodeState();
}

class _CodeState extends State<_Code> {
  /// The line numbers, to know how wide they are.
  final _gutter = GlobalKey();

  static const _padding = EdgeInsets.fromLTRB(4, 6, 12, 6);

  EditorFile get file => widget.file;
  VoidCallback get onSave => widget.onSave;

  /// The lines the editor shows now, and where it put them.
  final _shown = ShownLines();

  /// Where the code's letters are on screen, as last built.
  late CodePlaces _places;

  /// The pointer rests this long on a name before it is asked about.
  static const _restFor = Duration(milliseconds: 450);

  /// The card about a name stays this long after the pointer left the
  /// name, so the pointer can get onto the card.
  static const _leaveFor = Duration(milliseconds: 250);

  Timer? _rest, _leave;

  /// Where the pointer was when the card that shows was asked for.
  Offset? _asked;
  bool _onCard = false;

  @override
  void initState() {
    super.initState();
    // The keys of the suggestions come before the editor's own.
    file.focus.onKeyEvent = _key;
    file.scroll.verticalScroller.addListener(_scrolled);
  }

  @override
  void dispose() {
    _rest?.cancel();
    _leave?.cancel();
    file.scroll.verticalScroller.removeListener(_scrolled);
    if (file.focus.onKeyEvent == _key) file.focus.onKeyEvent = null;
    _shown.dispose();
    super.dispose();
  }

  void _scrolled() => file.help?.closeHover();

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    // Keys the editor has on top of its own. They win over the window's
    // keys only while the code has the keyboard.
    if (!keys.isAltPressed && (os.isMac ? keys.isMetaPressed && !keys.isControlPressed : keys.isControlPressed && !keys.isMetaPressed)) {
      final shift = keys.isShiftPressed;
      // With Shift held, the bracket keys come in under either name.
      if (!shift && key == LogicalKeyboardKey.bracketRight) {
        indentLines(file);
        return KeyEventResult.handled;
      }
      if (!shift && key == LogicalKeyboardKey.bracketLeft) {
        outdentLines(file);
        return KeyEventResult.handled;
      }
      if (replaceKey(key, shift: shift)) {
        file.find.replaceMode();
        return KeyEventResult.handled;
      }
    }
    final help = file.help;
    if (help == null) return KeyEventResult.ignored;
    final bare = !keys.isControlPressed && !keys.isMetaPressed && !keys.isAltPressed && !keys.isShiftPressed;
    if (help.suggest != null && bare) {
      switch (key) {
        case LogicalKeyboardKey.arrowDown:
          help.stepSuggest(1);
        case LogicalKeyboardKey.arrowUp:
          help.stepSuggest(-1);
        case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter || LogicalKeyboardKey.tab:
          help.accept();
        case LogicalKeyboardKey.escape:
          help.closeSuggest();
        default:
          return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && help.hover != null) {
      help.closeHover();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space && keys.isControlPressed && !keys.isMetaPressed && !keys.isAltPressed) {
      help.askSuggest();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f12 && bare) {
      goToDefinition(file);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f8 && bare) {
      help.nextProblem();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _leaveSoon() {
    _leave?.cancel();
    _leave = Timer(_leaveFor, () {
      if (mounted && !_onCard) file.help?.closeHover();
    });
  }

  /// The pointer moved over the code with no button down.
  void _hovered(PointerHoverEvent event) {
    final help = file.help;
    if (help == null || (help.doc == null && help.problems.isEmpty)) return;
    final at = event.localPosition;
    _rest?.cancel();
    final asked = _asked;
    if (help.hover != null && asked != null && (at - asked).distance > 14) _leaveSoon();
    _rest = Timer(_restFor, () {
      if (!mounted || help.suggest != null) return;
      final place = _places.under(at);
      if (place == null) return;
      _asked = at;
      _leave?.cancel();
      help.hoverAt(place.$1, place.$2);
    });
  }

  void _pressed(PointerDownEvent event) {
    _rest?.cancel();
    file.help?.closeHover();
    // A click with the app's key down goes to where the name is defined.
    final keys = HardwareKeyboard.instance;
    if (event.buttons != kPrimaryButton || !(os.isMac ? keys.isMetaPressed : keys.isControlPressed)) return;
    final place = _places.under(event.localPosition);
    if (place != null && file.help?.doc != null) goToDefinition(file, at: place);
  }

  /// The place in the text at a point of the screen.
  (int, int)? _placeAt(Offset global) {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize ? _places.under(box.globalToLocal(global)) : null;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      // The font follows the terminal's, and the language may change when
      // a file gets its name.
      listenable: Listenable.merge([core.settings, file]),
      builder: (context, _) {
        final lang = file.lang;
        final mode = lang?.mode;
        final size = core.settings.fontSize;
        final help = file.help;
        final places = _places = CodePlaces(
          file: file,
          gutter: _gutter,
          shown: _shown,
          barHeight: () => _FindBar.heightOf(file),
          style: TextStyle(fontFamily: t.mono, fontFamilyFallback: os.monoFontFallback, fontSize: size, height: 1.5),
        );
        final numbers = TextStyle(
          fontFamily: t.mono,
          fontFamilyFallback: os.monoFontFallback,
          fontSize: size - 1,
          height: 1.5 * size / (size - 1),
          color: t.t3,
        );
        final editor = CodeEditor(
          controller: file.code,
          scrollController: file.scroll,
          findController: file.find,
          focusNode: file.focus,
          toolbarController: _CodeMenu(file, _placeAt),
          // Long lines wrap to the width of the pane.
          wordWrap: true,
          padding: _padding,
          style: CodeEditorStyle(
            fontSize: size,
            fontFamily: t.mono,
            fontFamilyFallback: os.monoFontFallback,
            fontHeight: 1.5,
            textColor: t.tx,
            hintTextColor: t.t3,
            backgroundColor: Colors.transparent,
            selectionColor: t.accent.withValues(alpha: t.dark ? .32 : .22),
            highlightColor: t.warn.withValues(alpha: .3),
            cursorColor: t.accentText,
            cursorWidth: 1.5,
            cursorLineColor: t.f1,
            chunkIndicatorColor: t.t3,
            codeTheme: mode == null
                ? null
                : CodeHighlightTheme(
                    languages: {lang!.id: CodeHighlightThemeMode(mode: mode)},
                    theme: syntaxTheme(t),
                  ),
          ),
          indicatorBuilder: (context, editing, chunks, notifier) {
            // The editor says here which lines show and where they are.
            _shown.follow(notifier);
            return Row(
              key: _gutter,
              children: [
                DefaultCodeLineNumber(
                  controller: editing,
                  notifier: notifier,
                  textStyle: numbers,
                  focusedTextStyle: numbers.copyWith(color: t.t2),
                  minNumberCount: 3,
                ),
                DefaultCodeChunkIndicator(width: 18, controller: chunks, notifier: notifier),
              ],
            );
          },
          findBuilder: (context, controller, readOnly) => _FindBar(file: file, controller: controller, readOnly: readOnly),
          shortcutOverrideActions: {
            CodeShortcutSaveIntent: CallbackAction<CodeShortcutSaveIntent>(
              onInvoke: (_) {
                onSave();
                return null;
              },
            ),
          },
        );
        final change = file.lineChange;
        return Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerHover: _hovered,
              onPointerDown: _pressed,
              child: MouseRegion(
                onExit: (_) {
                  _rest?.cancel();
                  if (file.help?.hover != null) _leaveSoon();
                },
                child: editor,
              ),
            ),
            // What a language server found wrong, under the code it is in.
            if (help != null)
              IgnorePointer(
                child: CustomPaint(
                  painter: ProblemsPainter(help: help, places: places, error: t.bad, warning: t.warn, other: t.t3),
                ),
              ),
            // Who changed the cursor's line, after its end.
            if (change != null)
              IgnorePointer(
                child: CustomPaint(
                  painter: _BlamePainter(
                    places: places,
                    note: change.sha == null ? _whoWhen(change) : '${_whoWhen(change)}  •  ${change.summary}',
                    row: file.code.selection.extentIndex,
                    style: TextStyle(fontFamily: t.mono, fontFamilyFallback: os.monoFontFallback, fontSize: size, height: 1.5, color: t.t3),
                  ),
                ),
              ),
            if (help != null) ...[
              SuggestList(help: help, places: places),
              HoverCard(
                help: help,
                places: places,
                onEnter: () {
                  _onCard = true;
                  _leave?.cancel();
                },
                onExit: () {
                  _onCard = false;
                  _leaveSoon();
                },
              ),
            ],
          ],
        );
      },
    );
  }
}

/// The menu a right click in the code opens.
class _CodeMenu implements SelectionToolbarController {
  const _CodeMenu(this.file, this.placeAt);
  final EditorFile file;

  /// The place in the text at a point of the screen, when a letter is there.
  final (int, int)? Function(Offset global) placeAt;

  @override
  void show({
    required BuildContext context,
    required CodeLineEditingController controller,
    required TextSelectionToolbarAnchors anchors,
    Rect? renderRect,
    required LayerLink layerLink,
    required ValueNotifier<bool> visibility,
  }) {
    showPopMenu(
      context,
      at: anchors.primaryAnchor,
      items: textMenu(file, at: placeAt(anchors.primaryAnchor)),
    );
  }

  // The menu closes by itself.
  @override
  void hide(BuildContext context) {}
}

/// Writes who changed the cursor's line a little after the line's end,
/// when there is room for it. A wrapped line ends on its last row.
class _BlamePainter extends CustomPainter {
  _BlamePainter({required this.places, required this.note, required this.row, required this.style}) : super(repaint: places.shown);

  final CodePlaces places;
  final String note;

  /// The cursor's line among the lines that show.
  final int row;
  final TextStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final lines = places.file.code.codeLines;
    if (row < 0 || row >= lines.length) return;
    // A line this long ends far off the screen.
    if (lines[row].text.length > 2000) return;
    final end = places.endOf(row);
    if (end == null) return;
    final top = places.top, gutterWidth = places.gutterWidth, lineHeight = places.lineHeight;
    final x = end.dx + 32, y = end.dy;
    if (y < top - 1 || y + lineHeight > size.height || x + 80 > size.width || x < gutterWidth) return;
    final words = TextPainter(
      text: TextSpan(text: note, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: size.width - x - 12);
    words.paint(canvas, Offset(x, y));
    words.dispose();
  }

  @override
  bool shouldRepaint(_BlamePainter old) => old.note != note || old.row != row || old.style != style || old.places.file != places.file;
}

/// Find and replace, on top of the code. A JSON file can also be asked
/// with a jq filter here.
/// How tall one row of a find bar is.
const double findRowHeight = 34;

class _FindBar extends StatelessWidget implements PreferredSizeWidget {
  const _FindBar({required this.file, required this.controller, required this.readOnly});
  final EditorFile file;
  final CodeFindController controller;
  final bool readOnly;

  static const double _row = findRowHeight;

  /// How much room the bar takes at the top of the code.
  static double heightOf(EditorFile file) {
    final value = file.find.value;
    if (value == null) return 0;
    final jq = file.isJson && file.jq.on;
    return (value.replaceMode && !jq ? _row * 2 : _row) + 8;
  }

  @override
  Size get preferredSize => Size(double.infinity, heightOf(file));

  @override
  Widget build(BuildContext context) {
    final value = controller.value;
    if (value == null) return const SizedBox.shrink();
    final t = context.tk;
    final json = file.isJson;
    final jq = json && file.jq.on;
    final result = value.result;
    final count = result == null ? 'No results' : '${result.index + 1} of ${result.matches.length}';
    void close() {
      controller.close();
      file.focus.requestFocus();
    }

    Widget toggle(IconData icon, String label, bool on, VoidCallback onTap) =>
        WIconButton(icon: icon, label: label, size: 24, iconSize: 13, active: on, onTap: onTap);
    Widget input(TextEditingController text, FocusNode focus, String hint, {VoidCallback? onEnter, VoidCallback? onBack}) => Expanded(
      child: WField(
        controller: text,
        focusNode: focus,
        hint: hint,
        height: 26,
        radius: 7,
        fontSize: 12.5,
        padding: const EdgeInsets.only(left: 8, right: 4),
        onSubmitted: (_) {
          // Shift+Enter goes back to the match before.
          final back = onBack != null && HardwareKeyboard.instance.isShiftPressed;
          (back ? onBack : onEnter)?.call();
          // Enter keeps the keyboard in the box, for the next one.
          focus.requestFocus();
        },
      ),
    );
    // Find in the text, or ask with jq.
    final modes = !json
        ? null
        : Padding(
            padding: const EdgeInsets.only(left: 1, right: 6),
            child: SizedBox(
              width: 84,
              child: Segmented(
                items: const ['Text', 'jq'],
                index: jq ? 1 : 0,
                onChanged: (at) {
                  file.jq.setOn(at == 1);
                  if (at == 1) {
                    file.jq.focus.requestFocus();
                  } else {
                    controller.findInputFocusNode.requestFocus();
                  }
                },
              ),
            ),
          );
    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.only(top: 6, right: 10, left: 10),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: jq ? 640 : (json ? 490 : 400)),
          child: SizedBox(
            height: value.replaceMode && !jq ? _row * 2 : _row,
            child: CallbackShortcuts(
              bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
              child: PopPanel(
                radius: 10,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: jq
                      ? JqRow(jq: file.jq, modes: modes!, onClose: close)
                      : Column(
                          children: [
                            SizedBox(
                              height: _row,
                              child: Row(
                                children: [
                                  ?modes,
                                  if (!readOnly)
                                    WIconButton(
                                      icon: value.replaceMode ? LucideIcons300.chevronDown : LucideIcons300.chevronRight,
                                      label: value.replaceMode ? 'Hide replace' : 'Replace',
                                      size: 24,
                                      iconSize: 13,
                                      onTap: controller.toggleMode,
                                    ),
                                  input(
                                    controller.findInputController,
                                    controller.findInputFocusNode,
                                    'Find',
                                    onEnter: controller.nextMatch,
                                    onBack: controller.previousMatch,
                                  ),
                                  const SizedBox(width: 6),
                                  SizedBox(
                                    width: 62,
                                    child: Text(count, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                                  ),
                                  toggle(LucideIcons300.caseSensitive, 'Match case', value.option.caseSensitive, controller.toggleCaseSensitive),
                                  toggle(LucideIcons300.regex, 'Regular expression', value.option.regex, controller.toggleRegex),
                                  WIconButton(
                                    icon: LucideIcons300.arrowUp,
                                    label: 'Previous',
                                    size: 24,
                                    iconSize: 13,
                                    onTap: result == null ? null : controller.previousMatch,
                                  ),
                                  WIconButton(
                                    icon: LucideIcons300.arrowDown,
                                    label: 'Next',
                                    size: 24,
                                    iconSize: 13,
                                    onTap: result == null ? null : controller.nextMatch,
                                  ),
                                  WIconButton(icon: LucideIcons300.x, label: 'Close find', size: 24, iconSize: 13, onTap: close),
                                ],
                              ),
                            ),
                            if (value.replaceMode)
                              SizedBox(
                                height: _row,
                                child: Row(
                                  children: [
                                    SizedBox(width: json ? 115 : 24),
                                    input(
                                      controller.replaceInputController,
                                      controller.replaceInputFocusNode,
                                      'Replace with',
                                      onEnter: result == null ? null : controller.replaceMatch,
                                    ),
                                    const SizedBox(width: 6),
                                    WButton(label: 'Replace', height: 24, onTap: result == null ? null : controller.replaceMatch),
                                    const SizedBox(width: 4),
                                    WButton(label: 'All', height: 24, onTap: result == null ? null : controller.replaceAllMatches),
                                    const SizedBox(width: 2),
                                  ],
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

/// The find bar set to jq: the filter, how it went, and a switch for
/// giving it every value at once.
class JqRow extends StatefulWidget {
  const JqRow({super.key, required this.jq, required this.modes, required this.onClose});
  final JqRun jq;
  final Widget modes;
  final VoidCallback onClose;

  @override
  State<JqRow> createState() => _JqRowState();
}

class _JqRowState extends State<JqRow> {
  static const _slurpTip = 'All as one array, as jq --slurp gives it';

  @override
  void initState() {
    super.initState();
    // The bar opened on jq: the filter takes the keyboard.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.jq.focus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final jq = widget.jq;
    return ListenableBuilder(
      listenable: jq,
      builder: (context, _) {
        final outcome = jq.outcome;
        final (String status, Color color) = switch ((jq.running, jq.invalid, outcome)) {
          (true, _, _) => ('Running…', t.t2),
          (_, final String _, _) => ('The filter is not valid', t.bad),
          (_, _, final ed.JqOutcome out) => ('${out.count == 1 ? '1 result' : '${out.count} results'}${out.cut ? ', more left out' : ''}', t.t2),
          _ => ('', t.t2),
        };
        void slurp() {
          jq.toggleSlurp();
          // The click took the keyboard from the filter.
          jq.focus.requestFocus();
        }

        return SizedBox(
          height: _FindBar._row,
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 540;
              return Row(
                children: [
                  widget.modes,
                  Expanded(
                    child: WField(
                      controller: jq.filter,
                      focusNode: jq.focus,
                      hint: 'jq filter, like .items[] | select(.ok) | .name',
                      height: 26,
                      radius: 7,
                      fontSize: 12.5,
                      mono: true,
                      padding: const EdgeInsets.only(left: 8, right: 4),
                      onSubmitted: (_) {
                        jq.run();
                        jq.focus.requestFocus();
                      },
                    ),
                  ),
                  if (status.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(status, maxLines: 1, style: t.caption.copyWith(color: color)),
                    ),
                  const SizedBox(width: 6),
                  // The words when there is room for them, else a sign.
                  if (wide)
                    Tooltip(
                      message: _slurpTip,
                      waitDuration: const Duration(milliseconds: 500),
                      child: Pressable(
                        onTap: slurp,
                        radius: 6,
                        selected: jq.slurp,
                        builder: (context, s) => AnimatedContainer(
                          duration: Motion.fast,
                          curve: Motion.smooth,
                          height: 24,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: jq.slurp ? t.accent.withValues(alpha: t.dark ? .26 : .16) : (s.hovered ? t.f2 : t.f2.withValues(alpha: 0)),
                            borderRadius: rounded(6),
                          ),
                          child: Text('All as one array', maxLines: 1, style: t.caption.copyWith(color: jq.slurp ? t.accentText : t.t2)),
                        ),
                      ),
                    )
                  else
                    WIconButton(icon: LucideIcons300.brackets, label: _slurpTip, size: 24, iconSize: 13, active: jq.slurp, onTap: slurp),
                  const SizedBox(width: 2),
                  WIconButton(icon: LucideIcons300.x, label: 'Close find', size: 24, iconSize: 13, onTap: widget.onClose),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// The folder a file is in.
String _folderOf(String path) {
  final cut = path.lastIndexOf(RegExp(r'[/\\]'));
  return cut <= 0 ? path : path.substring(0, cut);
}

/// The line under the code: where the cursor is and what the file is.
class _Status extends StatelessWidget {
  const _Status({required this.file});
  final EditorFile file;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      // The file rings when it gets its code help.
      listenable: Listenable.merge([file, core.settings, file.help]),
      builder: (context, _) {
        final help = file.help;
        final kind = file.big ? 'Big file: plain text only' : (file.lang?.label ?? 'Plain text');
        final blameOn = core.settings.flag('lineBlame');
        final change = file.lineChange;
        final sha = change?.sha;
        final crlf = file.code.options.lineBreak == TextLineBreak.crlf;
        Widget part(String text, {Color? color}) => Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Text(text, maxLines: 1, style: t.caption.copyWith(color: color)),
        );
        return SizedBox(
          height: 24,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              children: [
                Text('Ln ${file.line}, Col ${file.column}', style: t.caption),
                if (help != null) ProblemCount(help: help),
                if (file.asRoot) part('Saving as root', color: t.warn),
                if (file.saving) part('Saving…'),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (change != null)
                        Flexible(
                          // Room between it and the line and column, however
                          // little is left.
                          child: Padding(
                            padding: const EdgeInsets.only(left: 14),
                            child: Tooltip(
                              message: sha == null
                                  ? 'Changed here, not committed yet'
                                  : '${sha.substring(0, 7)} · ${change.summary}\nClick to see what it changed',
                              waitDuration: const Duration(milliseconds: 500),
                              child: Pressable(
                                radius: 5,
                                onTap: sha == null ? null : () => core.work.openChanges(_folderOf(file.path), commit: sha),
                                builder: (context, s) => ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 240),
                                  child: Text(
                                    _whoWhen(change),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.caption.copyWith(color: sha != null && s.hovered ? t.tx : null),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (file.canBlame) ...[
                        const SizedBox(width: 4),
                        WIconButton(
                          icon: LucideIcons300.gitCommitHorizontal,
                          label: blameOn ? 'Hide who changed each line' : 'Show who changed each line',
                          size: 20,
                          iconSize: 12,
                          active: blameOn,
                          onTap: () => core.settings.set({'lineBlame': !blameOn}),
                        ),
                      ],
                      if (file.place != null) part(file.place!),
                      if (crlf) part('CRLF'),
                      if (help != null) Flexible(child: HelpState(help: help)),
                      // Language servers run here, and read files from this computer.
                      if (help == null && file.disk != 0 && !file.big && !file.scratch && file.lang != null)
                        Flexible(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 14),
                            child: Text('Code help runs for files on this computer', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                          ),
                        ),
                      part(kind),
                      if (file.isMarkdown) ...[
                        const SizedBox(width: 8),
                        for (final (view, icon, label) in const [
                          (MdView.source, LucideIcons300.code, 'Markdown'),
                          (MdView.split, LucideIcons300.columns2, 'Side by side'),
                          (MdView.preview, LucideIcons300.eye, 'Preview, which you can edit'),
                        ])
                          WIconButton(icon: icon, label: label, size: 20, iconSize: 12, active: file.view == view, onTap: () => file.view = view),
                      ],
                    ],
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
