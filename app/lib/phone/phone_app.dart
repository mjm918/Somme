import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show DefaultMaterialLocalizations;
import 'package:url_launcher/url_launcher.dart';

import '../core/core.dart';
import '../features/automations/automations_model.dart';
import '../features/board/board_keep.dart';
import '../theme/app_themes.dart';
import 'activity.dart';
import 'alerts.dart';
import 'computers.dart';
import 'home.dart';
import 'look.dart';
import 'open_terms.dart';
import 'prompts.dart';
import 'system.dart';
import 'way_in.dart';

/// Somme on a phone: the way in, then the terminals.
class PhoneApp extends StatefulWidget {
  const PhoneApp({super.key, this.testDir = ''});

  /// For tests: all data stays in this folder. Empty in the real app.
  final String testDir;

  @override
  State<PhoneApp> createState() => _PhoneAppState();
}

class _PhoneAppState extends State<PhoneApp> with WidgetsBindingObserver {
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // GitHub's page opens inside Somme. With another app in front, the phone
    // would stop Somme, and nothing would wait for GitHub's answer.
    core.openPage = (url) => unawaited(url == null ? closeInAppWebView() : launchUrl(Uri.parse(url), mode: LaunchMode.inAppBrowserView));
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await core.startOnPhone(testDir: widget.testDir.isEmpty ? null : widget.testDir);
      phoneChoices.load();
      if (await PhoneSystem.wallpaper() case final color?) Look.seed = color;
      _themes = (phoneChoices.theme(dark: true), phoneChoices.theme(dark: false));
      _syncLook();
      core.settings.addListener(_syncLook);
      phoneChoices.addListener(_choicesChanged);
      core.vault.addListener(_vaultChanged);
      core.library.addListener(_dataChanged);
      core.devices.addListener(activity.listed);
      PhoneSystem.onAlertTapped(() => unawaited(alerts.look()));
      unawaited(alerts.look());
      unawaited(PhoneSystem.clearAlerts());
      if (mounted) setState(() => _ready = true);
      // Someone who was here before gets asked for their face at once.
      if (knownHere) unawaited(core.vault.open());
    } on Object catch (e) {
      if (mounted) setState(() => _error = sayError(e));
    }
  }

  /// Terminals take the colours the account's settings name for the light or
  /// the dark, whichever the phone is in.
  void _syncLook() {
    final dark = WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
    final settings = core.settings;
    final named = phoneChoices.theme(dark: dark) ?? settings.text(dark ? 'darkTheme' : 'lightTheme');
    final theme = appThemeNamed(named, dark: dark, looks: settings.lookThemes);
    core.look.use(theme, settings);
    for (final term in openTerms.all) {
      term.lookChanged();
    }
  }

  (String?, String?) _themes = (null, null);

  void _choicesChanged() {
    final themes = (phoneChoices.theme(dark: true), phoneChoices.theme(dark: false));
    if (themes == _themes) return;
    _themes = themes;
    _syncLook();
  }

  @override
  void didChangePlatformBrightness() {
    if (_ready) _syncLook();
  }

  DateTime? _away;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_ready) return;
    if (state == AppLifecycleState.paused) {
      _away ??= DateTime.now();
      PhoneSystem.forgetOwner();
      unawaited(keptBoards.flush());
      openTerms.away();
      activity.away();
    }
    if (state == AppLifecycleState.resumed) unawaited(_back());
  }

  Future<void> _back() async {
    final away = _away;
    _away = null;
    if (away == null) return;
    cameBack = DateTime.now();
    unawaited(PhoneSystem.clearAlerts());
    final long = core.vault.unlocked && DateTime.now().difference(away) >= Duration(minutes: phoneChoices.lockAfter);
    if (long) {
      await core.vault.rest();
      await core.vault.wake();
    }
    if (!core.vault.unlocked) return;
    unawaited(computers.lookAll());
    unawaited(alerts.renew());
    activity.back();
    // After a long time the vault opened anew just now, which did this.
    if (!long) openTerms.back();
  }

  /// What the account holds was read again.
  void _dataChanged() {
    openTerms.bringBack();
    if (core.vault.unlocked) unawaited(automations.reload());
  }

  /// The vault opened: terminals that were lost meanwhile can be found.
  void _vaultChanged() {
    final open = core.vault.unlocked;
    if (open && !_wasOpen) {
      openTerms.back();
      activity.start();
      unawaited(alerts.renew());
    }
    _wasOpen = open;
  }

  bool _wasOpen = false;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    core.settings.removeListener(_syncLook);
    phoneChoices.removeListener(_choicesChanged);
    core.vault.removeListener(_vaultChanged);
    core.library.removeListener(_dataChanged);
    core.devices.removeListener(activity.listed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CupertinoApp(
    title: 'Somme',
    debugShowCheckedModeBanner: false,
    navigatorKey: navKey,
    localizationsDelegates: const [DefaultMaterialLocalizations.delegate],
    // Text follows the size set on the phone, up to where rows still fit.
    builder: (context, child) => MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: child!),
    home: _ready || _error != null ? _Gate(error: _error) : const Ground(child: SizedBox.expand()),
  );
}

/// Someone set Somme up on this phone before.
bool get knownHere => (core.account.value?.signedIn ?? false) || phoneChoices.noAccount;

/// The way in lies over the app until the vault is open. The app under it
/// stays as it was, so a phone that locked comes back to the same place.
class _Gate extends StatefulWidget {
  const _Gate({this.error});
  final String? error;

  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  final _home = GlobalKey<NavigatorState>();
  bool _opened = false;

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    if (error != null) return ProblemPage(error);
    return ListenableBuilder(
      listenable: Listenable.merge([core.vault, core.account, core.sync, phoneChoices, core.devices]),
      builder: (context, _) {
        final open = knownHere && core.vault.unlocked;
        if (open) _opened = true;
        // Signed out: what was open belongs to the account that left.
        if (!knownHere && _opened) {
          _opened = false;
          scheduleMicrotask(() {
            openTerms.forget();
            computers.forget();
            activity.forget();
            alerts.forget();
          });
        }
        final way = open ? (phoneChoices.askedComputers || computers.all.isEmpty ? null : const AskComputersPage(key: ValueKey('ask'))) : wayIn();
        return Stack(
          fit: StackFit.expand,
          children: [
            if (_opened)
              ExcludeFocus(
                excluding: way != null,
                child: ExcludeSemantics(
                  excluding: way != null,
                  child: Navigator(key: _home, onGenerateRoute: (_) => pageOf<void>((_) => const PhoneHome())),
                ),
              ),
            AnimatedSwitcher(
              duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 320),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (now, before) => Stack(fit: StackFit.expand, children: [...before, ?now]),
              child: way ?? const IgnorePointer(key: ValueKey('none'), child: SizedBox.expand()),
            ),
            if (open) const PromptSheets(),
            const Toasts(),
          ],
        );
      },
    );
  }
}
