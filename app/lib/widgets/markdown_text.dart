import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/tokens.dart';
import 'picture.dart';

/// Where a picture in a comment comes from. Any web picture shows, the way
/// GitHub shows it, but over a secure line only. The app's own safe loader
/// fetches it, and that one never asks this computer or the local network.
Uri? _webPicture(Uri uri) => switch (uri.scheme) {
  'https' => uri,
  'http' => uri.replace(scheme: 'https'),
  _ => null,
};

void _openLink(String? href) {
  final uri = href == null ? null : Uri.tryParse(href);
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) launchUrl(uri);
}

String? _attr(String tag, String name) =>
    RegExp('\\b$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))', caseSensitive: false).firstMatch(tag)?.groups([1, 2, 3]).whereType<String>().firstOrNull;

RegExp _tag(String names) => RegExp('</?(?:$names)\\b[^>]*>', caseSensitive: false);

/// Code fences, and code between backticks. What is in them stays as it is.
final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})[^\n]*(?:\n[\s\S]*?)?(?:\n {0,3}\1[`~]*[ \t]*(?=\n|$)|$(?![\s\S]))', multiLine: true);
final _codeSpan = RegExp(r'(`+)(?!`)[\s\S]*?[^`]\1(?!`)');

/// Tags GitHub knows that have no like in Markdown. They go, and what is
/// between them stays. Other words in angle brackets, like `Vec<T>`, stay.
final _plainTags = _tag(
  'span|sub|sup|small|big|font|ins|u|mark|abbr|cite|q|samp|var|tt|nobr|wbr|dl|dt|dd|thead|tbody|tfoot|caption|colgroup|col|'
  'figure|figcaption|article|section|center|picture|video|audio|source|input|label|g-emoji|div|p|details|summary|table|tr|td|th|'
  'ul|ol|li|pre|code|kbd|a|img|br|hr|h[1-6]|b|strong|i|em|del|s|strike',
);

/// Turns the HTML that READMEs and comments mix into their Markdown into
/// Markdown, as far as it has a like: pictures, links, headings, bold,
/// lists, tables, folded parts and line breaks. Other tags go, and what is
/// between them stays. Code is left as it is.
String htmlToMarkdown(String text) {
  // Code is set aside first, so nothing in it changes.
  final kept = <String>[];
  String keep(String code) {
    kept.add(code);
    return '\u0000${kept.length - 1}\u0000';
  }

  var part = text.replaceAllMapped(_fence, (m) => keep(m[0]!));
  part = part.replaceAllMapped(_codeSpan, (m) => keep(m[0]!));
  part = _convert(part, keep);
  // The code goes back where it was. Code kept inside code takes a second go.
  final mark = RegExp('\u0000(\\d+)\u0000');
  for (var i = 0; i < 3 && part.contains('\u0000'); i++) {
    part = part.replaceAllMapped(mark, (m) => kept.elementAtOrNull(int.parse(m[1]!)) ?? '');
  }
  return part;
}

/// The HTML of [text] as Markdown. Its code is already set aside by [keep].
String _convert(String text, String Function(String) keep) {
  var part = text;
  part = part.replaceAll(RegExp(r'<!--[\s\S]*?(?:-->|$)'), '');
  // Preformatted text becomes a code block.
  part = part.replaceAllMapped(RegExp(r'<pre\b[^>]*>([\s\S]*?)</pre\s*>', caseSensitive: false), (m) {
    final code = _entities(m[1]!.replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '')).replaceAll(RegExp(r'^\n+|\n+$'), '');
    return '\n\n${keep('```\n$code\n```')}\n\n';
  });
  part = part.replaceAllMapped(RegExp(r'<(code|kbd|samp|tt)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false), (m) {
    final code = _entities(m[2]!.replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '')).replaceAll(RegExp(r'\s*\n\s*'), ' ');
    return code.trim().isEmpty ? '' : keep(code.contains('`') ? '`` $code ``' : '`$code`');
  });
  part = part.replaceAllMapped(RegExp(r'<img\b[^>]*>', caseSensitive: false), (m) {
    final src = _attr(m[0]!, 'src');
    if (src == null || src.isEmpty) return '';
    final alt = (_attr(m[0]!, 'alt') ?? '').replaceAll(RegExp(r'[\[\]]'), '');
    return '![$alt](${src.replaceAll(' ', '%20')})';
  });
  part = part.replaceAll(RegExp(r'<source\b[^>]*>', caseSensitive: false), '');
  // A line break and the end of the line it is on are one break.
  part = part.replaceAll(RegExp(r'<br\s*/?>[ \t]*\n?', caseSensitive: false), '  \n');
  part = part.replaceAll(RegExp(r'<hr\b[^>]*>', caseSensitive: false), '\n\n---\n\n');
  part = part.replaceAllMapped(
    RegExp(r'<h([1-6])\b[^>]*>([\s\S]*?)</h\1\s*>', caseSensitive: false),
    (m) => '\n\n${'#' * int.parse(m[1]!)} ${_oneLine(m[2]!)}\n\n',
  );
  part = part.replaceAllMapped(RegExp(r'<a\b[^>]*>([\s\S]*?)</a\s*>', caseSensitive: false), (m) {
    final href = _attr(m[0]!.substring(0, m[0]!.indexOf('>') + 1), 'href');
    final inner = m[1]!.trim();
    return href == null || href.isEmpty || inner.isEmpty ? inner : '[$inner](${href.replaceAll(' ', '%20')})';
  });
  part = part.replaceAllMapped(RegExp(r'<(b|strong)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false), (m) => _wrap(m[2]!, '**'));
  part = part.replaceAllMapped(RegExp(r'<(i|em)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false), (m) => _wrap(m[2]!, '*'));
  part = part.replaceAllMapped(RegExp(r'<(del|s|strike)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false), (m) => _wrap(m[2]!, '~~'));
  // A folded part shows open, under its title.
  part = part.replaceAllMapped(RegExp(r'<summary\b[^>]*>([\s\S]*?)</summary\s*>', caseSensitive: false), (m) => '\n\n${_wrap(_oneLine(m[1]!), '**')}\n\n');
  part = part.replaceAllMapped(RegExp(r'<table\b[^>]*>([\s\S]*?)</table\s*>', caseSensitive: false), (m) => _table(m[1]!, (cell) => _convert(cell, keep)));
  part = _lists(part);
  // Tags that start a new block leave a gap, the others leave nothing.
  part = part.replaceAll(_tag('div|p|picture|details|table|tr|section|center|article|figure'), '\n\n');
  part = part.replaceAll(_plainTags, '');
  part = part.replaceAll(RegExp(r'\n[ \t]*\n(?:[ \t]*\n)+'), '\n\n');
  return part;
}

String _entities(String text) =>
    text.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&#39;', "'").replaceAll('&nbsp;', ' ').replaceAll('&amp;', '&');

String _oneLine(String text) => text.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();

/// Bold or slanted words. Markdown wants the marks right next to the words.
String _wrap(String inner, String mark) {
  final words = inner.trim();
  return words.isEmpty ? '' : '$mark$words$mark';
}

/// An HTML table as a Markdown one. The first row is its head.
String _table(String inside, String Function(String) convert) {
  final rows = <List<String>>[];
  for (final row in RegExp(r'<tr\b[^>]*>([\s\S]*?)(?:</tr\s*>|(?=<tr\b)|$)', caseSensitive: false).allMatches(inside)) {
    final cells = [
      for (final cell in RegExp(r'<t[hd]\b[^>]*>([\s\S]*?)(?:</t[hd]\s*>|(?=<t[hd]\b)|$)', caseSensitive: false).allMatches(row[1]!))
        convert(cell[1]!).replaceAll('  \n', ' ').replaceAll(RegExp(r'\s*\n\s*'), ' ').replaceAll('|', r'\|').trim(),
    ];
    if (cells.isNotEmpty) rows.add(cells);
  }
  if (rows.isEmpty) return '\n\n';
  final wide = rows.fold<int>(0, (n, row) => row.length > n ? row.length : n);
  String line(List<String> cells) => '| ${[for (var i = 0; i < wide; i++) i < cells.length ? cells[i] : ''].join(' | ')} |';
  return '\n\n${[line(rows.first), line(List.filled(wide, '---')), for (final row in rows.skip(1)) line(row)].join('\n')}\n\n';
}

/// HTML lists as Markdown ones, inner lists set in under their item.
String _lists(String text) {
  final out = StringBuffer();
  // For each list still open: whether it counts, and the next number.
  final open = <(bool, int)>[];
  var at = 0;
  for (final m in RegExp(r'[ \t]*<(/?)(ul|ol|li)\b[^>]*>[ \t]*\n?', caseSensitive: false).allMatches(text)) {
    out.write(text.substring(at, m.start));
    at = m.end;
    final closing = m[1]!.isNotEmpty, tag = m[2]!.toLowerCase();
    if (tag == 'li') {
      if (closing) continue;
      if (open.isEmpty) open.add((false, 1));
      final (counts, next) = open.last;
      open.last = (counts, next + 1);
      final indent = [for (final (counts, _) in open.take(open.length - 1)) counts ? '   ' : '  '].join();
      out.write('\n$indent${counts ? '$next. ' : '- '}');
    } else if (closing) {
      if (open.isNotEmpty) open.removeLast();
      out.write(open.isEmpty ? '\n\n' : '\n');
    } else {
      final start = int.tryParse(_attr(m[0]!, 'start') ?? '') ?? 1;
      if (open.isEmpty) out.write('\n\n');
      open.add((tag == 'ol', start));
    }
  }
  out.write(text.substring(at));
  return out.toString();
}

/// Markdown as GitHub shows it, in comments and in files.
class MarkdownText extends StatelessWidget {
  const MarkdownText(this.text, {super.key, this.center = false, this.picture, this.size = 12.5, this.html = false});
  final String text;

  /// How big the plain words are.
  final double size;

  /// Whether the text sits in the middle, as some READMEs ask.
  final bool center;

  /// The text may have HTML in it, like comments on GitHub: pasted
  /// pictures, folded parts and tables. It shows as GitHub shows it.
  final bool html;

  /// Draws a picture. Without it web pictures show through the safe loader.
  final Widget Function(Uri uri, String? alt)? picture;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final body = t.body.copyWith(fontSize: size * t.uiScale, height: 1.5);
    final code = t.code.copyWith(fontSize: (size - 1) * t.uiScale, height: 1.45, backgroundColor: t.f2);
    TextStyle head(double by) => t.body.copyWith(fontSize: (size + by) * t.uiScale, fontWeight: FontWeight.w600, height: 1.3);
    final align = center ? WrapAlignment.center : WrapAlignment.start;
    return MarkdownBody(
      data: html ? htmlToMarkdown(text) : text,
      softLineBreak: true,
      fitContent: !center,
      onTapLink: (_, href, _) => _openLink(href),
      imageBuilder: (uri, _, alt) {
        if (picture case final draw?) return draw(uri, alt);
        final named = alt != null && alt.isNotEmpty ? alt : '[picture]';
        final from = _webPicture(uri);
        if (from == null) return Text(alt != null && alt.isNotEmpty ? '[picture: $alt]' : '[picture]', style: t.small);
        return WebPicture(from, alt: named);
      },
      styleSheet: MarkdownStyleSheet(
        textAlign: align,
        h1Align: align,
        h2Align: align,
        h3Align: align,
        h4Align: align,
        h5Align: align,
        h6Align: align,
        p: body,
        a: body.copyWith(color: t.accentText),
        code: code,
        h1: head(4.5),
        h2: head(3),
        h3: head(1.5),
        h4: head(.5),
        h5: head(0),
        h6: head(0),
        em: const TextStyle(fontStyle: FontStyle.italic),
        strong: const TextStyle(fontWeight: FontWeight.w600),
        del: const TextStyle(decoration: TextDecoration.lineThrough),
        blockquote: body.copyWith(color: t.t2),
        listBullet: body.copyWith(color: t.t2),
        tableHead: body.copyWith(fontWeight: FontWeight.w600),
        tableBody: body,
        checkbox: body.copyWith(color: t.accentText),
        blockSpacing: 9,
        listIndent: 20,
        blockquotePadding: const EdgeInsets.only(left: 11, top: 2, bottom: 2),
        blockquoteDecoration: BoxDecoration(
          border: Border(left: BorderSide(color: t.line2, width: 3)),
        ),
        codeblockPadding: const EdgeInsets.all(10),
        codeblockDecoration: BoxDecoration(color: t.f1, borderRadius: rounded(7)),
        tableBorder: TableBorder.all(color: t.line, width: .5),
        tableColumnWidth: const _ByContent(),
        tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: t.line)),
        ),
      ),
    );
  }
}

/// Sizes a table's columns as GitHub does: each as wide as its words want,
/// and when they don't all fit, each gives up room in step with its size,
/// so a short column stays short. The table shares room out by flex.
class _ByContent extends TableColumnWidth {
  const _ByContent();

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      cells.fold(0.0, (most, cell) => math.max(most, cell.getMinIntrinsicWidth(double.infinity)));

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      cells.fold(0.0, (most, cell) => math.max(most, cell.getMaxIntrinsicWidth(double.infinity)));

  @override
  double? flex(Iterable<RenderBox> cells) => math.max(1.0, maxIntrinsicWidth(cells, 0));
}
