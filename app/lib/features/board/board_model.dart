import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../widgets/canvas_camera.dart';

/// What a thing on a board is.
enum ItemKind { sticky, text, shape, arrow, mind, table, chart, frame, widget, image, pen }

/// The tools in the board's tool bar. Most add one kind of thing.
enum BoardTool { select, hand, sticky, text, shape, arrow, mind, table, chart, frame, widget, pen }

/// Where an arrow starts or ends: on a thing, or at a free point.
class ArrowEnd {
  const ArrowEnd.item(String this.item) : point = null;
  const ArrowEnd.point(Offset this.point) : item = null;
  final String? item;
  final Offset? point;

  Map<String, Object?> toJson() => item != null ? {'item': item} : {'x': point!.dx, 'y': point!.dy};

  static ArrowEnd? fromJson(Object? json) {
    if (json is! Map) return null;
    if (json['item'] case final String id) return ArrowEnd.item(id);
    final x = json['x'], y = json['y'];
    if (x is num && y is num) return ArrowEnd.point(Offset(x.toDouble(), y.toDouble()));
    return null;
  }
}

/// One thing on a board. One shape for every kind keeps the file simple:
/// each kind uses the fields it needs, and the rest stay out of the file.
class BoardItem {
  BoardItem({
    required this.id,
    required this.kind,
    this.x = 0,
    this.y = 0,
    this.w = 160,
    this.h = 100,
    this.fill,
    this.stroke,
    this.ink,
    this.fontSize = 15,
    this.bold = false,
    this.align = 'center',
    this.shape = 'round',
    this.text = '',
    this.from,
    this.to,
    this.head = 'arrow',
    this.line = 'curve',
    this.dashed = false,
    this.parent,
    this.collapsed = false,
    this.cells,
    this.header = true,
    this.chart = 'bar',
    this.source,
    this.preset = 'slide',
    this.widget = 'button',
    this.src,
    this.points,
    this.pen = 'pen',
    this.lineWidth = 3,
  });

  final String id;
  final ItemKind kind;
  double x, y, w, h;

  /// Colours as 0xAARRGGBB. Null takes the kind's own colour.
  int? fill, stroke, ink;
  double fontSize;
  bool bold;

  /// left, center or right.
  String align;

  /// A shape's outline: rect, round, ellipse, diamond, triangle, hexagon,
  /// parallelogram or cylinder.
  String shape;

  /// What it says, in Markdown for notes, text and shapes.
  String text;

  // An arrow.
  ArrowEnd? from, to;

  /// The arrow's tip: arrow, dot or none.
  String head;

  /// curve, straight or elbow.
  String line;
  bool dashed;

  // A mind map's node: the node it hangs from, and whether its branch is folded.
  String? parent;
  bool collapsed;

  // A table: its cells, row by row. The first row is the header when [header].
  List<List<String>>? cells;
  bool header;

  // A chart: bar, line, area or pie, drawn from the table [source].
  String chart;
  String? source;

  /// A frame's size: slide, phone, tablet, browser or desktop.
  String preset;

  /// A wireframe part: button, input, checkbox, toggle, nav, tabs, list,
  /// image, card, avatar, search or text.
  String widget;

  /// An image: the id of its picture in the board's [Board.assets].
  String? src;

  /// A drawn line: its points, x and y in turn, each from 0 to 1 across
  /// its box, so it grows and shrinks with the box.
  List<double>? points;

  /// pen, or marker for a see-through highlighter.
  String pen;

  /// How thick a drawn line is, in board points.
  double lineWidth;

  Rect get rect => Rect.fromLTWH(x, y, w, h);

  BoardItem copy({String? id}) => BoardItem.fromJson({...toJson(), 'id': id ?? this.id})!;

  Map<String, Object?> toJson() {
    final json = <String, Object?>{'id': id, 'kind': kind.name};
    if (kind != ItemKind.arrow) json.addAll({'x': _r(x), 'y': _r(y), 'w': _r(w), 'h': _r(h)});
    if (fill != null) json['fill'] = _hex(fill!);
    if (stroke != null) json['stroke'] = _hex(stroke!);
    if (ink != null) json['ink'] = _hex(ink!);
    if (fontSize != 15) json['fontSize'] = fontSize;
    if (bold) json['bold'] = true;
    if (align != 'center') json['align'] = align;
    if (kind == ItemKind.shape) json['shape'] = shape;
    if (text.isNotEmpty) json['text'] = text;
    if (kind == ItemKind.arrow) {
      if (from != null) json['from'] = from!.toJson();
      if (to != null) json['to'] = to!.toJson();
      if (head != 'arrow') json['head'] = head;
      if (line != 'curve') json['line'] = line;
      if (dashed) json['dashed'] = true;
    }
    if (parent != null) json['parent'] = parent;
    if (collapsed) json['collapsed'] = true;
    if (cells != null) json['cells'] = cells;
    if (kind == ItemKind.table && !header) json['header'] = false;
    if (kind == ItemKind.chart) {
      json['chart'] = chart;
      if (source != null) json['source'] = source;
    }
    if (kind == ItemKind.frame) json['preset'] = preset;
    if (kind == ItemKind.widget) json['widget'] = widget;
    if (src != null) json['src'] = src;
    if (points != null) json['points'] = [for (final v in points!) (v * 10000).round() / 10000];
    if (kind == ItemKind.pen) {
      if (pen != 'pen') json['pen'] = pen;
      json['lineWidth'] = lineWidth;
    }
    return json;
  }

  static BoardItem? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], kindName = json['kind'];
    if (id is! String || kindName is! String) return null;
    final kind = ItemKind.values.where((k) => k.name == kindName).firstOrNull;
    if (kind == null) return null;
    double n(String key, double or) => (json[key] is num) ? (json[key] as num).toDouble() : or;
    String s(String key, String or) => (json[key] is String) ? json[key] as String : or;
    final rawCells = json['cells'];
    return BoardItem(
      id: id,
      kind: kind,
      x: n('x', 0),
      y: n('y', 0),
      w: n('w', 160),
      h: n('h', 100),
      fill: _parseHex(json['fill']),
      stroke: _parseHex(json['stroke']),
      ink: _parseHex(json['ink']),
      fontSize: n('fontSize', 15),
      bold: json['bold'] == true,
      align: s('align', 'center'),
      shape: s('shape', 'round'),
      text: s('text', ''),
      from: ArrowEnd.fromJson(json['from']),
      to: ArrowEnd.fromJson(json['to']),
      head: s('head', 'arrow'),
      line: s('line', 'curve'),
      dashed: json['dashed'] == true,
      parent: json['parent'] is String ? json['parent'] as String : null,
      collapsed: json['collapsed'] == true,
      cells: rawCells is List
          ? [
              for (final row in rawCells)
                if (row is List) [for (final cell in row) '${cell ?? ''}'],
            ]
          : null,
      header: json['header'] != false,
      chart: s('chart', 'bar'),
      source: json['source'] is String ? json['source'] as String : null,
      preset: s('preset', 'slide'),
      widget: s('widget', 'button'),
      src: json['src'] is String ? json['src'] as String : null,
      points: json['points'] is List
          ? [
              for (final v in json['points'] as List)
                if (v is num) v.toDouble(),
            ]
          : null,
      pen: s('pen', 'pen'),
      lineWidth: n('lineWidth', 3),
    );
  }

  static double _r(double v) => (v * 10).roundToDouble() / 10;
}

String _hex(int argb) => '#${argb.toRadixString(16).padLeft(8, '0').toUpperCase()}';

int? _parseHex(Object? v) {
  if (v is! String) return null;
  var h = v.trim().replaceFirst('#', '');
  if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
  if (h.length == 6) h = 'FF$h';
  if (h.length != 8) return null;
  return int.tryParse(h, radix: 16);
}

/// Reads "#RGB", "#RRGGBB" or "#AARRGGBB".
int? parseColor(String v) => _parseHex(v);

/// "#RRGGBB" for a colour, or with its alpha first when it is see-through.
String colorHex(int argb) => (argb >> 24) == 0xFF ? '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}' : _hex(argb);

/// A board: its things, in the order they are drawn, what is picked, and
/// the history to undo.
class Board extends ChangeNotifier {
  Board({List<BoardItem>? items, Offset view = Offset.zero, double zoom = 1})
    : _items = items ?? [],
      camera = CanvasCamera(smallest: minZoom, biggest: maxZoom, pan: -view * zoom, zoom: zoom) {
    _index();
    _saved = _snapshot();
    _history.add(_saved);
  }

  final List<BoardItem> _items;
  final Map<String, BoardItem> _byId = {};

  /// The pictures on the board, by id, as base64. A picture stays here when
  /// its image is taken away, so undo can bring it back; only the ones in
  /// use are saved.
  final Map<String, String> assets = {};
  final Map<String, Uint8List> _bytes = {};

  /// A picture's bytes, read once.
  Uint8List? bytesOf(String? id) {
    if (id == null) return null;
    final cached = _bytes[id];
    if (cached != null) return cached;
    final data = assets[id];
    if (data == null) return null;
    try {
      return _bytes[id] = base64Decode(data);
    } on FormatException {
      return null;
    }
  }

  /// Keeps a picture, and gives its id. The same picture twice is kept once.
  String addAsset(Uint8List bytes) {
    // FNV-1a over the bytes names the picture by what is in it.
    var hash = 0xcbf29ce484222325;
    for (final b in bytes) {
      hash ^= b;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    final id = 'img-${hash.toUnsigned(64).toRadixString(16)}';
    assets.putIfAbsent(id, () => base64Encode(bytes));
    _bytes.putIfAbsent(id, () => bytes);
    return id;
  }

  /// Lets go of the bytes of pictures nothing on the board shows now. Their
  /// base64 stays, for undo to bring them back.
  void _prunePictures() {
    final used = {for (final item in _items) ?item.src};
    _bytes.removeWhere((id, _) => !used.contains(id));
  }

  /// The pictures these things use.
  Map<String, String> assetsFor(Iterable<BoardItem> things) {
    final out = <String, String>{};
    for (final item in things) {
      final data = assets[item.src];
      if (data != null) out[item.src!] = data;
    }
    return out;
  }

  List<BoardItem> get items => _items;
  BoardItem? item(String? id) => id == null ? null : _byId[id];

  /// Where the board is looked at. A move of it tells only the camera's
  /// listeners, not the board's: panning draws nothing on the board again.
  final CanvasCamera camera;

  /// The board point at the view's top left, and how big the board is
  /// drawn. Setting them moves the camera without telling anyone: call
  /// `camera.moved()` after.
  Offset get view => -camera.pan / camera.zoom;
  set view(Offset at) => camera.pan = -at * camera.zoom;
  double get zoom => camera.zoom;
  set zoom(double zoom) {
    final at = view;
    camera
      ..zoom = zoom
      ..pan = -at * zoom;
  }

  /// What is picked.
  final Set<String> picked = {};

  /// The thing whose text is being typed, if any.
  String? editing;

  /// In a table being typed in: the cell, as row and column.
  (int, int)? editCell;

  BoardTool _tool = BoardTool.select;
  BoardTool get tool => _tool;
  set tool(BoardTool t) {
    if (t == _tool) return;
    _tool = t;
    notifyListeners();
  }

  /// The pen: what it is (pen, marker or eraser), its colour and its width.
  String penKind = 'pen';
  int penColor = 0xFFFF3B30;
  double penWidth = 3;

  /// What the shape tool draws next, and the wireframe tool.
  String nextShape = 'round';
  String nextWidget = 'button';
  String nextPreset = 'slide';

  // ------------------------------------------------------------- reading

  static const fileKind = 'somme-board';

  static Board parse(String text) {
    final json = jsonDecode(text);
    if (json is! Map) throw const FormatException('Not a board');
    final list = json['items'];
    final items = <BoardItem>[
      if (list is List)
        for (final raw in list) ?BoardItem.fromJson(raw),
    ];
    final pictures = json['assets'];
    final view = json['view'];
    var at = Offset.zero;
    var zoom = 1.0;
    if (view is Map) {
      if (view['x'] is num && view['y'] is num) at = Offset((view['x'] as num).toDouble(), (view['y'] as num).toDouble());
      if (view['zoom'] is num) zoom = (view['zoom'] as num).toDouble().clamp(minZoom, maxZoom);
    }
    final board = Board(items: items, view: at, zoom: zoom);
    if (pictures is Map) {
      for (final e in pictures.entries) {
        if (e.key is String && e.value is String) board.assets[e.key as String] = e.value as String;
      }
    }
    return board;
  }

  /// The board as a file. [more] goes in beside it.
  String encode([Map<String, Object?> more = const {}]) => const JsonEncoder.withIndent('  ').convert({
    ...more,
    'kind': fileKind,
    'version': 1,
    'view': {'x': BoardItem._r(view.dx), 'y': BoardItem._r(view.dy), 'zoom': (zoom * 1000).round() / 1000},
    'items': [for (final item in _items) item.toJson()],
    if (_items.any((i) => i.src != null)) 'assets': assetsFor(_items),
  });

  static const minZoom = .1, maxZoom = 4.0;

  // ------------------------------------------------------------- history

  final List<String> _history = [];
  int _at = 0;
  late String _saved;

  String _snapshot() => jsonEncode([for (final item in _items) item.toJson()]);

  /// Whether there are changes since the board was opened or saved.
  bool get dirty => _history.isEmpty ? false : _history[_at] != _saved;

  bool get canUndo => _at > 0;
  bool get canRedo => _at < _history.length - 1;

  void markSaved() {
    _saved = _history[_at];
    notifyListeners();
  }

  /// Keeps the board as it is now, to undo back to. Call after each change
  /// is done: after a drag ends, not on every move.
  void commit() {
    final now = _snapshot();
    if (now == _history[_at]) {
      notifyListeners();
      return;
    }
    _history.removeRange(_at + 1, _history.length);
    _history.add(now);
    // At most 200 steps back, and no more than about 40 MB of them: a board
    // of many drawn lines makes big steps.
    var size = _history.fold<int>(0, (sum, step) => sum + step.length);
    while (_history.length > 1 && (_history.length > 200 || size > 20 * 1024 * 1024)) {
      size -= _history.first.length;
      _history.removeAt(0);
    }
    _prunePictures();
    _at = _history.length - 1;
    notifyListeners();
  }

  void undo() {
    if (!canUndo) return;
    _restore(_history[--_at]);
  }

  void redo() {
    if (!canRedo) return;
    _restore(_history[++_at]);
  }

  void _restore(String snapshot) {
    final list = jsonDecode(snapshot) as List;
    _items
      ..clear()
      ..addAll([for (final raw in list) ?BoardItem.fromJson(raw)]);
    _index();
    picked.removeWhere((id) => !_byId.containsKey(id));
    if (editing != null && !_byId.containsKey(editing)) editing = null;
    notifyListeners();
  }

  /// Puts other things on the board: what came from another device. [carry]
  /// puts the same change on a step of the history, so that undo takes back
  /// what was done here and not what was done there. Steps far back are let
  /// go when there is a lot to carry; with no [carry], all of them.
  void takeFrom(List<BoardItem> things, {String Function(String step)? carry}) {
    final before = _snapshot();
    _items
      ..clear()
      ..addAll(things);
    _index();
    picked.removeWhere((id) => !_byId.containsKey(id));
    if (editing != null && !_byId.containsKey(editing)) editing = null;
    final same = !dirty;
    final now = _snapshot();
    var room = 1024 * 1024;
    String? carried(String step) {
      if (step == before) return now;
      if (carry == null || (room -= step.length) < 0) return null;
      return carry(step);
    }

    final here = carried(_history[_at]) ?? now;
    // A step that only led to what came from there is no step any more.
    List<String> all(Iterable<String> steps) {
      final out = <String>[];
      for (final step in steps) {
        final next = carried(step);
        if (next == null) break;
        if (next != (out.isEmpty ? here : out.last)) out.add(next);
      }
      return out;
    }

    final back = all(_history.sublist(0, _at).reversed), on = all(_history.sublist(_at + 1));
    _history
      ..clear()
      ..addAll(back.reversed)
      ..add(here)
      ..addAll(on);
    _at = back.length;
    if (same) _saved = here;
    _prunePictures();
    notifyListeners();
  }

  /// Reads the list again after it was changed in place.
  void reindex() => _index();

  void _index() {
    _byId
      ..clear()
      ..addEntries(_items.map((item) => MapEntry(item.id, item)));
  }

  /// Tells the views something moved, without keeping it for undo yet.
  void touch() => notifyListeners();

  // ------------------------------------------------------------- changes

  static final _random = math.Random();

  /// A new id no thing on this board has.
  String newId() {
    String id;
    do {
      id = List.generate(8, (_) => 'abcdefghijkmnpqrstuvwxyz23456789'[_random.nextInt(32)]).join();
    } while (_byId.containsKey(id));
    return id;
  }

  void add(BoardItem item, {bool pick = true}) {
    _items.add(item);
    _byId[item.id] = item;
    if (pick) {
      picked
        ..clear()
        ..add(item.id);
    }
  }

  /// Adds many things at once, as AI or a paste brings them: new ids, and
  /// the links between them kept.
  List<BoardItem> addAll(List<BoardItem> things, {Offset shift = Offset.zero}) {
    final ids = {for (final t in things) t.id: newId()};
    final made = <BoardItem>[];
    for (final t in things) {
      final copy = t.copy(id: ids[t.id]);
      if (copy.kind != ItemKind.arrow) {
        copy.x += shift.dx;
        copy.y += shift.dy;
      }
      if (copy.parent != null) copy.parent = ids[copy.parent] ?? copy.parent;
      if (copy.source != null) copy.source = ids[copy.source] ?? copy.source;
      copy.from = _remap(copy.from, ids, shift);
      copy.to = _remap(copy.to, ids, shift);
      made.add(copy);
      _items.add(copy);
      _byId[copy.id] = copy;
    }
    // A pasted arrow whose ends are not on this board keeps no end.
    for (final a in made.where((m) => m.kind == ItemKind.arrow)) {
      if (a.from?.item case final id? when !_byId.containsKey(id)) a.from = null;
      if (a.to?.item case final id? when !_byId.containsKey(id)) a.to = null;
    }
    picked
      ..clear()
      ..addAll(made.map((m) => m.id));
    return made;
  }

  static ArrowEnd? _remap(ArrowEnd? end, Map<String, String> ids, Offset shift) {
    if (end == null) return null;
    if (end.item case final id?) return ArrowEnd.item(ids[id] ?? id);
    return ArrowEnd.point(end.point! + shift);
  }

  /// Takes away the picked things, the arrows that end on them, and the
  /// branches of a mind map under them.
  void removePicked() {
    if (picked.isEmpty) return;
    final gone = <String>{...picked};
    // A mind map's node takes its branch with it.
    var grew = true;
    while (grew) {
      grew = false;
      for (final item in _items) {
        if (item.parent != null && gone.contains(item.parent) && gone.add(item.id)) grew = true;
      }
    }
    for (final item in _items) {
      if (item.kind == ItemKind.arrow && (gone.contains(item.from?.item) || gone.contains(item.to?.item))) gone.add(item.id);
    }
    _items.removeWhere((item) => gone.contains(item.id));
    for (final id in gone) {
      _byId.remove(id);
    }
    picked.clear();
    if (gone.contains(editing)) editing = null;
    commit();
  }

  /// Moves things by this much, with their mind map branches and the free
  /// ends of arrows picked with them.
  void moveBy(Iterable<String> ids, Offset by) {
    final moving = <String>{...ids};
    for (final id in ids) {
      final kind = item(id)?.kind;
      if (kind == ItemKind.mind || kind == ItemKind.image) moving.addAll(branchOf(id));
    }
    for (final id in moving) {
      final it = _byId[id];
      if (it == null) continue;
      if (it.kind == ItemKind.arrow) {
        if (it.from?.point case final p?) it.from = ArrowEnd.point(p + by);
        if (it.to?.point case final p?) it.to = ArrowEnd.point(p + by);
      } else {
        it.x += by.dx;
        it.y += by.dy;
      }
    }
    notifyListeners();
  }

  /// Puts the picked things on top of the rest, or under them.
  void reorder({required bool front}) {
    final moving = _items.where((item) => picked.contains(item.id)).toList();
    if (moving.isEmpty) return;
    _items.removeWhere((item) => picked.contains(item.id));
    if (front) {
      _items.addAll(moving);
    } else {
      _items.insertAll(0, moving);
    }
    commit();
  }

  /// Copies of the picked things, a little down and to the right.
  void duplicatePicked() {
    final things = _items.where((item) => picked.contains(item.id)).toList();
    if (things.isEmpty) return;
    addAll(things, shift: const Offset(24, 24));
    commit();
  }

  /// The things whose box this point is in, the top one first.
  BoardItem? hit(Offset p, {bool arrows = true}) {
    for (final item in _items.reversed) {
      if (item.kind == ItemKind.arrow) {
        if (arrows && _nearArrow(item, p)) return item;
        continue;
      }
      if (item.kind == ItemKind.pen) {
        if (item.rect.inflate(8).contains(p) && nearPen(item, p, 8 / zoom.clamp(.5, 2))) return item;
        continue;
      }
      if (item.kind == ItemKind.frame) {
        // A frame is picked by its name or edge, so what is in it stays easy to pick.
        final r = item.rect;
        final edge = Rect.fromLTWH(r.left, r.top - 26, r.width, 26);
        if (edge.contains(p) || (r.inflate(4).contains(p) && !r.deflate(8).contains(p))) return item;
        continue;
      }
      if (item.rect.contains(p)) return item;
    }
    // An empty frame's inside picks the frame.
    for (final item in _items.reversed) {
      if (item.kind == ItemKind.frame && item.rect.contains(p)) return item;
    }
    return null;
  }

  /// The points of a drawn line, on the board.
  static List<Offset> penPoints(BoardItem line) {
    final pts = line.points ?? const <double>[];
    return [for (var i = 0; i + 1 < pts.length; i += 2) Offset(line.x + pts[i] * line.w, line.y + pts[i + 1] * line.h)];
  }

  /// Whether [p] is within [reach] of a drawn line.
  bool nearPen(BoardItem line, Offset p, double reach) {
    final pts = penPoints(line);
    final r = reach + line.lineWidth / 2 * (line.pen == 'marker' ? 3 : 1);
    if (pts.length == 1) return (pts.first - p).distance < r;
    for (var i = 0; i + 1 < pts.length; i++) {
      if (_distToSegment(p, pts[i], pts[i + 1]) < r) return true;
    }
    return false;
  }

  /// A drawn line from points on the board. It hangs on [on], an image,
  /// when it was drawn on one, and goes where the image goes.
  BoardItem penLine(List<Offset> drawn, {required int color, required double width, required String kind, String? on}) {
    var box = Rect.fromPoints(drawn.first, drawn.first);
    for (final p in drawn) {
      box = box.expandToInclude(Rect.fromPoints(p, p));
    }
    // A dot, or a straight line across or down, still has some size.
    box = Rect.fromLTWH(box.left, box.top, math.max(box.width, 1), math.max(box.height, 1));
    return BoardItem(
      id: newId(),
      kind: ItemKind.pen,
      x: box.left,
      y: box.top,
      w: box.width,
      h: box.height,
      stroke: color,
      lineWidth: width,
      pen: kind,
      parent: on,
      points: [
        for (final p in drawn) ...[(p.dx - box.left) / box.width, (p.dy - box.top) / box.height],
      ],
    );
  }

  bool _nearArrow(BoardItem arrow, Offset p) {
    final ends = arrowEnds(arrow);
    if (ends == null) return false;
    final path = arrowPoints(arrow, ends.$1, ends.$2);
    for (var i = 0; i + 1 < path.length; i++) {
      if (_distToSegment(p, path[i], path[i + 1]) < 8 / zoom.clamp(.5, 2)) return true;
    }
    return false;
  }

  static double _distToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len = ab.distanceSquared;
    if (len == 0) return (p - a).distance;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len).clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  // ------------------------------------------------------------- arrows

  /// Where an arrow starts and ends on the board, or null when an end is gone.
  (Offset, Offset)? arrowEnds(BoardItem arrow) {
    final from = arrow.from, to = arrow.to;
    if (from == null || to == null) return null;
    final a = item(from.item), b = item(to.item);
    if ((from.item != null && a == null) || (to.item != null && b == null)) return null;
    final fromCentre = a?.rect.center ?? from.point!;
    final toCentre = b?.rect.center ?? to.point!;
    final start = a == null ? fromCentre : edgePoint(a, toCentre);
    final end = b == null ? toCentre : edgePoint(b, fromCentre);
    return (start, end);
  }

  /// Where the line from a thing's middle toward [toward] leaves its edge.
  static Offset edgePoint(BoardItem item, Offset toward) {
    final r = item.rect.inflate(2);
    final c = r.center;
    final d = toward - c;
    if (d == Offset.zero) return c;
    if (item.kind == ItemKind.shape && item.shape == 'ellipse') {
      final a = r.width / 2, b = r.height / 2;
      final t = 1 / math.sqrt((d.dx * d.dx) / (a * a) + (d.dy * d.dy) / (b * b));
      return c + d * t;
    }
    final sx = d.dx == 0 ? double.infinity : (r.width / 2) / d.dx.abs();
    final sy = d.dy == 0 ? double.infinity : (r.height / 2) / d.dy.abs();
    return c + d * math.min(sx, sy);
  }

  /// The points an arrow's line goes through.
  static List<Offset> arrowPoints(BoardItem arrow, Offset a, Offset b) {
    switch (arrow.line) {
      case 'straight':
        return [a, b];
      case 'elbow':
        final midX = (a.dx + b.dx) / 2;
        return [a, Offset(midX, a.dy), Offset(midX, b.dy), b];
      default:
        // A soft curve, sampled for picking it.
        final c1 = Offset(a.dx + (b.dx - a.dx) * .5, a.dy);
        final c2 = Offset(a.dx + (b.dx - a.dx) * .5, b.dy);
        final horizontal = (b.dx - a.dx).abs() >= (b.dy - a.dy).abs();
        final p1 = horizontal ? c1 : Offset(a.dx, a.dy + (b.dy - a.dy) * .5);
        final p2 = horizontal ? c2 : Offset(b.dx, a.dy + (b.dy - a.dy) * .5);
        return [for (var i = 0; i <= 16; i++) _bezier(a, p1, p2, b, i / 16)];
    }
  }

  static Offset _bezier(Offset a, Offset b, Offset c, Offset d, double t) {
    final u = 1 - t;
    return a * (u * u * u) + b * (3 * u * u * t) + c * (3 * u * t * t) + d * (t * t * t);
  }

  // ------------------------------------------------------------- mind maps

  /// The nodes under this one, at every depth.
  List<String> branchOf(String id) {
    final out = <String>[];
    final queue = [id];
    while (queue.isNotEmpty) {
      final at = queue.removeLast();
      for (final item in _items) {
        if (item.parent == at) {
          out.add(item.id);
          queue.add(item.id);
        }
      }
    }
    return out;
  }

  List<BoardItem> childrenOf(String id) => [
    for (final item in _items)
      if (item.parent == id) item,
  ];

  /// The top node of the mind map this node is in.
  BoardItem rootOf(BoardItem node) {
    var at = node;
    final seen = <String>{};
    while (at.parent != null && seen.add(at.id)) {
      final up = item(at.parent);
      if (up == null) break;
      at = up;
    }
    return at;
  }

  /// How deep a node is: 0 for the top one.
  int depthOf(BoardItem node) {
    var depth = 0;
    var at = node;
    final seen = <String>{};
    while (at.parent != null && seen.add(at.id)) {
      final up = item(at.parent);
      if (up == null) break;
      at = up;
      depth++;
    }
    return depth;
  }

  /// Whether a node is hidden in a folded branch.
  bool hiddenInMind(BoardItem node) {
    var at = node;
    final seen = <String>{};
    while (at.parent != null && seen.add(at.id)) {
      final up = item(at.parent);
      if (up == null) return false;
      if (up.collapsed) return true;
      at = up;
    }
    return false;
  }

  /// The colour of a mind map branch: each first-level branch has its own.
  int branchColor(BoardItem node) {
    final root = rootOf(node);
    if (root.id == node.id) return root.fill ?? mindColors.first;
    var at = node;
    while (at.parent != root.id) {
      final up = item(at.parent);
      if (up == null) break;
      at = up;
    }
    if (at.fill != null) return at.fill!;
    final firsts = childrenOf(root.id);
    final i = firsts.indexWhere((c) => c.id == at.id);
    return mindColors[1 + (i < 0 ? 0 : i) % (mindColors.length - 1)];
  }

  static const mindColors = [0xFF0A6CF0, 0xFF7B61FF, 0xFFE8457C, 0xFFF08A24, 0xFF22A06B, 0xFF1AA3C4, 0xFFD4A20A];

  /// A new node under [parentId], or next to [siblingOf]. The map is laid
  /// out again, and the new node is picked to type into.
  BoardItem addMindNode({String? parentId, String? siblingOf, String text = ''}) {
    final sibling = item(siblingOf);
    final parentIdFinal = parentId ?? sibling?.parent;
    final parent = item(parentIdFinal);
    final node = BoardItem(
      id: newId(),
      kind: ItemKind.mind,
      x: (parent?.x ?? 0) + (parent?.w ?? 0) + 60,
      y: parent?.y ?? 0,
      w: 140,
      h: 40,
      text: text,
      parent: parent?.id,
      align: 'left',
    );
    if (sibling != null) {
      // Right after its sibling, in the list and on the map.
      final at = _items.indexOf(sibling);
      _items.insert(at + 1, node);
      _byId[node.id] = node;
      picked
        ..clear()
        ..add(node.id);
    } else {
      add(node);
    }
    if (parent != null) parent.collapsed = false;
    layoutMind(rootOf(node).id);
    return node;
  }

  /// Lays a mind map out from its top node: each branch to the right of the
  /// node it hangs from, the branches stacked so none overlap.
  void layoutMind(String rootId) {
    final root = item(rootId);
    if (root == null) return;
    const gapX = 56.0, gapY = 14.0;
    for (final node in [root, ...branchOf(rootId).map(item).whereType<BoardItem>()]) {
      _fitMindNode(node);
    }
    double heightOf(BoardItem node) {
      final kids = node.collapsed ? const <BoardItem>[] : childrenOf(node.id);
      if (kids.isEmpty) return node.h;
      final sum = kids.fold<double>(0, (s, k) => s + heightOf(k)) + gapY * (kids.length - 1);
      return math.max(node.h, sum);
    }

    void place(BoardItem node, double top) {
      final kids = node.collapsed ? const <BoardItem>[] : childrenOf(node.id);
      final total = heightOf(node);
      node.y = top + (total - node.h) / 2;
      var y = top + (total - (kids.fold<double>(0, (s, k) => s + heightOf(k)) + gapY * math.max(0, kids.length - 1))) / 2;
      for (final kid in kids) {
        kid.x = node.x + node.w + gapX;
        final h = heightOf(kid);
        place(kid, y);
        y += h + gapY;
      }
    }

    final centre = root.y + root.h / 2;
    final total = heightOf(root);
    place(root, centre - total / 2);
    // The top node stays where it was.
    final drift = centre - (root.y + root.h / 2);
    if (drift != 0) {
      for (final node in [root, ...branchOf(rootId).map(item).whereType<BoardItem>()]) {
        node.y += drift;
      }
    }
  }

  /// A node as wide as its words, within reason.
  void _fitMindNode(BoardItem node) {
    final depth = depthOf(node);
    final size = depth == 0 ? 20.0 : (depth == 1 ? 16.0 : 14.0);
    node.fontSize = size;
    final words = node.text.isEmpty ? 'Idea' : node.text;
    final longest = words.split('\n').fold<int>(0, (m, line) => math.max(m, line.length));
    final lines = words.split('\n').length;
    node.w = (longest * size * .56 + (depth == 0 ? 40 : 28)).clamp(depth == 0 ? 120.0 : 70.0, 320.0);
    final wraps = (longest * size * .56 / (node.w - 24)).ceil().clamp(1, 6);
    node.h = (math.max(lines, wraps) * size * 1.35 + (depth == 0 ? 26 : 16)).clamp(depth == 0 ? 52.0 : 34.0, 400.0);
  }

  // ------------------------------------------------------------- frames

  /// The frames in the order they are shown: left to right, top to bottom.
  List<BoardItem> get frames {
    final list = [
      for (final item in _items)
        if (item.kind == ItemKind.frame) item,
    ];
    list.sort((a, b) {
      final row = (a.y - b.y).abs() < math.min(a.h, b.h) / 2 ? 0 : a.y.compareTo(b.y);
      return row != 0 ? row : a.x.compareTo(b.x);
    });
    return list;
  }

  /// A frame's size for each preset.
  static Size presetSize(String preset) => switch (preset) {
    'phone' => const Size(390, 844),
    'tablet' => const Size(820, 1180),
    'browser' => const Size(1280, 800),
    'desktop' => const Size(1440, 900),
    _ => const Size(1280, 720),
  };

  /// The box around everything, or null on an empty board.
  Rect? get bounds {
    Rect? box;
    for (final item in _items) {
      if (item.kind == ItemKind.arrow) continue;
      if (hiddenInMind(item)) continue;
      box = box == null ? item.rect : box.expandToInclude(item.rect);
    }
    return box;
  }
}
