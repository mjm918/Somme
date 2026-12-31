import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/core.dart';
import '../src/rust/api/alerts.dart' as rs;
import 'system.dart';

/// Alerts from the user's computers while Somme is put away: which ones, and
/// whether this phone gets them.
class Alerts extends ChangeNotifier {
  /// Apple does not let Somme send alerts yet: push is not turned on for the
  /// app, and Somme's server has no key for it. Nobody is offered them until
  /// both are there. Tests try them all the same.
  static const _ready = false;

  /// Android takes them from Google only, which Somme does not talk to yet.
  bool get can => (_ready || core.testing) && defaultTargetPlatform == TargetPlatform.iOS && (core.account.value?.signedIn ?? false);

  bool get on => can && phoneChoices.alerts.any;

  /// Why none come though they are on.
  String? get problem => _problem;
  String? _problem;

  /// Its owner said no to the phone, and only its settings change that.
  bool get denied => _denied;
  bool _denied = false;

  static const _off = 'Alerts for Somme are off in this phone’s settings.';

  /// Changes which alerts come. The first time the phone asks its owner.
  Future<void> choose(AlertChoices choices) async {
    final before = phoneChoices.alerts;
    phoneChoices.alerts = choices;
    if (choices.any) {
      if (await _tell(ask: true) || _denied) return;
      // Nothing came of it, so the switch goes back.
      final why = _problem;
      _problem = null;
      phoneChoices.alerts = before;
      return core.notes.show(why ?? 'That did not work.', bad: true);
    }
    _problem = null;
    _denied = false;
    notifyListeners();
    try {
      if (phoneChoices.alertsAt case final token?) await rs.alertsOff(token: token);
      phoneChoices.alertsAt = null;
      unawaited(PhoneSystem.stopAlerts());
    } on Object catch (e) {
      phoneChoices.alerts = before;
      core.notes.show(sayError(e), bad: true);
    }
  }

  /// Somme opened: the phone's address for alerts may be another one now, and
  /// its owner may have changed their mind in the phone's settings.
  Future<void> renew() async {
    if (on) await _tell(ask: false);
  }

  /// The account left this phone, and its alerts with it. Which ones came
  /// stays, for the next time someone signs in.
  void forget() {
    _round++;
    _problem = null;
    _denied = false;
    tapped.value = null;
    phoneChoices.alertsAt = null;
    unawaited(PhoneSystem.stopAlerts());
    notifyListeners();
  }

  int _round = 0;

  /// Tells Somme's server where this phone gets alerts. False when that did
  /// not work.
  Future<bool> _tell({required bool ask}) async {
    final round = ++_round;
    String? problem;
    var denied = false;
    switch (await PhoneSystem.alerts(ask: ask)) {
      case (:final String token, :final trial, why: _):
        final choices = phoneChoices.alerts;
        try {
          await rs.alertsOn(token: token, trial: trial, asks: choices.asks, fails: choices.fails, endsAfter: choices.ends ? choices.after * 60 : null);
          phoneChoices.alertsAt = token;
        } on Object catch (e) {
          problem = sayError(e);
        }
      case (token: null, trial: _, why: 'denied' || 'unasked'):
        problem = _off;
        denied = true;
      default:
        problem = 'This phone can’t get alerts right now.';
    }
    // A newer choice is on its way and says how it went.
    if (round != _round) return true;
    _problem = problem;
    _denied = denied;
    notifyListeners();
    return problem == null;
  }

  /// The alert that was tapped, until what it is about shows.
  final tapped = ValueNotifier<({String about, String on})?>(null);

  Future<void> look() async {
    if (await PhoneSystem.tappedAlert() case final alert?) tapped.value = alert;
  }
}

final alerts = Alerts();
