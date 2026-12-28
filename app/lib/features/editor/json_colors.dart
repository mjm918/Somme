import 'package:flutter/painting.dart';

/// A part of a line of JSON, and what it is as the code theme names it.
typedef JsonPart = ({int start, int end, String kind});

/// Splits one line of JSON into its parts. A JSON string never crosses a
/// line, so each line can be read by itself. With `cut` the text starts
/// somewhere inside a line, which may be inside a string: it is read both
/// ways, and the way that makes more sense counts.
List<JsonPart> jsonParts(String text, {bool cut = false}) {
  final plain = _read(text, inString: false);
  if (!cut || plain.odd == 0) return plain.parts;
  final inside = _read(text, inString: true);
  return inside.odd < plain.odd ? inside.parts : plain.parts;
}

final _number = RegExp(r'-?\d+(?:\.\d*)?(?:[eE][-+]?\d*)?');
final _word = RegExp(r'[^\s{}\[\]:,"]+');

/// The parts of `text`, and how much of it can't be JSON.
({List<JsonPart> parts, int odd}) _read(String text, {required bool inString}) {
  final parts = <JsonPart>[];
  var odd = 0, at = 0;
  // The last thing was a value or a key, which no other may follow.
  var full = false;

  void string(int from) {
    // `from` is where to look for the closing quote.
    var end = from;
    while (end < text.length && text.codeUnitAt(end) != 0x22) {
      end += text.codeUnitAt(end) == 0x5C ? 2 : 1;
    }
    end = end < text.length ? end + 1 : text.length;
    var next = end;
    while (next < text.length && text.codeUnitAt(next) == 0x20) {
      next++;
    }
    final key = next < text.length && text.codeUnitAt(next) == 0x3A;
    parts.add((start: at, end: end, kind: key ? 'attr' : 'string'));
    if (full) odd++;
    full = true;
    at = end;
  }

  if (inString) string(0);
  while (at < text.length) {
    final unit = text.codeUnitAt(at);
    if (unit == 0x20 || unit == 0x09) {
      at++;
    } else if (unit == 0x22) {
      string(at + 1);
    } else if ('{}[]:,'.codeUnits.contains(unit)) {
      parts.add((start: at, end: ++at, kind: 'punctuation'));
      full = false;
    } else if (text.startsWith('//', at)) {
      parts.add((start: at, end: text.length, kind: 'comment'));
      at = text.length;
      odd++;
    } else if (text.startsWith('/*', at)) {
      final close = text.indexOf('*/', at + 2);
      final end = close < 0 ? text.length : close + 2;
      parts.add((start: at, end: end, kind: 'comment'));
      at = end;
      odd++;
    } else {
      final end = _word.matchAsPrefix(text, at)?.end ?? at + 1;
      final word = text.substring(at, end);
      if (word == 'true' || word == 'false' || word == 'null') {
        parts.add((start: at, end: end, kind: 'literal'));
      } else if (_number.matchAsPrefix(word)?.end == word.length) {
        parts.add((start: at, end: end, kind: 'number'));
      } else {
        odd += word.length;
      }
      if (full) odd++;
      full = true;
      at = end;
    }
  }
  return (parts: parts, odd: odd);
}

/// One line of JSON with its colors. See [jsonParts].
TextSpan jsonSpan(String text, {required TextStyle style, required Map<String, TextStyle> theme, bool cut = false}) {
  final spans = <TextSpan>[];
  var at = 0;
  for (final part in jsonParts(text, cut: cut)) {
    if (part.start > at) spans.add(TextSpan(text: text.substring(at, part.start)));
    spans.add(TextSpan(text: text.substring(part.start, part.end), style: theme[part.kind]));
    at = part.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(style: style, children: spans);
}
