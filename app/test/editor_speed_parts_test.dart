// The parts that keep the editor quick in long files: they must say the
// same as the slow ways they stand in for.
import 'dart:convert';
import 'dart:math';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_editor/re_editor.dart';
import 'package:somme/features/editor/code_find.dart';
import 'package:somme/features/editor/code_folds.dart';
import 'package:somme/features/editor/json_colors.dart';

CodeLineSelection at(int line, int offset, [int? toLine, int? to]) =>
    CodeLineSelection(baseIndex: line, baseOffset: offset, extentIndex: toLine ?? line, extentOffset: to ?? offset);

CodeFindOption plain(String text) => CodeFindOption(pattern: text, caseSensitive: false, regex: false);

void main() {
  group('folds', () {
    test('are the same as the editor package finds', () {
      final random = Random(7);
      const pieces = ['{', '}', '[', ']', '(', ')', '"', "'", r'\"', r"\'", r'\\', 'a', ' ', '"x": ', ',', '\n', '\n', '\n  '];
      for (var round = 0; round < 3000; round++) {
        final text = [for (var i = random.nextInt(60); i >= 0; i--) pieces[random.nextInt(pieces.length)]].join();
        final lines = CodeLineEditingController.fromText(text).codeLines;
        expect(const CodeFolds().run(lines), const DefaultCodeChunkAnalyzer().run(lines), reason: jsonEncode(text));
      }
    });

    test('of a long file are found at once', () {
      final text = const JsonEncoder.withIndent('  ').convert([
        for (var i = 0; i < 20000; i++)
          {
            'id': i,
            'tags': ['a', 'b'],
          },
      ]);
      final lines = CodeLineEditingController.fromText(text).codeLines;
      final clock = Stopwatch()..start();
      final folds = const CodeFolds().run(lines);
      expect(folds.length, 40001);
      expect((folds.first.index, folds.first.end), (0, lines.length - 1));
      expect(clock.elapsedMilliseconds, lessThan(1500));
    });
  });

  group('find', () {
    test('gives the line and the place in it of each match', () {
      final (:matches, :index) = findAll('one\n\nTwo one\none', plain('ONE'), from: at(2, 5), after: false);
      expect(matches, [at(0, 0, 0, 3), at(2, 4, 2, 7), at(3, 0, 3, 3)]);
      // The one around the cursor.
      expect(index, 1);
    });

    test('goes to the match before the cursor, or after it once replaced', () {
      const text = 'a\nb a\nc a\n';
      ({int index, List<CodeLineSelection> matches}) from(CodeLineSelection cursor, bool after) => findAll(text, plain('a'), from: cursor, after: after);
      expect(from(at(2, 0), false).index, 1);
      expect(from(at(2, 0), true).index, 2);
      expect(from(at(0, 0), false).index, 0);
      expect(from(at(3, 0), true).index, 2);
    });

    test('takes patterns, across lines too, and none that is not valid', () {
      final (:matches, index: _) = findAll(
        'x{\n}\n{ \n}',
        const CodeFindOption(pattern: r'\{\s*\}', caseSensitive: true, regex: true),
        from: at(0, 0),
        after: false,
      );
      expect(matches, [at(0, 1, 1, 1), at(2, 0, 3, 1)]);
      expect(findAll('a(', const CodeFindOption(pattern: '(', caseSensitive: true, regex: true), from: at(0, 0), after: false).matches, isEmpty);
    });

    test('takes no longer for each match in a long file', () {
      final text = 'person e\n' * 100000;
      final clock = Stopwatch()..start();
      final (:matches, index: _) = findAll(text, plain('e'), from: at(0, 0), after: false);
      expect(matches.length, 200000);
      expect(matches.last, at(99999, 7, 99999, 8));
      expect(clock.elapsedMilliseconds, lessThan(3000));
    });

    testWidgets('marks only what is near the screen, and all of it in time', (tester) async {
      final code = CodeLineEditingController.fromText('find me\n' * 5000);
      final find = CodeFind(code);
      await tester.runAsync(() async {
        find.findMode();
        find.findInputController.text = 'me';
        while (find.value!.searching) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      });
      expect(find.value!.result!.matches.length, 5000);
      expect(find.allMatchSelections!.length, lessThan(500));
      expect(find.allMatchSelections!.first, at(0, 5, 0, 7));
      expect(identical(find.allMatchSelections, find.allMatchSelections), isTrue);
      expect(find.showing(10, 60), isFalse);
      expect(find.showing(3000, 3050), isTrue);
      final marks = find.allMatchSelections!;
      expect(marks.first.startIndex, lessThanOrEqualTo(3000));
      expect(marks.last.startIndex, allOf(greaterThanOrEqualTo(3050), lessThan(3500)));
      // The end of the file, and past it.
      find.showing(4990, 5000);
      expect(find.allMatchSelections!.last, at(4999, 5, 4999, 7));
      // Folded lines are not marked, and those after them move up.
      code.collapseChunk(4800, 4995);
      await tester.runAsync(() async {
        while (find.value!.searching || !identical(find.value!.result!.codeLines, code.codeLines)) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          if (find.value!.result!.codeLines.equals(code.codeLines)) break;
        }
      });
      expect(find.allMatchSelections!.last, at(4999 - 194, 5, 4999 - 194, 7));
      find.dispose();
      code.dispose();
    });

    testWidgets('replaces one match, then all the others', (tester) async {
      final code = CodeLineEditingController.fromText('a b a\nb a');
      final find = CodeFind(code);
      Future<void> done() => tester.runAsync(() async {
        do {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        } while (find.value!.searching || (find.value!.result?.dirty ?? false));
      });
      find.replaceMode();
      find.findInputController.text = 'a';
      find.replaceInputController.text = 'cc';
      await done();
      expect((find.value!.result!.index, find.value!.result!.matches.length), (0, 3));
      find.replaceMatch();
      await done();
      expect(code.text, 'cc b a\nb a');
      expect((find.value!.result!.index, find.currentMatchSelection), (0, at(0, 5, 0, 6)));
      find.replaceAllMatches();
      await done();
      expect(code.text, 'cc b cc\nb cc');
      expect(find.value!.result, isNull);
      code.undo();
      expect(code.text, 'cc b a\nb a');
      find.dispose();
      code.dispose();
    });
  });

  group('JSON', () {
    List<(String, String)> parts(String text, {bool cut = false}) => [
      for (final part in jsonParts(text, cut: cut))
        if (part.kind != 'punctuation') (text.substring(part.start, part.end), part.kind),
    ];

    test('is split into its parts', () {
      expect(parts(r'  "a \" b" : "c: d", "n": [-1.5e+3, true, null, "x"], // why'), [
        (r'"a \" b"', 'attr'),
        ('"c: d"', 'string'),
        ('"n"', 'attr'),
        ('-1.5e+3', 'number'),
        ('true', 'literal'),
        ('null', 'literal'),
        ('"x"', 'string'),
        ('// why', 'comment'),
      ]);
      expect(parts('{"a": "cut o'), [('"a"', 'attr'), ('"cut o', 'string')]);
      expect(parts(''), isEmpty);
      expect(parts(r'"\'), [(r'"\', 'string')]);
    });

    test('is read right from anywhere inside a long line', () {
      final line = jsonEncode([
        for (var i = 0; i < 40; i++)
          {
            'id': i,
            'name': 'person $i',
            'at': 'http://x.y/$i',
            'n': ['1', '2'],
            'ok': i.isEven,
          },
      ]);
      final whole = jsonParts(line);
      var wrong = 0, seen = 0;
      for (var start = 1; start < line.length - 120; start++) {
        final cut = jsonParts(line.substring(start, start + 120), cut: true);
        for (final part in cut) {
          // What is cut off at an end may look like something else.
          if (part.start == 0 || part.end >= 118) continue;
          seen++;
          if (!whole.contains((start: part.start + start, end: part.end + start, kind: part.kind))) wrong++;
        }
      }
      expect(seen, greaterThan(10000));
      expect(wrong / seen, lessThan(.001));
    });

    test('keeps every letter when it is colored', () {
      const style = TextStyle(fontSize: 13);
      for (final text in ['{"a": 1, oops "b"}', 'plain words', '', '  ', r'x\', '"open']) {
        for (final cut in [false, true]) {
          expect(jsonSpan(text, style: style, theme: const {}, cut: cut).toPlainText(), text);
        }
      }
    });
  });
}
