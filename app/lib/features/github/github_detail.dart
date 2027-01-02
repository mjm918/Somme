import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../src/rust/api/github.dart' as gh;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../git/changes.dart' show plural;
import '../git/diff_list.dart';
import 'github_model.dart';
import 'github_widgets.dart';

String _mergeLabel(gh.GhMerge method) => switch (method) {
  gh.GhMerge.merge => 'Create a merge commit',
  gh.GhMerge.squash => 'Squash and merge',
  gh.GhMerge.rebase => 'Rebase and merge',
};

/// One pull request or issue: its conversation, and for a pull request its
/// commits, checks and changed files.
class GitHubDetailView extends StatefulWidget {
  const GitHubDetailView({super.key, required this.model, required this.onBack});
  final GitHubDetailModel model;
  final VoidCallback onBack;

  @override
  State<GitHubDetailView> createState() => _GitHubDetailViewState();
}

class _GitHubDetailViewState extends State<GitHubDetailView> {
  GitHubDetailModel get _model => widget.model;
  final _comment = TextEditingController();
  final _title = TextEditingController();
  final _titleFocus = FocusNode();
  late final _mentions = Mentions(_model.repo);

  @override
  void initState() {
    super.initState();
    _model.addListener(_changed);
    _comment.addListener(_typed);
    _changed();
  }

  @override
  void dispose() {
    _model.removeListener(_changed);
    _comment.dispose();
    _title.dispose();
    _titleFocus.dispose();
    _mentions.dispose();
    super.dispose();
  }

  void _changed() {
    _mentions.setTakingPart(_model.takingPart);
    if (mounted) setState(() {});
  }

  /// The buttons say other things once something is typed.
  bool _hadText = false;
  void _typed() {
    final has = _comment.text.trim().isNotEmpty;
    if (has != _hadText) setState(() => _hadText = has);
  }

  /// Sends a change that takes the typed comment with it, and empties the
  /// box once it went through.
  Future<void> _send(Future<bool> Function(String text) act) async {
    if (await act(_comment.text) && mounted) _comment.clear();
  }

  void _editTitle() {
    _title.text = _model.detail?.title ?? '';
    _model.editTitle(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _titleFocus.requestFocus();
    });
  }

  /// Whether the signed-in user may close, reopen and retitle it.
  bool _canManage(gh.GhOpened opened) {
    final me = core.account.value?.login;
    return opened.info.canPush || (me != null && me.toLowerCase() == opened.detail.user.login.toLowerCase());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final opened = _model.opened;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 6, 2),
          child: Row(
            children: [
              WButton(label: _model.pull ? 'Pull requests' : 'Issues', icon: LucideIcons300.arrowLeft, outlined: true, onTap: widget.onBack),
              const Spacer(),
              if (_model.busy) const Padding(padding: EdgeInsets.only(right: 8), child: Busy()),
              WIconButton(
                icon: LucideIcons300.externalLink,
                label: 'Open this one on GitHub',
                size: 26,
                iconSize: 13,
                onTap: () => launchUrl(Uri.parse(_model.webUrl)),
              ),
            ],
          ),
        ),
        if (opened == null)
          Padding(padding: const EdgeInsets.all(14), child: _model.error != null ? ErrorLine(_model.error!) : const _Loading())
        else ...[
          _header(t, opened),
          if (_model.pull)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Segmented(
                items: [
                  'Conversation ${opened.detail.comments}',
                  'Commits ${opened.detail.commits}',
                  'Checks ${opened.checks.length}',
                  'Files ${opened.detail.changedFiles}',
                ],
                index: _model.section.index,
                onChanged: (i) => _model.showSection(GhSection.values[i]),
              ),
            ),
          const SizedBox(height: 10),
          Container(height: 1, color: t.line),
          Expanded(
            child: switch (_model.section) {
              GhSection.files => _files(t, opened.detail),
              GhSection.commits => _scrolled([_commits(t)]),
              GhSection.checks => _scrolled([_checks(t, opened)]),
              // Text of the talk can be picked across its parts, to copy it.
              GhSection.conversation => SelectionArea(child: _scrolled(_conversation(t, opened))),
            },
          ),
        ],
      ],
    );
  }

  Widget _scrolled(List<Widget> children) => ListView(
    key: PageStorageKey(_model.section),
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
    children: [
      if (_model.error case final error?) Padding(padding: const EdgeInsets.only(bottom: 10), child: ErrorLine(error)),
      ...children,
    ],
  );

  Widget _header(Tokens t, gh.GhOpened opened) {
    final detail = opened.detail;
    final (icon, word, tone) = detailState(detail);
    final author = detail.user.login;
    final head = detail.head, base = detail.base;
    final String summary;
    if (head != null && base != null) {
      final commits = plural(detail.commits, 'commit');
      if (detail.merged) {
        final by = detail.mergedBy?.login ?? author;
        summary = '$by merged $commits into ${base.name} from ${head.label} ${when(detail.mergedAt ?? '')}'.trim();
      } else {
        summary = '$author wants to merge $commits into ${base.name} from ${head.label}';
      }
    } else {
      summary = '$author opened this issue ${when(detail.createdAt)} · ${plural(detail.comments, 'comment')}';
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(13, 8, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_model.editingTitle)
            Row(
              children: [
                Expanded(
                  child: WField(controller: _title, focusNode: _titleFocus, height: 30, radius: 8, onSubmitted: _model.rename),
                ),
                const SizedBox(width: 6),
                WButton(label: 'Cancel', height: 28, onTap: () => _model.editTitle(false)),
                const SizedBox(width: 6),
                WButton(label: 'Save', primary: true, height: 28, onTap: _model.busy ? null : () => _model.rename(_title.text)),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SelectableText.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: detail.title),
                        TextSpan(
                          text: ' #${detail.number}',
                          style: TextStyle(color: t.t3, fontWeight: FontWeight.w400),
                        ),
                      ],
                    ),
                    style: t.title.copyWith(fontSize: 16 * t.uiScale, fontWeight: FontWeight.w600, height: 1.3),
                  ),
                ),
                if (_canManage(opened)) ...[const SizedBox(width: 8), WButton(label: 'Edit', outlined: true, height: 24, onTap: _editTitle)],
              ],
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              StateMark(icon: icon, word: word, tone: tone),
              const SizedBox(width: 9),
              Expanded(child: Text(summary, style: t.small)),
            ],
          ),
        ],
      ),
    );
  }

  // ---- conversation

  List<Widget> _conversation(Tokens t, gh.GhOpened opened) {
    final detail = opened.detail;
    final mergeBox = _mergeBox(t, opened);
    return [
      _facts(t, opened),
      const SizedBox(height: 12),
      _CommentCard(author: detail.user, at: detail.createdAt, body: detail.body),
      for (final event in opened.events)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: switch (event) {
            gh.GhEvent_Comment(:final author, :final body, :final at) => _CommentCard(author: author, at: at, body: body),
            gh.GhEvent_Review() => _ReviewEntry(event),
            gh.GhEvent_Commit(:final sha, :final message, :final author, :final at) => _CommitLine(
              sha: sha,
              message: message,
              author: author,
              at: at,
              onTap: () => launchUrl(Uri.parse(_model.commitUrl(sha))),
            ),
            gh.GhEvent_Note(:final kind, :final actor, :final text, :final at, :final label) => _NoteLine(
              kind: kind,
              actor: actor,
              text: text,
              at: at,
              label: label,
            ),
          },
        ),
      if (mergeBox != null) ...[const SizedBox(height: 14), mergeBox],
      const SizedBox(height: 14),
      _commentBox(t, opened),
    ];
  }

  Widget _facts(Tokens t, gh.GhOpened opened) {
    final detail = opened.detail;
    Widget fact(String name, Widget value) => Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(name, style: t.caption.copyWith(color: t.t3)),
            ),
          ),
          Expanded(child: value),
        ],
      ),
    );
    Widget people(List<gh.GhUser> users, String none) => users.isEmpty
        ? Text(none, style: t.small)
        : Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              for (final user in users)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GhAvatar(user.avatarUrl, size: 16),
                    const SizedBox(width: 5),
                    Text(user.login, style: t.small.copyWith(color: t.tx)),
                  ],
                ),
            ],
          );
    final canLabel = opened.info.canPush && _model.repoLabels.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (detail.head != null) fact('Reviewers', people(detail.requestedReviewers, 'No reviews asked for')),
        fact('Assignees', people(detail.assignees, 'No one')),
        fact(
          'Labels',
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: detail.labels.isEmpty
                    ? Text('None yet', style: t.small)
                    : Wrap(spacing: 5, runSpacing: 4, children: [for (final label in detail.labels) LabelChip(label)]),
              ),
              if (canLabel)
                Builder(
                  builder: (context) => WIconButton(
                    icon: LucideIcons300.tag,
                    label: 'Change labels',
                    size: 22,
                    iconSize: 12,
                    onTap: _model.busy ? null : () => _pickLabels(context, _model.repoLabels, {for (final has in detail.labels) has.name}, _model.toggleLabel),
                  ),
                ),
            ],
          ),
        ),
        if (detail.milestone case final milestone?) fact('Milestone', Text(milestone, style: t.small.copyWith(color: t.tx))),
      ],
    );
  }

  /// Whether a pull request can merge, and the button that merges it.
  Widget? _mergeBox(Tokens t, gh.GhOpened opened) {
    final detail = opened.detail, info = opened.info;
    final head = detail.head;
    if (head == null) return null;
    final green = toneColor(Tone.open, t), red = toneColor(Tone.closed, t), purple = toneColor(Tone.merged, t), grey = toneColor(Tone.muted, t);
    Widget row(IconData icon, Color color, String title, [String? sub]) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(color: color.withValues(alpha: .16), shape: BoxShape.circle),
            child: AppIcon(icon, size: 13, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.body.copyWith(fontWeight: FontWeight.w500, height: 1.3)),
                if (sub != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(sub, style: t.caption.copyWith(color: t.t2)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    Widget card(List<Widget> children) => Container(
      decoration: BoxDecoration(color: t.f1, borderRadius: rounded(10)),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
    Widget actions(List<Widget> buttons) => Padding(
      padding: const EdgeInsets.fromLTRB(11, 4, 11, 8),
      child: Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 6, children: buttons),
    );

    if (detail.merged) {
      final branchGone = opened.events.any((event) => event is gh.GhEvent_Note && event.kind == 'head_ref_deleted');
      final ownBranch = head.repo?.toLowerCase() == repoName(_model.repo).toLowerCase();
      final deletable = info.canPush && ownBranch && !branchGone && !info.deleteBranchOnMerge;
      return card([
        row(
          LucideIcons300.gitMerge,
          purple,
          'Pull request successfully merged and closed',
          deletable ? 'The branch can be safely deleted.' : "You're all set.",
        ),
        if (deletable) actions([WButton(label: 'Delete branch', onTap: _model.busy ? null : _model.deleteBranch)]),
      ]);
    }
    if (detail.state != 'open') {
      return card([row(LucideIcons300.gitPullRequestClosed, red, 'Closed with unmerged commits', 'This pull request is closed.')]);
    }

    final rows = <Widget>[];
    final checks = opened.checks;
    if (checks.isNotEmpty) {
      final failing = checks.where((check) => check.result == 'failure').length;
      final pending = checks.where((check) => check.result == 'pending').length;
      final passed = checks.where((check) => check.result == 'success').length;
      rows.add(
        failing > 0
            ? row(LucideIcons300.x, red, 'Some checks were not successful', '$failing failing, $passed successful, $pending in progress')
            : pending > 0
            ? row(LucideIcons300.clock, t.warn, "Some checks haven't completed yet", '$pending in progress, $passed successful')
            : row(LucideIcons300.check, green, 'All checks have passed', plural(passed, 'successful check')),
      );
    }
    final state = detail.mergeableState ?? 'unknown';
    rows.add(
      detail.draft
          ? row(LucideIcons300.gitPullRequestDraft, grey, 'This pull request is still a work in progress', 'Draft pull requests cannot be merged.')
          : switch ((detail.mergeable, state)) {
              (false, _) || (_, 'dirty') => row(
                LucideIcons300.triangleAlert,
                red,
                'This branch has conflicts that must be resolved',
                'Resolve them on GitHub or on the command line.',
              ),
              (_, 'blocked') => row(LucideIcons300.ban, red, 'Merging is blocked', "The base branch's rules aren't met yet, like required reviews or checks."),
              (_, 'behind') => row(
                LucideIcons300.gitBranch,
                t.warn,
                'This branch is out of date with the base branch',
                'Merge the latest changes from the base branch into it.',
              ),
              (null, _) => row(LucideIcons300.clock, grey, 'Checking whether this branch can be merged…'),
              _ => row(LucideIcons300.check, green, 'This branch has no conflicts with the base branch'),
            },
    );

    final Widget act;
    if (!info.canPush) {
      act = Padding(
        padding: const EdgeInsets.fromLTRB(11, 4, 11, 9),
        child: Text('Only people with write access can merge this pull request.', style: t.caption.copyWith(color: t.t2)),
      );
    } else if (detail.draft) {
      act = actions([WButton(label: 'Ready for review', onTap: _model.busy ? null : _model.readyForReview)]);
    } else if (_model.confirmingMerge) {
      act = actions([
        WButton(label: 'Cancel', onTap: () => _model.askMerge(false)),
        WButton(
          label: switch (_model.mergeMethod) {
            gh.GhMerge.merge => 'Confirm merge',
            gh.GhMerge.squash => 'Confirm squash and merge',
            gh.GhMerge.rebase => 'Confirm rebase and merge',
          },
          primary: true,
          onTap: _model.busy ? null : _model.merge,
        ),
      ]);
    } else {
      final methods = _model.methods;
      final clean = detail.mergeable == true && state != 'blocked';
      final current = _model.mergeMethod;
      act = actions([
        if (methods.length > 1)
          Builder(
            builder: (context) => WButton(
              label: 'How to merge',
              trailing: AppIcon(LucideIcons300.chevronDown, size: 12, color: t.t2),
              onTap: () => showPopMenuBelow(
                context,
                width: 220,
                alignRight: true,
                items: [for (final method in methods) MenuEntry(_mergeLabel(method), checked: method == current, onTap: () => _model.setMergeMethod(method))],
              ),
            ),
          ),
        WButton(
          label: current == gh.GhMerge.merge ? 'Merge pull request' : _mergeLabel(current),
          icon: LucideIcons300.gitMerge,
          primary: clean,
          // Only once GitHub says it can merge.
          onTap: _model.busy || methods.isEmpty || detail.mergeable != true ? null : () => _model.askMerge(true),
        ),
      ]);
    }
    return card([...rows, act]);
  }

  Widget _commentBox(Tokens t, gh.GhOpened opened) {
    final detail = opened.detail;
    if (detail.locked && !opened.info.canPush) {
      return Row(
        children: [
          AppIcon(LucideIcons300.lock, size: 13, color: t.t3),
          const SizedBox(width: 7),
          Text('This conversation has been locked.', style: t.small),
        ],
      );
    }
    final pull = detail.head != null, open = detail.state == 'open';
    final typed = _hadText;
    final me = core.account.value?.login;
    final mine = me != null && me.toLowerCase() == detail.user.login.toLowerCase();
    final busy = _model.busy;
    final buttons = <Widget>[
      if (pull && open && !mine)
        Builder(
          builder: (context) => WButton(
            label: 'Review',
            trailing: AppIcon(LucideIcons300.chevronDown, size: 12, color: t.t2),
            onTap: busy
                ? null
                : () => showPopMenuBelow(
                    context,
                    width: 220,
                    items: [
                      MenuEntry('Approve', icon: LucideIcons300.check, onTap: () => _send((text) => _model.review(gh.GhReview.approve, text))),
                      MenuEntry(
                        'Request changes',
                        icon: LucideIcons300.fileDiff,
                        onTap: () => _send((text) => _model.review(gh.GhReview.requestChanges, text)),
                      ),
                      MenuEntry(
                        'Comment as a review',
                        icon: LucideIcons300.messageSquare,
                        onTap: () => _send((text) => _model.review(gh.GhReview.comment, text)),
                      ),
                    ],
                  ),
          ),
        ),
      if (_canManage(opened) && !detail.merged)
        if (open && !pull)
          Builder(
            builder: (context) => WButton(
              label: typed ? 'Close with comment' : 'Close issue',
              trailing: AppIcon(LucideIcons300.chevronDown, size: 12, color: t.t2),
              onTap: busy
                  ? null
                  : () => showPopMenuBelow(
                      context,
                      width: 220,
                      items: [
                        MenuEntry(
                          'Close as completed',
                          icon: LucideIcons300.circleCheck,
                          onTap: () => _send((text) => _model.setOpen(false, comment: text)),
                        ),
                        MenuEntry(
                          'Close as not planned',
                          icon: LucideIcons300.circleSlash,
                          onTap: () => _send((text) => _model.setOpen(false, notPlanned: true, comment: text)),
                        ),
                      ],
                    ),
            ),
          )
        else
          WButton(
            label: switch ((open, pull, typed)) {
              (true, _, true) => 'Close with comment',
              (true, _, false) => 'Close pull request',
              (false, true, _) => 'Reopen pull request',
              (false, false, _) => 'Reopen issue',
            },
            onTap: busy ? null : () => _send((text) => _model.setOpen(!open, comment: text)),
          ),
      WButton(label: 'Comment', primary: true, onTap: busy || !typed ? null : () => _send(_model.comment)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CommentField(
          controller: _comment,
          mentions: _mentions,
          hint: 'Add a comment. Markdown works here.',
          onSubmit: busy || !typed ? null : () => _send(_model.comment),
        ),
        const SizedBox(height: 8),
        Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 6, children: buttons),
      ],
    );
  }

  // ---- commits, checks, files

  Widget _commits(Tokens t) {
    final commits = _model.commits;
    if (commits == null) return _model.commitsError != null ? ErrorLine(_model.commitsError!) : const _Loading();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final commit in commits)
          Pressable(
            onTap: () => launchUrl(Uri.parse(_model.commitUrl(commit.sha))),
            radius: 8,
            builder: (context, s) => AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              decoration: BoxDecoration(color: s.hovered ? t.f1 : t.f1.withValues(alpha: 0), borderRadius: rounded(8)),
              child: Row(
                children: [
                  GhAvatar(commit.avatar, size: 20),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          firstLine(commit.message),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.body.copyWith(fontWeight: FontWeight.w500, height: 1.3),
                        ),
                        Text('${commit.author} committed ${when(commit.at)}', style: t.caption.copyWith(color: t.t3)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _short(commit.sha),
                    style: t.code.copyWith(fontSize: 11 * t.uiScale, color: t.t2),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _checks(Tokens t, gh.GhOpened opened) {
    if (opened.checks.isEmpty) return Text('No checks ran on this pull request.', style: t.small);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final check in opened.checks)
          () {
            final (icon, color) = switch (check.result) {
              'success' => (LucideIcons300.check, toneColor(Tone.open, t)),
              'failure' => (LucideIcons300.x, toneColor(Tone.closed, t)),
              'pending' => (LucideIcons300.dot, t.warn),
              _ => (LucideIcons300.circleSlash, toneColor(Tone.muted, t)),
            };
            final url = check.url != null && check.url!.startsWith('https://') ? check.url : null;
            return Pressable(
              onTap: url == null ? null : () => launchUrl(Uri.parse(url)),
              radius: 8,
              builder: (context, s) => AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.smooth,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                decoration: BoxDecoration(color: s.hovered && url != null ? t.f1 : t.f1.withValues(alpha: 0), borderRadius: rounded(8)),
                child: Row(
                  children: [
                    AppIcon(icon, size: 14, color: color),
                    const SizedBox(width: 9),
                    Flexible(
                      child: Text(check.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.3)),
                    ),
                    if (check.detail case final detail? when detail.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.caption.copyWith(color: t.t3),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }(),
      ],
    );
  }

  Widget _files(Tokens t, gh.GhDetail detail) {
    final diff = _model.diff;
    if (diff == null) {
      return Align(
        alignment: Alignment.topLeft,
        child: Padding(padding: const EdgeInsets.all(14), child: _model.diffError != null ? ErrorLine(_model.diffError!) : const _Loading()),
      );
    }
    final split = _model.split;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(13, 6, 8, 6),
          child: Row(
            children: [
              Text('+${detail.additions}', style: t.small.copyWith(color: toneColor(Tone.open, t))),
              const SizedBox(width: 6),
              Text('−${detail.deletions}', style: t.small.copyWith(color: toneColor(Tone.closed, t))),
              const SizedBox(width: 7),
              Text('in ${plural(detail.changedFiles, 'file')}', style: t.small),
              const Spacer(),
              // Says what a click turns it into.
              WButton(label: split ? 'Unified' : 'Split', icon: split ? LucideIcons300.rows2 : LucideIcons300.columns2, height: 24, onTap: _model.toggleSplit),
            ],
          ),
        ),
        if (_model.error case final error?) Padding(padding: const EdgeInsets.fromLTRB(13, 0, 12, 8), child: ErrorLine(error)),
        Expanded(
          child: DiffList(files: diff, folds: _model.folds, split: split, selectable: true),
        ),
      ],
    );
  }
}

String _short(String sha) => sha.length > 7 ? sha.substring(0, 7) : sha;

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Busy(),
        const SizedBox(width: 8),
        Text('Loading…', style: t.small),
      ],
    );
  }
}

/// What someone wrote: the description at the top, or a comment under it.
class _CommentCard extends StatelessWidget {
  const _CommentCard({required this.author, required this.at, required this.body});
  final gh.GhUser author;
  final String at;
  final String? body;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final text = body?.trim() ?? '';
    return Container(
      decoration: BoxDecoration(color: t.f1, borderRadius: rounded(10)),
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              GhAvatar(author.avatarUrl, size: 20),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  author.login,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.body.copyWith(fontWeight: FontWeight.w600, height: 1.2),
                ),
              ),
              const SizedBox(width: 6),
              Text('commented ${when(at)}', style: t.caption.copyWith(color: t.t3, height: 1.2)),
            ],
          ),
          const SizedBox(height: 8),
          if (text.isEmpty) Text('No description provided.', style: t.small.copyWith(fontStyle: FontStyle.italic)) else MarkdownText(text, html: true),
        ],
      ),
    );
  }
}

/// A round mark that starts a line of the conversation.
class _EventIcon extends StatelessWidget {
  const _EventIcon(this.icon, [this.tint]);
  final IconData icon;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final color = tint;
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(color: color?.withValues(alpha: .18) ?? t.f2, shape: BoxShape.circle),
      child: AppIcon(icon, size: 12, color: color ?? t.t2),
    );
  }
}

class _ReviewEntry extends StatelessWidget {
  const _ReviewEntry(this.review);
  final gh.GhEvent_Review review;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (icon, tint, what) = switch (review.state) {
      'APPROVED' => (LucideIcons300.check, toneColor(Tone.open, t), 'approved these changes'),
      'CHANGES_REQUESTED' => (LucideIcons300.fileDiff, toneColor(Tone.closed, t), 'requested changes'),
      'DISMISSED' => (LucideIcons300.x, null, 'had a review dismissed'),
      _ => (LucideIcons300.eye, null, 'reviewed'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _EventIcon(icon, tint),
            const SizedBox(width: 8),
            GhAvatar(review.author.avatarUrl, size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: review.author.login,
                      style: TextStyle(color: t.tx, fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: ' $what ${when(review.at)}'),
                  ],
                ),
                style: t.small,
              ),
            ),
          ],
        ),
        if (review.body.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 30, top: 7),
            child: Container(
              decoration: BoxDecoration(color: t.f1, borderRadius: rounded(10)),
              padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
              child: MarkdownText(review.body, html: true),
            ),
          ),
        for (final comment in review.comments)
          Padding(
            padding: const EdgeInsets.only(left: 30, top: 7),
            child: Container(
              decoration: BoxDecoration(color: t.f1, borderRadius: rounded(10)),
              padding: const EdgeInsets.fromLTRB(11, 8, 11, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    comment.line != null ? '${comment.path}:${comment.line} · ${comment.user.login}' : '${comment.path} · ${comment.user.login}',
                    style: t.code.copyWith(fontSize: 11 * t.uiScale, color: t.t2),
                  ),
                  const SizedBox(height: 6),
                  MarkdownText(comment.body, html: true),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _CommitLine extends StatelessWidget {
  const _CommitLine({required this.sha, required this.message, required this.author, required this.at, required this.onTap});
  final String sha, message, author, at;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Pressable(
      onTap: onTap,
      radius: 7,
      builder: (context, s) => Row(
        children: [
          const _EventIcon(LucideIcons300.gitCommitHorizontal),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              firstLine(message),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.small.copyWith(color: s.hovered ? t.accentText : t.tx),
            ),
          ),
          const SizedBox(width: 8),
          Text('$author · ${when(at)}', style: t.caption.copyWith(color: t.t3)),
          const SizedBox(width: 8),
          Text(
            _short(sha),
            style: t.code.copyWith(fontSize: 11 * t.uiScale, color: t.t2),
          ),
        ],
      ),
    );
  }
}

/// Anything else that happened, told in a line like "added the bug label".
class _NoteLine extends StatelessWidget {
  const _NoteLine({required this.kind, required this.actor, required this.text, required this.at, required this.label});
  final String kind, text, at;
  final gh.GhUser actor;
  final gh.GhLabel? label;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (IconData icon, Color? tint) = switch (kind) {
      'labeled' || 'unlabeled' => (LucideIcons300.tag, null),
      'closed' when text.contains('not planned') => (LucideIcons300.circleSlash, toneColor(Tone.muted, t)),
      'closed' => (LucideIcons300.circleCheck, toneColor(Tone.merged, t)),
      'reopened' => (LucideIcons300.circleDot, toneColor(Tone.open, t)),
      'merged' => (LucideIcons300.gitMerge, toneColor(Tone.merged, t)),
      'assigned' || 'unassigned' => (LucideIcons300.user, null),
      'renamed' => (LucideIcons300.pencil, null),
      'review_requested' || 'review_request_removed' || 'ready_for_review' => (LucideIcons300.eye, null),
      'convert_to_draft' => (LucideIcons300.gitPullRequestDraft, null),
      'milestoned' || 'demilestoned' => (LucideIcons300.milestone, null),
      'locked' || 'unlocked' => (LucideIcons300.lock, null),
      'cross-referenced' || 'referenced' => (LucideIcons300.link, null),
      'head_ref_deleted' || 'head_ref_restored' || 'head_ref_force_pushed' => (LucideIcons300.gitBranch, null),
      _ => (LucideIcons300.circle, null),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _EventIcon(icon, tint),
        const SizedBox(width: 8),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Wrap(
              spacing: 5,
              runSpacing: 3,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  actor.login,
                  style: t.small.copyWith(color: t.tx, fontWeight: FontWeight.w600),
                ),
                Text(text, style: t.small),
                if (label case final label?) ...[LabelChip(label), Text('label', style: t.small)],
                Text(when(at), style: t.small.copyWith(color: t.t3)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Opens the repository's labels under the button of [context], to put one
/// on or take it off. The list scrolls when there are many.
Future<void> _pickLabels(BuildContext context, List<gh.GhLabel> labels, Set<String> on, ValueChanged<String> toggle) {
  final anchor = popupAnchorOf(context);
  return Navigator.of(context, rootNavigator: true).push(_LabelRoute(anchor: anchor, labels: labels, on: on, toggle: toggle));
}

class _LabelRoute extends PopupRoute<void> {
  _LabelRoute({required this.anchor, required this.labels, required this.on, required this.toggle});
  final Rect anchor;
  final List<gh.GhLabel> labels;
  final Set<String> on;
  final ValueChanged<String> toggle;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Labels';
  @override
  Duration get transitionDuration => Motion.of(180);
  @override
  Duration get reverseTransitionDuration => Motion.of(110);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final curved = CurvedAnimation(parent: animation, curve: Motion.smooth, reverseCurve: Motion.exit);
    return CustomSingleChildLayout(
      delegate: _UnderRight(anchor),
      child: FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween(begin: Motion.reduce ? 1.0 : .95, end: 1.0).animate(curved),
          alignment: Alignment.topRight,
          child: SizedBox(
            width: 240,
            child: PopPanel(
              radius: 10,
              child: Material(
                type: MaterialType.transparency,
                // As tall as the old app's picker at most; the rest scrolls.
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(5),
                    children: [
                      for (final label in labels)
                        _LabelRow(
                          label: label,
                          checked: on.contains(label.name),
                          onTap: () {
                            Navigator.of(context).pop();
                            toggle(label.name);
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Puts the picker under the button, lined up with its right edge, or over
/// it when the window ends below.
class _UnderRight extends SingleChildLayoutDelegate {
  _UnderRight(this.anchor);
  final Rect anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var x = anchor.right - childSize.width;
    var y = anchor.bottom + 5;
    if (y + childSize.height > size.height - 8) y = anchor.top - childSize.height - 5;
    x = x.clamp(8.0, (size.width - childSize.width - 8).clamp(8.0, double.infinity));
    y = y.clamp(8.0, (size.height - childSize.height - 8).clamp(8.0, double.infinity));
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_UnderRight oldDelegate) => oldDelegate.anchor != anchor;
}

/// One label in the picker: its color, its name, and a check when it is on.
class _LabelRow extends StatelessWidget {
  const _LabelRow({required this.label, required this.checked, required this.onTap});
  final gh.GhLabel label;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final hex = int.tryParse(label.color.replaceFirst('#', ''), radix: 16) ?? 0xEDEDED;
    return Pressable(
      onTap: onTap,
      radius: 6,
      builder: (context, s) => Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(color: s.hovered ? t.accent : Colors.transparent, borderRadius: rounded(6)),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: Color(0xFF000000 | hex), shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13 * t.uiScale, height: 1.2, color: s.hovered ? t.onAccent : t.tx),
              ),
            ),
            if (checked) AppIcon(Icons.check_rounded, size: 14, tint: false, color: s.hovered ? t.onAccent : t.accentText),
          ],
        ),
      ),
    );
  }
}
