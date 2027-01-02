import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../src/rust/api/notes.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/pressable.dart';
import 'note_card.dart';
import 'notes_model.dart';

/// A note's text, typed straight in, as on Windows' Sticky Notes: drawn
/// with its ticks and Run buttons, and a click there types. It keeps
/// itself a moment after the typing stops, and when the caret leaves.
class NoteEditor extends StatefulWidget {
  const NoteEditor({super.key, required this.note, required this.onRun, this.maxBlocks, this.dropEmpty = false});
  final rs.NoteDto note;
  final ValueChanged<String>? onRun;

  /// A new note left with nothing typed goes when the caret leaves it, as
  /// a blank card on the Notes page does.
  final bool dropEmpty;

  /// Lines shown while not typing, then how many more.
  final int? maxBlocks;

  @override
  State<NoteEditor> createState() => NoteEditorState();
}

class NoteEditorState extends State<NoteEditor> {
  late rs.NoteDto _note = widget.note;
  late final String _key = stickies.paperKey(widget.note);
  late final _text = TextEditingController(text: widget.note.body);
  late final _title = TextEditingController(text: widget.note.title);
  final _focus = FocusNode(debugLabel: 'note');
  final _titleFocus = FocusNode(debugLabel: 'note title');
  Timer? _timer;

  /// Saves one after another, so a new note is made once.
  Future<void> _chain = Future.value();

  /// Typing in it: the field is there, with the caret or about to get it.
  bool get typing => _editing;
  bool _editing = false;
  late bool _wasEmpty = widget.note.body.isEmpty;

  bool get _focused => _focus.hasFocus || _titleFocus.hasFocus;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_moved);
    _titleFocus.addListener(_moved);
    _text.addListener(_typed);
    _title.addListener(_typed);
    // Text from a terminal: kept at once.
    if (widget.note.id.isEmpty && widget.note.body.trim().isNotEmpty) _save();
    _maybeFocus();
  }

  @override
  void didUpdateWidget(NoteEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.note.id.isNotEmpty || _note.id.isEmpty) _note = widget.note;
    // Changed from elsewhere, a tick or another computer: shown when not
    // typing here.
    if (!typing && _timer == null) {
      if (widget.note.body != _text.text) _text.text = widget.note.body;
      if (widget.note.title != _title.text) _title.text = widget.note.title;
    }
    _maybeFocus();
  }

  @override
  void dispose() {
    _save();
    _timer?.cancel();
    _focus.dispose();
    _titleFocus.dispose();
    _text.dispose();
    _title.dispose();
    super.dispose();
  }

  void _maybeFocus() {
    if (!stickies.takeFocus(_key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) edit(atStart: true);
    });
  }

  /// Puts the caret in: at the end, or at the start of a new note.
  void edit({bool atStart = false}) {
    _text.selection = TextSelection.collapsed(offset: atStart ? 0 : _text.text.length);
    if (_editing) {
      _focus.requestFocus();
      return;
    }
    // The field is drawn first: a focus node not in the tree takes no caret.
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editing) _focus.requestFocus();
    });
  }

  void _typed() {
    if (!typing) return;
    // The tip shows on an empty note only.
    if (_text.text.isEmpty != _wasEmpty) setState(() => _wasEmpty = _text.text.isEmpty);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 400), _save);
  }

  void _moved() {
    if (!mounted) return;
    if (!_focused) {
      _editing = false;
      _save();
      final empty = _text.text.trim().isEmpty && _title.text.trim().isEmpty;
      if (empty && _note.id.isEmpty && widget.dropEmpty) {
        stickies.drop();
      } else if (empty && _note.id.isNotEmpty) {
        // A note emptied goes, as one never typed in.
        final id = _note.id;
        _chain = _chain.then((_) => stickies.delete(id));
        core.notes.show('Removed the empty note');
      }
    }
    setState(() {});
  }

  void _save() {
    _timer?.cancel();
    _timer = null;
    final body = _text.text, title = _title.text;
    _chain = _chain.then((_) => _write(body, title));
  }

  Future<void> _write(String body, String title) async {
    final note = _note;
    if (body == note.body && title == note.title && note.id.isNotEmpty) return;
    // An empty note is not kept.
    if (body.trim().isEmpty && title.trim().isEmpty) return;
    final saved = await stickies.save(note.copyWith(body: body, title: title), draftKey: note.id.isEmpty ? _key : null);
    if (saved != null) _note = saved;
  }

  /// Keeps what is typed now, then hands back the note as kept.
  Future<rs.NoteDto> flush() async {
    _save();
    await _chain;
    return _note.copyWith(body: _text.text, title: _title.text);
  }

  void _color(String color) {
    if (_note.id.isEmpty) {
      _note = _note.copyWith(color: color);
      stickies.setDraft(_note);
      return;
    }
    _timer?.cancel();
    _timer = null;
    final note = _note.copyWith(body: _text.text, title: _title.text, color: color);
    _chain = _chain.then((_) async {
      final saved = await stickies.save(note);
      if (saved != null) _note = saved;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final text = t.body.copyWith(height: 1.45);
    final hasTitle = _note.title.trim().isNotEmpty || _title.text.isNotEmpty;
    final escape = <ShortcutActivator, VoidCallback>{const SingleActivator(LogicalKeyboardKey.escape): () => FocusScope.of(context).unfocus()};
    if (!typing) {
      final shown = _note.copyWith(body: _text.text);
      final empty = _text.text.trim().isEmpty && _title.text.trim().isEmpty;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: edit,
        child: MouseRegion(
          cursor: SystemMouseCursors.text,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasTitle)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(_title.text, style: t.title),
                ),
              if (empty)
                Text('Type a note', style: text.copyWith(color: t.t3))
              else
                NoteBody(note: shown, onRun: widget.onRun, maxBlocks: widget.maxBlocks),
            ],
          ),
        ),
      );
    }
    return CallbackShortcuts(
      bindings: escape,
      // The colours under the text are in the field's tap region: a click
      // there keeps the caret.
      child: TextFieldTapRegion(
       child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasTitle)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _field(t, _title, _titleFocus, t.title, 'Title', lines: 1),
            ),
          _field(t, _text, _focus, text, 'Type a note'),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final c in noteColors) NoteSwatch(color: c, on: _note.color == c, onTap: () => _color(c)),
              const Spacer(),
              Text('Esc to finish', style: t.caption),
            ],
          ),
          if (_text.text.isEmpty) ...[
            const SizedBox(height: 4),
            Text('- [ ] makes a checkbox. A line in `backticks` gets a Run button.', style: t.caption),
          ],
        ],
       ),
      ),
    );
  }

  Widget _field(Tokens t, TextEditingController c, FocusNode f, TextStyle style, String hint, {int? lines}) => TextField(
    controller: c,
    focusNode: f,
    style: style,
    maxLines: lines,
    minLines: lines == null ? 2 : 1,
    keyboardType: lines == null ? TextInputType.multiline : TextInputType.text,
    cursorColor: t.accent,
    cursorWidth: 1.5,
    // A click on the note's own buttons keeps the caret: they sit in the
    // same tap region.
    onTapOutside: (_) => f.unfocus(),
    decoration: InputDecoration(
      isCollapsed: true,
      border: InputBorder.none,
      hintText: hint,
      hintStyle: style.copyWith(color: t.t3),
    ),
  );
}

/// One colour to pick for a note.
class NoteSwatch extends StatelessWidget {
  const NoteSwatch({super.key, required this.color, required this.on, required this.onTap});
  final String color;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final plain = color.isEmpty;
    return Pressable(
      radius: 12,
      label: plain ? 'No colour' : color,
      selected: on,
      onTap: onTap,
      builder: (context, s) => Padding(
        padding: const EdgeInsets.all(3),
        child: AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: plain ? t.card : noteColor(t, color),
            shape: BoxShape.circle,
            border: Border.all(color: on ? t.tx : (plain ? t.line2 : t.line), width: on ? 2 : 1),
          ),
          child: plain ? AppIcon(LucideIcons300.ban, size: 9, color: t.t3) : null,
        ),
      ),
    );
  }
}
