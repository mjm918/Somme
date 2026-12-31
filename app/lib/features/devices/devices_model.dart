import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../src/rust/api/app.dart' show ApiError;
import '../../src/rust/api/devices.dart' as dv;
import '../terminal/term_controller.dart';

/// What is known about the terminals open on another computer.
class OpenThere {
  const OpenThere({this.tabs, this.asks = false, this.busy = false, this.problem});

  /// Null while they were never seen.
  final List<dv.OpenTabDto>? tabs;

  /// Someone there has to say yes before they show.
  final bool asks;

  /// They are being asked for now, on the user's own wish.
  final bool busy;

  /// Why they can't be shown, when the user asked to see them.
  final String? problem;
}

/// The user's other computers, signed in to the same account, and the
/// terminals they have open on this one.
class DevicesModel extends ValueNotifier<dv.DevicesDto?> {
  DevicesModel() : super(null);

  /// The other computers, by name.
  List<dv.DeviceDto> get others => value?.others ?? const [];

  /// Terminals other computers have open here now.
  List<dv.VisitDto> get visits => value?.visits ?? const [];

  /// Whether other computers may open terminals here.
  bool get allowed => value?.allowed ?? false;

  /// The computer that joined one of these terminals, by its name.
  String? inTab(Iterable<TermController> panes) {
    for (final visit in visits) {
      if (visit.tab != null && panes.any((pane) => pane.id == visit.tab)) return visit.device;
    }
    return null;
  }

  // ---- the terminals open on other computers

  /// What each of them has open, by its id.
  final open = ValueNotifier<Map<String, OpenThere>>(const {});
  final _looking = <String>{};

  void _saw(String id, OpenThere there) => open.value = {...open.value, id: there};

  /// Looks what every computer has open, bothering no one there. One that
  /// can't be reached shows as it did.
  void lookAll() {
    for (final device in others) {
      unawaited(look(device.id));
    }
  }

  /// Looks what one computer has open. With [ask], someone there may have to
  /// say yes first, and it says so here when that fails.
  Future<void> look(String id, {bool ask = false}) async {
    if (ask ? (open.value[id]?.busy ?? false) : !_looking.add(id)) return;
    if (ask) _saw(id, const OpenThere(asks: true, busy: true));
    try {
      final there = await dv.devicesOpenTabs(id: id, ask: ask);
      // Answers to quiet looks come while someone there is still thinking.
      if (!ask && (open.value[id]?.busy ?? false)) return;
      _saw(id, OpenThere(tabs: there.asks ? null : there.tabs, asks: there.asks));
    } on Object catch (e) {
      if (ask) {
        _saw(id, OpenThere(asks: true, problem: e is ApiError ? e.message : '$e'));
      } else if (!(open.value[id]?.busy ?? false)) {
        // Closed there, or out of reach: what it had open is not known now.
        open.value = {...open.value}..remove(id);
      }
    } finally {
      if (!ask) _looking.remove(id);
    }
  }

  /// What is known now, without asking the account.
  void read() {
    try {
      value = dv.devicesNow();
    } on Object {
      // Not started yet.
    }
  }

  /// Reads the account's list again and writes this computer into it. It
  /// needs the vault open.
  Future<void> refresh() async {
    try {
      value = await dv.devicesRefresh();
    } on Object {
      read();
    }
  }

  Future<void> allow(bool on) async {
    await dv.devicesAllow(allow: on);
    read();
  }

  void forget(String id) {
    dv.devicesForget(id: id);
    read();
  }

  void endVisit(int id) => dv.devicesEndVisit(id: id);
}

/// When another computer last ran Somme, in words.
String seenWhen(int seconds) {
  if (seconds <= 0) return 'Not seen yet';
  final ago = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(seconds * 1000));
  if (ago.inMinutes < 2) return 'Seen just now';
  if (ago.inHours < 1) return 'Seen ${ago.inMinutes} min ago';
  if (ago.inDays < 1) return 'Seen ${ago.inHours} h ago';
  if (ago.inDays < 2) return 'Seen yesterday';
  return 'Seen ${ago.inDays} days ago';
}

/// A computer's system, in words.
String systemName(String os) => switch (os) {
  'macos' => 'Mac',
  'windows' => 'Windows',
  'linux' => 'Linux',
  'ios' || 'android' => 'Phone',
  _ => 'Computer',
};
