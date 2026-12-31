import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/devices.dart' as dv;
import '../theme/app_themes.dart';
import 'activity.dart';
import 'alerts.dart';
import 'computers.dart';
import 'icons.dart';
import 'look.dart';
import 'parts.dart';
import 'system.dart';
import 'way_in.dart' show computerIcon, signInOnPhone, signingIn;

/// Who is signed in, and what holds for this phone.
class PhoneSettings extends StatefulWidget {
  const PhoneSettings({super.key});

  @override
  State<PhoneSettings> createState() => _PhoneSettingsState();
}

class _PhoneSettingsState extends State<PhoneSettings> {
  Biometry _biometry = Biometry.none;

  @override
  void initState() {
    super.initState();
    unawaited(
      PhoneSystem.biometry().then((has) {
        if (mounted) setState(() => _biometry = has);
      }),
    );
  }

  /// The vault's key goes to the phone's own safe, or leaves it. Either
  /// needs the master password.
  Future<void> _openWith(bool on) async {
    final password = await askText(
      context,
      title: on ? 'Open with ${_biometry.label}' : 'Ask for the password each time',
      text: 'Type your master password once more.',
      yes: on ? 'Turn On' : 'Turn Off ${_biometry.label}',
      hint: 'Master password',
      secret: true,
    );
    if (password == null || password.isEmpty) return;
    final failed = await core.vault.unlock(password, remember: on);
    if (failed != null) return core.notes.show(failed, bad: true);
    phoneChoices.opensWithOwner = on;
  }

  Future<void> _signOut() async {
    final yes = await showSheetOf<bool>(context, (context) {
      final l = Look.of(context);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Sign out on this phone?',
            textAlign: TextAlign.center,
            style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
          ),
          const SizedBox(height: 6),
          Text(
            'Your terminals here close. What runs on your computers goes on, and your servers stay in your account.',
            textAlign: TextAlign.center,
            style: sys(16, l.t2, line: 21),
          ),
          const SizedBox(height: 14),
          SolidButton('Sign Out', main: true, onTap: () => Navigator.of(context).pop(true)),
          const SizedBox(height: 8),
          SolidButton('Stay Signed In', onTap: () => Navigator.of(context).pop(false)),
        ],
      );
    });
    if (yes != true) return;
    try {
      core.account.value = await data.signOut();
      await core.vault.lock();
    } on Object catch (e) {
      core.notes.show('Could not sign out: ${sayError(e)}', bad: true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([core.account, core.sync, core.devices, core.settings, signingIn, phoneChoices, activity, computers, alerts]),
    builder: (context, _) {
      final l = Look.of(context);
      final account = core.account.value;
      final signedIn = account?.signedIn ?? false;
      final sync = core.sync.value;
      return PhonePage(
        title: 'You',
        children: [
          RowCard([
            if (signedIn)
              ListRow(
                icon: PhIcon.githubLogo,
                title: account!.name ?? account.login ?? 'Signed in',
                sub: sync?.lastError ?? (sync?.syncing ?? false ? 'Syncing now' : 'Signed in as ${account.login ?? ''}'),
                subLines: 3,
              )
            else
              ListRow(
                icon: PhIcon.githubLogo,
                title: 'Sign in with GitHub',
                sub: 'To see the terminals on your computers',
                end: signingIn.value ? const Spinner() : null,
                chevron: !signingIn.value,
                onTap: signInOnPhone,
              ),
          ]),
          if (computers.all.isNotEmpty)
            Part(
              'Your computers',
              RowCard([
                for (final device in computers.all)
                  ListRow(icon: computerIcon(device.name), title: device.name, sub: _stateOf(device), subLines: 2, onTap: _onComputer(device)),
              ]),
            ),
          if (alerts.can) const _TellMe(),
          Part('Terminals', RowCard([_TextSize(), _ThemeRow('Colors in the dark', dark: true), _ThemeRow('Colors in the light', dark: false)])),
          Part(
            'This phone',
            RowCard([
              if (_biometry != Biometry.none) SwitchRow('Open with ${_biometry.label}', on: phoneChoices.opensWithOwner, onChanged: _openWith),
              PickRow<int>(
                'Lock after',
                value: phoneChoices.lockAfter,
                choices: const [
                  (1, '1 minute', PhIcon.lockKey),
                  (5, '5 minutes', PhIcon.lockKey),
                  (15, '15 minutes', PhIcon.lockKey),
                  (60, '1 hour', PhIcon.lockKey),
                ],
                onPick: (minutes) => phoneChoices.lockAfter = minutes,
              ),
              ListRow(icon: PhIcon.lockKey, title: 'Lock Now', onTap: () => unawaited(core.vault.rest())),
              if (signedIn) ListRow(icon: PhIcon.signOut, title: 'Sign Out', onTap: () => unawaited(_signOut())),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              'Somme ${core.info.version}. Your computers know this phone as “${core.devices.value?.thisName ?? 'Phone'}”.',
              style: sys(14, l.t2, line: 19),
            ),
          ),
        ],
      );
    },
  );

  static String _stateOf(dv.DeviceDto device) {
    final there = computers.of(device.id);
    if (there.asking) return 'It shows the question now';
    if (activity.open.any((one) => one.id == device.id)) return 'Connected';
    if (activity.wanting.any((one) => one.id == device.id) || there.asks) return 'Wants your yes. Tap to ask, and say Always there';
    if (there.tabs != null) return 'Connected';
    return there.looking ? 'Looking for it' : 'Off, or out of reach';
  }

  VoidCallback? _onComputer(dv.DeviceDto device) {
    final there = computers.of(device.id);
    if (there.asking || activity.open.any((one) => one.id == device.id)) return null;
    final asks = there.asks || activity.wanting.any((one) => one.id == device.id);
    return () async {
      await computers.look(device.id, ask: asks);
      activity.again(device);
    };
  }
}

/// The size of letters in terminals. Two fingers on a terminal change it
/// too.
class _TextSize extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final size = phoneChoices.textSize;
    Widget step(PhIcon icon, String says, double by) => Tap(
      label: says,
      onTap: size + by < PhoneChoices.smallest || size + by > PhoneChoices.biggest ? null : () => phoneChoices.textSize = size + by,
      child: Container(
        width: 44,
        height: 36,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: l.fill,
          shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Ph(icon, size: 18, color: l.tx),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 10, 6),
      child: Row(
        children: [
          Expanded(child: Text('Text size', style: sys(17, l.tx, line: 22))),
          step(PhIcon.minus, 'Smaller text', -.5),
          SizedBox(
            width: 52,
            child: Text(size == size.roundToDouble() ? '${size.round()}' : '$size', textAlign: TextAlign.center, style: sys(17, l.t2, line: 22)),
          ),
          step(PhIcon.plus, 'Bigger text', .5),
        ],
      ),
    );
  }
}

class _ThemeRow extends StatelessWidget {
  const _ThemeRow(this.label, {required this.dark});
  final String label;
  final bool dark;

  @override
  Widget build(BuildContext context) => ListRow(
    lead: ThemeChip(_themeNow(dark)),
    title: label,
    sub: phoneChoices.theme(dark: dark) == null ? '${_themeNow(dark).name}, as in your account' : _themeNow(dark).name,
    chevron: true,
    onTap: () => unawaited(Navigator.of(context).push(pageOf<void>((_) => _ThemesPage(dark: dark)))),
  );
}

AppTheme _ofAccount(bool dark) => appThemeNamed(core.settings.text(dark ? 'darkTheme' : 'lightTheme'), dark: dark, looks: core.settings.lookThemes);

AppTheme _themeNow(bool dark) => switch (phoneChoices.theme(dark: dark)) {
  final name? => appThemeNamed(name, dark: dark, looks: core.settings.lookThemes),
  null => _ofAccount(dark),
};

/// A theme as a small piece of a terminal.
class ThemeChip extends StatelessWidget {
  const ThemeChip(this.theme, {super.key});
  final AppTheme theme;

  @override
  Widget build(BuildContext context) {
    Widget line(double width, Color color) => Container(
      width: width,
      height: 3,
      margin: const EdgeInsets.only(bottom: 3),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(1.5)),
    );
    return Container(
      width: 36,
      height: 36,
      padding: const EdgeInsets.fromLTRB(6, 7, 0, 0),
      decoration: ShapeDecoration(
        color: theme.background,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Look.of(context).rim, width: .5),
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [line(10, theme.green), line(18, theme.foreground), line(14, theme.blue)]),
    );
  }
}

/// The themes for the dark or for the light.
class _ThemesPage extends StatelessWidget {
  const _ThemesPage({required this.dark});
  final bool dark;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([phoneChoices, core.settings]),
    builder: (context, _) {
      final l = Look.of(context);
      final now = phoneChoices.theme(dark: dark);
      Widget row(AppTheme theme, String title, String? sub, String? name) => ListRow(
        lead: ThemeChip(theme),
        title: title,
        sub: sub,
        end: now == name ? Ph(PhIcon.check, size: 18, color: l.blue) : null,
        onTap: () => phoneChoices.setTheme(name, dark: dark),
      );
      return PhonePage(
        title: dark ? 'Colors in the dark' : 'Colors in the light',
        children: [
          RowCard([row(_ofAccount(dark), 'As in your account', _ofAccount(dark).name, null)]),
          RowCard([
            for (final theme in [...appThemes, ...core.settings.lookThemes])
              if (theme.dark == dark) row(theme, theme.name, null, theme.name),
          ]),
        ],
      );
    },
  );
}

/// Which alerts come while Somme is closed.
class _TellMe extends StatelessWidget {
  const _TellMe();

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Listenable.merge([phoneChoices, alerts]), builder: (context, _) => _rows(context));

  Widget _rows(BuildContext context) {
    final l = Look.of(context), choices = phoneChoices.alerts;
    void choose(AlertChoices to) => unawaited(alerts.choose(to));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Part(
          'Tell me when',
          RowCard([
            SwitchRow(
              'Something needs a yes',
              on: choices.asks,
              onChanged: (on) => choose(choices.but(asks: on)),
            ),
            SwitchRow(
              'A run fails',
              on: choices.fails,
              onChanged: (on) => choose(choices.but(fails: on)),
            ),
            SwitchRow(
              'A long command ends',
              on: choices.ends,
              onChanged: (on) => choose(choices.but(ends: on)),
            ),
            if (choices.ends)
              PickRow<int>(
                'Long is',
                value: choices.after,
                choices: const [
                  (1, '1 minute or more', PhIcon.clock),
                  (5, '5 minutes or more', PhIcon.clock),
                  (15, '15 minutes or more', PhIcon.clock),
                  (60, '1 hour or more', PhIcon.clock),
                ],
                onPick: (minutes) => choose(choices.but(after: minutes)),
              ),
            if (alerts.on && alerts.denied)
              ListRow(
                icon: PhIcon.bell,
                title: 'Allow Alerts in Settings',
                sub: alerts.problem,
                subLines: 2,
                chevron: true,
                onTap: () => unawaited(PhoneSystem.alertSettings()),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
          child: Text(
            alerts.on && !alerts.denied && alerts.problem != null
                ? 'No alerts come now: ${alerts.problem}'
                : 'They come when Somme is closed and nobody is at the computer. They never show a command.',
            style: sys(14, l.t2, line: 19),
          ),
        ),
      ],
    );
  }
}
