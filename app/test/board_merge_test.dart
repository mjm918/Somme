import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:somme/features/board/board_merge.dart';

BoardThings board(Map<String, String> things, [List<String>? order]) => (things: things, order: order ?? things.keys.toList());

void main() {
  final was = board({'a': '1', 'b': '2', 'c': '3'});
  final base = BoardBase.of(was.things, was.order);
  void check(BoardThings here, BoardThings there, Map<String, String> things, String order) {
    final got = mergeBoards(base: base, here: here, there: there);
    expect(got.things, things);
    expect(got.order.join(), order);
    expect(got.order.toSet(), got.things.keys.toSet());
  }

  test('each side keeps what it changed', () {
    check(board({'a': '1!', 'b': '2', 'c': '3'}), board({'a': '1', 'b': '2', 'c': '3!'}), {'a': '1!', 'b': '2', 'c': '3!'}, 'abc');
  });

  test('changed on both sides: the one here stays', () {
    check(board({'a': 'here', 'b': '2', 'c': '3'}), board({'a': 'there', 'b': '2', 'c': '3'}), {'a': 'here', 'b': '2', 'c': '3'}, 'abc');
  });

  test('deleted on one side goes, unless the other side changed it', () {
    check(board({'a': '1', 'c': '3'}), was, {'a': '1', 'c': '3'}, 'ac');
    check(was, board({'a': '1', 'c': '3'}), {'a': '1', 'c': '3'}, 'ac');
    check(board({'a': '1', 'c': '3'}), board({'a': '1', 'b': '2!', 'c': '3'}), {'a': '1', 'b': '2!', 'c': '3'}, 'abc');
    check(board({'a': '1', 'b': '2!', 'c': '3'}), board({'a': '1', 'c': '3'}), {'a': '1', 'b': '2!', 'c': '3'}, 'abc');
  });

  test('new on both sides: both stay, over what they were over', () {
    check(
      board({'a': '1', 'x': 'x', 'b': '2', 'c': '3'}),
      board({'a': '1', 'b': '2', 'c': '3', 'y': 'y'}),
      {'a': '1', 'b': '2', 'c': '3', 'x': 'x', 'y': 'y'},
      'axbcy',
    );
  });

  test('an order changed here stays, with what is new there', () {
    check(board({'c': '3', 'a': '1', 'b': '2'}), board({'a': '1', 'b': '2', 'c': '3', 'y': 'y'}), {'a': '1', 'b': '2', 'c': '3', 'y': 'y'}, 'cyab');
  });

  test('an order changed there comes here', () {
    check(was, board({'c': '3', 'b': '2', 'a': '1'}), {'a': '1', 'b': '2', 'c': '3'}, 'cba');
  });

  test('nothing known of before: all of both', () {
    final got = mergeBoards(base: BoardBase.empty, here: board({'a': '1'}), there: board({'b': '2'}));
    expect(got.things, {'a': '1', 'b': '2'});
  });

  test('what both had is written down and read again', () {
    final again = BoardBase.fromJson(jsonDecode(jsonEncode(base.toJson())));
    expect(again.marks, base.marks);
    expect(again.order, base.order);
    expect(BoardBase.fromJson({'order': 3}).order, isEmpty);
  });

  test('a thing written another way is the same thing', () {
    const other = '{"kind":"sticky","id":"a","h":100,"w":160,"y":0,"x":12.04,"fontSize":15}';
    final here = thingAsWritten(other);
    expect(thingAsWritten(here), here);
    expect(thingAsWritten('{"id":"a","kind":"hologram"}'), '{"id":"a","kind":"hologram"}');
  });
}
