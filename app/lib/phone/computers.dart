import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/core.dart';
import '../src/rust/api/devices.dart' as dv;

/// What this phone knows of the terminals open on one computer.
@immutable
class There {
  const There({this.tabs, this.asks = false, this.asking = false, this.looking = false, this.problem});

  /// Null while they were never seen.
  final List<dv.OpenTabDto>? tabs;

  /// Someone there has to say yes before they show.
  final bool asks;

  /// That computer shows the question now.
  final bool asking;

  /// Being looked at now, with nobody there bothered.
  final bool looking;

  /// Why nothing shows, in the core's words.
  final String? problem;
}

/// The user's computers, and the terminals open on them, for the phone.
class Computers extends ChangeNotifier {
  final _there = <String, There>{};

  /// Looks are numbered. Two can be on their way at once, and the one sent
  /// first may answer last, with a "not yet" from before the yes.
  int _looks = 0;
  final _newest = <String, int>{};

  /// The computers of this account. Its other phones have no terminals.
  List<dv.DeviceDto> get all => [
    for (final device in core.devices.others)
      if (device.os != 'ios' && device.os != 'android') device,
  ];

  There of(String id) => _there[id] ?? const There();

  /// The names terminals have on their computers. Kept, since a joined one
  /// stays open here after its computer stops telling what is open there.
  final _names = <(String, int), String>{};
  String? nameOf(String? id, int? tab) => _names[(id ?? '', tab ?? -1)];

  void _saw(String id, There there) {
    for (final tab in there.tabs ?? const <dv.OpenTabDto>[]) {
      if (tab.name ?? tab.server case final name?) {
        _names[(id, tab.id)] = name;
      } else {
        _names.remove((id, tab.id));
      }
    }
    _there[id] = there;
    notifyListeners();
  }

  /// Looks at one computer. With [ask], the person there gets the question
  /// when they have not said yes to this phone yet.
  Future<void> look(String id, {bool ask = false}) async {
    final was = of(id), look = ++_looks;
    if (was.asking || (was.looking && !ask)) return;
    _saw(id, There(tabs: was.tabs, asks: was.asks || ask, asking: ask, looking: !ask, problem: ask ? null : was.problem));
    try {
      final got = await dv.devicesOpenTabs(id: id, ask: ask);
      if (_late(id, look, ask)) return;
      _saw(id, There(tabs: got.asks ? null : got.tabs, asks: got.asks));
    } on Object catch (e) {
      if (_late(id, look, ask)) return;
      _saw(id, There(asks: ask, problem: sayError(e)));
    }
  }

  /// Whether an answer comes too late to count: a newer one is here, or
  /// someone there is still thinking about the question.
  bool _late(String id, int look, bool ask) {
    if (look < (_newest[id] ?? 0) || (!ask && of(id).asking)) return true;
    _newest[id] = look;
    return false;
  }

  Future<void> lookAll() => Future.wait([for (final device in all) look(device.id)]);

  /// The vault shut: what was seen is not for whoever holds the phone now.
  void forget() {
    _there.clear();
    notifyListeners();
  }
}

final computers = Computers();
