import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/github.dart' as gh;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../git/graph.dart' show ago;
import 'github_model.dart';

export '../../widgets/markdown_text.dart';

/// GitHub's mark.
class GitHubMark extends StatelessWidget {
  const GitHubMark({super.key, this.size = 15, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      SvgPicture.asset('assets/brand/github.svg', width: size, height: size, colorFilter: ColorFilter.mode(color, BlendMode.srcIn));
}

/// The colors GitHub gives the states of a pull request or issue.
enum Tone { open, merged, closed, muted }

Color toneColor(Tone tone, Tokens t) => Color(switch ((tone, t.dark)) {
  (Tone.open, false) => 0xFF1A7F37,
  (Tone.open, true) => 0xFF3FB950,
  (Tone.merged, false) => 0xFF8250DF,
  (Tone.merged, true) => 0xFFA371F7,
  (Tone.closed, false) => 0xFFCF222E,
  (Tone.closed, true) => 0xFFF85149,
  (Tone.muted, false) => 0xFF59636E,
  (Tone.muted, true) => 0xFF9198A1,
});

/// The icon a list row starts with.
(IconData, Tone) itemState(gh.GhItem item, bool pull) => switch ((pull, item.state)) {
  (true, 'MERGED') => (LucideIcons300.gitMerge, Tone.merged),
  (true, 'CLOSED') => (LucideIcons300.gitPullRequestClosed, Tone.closed),
  (true, _) when item.draft => (LucideIcons300.gitPullRequestDraft, Tone.muted),
  (true, _) => (LucideIcons300.gitPullRequest, Tone.open),
  (false, 'CLOSED') when item.stateReason == 'NOT_PLANNED' => (LucideIcons300.circleSlash, Tone.muted),
  (false, 'CLOSED') => (LucideIcons300.circleCheck, Tone.merged),
  (false, _) => (LucideIcons300.circleDot, Tone.open),
};

/// The icon, word and color for the mark under a title.
(IconData, String, Tone) detailState(gh.GhDetail detail) {
  final pull = detail.head != null, open = detail.state == 'open';
  return switch ((pull, open)) {
    (true, _) when detail.merged => (LucideIcons300.gitMerge, 'Merged', Tone.merged),
    (true, false) => (LucideIcons300.gitPullRequestClosed, 'Closed', Tone.closed),
    (true, true) when detail.draft => (LucideIcons300.gitPullRequestDraft, 'Draft', Tone.muted),
    (true, true) => (LucideIcons300.gitPullRequest, 'Open', Tone.open),
    (false, true) => (LucideIcons300.circleDot, 'Open', Tone.open),
    (false, false) when detail.stateReason == 'not_planned' => (LucideIcons300.circleSlash, 'Closed', Tone.muted),
    (false, false) => (LucideIcons300.circleCheck, 'Closed', Tone.merged),
  };
}

/// "3 days ago" from GitHub's time stamps.
String when(String stamp) {
  final time = DateTime.tryParse(stamp);
  return time == null ? '' : ago(time.millisecondsSinceEpoch ~/ 1000);
}

String firstLine(String text) => text.split('\n').first;

/// The state of a pull request or issue, like GitHub's "Open" mark.
class StateMark extends StatelessWidget {
  const StateMark({super.key, required this.icon, required this.word, required this.tone});
  final IconData icon;
  final String word;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final color = toneColor(tone, t);
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: t.dark ? .2 : .13),
        borderRadius: rounded(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(word, style: t.label.copyWith(color: color)),
        ],
      ),
    );
  }
}

/// A label in its own color, with text that stays readable on it.
class LabelChip extends StatelessWidget {
  const LabelChip(this.label, {super.key});
  final gh.GhLabel label;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final hex = int.tryParse(label.color.replaceFirst('#', ''), radix: 16) ?? 0xEDEDED;
    final base = Color(0xFF000000 | hex);
    final Color ground, ink;
    if (t.dark) {
      // GitHub's dark pages draw a tint and a light text of the same color.
      final hsl = HSLColor.fromColor(base);
      ground = base.withValues(alpha: .25);
      ink = hsl.withLightness(hsl.lightness < .7 ? .7 : hsl.lightness).toColor();
    } else {
      final (r, g, b) = ((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF);
      final light = (r * 299 + g * 587 + b * 114) / 1000 > 150;
      ground = base;
      ink = light ? const Color(0xFF1F2328) : Colors.white;
    }
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(color: ground, borderRadius: rounded(5)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.caption.copyWith(color: ink, fontWeight: FontWeight.w500, height: 1.2),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pictures fetched this run. A null answer means there is none to show.
final Map<String, Future<Uint8List?>> _avatars = {};

/// Someone's GitHub picture, round.
class GhAvatar extends StatelessWidget {
  const GhAvatar(this.url, {super.key, this.size = 20});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final blank = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: t.f2, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: AppIcon(LucideIcons300.user, size: size * .58, color: t.t3),
    );
    final from = url;
    if (from == null || from.isEmpty) return blank;
    return FutureBuilder(
      future: _avatars[from] ??= gh.githubAvatar(url: from),
      builder: (context, picture) {
        final bytes = picture.data;
        if (bytes == null) return blank;
        return ClipOval(
          child: Image.memory(bytes, width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => blank),
        );
      },
    );
  }
}

/// A line that says what went wrong.
class ErrorLine extends StatelessWidget {
  const ErrorLine(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: AppIcon(LucideIcons300.circleAlert, size: 13, color: t.bad),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: t.small.copyWith(color: t.bad)),
        ),
      ],
    );
  }
}

/// A small turning ring, for when GitHub is being asked.
class Busy extends StatelessWidget {
  const Busy({super.key, this.size = 12});
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(strokeWidth: 1.6, color: t.t3),
    );
  }
}

/// A text box for comments: it grows with what is typed, and offers people
/// to mention after an `@`.
class CommentField extends StatefulWidget {
  const CommentField({
    super.key,
    required this.controller,
    required this.mentions,
    this.focusNode,
    this.hint,
    this.minLines = 3,
    this.maxLines = 14,
    this.onSubmit,
  });
  final TextEditingController controller;
  final Mentions mentions;
  final FocusNode? focusNode;
  final String? hint;
  final int minLines, maxLines;

  /// Command and Enter, the way GitHub sends a comment.
  final VoidCallback? onSubmit;

  @override
  State<CommentField> createState() => _CommentFieldState();
}

class _CommentFieldState extends State<CommentField> {
  FocusNode? _own;
  FocusNode get _node => widget.focusNode ?? (_own ??= FocusNode());
  final _link = LayerLink();
  final _list = OverlayPortalController();

  @override
  void initState() {
    super.initState();
    _node.addListener(_focusChanged);
    widget.controller.addListener(_follow);
    widget.mentions.addListener(_mentionsChanged);
  }

  @override
  void didUpdateWidget(CommentField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_follow);
      widget.controller.addListener(_follow);
    }
    if (old.mentions != widget.mentions) {
      old.mentions.removeListener(_mentionsChanged);
      widget.mentions.addListener(_mentionsChanged);
    }
  }

  @override
  void dispose() {
    _node.removeListener(_focusChanged);
    widget.controller.removeListener(_follow);
    widget.mentions.removeListener(_mentionsChanged);
    _own?.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (!_node.hasFocus) widget.mentions.close();
    if (mounted) setState(() {});
  }

  // The caret moves without a change of text too, and that rings as well.
  void _follow() {
    final value = widget.controller.value;
    if (!_node.hasFocus || !value.selection.isValid || !value.selection.isCollapsed) return widget.mentions.close();
    widget.mentions.follow(value.text, value.selection.baseOffset);
  }

  void _mentionsChanged() {
    if (!mounted) return;
    final open = widget.mentions.isOpen;
    if (open != _list.isShowing) open ? _list.show() : _list.hide();
    setState(() {});
  }

  void _pick(int index) {
    final value = widget.controller.value;
    final picked = widget.mentions.pick(index, value.text, value.selection.baseOffset);
    if (picked == null) return;
    widget.controller.value = TextEditingValue(
      text: picked.$1,
      selection: TextSelection.collapsed(offset: picked.$2),
    );
    _node.requestFocus();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final mentions = widget.mentions;
    if (mentions.isOpen) {
      if (key == LogicalKeyboardKey.arrowDown) return _handled(() => mentions.step(1));
      if (key == LogicalKeyboardKey.arrowUp) return _handled(() => mentions.step(-1));
      if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.tab) {
        return _handled(() => _pick(mentions.selected));
      }
      if (key == LogicalKeyboardKey.escape) return _handled(mentions.close);
    }
    final send = widget.onSubmit;
    if (send != null && key == LogicalKeyboardKey.enter && (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed)) {
      return _handled(send);
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handled(VoidCallback act) {
    act();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final focused = _node.hasFocus;
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _list,
        overlayChildBuilder: (context) {
          // The names go under the box, or over it when the window ends there.
          final box = this.context.findRenderObject();
          final bottom = box is RenderBox && box.hasSize ? box.localToGlobal(Offset(0, box.size.height)).dy : 0.0;
          final above = MediaQuery.sizeOf(context).height - bottom < 8 + 28.0 * widget.mentions.shown.length + 16;
          return Positioned(
            left: 0,
            top: 0,
            child: CompositedTransformFollower(
              link: _link,
              targetAnchor: above ? Alignment.topLeft : Alignment.bottomLeft,
              followerAnchor: above ? Alignment.bottomLeft : Alignment.topLeft,
              offset: Offset(0, above ? -4 : 4),
              // A click on a name is not a click away from the box.
              child: TextFieldTapRegion(
                child: _People(mentions: widget.mentions, onPick: _pick),
              ),
            ),
          );
        },
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _key,
          child: AnimatedContainer(
            duration: Motion.of(200),
            curve: Motion.smooth,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: t.f1,
              borderRadius: rounded(9),
              border: Border.all(color: focused ? t.accent : t.line2, width: focused ? 1 : .5),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: rounded(9),
              border: Border.all(color: focused ? t.ring : t.ring.withValues(alpha: 0), width: 3.5, strokeAlign: BorderSide.strokeAlignOutside),
            ),
            child: TextField(
              controller: widget.controller,
              focusNode: _node,
              minLines: widget.minLines,
              maxLines: widget.maxLines,
              autocorrect: false,
              enableSuggestions: false,
              cursorColor: t.accentText,
              cursorWidth: 1.5,
              style: TextStyle(
                fontSize: 12 * t.uiScale,
                height: 1.45,
                color: t.tx,
                fontFamily: t.mono,
                fontFamilyFallback: os.monoFontFallback,
                fontFeatures: const [FontFeature.disable('liga'), FontFeature.disable('calt')],
              ),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: widget.hint,
                hintStyle: TextStyle(fontSize: 12.5 * t.uiScale, height: 1.4, color: t.t3),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The people to pick from, under the text box.
class _People extends StatelessWidget {
  const _People({required this.mentions, required this.onPick});
  final Mentions mentions;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: mentions,
      builder: (context, _) => SizedBox(
        width: 260,
        child: PopPanel(
          radius: 10,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, person) in mentions.shown.indexed)
                  Pressable(
                    onTap: () => onPick(i),
                    radius: 6,
                    selected: i == mentions.selected,
                    builder: (context, s) => Container(
                      height: 28,
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      decoration: BoxDecoration(
                        color: i == mentions.selected ? t.f3 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)),
                        borderRadius: rounded(6),
                      ),
                      child: Row(
                        children: [
                          GhAvatar(person.avatarUrl, size: 18),
                          const SizedBox(width: 8),
                          Text(person.login, style: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2)),
                          if (person.name case final name? when name.isNotEmpty) ...[
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.caption.copyWith(color: t.t3, height: 1.2),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
