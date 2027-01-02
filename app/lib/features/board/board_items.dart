import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import 'board_formula.dart';
import 'board_model.dart';
import 'board_paint.dart';

/// How a board looks in this theme: the ground, a card, and the ink.
class BoardLook {
  BoardLook(this.t);
  final Tokens t;
  bool get dark => t.dark;
  Color get ink => dark ? const Color(0xFFF2F2F7) : const Color(0xFF1C1C1E);
  Color get card => dark ? const Color(0xFF2C2C2E) : Colors.white;
  Color get cardRim => dark ? const Color(0xFF48484A) : const Color(0xFFD1D1D6);
  Color get line => dark ? const Color(0xFF8E8E93) : const Color(0xFF3A3A3C);
  Color get faint => dark ? const Color(0x33FFFFFF) : const Color(0x22000000);
  Color get frame => dark ? const Color(0xFF1E1E21) : Colors.white;

  Color fillOf(BoardItem item) => switch (item.kind) {
    ItemKind.sticky => Color(item.fill ?? BoardColors.paper.first),
    ItemKind.shape => item.fill != null ? Color(item.fill!) : card,
    ItemKind.table || ItemKind.chart => item.fill != null ? Color(item.fill!) : card,
    ItemKind.frame => item.fill != null ? Color(item.fill!) : frame,
    _ => item.fill != null ? Color(item.fill!) : Colors.transparent,
  };

  Color inkOf(BoardItem item) {
    if (item.ink != null) return Color(item.ink!);
    return switch (item.kind) {
      ItemKind.sticky => BoardColors.inkOn(fillOf(item)),
      ItemKind.shape when item.fill != null => BoardColors.inkOn(Color(item.fill!)),
      _ => ink,
    };
  }

  Color strokeOf(BoardItem item) => item.stroke != null ? Color(item.stroke!) : (item.kind == ItemKind.shape ? line : cardRim);
}

/// One thing on the board, drawn at its board size.
class ItemView extends StatelessWidget {
  const ItemView({super.key, required this.board, required this.item, required this.look, required this.onEditEnd});
  final Board board;
  final BoardItem item;
  final BoardLook look;

  /// The typing in this thing is done: with the text, and the key that
  /// ended it (Enter or Tab for mind maps, or null).
  final void Function(BoardItem item, String text, LogicalKeyboardKey? key) onEditEnd;

  bool get editing => board.editing == item.id;

  /// How many times things were built, in debug builds: tests check that a
  /// pan or pinch builds none.
  static int builds = 0;

  @override
  Widget build(BuildContext context) {
    assert(() {
      builds++;
      return true;
    }());
    return switch (item.kind) {
      ItemKind.sticky => _sticky(),
      ItemKind.text => _text(),
      ItemKind.shape => _shape(),
      ItemKind.mind => _mind(),
      ItemKind.table => TableItem(board: board, item: item, look: look),
      ItemKind.chart => _chart(),
      ItemKind.frame => _frame(),
      ItemKind.widget => WireItem(item: item, look: look, editor: editing ? _editor(TextAlign.center, look.inkOf(item)) : null),
      ItemKind.image => _image(),
      ItemKind.pen => CustomPaint(
        painter: PenPainter(points: item.points ?? const [], color: Color(item.stroke ?? 0xFFFF3B30), width: item.lineWidth, marker: item.pen == 'marker'),
      ),
      ItemKind.arrow => const SizedBox.shrink(),
    };
  }

  TextAlign get _align => switch (item.align) {
    'left' => TextAlign.left,
    'right' => TextAlign.right,
    _ => TextAlign.center,
  };

  Widget _words(Color ink, {TextAlign? align, EdgeInsets padding = const EdgeInsets.all(12), String empty = ''}) {
    final a = align ?? _align;
    if (editing) return Padding(padding: padding, child: _editor(a, ink));
    return Padding(
      padding: padding,
      child: Align(
        alignment: a == TextAlign.left ? Alignment.centerLeft : (a == TextAlign.right ? Alignment.centerRight : Alignment.center),
        child: item.text.isEmpty && empty.isNotEmpty
            ? Text(
                empty,
                style: TextStyle(fontSize: item.fontSize, color: ink.withValues(alpha: .35)),
              )
            : BoardText(item.text, size: item.fontSize, color: ink, align: a, bold: item.bold),
      ),
    );
  }

  Widget _editor(TextAlign align, Color ink) => _ItemEditor(
    key: ValueKey('edit-${item.id}'),
    item: item,
    align: align,
    ink: ink,
    mind: item.kind == ItemKind.mind,
    onDone: (text, key) => onEditEnd(item, text, key),
  );

  Widget _sticky() {
    final fill = look.fillOf(item);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(3),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: look.dark ? .35 : .12),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
          BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: 1, offset: const Offset(0, .5)),
        ],
      ),
      child: _words(look.inkOf(item), padding: const EdgeInsets.all(14), empty: 'Type something'),
    );
  }

  Widget _text() {
    return DecoratedBox(
      decoration: BoxDecoration(color: look.fillOf(item), borderRadius: BorderRadius.circular(6)),
      child: _words(look.inkOf(item), padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2), empty: 'Text'),
    );
  }

  Widget _shape() {
    return CustomPaint(
      painter: ShapePainter(shape: item.shape, fill: look.fillOf(item), stroke: look.strokeOf(item)),
      child: _words(look.inkOf(item), padding: EdgeInsets.symmetric(horizontal: item.shape == 'diamond' ? item.w * .18 : 12, vertical: 8)),
    );
  }

  Widget _mind() {
    final depth = board.depthOf(item);
    final color = Color(board.branchColor(item));
    final root = depth == 0;
    final fill = root ? color : (item.fill != null ? Color(item.fill!) : Color.alphaBlend(color.withValues(alpha: look.dark ? .22 : .12), look.card));
    final ink = item.ink != null ? Color(item.ink!) : (root ? BoardColors.inkOn(color) : look.ink);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(root ? 16 : 10),
        border: root ? null : Border.all(color: color.withValues(alpha: .8), width: depth == 1 ? 1.6 : 1),
        boxShadow: root ? [BoxShadow(color: color.withValues(alpha: .3), blurRadius: 14, offset: const Offset(0, 4))] : null,
      ),
      child: _words(
        ink,
        align: root ? TextAlign.center : TextAlign.left,
        padding: EdgeInsets.symmetric(horizontal: root ? 18 : 12, vertical: 6),
        empty: 'Idea',
      ),
    );
  }

  Widget _chart() {
    final table = board.item(item.source);
    final data = ChartData.from(table?.cells ?? item.cells ?? const []);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: look.fillOf(item),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: look.cardRim, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (item.text.isNotEmpty || editing)
              SizedBox(
                height: 24,
                child: editing
                    ? _editor(TextAlign.left, look.ink)
                    : BoardText(item.text, size: 14, color: look.ink, align: TextAlign.left, bold: true, maxLines: 1),
              ),
            Expanded(
              child: data.empty
                  ? Center(
                      child: Text('Add numbers to its table', style: TextStyle(fontSize: 13, color: look.ink.withValues(alpha: .5))),
                    )
                  : CustomPaint(
                      painter: ChartPainter(
                        kind: item.chart,
                        data: data,
                        ink: look.ink,
                        grid: look.faint,
                        revision: Object.hashAll([for (final row in table?.cells ?? item.cells ?? const <List<String>>[]) ...row]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _image() {
    final bytes = board.bytesOf(item.src);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: bytes == null
          ? ColoredBox(
              color: look.faint,
              child: Center(child: AppIcon(LucideIcons300.imageOff, size: 28, color: look.ink.withValues(alpha: .4))),
            )
          : Image.memory(
              bytes,
              fit: BoxFit.fill,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (context, error, stack) => ColoredBox(
                color: look.faint,
                child: Center(child: AppIcon(LucideIcons300.imageOff, size: 28, color: look.ink.withValues(alpha: .4))),
              ),
            ),
    );
  }

  Widget _frame() {
    final phone = item.preset == 'phone' || item.preset == 'tablet';
    final browser = item.preset == 'browser' || item.preset == 'desktop';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: look.fillOf(item),
              borderRadius: BorderRadius.circular(phone ? 40 : 10),
              border: Border.all(color: look.cardRim, width: phone ? 3 : 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: look.dark ? .4 : .08),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: browser
                ? Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      height: 40,
                      decoration: BoxDecoration(
                        color: look.faint.withValues(alpha: .5),
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: [
                          for (final c in const [0xFFFF5F57, 0xFFFEBC2E, 0xFF28C840])
                            Padding(
                              padding: const EdgeInsets.only(right: 7),
                              child: CircleAvatar(radius: 6, backgroundColor: Color(c)),
                            ),
                          const SizedBox(width: 20),
                          Expanded(
                            child: Container(
                              height: 24,
                              decoration: BoxDecoration(color: look.card, borderRadius: BorderRadius.circular(7)),
                            ),
                          ),
                          const SizedBox(width: 60),
                        ],
                      ),
                    ),
                  )
                : phone
                ? Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      margin: const EdgeInsets.only(top: 12),
                      width: 110,
                      height: 30,
                      decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(16)),
                    ),
                  )
                : null,
          ),
        ),
      ],
    );
  }
}

/// Where the words of a thing are typed.
class _ItemEditor extends StatefulWidget {
  const _ItemEditor({super.key, required this.item, required this.align, required this.ink, required this.mind, required this.onDone});
  final BoardItem item;
  final TextAlign align;
  final Color ink;
  final bool mind;
  final void Function(String text, LogicalKeyboardKey? key) onDone;

  @override
  State<_ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends State<_ItemEditor> {
  late final _text = TextEditingController(text: widget.item.text);
  late final _focus = FocusNode(onKeyEvent: _key);
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
    _focus.addListener(() {
      if (!_focus.hasFocus) _finish(null);
    });
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _finish(null);
      return KeyEventResult.handled;
    }
    // ⌘ Enter ends the typing anywhere. In a mind map Enter adds the next
    // idea, Tab one under it; Shift Enter starts a new line.
    if (event.logicalKey == LogicalKeyboardKey.enter && (keys.isMetaPressed || keys.isControlPressed)) {
      _finish(null);
      return KeyEventResult.handled;
    }
    if (widget.mind) {
      if (event.logicalKey == LogicalKeyboardKey.enter && !keys.isShiftPressed) {
        _finish(LogicalKeyboardKey.enter);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.tab) {
        _finish(LogicalKeyboardKey.tab);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _finish(LogicalKeyboardKey? key) {
    if (_done) return;
    _done = true;
    widget.onDone(_text.text, key);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: widget.item.fontSize, color: widget.ink, height: 1.32, fontWeight: widget.item.bold ? FontWeight.w600 : FontWeight.w400);
    return Center(
      child: TextField(
        controller: _text,
        focusNode: _focus,
        maxLines: null,
        textAlign: widget.align,
        style: style,
        cursorColor: widget.ink,
        decoration: const InputDecoration.collapsed(hintText: ''),
      ),
    );
  }
}

/// A table on the board: a grid of cells, the header row picked out, and
/// formulas worked out.
class TableItem extends StatelessWidget {
  const TableItem({super.key, required this.board, required this.item, required this.look});
  final Board board;
  final BoardItem item;
  final BoardLook look;

  @override
  Widget build(BuildContext context) {
    final cells = item.cells ?? const <List<String>>[];
    final rows = cells.length;
    final cols = cells.fold<int>(0, (m, r) => math.max(m, r.length));
    if (rows == 0 || cols == 0) return const SizedBox.shrink();
    final math0 = TableMath(cells);
    final rowH = item.h / rows, colW = item.w / cols;
    final edit = board.editing == item.id ? board.editCell : null;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: look.fillOf(item),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: look.cardRim, width: 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          children: [
            if (item.header)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: rowH,
                child: ColoredBox(color: look.faint.withValues(alpha: look.dark ? .35 : .5)),
              ),
            CustomPaint(size: Size(item.w, item.h), painter: _GridLines(rows, cols, look.cardRim)),
            for (var r = 0; r < rows; r++)
              for (var c = 0; c < cols; c++)
                Positioned(
                  left: c * colW,
                  top: r * rowH,
                  width: colW,
                  height: rowH,
                  child: edit == (r, c)
                      ? _CellEditor(
                          key: ValueKey('cell-${item.id}-$r-$c'),
                          board: board,
                          item: item,
                          row: r,
                          col: c,
                          style: _style(r, math0.number(r, c) != null),
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Align(
                            alignment: math0.number(r, c) != null && !(item.header && r == 0) ? Alignment.centerRight : Alignment.centerLeft,
                            child: Text(c < cells[r].length ? math0.shown(r, c) : '', maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(r, false)),
                          ),
                        ),
                ),
          ],
        ),
      ),
    );
  }

  TextStyle _style(int r, bool number) => TextStyle(
    fontSize: item.fontSize.clamp(10, 28) - 1,
    color: look.inkOf(item),
    fontWeight: item.header && r == 0 ? FontWeight.w600 : FontWeight.w400,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

class _GridLines extends CustomPainter {
  _GridLines(this.rows, this.cols, this.color);
  final int rows, cols;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = .8;
    for (var r = 1; r < rows; r++) {
      final y = size.height / rows * r;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
    for (var c = 1; c < cols; c++) {
      final x = size.width / cols * c;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
  }

  @override
  bool shouldRepaint(_GridLines old) => old.rows != rows || old.cols != cols || old.color != color;
}

/// Typing in one cell. Enter goes down, Tab goes right, as in a spreadsheet.
class _CellEditor extends StatefulWidget {
  const _CellEditor({super.key, required this.board, required this.item, required this.row, required this.col, required this.style});
  final Board board;
  final BoardItem item;
  final int row, col;
  final TextStyle style;

  @override
  State<_CellEditor> createState() => _CellEditorState();
}

class _CellEditorState extends State<_CellEditor> {
  late final _text = TextEditingController(text: widget.item.cells![widget.row].length > widget.col ? widget.item.cells![widget.row][widget.col] : '');
  late final _focus = FocusNode(onKeyEvent: _key);
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
    _focus.addListener(() {
      if (!_focus.hasFocus) _save(null);
    });
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _save(null);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      _save(shift ? (widget.row - 1, widget.col) : (widget.row + 1, widget.col));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      _save(shift ? (widget.row, widget.col - 1) : (widget.row, widget.col + 1));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Keeps the cell, and goes on to [next] when it is in the table.
  void _save((int, int)? next) {
    if (_done) return;
    _done = true;
    final cells = widget.item.cells!;
    final row = cells[widget.row];
    while (row.length <= widget.col) {
      row.add('');
    }
    row[widget.col] = _text.text;
    final board = widget.board;
    final cols = cells.fold<int>(0, (m, r) => math.max(m, r.length));
    if (next != null && next.$1 >= 0 && next.$2 >= 0 && next.$2 < cols) {
      // Enter past the last row makes a new one, as a spreadsheet does.
      if (next.$1 >= cells.length) {
        cells.add(List.filled(cols, '', growable: true));
        widget.item.h += widget.item.h / (cells.length - 1);
      }
      board.editCell = next;
    } else {
      board.editing = null;
      board.editCell = null;
    }
    board.commit();
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(border: Border.all(color: const Color(0xFF0A6CF0), width: 2)),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.centerLeft,
      child: TextField(
        controller: _text,
        focusNode: _focus,
        style: widget.style,
        cursorColor: widget.style.color,
        decoration: const InputDecoration.collapsed(hintText: ''),
      ),
    );
  }
}

/// A part of a wireframe, drawn plain so the layout is what you see.
class WireItem extends StatelessWidget {
  const WireItem({super.key, required this.item, required this.look, this.editor});
  final BoardItem item;
  final BoardLook look;
  final Widget? editor;

  static const kinds = [
    ('button', 'Button', LucideIcons300.squareMousePointer),
    ('input', 'Text field', LucideIcons300.textCursorInput),
    ('search', 'Search', LucideIcons300.search),
    ('checkbox', 'Checkbox', LucideIcons300.squareCheck),
    ('toggle', 'Switch', LucideIcons300.toggleRight),
    ('nav', 'Top bar', LucideIcons300.panelTop),
    ('tabs', 'Tabs', LucideIcons300.columns3),
    ('list', 'List', LucideIcons300.list),
    ('card', 'Card', LucideIcons300.creditCard),
    ('image', 'Image', LucideIcons300.image),
    ('avatar', 'Avatar', LucideIcons300.circleUser),
    ('text', 'Paragraph', LucideIcons300.alignLeft),
  ];

  static Size sizeOf(String widget) => switch (widget) {
    'button' => const Size(140, 44),
    'input' || 'search' => const Size(280, 44),
    'checkbox' || 'toggle' => const Size(200, 32),
    'nav' => const Size(390, 56),
    'tabs' => const Size(320, 40),
    'list' => const Size(340, 220),
    'card' => const Size(260, 240),
    'image' => const Size(240, 160),
    'avatar' => const Size(56, 56),
    _ => const Size(300, 96),
  };

  static String defaultText(String widget) => switch (widget) {
    'button' => 'Continue',
    'input' => 'Email',
    'search' => 'Search',
    'checkbox' => 'Remember me',
    'toggle' => 'Notifications',
    'nav' => 'Title',
    'tabs' => 'Home, Search, Profile',
    'list' => '',
    'card' => 'Card title',
    'text' => '',
    _ => '',
  };

  @override
  Widget build(BuildContext context) {
    final ink = look.inkOf(item);
    final grey = look.dark ? const Color(0xFF636366) : const Color(0xFFC7C7CC);
    final soft = look.dark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E5EA);
    final fill = item.fill != null ? Color(item.fill!) : null;
    final words = item.text.isEmpty ? defaultText(item.widget) : item.text;
    final style = TextStyle(fontSize: item.fontSize.clamp(10, 40), color: ink);
    Widget label(String s, {Color? color, TextAlign align = TextAlign.left}) =>
        editor ??
        Text(
          s,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: style.copyWith(color: color),
        );
    Widget bar(double w, {double h = 8}) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(h / 2)),
    );
    switch (item.widget) {
      case 'button':
        final bg = fill ?? (look.dark ? const Color(0xFFE5E5EA) : const Color(0xFF1C1C1E));
        return Container(
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: label(words, color: item.ink != null ? ink : BoardColors.inkOn(bg), align: TextAlign.center),
        );
      case 'input' || 'search':
        return Container(
          decoration: BoxDecoration(
            color: fill ?? look.card,
            borderRadius: BorderRadius.circular(item.widget == 'search' ? 22 : 10),
            border: Border.all(color: grey, width: 1.2),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              if (item.widget == 'search') ...[AppIcon(LucideIcons300.search, size: 16, color: grey), const SizedBox(width: 8)],
              Expanded(child: label(words, color: ink.withValues(alpha: .45))),
            ],
          ),
        );
      case 'checkbox':
        return Row(
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                border: Border.all(color: grey, width: 1.6),
                borderRadius: BorderRadius.circular(5),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: label(words)),
          ],
        );
      case 'toggle':
        return Row(
          children: [
            Expanded(child: label(words)),
            Container(
              width: 44,
              height: 26,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: fill ?? const Color(0xFF34C759), borderRadius: BorderRadius.circular(13)),
              alignment: Alignment.centerRight,
              child: const CircleAvatar(radius: 10, backgroundColor: Colors.white),
            ),
          ],
        );
      case 'nav':
        return Container(
          decoration: BoxDecoration(
            color: fill ?? look.card,
            border: Border(bottom: BorderSide(color: soft, width: 1)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              AppIcon(LucideIcons300.chevronLeft, size: 20, color: ink.withValues(alpha: .7)),
              Expanded(
                child:
                    editor ??
                    Text(
                      words,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      style: style.copyWith(fontWeight: FontWeight.w600),
                    ),
              ),
              AppIcon(LucideIcons300.ellipsis, size: 20, color: ink.withValues(alpha: .7)),
            ],
          ),
        );
      case 'tabs':
        final parts = words.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
        return Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(10)),
          child:
              editor ??
              Row(
                children: [
                  for (final (i, p) in parts.indexed)
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(color: i == 0 ? look.card : null, borderRadius: BorderRadius.circular(8)),
                        alignment: Alignment.center,
                        child: Text(
                          p,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style.copyWith(fontSize: style.fontSize! - 1),
                        ),
                      ),
                    ),
                ],
              ),
        );
      case 'list':
        final rows = math.max(1, (item.h / 56).floor());
        return Column(
          children: [
            for (var i = 0; i < rows; i++)
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    border: i < rows - 1 ? Border(bottom: BorderSide(color: soft)) : null,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      CircleAvatar(radius: 14, backgroundColor: soft),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [bar(item.w * .45, h: 9), const SizedBox(height: 7), bar(item.w * .3, h: 7)],
                        ),
                      ),
                      AppIcon(LucideIcons300.chevronRight, size: 16, color: grey),
                    ],
                  ),
                ),
              ),
          ],
        );
      case 'card':
        return Container(
          decoration: BoxDecoration(
            color: fill ?? look.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: soft, width: 1.2),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Container(
                  color: soft,
                  alignment: Alignment.center,
                  child: AppIcon(LucideIcons300.image, size: 28, color: grey),
                ),
              ),
              Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [label(words), const SizedBox(height: 8), bar(item.w * .7, h: 7), const SizedBox(height: 6), bar(item.w * .5, h: 7)],
                  ),
                ),
              ),
            ],
          ),
        );
      case 'image':
        return Container(
          decoration: BoxDecoration(color: fill ?? soft, borderRadius: BorderRadius.circular(10)),
          child: CustomPaint(
            painter: _Cross(grey),
            child: Center(
              child: AppIcon(LucideIcons300.image, size: math.min(item.w, item.h) * .25, color: grey),
            ),
          ),
        );
      case 'avatar':
        return Container(
          decoration: BoxDecoration(color: fill ?? soft, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: AppIcon(LucideIcons300.user, size: math.min(item.w, item.h) * .5, color: grey),
        );
      default:
        if (item.text.isNotEmpty || editor != null) {
          return Align(
            alignment: Alignment.topLeft,
            child: editor ?? BoardText(item.text, size: item.fontSize, color: ink, align: TextAlign.left),
          );
        }
        final lines = math.max(1, (item.h / 18).floor());
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [for (var i = 0; i < lines; i++) bar(i == lines - 1 ? item.w * .55 : item.w * .95, h: i == 0 ? 12 : 8)],
        );
    }
  }
}

class _Cross extends CustomPainter {
  _Cross(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color.withValues(alpha: .5)
      ..strokeWidth = 1;
    canvas.drawLine(Offset.zero, Offset(size.width, size.height), p);
    canvas.drawLine(Offset(size.width, 0), Offset(0, size.height), p);
  }

  @override
  bool shouldRepaint(_Cross old) => old.color != color;
}
