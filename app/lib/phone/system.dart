import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/core.dart';

/// How this phone knows its owner.
enum Biometry {
  face('Face ID', 'Face Unlock'),
  finger('Touch ID', 'Fingerprint'),
  none('', '');

  const Biometry(this._apple, this._android);
  final String _apple, _android;
  String get label => defaultTargetPlatform == TargetPlatform.android ? _android : _apple;
}

/// What only the phone's system can do or tell.
class PhoneSystem {
  PhoneSystem._();
  static const _channel = MethodChannel('somme/phone');

  /// What is set up on this phone, asked anew each time: it can change in
  /// the system's settings while Somme is open.
  static Future<Biometry> biometry() async {
    try {
      return switch (await _channel.invokeMethod<String>('biometry')) {
        'face' => Biometry.face,
        'finger' => Biometry.finger,
        _ => Biometry.none,
      };
    } on Object {
      return Biometry.none;
    }
  }

  /// The colour Android took from the wallpaper. Null where there is none.
  static Future<Color?> wallpaper() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final color = await _channel.invokeMethod<int>('wallpaper');
      return color == null ? null : Color(color);
    } on Object {
      return null;
    }
  }

  static DateTime? _sure;

  /// Makes sure the owner holds the phone, before something that must stay
  /// hidden shows. Once sure, it does not ask again for a minute.
  /// [anew] asks each time: for what does something, not for a look.
  static Future<bool> confirm(String why, {bool anew = false}) async {
    if (core.testing) return true;
    final sure = _sure;
    if (!anew && sure != null && DateTime.now().difference(sure) < const Duration(minutes: 1)) return true;
    try {
      final yes = await _channel.invokeMethod<bool>('confirm', why) ?? false;
      _sure = yes ? DateTime.now() : null;
      return yes;
    } on Object {
      return false;
    }
  }

  /// Where this phone gets alerts, or `why` it gets none: `unasked`,
  /// `denied` or `failed`. With [ask] the phone asks its owner, once.
  static Future<({String? token, bool trial, String? why})> alerts({required bool ask}) async {
    if (core.testing) return testAlerts;
    try {
      final said = await _channel.invokeMapMethod<String, Object>('alerts', ask) ?? const {};
      return (token: said['token'] as String?, trial: said['trial'] == true, why: said['why'] as String?);
    } on Object {
      return (token: null, trial: false, why: 'failed');
    }
  }

  /// What a test's phone says: a real one would ask whoever holds it.
  @visibleForTesting
  static ({String? token, bool trial, String? why}) testAlerts = (token: null, trial: false, why: 'failed');

  /// The alert that was tapped, once.
  static Future<({String about, String on})?> tappedAlert() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return null;
    try {
      return switch (await _channel.invokeMapMethod<String, String>('tappedAlert')) {
        {'about': final about, 'on': final on} => (about: about, on: on),
        _ => null,
      };
    } on Object {
      return null;
    }
  }

  /// Calls [then] when an alert is tapped while Somme runs.
  static void onAlertTapped(void Function() then) => _channel.setMethodCallHandler((call) async {
    if (call.method == 'alertTapped') then();
  });

  /// Takes Somme's alerts off the lock screen.
  static Future<void> clearAlerts() => _just('clearAlerts');

  /// Has the phone take no more alerts for Somme, whoever sends them.
  static Future<void> stopAlerts() => _just('stopAlerts');

  /// Opens the page of the phone's settings that lets Somme alert.
  static Future<void> alertSettings() => _just('alertSettings');

  static Future<void> _just(String what) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await _channel.invokeMethod<void>(what);
    } on Object {
      // Nothing hangs on it.
    }
  }

  /// Asks again from now on, as the phone was put away.
  static void forgetOwner() => _sure = null;
}

/// When Somme last came to the front again. Connections from before that may
/// be gone: the phone cuts them while Somme is put away.
DateTime cameBack = DateTime.fromMillisecondsSinceEpoch(0);

/// A terminal a server holds on to for this phone.
@immutable
class HeldTerm {
  const HeldTerm(this.host, this.label, this.kept);

  /// The saved server, its name, and what the server knows the shell by.
  final String host, label, kept;

  static HeldTerm? _read(Object? json) => switch (json) {
    {'host': final String host, 'label': final String label, 'kept': final String kept} => HeldTerm(host, label, kept),
    _ => null,
  };
  Map<String, String> get _written => {'host': host, 'label': label, 'kept': kept};
}

/// Which alerts come while Somme is put away.
@immutable
class AlertChoices {
  const AlertChoices({this.asks = false, this.fails = false, this.ends = false, this.after = 1});

  /// Something needs a yes, a run fails, a command ends that ran [after]
  /// minutes or more.
  final bool asks, fails, ends;
  final int after;

  bool get any => asks || fails || ends;

  AlertChoices but({bool? asks, bool? fails, bool? ends, int? after}) =>
      AlertChoices(asks: asks ?? this.asks, fails: fails ?? this.fails, ends: ends ?? this.ends, after: after ?? this.after);
}

/// Choices for this phone only. The settings file is not the place for them:
/// that one is the same on all of the account's devices.
class PhoneChoices extends ChangeNotifier {
  Map<String, dynamic> _all = {};

  File get _file => File(p.join(core.info.dataDir, 'phone.json'));

  void load() {
    try {
      _all = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
    } on Object {
      _all = {};
    }
    notifyListeners();
  }

  void _set(String name, Object? value) {
    _all[name] = value;
    notifyListeners();
    try {
      _file.writeAsStringSync(jsonEncode(_all));
    } on Object {
      // It holds until Somme closes.
    }
  }

  /// The size of letters in terminals.
  double get textSize => _all['textSize'] is num ? (_all['textSize'] as num).toDouble().clamp(smallest, biggest) : 12.5;
  set textSize(double size) => _set('textSize', size.clamp(smallest, biggest));
  static const smallest = 8.0, biggest = 22.0;

  /// The colours of terminals in the dark and in the light. Null takes those
  /// the account's settings name, as on the computers.
  String? theme({required bool dark}) => _all[dark ? 'darkTheme' : 'lightTheme'] as String?;
  void setTheme(String? name, {required bool dark}) => _set(dark ? 'darkTheme' : 'lightTheme', name);

  /// The vault opens with a face or a finger too.
  bool get opensWithOwner => _all['opensWithOwner'] == true;
  set opensWithOwner(bool yes) => _set('opensWithOwner', yes);

  /// How many minutes Somme may be out of sight before it wants the owner
  /// again.
  int get lockAfter => _all['lockAfter'] is int ? _all['lockAfter'] as int : 5;
  set lockAfter(int minutes) => _set('lockAfter', minutes);

  /// The user was shown how to say yes on their computers.
  bool get askedComputers => _all['askedComputers'] == true;
  set askedComputers(bool yes) => _set('askedComputers', yes);

  /// The terminals open on servers that hold them, to go on with when Somme
  /// starts again.
  List<HeldTerm> get held => _terms('held');
  set held(List<HeldTerm> terms) => _set('held', [for (final term in terms) term._written]);

  /// Those closed here while there was no way to tell the server.
  List<HeldTerm> get toEnd => _terms('toEnd');
  set toEnd(List<HeldTerm> terms) => _set('toEnd', [for (final term in terms) term._written]);

  List<HeldTerm> _terms(String name) => switch (_all[name]) {
    final List<Object?> all => [for (final one in all) ?HeldTerm._read(one)],
    _ => const [],
  };

  AlertChoices get alerts => switch (_all['alerts']) {
    final Map<String, dynamic> kept => AlertChoices(
      asks: kept['asks'] == true,
      fails: kept['fails'] == true,
      ends: kept['ends'] == true,
      after: kept['after'] is int ? kept['after'] as int : 1,
    ),
    _ => const AlertChoices(),
  };
  set alerts(AlertChoices to) => _set('alerts', {'asks': to.asks, 'fails': to.fails, 'ends': to.ends, 'after': to.after});

  /// What the phone's maker calls Somme on this phone, as Somme's server has
  /// it.
  String? get alertsAt => _all['alertsAt'] as String?;
  set alertsAt(String? token) => _set('alertsAt', token);

  /// The user said whether they want alerts, or put it off.
  bool get offeredAlerts => _all['offeredAlerts'] == true || alerts.any;
  set offeredAlerts(bool yes) => _set('offeredAlerts', yes);

  /// The user wants no account on this phone.
  bool get noAccount => _all['noAccount'] == true;
  set noAccount(bool yes) => _set('noAccount', yes);
}

final phoneChoices = PhoneChoices();
