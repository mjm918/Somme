import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/markdown_text.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../github/github_widgets.dart' show Busy;
import '../settings/ai_settings.dart' show ModelPick, aiModel;
import 'flow_chat.dart';

/// Lines of a command's output that show.
const _outputLines = 40;

/// Lines of a change that waits for an OK that show.
const _detailLines = 30;

/// The chat tab: the talk so far, and the box to type in.
class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.chat});
  final FlowChat chat;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final _focus = FocusNode();
  final _scroll = ScrollController();

  FlowChat get chat => widget.chat;

  @override
  void initState() {
    super.initState();
    chat.toEnd.addListener(_toEnd);
    // The model list under the box needs the providers.
    if (aiModel.state == null) aiModel.refresh();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void didUpdateWidget(ChatView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat != chat) {
      oldWidget.chat.toEnd.removeListener(_toEnd);
      chat.toEnd.addListener(_toEnd);
    }
  }

  @override
  void dispose() {
    chat.toEnd.removeListener(_toEnd);
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Brings the newest part into view, once it is laid out.
  void _toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent, duration: Motion.medium, curve: Motion.smooth);
    });
  }

  void _send() {
    if (chat.send(chat.input.text)) chat.input.clear();
  }

  /// Enter sends; Shift+Enter starts a new line, and the box grows with it.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.enter && event.logicalKey != LogicalKeyboardKey.numpadEnter) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isShiftPressed || chat.input.value.composing.isValid) return KeyEventResult.ignored;
    _send();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: chat,
      builder: (context, _) {
        final undoable = chat.undoable;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SelectionArea(
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (chat.turns.isEmpty)
                        const _Intro()
                      else
                        for (final (index, turn) in chat.turns.indexed) ...[
                          if (index > 0) const SizedBox(height: 18),
                          _TurnView(
                            chat: chat,
                            turn: turn,
                            index: index,
                            canUndo: undoable == index,
                            canRetry: !chat.working && turn.error != null && index == chat.turns.length - 1,
                          ),
                        ],
                    ],
                  ),
                ),
              ),
            ),
            const Hairline(),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Focus(
                          canRequestFocus: false,
                          skipTraversal: true,
                          onKeyEvent: _key,
                          child: AnimatedSize(
                            duration: Motion.fast,
                            curve: Motion.smooth,
                            alignment: Alignment.bottomCenter,
                            child: WField(
                              controller: chat.input,
                              focusNode: _focus,
                              hint: 'Ask for a job, like “free up disk space”',
                              most: 8,
                              radius: 10,
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Swap(
                        child: chat.working
                            ? _SendButton(key: const ValueKey('stop'), icon: LucideIcons300.square, tip: 'Stop', filled: false, onTap: chat.stop)
                            : _SendButton(key: const ValueKey('send'), icon: LucideIcons300.arrowUp, tip: 'Send', filled: true, onTap: _send),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  // The model for the next message; a turn going on keeps its own.
                  const ModelPick('builder', bare: true),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The round button beside the box: send, or stop while it works.
class _SendButton extends StatelessWidget {
  const _SendButton({super.key, required this.icon, required this.tip, required this.filled, required this.onTap});
  final IconData icon;
  final String tip;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 500),
      child: Pressable(
        radius: 10,
        label: tip,
        onTap: onTap,
        builder: (context, s) => AnimatedScale(
          scale: s.pressed ? .92 : 1,
          duration: Motion.fast,
          curve: Motion.smooth,
          child: AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            width: 33,
            height: 33,
            decoration: BoxDecoration(
              color: filled ? (s.hovered ? Color.alphaBlend(Colors.white.withValues(alpha: .1), t.accent) : t.accent) : (s.hovered ? t.f3 : t.f2),
              borderRadius: rounded(10),
            ),
            child: AppIcon(icon, size: filled ? 16 : 12, tint: !filled, color: filled ? t.onAccent : t.tx),
          ),
        ),
      ),
    );
  }
}

/// What the chat is for, shown before the first message.
class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            AppIcon(LucideIcons300.wandSparkles, size: 16, color: t.t2),
            const SizedBox(width: 8),
            Expanded(child: Text('Get it done by chatting', style: t.bodyStrong)),
          ],
        ),
        const SizedBox(height: 8),
        Text('Say what you want done, like “free up space on this computer” or “find out why web-1 is slow”.', style: t.small),
        const SizedBox(height: 8),
        Text(
          'The assistant looks around, asks before it changes anything, and checks its work. What it deletes or changes can be put back. When you want it to happen again, it makes the automation here.',
          style: t.small,
        ),
      ],
    ).rise();
  }
}

/// What the user typed, in a bubble on the right.
class _Bubble extends StatelessWidget {
  const _Bubble(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(color: t.f3, borderRadius: rounded(12)),
        child: Text(text, style: t.body),
      ),
    );
  }
}

/// A small line with an icon, like "You allowed it.".
class _Line extends StatelessWidget {
  const _Line(this.icon, this.text, {this.struck = false, this.color});
  final IconData icon;
  final String text;
  final bool struck;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: AppIcon(icon, size: 12, color: color ?? t.t3),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: t.caption.copyWith(color: t.t2, decoration: struck ? TextDecoration.lineThrough : null),
          ),
        ),
      ],
    );
  }
}

/// A soft box around something that waits for the user, or a list.
class _Card extends StatelessWidget {
  const _Card({required this.children, this.gap = 8});
  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: rounded(11),
        border: Border.all(color: t.cardRim, width: .5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in children.indexed) ...[if (index > 0) SizedBox(height: gap), child],
        ],
      ),
    );
  }
}

/// A command, patch or output, in fixed-width text.
class _Code extends StatelessWidget {
  const _Code(this.text, {this.maxHeight});
  final String text;
  final double? maxHeight;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final words = SizedBox(
      width: double.infinity,
      child: Text(text, style: t.code.copyWith(fontSize: 11 * t.uiScale, height: 1.45)),
    );
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight ?? double.infinity),
      decoration: BoxDecoration(color: t.f2, borderRadius: rounded(8)),
      child: maxHeight == null
          ? Padding(padding: const EdgeInsets.all(8), child: words)
          : SingleChildScrollView(padding: const EdgeInsets.all(8), child: words),
    );
  }
}

/// A small quiet button under a turn, like "Undo steps".
class _Quiet extends StatelessWidget {
  const _Quiet({required this.icon, required this.tip, required this.onTap, this.label});
  final IconData icon;
  final String? label;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 500),
      child: Pressable(
        radius: 6,
        label: label ?? tip,
        onTap: onTap,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          height: 22,
          padding: EdgeInsets.symmetric(horizontal: label == null ? 5 : 7),
          decoration: BoxDecoration(
            color: t.f2.withValues(alpha: s.hovered ? t.f2.a : 0),
            borderRadius: rounded(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 12, color: s.hovered ? t.tx : t.t2),
              if (label case final words?) ...[const SizedBox(width: 5), Text(words, style: t.caption.copyWith(color: s.hovered ? t.tx : t.t2, height: 1.2))],
            ],
          ),
        ),
      ),
    );
  }
}

/// One message of the user's and what the assistant did about it.
class _TurnView extends StatelessWidget {
  const _TurnView({required this.chat, required this.turn, required this.index, required this.canUndo, required this.canRetry});
  final FlowChat chat;
  final ChatTurn turn;
  final int index;
  final bool canUndo, canRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final copied = turn.copied;
    final live = turn.working ? liveTail(turn.live) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Bubble(turn.you),
        for (final name in turn.files)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                AppIcon(LucideIcons300.file, size: 12, color: t.t3),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                ),
              ],
            ),
          ),
        for (final item in turn.items)
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: _ItemView(chat: chat, turn: turn, item: item),
          ),
        if (turn.working) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              const Busy(size: 12),
              const SizedBox(width: 8),
              Text(turn.waitsForYou ? 'Waiting for you…' : 'Working…', style: t.small),
            ],
          ),
          if (live != null)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                live,
                style: t.caption.copyWith(fontStyle: FontStyle.italic, color: t.t3),
              ),
            ),
        ],
        if (turn.error case final why?)
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
              decoration: BoxDecoration(color: t.f1, borderRadius: rounded(10)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: AppIcon(LucideIcons300.circleAlert, size: 14, color: t.t2),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(why, style: t.small.copyWith(color: t.tx)),
                  ),
                ],
              ),
            ),
          ),
        if (turn.putBack == PutBack.done && turn.putBackSaid.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 9), child: _Line(LucideIcons300.archiveRestore, turn.putBackSaid)),
        if (turn.undone)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Steps undone.', style: t.caption),
          ),
        if (!turn.working)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Wrap(
              spacing: 2,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (copied.isNotEmpty)
                  _Quiet(
                    icon: LucideIcons300.copy,
                    tip: 'Copy',
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: copied));
                      core.notes.show('Copied');
                    },
                  ),
                if (turn.kept.isNotEmpty && turn.putBack == PutBack.no)
                  _Quiet(
                    icon: LucideIcons300.archiveRestore,
                    label: 'Put back',
                    tip: 'Put back what this deleted or changed, from the Somme bin',
                    onTap: () => chat.putBack(index),
                  ),
                if (turn.putBack == PutBack.working)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Busy(size: 11),
                        const SizedBox(width: 6),
                        Text('Putting back…', style: t.caption),
                      ],
                    ),
                  ),
                if (canRetry) _Quiet(icon: LucideIcons300.refreshCw, label: 'Retry', tip: 'Ask again', onTap: () => chat.retry(index)),
                if (canUndo)
                  _Quiet(
                    icon: LucideIcons300.rotateCcw,
                    label: 'Undo steps',
                    tip: 'Put the steps back as they were before this',
                    onTap: () => chat.undo(index),
                  ),
              ],
            ),
          ),
      ],
    ).rise();
  }
}

/// One thing a turn shows.
class _ItemView extends StatelessWidget {
  const _ItemView({required this.chat, required this.turn, required this.item});
  final FlowChat chat;
  final ChatTurn turn;
  final ChatItem item;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    switch (item) {
      case SaidItem(:final text):
        // No picture is fetched: a link in the words could tell a site what was read.
        return MarkdownText(text, picture: (_, alt) => Text(alt != null && alt.isNotEmpty ? '[picture: $alt]' : '[picture]', style: t.small));
      case final RunItem run:
        final result = run.result;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Pressable(
              radius: 7,
              label: run.line,
              onTap: () => chat.toggle(run),
              builder: (context, s) => AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.smooth,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                decoration: BoxDecoration(
                  color: t.f2.withValues(alpha: s.hovered ? t.f2.a : 0),
                  borderRadius: rounded(7),
                ),
                child: Row(
                  children: [
                    if (result == null)
                      const Busy(size: 11)
                    else
                      AppIcon(run.failed ? LucideIcons300.circleX : LucideIcons300.terminal, size: 12, color: run.failed ? t.bad : t.t3),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        run.line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.code.copyWith(fontSize: 11 * t.uiScale, color: t.t2),
                      ),
                    ),
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: run.open ? .25 : 0,
                      duration: Motion.fast,
                      curve: Motion.smooth,
                      child: AppIcon(LucideIcons300.chevronRight, size: 12, color: t.t3),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: Motion.fast,
              curve: Motion.smooth,
              alignment: Alignment.topCenter,
              child: run.open && result != null
                  ? Padding(padding: const EdgeInsets.only(top: 4), child: _Code(lastLines(result, _outputLines), maxHeight: 220))
                  : const SizedBox(width: double.infinity),
            ),
          ],
        );
      case final ApproveItem ask:
        final gone = ask.forGood
            ? 'What it deletes is gone for good: it can be made again.'
            : 'What it deletes goes to the Somme bin for 7 days, and files are copied before they change.';
        return _Card(
          children: [
            Row(
              children: [
                AppIcon(LucideIcons300.shieldQuestionMark, size: 14, color: t.t2),
                const SizedBox(width: 7),
                Expanded(child: Text(ask.title, style: t.label)),
              ],
            ),
            if (ask.why.isNotEmpty) Text(ask.why, style: t.caption),
            _Code(lastLines(ask.detail, _detailLines)),
            // Only commands and file changes delete or change files.
            if (ask.place.isNotEmpty) Text('On ${ask.place}. $gone', style: t.caption),
            if (ask.waiting)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  WButton(label: 'Deny', height: 24, onTap: () => chat.approve(ask, 'no')),
                  WButton(label: 'Allow the rest of this task', outlined: true, height: 24, onTap: () => chat.approve(ask, 'rest')),
                  WButton(label: 'Allow', primary: true, height: 24, onTap: () => chat.approve(ask, 'once')),
                ],
              )
            else
              switch (ask.chose) {
                'once' => const _Line(LucideIcons300.check, 'You allowed it.'),
                'rest' => const _Line(LucideIcons300.checkCheck, 'You allowed it and the rest of this task.'),
                'no' => const _Line(LucideIcons300.x, 'You denied it.'),
                _ => const _Line(LucideIcons300.minus, 'Not answered.'),
              },
          ],
        );
      case final GuardItem ask:
        return _Card(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: AppIcon(LucideIcons300.shieldAlert, size: 14, color: t.warn),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text('Your guard wants your OK first: ${ask.reason}', style: t.small.copyWith(color: t.tx)),
                ),
              ],
            ),
            _Code(lastLines(ask.script, _detailLines)),
            if (ask.host.isNotEmpty) Text('On ${ask.host}.', style: t.caption),
            if (ask.waiting)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  WButton(label: 'Deny', height: 24, onTap: () => chat.guard(ask, allow: false)),
                  WButton(label: 'Allow', primary: true, height: 24, onTap: () => chat.guard(ask, allow: true)),
                ],
              )
            else
              switch (ask.chose) {
                true => const _Line(LucideIcons300.check, 'You allowed it.'),
                false => const _Line(LucideIcons300.x, 'You denied it.'),
                null => const _Line(LucideIcons300.minus, 'Not answered.'),
              },
          ],
        );
      case final QuestionItem ask:
        final choices = ask.choices.isEmpty ? const ['Yes', 'No'] : ask.choices;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: AppIcon(LucideIcons300.messageCircleQuestionMark, size: 14, color: t.t2),
                ),
                const SizedBox(width: 7),
                Expanded(child: Text(ask.text, style: t.body)),
              ],
            ),
            if (ask.details.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(ask.details, style: t.caption),
              ),
            if (ask.waiting) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final choice in choices) WButton(label: choice, outlined: true, height: 24, onTap: () => chat.reply(ask, choice))],
              ),
              const SizedBox(height: 6),
              Text('Or type your answer below.', style: t.caption),
            ] else if (ask.said case final said?) ...[
              const SizedBox(height: 8),
              _Bubble(said),
            ],
          ],
        );
      case ChangeItem(:final text):
        return _Line(LucideIcons300.check, text, struck: turn.undone, color: turn.undone ? null : t.ok);
      case LineItem(:final icon, :final text):
        return _Line(icon, text);
      case PlanItem(:final todos):
        final done = todos.where((todo) => todo.state == 'done').length;
        return _Card(
          gap: 5,
          children: [
            Row(
              children: [
                AppIcon(LucideIcons300.listTodo, size: 12, color: t.t3),
                const SizedBox(width: 6),
                Text('To-do · $done of ${todos.length} done', style: t.caption),
              ],
            ),
            for (final todo in todos)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: AppIcon(
                      switch (todo.state) {
                        'doing' => LucideIcons300.circleDot,
                        'done' => LucideIcons300.circleCheck,
                        'dropped' => LucideIcons300.circleMinus,
                        _ => LucideIcons300.circle,
                      },
                      size: 13,
                      color: todo.state == 'doing' ? t.accentText : (todo.state == 'open' ? t.t2 : t.t3),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      todo.task,
                      style: t.small.copyWith(
                        color: todo.state == 'done' || todo.state == 'dropped' ? t.t3 : t.tx,
                        decoration: todo.state == 'dropped' ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        );
    }
  }
}
