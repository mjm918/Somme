import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../src/rust/api/github.dart' as gh;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import 'github_detail.dart';
import 'github_model.dart';
import 'github_widgets.dart';

/// The pull requests or issues of the terminal's repository, beside the
/// terminals. A click on one opens it in the same panel.
class GitHubPanel extends StatelessWidget {
  const GitHubPanel({super.key, required this.model, required this.onClose});
  final GitHubPanelModel model;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return GlassPanel(
      radius: 12,
      child: ListenableBuilder(
        listenable: Listenable.merge([model, github]),
        builder: (context, _) {
          final ready = github.ready;
          final shown = model.detail;
          final Widget body;
          if (ready == null) {
            body = const Center(child: Busy(size: 16));
          } else if (!ready) {
            body = _Connect(model: model);
          } else if (shown != null) {
            body = GitHubDetailView(key: ValueKey(('detail', shown.kind, shown.number)), model: shown, onBack: model.back);
          } else if (model.drafting) {
            body = _Draft(model: model);
          } else {
            body = _List(key: ValueKey((model.repo, model.kind)), model: model);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 40,
                child: Padding(
                  padding: const EdgeInsets.only(left: 13, right: 6),
                  child: Row(
                    children: [
                      GitHubMark(size: 15, color: t.tx),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          repoName(model.apiRepo),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.body.copyWith(fontWeight: FontWeight.w600, height: 1.2),
                        ),
                      ),
                      if (ready == true) ...[
                        WIconButton(icon: LucideIcons300.refreshCw, label: 'Refresh', size: 26, iconSize: 13, onTap: model.refresh),
                        WIconButton(
                          icon: LucideIcons300.building2,
                          label: 'Choose which organizations Somme can see',
                          size: 26,
                          iconSize: 13,
                          onTap: model.manageAccess,
                        ),
                      ],
                      WIconButton(
                        icon: LucideIcons300.externalLink,
                        label: 'Open on GitHub',
                        size: 26,
                        iconSize: 13,
                        onTap: () => launchUrl(Uri.parse(model.webUrl)),
                      ),
                      WIconButton(icon: LucideIcons300.x, label: 'Close', size: 26, iconSize: 14, onTap: onClose),
                    ],
                  ),
                ),
              ),
              Container(height: 1, color: t.line),
              Expanded(
                child: AnimatedSwitcher(
                  duration: Motion.medium,
                  switchInCurve: Motion.smooth,
                  switchOutCurve: Motion.smooth,
                  layoutBuilder: (now, before) => Stack(fit: StackFit.expand, children: [...before, ?now]),
                  child: KeyedSubtree(key: ValueKey(body.key ?? body.runtimeType), child: body),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Shown until GitHub lets Somme see the user's repositories.
class _Connect extends StatelessWidget {
  const _Connect({required this.model});
  final GitHubPanelModel model;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GitHubMark(size: 36, color: t.t3),
            const SizedBox(height: 14),
            Text('See pull requests and issues here', textAlign: TextAlign.center, style: t.title),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Text(
                'GitHub asks you once, in your browser, to let Somme read and work on your repositories. '
                "The key stays in this computer's keychain.",
                textAlign: TextAlign.center,
                style: t.small,
              ),
            ),
            const SizedBox(height: 16),
            if (model.connecting) ...[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Busy(),
                  const SizedBox(width: 8),
                  Text('Waiting for GitHub in your browser…', style: t.small.copyWith(color: t.tx)),
                ],
              ),
              const SizedBox(height: 10),
              WButton(label: 'Cancel', onTap: model.cancelConnect),
            ] else
              WButton(label: 'Connect GitHub', primary: true, height: 30, onTap: model.connect),
            if (model.error case final error?) ...[
              const SizedBox(height: 14),
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: ErrorLine(error)),
            ],
          ],
        ),
      ),
    );
  }
}

class _List extends StatefulWidget {
  const _List({super.key, required this.model});
  final GitHubPanelModel model;

  @override
  State<_List> createState() => _ListState();
}

class _ListState extends State<_List> {
  late final _filter = TextEditingController(text: widget.model.filter);
  final _scroll = ScrollController();
  int _top = 0;

  @override
  void initState() {
    super.initState();
    // A new list starts at its top.
    widget.model.listAtTop = true;
    _scroll.addListener(_moved);
  }

  @override
  void dispose() {
    _scroll.removeListener(_moved);
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // Tells the model whether the first rows show, so it reads the list again
  // on its own only then.
  void _moved() => widget.model.listAtTop = !_scroll.hasClients || _scroll.offset <= 1;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final model = widget.model;
    final pull = model.pulls;
    final page = model.page;
    final items = page?.items ?? const <gh.GhItem>[];
    // A list read anew starts from its top.
    if (_top != model.top) {
      _top = model.top;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    Widget toggle(IconData icon, String text, bool open) {
      final on = model.open == open;
      return Pressable(
        onTap: () => model.setOpen(open),
        radius: 6,
        selected: on,
        builder: (context, s) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 13, color: on ? t.tx : (s.hovered ? t.t2 : t.t3)),
              const SizedBox(width: 5),
              // Only the color tells which one is on, so the row does not move.
              Text(text, style: t.small.copyWith(height: 1.2, color: on || s.hovered ? t.tx : t.t2)),
            ],
          ),
        ),
      );
    }

    final empty = page != null && items.isEmpty && !model.loading;
    final more = page?.next != null;
    final what = pull ? 'pull requests' : 'issues';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: WField(
                  controller: _filter,
                  height: 28,
                  radius: 8,
                  fontSize: 12.5,
                  padding: const EdgeInsets.only(left: 9, right: 6),
                  hint: 'Filter, like label:bug or author:octocat',
                  leading: AppIcon(LucideIcons300.search, size: 13, color: t.t3),
                  onSubmitted: model.setFilter,
                ),
              ),
              if (!pull) ...[
                const SizedBox(width: 8),
                WButton(label: 'New issue', icon: LucideIcons300.plus, primary: true, height: 28, onTap: model.newIssue),
              ],
            ],
          ),
        ),
        if (model.error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ErrorLine(error),
                const SizedBox(height: 6),
                WButton(label: 'Choose which organizations Somme can see', outlined: true, height: 24, onTap: model.manageAccess),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(9, 0, 12, 5),
          child: Row(
            children: [
              toggle(pull ? LucideIcons300.gitPullRequest : LucideIcons300.circleDot, '${page?.open ?? ''} Open'.trim(), true),
              const SizedBox(width: 8),
              toggle(LucideIcons300.check, '${page?.closed ?? ''} Closed'.trim(), false),
              const Spacer(),
              if (model.loading) const Busy(),
            ],
          ),
        ),
        Container(height: 1, color: t.line),
        Expanded(
          child: empty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(pull ? LucideIcons300.gitPullRequest : LucideIcons300.circleDot, size: 22, color: t.t3),
                      const SizedBox(height: 8),
                      Text('No ${model.open ? 'open' : 'closed'} $what match.', style: t.small),
                    ],
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: items.length + (more ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i >= items.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Center(
                          child: WButton(label: 'Show more', onTap: model.loading ? null : () => model.load(more: true)),
                        ),
                      );
                    }
                    return _Row(item: items[i], pull: pull, onTap: () => model.openItem(items[i].number));
                  },
                ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.item, required this.pull, required this.onTap});
  final gh.GhItem item;
  final bool pull;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (icon, tone) = itemState(item, pull);
    final by = item.author.login;
    final line = switch ((item.state, item.closedAt)) {
      ('MERGED', final at?) => '#${item.number} by $by was merged ${when(at)}',
      ('CLOSED', final at?) => '#${item.number} by $by was closed ${when(at)}',
      _ => '#${item.number} opened ${when(item.createdAt)} by $by',
    };
    final review = item.state != 'OPEN'
        ? null
        : switch (item.review) {
            'APPROVED' => ('Approved', Tone.open),
            'CHANGES_REQUESTED' => ('Changes requested', Tone.closed),
            'REVIEW_REQUIRED' => ('Review required', Tone.muted),
            _ => null,
          };
    final checks = switch (item.checks) {
      'SUCCESS' => (LucideIcons300.check, toneColor(Tone.open, t)),
      'FAILURE' || 'ERROR' => (LucideIcons300.x, toneColor(Tone.closed, t)),
      'PENDING' || 'EXPECTED' => (LucideIcons300.dot, t.warn),
      _ => null,
    };
    return Pressable(
      onTap: onTap,
      radius: 8,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        padding: const EdgeInsets.fromLTRB(8, 7, 9, 8),
        decoration: BoxDecoration(color: s.hovered ? t.f1 : t.f1.withValues(alpha: 0), borderRadius: rounded(8)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: AppIcon(icon, size: 15, color: toneColor(tone, t)),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(item.title, style: t.body.copyWith(fontWeight: FontWeight.w500, height: 1.3)),
                      for (final label in item.labels) LabelChip(label),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: line),
                        if (item.draft && item.state == 'OPEN') const TextSpan(text: ' · Draft'),
                        if (review != null) ...[
                          const TextSpan(text: ' · '),
                          TextSpan(
                            text: review.$1,
                            style: TextStyle(color: toneColor(review.$2, t)),
                          ),
                        ],
                      ],
                    ),
                    style: t.caption.copyWith(color: t.t3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (checks != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: AppIcon(checks.$1, size: 13, color: checks.$2),
              ),
            if (item.comments > 0) ...[
              const SizedBox(width: 7),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: AppIcon(LucideIcons300.messageSquare, size: 12, color: t.t3),
              ),
              const SizedBox(width: 3),
              Text('${item.comments}', style: t.caption.copyWith(color: t.t3)),
            ],
          ],
        ),
      ),
    );
  }
}

/// A new issue being written.
class _Draft extends StatefulWidget {
  const _Draft({required this.model});
  final GitHubPanelModel model;

  @override
  State<_Draft> createState() => _DraftState();
}

class _DraftState extends State<_Draft> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _titleFocus = FocusNode();
  late final _mentions = Mentions(widget.model.apiRepo);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _titleFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _titleFocus.dispose();
    _mentions.dispose();
    super.dispose();
  }

  void _submit() => widget.model.submitIssue(_title.text, _body.text);

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final model = widget.model;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              WIconButton(icon: LucideIcons300.arrowLeft, label: 'Back to issues', size: 26, iconSize: 14, onTap: model.back),
              const SizedBox(width: 6),
              Text('New issue', style: t.title),
            ],
          ),
          const SizedBox(height: 12),
          WField(controller: _title, focusNode: _titleFocus, hint: 'Title', height: 32, radius: 9, onSubmitted: (_) => _submit()),
          const SizedBox(height: 10),
          CommentField(controller: _body, mentions: _mentions, hint: 'Add a description', minLines: 8, maxLines: 24, onSubmit: _submit),
          if (model.error case final error?) ...[const SizedBox(height: 10), ErrorLine(error)],
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: WButton(label: model.submitting ? 'Submitting…' : 'Submit new issue', primary: true, height: 28, onTap: model.submitting ? null : _submit),
          ),
        ],
      ),
    ).animate().fadeIn(duration: Motion.fast);
  }
}
