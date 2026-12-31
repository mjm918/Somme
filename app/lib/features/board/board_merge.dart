import 'dart:convert';

import 'board_model.dart';

/// Names a thing as it is written, so a change shows without keeping two
/// copies of a board.
String thingMark(String json) {
  // FNV-1a.
  var hash = 0xcbf29ce484222325;
  for (final unit in json.codeUnits) {
    hash = (hash ^ unit) * 0x100000001b3;
  }
  return hash.toUnsigned(64).toRadixString(36);
}

/// A thing as this Somme writes it, however it was written before. One of a
/// kind this Somme doesn't know stays as it is.
String thingAsWritten(String json) {
  final item = BoardItem.fromJson(jsonDecode(json));
  return item == null ? json : jsonEncode(item.toJson());
}

/// What a board looked like when this device and the account last had the
/// same: a mark of each thing, and the order they are drawn in.
class BoardBase {
  const BoardBase(this.marks, this.order);
  static const empty = BoardBase({}, []);

  /// Of a board, whose things are given as they are written.
  factory BoardBase.of(Map<String, String> things, List<String> order) =>
      BoardBase({for (final e in things.entries) e.key: thingMark(e.value)}, List.unmodifiable(order));

  final Map<String, String> marks;
  final List<String> order;

  Map<String, Object?> toJson() => {
    'order': order,
    'marks': [for (final id in order) marks[id] ?? ''],
  };

  static BoardBase fromJson(Object? json) {
    if (json is! Map) return empty;
    final order = json['order'], marks = json['marks'];
    if (order is! List || marks is! List || order.length != marks.length) return empty;
    return BoardBase({for (var i = 0; i < order.length; i++) '${order[i]}': '${marks[i]}'}, [for (final id in order) '$id']);
  }
}

/// A board's things as they are written, by id, and the order they are drawn.
typedef BoardThings = ({Map<String, String> things, List<String> order});

/// Joins what was changed here and what was changed on another device since
/// both had [base]. Each thing is taken from the side that changed it. When
/// both did, the one here stays, and a change stays over a delete.
BoardThings mergeBoards({required BoardBase base, required BoardThings here, required BoardThings there}) {
  final things = <String, String>{};
  for (final id in {...here.things.keys, ...there.things.keys}) {
    final mine = here.things[id], other = there.things[id], was = base.marks[id];
    final same = (mine == null ? null : thingMark(mine)) == was;
    final kept = same ? other : (mine ?? ((other == null ? null : thingMark(other)) == was ? null : other));
    if (kept != null) things[id] = kept;
  }
  // The order here counts when it was changed here.
  final known = base.marks.keys.toSet();
  List<String> old(List<String> order, Set<String> also) => [
    for (final id in order)
      if (known.contains(id) && also.contains(id)) id,
  ];
  final mineIds = here.order.toSet();
  final moved = !_same(old(here.order, base.order.toSet()), old(base.order, mineIds));
  final (first, second) = moved ? (here.order, there.order) : (there.order, here.order);
  final order = [
    for (final id in first)
      if (things.containsKey(id)) id,
  ];
  // What only the other side has goes over the thing it was over there.
  final placed = order.toSet();
  for (var i = 0; i < second.length; i++) {
    final id = second[i];
    if (!things.containsKey(id) || !placed.add(id)) continue;
    final under = i == 0 ? -1 : order.indexOf(second[i - 1]);
    under < 0 && i > 0 ? order.add(id) : order.insert(under + 1, id);
  }
  return (things: things, order: order);
}

/// A board's things, from the list they are saved as.
BoardThings thingsOf(String list) {
  final things = <String, String>{}, order = <String>[];
  for (final raw in jsonDecode(list) as List) {
    final id = '${(raw as Map)['id']}';
    things[id] = jsonEncode(raw);
    order.add(id);
  }
  return (things: things, order: order);
}

/// Puts on [step], an earlier or later state of the board here, what changed
/// between [was] and [now] when things came from another device.
String carryStep(String step, {required BoardThings was, required BoardThings now}) {
  final got = mergeBoards(base: BoardBase.of(was.things, was.order), here: thingsOf(step), there: now);
  return '[${[for (final id in got.order) got.things[id]].join(',')}]';
}

bool _same(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
