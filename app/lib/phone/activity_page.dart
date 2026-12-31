import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../features/automations/automations_model.dart' show Run, automations, runWord, took;
import '../src/rust/api/devices.dart' as dv;
import 'activity.dart';
import 'alerts.dart';
import 'big_page.dart';
import 'computers.dart';
import 'flows_page.dart';
import 'home.dart';
import 'icons.dart';
import 'look.dart';
import 'running.dart';
import 'open_terms.dart';
import 'parts.dart';
import 'settings.dart';
import 'system.dart';
import 'way_in.dart' show computerIcon;

/// A minute ago, 5 minutes ago: how long something is there.
String sinceWords(int ms) {
  final gone = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
  if (gone.inMinutes < 1) return 'just now';
  if (gone.inMinutes < 60) return gone.inMinutes == 1 ? '1 minute ago' : '${gone.inMinutes} minutes ago';
  if (gone.inHours < 24) return gone.inHours == 1 ? '1 hour ago' : '${gone.inHours} hours ago';
  return whenWas(ms);
}

/// The question in a few words.
String askTitle(Asked asked) => switch (asked) {
  _ when asked.secrets.isNotEmpty => '${asked.who} asks for ${asked.secrets.length == 1 ? 'a secret' : '${asked.secrets.length} secrets'}',
  Asked(:final question?) => question,
  _ => '${asked.who} wants to run a script',
};

/// What needs the user, what runs, and what ended.
class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([activity, computers, busyTerms, core.account, alerts, phoneChoices]),
    builder: (context, _) {
      final l = Look.of(context);
      final asks = activity.asks, running = activity.running, ended = activity.ended.take(12).toList();
      final mine = busyTerms.all;
      final joined = {for (final term in openTerms.all) (term.deviceId, term.joinedTab)};
      final there = [
        for (final device in computers.all)
          for (final tab in computers.of(device.id).tabs ?? const <dv.OpenTabDto>[])
            if (tab.doing != null && !joined.contains((device.id, tab.id))) (device, tab),
      ];
      final nothing = asks.isEmpty && running.isEmpty && ended.isEmpty && mine.isEmpty && there.isEmpty;
      return BigPage(
        title: 'Activity',
        onPull: () async {
          activity.back();
          await Future.any([computers.lookAll(), Future<void>.delayed(const Duration(seconds: 5))]);
        },
        buttons: RoundButton(
          PhIcon.user,
          label: 'You and settings',
          onTap: () => unawaited(Navigator.of(context).push(pageOf<void>((_) => const PhoneSettings()))),
        ),
        children: [
          for (final asked in asks) ...[_AskCard(asked, key: ValueKey((asked.on.id, asked.id))), const SizedBox(height: 8)],
          if (asks.isNotEmpty) const SizedBox(height: 10),
          if (running.isNotEmpty || mine.isNotEmpty || there.isNotEmpty) ...[
            Part(
              'Running now',
              RowCard([
                for (final one in running)
                  ListRow(
                    icon: PhIcon.flowArrow,
                    title: one.name,
                    sub: '${stepWords(one.run)} · ${one.on.name}',
                    chevron: true,
                    onTap: () => openRun(context, one),
                  ),
                for (final term in mine)
                  ListRow(
                    icon: PhIcon.terminalWindow,
                    title: term.blocks.lastOrNull?.command.split('\n').first ?? 'A program',
                    sub: whereOf(nameOfTerm(term), placeOfTerm(term)),
                    chevron: true,
                    onTap: () => openTermPage(context, term),
                  ),
                for (final (device, tab) in there)
                  ListRow(
                    icon: computerIcon(device.name),
                    title: tab.doing!.split('\n').first,
                    sub: whereOf(nameOfTab(device.id, tab), device.name),
                    chevron: true,
                    onTap: () => openTerminal(context, () => openTerms.join(device.id, device.name, tab.id), device.name),
                  ),
              ]),
            ),
            const SizedBox(height: 16),
          ],
          if (ended.isNotEmpty) ...[
            Part(
              'Earlier',
              RowCard([
                for (final one in ended)
                  ListRow(
                    lead: Ph(one.run.status == 'ok' ? PhIcon.checkCircle : PhIcon.xCircle, size: 28, color: one.run.status == 'failed' ? l.red : l.t2),
                    title: one.name,
                    sub:
                        '${runWord(one.run.status)} · ${one.run.status == 'failed' && one.run.error != null ? oneLineOf(one.run.error!) : '${sinceWords(one.run.ended ?? one.run.started)} on ${one.on.name}'}',
                    chevron: true,
                    onTap: () => openRun(context, one),
                  ),
              ]),
            ),
            const SizedBox(height: 16),
          ],
          for (final device in activity.wanting) ...[_Wants(device), const SizedBox(height: 8)],
          if (alerts.can && !phoneChoices.offeredAlerts && activity.open.isNotEmpty) ...[const _Offer(), const SizedBox(height: 8)],
          if (activity.older.isNotEmpty) ...[
            RowCard([
              for (final device in activity.older)
                ListRow(
                  icon: computerIcon(device.name),
                  title: 'Update Somme on ${device.name}',
                  sub: 'It is older than this one. After that, what its agents ask shows here',
                  subLines: 2,
                ),
            ]),
            const SizedBox(height: 8),
          ],
          if (nothing && activity.wanting.isEmpty && activity.older.isEmpty)
            NothingYet(
              PhIcon.bell,
              computers.all.isEmpty ? 'What goes on shows here' : 'All quiet',
              computers.all.isEmpty
                  ? 'When an agent on your computer wants to run something, you can allow it here. Runs of your automations show too.'
                  : 'When an agent or an automation on your computer needs you, it shows here${alerts.on ? '' : ' while Somme is open'}.',
            ),
        ],
      );
    },
  );
}

String oneLineOf(String text) => text.trim().split('\n').first;

/// Something that waits, on a card with its two answers.
class _AskCard extends StatelessWidget {
  const _AskCard(this.asked, {super.key});
  final Asked asked;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    void look() => unawaited(showSheetOf<void>(context, (_) => AskSheet(asked)));
    return Tap(
      onTap: look,
      scale: .985,
      child: RaisedCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconTile(asked.secrets.isNotEmpty ? PhIcon.lockKey : (asked.question != null ? PhIcon.hand : PhIcon.shieldCheck), size: 34),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        askTitle(asked),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: sys(17, l.tx, weight: FontWeight.w600, line: 22),
                      ),
                      Text('${asked.host.isEmpty ? asked.on.name : 'On ${asked.host}'} · ${sinceWords(asked.since)}', style: sys(14, l.t2, line: 18)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: SolidButton('Deny', round: true, height: 44, onTap: () => unawaited(answerAsk(asked, allow: false)))),
                const SizedBox(width: 8),
                Expanded(child: SolidButton('Look at It', main: true, round: true, height: 44, onTap: look)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Answers, once the owner is known to hold the phone. True when it was
/// taken.
Future<bool> answerAsk(Asked asked, {required bool allow}) async {
  if (allow && !await PhoneSystem.confirm('Allow this on ${asked.host.isEmpty ? asked.on.name : asked.host}', anew: true)) return false;
  final why = await activity.answer(asked, allow: allow);
  if (why != null) {
    core.notes.show(why, bad: true);
    return false;
  }
  unawaited(HapticFeedback.lightImpact());
  core.notes.show(allow ? 'Allowed once' : 'Denied');
  return true;
}

/// All there is to know about a question, and its two answers.
class AskSheet extends StatefulWidget {
  const AskSheet(this.asked, {super.key});
  final Asked asked;

  @override
  State<AskSheet> createState() => _AskSheetState();
}

class _AskSheetState extends State<AskSheet> {
  bool _saying = false;
  String _with = '';

  @override
  void initState() {
    super.initState();
    activity.addListener(_gone);
    unawaited(
      PhoneSystem.biometry().then((how) {
        if (mounted && how != Biometry.none) setState(() => _with = ' with ${how.label}');
      }),
    );
  }

  @override
  void dispose() {
    activity.removeListener(_gone);
    super.dispose();
  }

  /// It was answered on the computer, or waited too long.
  void _gone() {
    if (!_saying && mounted && !activity.asks.any(widget.asked.same)) Navigator.of(context).pop();
  }

  Future<void> _answer(bool allow) async {
    setState(() => _saying = true);
    final done = await answerAsk(widget.asked, allow: allow);
    if (!mounted) return;
    if (done) return Navigator.of(context).pop();
    setState(() => _saying = false);
    _gone();
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final asked = widget.asked;
    final title = asked.question ?? (asked.secrets.isNotEmpty ? 'Allow these secrets?' : 'Allow this command?');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Center(child: IconTile(PhIcon.shieldCheck, size: 44)),
        const SizedBox(height: 10),
        Text(
          title,
          textAlign: TextAlign.center,
          style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
        ),
        const SizedBox(height: 4),
        Text('${asked.who} wants it${asked.host.isEmpty ? '' : ' on ${asked.host}'}.', textAlign: TextAlign.center, style: sys(16, l.t2, line: 21)),
        const SizedBox(height: 14),
        if (asked.script.trim().isNotEmpty) ...[
          RaisedCard(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: CupertinoScrollbar(
                child: SingleChildScrollView(
                  primary: true,
                  padding: const EdgeInsets.all(11),
                  child: Text(asked.script.trim(), style: mono(13, l.tx, line: 20)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        RowCard([
          if (asked.reason.isNotEmpty) _Fact(PhIcon.warningCircle, asked.reason),
          if (asked.secrets.isNotEmpty)
            _Fact(PhIcon.key, 'Uses ${asked.secrets.join(', ')}', sub: 'From ${asked.secretsFrom ?? 'Everywhere'}. The agent never sees the value.'),
          _Fact(computerIcon(asked.on.name), 'Asked from ${asked.on.name}', sub: sentence(sinceWords(asked.since))),
        ]),
        const SizedBox(height: 14),
        if (asked.cut)
          Text('It is too long to show whole here. Read it and allow it on ${asked.on.name}.', textAlign: TextAlign.center, style: sys(16, l.tx, line: 21))
        else
          SolidButton('Allow Once$_with', main: true, busy: _saying, onTap: () => unawaited(_answer(true))),
        const SizedBox(height: 8),
        SolidButton('Deny', onTap: _saying ? null : () => unawaited(_answer(false))),
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.text, {this.sub});
  final PhIcon icon;
  final String text;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Ph(icon, size: 22, color: l.t2),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: sys(16, l.tx, line: 21)),
                if (sub != null) Text(sub!, style: sys(14, l.t2, line: 18)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A computer that tells nothing until this phone is always allowed there.
class _Wants extends StatelessWidget {
  const _Wants(this.device);
  final dv.DeviceDto device;

  @override
  Widget build(BuildContext context) {
    final asking = computers.of(device.id).asking;
    return RowCard([
      ListRow(
        icon: computerIcon(device.name),
        title: asking ? 'Say Always on ${device.name}' : '${device.name} wants your yes',
        sub: asking ? 'It shows the question now' : 'Say Always there, and its agents can ask you here',
        subLines: 2,
        end: asking
            ? const Spinner()
            : SolidButton(
                'Ask',
                main: true,
                round: true,
                height: 40,
                size: 16,
                onTap: () async {
                  await computers.look(device.id, ask: true);
                  activity.again(device);
                },
              ),
      ),
    ]);
  }
}

/// Alerts, once there is a computer that could send some.
class _Offer extends StatelessWidget {
  const _Offer();

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return RaisedCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Get alerts when Somme is closed?', style: sys(17, l.tx, weight: FontWeight.w600, line: 22)),
          const SizedBox(height: 2),
          Text('When something needs a yes, or a run fails. They never show a command.', style: sys(15, l.t2, line: 20)),
          const SizedBox(height: 10),
          Row(
            spacing: 8,
            children: [
              Expanded(child: SolidButton('Not Now', round: true, height: 40, onTap: () => phoneChoices.offeredAlerts = true)),
              Expanded(
                child: SolidButton(
                  'Turn On',
                  main: true,
                  round: true,
                  height: 40,
                  onTap: () => unawaited(alerts.choose(const AlertChoices(asks: true, fails: true))),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Where a run is now: “Step 3 of 5”.
String stepWords(Run run) {
  final at = run.steps.length, all = automations.get(run.automationId)?.flow.nodes.length ?? 0;
  return at == 0 ? 'Starting' : 'Step $at${all < at ? '' : ' of $all'} · ${took(DateTime.now().millisecondsSinceEpoch - run.started)}';
}
