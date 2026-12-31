import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/core.dart';
import '../features/automations/automations_model.dart' show Run;
import '../src/rust/api/devices.dart' as dv;
import '../src/rust/api/news.dart' as nw;
import 'computers.dart';

/// Something on a computer that waits for the user's yes.
@immutable
class Asked {
  const Asked._(this.on, this._j);
  final dv.DeviceDto on;
  final Map<String, dynamic> _j;

  int get id => (_j['id'] as num).toInt();

  /// Who wants it, and where it would run.
  String get who => _j['who'] as String? ?? '';
  String get host => _j['host'] as String? ?? '';
  String get script => _j['script'] as String? ?? '';
  String get reason => _j['reason'] as String? ?? '';

  /// A step's own question, in place of the usual one.
  String? get question => _j['question'] as String?;
  List<String> get secrets => [for (final name in (_j['secrets'] as List?) ?? const []) '$name'];
  String? get secretsFrom => _j['secrets_from'] as String?;
  int get since => (_j['since'] as num?)?.toInt() ?? 0;

  /// It is too long to come here whole, so only a no can be said here.
  bool get cut => _j['cut'] == true;

  bool same(Asked other) => other.id == id && other.on.id == on.id;
}

/// A run of an automation, and the computer it is on.
typedef RunThere = ({dv.DeviceDto on, String name, Run run});

/// What one computer said last.
class _Look {
  _Look(this.device);
  final dv.DeviceDto device;
  StreamSubscription<nw.NewsEvent>? events;
  List<Asked> asks = const [];
  List<RunThere> runs = const [];

  /// The person there has to say Always first.
  bool wants = false;
  bool open = false;
  String? problem;
  Timer? again;
  int tries = 0;

  /// What was said to it and has no answer yet, oldest first.
  final said = <Completer<String?>>[];

  void end() {
    again?.cancel();
    again = null;
    if (events != null) {
      unawaited(events!.cancel());
      events = null;
      nw.newsStop(device: device.id);
    }
    open = false;
    for (final one in said) {
      one.complete('The link to ${device.name} was lost.');
    }
    said.clear();
  }
}

/// What goes on at the user's computers: what waits for a yes, and what
/// their automations do. Each computer tells it while Somme is in front.
class Activity extends ChangeNotifier {
  final _looks = <String, _Look>{};
  bool _on = false;

  /// What waits, oldest first.
  List<Asked> get asks => [for (final look in _looks.values) ...look.asks]..sort((a, b) => a.since.compareTo(b.since));

  List<RunThere> get _runs => [for (final look in _looks.values) ...look.runs]..sort((a, b) => b.run.started.compareTo(a.run.started));
  List<RunThere> get running => [..._runs.where((one) => one.run.live)];
  List<RunThere> get ended => [..._runs.where((one) => !one.run.live && one.run.started > 0)];

  /// The computers that tell, and those that want a yes first.
  List<dv.DeviceDto> get open => [
    for (final look in _looks.values)
      if (look.open) look.device,
  ];
  List<dv.DeviceDto> get wanting => [
    for (final look in _looks.values)
      if (look.wants) look.device,
  ];

  /// Those that hung up at the question. Somme there does not know it yet.
  List<dv.DeviceDto> get older => [
    for (final look in _looks.values)
      if (!look.open && !look.wants && (look.problem?.contains('older') ?? false)) look.device,
  ];

  RunThere? run(String device, String id) => _looks[device]?.runs.where((one) => one.run.id == id).firstOrNull;

  /// Looks at every computer, from now on.
  void start() {
    _on = true;
    _follow();
  }

  /// The account's computers changed, or the phone came back.
  void _follow() {
    if (!_on || !core.vault.unlocked) return;
    final now = {for (final device in computers.all) device.id: device};
    _looks.removeWhere((id, look) {
      if (now.containsKey(id)) return false;
      look.end();
      return true;
    });
    for (final device in now.values) {
      final look = _looks[device.id];
      if (look == null || (look.events == null && look.again == null)) _look(_looks[device.id] = look ?? _Look(device));
    }
    notifyListeners();
  }

  void listed() => _follow();

  void _look(_Look look) {
    look.again?.cancel();
    look.again = null;
    look.events = nw.newsWatch(device: look.device.id).listen((event) => _told(look, event), onError: (Object e) => _lost(look, sayError(e)));
  }

  /// Looks at one again now, as its owner says it is allowed there.
  void again(dv.DeviceDto device) {
    final look = _looks[device.id];
    if (look == null) return _follow();
    look
      ..end()
      ..tries = 0;
    _look(look);
  }

  void _told(_Look look, nw.NewsEvent event) {
    switch (event) {
      case nw.NewsEvent_News(:final json):
        final news = jsonDecode(json) as Map<String, dynamic>;
        look
          ..open = true
          ..wants = false
          ..problem = null
          ..tries = 0
          ..asks = [for (final one in (news['asks'] as List?) ?? const []) Asked._(look.device, one as Map<String, dynamic>)]
          ..runs = [
            for (final one in (news['runs'] as List?) ?? const [])
              if (one case {'head': {'automation_name': final String name}}) (on: look.device, name: name, run: Run(one as Map<String, dynamic>)),
          ];
        notifyListeners();
      case nw.NewsEvent_Done(:final why):
        if (look.said.isNotEmpty) look.said.removeAt(0).complete(why);
      case nw.NewsEvent_Asks():
        look
          ..end()
          ..wants = true;
        notifyListeners();
      case nw.NewsEvent_Gone(:final why):
        _lost(look, why);
    }
  }

  /// One that is off or far away is tried again, less and less often.
  void _lost(_Look look, String? why) {
    look
      ..end()
      ..problem = why
      ..asks = const [];
    notifyListeners();
    if (!_on || _looks[look.device.id] != look) return;
    final wait = const [2, 5, 15, 40, 90][look.tries.clamp(0, 4)];
    look.tries++;
    look.again = Timer(Duration(seconds: wait), () {
      if (_on) _look(look);
    });
  }

  /// Somme was put away: the phone cuts the links anyway.
  void away() {
    _on = false;
    for (final look in _looks.values) {
      look.end();
    }
  }

  void back() {
    _on = true;
    for (final look in _looks.values) {
      look
        ..end()
        ..tries = 0;
    }
    _follow();
  }

  /// The vault shut: what was seen is not for whoever holds the phone now.
  void forget() {
    away();
    _looks.clear();
    notifyListeners();
  }

  /// For tests: a computer that is not there, and what is said to it.
  @visibleForTesting
  void pretend(dv.DeviceDto device, nw.NewsEvent event) => _told(_looks[device.id] ??= _Look(device), event);

  @visibleForTesting
  void Function(String device, String what) send = (device, what) => nw.newsSay(device: device, what: what);

  /// Says something to a computer. Gives why it was not done, or null.
  Future<String?> _say(String device, Map<String, Object> what) async {
    final look = _looks[device];
    if (look == null || !look.open) return 'There is no link to that computer now.';
    final done = Completer<String?>();
    look.said.add(done);
    try {
      send(device, jsonEncode(what));
    } on Object catch (e) {
      look.said.remove(done);
      return sayError(e);
    }
    return done.future.timeout(const Duration(seconds: 15), onTimeout: () => 'It did not answer in time.');
  }

  Future<String?> answer(Asked asked, {required bool allow}) => _say(asked.on.id, {'say': 'answer', 'id': asked.id, 'allow': allow});
  Future<String?> begin(String device, String automation) => _say(device, {'say': 'start', 'automation': automation});
  Future<String?> stop(RunThere one) => _say(one.on.id, {'say': 'stop', 'run': one.run.id});
}

final activity = Activity();
