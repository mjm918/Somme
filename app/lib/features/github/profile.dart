import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../src/rust/api/github.dart' as gh;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/picture.dart';
import '../../widgets/pressable.dart';
import 'github_widgets.dart';

export '../../widgets/markdown_text.dart' show htmlToMarkdown;

/// How long a profile is kept before GitHub is asked again.
const _keep = Duration(minutes: 10);

final Map<String, (gh.GhProfile, DateTime)> _profiles = {};

/// One top-level piece of a README, and whether GitHub centers it.
class ReadmeBlock {
  const ReadmeBlock(this.text, {this.center = false});
  final String text;
  final bool center;
}

/// A `<div>`, `<p>` or heading that asks GitHub to center what is in it.
final _centerOpen = RegExp(r'''<(div|p|h[1-6])\b[^>]*\balign\s*=\s*["']?center["']?[^>]*>''', caseSensitive: false);

/// A link definition on its own line, like `[w]: https://…`.
final _definition = RegExp(r'^ {0,3}\[[^\]\n]+\]:[ \t]*\S.*$', multiLine: true);

/// Code fences. Tags and definitions in them are only text.
final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})[^\n]*(?:\n[\s\S]*?)?(?:\n {0,3}\1[`~]*[ \t]*(?=\n|$)|$(?![\s\S]))', multiLine: true);

/// The README's blocks. Profile READMEs center things with
/// `<div align="center">`, often with Markdown between the tags, and divs
/// inside that one.
List<ReadmeBlock> readmeBlocks(String text) {
  final code = [for (final m in _fence.allMatches(text)) (m.start, m.end)];
  bool inCode(int at) => code.any((c) => at >= c.$1 && at < c.$2);
  // Each block shows on its own, so each needs the link definitions.
  final definitions = [
    for (final m in _definition.allMatches(text))
      if (!inCode(m.start)) m[0]!.trim(),
  ].join('\n');
  final out = <ReadmeBlock>[];
  void add(String part, bool center) {
    final plain = htmlToMarkdown(part).trim();
    if (plain.replaceAll(_definition, '').trim().isEmpty) return;
    out.add(ReadmeBlock(definitions.isEmpty ? plain : '$plain\n\n$definitions', center: center));
  }

  var at = 0;
  while (true) {
    final open = _centerOpen.allMatches(text, at).where((m) => !inCode(m.start)).firstOrNull;
    if (open == null) break;
    final tag = open[1]!.toLowerCase();
    // It ends at the close tag that leaves as many of its kind open as
    // before it, so a <div> inside it does not end it.
    int? end, after;
    var depth = 0;
    for (final m in RegExp('<(/?)$tag\\b[^>]*>', caseSensitive: false).allMatches(text, open.start)) {
      if (inCode(m.start)) continue;
      depth += m[1]!.isEmpty ? 1 : -1;
      if (depth == 0) {
        (end, after) = (m.start, m.end);
        break;
      }
    }
    // A browser ends a paragraph where the next one starts, at an empty line.
    if (tag == 'p') {
      final gap = RegExp(r'\n[ \t]*\n').firstMatch(text.substring(open.end));
      if (gap != null && (end == null || open.end + gap.start < end)) (end, after) = (open.end + gap.start, open.end + gap.start);
    }
    end ??= text.length;
    after ??= text.length;
    add(text.substring(at, open.start), false);
    final inside = text.substring(open.end, end);
    // A centered heading is still a heading.
    add(tag.startsWith('h') ? '${'#' * int.parse(tag.substring(1))} ${inside.trim()}' : inside, true);
    at = after;
  }
  add(text.substring(at), false);
  return out;
}

/// Where a picture of `login`'s README comes from. GitHub shows pictures
/// from the web and from the repository, and never `data:` ones.
Uri? readmePicture(String url, String login) {
  final lower = url.toLowerCase();
  if (lower.startsWith('https://')) return Uri.tryParse(url);
  // These go over a secure line or not at all.
  if (lower.startsWith('http://')) return Uri.tryParse('https://${url.substring(7)}');
  if (url.contains(':') || url.startsWith('//') || url.startsWith(r'\')) return null;
  final path = url.replaceFirst(RegExp(r'^(\./)+'), '').replaceFirst(RegExp(r'^/+'), '');
  return Uri.tryParse('https://raw.githubusercontent.com/$login/$login/HEAD/$path');
}

/// A link a user put on their profile, which may leave out `https://`.
Uri? webLink(String link) {
  link = link.trim();
  final lower = link.toLowerCase();
  if (lower.startsWith('https://') || lower.startsWith('http://')) return Uri.tryParse(link);
  if (link.isNotEmpty && !link.contains(':')) return Uri.tryParse('https://$link');
  return null;
}

/// The profile's picture, big. Only GitHub's picture host is asked.
class _Face extends StatelessWidget {
  const _Face(this.url);
  final String? url;

  static const double _size = 132;

  @override
  Widget build(BuildContext context) {
    final small = GhAvatar(url, size: _size);
    final from = Uri.tryParse(url ?? '');
    if (from == null || from.scheme != 'https' || from.host != 'avatars.githubusercontent.com') return small;
    final big = from.replace(queryParameters: {...from.queryParameters, 's': '464'});
    return FutureBuilder(
      future: fetchPicture(big),
      builder: (context, read) {
        final bytes = read.data;
        if (bytes == null) return small;
        return ClipOval(
          child: Image.memory(bytes, width: _size, height: _size, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => small),
        );
      },
    );
  }
}

/// Shows `login`'s GitHub profile over the window.
Future<void> showProfile(BuildContext context, String login) {
  final width = (MediaQuery.sizeOf(context).width - 64).clamp(360.0, 920.0);
  return showSheet<void>(
    context,
    width: width,
    builder: (_) => ProfileView(login: login),
  );
}

class ProfileView extends StatefulWidget {
  const ProfileView({super.key, required this.login});
  final String login;

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  gh.GhProfile? _profile;
  String? _error;

  String get _page => 'https://github.com/${widget.login}';

  @override
  void initState() {
    super.initState();
    final kept = _profiles[widget.login];
    _profile = kept?.$1;
    if (kept == null || DateTime.now().difference(kept.$2) > _keep) _load();
  }

  Future<void> _load() async {
    try {
      final found = await gh.githubProfile(login: widget.login);
      _profiles[widget.login] = (found, DateTime.now());
      if (mounted) setState(() => _profile = found);
    } on Object catch (e) {
      // Say, too many asks this hour: what GitHub sent before beats nothing.
      if (mounted && _profile == null) setState(() => _error = sayError(e));
    }
  }

  // Settings open on the part about the Somme account.
  void _account() {
    Navigator.of(context).pop();
    core.openSettings('Account');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final profile = _profile;
    if (profile == null) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error case final error?) ...[
              ErrorLine(error),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  WButton(label: 'Somme account and sync', onTap: _account),
                  const SizedBox(width: 8),
                  WButton(label: 'Open on GitHub', onTap: () => launchUrl(Uri.parse(_page))),
                ],
              ),
            ] else
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Busy(),
                  const SizedBox(width: 9),
                  Text('Loading ${widget.login}…', style: t.small),
                ],
              ),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 640;
        final details = _details(t, profile);
        final readme = _readme(t, profile);
        return SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: narrow
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [details, const SizedBox(height: 18), readme])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 232, child: details),
                    const SizedBox(width: 22),
                    Expanded(child: readme),
                  ],
                ),
        );
      },
    );
  }

  Widget _details(Tokens t, gh.GhProfile profile) {
    Widget line(IconData icon, String text, [Uri? link]) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Pressable(
        onTap: link == null ? null : () => launchUrl(link),
        radius: 5,
        builder: (context, s) => Row(
          children: [
            AppIcon(icon, size: 13, color: t.t3),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.small.copyWith(color: link != null && s.hovered ? t.accentText : t.tx),
              ),
            ),
          ],
        ),
      ),
    );
    final name = profile.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Face(profile.avatarUrl),
        const SizedBox(height: 14),
        if (name != null && name.isNotEmpty) SelectableText(name, style: t.largeTitle.copyWith(fontSize: 20 * t.uiScale)),
        SelectableText(
          profile.login,
          style: t.body.copyWith(fontSize: 15 * t.uiScale, color: t.t2),
        ),
        if (profile.bio case final bio? when bio.trim().isNotEmpty) ...[const SizedBox(height: 10), SelectableText(bio.trim(), style: t.body)],
        const SizedBox(height: 12),
        WButton(label: 'View on GitHub', icon: LucideIcons300.externalLink, expand: true, height: 28, onTap: () => launchUrl(Uri.parse(_page))),
        const SizedBox(height: 12),
        Row(
          children: [
            AppIcon(LucideIcons300.users, size: 13, color: t.t3),
            const SizedBox(width: 8),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${profile.followers}',
                    style: TextStyle(color: t.tx, fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: profile.followers == 1 ? ' follower · ' : ' followers · '),
                  TextSpan(
                    text: '${profile.following}',
                    style: TextStyle(color: t.tx, fontWeight: FontWeight.w600),
                  ),
                  const TextSpan(text: ' following'),
                ],
              ),
              style: t.small,
            ),
          ],
        ),
        if (profile.company case final company? when company.trim().isNotEmpty) line(LucideIcons300.building2, company.trim()),
        if (profile.location case final location? when location.trim().isNotEmpty) line(LucideIcons300.mapPin, location.trim()),
        if (profile.blog case final blog? when blog.trim().isNotEmpty) line(LucideIcons300.link, blog.trim(), webLink(blog)),
        if (profile.twitter case final handle? when handle.trim().isNotEmpty)
          line(
            LucideIcons300.atSign,
            handle.trim(),
            RegExp(r'^[A-Za-z0-9_]{1,15}$').hasMatch(handle.trim()) ? Uri.parse('https://x.com/${handle.trim()}') : null,
          ),
        const SizedBox(height: 16),
        WButton(label: 'Somme account and sync', icon: LucideIcons300.settings, outlined: true, expand: true, height: 28, onTap: _account),
      ],
    );
  }

  Widget _readme(Tokens t, gh.GhProfile profile) {
    final text = profile.readme;
    final login = profile.login.isEmpty ? widget.login : profile.login;
    return Container(
      decoration: BoxDecoration(color: t.f1, borderRadius: rounded(11)),
      padding: const EdgeInsets.fromLTRB(18, 13, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$login / README.md', style: t.caption.copyWith(color: t.t3)),
          const SizedBox(height: 10),
          if (profile.readmeError case final error?)
            Text(error, style: t.small)
          else if (text == null || text.trim().isEmpty)
            Text('$login has no profile README.', style: t.small)
          else
            SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final block in readmeBlocks(text))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: MarkdownText(
                        block.text,
                        center: block.center,
                        picture: (uri, alt) {
                          final from = readmePicture('$uri', login);
                          return from == null ? Text(alt ?? '', style: t.small) : WebPicture(from, alt: alt);
                        },
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
