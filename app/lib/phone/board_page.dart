import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' as m show Theme;
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../features/board/board_ai.dart';
import '../features/board/board_keep.dart';
import '../features/board/board_make.dart';
import '../features/board/board_model.dart';
import '../features/board/board_paint.dart';
import '../features/board/board_present.dart';
import '../theme/tokens.dart';
import 'ask_sheet.dart' show askModel;
import 'board_touch.dart';
import 'icons.dart';
import 'look.dart';
import 'parts.dart';

/// Opens a kept board, or a new one without an [id].
void openBoard(BuildContext context, [String? id]) => unawaited(Navigator.of(context).push(pageOf<void>((_) => BoardPage(id))));

/// Asks first. True when it is gone.
Future<bool> deleteBoard(BuildContext context, String id, String name) async {
  final yes = await askSheet(context, title: 'Delete “$name”?', text: 'It goes from all your devices.', yes: 'Delete', danger: true);
  if (!yes) return false;
  try {
    await keptBoards.delete(id);
    return true;
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
    return false;
  }
}

/// Asks for another name.
Future<void> renameBoard(BuildContext context, String id, String name) async {
  final said = await askText(context, title: 'Rename this board', yes: 'Rename', hint: 'Name', start: name);
  if (said == null || said == name) return;
  try {
    await keptBoards.rename(id, said);
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
  }
}

/// One board, to look at and draw on. What changes is saved by itself.
class BoardPage extends StatefulWidget {
  const BoardPage(this.id, {super.key});
  final String? id;

  @override
  State<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends State<BoardPage> {
  final _hands = GlobalKey<BoardTouchState>();
  KeptBoard? _kept;
  String? _problem;

  /// The AI's name, when one is set up.
  String? _model;
  AiRun? _run;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
    unawaited(
      askModel().then((model) {
        if (mounted) setState(() => _model = model);
      }),
    );
  }

  Future<void> _open() async {
    final id = widget.id;
    KeptBoard? kept;
    try {
      kept = id == null ? keptBoards.keep(Board(), name: 'Untitled board') : await keptBoards.read(id);
    } on Object catch (e) {
      if (mounted) setState(() => _problem = sayError(e));
      return;
    }
    if (!mounted) {
      unawaited(kept?.shut());
      return;
    }
    if (kept == null) {
      unawaited(keptBoards.reload());
      return setState(() => _problem = 'This board was deleted.');
    }
    kept
      ..addListener(_keptChanged)
      ..board.addListener(_redraw);
    setState(() => _kept = kept);
  }

  @override
  void dispose() {
    if (_run case final run? when !run.done) run.stop();
    if (_kept case final kept?) {
      kept
        ..removeListener(_keptChanged)
        ..board.removeListener(_redraw);
      unawaited(kept.shut());
    }
    super.dispose();
  }

  void _redraw() => setState(() {});

  bool _told = false;
  void _keptChanged() {
    final kept = _kept!;
    if (kept.gone && !_told) {
      _told = true;
      core.notes.show('“${kept.name}” was deleted on another device.');
      // Whatever lies over the board goes too.
      Navigator.of(context).popUntil((route) => route == ModalRoute.of(context));
      Navigator.of(context).pop();
      return;
    }
    setState(() {});
  }

  Board get _board => _kept!.board;

  // ------------------------------------------------------------ what the tools do

  void _tool(BoardTool tool) {
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(HapticFeedback.selectionClick());
    _hands.currentState?.arrowFrom = null;
    if (tool != BoardTool.select) _board.picked.clear();
    _board.tool = _board.tool == tool ? BoardTool.select : tool;
    if (_board.tool == BoardTool.pen && _board.penKind == 'eraser') _board.penKind = 'pen';
  }

  void _shapes(BuildContext at) {
    MenuChoice shape(String name, PhIcon icon, String shape) => MenuChoice(name, icon, () {
      _board.nextShape = shape;
      _on(BoardTool.shape);
    });
    unawaited(
      showMenuOf(at, [
        shape('Box', PhIcon.rectangle, 'round'),
        shape('Circle', PhIcon.circleFill, 'ellipse'),
        shape('Diamond', PhIcon.diamond, 'diamond'),
        MenuChoice('Mind Map', PhIcon.treeStructure, () => _on(BoardTool.mind)),
        MenuChoice('Table', PhIcon.table, () => _on(BoardTool.table)),
        MenuChoice('Frame', PhIcon.frameCorners, () => _on(BoardTool.frame)),
      ]),
    );
  }

  /// Turns a tool on, also when it was on for another shape.
  void _on(BoardTool tool) {
    _board.tool = BoardTool.select;
    _tool(tool);
  }

  String get _hint => switch (_board.tool) {
    BoardTool.sticky => 'Tap where the note goes',
    BoardTool.text => 'Tap where the text goes',
    BoardTool.arrow => 'Drag from one thing to another',
    BoardTool.mind => 'Tap where the first idea goes',
    BoardTool.table => 'Tap where the table goes',
    BoardTool.frame => 'Tap where the frame starts',
    _ => 'Tap where it goes',
  };

  void _hold(BoardItem? item, Offset global, Offset at) {
    final board = _board;
    void change(void Function() does) {
      does();
      board.commit();
    }

    unawaited(
      showMenuAt(context, global & Size.zero, [
        if (item == null) ...[
          MenuChoice('Note Here', PhIcon.note, () => _put(BoardTool.sticky, at)),
          MenuChoice('Text Here', PhIcon.textT, () => _put(BoardTool.text, at)),
          MenuChoice('Show Everything', PhIcon.arrowsOut, () => _hands.currentState?.fit()),
        ] else ...[
          if (item.kind == ItemKind.arrow)
            MenuChoice(item.text.isEmpty ? 'Add Words' : 'Change the Words', PhIcon.textT, () => _words(item))
          else if (item.kind == ItemKind.frame)
            MenuChoice('Rename', PhIcon.textT, () => _words(item))
          else if (item.kind != ItemKind.pen && item.kind != ItemKind.image)
            MenuChoice('Change the Words', PhIcon.textT, () => _hands.currentState?.type(item, at: at)),
          if (item.kind == ItemKind.mind) ...[
            MenuChoice('Add an Idea', PhIcon.plus, () => _hands.currentState?.idea(item, under: true)),
            if (board.childrenOf(item.id).isNotEmpty)
              MenuChoice(item.collapsed ? 'Unfold' : 'Fold', PhIcon.treeStructure, () => change(() => item.collapsed = !item.collapsed)),
          ],
          if (item.kind == ItemKind.table) ...[
            MenuChoice('Add a Row', PhIcon.plus, () => addToTable(board, item, column: false)),
            MenuChoice('Add a Column', PhIcon.plus, () => addToTable(board, item, column: true)),
          ],
          if (item.kind != ItemKind.image && item.kind != ItemKind.widget) MenuChoice('Colour', PhIcon.palette, () => unawaited(_colours(item))),
          if (item.kind != ItemKind.arrow) ...[
            MenuChoice('Duplicate', PhIcon.copy, board.duplicatePicked),
            MenuChoice('Bring to Front', PhIcon.stack, () => board.reorder(front: true)),
            MenuChoice('Send to Back', PhIcon.stackSimple, () => board.reorder(front: false)),
          ],
          MenuChoice('Delete', PhIcon.trash, board.removePicked, danger: true),
        ],
      ]),
    );
  }

  void _put(BoardTool tool, Offset at) {
    if (makeThing(_board, tool, at) case final item?) _hands.currentState?.type(item);
  }

  Future<void> _words(BoardItem item) async {
    final frame = item.kind == ItemKind.frame;
    final said = await askText(
      context,
      title: frame ? 'Rename this frame' : 'Words on this arrow',
      yes: frame ? 'Rename' : 'Save',
      hint: frame ? 'Name' : 'Like Yes or No',
      start: item.text,
      mayBeEmpty: !frame,
    );
    // It may have gone, or come anew, while the name was typed.
    final now = _board.item(item.id);
    if (said == null || now == null) return;
    now.text = said;
    _board.commit();
  }

  Future<void> _colours(BoardItem item) async {
    final line = item.kind == ItemKind.arrow || item.kind == ItemKind.pen;
    final words = item.kind == ItemKind.text;
    final now = line ? item.stroke : (words ? item.ink : item.fill);
    final picked = await showSheetOf<int>(
      context,
      (context) => _ColourSheet(
        colours: item.kind == ItemKind.sticky ? BoardColors.paper : [...BoardColors.hues, ...BoardColors.neutrals],
        now: now,
        plain: item.kind != ItemKind.sticky,
      ),
    );
    final thing = _board.item(item.id);
    if (picked == null || thing == null) return;
    final colour = picked == 0 ? null : picked;
    if (line) {
      thing.stroke = colour;
    } else if (words) {
      thing.ink = colour;
    } else {
      thing.fill = colour;
    }
    _board.commit();
  }

  void _more(BuildContext at) {
    final kept = _kept!;
    unawaited(
      showMenuOf(at, [
        MenuChoice('Rename', PhIcon.pencilSimple, () => unawaited(renameBoard(context, kept.id, kept.name))),
        MenuChoice('Show Everything', PhIcon.arrowsOut, () => _hands.currentState?.fit()),
        if (_board.canRedo) MenuChoice('Redo', PhIcon.arrowUUpRight, _board.redo),
        MenuChoice('Delete Board', PhIcon.trash, () => unawaited(_delete()), danger: true),
      ]),
    );
  }

  Future<void> _delete() async {
    final kept = _kept!;
    // A new one with nothing on it was never kept.
    if (kept.board.items.isEmpty && keptBoards.byId(kept.id) == null) return Navigator.of(context).pop();
    _told = true;
    final gone = await deleteBoard(context, kept.id, kept.name);
    _told = false;
    if (!gone || !mounted) return;
    kept.gone = true;
    Navigator.of(context).pop();
  }

  void _present() {
    FocusManager.instance.primaryFocus?.unfocus();
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    unawaited(
      Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          pageBuilder: (context, _, _) => boardTheme(
            dark: dark,
            child: Present(
              board: _board,
              close: RoundButton(PhIcon.x, label: 'Close', floats: true, onTap: () => Navigator.of(context).pop()),
            ),
          ),
          transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ AI

  String? get _picked {
    final board = _board;
    if (board.picked.isEmpty) return null;
    if (board.picked.length > 1) return 'these ${board.picked.length}';
    final item = board.item(board.picked.first);
    if (item == null) return null;
    // Without the signs that make words bold.
    final words = item.text.trim().split('\n').first.replaceAll(RegExp(r'[*_`~#]+'), '').trim();
    if (words.isEmpty) return 'this';
    return '“${words.length > 18 ? '${words.substring(0, 17).trimRight()}…' : words}”';
  }

  Future<void> _ask() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final board = _board, about = {...board.picked}, name = _picked;
    final said = await showSheetOf<String>(context, (_) => _AiSheet(_model!, name, aiIdeas(board, about)), mayDismiss: false);
    if (said == null || !mounted) return;
    final spot = about.isEmpty ? _hands.currentState?.middle ?? Offset.zero : (board.item(about.first)?.rect.topLeft ?? Offset.zero);
    final context_ = AiRun.context(board, about, spot);
    late final AiRun run;
    run = AiRun(
      board: board,
      anchor: spot,
      onChange: () {
        if (!mounted) return;
        setState(() {});
        if (!run.done || _run != run) return;
        _kept?.held = false;
        setState(() => _run = null);
        if (run.error case final error?) return core.notes.show(error, bad: true);
        Rect? box;
        // The answer together with what it is about.
        for (final id in {...run.made, if (run.made.isNotEmpty) ...about}) {
          final item = board.item(id);
          if (item != null && item.kind != ItemKind.arrow) box = box?.expandToInclude(item.rect) ?? item.rect;
        }
        if (box != null) _hands.currentState?.fit(only: box);
      },
    );
    // Nothing from other devices comes between its lines.
    _kept?.held = true;
    setState(() => _run = run);
    run.start(
      context_.isEmpty
          ? said
          : 'This is on the board now, one thing per line, with places measured from the spot:\n$context_\n\nThe request, about those things: $said',
    );
  }

  // ------------------------------------------------------------ the page

  @override
  Widget build(BuildContext context) {
    final kept = _kept;
    final safe = MediaQuery.paddingOf(context), keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final sides = you ? 4.0 : 12.0;
    if (kept == null) {
      return Ground(
        child: Stack(
          children: [
            if (_problem case final problem?)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(sentence(problem), textAlign: TextAlign.center, style: sys(16, Look.of(context).t2, line: 21)),
                ),
              )
            else
              const Center(child: Spinner(size: 28)),
            Positioned(
              top: safe.top + (you ? 6 : 2),
              left: sides,
              right: sides,
              child: TopBar(title: keptBoards.byId(widget.id ?? '')?.name ?? 'Board'),
            ),
          ],
        ),
      );
    }
    final board = kept.board, typing = board.item(board.editing);
    final bar = _bar(context);
    final under = safe.bottom + 6 + _Tools.height + (bar == null ? 0 : _barHeight + 8);
    return Ground(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Words on a board are typed in the computers' own text box, which
          // takes the keyboard's look from here.
          boardTheme(
            dark: Look.of(context).dark,
            child: BoardTouch(
              key: _hands,
              board: board,
              room: EdgeInsets.only(top: safe.top + 48, bottom: under),
              onHold: _hold,
              onWords: (item) => unawaited(_words(item)),
              onBusy: (busy) => kept.held = busy,
            ),
          ),
          const TopFade(),
          if (board.items.isEmpty && board.tool == BoardTool.select)
            IgnorePointer(
              child: Padding(
                padding: EdgeInsets.fromLTRB(32, safe.top + 48, 32, under),
                child: Center(
                  child: Text(
                    'Nothing here yet. Pick a tool below, then tap the board.',
                    textAlign: TextAlign.center,
                    style: sys(17, Look.of(context).t2, line: 22),
                  ),
                ),
              ),
            ),
          Positioned(
            top: safe.top + (you ? 6 : 2),
            left: sides,
            right: sides,
            child: TopBar(
              title: kept.name,
              sub: kept.saved && (kept.allSaved || board.items.isEmpty) ? 'Saved' : 'Saving…',
              end: Builder(
                builder: (at) => ButtonPair([(PhIcon.play, 'Present', board.items.isEmpty ? null : _present), (PhIcon.dotsThree, 'More', () => _more(at))]),
              ),
            ),
          ),
          if (typing != null)
            Positioned(
              right: 12,
              left: 12,
              bottom: (keyboard > 0 ? keyboard : safe.bottom) + 8,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  if (typing.kind == ItemKind.mind) ...[
                    if (typing.parent != null) _small('Next Idea', () => _idea(typing, under: false)),
                    _small('Idea Under It', () => _idea(typing, under: true)),
                  ],
                  _small('Done', () => FocusManager.instance.primaryFocus?.unfocus(), main: true),
                ],
              ),
            )
          else
            Positioned(
              left: 12,
              right: 12,
              bottom: safe.bottom + 6,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  ?bar,
                  _Tools(
                    board: board,
                    onTool: _tool,
                    onShapes: _shapes,
                    onUndo: board.canUndo && _run == null
                        ? () {
                            unawaited(HapticFeedback.selectionClick());
                            board.undo();
                          }
                        : null,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _small(String label, VoidCallback onTap, {bool main = false}) => SolidButton(label, main: main, round: true, height: 40, size: 16, onTap: onTap);

  void _idea(BoardItem from, {required bool under}) {
    // The words so far are kept as the keyboard goes to the next one.
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => _hands.currentState?.idea(from, under: under));
  }

  static const _barHeight = 48.0;

  /// Over the tools: what the tool in use needs, how the AI gets on, or the
  /// way to ask it.
  Widget? _bar(BuildContext context) {
    final l = Look.of(context), board = _board, run = _run;
    Widget glass(Widget child) => Glass(
      radius: you ? 16 : _barHeight / 2,
      child: SizedBox(height: _barHeight, child: child),
    );
    if (run != null) {
      return glass(
        Row(
          children: [
            const SizedBox(width: 14),
            const Spinner(size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                run.count == 0 ? 'Thinking…' : 'Drawing… ${run.count} ${run.count == 1 ? 'thing' : 'things'}',
                style: sys(17, l.tx, line: 22).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
            SolidButton('Stop', round: true, height: 36, size: 15, onTap: run.stop),
            const SizedBox(width: 6),
          ],
        ),
      );
    }
    if (board.tool == BoardTool.pen) return glass(_Pens(board));
    if (board.tool != BoardTool.select) {
      return glass(Center(child: Text(_hint, style: sys(16, l.tx, line: 21))));
    }
    if (_model == null) return null;
    final name = _picked;
    return Tap(
      onTap: () => unawaited(_ask()),
      round: 16,
      child: glass(
        Row(
          children: [
            const SizedBox(width: 14),
            Ph(PhIcon.sparkle, size: 19, color: l.tx),
            const SizedBox(width: 10),
            Expanded(
              child: Text(name == null ? 'Draw with AI' : 'Change $name with AI', maxLines: 1, overflow: TextOverflow.ellipsis, style: sys(17, l.t2, line: 22)),
            ),
            const SizedBox(width: 14),
          ],
        ),
      ),
    );
  }
}

/// Boards are drawn with the computers' colours, which their theme holds.
Widget boardTheme({required bool dark, required Widget child}) => m.Theme(
  data: sommeTheme(boardColours(dark: dark)),
  child: child,
);

/// The tools at the bottom.
class _Tools extends StatelessWidget {
  const _Tools({required this.board, required this.onTool, required this.onShapes, required this.onUndo});
  final Board board;
  final ValueChanged<BoardTool> onTool;
  final void Function(BuildContext at) onShapes;
  final VoidCallback? onUndo;

  static const height = 54.0;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context), tool = board.tool;
    Widget one(PhIcon icon, String label, VoidCallback? onTap, {bool on = false}) => Expanded(
      child: Tap(
        label: label,
        selected: on,
        onTap: onTap,
        scale: .9,
        round: 23,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: height - 8,
          decoration: BoxDecoration(color: on ? l.selected : l.selected.withValues(alpha: 0), borderRadius: BorderRadius.circular((height - 8) / 2)),
          child: Center(child: Ph(icon, size: 22, color: on ? l.blue : (onTap == null ? l.t2.withValues(alpha: .45) : l.tx))),
        ),
      ),
    );

    const shapes = {BoardTool.shape, BoardTool.mind, BoardTool.table, BoardTool.frame, BoardTool.chart, BoardTool.widget};
    return Glass(
      radius: height / 2,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            one(PhIcon.cursor, 'Pick', () => onTool(BoardTool.select), on: tool == BoardTool.select || tool == BoardTool.hand),
            Expanded(
              child: Builder(
                builder: (at) => Row(children: [one(PhIcon.rectangle, 'Shape', () => onShapes(at), on: shapes.contains(tool))]),
              ),
            ),
            one(PhIcon.textT, 'Text', () => onTool(BoardTool.text), on: tool == BoardTool.text),
            one(PhIcon.arrowUpRight, 'Arrow', () => onTool(BoardTool.arrow), on: tool == BoardTool.arrow),
            one(PhIcon.pencilSimple, 'Draw', () => onTool(BoardTool.pen), on: tool == BoardTool.pen),
            one(PhIcon.note, 'Note', () => onTool(BoardTool.sticky), on: tool == BoardTool.sticky),
            one(PhIcon.arrowUUpLeft, 'Undo', onUndo),
          ],
        ),
      ),
    );
  }
}

/// What draws: a pen in a few colours, a marker, and what rubs out.
class _Pens extends StatelessWidget {
  const _Pens(this.board);
  final Board board;

  static const _colours = [0xFFFF3B30, 0xFFFF9F0A, 0xFF34C759, 0xFF0A6CF0, 0xFF8E8E93];
  static const _names = ['Red', 'Orange', 'Green', 'Blue', 'Grey'];

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context), kind = board.penKind;
    void use(void Function() change) {
      unawaited(HapticFeedback.selectionClick());
      change();
      board.touch();
    }

    Widget sign(PhIcon icon, String label, String to) => Tap(
      label: label,
      selected: kind == to,
      scale: .9,
      round: 20,
      onTap: () => use(() => board.penKind = kind == to ? 'pen' : to),
      child: Container(
        width: 44,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: kind == to ? l.selected : null, borderRadius: BorderRadius.circular(20)),
        child: Ph(icon, size: 21, color: kind == to ? l.blue : l.tx),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final (i, colour) in _colours.indexed)
            Tap(
              label: _names[i],
              selected: kind != 'eraser' && board.penColor == colour,
              scale: .9,
              round: 20,
              onTap: () => use(() {
                board.penColor = colour;
                if (kind == 'eraser') board.penKind = 'pen';
              }),
              child: SizedBox(
                width: 40,
                height: 40,
                child: Center(child: _Dot(Color(colour), on: kind != 'eraser' && board.penColor == colour, size: 24)),
              ),
            ),
          sign(PhIcon.highlighter, 'Marker', 'marker'),
          sign(PhIcon.eraser, 'Rub out', 'eraser'),
        ],
      ),
    );
  }
}

/// A colour to pick, with a ring when it is the one in use.
class _Dot extends StatelessWidget {
  const _Dot(this.colour, {required this.on, required this.size});
  final Color colour;
  final bool on;
  final double size;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Container(
      width: size + 8,
      height: size + 8,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: on ? l.tx : l.tx.withValues(alpha: 0), width: 2),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colour,
          shape: BoxShape.circle,
          border: Border.all(color: l.rim, width: .5),
        ),
      ),
    );
  }
}

/// Gives the colour that was tapped, or 0 for the plain one.
class _ColourSheet extends StatelessWidget {
  const _ColourSheet({required this.colours, required this.now, required this.plain});
  final List<int> colours;
  final int? now;
  final bool plain;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Colour',
          textAlign: TextAlign.center,
          style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, box) => Wrap(
            runSpacing: 6,
            children: [
              for (final (i, colour) in colours.indexed)
                Tap(
                  label: 'Colour ${i + 1}',
                  selected: colour == now,
                  scale: .9,
                  round: 26,
                  onTap: () => Navigator.of(context).pop(colour),
                  child: SizedBox(
                    width: box.maxWidth / 6 - .01,
                    height: 50,
                    child: Center(child: _Dot(Color(colour), on: colour == now, size: 34)),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (plain) ...[SolidButton('No Colour', onTap: () => Navigator.of(context).pop(0)), const SizedBox(height: 8)],
        SolidButton('Cancel', onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// Asks what to draw, or what to change. Gives the words.
class _AiSheet extends StatefulWidget {
  const _AiSheet(this.model, this.about, this.ideas);
  final String model;
  final String? about;
  final List<String> ideas;

  @override
  State<_AiSheet> createState() => _AiSheetState();
}

class _AiSheetState extends State<_AiSheet> {
  final _box = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _box.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _go([String? idea]) {
    final said = (idea ?? _box.text).trim();
    if (said.isNotEmpty) Navigator.of(context).pop(said);
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context), about = widget.about;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          about == null ? 'Draw with AI' : 'Change $about',
          textAlign: TextAlign.center,
          style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
        ),
        const SizedBox(height: 4),
        Text(
          about == null ? '${widget.model} draws it on the board.' : '${widget.model} gets what is picked, and draws the answer.',
          textAlign: TextAlign.center,
          style: sys(16, l.t2, line: 21),
        ),
        const SizedBox(height: 12),
        LineField(
          controller: _box,
          focus: _focus,
          hint: about == null ? 'What should it draw?' : 'What should it do?',
          autofocus: true,
          done: TextInputAction.send,
          onChanged: (_) => setState(() {}),
          onDone: _go,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final idea in widget.ideas.take(4))
              SolidButton(
                idea.trim(),
                height: 36,
                size: 15,
                round: true,
                onTap: () {
                  // Some are only how a sentence starts.
                  if (!idea.endsWith(' ')) return _go(idea);
                  _box.value = TextEditingValue(
                    text: idea,
                    selection: TextSelection.collapsed(offset: idea.length),
                  );
                  _focus.requestFocus();
                  setState(() {});
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        SolidButton(about == null ? 'Draw' : 'Ask', main: true, onTap: _box.text.trim().isEmpty ? null : _go),
        const SizedBox(height: 8),
        SolidButton('Cancel', onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}
