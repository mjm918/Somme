import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../features/terminal/term_controller.dart';
import '../src/rust/api/terminal.dart' as rs;
import 'activity.dart';
import 'activity_page.dart' show stepWords;
import 'computers.dart';
import 'flows_page.dart';
import 'icons.dart';
import 'look.dart';
import 'open_terms.dart';
import 'parts.dart';
import 'terminal_page.dart';

/// The terminals of this phone in which something runs. It tells only when
/// that changes, not with each line one of them prints.
class BusyTerms extends ChangeNotifier {
  BusyTerms() {
    openTerms.addListener(_listed);
    _listed();
  }

  final _heard = <TermController>{};
  List<(TermController, int?)> _now = const [];

  List<TermController> get all => [for (final (term, _) in _now) term];

  void _listed() {
    final open = openTerms.all.toSet();
    for (final term in open.difference(_heard)) {
      term.addListener(_look);
    }
    _heard
      ..clear()
      ..addAll(open);
    _look();
  }

  void _look() {
    final now = [
      for (final term in openTerms.all)
        if (term.busy) (term, term.blocks.lastOrNull?.id),
    ];
    if (listEquals(now, _now)) return;
    _now = now;
    notifyListeners();
  }
}

final busyTerms = BusyTerms();

/// Where a terminal of this phone runs, as people call it.
String placeOfTerm(TermController term) =>
    term.hostId != null ? term.label : computers.all.where((device) => device.id == term.deviceId).firstOrNull?.name ?? term.label;

void openTermPage(BuildContext context, TermController term) =>
    unawaited(Navigator.of(context).push(pageOf<void>((_) => TerminalPage(term, place: placeOfTerm(term)))));

/// 0:42, 12:05, 1:02:09.
String clock(Duration ran) {
  String two(int n) => n.toString().padLeft(2, '0');
  final hours = ran.inHours;
  return '${hours > 0 ? '$hours:${two(ran.inMinutes % 60)}' : ran.inMinutes}:${two(ran.inSeconds % 60)}';
}

/// What runs now, over the ways to the pages: the newest command here that
/// takes a while, or a run on a computer.
class NowBar extends StatefulWidget {
  const NowBar({super.key});

  /// Pages leave room for it at their end.
  static const height = 54.0;
  static final showing = ValueNotifier<bool>(false);

  @override
  State<NowBar> createState() => _NowBarState();
}

class _NowBarState extends State<NowBar> {
  /// Something shorter is over before anyone could read the bar.
  static const _worth = Duration(seconds: 8);
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    busyTerms.addListener(_changed);
    activity.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    busyTerms.removeListener(_changed);
    activity.removeListener(_changed);
    _tick?.cancel();
    super.dispose();
  }

  void _changed() {
    final any = busyTerms.all.isNotEmpty || activity.running.isNotEmpty;
    if (any) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    } else {
      _tick?.cancel();
      _tick = null;
    }
    if (mounted) setState(() {});
  }

  DateTime? _since(TermController term) => term.started[term.blocks.lastOrNull?.id];

  Future<void> _stop(String what, VoidCallback stop) async {
    final yes = await askSheet(context, title: 'Stop it?', text: '“$what” is broken off where it is now.', yes: 'Stop It', no: 'Let It Run', danger: true);
    if (yes) stop();
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final now = DateTime.now();
    final term = busyTerms.all
        .where(
          (term) => switch (_since(term)) {
            final since? => now.difference(since) >= _worth,
            null => false,
          },
        )
        .firstOrNull;
    final run = term == null ? activity.running.firstOrNull : null;
    final shows = term != null || run != null;
    WidgetsBinding.instance.addPostFrameCallback((_) => NowBar.showing.value = shows);
    final Widget bar;
    if (!shows) {
      bar = const SizedBox(width: double.infinity);
    } else {
      final title = term != null ? term.blocks.last.command.split('\n').first : run!.name;
      final sub = term != null ? '${placeOfTerm(term)} · ${clock(now.difference(_since(term)!))}' : '${stepWords(run!.run)} · ${run.on.name}';
      bar = Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        child: Glass(
          radius: 24,
          child: SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: Tap(
                    onTap: () => term != null ? openTermPage(context, term) : openRun(context, run!),
                    scale: .985,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Row(
                        children: [
                          const Spinner(size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: sys(15, l.tx, weight: FontWeight.w600, line: 19),
                                ),
                                Text(
                                  sub,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: sys(12, l.t2, line: 16).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Tap(
                  label: 'Stop it',
                  onTap: () => unawaited(
                    _stop(
                      title,
                      () =>
                          term != null ? rs.termKey(id: term.id, key: 'c', ctrl: true, alt: false, shift: false, meta: false) : unawaited(activity.stop(run!)),
                    ),
                  ),
                  scale: .9,
                  child: SizedBox.square(
                    dimension: 52,
                    child: Center(child: Ph(PhIcon.stop, size: 20, color: l.tx)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return AnimatedSize(
      duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: bar,
    );
  }
}
