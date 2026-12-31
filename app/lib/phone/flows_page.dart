import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../features/automations/automations_model.dart';
import '../src/rust/api/automations.dart' as au;
import 'activity.dart';
import 'activity_page.dart';
import 'icons.dart';
import 'look.dart';
import 'parts.dart';
import 'way_in.dart' show computerIcon;

void openFlows(BuildContext context) => unawaited(Navigator.of(context).push(pageOf<void>((_) => const FlowsPage())));

void openRun(BuildContext context, RunThere one) =>
    unawaited(Navigator.of(context).push(pageOf<void>((_) => FlowPage(one.run.automationId, name: one.name, device: one.on.id, run: one.run.id))));

/// When it runs, in words.
String scheduleOf(FlowDoc flow) {
  final schedule = flow.schedule;
  if (schedule == null || schedule.isEmpty) return 'Runs when you start it';
  try {
    return au.autoScheduleWords(schedule: schedule);
  } on Object {
    return schedule;
  }
}

/// The steps in the order they run, as far as they are in one line.
List<Map<String, dynamic>> stepsOf(FlowDoc flow) {
  final to = <String, List<String>>{};
  final arrives = <String>{};
  for (final edge in flow.edges.cast<Map<String, dynamic>>()) {
    final from = '${edge['from']}', into = '${edge['to']}';
    (to[from] ??= []).add(into);
    arrives.add(into);
  }
  final nodes = flow.nodes.cast<Map<String, dynamic>>();
  final order = <Map<String, dynamic>>[];
  final seen = <String>{};
  // The step furthest from the start comes last, so each is after all that
  // lead to it, when nothing runs in a circle.
  void visit(Map<String, dynamic> node) {
    if (!seen.add('${node['id']}')) return;
    for (final next in (to['${node['id']}'] ?? const <String>[]).reversed) {
      final found = flow.node(next);
      if (found != null) visit(found);
    }
    order.insert(0, node);
  }

  for (final node in nodes.reversed) {
    if (!arrives.contains('${node['id']}')) visit(node);
  }
  nodes.reversed.forEach(visit);
  return order;
}

/// A step's name: its own, or its kind's.
String stepName(Map<String, dynamic> node) {
  final label = '${node['label'] ?? ''}'.trim();
  return label.isNotEmpty ? label : (automations.kind(node['type'] as String?)?.name ?? 'Step');
}

/// Starts it on a computer of the user's, which has to be on.
Future<void> startFlow(BuildContext at, Saved saved) async {
  final open = activity.open;
  if (open.isEmpty) {
    return core.notes.show('Automations run on your computer. Open Somme there, and say Always to this phone.', bad: true);
  }
  Future<void> on(String device, String name) async {
    final why = await activity.begin(device, saved.id);
    core.notes.show(why ?? '“${saved.flow.name}” runs on $name', bad: why != null);
  }

  if (open.length == 1) return on(open.single.id, open.single.name);
  await showMenuOf(at, title: 'Run it on', [
    for (final device in open) MenuChoice(device.name, computerIcon(device.name), () => unawaited(on(device.id, device.name))),
  ]);
}

/// The saved automations.
class FlowsPage extends StatefulWidget {
  const FlowsPage({super.key});

  @override
  State<FlowsPage> createState() => _FlowsPageState();
}

class _FlowsPageState extends State<FlowsPage> {
  @override
  void initState() {
    super.initState();
    unawaited(automations.reload());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([automations, activity]),
    builder: (context, _) {
      final l = Look.of(context);
      final saved = [...automations.saved]..sort((a, b) => a.flow.name.toLowerCase().compareTo(b.flow.name.toLowerCase()));
      return PhonePage(
        title: 'Automations',
        onPull: automations.reload,
        children: [
          if (saved.isEmpty)
            const NothingYet(
              PhIcon.flowArrow,
              'No automations yet',
              'Make them in Somme on your computer: steps that run one after the other, by hand or on time. Here you start them and follow along.',
            )
          else ...[
            RowCard([
              for (final one in saved)
                ListRow(
                  icon: PhIcon.flowArrow,
                  title: one.flow.name,
                  sub: activity.running.any((run) => run.run.automationId == one.id) ? 'Running now' : scheduleOf(one.flow),
                  chevron: true,
                  onTap: () => unawaited(Navigator.of(context).push(pageOf<void>((_) => FlowPage(one.id, name: one.flow.name)))),
                ),
            ]),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                'They run on your computers. This phone starts them and shows how it goes.',
                textAlign: TextAlign.center,
                style: sys(14, l.t2, line: 19),
              ),
            ),
          ],
        ],
      );
    },
  );
}

/// One automation: its steps, and how far its newest run is.
class FlowPage extends StatelessWidget {
  const FlowPage(this.id, {super.key, required this.name, this.device, this.run});
  final String id, name;

  /// This run, rather than the newest.
  final String? device, run;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([automations, activity]),
    builder: (context, _) {
      final l = Look.of(context);
      final saved = automations.get(id);
      final there = run != null ? activity.run(device!, run!) : [...activity.running, ...activity.ended].where((one) => one.run.automationId == id).firstOrNull;
      final now = there?.run;
      final waits = there == null ? null : activity.asks.where((asked) => asked.on.id == there.on.id && asked.who.contains(name)).firstOrNull;
      final flow = saved?.flow;
      final steps = flow == null ? const <Map<String, dynamic>>[] : stepsOf(flow);
      final head = switch (now) {
        null => flow == null ? 'Not here any more' : 'Ready',
        _ when waits != null => 'Waits for you',
        Run(live: true) => 'Running',
        Run(:final status) => runWord(status),
      };
      final sub = switch (now) {
        null => flow == null ? 'It was deleted on one of your devices.' : scheduleOf(flow),
        Run(live: true, :final started) => 'Started ${sinceWords(started)}${now.by.isEmpty ? '' : ' by ${now.by}'}',
        Run(:final started, :final ended) => '${sentence(sinceWords(ended ?? started))}${ended == null ? '' : ', it took ${took(ended - started)}'}',
      };
      return PhonePage(
        title: name,
        sub: there == null ? null : 'On ${there.on.name}',
        under: saved == null
            ? null
            : Builder(
                builder: (at) => now?.live ?? false
                    ? SolidButton('Stop', icon: PhIcon.stop, onTap: () => unawaited(_stop(context, there!)))
                    : SolidButton('Run', main: true, icon: PhIcon.play, onTap: () => unawaited(startFlow(at, saved))),
              ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(head, style: sys(28, l.tx, weight: FontWeight.w700, line: 34)),
                const SizedBox(height: 2),
                Text(sub, style: sys(16, l.t2, line: 21)),
                if (now?.error case final why?) ...[
                  const SizedBox(height: 8),
                  Text(sentence(why.trim()), maxLines: 8, overflow: TextOverflow.ellipsis, style: sys(16, l.red, line: 21)),
                ],
              ],
            ),
          ),
          if (steps.isNotEmpty)
            Column(
              children: [
                for (final (i, step) in steps.indexed)
                  _Step(stepName(step), now?.step('${step['id']}'), last: i == steps.length - 1, live: now?.live ?? false, waits: waits),
              ],
            ),
        ],
      );
    },
  );

  Future<void> _stop(BuildContext context, RunThere there) async {
    final yes = await askSheet(
      context,
      title: 'Stop “$name”?',
      text: 'The step that runs now is broken off. What is done stays done.',
      yes: 'Stop It',
      no: 'Let It Run',
      danger: true,
    );
    if (!yes) return;
    final why = await activity.stop(there);
    if (why != null) core.notes.show(why, bad: true);
  }
}

/// A step, with how it went beside it.
class _Step extends StatelessWidget {
  const _Step(this.name, this.did, {required this.last, required this.live, this.waits});
  final String name;
  final StepRun? did;
  final bool last, live;
  final Asked? waits;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final did = this.did;
    final now = live && did != null && did.status == 'running';
    final time = did?.started != null && did?.ended != null ? took(did!.ended! - did.started!) : null;
    final sub = switch (did?.status) {
      null => null,
      'running' => now ? (waits == null ? 'Running' : 'Your answer goes on from here') : 'Broken off',
      'done' => ['Done', ?time].join(' · '),
      'failed' => 'Failed${did!.summary.trim().isEmpty ? '' : ': ${oneLineOf(did.summary)}'}',
      _ => 'Skipped',
    };
    final mark = switch (did?.status) {
      'done' => Ph(PhIcon.checkCircle, size: 28, color: l.t2),
      'failed' => Ph(PhIcon.xCircle, size: 28, color: l.red),
      'running' when now && waits == null => const Spinner(size: 24),
      _ => Ph(PhIcon.circle, size: 28, color: now ? l.blue : l.t2.withValues(alpha: .55)),
    };
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 36,
            child: Column(
              children: [
                SizedBox(height: 28, child: Center(child: mark)),
                const SizedBox(height: 4),
                if (!last)
                  Expanded(
                    child: Container(
                      width: 2,
                      decoration: BoxDecoration(color: l.fill, borderRadius: BorderRadius.circular(1)),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 3, 0, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(name, style: sys(17, did == null && live ? l.t2 : l.tx, weight: FontWeight.w600, line: 22)),
                  if (sub != null) Text(sub, maxLines: 3, overflow: TextOverflow.ellipsis, style: sys(14, l.t2, line: 19)),
                  if (now && waits != null) ...[const SizedBox(height: 8), _Question(waits!)],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a step asks before it goes on.
class _Question extends StatelessWidget {
  const _Question(this.asked);
  final Asked asked;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return RaisedCard(
      padding: const EdgeInsets.all(11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(askTitle(asked), style: sys(16, l.tx, line: 21)),
          if (asked.question == null) ...[
            const SizedBox(height: 6),
            Text(asked.script.trim(), maxLines: 8, overflow: TextOverflow.ellipsis, style: mono(12, l.t2, line: 17)),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: SolidButton('Stop Here', round: true, height: 44, size: 16, onTap: () => unawaited(answerAsk(asked, allow: false)))),
              const SizedBox(width: 8),
              Expanded(child: SolidButton('Go On', main: true, round: true, height: 44, size: 16, onTap: () => unawaited(answerAsk(asked, allow: true)))),
            ],
          ),
        ],
      ),
    );
  }
}
