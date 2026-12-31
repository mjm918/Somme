import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/core.dart';
import '../features/terminal/term_controller.dart';
import '../src/rust/api/app.dart' show ApiError;
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/terminal.dart' as rs;
import 'system.dart';

extension Busy on TermController {
  /// Something runs in it, so what is typed goes there and not to the shell's
  /// next command. A shell that does not tell its commands apart is always so.
  bool get busy {
    final f = frame;
    return f != null && f.status == rs.StatusKind.connected && !f.atPrompt && !f.waiting;
  }

  /// Its connection is gone, and its shell goes on over there.
  bool get finding => frame?.finding ?? false;
}

/// How often one was looked for already, and when it is again.
class _Find {
  int tries = 0;
  Timer? next;
}

/// The terminals this phone has open: on a server, on one of the user's
/// computers, or one that is open there and was joined.
///
/// The phone stops Somme while it is put away, so its connections end. Those
/// on a computer go on there and are joined again. Those a server holds are
/// found again, also after Somme itself was ended: they are written down.
class OpenTerms extends ChangeNotifier {
  final List<TermController> all = [];

  /// The one that joined this tab of that computer, if there is one.
  TermController? joined(String device, int tab) {
    for (final term in all) {
      if (term.deviceId == device && term.joinedTab == tab) return term;
    }
    return null;
  }

  /// Those on this computer, joined ones too.
  List<TermController> on(String device) => [
    for (final term in all)
      if (term.deviceId == device) term,
  ];

  List<TermController> get onServers => [
    for (final term in all)
      if (term.hostId != null || term.replay) term,
  ];

  List<TermController> onHost(String host) => [
    for (final term in all)
      if (term.hostId == host) term,
  ];

  TermController add(TermController term) {
    core.register(term);
    all.insert(0, term);
    void changed() => _termChanged(term);
    _listeners[term.id] = changed;
    term.addListener(changed);
    term.changed();
    notifyListeners();
    return term;
  }

  final _listeners = <int, VoidCallback>{};

  TermController join(String device, String name, int tab) => joined(device, tab) ?? add(core.work.joinedPane(device, name, tab));
  TermController openOn(String device, String name) => add(core.work.devicePane(device, name));
  TermController openHost(data.HostDto host) => add(core.work.hostPane(host));

  void close(TermController term) {
    if (!all.remove(term)) return;
    // Without a connection nothing can tell the server now. It is told later.
    final kept = _kept[term.id];
    if (kept != null && term.finding) {
      phoneChoices.toEnd = [...phoneChoices.toEnd, HeldTerm(term.hostId!, term.label, kept)];
      unawaited(_endLater());
    }
    term.removeListener(_listeners.remove(term.id)!);
    _finds.remove(term.id)?.next?.cancel();
    _seen.remove(term.id);
    _kept.remove(term.id);
    _writeDown();
    core.forget(term.id);
    rs.termClose(id: term.id);
    // Pages that still slide away may look at it once more.
    Future.delayed(const Duration(seconds: 1), term.dispose);
    notifyListeners();
  }

  // ------------------------------------------------------------ finding again

  final _finds = <int, _Find>{};
  static const _waits = [0, 1, 2, 4, 8, 15];

  /// Somme is in front.
  bool _here = true;

  void _termChanged(TermController term) {
    notifyListeners();
    final f = term.frame;
    if (f == null) return;
    if (!f.finding) {
      // Found, or it ended there.
      _finds.remove(term.id)?.next?.cancel();
    } else if (f.status != rs.StatusKind.connecting) {
      _findSoon(term);
    }
    final seen = (f.status, f.held);
    if (term.hostId == null || _seen[term.id] == seen) return;
    _seen[term.id] = seen;
    final kept = rs.termKept(id: term.id);
    if (_kept[term.id] == kept) return;
    kept == null ? _kept.remove(term.id) : _kept[term.id] = kept;
    _writeDown();
  }

  void _findSoon(TermController term) {
    final find = _finds[term.id] ??= _Find();
    if (find.next != null || !_here || !core.vault.unlocked) return;
    find.next = Timer(Duration(seconds: _waits[find.tries.clamp(0, _waits.length - 1)]), () {
      find.next = null;
      find.tries++;
      rs.termReconnect(id: term.id);
    });
  }

  /// Looks for one at once, as someone asked for it.
  void findNow(TermController term) {
    _finds.remove(term.id)?.next?.cancel();
    rs.termReconnect(id: term.id);
  }

  /// Somme is put away: nothing is looked for until it is back.
  void away() {
    _here = false;
    for (final find in _finds.values) {
      find.next?.cancel();
      find.next = null;
    }
  }

  /// Somme is back in front, or its vault is open again.
  void back() {
    _here = true;
    if (!core.vault.unlocked) return;
    for (final term in all) {
      final f = term.frame;
      if (f == null) continue;
      if (f.finding) {
        // A try from before may still wait on a network that is gone.
        findNow(term);
      } else if (term.hostId != null && f.status == rs.StatusKind.connected) {
        rs.termCheck(id: term.id);
      }
    }
    // The links to computers ended while the phone was away. Some say so
    // only now.
    for (final wait in const [0, 1500, 4000, 9000]) {
      Timer(Duration(milliseconds: wait), _joinAgain);
    }
    unawaited(_endLater());
  }

  /// The terminals themselves went on, on their computers.
  void _joinAgain() {
    for (final term in all) {
      final status = term.frame?.status;
      final over = status == rs.StatusKind.closed || status == rs.StatusKind.failed;
      if (over && term.joined && lost(term)) rs.termReconnect(id: term.id);
    }
  }

  /// The link went, rather than the terminal: the core says which.
  static bool lost(TermController term) => term.frame?.statusText?.contains('was lost') ?? false;

  // ---------------------------------------------------- after Somme was ended

  /// The status each was last seen in, and the name its server keeps it by.
  final _seen = <int, (rs.StatusKind, bool)>{};
  final _kept = <int, String>{};
  bool _broughtBack = false;

  /// Writes down which ones can be gone on with, for the next start.
  void _writeDown() {
    if (!_broughtBack) return;
    phoneChoices.held = [
      for (final term in all)
        if (_kept[term.id] case final kept?) HeldTerm(term.hostId!, term.label, kept),
    ];
  }

  /// Once the vault is open and the servers are known, those from the last
  /// time come back.
  void bringBack() {
    if (_broughtBack || !core.vault.unlocked || !core.library.loaded) return;
    _broughtBack = true;
    final known = {for (final host in core.library.hosts) host.id};
    for (final was in phoneChoices.held.reversed) {
      if (!known.contains(was.host)) continue;
      try {
        final term = TermController(
          rs.termResumeSsh(hostId: was.host, label: was.label, kept: was.kept),
          label: was.label,
          local: false,
          hostId: was.host,
        );
        _kept[term.id] = was.kept;
        add(term);
      } on Object {
        // The others may still come back.
      }
    }
    _writeDown();
    unawaited(_endLater());
  }

  /// The account left: the next one to sign in has terminals of its own.
  void forget() {
    for (final term in [...all]) {
      close(term);
    }
    phoneChoices.toEnd = const [];
  }

  bool _ending = false;

  /// Ends the shells that were closed here while there was no way there.
  Future<void> _endLater() async {
    if (_ending) return;
    _ending = true;
    try {
      for (final one in phoneChoices.toEnd) {
        if (!core.vault.unlocked || !_here) return;
        final known = core.library.hosts.any((host) => host.id == one.host);
        try {
          if (known) await rs.termEndHeld(hostId: one.host, kept: one.kept);
        } on ApiError catch (e) {
          // No way there yet: next time. Anything else will not get better.
          if (e.kind == 'connection') continue;
        }
        phoneChoices.toEnd = [...phoneChoices.toEnd.where((other) => other.kept != one.kept)];
      }
    } finally {
      _ending = false;
    }
  }
}

final openTerms = OpenTerms();
