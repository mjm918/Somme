import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/agents.dart' as ag;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import '../settings/agents_settings.dart' show ago;
import 'agents_model.dart';

/// Opens the list of every script agents ran, with what each printed.
Future<void> showScriptLog(BuildContext context) => showSheet<void>(context, width: 820, builder: (context) => const _ScriptLog());

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// A time on this computer's clock, like `Dec 13, 06:41:09`.
String _when(int ms) {
  final at = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_months[at.month - 1]} ${at.day}, ${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
}

String _firstLine(String script) {
  for (final line in script.split('\n')) {
    if (line.trim().isNotEmpty) return line.trim();
  }
  return '';
}

String? _took(ag.AgentRunDto run) {
  final ended = run.ended;
  return ended == null ? null : '${((ended - run.started) / 1000).toStringAsFixed(1)} s';
}

/// The columns of the list: what each sorts by, its name, and how wide it
/// is. A width of null takes the room left.
enum _Col {
  status('Status', 93),
  time('Time', 122),
  host('Server', 140),
  script('Script', null),
  agent('Agent', 110),
  took('Took', 52);

  const _Col(this.label, this.width);
  final String label;
  final double? width;

  /// Which comes first when sorted up. Time puts the newest first.
  int compare(ag.AgentRunDto a, ag.AgentRunDto b) => switch (this) {
    _Col.status => a.outcome.index.compareTo(b.outcome.index),
    _Col.time => b.started.compareTo(a.started),
    _Col.host => a.hostName.toLowerCase().compareTo(b.hostName.toLowerCase()),
    _Col.script => a.script.compareTo(b.script),
    _Col.agent => a.agent.compareTo(b.agent),
    // A run still going sorts last.
    _Col.took => (a.ended == null ? double.maxFinite : (a.ended! - a.started).toDouble()).compareTo(
      b.ended == null ? double.maxFinite : (b.ended! - b.started).toDouble(),
    ),
  };
}

(IconData, Color) _look(ag.RunOutcome outcome, Tokens t) => switch (outcome) {
  ag.RunOutcome.running => (LucideIcons300.loaderCircle, t.accentText),
  ag.RunOutcome.unknown => (LucideIcons300.circleQuestionMark, t.t3),
  ag.RunOutcome.blocked => (LucideIcons300.shieldX, t.bad),
  ag.RunOutcome.failed => (LucideIcons300.circleAlert, t.bad),
  ag.RunOutcome.timedOut => (LucideIcons300.clock, t.warn),
  ag.RunOutcome.error => (LucideIcons300.circleX, t.bad),
  ag.RunOutcome.ok => (LucideIcons300.circleCheck, t.ok),
};

class _ScriptLog extends StatefulWidget {
  const _ScriptLog();

  @override
  State<_ScriptLog> createState() => _ScriptLogState();
}

class _ScriptLogState extends State<_ScriptLog> {
  final _filter = TextEditingController();

  /// The run whose details show.
  String? _open;

  /// The column the list is sorted by, and which way. Null keeps the log's
  /// own order.
  _Col? _sort;
  bool _down = false;

  /// A click on a column sorts by it, again turns it around, and a third
  /// time goes back to the log's own order.
  void _sortBy(_Col col) => setState(() {
    if (_sort != col) {
      _sort = col;
      _down = false;
    } else if (!_down) {
      _down = true;
    } else {
      _sort = null;
    }
  });

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    // A running script's end shows up as soon as it comes.
    return ListenableBuilder(
      listenable: agentsModel,
      builder: (context, _) {
        var all = const <ag.AgentRunDto>[];
        try {
          all = ag.agentsRuns();
        } on Object {
          all = const [];
        }
        final words = _filter.text.toLowerCase().split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();
        final runs = [
          for (final run in all)
            if (words.every((word) => '${run.hostName}\n${run.hostAddress}\n${run.agent}\n${run.script}'.toLowerCase().contains(word))) run,
        ];
        final sort = _sort;
        if (sort != null) runs.sort((a, b) => _down ? sort.compare(b, a) : sort.compare(a, b));
        final count = runs.length == all.length ? (all.length == 1 ? '1 run' : '${all.length} runs') : '${runs.length} of ${all.length} runs';
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
              child: Row(
                children: [
                  Text('Script log', style: t.title),
                  const SizedBox(width: 10),
                  Text(count, style: t.caption),
                  const Spacer(),
                  SizedBox(
                    width: 280,
                    child: WField(
                      controller: _filter,
                      hint: 'Filter by server, agent or script',
                      height: 28,
                      radius: 8,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 6),
                  WIconButton(icon: LucideIcons300.x, label: 'Close', onTap: () => Navigator.of(context).pop()),
                ],
              ),
            ),
            Container(height: .5, color: t.line),
            if (all.isNotEmpty) _Head(sort: _sort, down: _down, onSort: _sortBy),
            if (runs.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 30, 18, 34),
                child: Center(child: Text(all.isEmpty ? 'Agents have not run any scripts yet.' : 'No run fits that.', style: t.small)),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: runs.length,
                  itemBuilder: (context, index) {
                    final run = runs[index];
                    return _RunRow(
                      key: ValueKey(run.id),
                      run: run,
                      open: _open == run.id,
                      onTap: () => setState(() => _open = _open == run.id ? null : run.id),
                    );
                  },
                ),
              ),
            Container(height: .5, color: t.line),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
              child: Text(
                'Kept in ${agentsModel.state?.logPath ?? ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.caption.copyWith(color: t.t3),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The names over the columns. A click sorts by one.
class _Head extends StatelessWidget {
  const _Head({required this.sort, required this.down, required this.onSort});
  final _Col? sort;
  final bool down;
  final ValueChanged<_Col> onSort;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget cell(_Col col) {
      final on = sort == col;
      final right = col == _Col.took;
      final label = Pressable(
        onTap: () => onSort(col),
        radius: 5,
        label: 'Sort by ${col.label}',
        builder: (context, s) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                col.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.caption.copyWith(color: on || s.hovered ? t.tx : t.t2),
              ),
            ),
            if (on) ...[const SizedBox(width: 3), AppIcon(down ? LucideIcons300.chevronDown : LucideIcons300.chevronUp, size: 11, color: t.tx)],
          ],
        ),
      );
      final placed = Align(alignment: right ? Alignment.centerRight : Alignment.centerLeft, child: label);
      final width = col.width;
      return width == null ? Expanded(child: placed) : SizedBox(width: width, child: placed);
    }

    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.line, width: .5)),
      ),
      child: Row(
        children: [
          // Room for the outcome's icon.
          const SizedBox(width: 21),
          cell(_Col.status),
          cell(_Col.time),
          cell(_Col.host),
          const SizedBox(width: 10),
          cell(_Col.script),
          const SizedBox(width: 10),
          cell(_Col.agent),
          cell(_Col.took),
        ],
      ),
    );
  }
}

class _RunRow extends StatelessWidget {
  const _RunRow({super.key, required this.run, required this.open, required this.onTap});
  final ag.AgentRunDto run;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (icon, tint) = _look(run.outcome, t);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Pressable(
          radius: 0,
          onTap: onTap,
          builder: (context, s) => AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            color: open ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)),
            child: Row(
              children: [
                AppIcon(icon, size: 14, color: tint),
                const SizedBox(width: 7),
                SizedBox(
                  width: _Col.status.width,
                  child: Text(
                    run.word,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.caption.copyWith(color: tint),
                  ),
                ),
                SizedBox(
                  width: _Col.time.width,
                  child: Text(_when(run.started), maxLines: 1, style: t.caption),
                ),
                SizedBox(
                  width: _Col.host.width,
                  child: Text(run.hostName, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.2)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _firstLine(run.script),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.code.copyWith(fontSize: 11.5 * t.uiScale, height: 1.2),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: _Col.agent.width,
                  child: Text(run.agent, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                ),
                SizedBox(
                  width: _Col.took.width,
                  child: Text(_took(run) ?? '', textAlign: TextAlign.right, maxLines: 1, style: t.caption),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: Motion.rise,
          curve: Motion.smooth,
          alignment: Alignment.topCenter,
          child: open ? _RunDetails(run: run) : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class _RunDetails extends StatelessWidget {
  const _RunDetails({required this.run});
  final ag.AgentRunDto run;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final took = _took(run);
    Widget fact(String name, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 86, child: Text(name, style: t.caption)),
          Expanded(child: SelectableText(value, style: t.body.copyWith(height: 1.4))),
        ],
      ),
    );
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 5),
      child: Text(text, style: t.caption.copyWith(fontWeight: FontWeight.w600, letterSpacing: .4)),
    );
    Widget code(String text) => Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 240),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(color: t.f1, borderRadius: rounded(8)),
      child: SingleChildScrollView(
        child: SelectableText(
          text,
          style: TextStyle(fontFamily: t.mono, fontFamilyFallback: os.monoFontFallback, fontSize: 11.5 * t.uiScale, height: 1.45, color: t.tx),
        ),
      ),
    );
    final ended = run.ended;
    return Container(
      color: t.f1.withValues(alpha: t.f1.a * .5),
      padding: const EdgeInsets.fromLTRB(43, 10, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (run.sentence.isNotEmpty) fact('Result', run.sentence),
          if (run.guard != null) fact('Guard', run.guard!),
          fact('Server', '${run.hostName} (${run.hostAddress})'),
          fact('Agent', run.agent),
          fact('Started', '${_when(run.started)} · ${ago(run.started)}'),
          if (ended != null) fact('Ended', _when(ended)),
          if (took != null) fact('Took', took),
          fact('Time limit', '${run.timeoutSeconds} s'),
          fact('Run id', run.id),
          Row(
            children: [
              Expanded(child: label('SCRIPT')),
              WButton(
                label: 'Copy',
                icon: LucideIcons300.copy,
                height: 24,
                outlined: true,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: run.script));
                  core.notes.show('Copied the script');
                },
              ),
            ],
          ),
          code(run.script),
          if (ended != null) ...[
            for (final (name, text) in [('STDOUT', run.stdout), ('STDERR', run.stderr)]) ...[
              label(name),
              if (text.isEmpty) Text('Nothing.', style: t.caption) else code(text.trimRight()),
            ],
          ] else if (run.outcome == ag.RunOutcome.running) ...[
            label('OUTPUT'),
            Text('Shows when the script ends.', style: t.caption),
          ],
        ],
      ),
    );
  }
}
