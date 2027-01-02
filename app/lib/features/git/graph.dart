import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../src/rust/api/git.dart' as git;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import 'changes.dart' show plural;

const double _rowH = 26;
const double _lane = 14;

/// The graph is cut off past this many columns.
const _maxLanes = 16;

/// Branch colors, as in most commit graphs.
const _colors = [
  Color(0xFF4493F8),
  Color(0xFFE3A008),
  Color(0xFFDB61A2),
  Color(0xFF3FB950),
  Color(0xFFA371F7),
  Color(0xFF2AB0A6),
  Color(0xFFF0883E),
  Color(0xFF8B949E),
];

Color _color(int at) => _colors[at % _colors.length];

final _slash = RegExp(r'[/\\]');

/// How long ago a time was, in words.
String ago(int seconds) {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final diff = math.max(0, now - seconds);
  if (diff < 60) return 'just now';
  if (diff < 3600) return '${diff ~/ 60} min ago';
  if (diff < 86400) return '${diff ~/ 3600} h ago';
  if (diff < 172800) return '1 day ago';
  return '${diff ~/ 86400} days ago';
}

/// The commits of the repo a shell is in, for the graph beside its terminal.
class GraphModel extends ChangeNotifier {
  GraphModel(this._dir) {
    reload();
  }

  /// The shell's folder.
  String _dir;
  git.Graph? graph;
  String? error;
  bool reading = false;

  /// How many commits to read.
  int _count = git.gitGraphPage();

  /// The commit picked, and what it says and changed once that is read.
  String? picked;
  git.CommitDetails? details;
  String? detailsError;
  bool _gone = false;
  int _asked = 0;

  /// The repo's top folder, once it is known.
  String get root => graph?.root ?? _dir;

  /// Reads the graph again after the shell ran a command in `dir`, which
  /// may have made commits or moved to another repo.
  void follow(String dir) {
    _dir = dir;
    reload();
  }

  Future<void> reload() async {
    if (_gone) return;
    final asked = ++_asked;
    reading = true;
    notifyListeners();
    git.Graph? found;
    String? why;
    try {
      found = await git.gitGraph(dir: _dir, count: _count);
    } on Object catch (e) {
      why = sayError(e);
    }
    // A newer read is on its way.
    if (_gone || asked != _asked) return;
    reading = false;
    // Another repo starts with its newest commits only.
    if (found?.root != graph?.root) _count = git.gitGraphPage();
    graph = found;
    error = why;
    // The picked commit stays picked when it is still there.
    if (picked != null && !(found?.commits.any((commit) => commit.sha == picked) ?? false)) {
      picked = null;
      details = null;
      detailsError = null;
    }
    notifyListeners();
  }

  void older() {
    _count += git.gitGraphPage();
    reload();
  }

  /// Picks a commit, or lets go of the one picked.
  Future<void> pick(String sha) async {
    if (picked == sha) {
      picked = null;
      details = null;
      detailsError = null;
      notifyListeners();
      return;
    }
    picked = sha;
    details = null;
    detailsError = null;
    notifyListeners();
    git.CommitDetails? found;
    String? why;
    try {
      found = await git.gitCommitDetails(root: root, sha: sha);
    } on Object catch (e) {
      why = sayError(e);
    }
    if (_gone || picked != sha) return;
    details = found;
    detailsError = why;
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

/// The commit graph beside the terminals: every branch's commits with the
/// lines between them, and what the picked commit changed.
class GraphPanel extends StatelessWidget {
  const GraphPanel({super.key, required this.model, required this.onClose, required this.onOpen});
  final GraphModel model;
  final VoidCallback onClose;

  /// Shows what a commit changed, in the repo at a folder.
  final void Function(String root, String sha) onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return GlassPanel(
      radius: 12,
      child: ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          final graph = model.graph;
          final Widget body;
          if (graph == null) {
            body = _Note(model.error ?? 'Reading commits…', bad: model.error != null);
          } else if (graph.commits.isEmpty) {
            body = const _Note('No commits yet.');
          } else {
            body = _list(t, graph);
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
                      AppIcon(LucideIcons300.gitGraph, size: 15, color: t.accentText),
                      const SizedBox(width: 9),
                      Text('Graph', style: t.body.copyWith(fontWeight: FontWeight.w600, height: 1.2)),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          model.root.substring(model.root.lastIndexOf(_slash) + 1),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.small.copyWith(height: 1.2),
                        ),
                      ),
                      _Spin(
                        on: model.reading,
                        child: WIconButton(
                          icon: LucideIcons300.refreshCw,
                          label: 'Refresh',
                          size: 26,
                          iconSize: 13,
                          onTap: model.reading ? null : model.reload,
                        ),
                      ),
                      WIconButton(icon: LucideIcons300.x, label: 'Close graph', size: 26, iconSize: 14, onTap: onClose),
                    ],
                  ),
                ),
              ),
              Container(height: 1, color: t.line),
              Expanded(child: body),
              AnimatedSize(duration: Motion.medium, curve: Motion.smooth, alignment: Alignment.topCenter, child: _picked(t, graph)),
            ],
          );
        },
      ),
    );
  }

  Widget _list(Tokens t, git.Graph graph) {
    final lanes = graph.lanes.clamp(1, _maxLanes);
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemExtent: _rowH,
      itemCount: graph.commits.length + (graph.more ? 1 : 0),
      itemBuilder: (context, i) {
        if (i >= graph.commits.length) {
          return Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: WButton(label: 'Show older commits', height: 22, onTap: model.older),
            ),
          );
        }
        final commit = graph.commits[i];
        final on = model.picked == commit.sha;
        final lane = _color(commit.color);
        return Pressable(
          onTap: () => model.pick(commit.sha),
          radius: 0,
          selected: on,
          builder: (context, s) => AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            color: on ? t.f3 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)),
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              children: [
                SizedBox(
                  width: _lane * lanes + 4,
                  height: _rowH,
                  child: CustomPaint(painter: _LanePainter(commit, t.theme.surface)),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        flex: 5,
                        child: Text(
                          commit.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          // A merge says little by itself, so it steps back.
                          style: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2, color: commit.merge ? t.t2 : t.tx),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        flex: 2,
                        child: Text(
                          commit.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.caption.copyWith(color: t.t3, height: 1.2),
                        ),
                      ),
                    ],
                  ),
                ),
                for (final found in commit.refs.take(3)) _RefMark(found, lane),
                if (commit.refs.length > 3)
                  Padding(
                    padding: const EdgeInsets.only(left: 5),
                    child: Text('+${commit.refs.length - 3}', style: t.caption.copyWith(color: t.t3, height: 1.2)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// What the picked commit says and changed, under the graph.
  Widget _picked(Tokens t, git.Graph? graph) {
    final sha = model.picked;
    final commit = sha == null ? null : graph?.commits.where((commit) => commit.sha == sha).firstOrNull;
    if (commit == null) return const SizedBox(width: double.infinity);
    final details = model.details;
    final author = details != null && details.email.isNotEmpty ? '${commit.author} <${details.email}>' : commit.author;
    final Widget body;
    if (model.detailsError != null) {
      body = Text(model.detailsError!, style: t.small.copyWith(color: t.bad));
    } else if (details == null) {
      body = Text('Reading…', style: t.small);
    } else {
      final cut = details.message.indexOf('\n');
      final rest = cut < 0 ? '' : details.message.substring(cut + 1).trim();
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rest.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SelectableText(rest, style: t.small.copyWith(color: t.t2)),
            ),
          Text('${plural(details.files.length, 'file')} changed', style: t.caption.copyWith(color: t.t3)),
          const SizedBox(height: 4),
          for (final file in details.files)
            Pressable(
              onTap: () => onOpen(model.root, commit.sha),
              radius: 5,
              builder: (context, s) => AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.smooth,
                height: 21,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(color: s.hovered ? t.f2 : t.f2.withValues(alpha: 0), borderRadius: rounded(5)),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        file.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.code.copyWith(fontSize: 11.5 * t.uiScale, height: 1.2),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (file.added != null && file.removed != null) ...[
                      Text('+${file.added}', style: t.caption.copyWith(color: t.ok, height: 1.2)),
                      const SizedBox(width: 5),
                      Text('−${file.removed}', style: t.caption.copyWith(color: t.bad, height: 1.2)),
                    ] else
                      Text('binary', style: t.caption.copyWith(color: t.t3, height: 1.2)),
                  ],
                ),
              ),
            ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 1, color: t.line),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(13, 11, 11, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(commit.subject, style: t.body.copyWith(fontWeight: FontWeight.w600, height: 1.3)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    WButton(label: 'Open changes', icon: LucideIcons300.fileDiff, onTap: () => onOpen(model.root, commit.sha)),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.caption.copyWith(color: t.t2),
                      ),
                    ),
                    Text('  ·  ${ago(commit.time)}  ·  ', style: t.caption.copyWith(color: t.t3)),
                    Text(
                      commit.sha.substring(0, 7),
                      style: t.code.copyWith(fontSize: 11 * t.uiScale, color: t.t2),
                    ),
                  ],
                ),
                const SizedBox(height: 9),
                body,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.bad = false});
  final String text;
  final bool bad;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Text(text, style: t.small.copyWith(color: bad ? t.bad : t.t2)),
      ),
    );
  }
}

/// Turns its child round and round while something is being read.
class _Spin extends StatefulWidget {
  const _Spin({required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  State<_Spin> createState() => _SpinState();
}

class _SpinState extends State<_Spin> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    if (widget.on) _turn.repeat();
  }

  @override
  void didUpdateWidget(_Spin old) {
    super.didUpdateWidget(old);
    if (widget.on == old.on) return;
    if (widget.on) {
      _turn.repeat();
    } else {
      // It ends its turn, so it does not jump back.
      _turn.forward().whenComplete(() {
        if (mounted && !widget.on) _turn.value = 0;
      });
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(turns: _turn, child: widget.child);
}

/// A branch or tag name beside its commit.
class _RefMark extends StatelessWidget {
  const _RefMark(this.found, this.lane);
  final git.GitRef found;
  final Color lane;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (icon, tint) = switch (found.kind) {
      git.RefKind.head => (LucideIcons300.circleDot, lane),
      git.RefKind.branch => (LucideIcons300.gitBranch, lane),
      git.RefKind.remote => (LucideIcons300.cloud, t.t3),
      git.RefKind.tag => (LucideIcons300.tag, t.warn),
    };
    final head = found.kind == git.RefKind.head;
    return Padding(
      padding: const EdgeInsets.only(left: 5),
      child: Container(
        height: 18,
        constraints: const BoxConstraints(maxWidth: 150),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: tint.withValues(alpha: head ? .9 : .16),
          borderRadius: rounded(5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 10, color: head ? Colors.white : tint),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                found.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.caption.copyWith(fontSize: 10.5 * t.uiScale, height: 1.2, color: head ? Colors.white : t.tx),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Draws one row of the graph: the lines that pass, come in and go out,
/// and the commit's dot.
class _LanePainter extends CustomPainter {
  _LanePainter(this.commit, this.ground);
  final git.GraphCommit commit;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    double x(int column) => 2 + _lane * math.min(column, _maxLanes - 1) + _lane / 2;
    final mid = size.height / 2;
    void line(Offset from, Offset to, Color tint) {
      final path = Path()..moveTo(from.dx, from.dy);
      if (from.dx == to.dx) {
        path.lineTo(to.dx, to.dy);
      } else {
        // Curved where it changes column.
        final middle = from.dy + (to.dy - from.dy) / 2;
        path.cubicTo(from.dx, middle, to.dx, middle, to.dx, to.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..color = tint,
      );
    }

    final own = x(commit.column);
    for (final lane in commit.through) {
      line(Offset(x(lane.column), 0), Offset(x(lane.column), size.height), _color(lane.color));
    }
    for (final lane in commit.into) {
      line(Offset(x(lane.column), 0), Offset(own, mid), _color(lane.color));
    }
    for (final lane in commit.out) {
      line(Offset(own, mid), Offset(x(lane.column), size.height), _color(lane.color));
    }
    final tint = _color(commit.color);
    final radius = commit.merge ? 3.5 : 4.5;
    if (commit.head) {
      // The commit the work folder is at: a ring, as in other graphs.
      canvas.drawCircle(Offset(own, mid), radius, Paint()..color = ground);
      canvas.drawCircle(
        Offset(own, mid),
        radius - 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = tint,
      );
    } else {
      canvas.drawCircle(Offset(own, mid), radius, Paint()..color = tint);
    }
  }

  @override
  bool shouldRepaint(_LanePainter old) => old.commit != commit || old.ground != ground;
}
