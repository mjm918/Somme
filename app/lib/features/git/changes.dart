import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../core/work_tab.dart';
import '../../src/rust/api/git.dart' as git;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import 'diff_list.dart';

final _slash = RegExp(r'[/\\]');

String _nameOf(String path) => path.substring(path.lastIndexOf(_slash) + 1);

String plural(int n, String word) => n == 1 ? '1 $word' : '$n ${word}s';

/// A tab that shows a repo's changes, file by file: the ones not committed
/// yet, or what one commit changed.
class ChangesTab extends WorkTab {
  ChangesTab(this.dir, {this.commit}) {
    reload();
  }

  /// The folder it was opened from.
  final String dir;

  /// The commit whose changes show, instead of the ones not committed yet.
  final String? commit;

  git.Changes? changes;
  String? error;

  /// Reading again, maybe while the old changes still show.
  bool reading = false;

  /// Goes up each time the changes are read anew.
  int version = 0;

  /// Which files are folded.
  final folds = DiffFolds();
  bool _gone = false;

  /// The repo's top folder, once it is known.
  String get root => changes?.root ?? dir;

  /// True when `folder` is in the repo this tab shows.
  bool shows(String folder) {
    // The folder it was opened from may be spelled another way than git
    // spells the repo's top, when a link is on the way to it.
    if (folder == dir) return true;
    final top = changes?.root;
    if (top == null) return false;
    return folder == top || (folder.startsWith(top) && _slash.matchAsPrefix(folder, top.length) != null);
  }

  @override
  String get autoTitle {
    final name = _nameOf(root);
    final sha = commit;
    return sha != null ? '${sha.substring(0, math.min(7, sha.length))} · $name' : 'Changes · $name';
  }

  void fold(git.FileDiff file, bool folded) => folds.fold(file, folded);

  /// Reads the changes again.
  Future<void> reload() async {
    if (reading || _gone) return;
    reading = true;
    notifyListeners();
    git.Changes? found;
    String? why;
    try {
      found = await git.gitChanges(dir: dir, commit: commit);
    } on Object catch (e) {
      why = sayError(e);
    }
    if (_gone) return;
    changes = found;
    error = why;
    reading = false;
    version++;
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    folds.dispose();
    super.dispose();
  }
}

/// Shows a repo's changes: the files on the left, every diff in one long
/// list on the right.
class ChangesView extends StatefulWidget {
  const ChangesView({super.key, required this.tab});
  final ChangesTab tab;

  @override
  State<ChangesView> createState() => _ChangesViewState();
}

class _ChangesViewState extends State<ChangesView> {
  ChangesTab get _tab => widget.tab;
  final _files = ScrollController();
  final _diffs = GlobalKey<DiffListState>();
  int? _selected;

  @override
  void initState() {
    super.initState();
    _tab.addListener(_changed);
  }

  @override
  void didUpdateWidget(ChangesView old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab) {
      old.tab.removeListener(_changed);
      widget.tab.addListener(_changed);
      _selected = null;
    }
  }

  @override
  void dispose() {
    _tab.removeListener(_changed);
    _files.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (_selected != null && _selected! >= _list.length) _selected = null;
    });
  }

  List<git.FileDiff> get _list => _tab.changes?.files ?? const [];

  /// Unfolds a file and scrolls its diff to the top.
  void _show(int f) {
    setState(() => _selected = f);
    _diffs.currentState?.show(f);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final changes = _tab.changes;
    final String? message = switch (changes) {
      null when _tab.error != null => _tab.error,
      null => 'Reading changes…',
      _ when changes.files.isEmpty => _tab.commit != null ? 'This commit changed no files.' : 'No changes. Everything matches the last commit.',
      _ => null,
    };
    return GlassPanel(
      radius: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(t),
          Container(height: 1, color: t.line),
          Expanded(
            child: message != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        message,
                        textAlign: TextAlign.center,
                        style: t.small.copyWith(color: _tab.error != null && changes == null ? t.bad : t.t2),
                      ),
                    ),
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: 280, child: _fileList(t)),
                      Container(width: 1, color: t.line),
                      Expanded(
                        child: DiffList(key: _diffs, files: changes!.files, folds: _tab.folds, version: _tab.version),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _header(Tokens t) {
    final files = _list;
    final added = files.fold<int>(0, (n, file) => n + file.added), removed = files.fold<int>(0, (n, file) => n + file.removed);
    final branch = _tab.changes?.branch ?? '';
    return SizedBox(
      height: 40,
      child: Padding(
        padding: const EdgeInsets.only(left: 13, right: 7),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  AppIcon(_tab.commit != null ? LucideIcons300.gitCommitHorizontal : LucideIcons300.fileDiff, size: 15, color: t.accentText),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      _tab.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.body.copyWith(fontWeight: FontWeight.w600, height: 1.2),
                    ),
                  ),
                  if (branch.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Container(
                      height: 20,
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      decoration: BoxDecoration(color: t.f1, borderRadius: rounded(6)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(LucideIcons300.gitBranch, size: 11, color: t.t3),
                          const SizedBox(width: 5),
                          Text(branch, style: t.caption.copyWith(color: t.t2, height: 1.2)),
                        ],
                      ),
                    ),
                  ],
                  if (files.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    Text(plural(files.length, 'file'), style: t.small.copyWith(height: 1.2)),
                    const SizedBox(width: 8),
                    Text('+$added', style: t.small.copyWith(color: t.ok, height: 1.2)),
                    const SizedBox(width: 6),
                    Text('−$removed', style: t.small.copyWith(color: t.bad, height: 1.2)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            WButton(label: _tab.reading ? 'Reading…' : 'Refresh', icon: LucideIcons300.refreshCw, onTap: _tab.reading ? null : _tab.reload),
          ],
        ),
      ),
    );
  }

  Widget _fileList(Tokens t) {
    final files = _list;
    return ListView.builder(
      controller: _files,
      padding: const EdgeInsets.all(5),
      itemExtent: 40,
      itemCount: files.length,
      itemBuilder: (context, f) {
        final file = files[f];
        final (dir, name) = splitPath(file.path);
        final (letter, color) = statusMark(file.status, t);
        final on = _selected == f;
        return Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Pressable(
            onTap: () => _show(f),
            radius: 7,
            selected: on,
            builder: (context, s) => AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(color: on ? t.f3 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(7)),
              child: Row(
                children: [
                  SizedBox(
                    width: 14,
                    child: Text(
                      letter,
                      style: t.caption.copyWith(color: color, fontWeight: FontWeight.w700, height: 1.2),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2),
                        ),
                        if (dir.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Text(
                              dir,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.caption.copyWith(color: t.t3, height: 1.2),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (file.added > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text('+${file.added}', style: t.caption.copyWith(color: t.ok, height: 1.2)),
                    ),
                  if (file.removed > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 5),
                      child: Text('−${file.removed}', style: t.caption.copyWith(color: t.bad, height: 1.2)),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
