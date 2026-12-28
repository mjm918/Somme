import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/work_tab.dart';
import '../../src/rust/api/terminal.dart' as rs;
import '../../src/rust/api/github.dart' as gh;
import '../editor/editor_model.dart';
import '../git/graph.dart';
import '../github/github_model.dart';
import 'term_controller.dart';

/// How a tab's room is cut up: one terminal, or several side by side or
/// stacked, each of which may be cut up again.
sealed class PaneNode {
  const PaneNode();
}

class PaneLeaf extends PaneNode {
  const PaneLeaf(this.term);
  final TermController term;
}

class PaneSplit extends PaneNode {
  PaneSplit(this.axis, this.children, this.parts);

  /// Horizontal puts the children side by side, vertical stacks them.
  final Axis axis;
  final List<PaneNode> children;

  /// Each child's share of the room. They add up to 1.
  final List<double> parts;
}

/// How the editor beside a tab's terminals shows.
enum EditorShow { beside, maximized, minimized }

/// One tab: a tree of terminals. One of them has the keyboard. With
/// broadcast on, what is typed in it goes to all of them.
class TermTab extends WorkTab {
  TermTab(TermController first) : this.of(PaneLeaf(first));

  /// A tab with its panes in place, as one that comes back.
  TermTab.of(this.root) : _pane = _panesOf(root).first {
    panes.forEach(_hold);
    addListener(_followGraph);
    addListener(_followRepo);
    _followRepo();
  }

  PaneNode root;
  TermController _pane;

  void _hold(TermController pane) {
    pane.addListener(notifyListeners);
    pane.mirrors = () => mirrors(pane);
  }

  /// Sets which pane has the keyboard, and which are large or put away.
  void arrange({TermController? pane, TermController? maximized, List<TermController> minimized = const []}) {
    this.minimized
      ..clear()
      ..addAll(minimized.where(panes.contains));
    this.maximized = maximized;
    // One must show.
    if (shown.isEmpty) this.minimized.clear();
    _pane = pane != null && shown.contains(pane) ? pane : shown.first;
    shape.value++;
    notifyListeners();
  }

  /// Puts the panes in the places `whole` has, which has more of them.
  /// False when panes came or went since, and the new ones are beside the
  /// others instead.
  bool grow(PaneNode whole) {
    final now = panes, all = _panesOf(whole);
    final fresh = [
      for (final pane in all)
        if (!now.contains(pane)) pane,
    ];
    if (all.length == now.length + fresh.length) {
      root = whole;
      fresh.forEach(_hold);
      shape.value++;
      notifyListeners();
      return true;
    }
    final had = _pane;
    for (final pane in fresh) {
      split(pane, Axis.horizontal);
    }
    focus(had);
    return false;
  }

  /// Bumped when panes come, go, move or change size, so the layout is
  /// built again. Output from a terminal does not bump it.
  final shape = ValueNotifier<int>(0);

  bool _broadcast = false;

  /// The files of the shell's folder show on the left.
  bool _tree = false;
  bool get tree => _tree;

  /// How wide the files are. Kept while they are hidden.
  double treeWidth = 260;

  void toggleTree() {
    _tree = !_tree;
    _changed();
  }

  /// The files open beside the terminals. Null when there are none.
  EditorGroup? _editor;
  EditorGroup? get editor => _editor;
  EditorShow _editorShow = EditorShow.beside;
  EditorShow get editorShow => _editorShow;

  /// The editor's share of the room it has with the terminals.
  double editorPart = .5;

  /// The editor has the keyboard, not a terminal.
  bool editorHasKeys = false;

  /// The editor beside the terminals, made if there is none yet.
  EditorGroup openEditor() {
    final have = _editor;
    if (have != null) return have;
    final made = EditorGroup();
    made.addListener(_editorChanged);
    _editor = made;
    _editorShow = EditorShow.beside;
    return made;
  }

  void _editorChanged() {
    // The last file was closed: the editor goes, the terminal takes over.
    if (_editor?.isEmpty ?? false) return closeEditor();
    notifyListeners();
  }

  /// Takes the editor away, with whatever is still open in it.
  void closeEditor() {
    final gone = _editor;
    if (gone == null) return;
    _editor = null;
    _editorShow = EditorShow.beside;
    editorHasKeys = false;
    gone.removeListener(_editorChanged);
    // Its widgets are still on screen for this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => gone.dispose());
    _changed();
  }

  /// Shows the editor beside the terminals, filling the tab, or put away.
  void showEditor(EditorShow show) {
    if (_editor == null) return;
    if (_editorShow != show) {
      _editorShow = show;
      shape.value++;
      notifyListeners();
    }
    // Put away, it gives the keyboard back to the terminal.
    if (show == EditorShow.minimized) {
      editorHasKeys = false;
      _pane.focusAsk.value++;
    }
  }

  void sizeEditor(double part) {
    final next = part.clamp(.15, .85);
    if (next == editorPart) return;
    editorPart = next;
    shape.value++;
  }

  // ---- the commit graph

  /// The commit graph of the shell's repo, on the right. Null when closed.
  GraphModel? _graph;
  GraphModel? get graph => _graph;
  double graphWidth = 520;
  (int, rs.BlockPhase)? _graphBlock;

  /// The folder of the terminal with the keyboard, when it is in a git repo
  /// on this computer.
  String? get gitDir {
    final frame = _pane.frame;
    if (!_pane.local || _pane.replay || frame?.git == null) return null;
    final dir = frame?.cwd;
    return dir == null || dir.isEmpty ? null : dir;
  }

  /// Opens the commit graph of the shell's repo beside the terminals, or
  /// closes it.
  void toggleGraph() {
    final open = _graph;
    if (open != null) {
      _graph = null;
      // Its widgets are still on screen for this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => open.dispose());
      _changed();
      return;
    }
    final dir = gitDir;
    if (dir == null) return;
    // One panel has the right side at a time.
    _dropGitHub();
    _graph = GraphModel(dir);
    shape.value++;
    notifyListeners();
  }

  // ---- GitHub

  /// The GitHub repository the terminal with the keyboard is in: the one
  /// its folder's git remote points at. It may run on a server.
  gh.GhRepo? repo;
  (int, String)? _repoAt;
  bool _gone = false;

  /// Pull requests or issues of the shell's repository, on the right in
  /// place of the commit graph. Null when closed.
  GitHubPanelModel? _github;
  GitHubPanelModel? get github => _github;

  /// Looks for the repository again when the shell moved to another folder.
  void _followRepo() {
    final dir = _pane.frame?.cwd;
    final at = dir == null || dir.isEmpty || _pane.replay ? null : (_pane.id, dir);
    if (at == _repoAt) return;
    _repoAt = at;
    if (at == null) {
      if (repo == null) return;
      repo = null;
      // This runs while the tab tells its listeners, so they hear of it after.
      scheduleMicrotask(() {
        if (!_gone) notifyListeners();
      });
      return;
    }
    gh.githubRepo(term: at.$1, dir: at.$2).then((found) {
      if (_gone || _repoAt != at || found == repo) return;
      repo = found;
      notifyListeners();
    });
  }

  /// Opens the pull requests or issues of the shell's repository beside the
  /// terminals. Asking again for what is already open closes it.
  void toggleGitHub(gh.GhKind kind) {
    final from = repo;
    if (from == null) return;
    final open = _github;
    if (open != null && open.kind == kind && open.repo == from) return closeGitHub();
    if (open != null) return open.show(from, kind);
    if (_graph != null) toggleGraph();
    _github = GitHubPanelModel(from, kind);
    shape.value++;
    notifyListeners();
  }

  void closeGitHub() {
    if (_github == null) return;
    _dropGitHub();
    _changed();
  }

  void _dropGitHub() {
    final open = _github;
    if (open == null) return;
    _github = null;
    // Its widgets are still on screen for this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => open.dispose());
  }

  void sizeGraph(double width) {
    final next = width.clamp(340.0, 1600.0);
    if (next == graphWidth) return;
    graphWidth = next;
    shape.value++;
  }

  /// A command ended in the terminal with the keyboard: it may have made
  /// commits, or gone to another repo.
  void _followGraph() {
    final graph = _graph;
    if (graph == null) return;
    final last = _pane.blocks.lastOrNull;
    final mark = last == null ? null : (last.id, last.phase);
    if (mark == _graphBlock) return;
    _graphBlock = mark;
    final dir = gitDir;
    if (last?.phase == rs.BlockPhase.done && dir != null) graph.follow(dir);
  }

  void sizeTree(double width) {
    final next = width.clamp(160.0, 640.0);
    if (next == treeWidth) return;
    treeWidth = next;
    shape.value++;
  }

  /// Panes put away in the bar at the bottom. They keep running.
  final List<TermController> minimized = [];

  /// The pane filling the whole tab, with the others kept behind it.
  TermController? maximized;

  /// The terminal that has the keyboard.
  TermController get pane => _pane;
  bool get broadcast => _broadcast;

  /// The folder or the program, as the terminal with the keyboard says.
  @override
  String get autoTitle => _pane.title;

  /// The user's other computers list the tab by its name.
  @override
  void rename(String text) {
    super.rename(text);
    for (final pane in panes) {
      rs.termSetName(id: pane.id, name: name);
    }
  }

  /// Every terminal, in reading order.
  List<TermController> get panes => _panesOf(root);

  static List<TermController> _panesOf(PaneNode root) {
    final out = <TermController>[];
    void walk(PaneNode node) {
      switch (node) {
        case PaneLeaf(:final term):
          out.add(term);
        case PaneSplit(:final children):
          children.forEach(walk);
      }
    }

    walk(root);
    return out;
  }

  /// The terminals on screen: not minimized, or only the maximized one.
  List<TermController> get shown {
    final big = maximized;
    if (big != null) return [big];
    return panes.where((p) => !minimized.contains(p)).toList();
  }

  bool get isSplit => root is PaneSplit;

  /// The other terminals, when typing goes to all of them. One with
  /// administrator rights is left out both ways: what is typed elsewhere
  /// must not run as root, and what is typed in it may be the password.
  List<int> mirrors(TermController from) => _broadcast && !from.admin
      ? [
          for (final p in panes)
            if (p != from && !p.admin) p.id,
        ]
      : const [];

  void _changed() {
    shape.value++;
    notifyListeners();
    // Moving a pane to a new place can leave the keyboard with no one. Not
    // when the editor has it: it keeps it.
    if (!editorHasKeys) _pane.focusAsk.value++;
  }

  /// Gives the keyboard to a terminal.
  void focus(TermController term) {
    if (_pane == term) return;
    _pane = term;
    _changed();
  }

  /// Steps to the terminal after or before the one with the keyboard.
  void step(int by) {
    final list = shown;
    final at = list.indexOf(_pane);
    if (at < 0 || list.length < 2) return;
    focus(list[(at + by) % list.length]);
  }

  void toggleBroadcast() {
    _broadcast = !_broadcast;
    _changed();
  }

  /// Puts `made` next to the terminal with the keyboard, and gives it the
  /// keyboard. `before` puts it on the left or on top.
  void split(TermController made, Axis axis, {bool before = false}) {
    _hold(made);
    if (name != null) rs.termSetName(id: made.id, name: name);
    root = _split(root, _pane, made, axis, before);
    // The new pane goes beside the old one, so both must show.
    maximized = null;
    minimized.remove(_pane);
    _pane = made;
    _changed();
  }

  static PaneNode _split(PaneNode node, TermController target, TermController made, Axis axis, bool before) {
    switch (node) {
      case PaneLeaf(:final term):
        if (term != target) return node;
        final (old, fresh) = (PaneLeaf(term), PaneLeaf(made));
        return PaneSplit(axis, before ? [fresh, old] : [old, fresh], [.5, .5]);
      case PaneSplit():
        final at = node.children.indexWhere((c) => c is PaneLeaf && c.term == target);
        if (at >= 0 && node.axis == axis) {
          // One more in the same row: it shares the target's room.
          final half = node.parts[at] / 2;
          node.parts[at] = half;
          node.children.insert(before ? at : at + 1, PaneLeaf(made));
          node.parts.insert(before ? at : at + 1, half);
          return node;
        }
        for (var i = 0; i < node.children.length; i++) {
          node.children[i] = _split(node.children[i], target, made, axis, before);
        }
        return node;
    }
  }

  /// Takes a terminal out. False when it was the last one: the tab is empty.
  bool remove(TermController term) {
    term.removeListener(notifyListeners);
    term.mirrors = null;
    minimized.remove(term);
    if (maximized == term) maximized = null;
    final left = _remove(root, term);
    if (left == null) return false;
    root = left;
    if (_pane == term) {
      final next = shown.isNotEmpty ? shown.first : panes.first;
      // The last pane on screen can't hide in the bar.
      minimized.remove(next);
      _pane = next;
    }
    if (shown.isEmpty) minimized.remove(_pane);
    _changed();
    return true;
  }

  static PaneNode? _remove(PaneNode node, TermController term) {
    switch (node) {
      case PaneLeaf():
        return node.term == term ? null : node;
      case PaneSplit():
        for (var i = node.children.length - 1; i >= 0; i--) {
          final left = _remove(node.children[i], term);
          if (left == null) {
            node.children.removeAt(i);
            node.parts.removeAt(i);
          } else {
            node.children[i] = left;
          }
        }
        if (node.children.isEmpty) return null;
        if (node.children.length == 1) return node.children.first;
        final sum = node.parts.fold<double>(0, (a, b) => a + b);
        for (var i = 0; i < node.parts.length; i++) {
          node.parts[i] = node.parts[i] / sum;
        }
        return node;
    }
  }

  /// Puts a pane away in the bar at the bottom. The last one on screen stays.
  void minimize(TermController term) {
    final list = shown;
    if (list.length < 2 || !list.contains(term)) return;
    minimized.add(term);
    if (_pane == term) _pane = shown.first;
    _changed();
  }

  /// Brings a minimized pane back where it was.
  void restore(TermController term) {
    minimized.remove(term);
    maximized = null;
    _pane = term;
    _changed();
  }

  /// Fills the tab with one pane, or puts the panes back as they were.
  void toggleMaximize(TermController term) {
    if (maximized == term) {
      maximized = null;
    } else {
      minimized.remove(term);
      maximized = term;
    }
    _pane = term;
    _changed();
  }

  /// A divider was dragged: the two panes beside it trade room.
  void resize(PaneSplit split, int first, int second, double by) {
    if (first < 0 || second >= split.parts.length || first == second) return;
    const least = .08;
    final both = split.parts[first] + split.parts[second];
    if (both <= least * 2) return;
    final next = (split.parts[first] + by).clamp(least, both - least);
    split.parts[first] = next;
    split.parts[second] = both - next;
    shape.value++;
  }

  @override
  void dispose() {
    for (final p in panes) {
      p.removeListener(notifyListeners);
    }
    _gone = true;
    removeListener(_followGraph);
    removeListener(_followRepo);
    _graph?.dispose();
    _graph = null;
    _github?.dispose();
    _github = null;
    final files = _editor;
    _editor = null;
    files?.removeListener(_editorChanged);
    files?.dispose();
    shape.dispose();
    super.dispose();
  }
}
