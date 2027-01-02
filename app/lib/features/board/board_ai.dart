import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../src/rust/api/board.dart' as bd;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/pressable.dart';
import 'board_items.dart';
import 'board_model.dart';

/// One AI request on a board: sends it, and puts each thing on the board as
/// its line comes in. All of it is one step to undo.
class AiRun {
  AiRun({required this.board, required this.anchor, required this.onChange});
  final Board board;

  /// Where (0,0) of the answer goes on the board.
  final Offset anchor;
  final VoidCallback onChange;

  final _ids = <String, String>{};
  final made = <String>[];
  final _roots = <String>{};
  String _buffer = '';
  String? error;
  bool done = false;
  StreamSubscription<bd.BoardAiEvent>? _sub;

  /// Things added so far.
  int get count => made.length;

  void start(String prompt) {
    _sub = bd
        .boardAi(prompt: prompt)
        .listen(
          (event) {
            switch (event) {
              case bd.BoardAiEvent_Text(:final field0):
                feed(field0);
              case bd.BoardAiEvent_Done():
                finish();
              case bd.BoardAiEvent_Failed(:final field0):
                finish(error: field0);
            }
          },
          onError: (Object e) => finish(error: '$e'),
          onDone: () {
            if (!done) finish();
          },
        );
  }

  void stop() {
    unawaited(bd.boardAiStop());
    unawaited(_sub?.cancel());
    finish();
  }

  /// More of the answer: each whole line is drawn.
  void feed(String text) {
    _buffer += text;
    var nl = _buffer.indexOf('\n');
    while (nl >= 0) {
      _line(_buffer.substring(0, nl));
      _buffer = _buffer.substring(nl + 1);
      nl = _buffer.indexOf('\n');
    }
  }

  void finish({String? error}) {
    if (done) return;
    if (_buffer.trim().isNotEmpty) _line(_buffer);
    _buffer = '';
    done = true;
    this.error = error ?? (made.isEmpty && _changed == 0 ? 'The answer had nothing to draw. Try saying it another way.' : null);
    for (final root in _roots) {
      board.layoutMind(root);
    }
    _makeRoom();
    if (made.isNotEmpty || _changed > 0) {
      board.picked
        ..clear()
        ..addAll(made.where((id) => board.item(id) != null));
      board.commit();
    }
    onChange();
  }

  int _changed = 0;

  /// The new things that stand on their own, not hung on what was there.
  List<BoardItem> get _loose => made
      .map(board.item)
      .whereType<BoardItem>()
      .where((item) => item.kind != ItemKind.arrow && !(item.kind == ItemKind.mind && item.parent != null && !made.contains(board.rootOf(item).id)))
      .toList();

  /// Moves what was drawn to the nearest free place by the spot, so it does
  /// not lie on what was already there.
  void _makeRoom() {
    final loose = _loose;
    if (loose.isEmpty) return;
    final ids = {for (final item in loose) item.id, ...made};
    var box = loose.first.rect;
    for (final item in loose.skip(1)) {
      box = box.expandToInclude(item.rect);
    }
    final others = [
      for (final item in board.items)
        if (!ids.contains(item.id) && item.kind != ItemKind.arrow && !board.hiddenInMind(item)) item.rect.inflate(24),
    ];
    bool free(Rect r) => !others.any((o) => o.overlaps(r));
    if (free(box)) return;
    // Rings of places around the spot, nearest first.
    const step = 80.0;
    for (var ring = 1; ring < 40; ring++) {
      final d = ring * step;
      for (final shift in [Offset(d, 0), Offset(0, d), Offset(-d, 0), Offset(0, -d), Offset(d, d), Offset(-d, d), Offset(d, -d), Offset(-d, -d)]) {
        if (free(box.shift(shift))) {
          board.moveBy([for (final item in loose) item.id], shift);
          return;
        }
      }
    }
  }

  void _line(String raw) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('```')) return;
    if (line.startsWith('[')) line = line.substring(1).trim();
    if (line.endsWith(',')) line = line.substring(0, line.length - 1);
    if (line.endsWith(']')) line = line.substring(0, line.length - 1).trim();
    if (!line.startsWith('{')) return;
    Object? json;
    try {
      json = jsonDecode(line);
    } catch (_) {
      return;
    }
    if (json is! Map) return;
    final map = Map<String, Object?>.from(json);
    final op = map['op'];
    if (op == 'update' || op == 'delete') {
      _edit(map, delete: op == 'delete');
      return;
    }
    final item = _make(map);
    if (item == null) return;
    board.add(item, pick: false);
    made.add(item.id);
    if (item.kind == ItemKind.mind) _roots.add(board.rootOf(item).id);
    if (item.kind == ItemKind.mind && item.parent != null) board.layoutMind(board.rootOf(item).id);
    board.touch();
    onChange();
  }

  String? _ref(Object? id) {
    if (id is! String) return null;
    return _ids[id] ?? (board.item(id) != null ? id : null);
  }

  BoardItem? _make(Map<String, Object?> json) {
    final kind = ItemKind.values.where((k) => k.name == json['kind']).firstOrNull;
    if (kind == null) return null;
    final theirs = json['id'] is String ? json['id'] as String : null;
    final id = board.newId();
    if (theirs != null) _ids[theirs] = id;
    double? n(String key) => json[key] is num ? (json[key] as num).toDouble() : null;
    final item = BoardItem.fromJson({...json, 'id': id, 'from': null, 'to': null, 'parent': null, 'source': null});
    if (item == null) return null;
    // Sizes it did not give: each kind's own.
    final preset = Board.presetSize(item.preset);
    final rows = item.cells?.length ?? 0;
    final cols = item.cells?.fold<int>(0, (m, r) => math.max(m, r.length)) ?? 0;
    final size = switch (kind) {
      ItemKind.sticky => const Size(180, 180),
      ItemKind.text => Size(320, (item.fontSize > 24 ? item.fontSize * 1.6 : 60)),
      ItemKind.shape => item.shape == 'diamond' ? const Size(170, 110) : const Size(170, 80),
      ItemKind.table => Size(math.max(1, cols) * 130.0, math.max(1, rows) * 36.0),
      ItemKind.chart => const Size(440, 300),
      ItemKind.frame => item.preset == 'slide' ? const Size(960, 540) : preset,
      ItemKind.widget => WireItem.sizeOf(item.widget),
      _ => const Size(140, 40),
    };
    item.w = n('w') ?? size.width;
    item.h = n('h') ?? size.height;
    item.x = anchor.dx + (n('x') ?? 0);
    item.y = anchor.dy + (n('y') ?? 0);
    if (kind == ItemKind.sticky && item.fill == null) item.fill = 0xFFFFE680;
    if (kind == ItemKind.sticky && json['fontSize'] == null) item.fontSize = 16;
    if (kind == ItemKind.text) item.align = json['align'] is String ? json['align'] as String : 'left';
    if (kind == ItemKind.arrow) {
      final from = _ref(json['from']), to = _ref(json['to']);
      if (from == null || to == null) return null;
      item
        ..from = ArrowEnd.item(from)
        ..to = ArrowEnd.item(to);
    }
    if (kind == ItemKind.mind) {
      item.parent = _ref(json['parent']);
      item.align = item.parent == null ? 'center' : 'left';
    }
    if (kind == ItemKind.chart) {
      item.source = _ref(json['source']);
      if (item.source == null && item.cells == null) return null;
    }
    return item;
  }

  void _edit(Map<String, Object?> json, {required bool delete}) {
    final id = _ref(json['id']);
    final item = board.item(id);
    if (item == null) return;
    _changed++;
    if (delete) {
      board.picked
        ..clear()
        ..add(item.id);
      board.removePicked();
      return;
    }
    // The fields it gave, on top of what is there.
    final merged = BoardItem.fromJson({
      ...item.toJson(),
      for (final e in json.entries)
        if (e.key != 'op' && e.key != 'id' && e.key != 'kind' && e.key != 'x' && e.key != 'y') e.key: e.value,
    });
    if (merged == null) return;
    item
      ..text = merged.text
      ..fill = merged.fill
      ..stroke = merged.stroke
      ..ink = merged.ink
      ..fontSize = merged.fontSize
      ..bold = merged.bold
      ..shape = merged.shape
      ..cells = merged.cells
      ..chart = merged.chart
      ..widget = merged.widget
      ..w = json['w'] is num ? (json['w'] as num).toDouble() : item.w
      ..h = json['h'] is num ? (json['h'] as num).toDouble() : item.h;
    if (json['parent'] case final String p) item.parent = _ref(p) ?? item.parent;
    if (item.kind == ItemKind.mind) _roots.add(board.rootOf(item).id);
    board.touch();
    onChange();
  }

  /// What the request is about: the picked things, written as the model
  /// reads them, with their places from the spot.
  static String context(Board board, Set<String> about, Offset anchor) {
    if (about.isEmpty) return '';
    final lines = <String>[];
    final ids = {...about};
    // A mind map comes with its whole branch, so the model sees the shape of it.
    for (final id in about) {
      if (board.item(id)?.kind == ItemKind.mind) ids.addAll(board.branchOf(id));
    }
    // A chart comes with its table.
    for (final id in [...ids]) {
      if (board.item(id)?.source case final s?) ids.add(s);
    }
    for (final item in board.items) {
      // Drawn lines say nothing the model can read.
      if (!ids.contains(item.id) || item.kind == ItemKind.pen) continue;
      final json = item.toJson()
        ..remove('src')
        ..remove('points');
      if (item.kind != ItemKind.arrow) {
        json['x'] = (item.x - anchor.dx).round();
        json['y'] = (item.y - anchor.dy).round();
        json['w'] = item.w.round();
        json['h'] = item.h.round();
      }
      lines.add(jsonEncode(json));
    }
    return lines.join('\n');
  }
}

/// The ideas offered for what is picked, as quick starts.
List<String> aiIdeas(Board board, Set<String> about) {
  if (about.isEmpty) {
    return const ['Mind map of ', 'Flowchart of ', 'Wireframe a login screen', 'Table and chart of ', 'Slides about ', 'Brainstorm ideas for '];
  }
  final kinds = {for (final id in about) board.item(id)?.kind};
  if (kinds.length == 1) {
    switch (kinds.first) {
      case ItemKind.mind:
        return const ['Add 5 ideas under this', 'Go one level deeper on each branch', 'Turn this into a task list', 'Make slides from this'];
      case ItemKind.table:
        return const ['Chart this', 'Add a total row', 'Fill in 5 more rows', 'Sum up what it shows'];
      case ItemKind.chart:
        return const ['Make it a line chart', 'Explain what it shows in a note'];
      case ItemKind.frame:
        return const ['Wireframe this screen', 'Fill this slide', 'Make the next slide'];
      case ItemKind.widget:
        return const ['Finish this screen', 'Make a dark version'];
      case ItemKind.shape || ItemKind.arrow:
        return const ['Finish this flowchart', 'Add the error paths', 'Explain it in a note'];
      default:
        break;
    }
  }
  return const ['Expand into more ideas', 'Turn into a mind map', 'Group into themes', 'Make a flowchart', 'Sum up in a note', 'Fix the spelling'];
}

/// The AI box, right where it was asked for: a request, quick starts, and
/// how the drawing goes.
class AiBox extends StatefulWidget {
  const AiBox({super.key, required this.board, required this.about, required this.anchor, required this.onClose, this.onDrawn});
  final Board board;
  final Set<String> about;
  final Offset anchor;
  final VoidCallback onClose;

  /// What was drawn, once it is all there, to bring it into view.
  final ValueChanged<List<String>>? onDrawn;

  @override
  State<AiBox> createState() => _AiBoxState();
}

class _AiBoxState extends State<AiBox> {
  final _text = TextEditingController();
  late final _focus = FocusNode(onKeyEvent: _key);
  AiRun? _run;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    if (_run case final run? when !run.done) run.stop();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_run case final run? when !run.done) {
        run.stop();
      } else {
        widget.onClose();
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed) {
      _go();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _go([String? text]) {
    final ask = (text ?? _text.text).trim();
    if (ask.isEmpty) return;
    if (text != null) _text.text = text;
    final about = AiRun.context(widget.board, widget.about, widget.anchor);
    final prompt = about.isEmpty
        ? ask
        : 'This is on the board now, one thing per line, with places measured from the spot:\n$about\n\nThe request, about those things: $ask';
    late final AiRun run;
    run = AiRun(
      board: widget.board,
      anchor: widget.anchor,
      onChange: () {
        if (!mounted) return;
        setState(() {});
        // Done well: the box steps aside so what was drawn shows. What is
        // new stays picked, to ask about it again.
        if (run.done && run.error == null) {
          widget.onDrawn?.call(run.made);
          Future<void>.delayed(const Duration(milliseconds: 1400), () {
            if (mounted && identical(_run, run)) widget.onClose();
          });
        }
      },
    );
    setState(() => _run = run);
    run.start(prompt);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final run = _run;
    final busy = run != null && !run.done;
    final ideas = aiIdeas(widget.board, widget.about);
    return Container(
      width: 400,
      decoration: BoxDecoration(
        color: t.pop,
        borderRadius: rounded(14),
        border: Border.all(color: t.popRim, width: .5),
        boxShadow: t.popShadow,
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AppIcon(LucideIcons300.sparkles, size: 15, color: t.accentText),
              const SizedBox(width: 7),
              Text(widget.about.isEmpty ? 'Draw with AI' : 'Ask AI about ${_aboutWords(widget.about.length)}', style: t.bodyStrong),
              const Spacer(),
              Pressable(
                key: const ValueKey('board-ai-close'),
                radius: 6,
                label: 'Close',
                onTap: widget.onClose,
                builder: (context, s) => Padding(
                  padding: const EdgeInsets.all(4),
                  child: AppIcon(LucideIcons300.x, size: 14, color: s.hovered ? t.tx : t.t2),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(color: t.f1, borderRadius: rounded(9)),
            padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('board-ai-field'),
                    controller: _text,
                    focusNode: _focus,
                    enabled: !busy,
                    minLines: 1,
                    maxLines: 5,
                    style: t.body,
                    decoration: InputDecoration.collapsed(
                      hintText: widget.about.isEmpty ? 'What should AI draw here?' : 'What should AI do with this?',
                      hintStyle: t.body.copyWith(color: t.t3),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Pressable(
                  radius: 7,
                  label: busy ? 'Stop' : 'Draw',
                  pressScale: .9,
                  onTap: busy ? run.stop : _go,
                  builder: (context, s) => AnimatedContainer(
                    duration: Motion.fast,
                    curve: Motion.smooth,
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(color: busy ? t.f2 : t.accent, borderRadius: rounded(7)),
                    child: AppIcon(busy ? LucideIcons300.square : LucideIcons300.arrowUp, size: 15, tint: busy, color: busy ? t.tx : t.onAccent),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          AnimatedSize(
            duration: Motion.medium,
            curve: Motion.smooth,
            alignment: Alignment.topCenter,
            child: run == null
                ? Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final idea in ideas)
                        Pressable(
                          radius: 7,
                          label: idea,
                          onTap: () => idea.endsWith(' ')
                              ? setState(() {
                                  _text.text = idea;
                                  _text.selection = TextSelection.collapsed(offset: idea.length);
                                  _focus.requestFocus();
                                })
                              : _go(idea),
                          builder: (context, s) => AnimatedContainer(
                            duration: Motion.fast,
                            curve: Motion.smooth,
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                            decoration: BoxDecoration(color: s.hovered ? t.f2 : t.f1, borderRadius: rounded(7)),
                            child: Text(idea.trim(), style: t.small.copyWith(color: t.tx)),
                          ),
                        ),
                    ],
                  )
                : Row(
                    children: [
                      if (busy)
                        SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.6, color: t.accentText))
                      else
                        AppIcon(run.error == null ? LucideIcons300.check : LucideIcons300.triangleAlert, size: 14, color: run.error == null ? t.ok : t.bad),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          busy
                              ? (run.count == 0 ? 'Thinking…' : 'Drawing… ${run.count} ${run.count == 1 ? 'thing' : 'things'}')
                              : (run.error ?? 'Done. ${run.count} ${run.count == 1 ? 'thing' : 'things'} added. ⌘Z takes them away.'),
                          maxLines: 3,
                          style: t.small.copyWith(color: run.error != null && !busy ? t.bad : t.t2),
                        ),
                      ),
                      if (!busy)
                        Pressable(
                          radius: 6,
                          label: 'Ask again',
                          onTap: () => setState(() => _run = null),
                          builder: (context, s) => Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                            child: Text('Ask again', style: t.small.copyWith(color: s.hovered ? t.tx : t.accentText)),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  static String _aboutWords(int n) => n == 1 ? 'this' : 'these $n';
}
