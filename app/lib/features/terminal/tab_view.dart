import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../theme/tokens.dart';
import '../../widgets/pressable.dart';
import '../../core/core.dart';
import '../../widgets/app_icon.dart';
import '../editor/editor_pane.dart';
import '../git/graph.dart';
import '../github/github_panel.dart';
import 'file_tree.dart';
import 'term_controller.dart';
import 'term_tab.dart';
import 'terminal_view.dart';

/// The room between two panes. It is also the handle that sizes them.
const double _gap = 6;

/// One tab: its terminals side by side or stacked, and a bar at the bottom
/// for the ones put away.
class TermTabView extends StatelessWidget {
  const TermTabView({super.key, required this.tab, required this.front});
  final TermTab tab;

  /// This is the tab in front, so one of its terminals takes the keyboard.
  final bool front;

  /// A terminal keeps its screen as panes come and go around it: the key
  /// moves its state to wherever it is drawn next.
  Widget _pane(TermController term, {bool shown = true}) => KeyedSubtree(
    key: GlobalObjectKey(term),
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (has) {
        if (has) tab.focus(term);
      },
      child: TerminalView(term: term, tab: tab, shown: shown, onScreen: front && shown, active: front && shown && tab.pane == term),
    ),
  );

  Widget? _node(PaneNode node) {
    switch (node) {
      case PaneLeaf(:final term):
        return tab.minimized.contains(term) ? null : _pane(term);
      case PaneSplit():
        final at = <int>[], shown = <Widget>[];
        for (var i = 0; i < node.children.length; i++) {
          final child = _node(node.children[i]);
          if (child == null) continue;
          at.add(i);
          shown.add(child);
        }
        if (shown.length < 2) return shown.isEmpty ? null : shown.first;
        return _Split(tab: tab, split: node, at: at, children: shown);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tab.shape,
      builder: (context, _) {
        final big = tab.maximized;
        final onScreen = tab.shown;
        final body = big != null ? _pane(big) : _node(tab.root) ?? const SizedBox.expand();
        // Panes that are put away stay alive behind the rest, with their
        // screens kept, so they come back as they were.
        final away = [
          for (final p in tab.panes)
            if (!onScreen.contains(p)) p,
        ];
        final panes = Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  for (final p in away) Offstage(child: TickerMode(enabled: false, child: _pane(p, shown: false))),
                  body,
                ],
              ),
            ),
            if (tab.minimized.isNotEmpty || (tab.editor != null && tab.editorShow == EditorShow.minimized)) _AwayBar(tab: tab),
          ],
        );
        // The editor beside the terminals. It keeps its state when it moves
        // between "beside" and "fills the tab".
        final files = tab.editor;
        final show = tab.editorShow;
        final editor = files == null || show == EditorShow.minimized
            ? null
            : Focus(
                key: GlobalObjectKey(files),
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (has) => tab.editorHasKeys = has,
                child: EditorPane(
                  group: files,
                  front: front,
                  maximized: show == EditorShow.maximized,
                  onMinimize: () => tab.showEditor(EditorShow.minimized),
                  onMaximize: () => tab.showEditor(show == EditorShow.maximized ? EditorShow.beside : EditorShow.maximized),
                ),
              );
        final part = (tab.editorPart * 1000).round();
        final beside = LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              Expanded(key: const ValueKey('terminals'), flex: editor == null ? 1000 : 1000 - part, child: panes),
              if (editor != null) ...[
                _Handle(
                  across: true,
                  onDrag: (by) {
                    if (box.maxWidth > 0) tab.sizeEditor(tab.editorPart - by / box.maxWidth);
                  },
                ),
                // Filling the tab, it is drawn over all of this instead.
                Expanded(flex: part, child: show == EditorShow.maximized ? const SizedBox.shrink() : editor),
              ],
            ],
          ),
        );
        final work = show == EditorShow.maximized && editor != null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  // The terminals keep their size under the editor, so
                  // nothing in them is laid out again.
                  Visibility(key: const ValueKey('under'), visible: false, maintainState: true, maintainSize: true, maintainAnimation: true, child: beside),
                  editor,
                ],
              )
            : KeyedSubtree(key: const ValueKey('under'), child: beside);
        // The panes keep their place in the row, with or without the files,
        // so no terminal is built anew when the files show or hide.
        return Row(
          children: [
            if (tab.tree) ...[
              SizedBox(
                width: tab.treeWidth,
                child: FileTree(
                  key: ValueKey(tab.id),
                  tab: tab,
                  front: front,
                ).animate().fadeIn(duration: Motion.medium).moveX(begin: -14, end: 0, duration: Motion.medium, curve: Motion.smooth),
              ),
              _Handle(across: true, onDrag: (by) => tab.sizeTree(tab.treeWidth + by)),
            ],
            Expanded(key: const ValueKey('panes'), child: work),
            if (tab.github case final github?) ...[
              _Handle(across: true, onDrag: (by) => tab.sizeGraph(tab.graphWidth - by)),
              SizedBox(
                width: tab.graphWidth.clamp(240.0, (MediaQuery.sizeOf(context).width * .5).clamp(240.0, 1600.0)),
                child: GitHubPanel(
                  key: ValueKey(('github', tab.id)),
                  model: github,
                  onClose: tab.closeGitHub,
                ).animate().fadeIn(duration: Motion.medium).moveX(begin: 14, end: 0, duration: Motion.medium, curve: Motion.smooth),
              ),
            ] else if (tab.graph case final graph?) ...[
              _Handle(across: true, onDrag: (by) => tab.sizeGraph(tab.graphWidth - by)),
              LayoutBuilder(
                // In a narrow window the terminals keep the bigger part.
                builder: (context, box) => SizedBox(
                  width: tab.graphWidth.clamp(240.0, (MediaQuery.sizeOf(context).width * .45).clamp(240.0, 1600.0)),
                  child: GraphPanel(
                    key: ValueKey(('graph', tab.id)),
                    model: graph,
                    onClose: tab.toggleGraph,
                    onOpen: (root, sha) => core.work.openChanges(root, commit: sha),
                  ).animate().fadeIn(duration: Motion.medium).moveX(begin: 14, end: 0, duration: Motion.medium, curve: Motion.smooth),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Panes in a row or a stack, with a handle between each two.
class _Split extends StatelessWidget {
  const _Split({required this.tab, required this.split, required this.at, required this.children});
  final TermTab tab;
  final PaneSplit split;

  /// Where each shown child sits in the split's own list.
  final List<int> at;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final across = split.axis == Axis.horizontal;
    return LayoutBuilder(
      builder: (context, box) {
        final whole = across ? box.maxWidth : box.maxHeight;
        final room = whole - _gap * (children.length - 1);
        final sum = at.fold<double>(0, (a, i) => a + split.parts[i]);
        return Flex(
          direction: split.axis,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                _Handle(
                  across: across,
                  onDrag: (by) {
                    if (room > 0) tab.resize(split, at[i - 1], at[i], by / room * sum);
                  },
                ),
              Expanded(flex: (split.parts[at[i]] / sum * 100000).round().clamp(1, 100000), child: children[i]),
            ],
          ],
        );
      },
    );
  }
}

class _Handle extends StatefulWidget {
  const _Handle({required this.across, required this.onDrag});
  final bool across;
  final ValueChanged<double> onDrag;

  @override
  State<_Handle> createState() => _HandleState();
}

class _HandleState extends State<_Handle> {
  bool _hover = false, _drag = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final on = _hover || _drag;
    return MouseRegion(
      cursor: widget.across ? SystemMouseCursors.resizeColumn : SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => setState(() => _drag = true),
        onPanEnd: (_) => setState(() => _drag = false),
        onPanCancel: () => setState(() => _drag = false),
        onPanUpdate: (d) => widget.onDrag(widget.across ? d.delta.dx : d.delta.dy),
        child: SizedBox(
          width: widget.across ? _gap : null,
          height: widget.across ? null : _gap,
          child: Center(
            child: AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              width: widget.across ? 2 : 36,
              height: widget.across ? 36 : 2,
              decoration: BoxDecoration(color: on ? t.accent : t.accent.withValues(alpha: 0), borderRadius: rounded(1)),
            ),
          ),
        ),
      ),
    );
  }
}

/// The panes put away. A click brings one back.
class _AwayBar extends StatelessWidget {
  const _AwayBar({required this.tab});
  final TermTab tab;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return SizedBox(
      height: 32,
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            if (tab.editor != null && tab.editorShow == EditorShow.minimized)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Tooltip(
                  message: 'Show the editor',
                  waitDuration: const Duration(milliseconds: 600),
                  child: Pressable(
                    onTap: () => tab.showEditor(EditorShow.beside),
                    radius: 7,
                    builder: (context, s) => AnimatedContainer(
                      duration: Motion.fast,
                      curve: Motion.smooth,
                      constraints: const BoxConstraints(maxWidth: 240),
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      decoration: BoxDecoration(color: s.hovered ? t.f3 : t.f1, borderRadius: rounded(7)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(LucideIcons300.fileCode, size: 12, color: t.t2),
                          const SizedBox(width: 6),
                          Flexible(
                            child: ListenableBuilder(
                              listenable: tab.editor!,
                              builder: (context, _) {
                                final files = tab.editor?.files ?? const [];
                                final name = tab.editor?.active?.name ?? 'Editor';
                                return Text(
                                  files.length > 1 ? '$name +${files.length - 1}' : name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.small.copyWith(color: t.t2),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            for (final pane in tab.minimized)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Tooltip(
                  message: 'Restore',
                  waitDuration: const Duration(milliseconds: 600),
                  child: Pressable(
                    onTap: () => tab.restore(pane),
                    radius: 7,
                    builder: (context, s) => AnimatedContainer(
                      duration: Motion.fast,
                      curve: Motion.smooth,
                      constraints: const BoxConstraints(maxWidth: 200),
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      decoration: BoxDecoration(color: s.hovered ? t.f3 : t.f1, borderRadius: rounded(7)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(LucideIcons300.squareTerminal, size: 12, color: t.t2),
                          const SizedBox(width: 6),
                          Flexible(
                            child: ListenableBuilder(
                              listenable: pane,
                              builder: (context, _) => Text(
                                pane.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.small.copyWith(color: t.t2),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
