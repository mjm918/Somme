import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../core/core.dart';
import '../features/terminal/term_controller.dart';
import '../src/rust/api/devices.dart' as dv;
import '../src/rust/api/terminal.dart' as rs;
import 'computers.dart';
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

/// The last part of a folder's path, as its name.
String folderName(String path) {
  if (path == '~') return 'Home folder';
  final parts = path.split('/').where((part) => part.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

String _folderOf(TermController term) => folderName(term.frame?.cwdShort ?? term.frame?.title ?? term.title);

/// What a terminal is called, everywhere the same, and no two in one place
/// alike: they may well run the same program.
String nameOfTerm(TermController term) {
  final device = term.deviceId;
  if (term.hostId != null) return _numbered([for (final one in openTerms.onHost(term.hostId!).reversed) (one, one.label)], term, term.label);
  if (device == null) return _folderOf(term);
  final listed = computers.of(device).tabs?.any((tab) => tab.id == term.joinedTab) ?? false;
  return _numbered(_on(device), listed ? term.joinedTab! : term, _folderOf(term));
}

/// The same for one on a computer that need not be open here.
String nameOfTab(String device, dv.OpenTabDto tab) => _numbered(_on(device), tab.id, folderName(tab.title));

/// The terminals on a computer: what is open there, then this phone's own.
/// The oldest first, so a new one never changes the name of another.
List<(Object, String)> _on(String device) {
  final tabs = computers.of(device).tabs ?? const <dv.OpenTabDto>[];
  final listed = {for (final tab in tabs) tab.id};
  return [
    for (final tab in tabs) (tab.id, tab.name ?? tab.server ?? folderName(openTerms.joined(device, tab.id)?.frame?.cwdShort ?? tab.title)),
    for (final term in openTerms.on(device).reversed)
      if (!listed.contains(term.joinedTab)) (term, computers.nameOf(device, term.joinedTab) ?? _folderOf(term)),
  ];
}

/// The name of [which], with a number from the second of the same name on.
String _numbered(List<(Object, String)> all, Object which, String otherwise) {
  final name = all.where((one) => one.$1 == which).firstOrNull?.$2;
  if (name == null) return otherwise;
  final at = [
    for (final one in all)
      if (one.$2 == name) one.$1,
  ].indexOf(which);
  return at == 0 ? name : '$name ${at + 1}';
}

/// Which terminal, and on what computer. One on a server has its name.
String whereOf(String name, String place) => name == place
    ? 'On $place'
    : name.startsWith('$place ')
    ? 'In “$name”'
    : 'In “$name” on $place';

/// Stops what runs in a terminal whose screen does not show now. So it says
/// which one it is, and asks.
Future<void> stopWhatRuns(BuildContext context, TermController term) async {
  final block = term.blocks.lastOrNull;
  bool goesOn() => term.busy && term.blocks.lastOrNull?.id == block?.id;
  final name = nameOfTerm(term), place = placeOfTerm(term), command = block?.command.trim() ?? '';
  final yes = await askSheet(
    context,
    title: 'Stop what runs in “$name”?',
    text: '${name.startsWith(place) ? '' : 'On $place. '}It is broken off where it is now.',
    more: command.isEmpty
        ? null
        : Builder(
            builder: (context) => RaisedCard(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
              child: Text(command, maxLines: 4, overflow: TextOverflow.ellipsis, style: mono(14, Look.of(context).tx, line: 20)),
            ),
          ),
    yes: 'Stop It',
    no: 'Let It Run',
    danger: true,
  );
  // It may have ended while the question showed.
  if (!yes || !goesOn()) return;
  rs.termKey(id: term.id, key: 'c', ctrl: true, alt: false, shift: false, meta: false);
  // Some programs ask back, or want it more than once. Pressing on blindly
  // would kill one that is just tidying up.
  await Future<void>.delayed(const Duration(seconds: 2));
  if (goesOn()) core.notes.show('It still runs. Open “$name” to see why, and tap stop there.');
}

void openTermPage(BuildContext context, TermController term) =>
    unawaited(Navigator.of(context).push(pageOf<void>((_) => TerminalPage(term, place: placeOfTerm(term)))));
