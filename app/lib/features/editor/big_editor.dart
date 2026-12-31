import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/big.dart' as bg;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import 'big_model.dart';
import 'big_view.dart';
import 'code_theme.dart';
import 'editor_actions.dart';
import 'editor_model.dart';
import 'find_bar.dart';

/// An editor for files too big for the code editor, like logs of a gigabyte
/// or a large JSON file. Only the lines on screen are laid out, so it stays
/// smooth however long the file is. It colors JSON; the rest is plain text.
class BigEditor extends StatefulWidget {
  const BigEditor({super.key, required this.file, required this.onSave});
  final EditorFile file;
  final VoidCallback onSave;

  @override
  State<BigEditor> createState() => _BigEditorState();
}

class _BigEditorState extends State<BigEditor> with TextInputClient {
  EditorFile get file => widget.file;
  BigDoc get doc => file.bigDoc!;

  final _view = GlobalKey();

  /// The cursor shows while this is true. It blinks while nothing is typed.
  final _blink = ValueNotifier(true);
  Timer? _blinking;

  TextInputConnection? _conn;
  TextEditingValue _editing = TextEditingValue.empty;

  /// What an input method is still putting together.
  String _composing = '';

  @override
  void initState() {
    super.initState();
    file.focus.addListener(_focusChanged);
    if (file.focus.hasFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _focusChanged());
  }

  @override
  void didUpdateWidget(BigEditor old) {
    super.didUpdateWidget(old);
    if (old.file == file) return;
    old.file.focus.removeListener(_focusChanged);
    file.focus.addListener(_focusChanged);
  }

  @override
  void dispose() {
    file.focus.removeListener(_focusChanged);
    _conn?.close();
    _blinking?.cancel();
    _blink.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (!mounted) return;
    if (file.focus.hasFocus) {
      _attachInput();
      _wake();
    } else {
      _conn?.close();
      _conn = null;
      _blinking?.cancel();
      _composing = '';
    }
    setState(() {});
  }

  /// Shows the cursor steady for a moment, then lets it blink again.
  void _wake() {
    _blink.value = true;
    _blinking?.cancel();
    _blinking = Timer.periodic(const Duration(milliseconds: 530), (_) => _blink.value = !_blink.value);
  }

  // ------------------------------------------------------------ text input

  void _attachInput() {
    if (_conn?.attached ?? false) return;
    _conn = TextInput.attach(
      this,
      TextInputConfiguration(
        viewId: View.of(context).viewId,
        inputType: TextInputType.multiline,
        inputAction: TextInputAction.newline,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
      ),
    );
    _editing = TextEditingValue.empty;
    _conn!
      ..setEditingState(_editing)
      ..show();
    _placeInput();
  }

  /// Tells the system where the cursor is, so an input method's window of
  /// choices opens next to it.
  void _placeInput() {
    final conn = _conn;
    final box = _view.currentContext?.findRenderObject();
    if (conn == null || box is! RenderBigView || !box.attached || !box.hasSize) return;
    final rect = box.caretRect ?? Rect.fromLTWH(0, 0, 2, doc.lineHeight);
    conn
      ..setEditableSizeAndTransform(box.size, box.getTransformTo(null))
      ..setCaretRect(rect)
      ..setComposingRect(rect);
  }

  @override
  TextEditingValue? get currentTextEditingValue => _editing;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    final composing = value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      _editing = value;
      setState(() => _composing = composing.textInside(value.text));
      _placeInput();
      return;
    }
    final text = value.text;
    _editing = TextEditingValue.empty;
    if (_composing.isNotEmpty) setState(() => _composing = '');
    if (text.isEmpty) return;
    _conn?.setEditingState(_editing);
    doc.insert(text, typed: true);
    _wake();
  }

  @override
  void performAction(TextInputAction action) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void connectionClosed() => _conn = null;

  /// The menu a right click opens.
  void _menu(Offset at) {
    file.focus.requestFocus();
    showPopMenu(context, at: at, items: textMenu(file));
  }

  // ------------------------------------------------------------ keys

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // An input method is putting text together: the keys are its own.
    if (_composing.isNotEmpty) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final shift = keys.isShiftPressed;
    // The key that makes a letter a command, and the one that moves by words.
    final command = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
    final word = os.isMac ? keys.isAltPressed : keys.isControlPressed;
    // On the Mac, Command with an arrow goes to the end of the line or the text.
    final far = os.isMac && keys.isMetaPressed;
    final key = event.logicalKey;
    void move(bg.BigMove to) => doc.move(to, select: shift);

    if (key == LogicalKeyboardKey.arrowLeft) {
      move(far ? bg.BigMove.lineStart : (word ? bg.BigMove.wordLeft : bg.BigMove.left));
    } else if (key == LogicalKeyboardKey.arrowRight) {
      move(far ? bg.BigMove.lineEnd : (word ? bg.BigMove.wordRight : bg.BigMove.right));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      move(far ? bg.BigMove.start : bg.BigMove.up);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      move(far ? bg.BigMove.end : bg.BigMove.down);
    } else if (key == LogicalKeyboardKey.home) {
      move(command ? bg.BigMove.start : bg.BigMove.lineStart);
    } else if (key == LogicalKeyboardKey.end) {
      move(command ? bg.BigMove.end : bg.BigMove.lineEnd);
    } else if (key == LogicalKeyboardKey.pageUp) {
      move(bg.BigMove.pageUp);
    } else if (key == LogicalKeyboardKey.pageDown) {
      move(bg.BigMove.pageDown);
    } else if (key == LogicalKeyboardKey.backspace) {
      doc.delete(far ? bg.BigDelete.lineBack : (word ? bg.BigDelete.wordBack : bg.BigDelete.back));
    } else if (key == LogicalKeyboardKey.delete) {
      doc.delete(word ? bg.BigDelete.wordForward : bg.BigDelete.forward);
    } else if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && !command) {
      doc.insert('\n');
    } else if (key == LogicalKeyboardKey.tab && !command && !keys.isControlPressed) {
      doc.insert('\t');
    } else if (key == LogicalKeyboardKey.escape && doc.bar != null) {
      doc.closeBar();
    } else if (key == LogicalKeyboardKey.escape && doc.state.selected) {
      doc.deselect();
    } else if (command && key == LogicalKeyboardKey.keyA) {
      doc.selectAll();
    } else if (command && key == LogicalKeyboardKey.keyC) {
      doc.copy();
    } else if (command && key == LogicalKeyboardKey.keyX) {
      doc.cut();
    } else if (command && key == LogicalKeyboardKey.keyV) {
      doc.paste();
    } else if (command && key == LogicalKeyboardKey.keyZ) {
      shift ? doc.redo() : doc.undo();
    } else if (command && !os.isMac && key == LogicalKeyboardKey.keyY) {
      doc.redo();
    } else if (command && !keys.isAltPressed && replaceKey(key, shift: shift)) {
      doc.openBar(BigBar.find, replace: true);
    } else if (command && key == LogicalKeyboardKey.keyF) {
      doc.openBar(BigBar.find);
    } else if (command && key == LogicalKeyboardKey.keyG) {
      doc.findOrOpen(forward: !shift);
    } else if (command && key == LogicalKeyboardKey.keyL) {
      doc.openBar(BigBar.line);
    } else if (os.isMac && keys.isControlPressed && key == LogicalKeyboardKey.keyG) {
      doc.openBar(BigBar.line);
    } else if (command && key == LogicalKeyboardKey.keyS) {
      widget.onSave();
    } else {
      // Typed text comes in through the input connection.
      return KeyEventResult.ignored;
    }
    _wake();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      // The font follows the terminal's, and the bar follows the file's jq.
      listenable: Listenable.merge([core.settings, doc, file]),
      builder: (context, _) {
        final size = core.settings.fontSize;
        final style = TextStyle(fontFamily: t.mono, fontFamilyFallback: os.monoFontFallback, fontSize: size, height: 1.5, color: t.tx);
        final look = BigLook(
          text: style,
          number: style.copyWith(fontSize: size - 1, height: 1.5 * size / (size - 1), color: t.t3),
          numberNow: t.t2,
          line: t.f1,
          selection: t.accent.withValues(alpha: t.dark ? .32 : .22),
          hit: t.warn.withValues(alpha: .3),
          caret: t.accentText,
          thumb: t.t3.withValues(alpha: .45),
          json: file.isJson ? syntaxTheme(t) : null,
        );
        final view = Focus(
          focusNode: file.focus,
          onKeyEvent: _key,
          child: MouseRegion(
            cursor: SystemMouseCursors.text,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false, overscroll: false, physics: const ClampingScrollPhysics()),
              child: Scrollable(
                controller: doc.vertical,
                viewportBuilder: (context, vertical) => Scrollable(
                  controller: doc.horizontal,
                  axisDirection: AxisDirection.right,
                  viewportBuilder: (context, horizontal) => BigView(
                    key: _view,
                    doc: doc,
                    vertical: vertical,
                    horizontal: horizontal,
                    look: look,
                    focused: file.focus.hasFocus,
                    blink: _blink,
                    composing: _composing,
                    onDown: () {
                      file.focus.requestFocus();
                      _wake();
                    },
                    onLaidOut: _placeInput,
                    onMenu: _menu,
                  ),
                ),
              ),
            ),
          ),
        );
        return Column(
          children: [
            if (doc.bar != null) _Bar(file: file),
            Expanded(child: view),
          ],
        );
      },
    );
  }
}

/// The bar over a big file: finding text, asking with jq, or going to a line.
class _Bar extends StatelessWidget {
  const _Bar({required this.file});
  final EditorFile file;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final doc = file.bigDoc!;
    if (doc.bar == BigBar.find) {
      return FindBar(
        file: file,
        find: doc.query,
        findFocus: doc.queryFocus,
        replacement: doc.replacement,
        replacementFocus: doc.replacementFocus,
        replacing: doc.replacing,
        matchCase: doc.matchCase,
        pattern: doc.pattern,
        status: doc.barStatus,
        found: doc.finding != null && !doc.invalid && doc.count != 0,
        onReplacing: doc.toggleReplacing,
        onMatchCase: doc.toggleCase,
        onPattern: doc.togglePattern,
        onNext: () => doc.find(forward: true),
        onPrevious: () => doc.find(forward: false),
        onReplace: doc.replaceMatch,
        onReplaceAll: doc.replaceAll,
        onClose: doc.closeBar,
        bottom: 2,
        shortcuts: {
          // Find next and previous also work while typing the query.
          SingleActivator(LogicalKeyboardKey.keyG, meta: os.isMac, control: !os.isMac): () => doc.findOrOpen(forward: true),
          SingleActivator(LogicalKeyboardKey.keyG, meta: os.isMac, control: !os.isMac, shift: true): () => doc.findOrOpen(forward: false),
        },
      );
    }
    return FindPanel(
      width: 400,
      bottom: 2,
      shortcuts: {const SingleActivator(LogicalKeyboardKey.escape): doc.closeBar},
      child: Row(
        children: [
          Expanded(
            child: WField(
              controller: doc.query,
              focusNode: doc.queryFocus,
              hint: 'Go to line',
              height: 26,
              radius: 7,
              fontSize: 12.5,
              padding: const EdgeInsets.only(left: 8, right: 4),
              onSubmitted: (_) {
                doc.goToTyped();
                // A number that is none keeps the keyboard in the box.
                if (doc.bar != null) doc.queryFocus.requestFocus();
              },
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 62),
            child: Text(doc.barStatus, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
          ),
          WIconButton(icon: LucideIcons300.x, label: 'Close', size: 24, iconSize: 13, onTap: doc.closeBar),
        ],
      ),
    );
  }
}
