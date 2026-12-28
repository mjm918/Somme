import 'package:re_editor/re_editor.dart';

/// Finds what can fold: from a bracket to its partner on a later line. It
/// gives what the editor package's own finder gives, in one pass: that one
/// goes through all folds it has for each one it finds.
class CodeFolds implements CodeChunkAnalyzer {
  const CodeFolds();

  static const _quote = 0x27, _doubleQuote = 0x22, _backslash = 0x5C;

  @override
  List<CodeChunk> run(CodeLines codeLines) {
    // The brackets still open, by what closes each, and their lines.
    final closers = <int>[], lines = <int>[];
    // Where the fold that starts on a line ends.
    final folds = <int, int>{};
    var at = 0;

    void line(String text) {
      // A `\'` or `\"` outside of quotes hides brackets until the next one.
      var hidden = false, doubleHidden = false;
      // The quote the text is in, or 0.
      var inside = 0;
      for (var i = 0; i < text.length; i++) {
        final unit = text.codeUnitAt(i);
        switch (unit) {
          case _quote || _doubleQuote:
            final escaped = i > 0 && text.codeUnitAt(i - 1) == _backslash;
            if (inside != 0) {
              if (unit == inside && !escaped) inside = 0;
            } else if (unit == _quote ? hidden : doubleHidden) {
              // They don't pair up: the rest of the line says nothing.
              if (!escaped) return;
              unit == _quote ? hidden = false : doubleHidden = false;
            } else if (escaped) {
              unit == _quote ? hidden = true : doubleHidden = true;
            } else {
              inside = unit;
            }
          case 0x28 || 0x5B || 0x7B when inside == 0 && !hidden && !doubleHidden:
            closers.add(unit == 0x28 ? 0x29 : unit + 2);
            lines.add(at);
          case 0x29 || 0x5D || 0x7D when inside == 0 && !hidden && !doubleHidden:
            while (closers.isNotEmpty) {
              final closer = closers.removeLast(), from = lines.removeLast();
              if (closer != unit) continue;
              if (at > from) folds.putIfAbsent(from, () => at);
              break;
            }
        }
      }
    }

    for (final segment in codeLines.segments) {
      for (final code in segment.codeLines) {
        line(code.text);
        at++;
      }
    }
    return [for (final from in folds.keys.toList()..sort()) CodeChunk(from, folds[from]!)];
  }
}
