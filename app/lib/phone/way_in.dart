import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/core.dart';
import '../src/rust/api/app.dart' as api;
import '../src/rust/api/data.dart' as data;
import 'computers.dart';
import 'icons.dart';
import 'look.dart';
import 'phone_app.dart' show knownHere;
import 'system.dart';

/// What stands before the vault now.
Widget wayIn() {
  if (!knownHere) return const WelcomePage(key: ValueKey('welcome'));
  final status = core.vault.status;
  if (status == null) {
    final error = core.vault.error;
    return error == null ? const _Wait(key: ValueKey('wait'), 'Opening') : ProblemPage(key: const ValueKey('problem'), error, onAgain: core.vault.refresh);
  }
  if (status.initialized) return const PasswordPage(key: ValueKey('password'));
  // The account's own vault may still be on its way here. Asking for a new
  // password now would only confuse.
  final sync = core.sync.value;
  if ((core.account.value?.signedIn ?? false) && sync?.lastSyncAt == null) {
    final error = sync?.lastError;
    return error == null
        ? const _Wait(key: ValueKey('sync'), 'Getting your account')
        : ProblemPage(
            key: const ValueKey('syncproblem'),
            error,
            onAgain: () => unawaited(data.syncNow().then((now) => core.sync.value = now, onError: (Object _) => null)),
          );
  }
  return const PasswordPage(key: ValueKey('new'), make: true);
}

/// True while GitHub's page is open or being waited for.
final signingIn = ValueNotifier<bool>(false);

/// Signs in with GitHub, on a page inside Somme.
Future<void> signInOnPhone() async {
  if (signingIn.value) return;
  signingIn.value = true;
  try {
    final account = await data.signInWithGithub();
    try {
      core.sync.value = await data.syncStatus();
    } on Object {
      // The next sync says how it is.
    }
    core.account.value = account;
    await core.vault.refresh();
  } on Object catch (e) {
    unawaited(closeInAppWebView());
    // Cancelled by the user: there is nothing to say.
    if (!(e is api.ApiError && e.kind == 'cancelled')) core.notes.show('Could not sign in: ${sayError(e)}', bad: true);
  }
  signingIn.value = false;
}

/// Somme's own mark.
class SommeIcon extends StatelessWidget {
  const SommeIcon({super.key, this.size = 68});
  final double size;

  static const _svg =
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="100 100 824 824"><defs><linearGradient id="b" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#262c40"/>'
      '<stop offset="1" stop-color="#11131b"/></linearGradient><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#4fd0e0"/>'
      '<stop offset="0.55" stop-color="#4a99ff"/><stop offset="1" stop-color="#8f7bff"/></linearGradient></defs>'
      '<rect x="100" y="100" width="824" height="824" rx="185" fill="url(#b)"/><rect x="101.5" y="101.5" width="821" height="821" rx="183.5" fill="none" stroke="#ffffff" stroke-opacity="0.14" stroke-width="5"/>'
      '<g transform="translate(-24 0)" stroke="url(#g)" stroke-width="64" stroke-linecap="round" stroke-linejoin="round" fill="none"><path d="M318 392 L470 512 L318 632"/>'
      '<path d="M545 595 C575 535 620 535 650 572 S725 609 755 549"/></g></svg>';

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SvgPicture.string(_svg, width: size, height: size),
  );
}

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final safe = MediaQuery.paddingOf(context);
    return Ground(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: (MediaQuery.sizeOf(context).height * .57).clamp(260, 520),
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (box) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, .7, 1],
                colors: [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
              ).createShader(box),
              child: const _Collage(),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: safe.bottom + 4,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: SommeIcon()),
                const SizedBox(height: 14),
                Semantics(
                  header: true,
                  child: Text(
                    'Your terminals,\nwherever you are',
                    textAlign: TextAlign.center,
                    style: sys(32, l.tx, weight: FontWeight.w700, line: 38),
                  ),
                ),
                const SizedBox(height: 8),
                Text('Carry on with what runs on your computers,\nor connect to a server.', textAlign: TextAlign.center, style: sys(17, l.t2, line: 23)),
                const SizedBox(height: 16),
                ValueListenableBuilder(
                  valueListenable: signingIn,
                  builder: (context, busy, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SolidButton(busy ? 'Waiting for GitHub' : 'Continue with GitHub', main: true, busy: busy, icon: PhIcon.githubLogo, onTap: signInOnPhone),
                      const SizedBox(height: 8),
                      busy
                          ? const SolidButton('Cancel', onTap: data.cancelSignIn)
                          : SolidButton(
                              'Use Without an Account',
                              onTap: () {
                                phoneChoices.noAccount = true;
                                unawaited(core.vault.open());
                              },
                            ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Three terminals, lying one over the other.
class _Collage extends StatelessWidget {
  const _Collage();

  static const _d = Color(0xFF8F919A), _w = Color(0xFFFFFFFF), _p = Color(0xFFE9EAEE), _c = Color(0xFF6FD3F2), _g = Color(0xFF7FD88F), _r = Color(0xFFFF7B7E);

  static const _logs = [
    [('journalctl -fu shop-api', _w)],
    [('10:02:11 ', _d), ('GET /products ', _p), ('200', _g)],
    [('10:02:12 ', _d), ('GET /health ', _p), ('200', _g)],
    [('10:02:14 ', _d), ('POST /orders ', _p), ('201', _g)],
    [('10:02:15 ', _d), ('GET /products ', _p), ('200', _g)],
    [('10:02:19 ', _d), ('GET /orders/88 ', _p), ('404', _r)],
    [('10:02:21 ', _d), ('GET /health ', _p), ('200', _g)],
  ];
  static const _web = [
    [('~/web · checkout', _d)],
    [('pnpm dev', _w)],
    [('', _p)],
    [('  VITE', _c), (' v7.2 ready in 412 ms', _p)],
    [('', _p)],
    [('  Local:   ', _p), ('localhost:5173', _c)],
    [('  Network: use --host', _p)],
  ];
  static const _build = [
    [('~/shop-api · main', _d)],
    [('cargo build --release', _w)],
    [('   Compiling serde v1.0.228', _p)],
    [('   Compiling tokio v1.48.0', _p)],
    [('   Compiling sqlx v0.8.6', _p)],
    [('   Compiling api v0.3.0', _p)],
    [('    Building', _c), (' [=======>   ]', _p)],
    [('    212/287: api, sqlx', _p)],
  ];

  Widget _card(
    List<List<(String, Color)>> lines, {
    required double left,
    required double top,
    required double turn,
    required double width,
    Color ground = const Color(0xFF0C0D0F),
    double shows = 1,
  }) => Positioned(
    left: left,
    top: top,
    width: width,
    child: Transform.rotate(
      angle: turn * 3.1416 / 180,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 14),
        decoration: ShapeDecoration(
          color: ground,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(24),
            side: const BorderSide(color: Color(0x33FFFFFF), width: .6),
          ),
          shadows: const [BoxShadow(color: Color(0x80000000), blurRadius: 60, offset: Offset(0, 26))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in lines)
              Text.rich(
                TextSpan(
                  children: [
                    for (final (text, color) in line) TextSpan(text: text.isEmpty ? ' ' : text, style: mono(11, Color.lerp(ground, color, shows)!, line: 17)),
                  ],
                ),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                textScaler: TextScaler.noScaling,
              ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRect(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _card(_logs, left: -46, top: 74, turn: -9, width: 270, ground: const Color(0xFF1E1F24), shows: .72),
          _card(_web, left: 194, top: 120, turn: 8, width: 252, ground: const Color(0xFF16171B), shows: .84),
          _card(_build, left: 68, top: 212, turn: -3, width: 268),
        ],
      ),
    ),
  );
}

/// Asks for the master password, or for a new one with [make].
class PasswordPage extends StatefulWidget {
  const PasswordPage({super.key, this.make = false});
  final bool make;

  @override
  State<PasswordPage> createState() => _PasswordPageState();
}

class _PasswordPageState extends State<PasswordPage> {
  final _one = TextEditingController(), _two = TextEditingController();
  final _second = FocusNode();
  Biometry _biometry = Biometry.none;
  bool _keep = true, _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    PhoneSystem.biometry().then((has) {
      if (mounted) setState(() => _biometry = has);
    });
  }

  @override
  void dispose() {
    _one.dispose();
    _two.dispose();
    _second.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy) return;
    final password = _one.text;
    if (password.isEmpty) return;
    if (widget.make && password != _two.text) {
      setState(() => _error = 'The two passwords are not the same.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final keep = _keep && _biometry != Biometry.none;
    final vault = core.vault;
    final failed = await (widget.make ? vault.setup(password, remember: keep) : vault.unlock(password, remember: keep));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = failed;
    });
    if (failed == null) {
      phoneChoices.opensWithOwner = keep;
      FocusManager.instance.primaryFocus?.unfocus();
      unawaited(core.loadAccount());
    }
  }

  Future<void> _leave() async {
    if (core.account.value?.signedIn ?? false) {
      try {
        core.account.value = await data.signOut();
      } on Object catch (e) {
        core.notes.show(sayError(e), bad: true);
        return;
      }
    }
    phoneChoices.noAccount = false;
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final media = MediaQuery.of(context);
    final signedIn = core.account.value?.signedIn ?? false;
    return Ground(
      child: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(18, 6, 18, 18 + media.viewInsets.bottom + media.viewPadding.bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: RoundButton(PhIcon.caretLeft, label: signedIn ? 'Sign out and go back' : 'Back', onTap: _busy ? null : _leave),
              ),
              const SizedBox(height: 16),
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: l.fill,
                    shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(21)),
                  ),
                  child: Ph(PhIcon.lockKey, size: 34, color: l.tx),
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                header: true,
                child: Text(
                  widget.make ? 'Make a master password' : 'Your master password',
                  textAlign: TextAlign.center,
                  style: sys(28, l.tx, weight: FontWeight.w700, line: 34),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.make
                    ? 'It opens your servers, keys and secrets. Nobody can bring it back for you, so keep it safe.'
                    : signedIn
                    ? 'The same one as on your computer. It never leaves this phone.'
                    : 'It opens your servers, keys and secrets, and it never leaves this phone.',
                textAlign: TextAlign.center,
                style: sys(16, l.t2, line: 21),
              ),
              const SizedBox(height: 14),
              LineField(
                controller: _one,
                hint: 'Master password',
                secret: true,
                autofocus: true,
                done: widget.make ? TextInputAction.next : TextInputAction.go,
                onChanged: (_) => setState(() => _error = null),
                onDone: widget.make ? _second.requestFocus : _go,
              ),
              if (widget.make) ...[
                const SizedBox(height: 8),
                LineField(
                  controller: _two,
                  focus: _second,
                  hint: 'The same again',
                  secret: true,
                  done: TextInputAction.go,
                  onChanged: (_) => setState(() => _error = null),
                  onDone: _go,
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Semantics(liveRegion: true, child: Text(sentence(_error!), style: sys(15, l.red, line: 20))),
                ),
              if (_biometry != Biometry.none)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 0, 0),
                  child: MergeSemantics(
                    child: Row(
                      children: [
                        Expanded(child: Text('Unlock with ${_biometry.label}', style: sys(17, l.tx, line: 22))),
                        OnOff(_keep, onChanged: (on) => setState(() => _keep = on)),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              SolidButton(widget.make ? 'Make It' : 'Unlock', main: true, busy: _busy, onTap: _one.text.isEmpty ? null : _go),
              if (!widget.make && _biometry != Biometry.none) ...[
                const SizedBox(height: 8),
                SolidButton(
                  'Use ${_biometry.label}',
                  icon: _biometry == Biometry.face ? PhIcon.scanSmileyBold : PhIcon.fingerprint,
                  onTap: _busy
                      ? null
                      : () async {
                          await core.vault.rest();
                          await core.vault.wake();
                          if (!core.vault.unlocked) core.notes.show('That did not open it. Type your master password.', bad: true);
                        },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown once, after the first unlock: each computer asks its owner before
/// it shows this phone anything.
class AskComputersPage extends StatefulWidget {
  const AskComputersPage({super.key});

  @override
  State<AskComputersPage> createState() => _AskComputersPageState();
}

class _AskComputersPageState extends State<AskComputersPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
    computers.addListener(_seen);
    core.devices.addListener(_ask);
  }

  final _asked = <String>{};

  void _ask() {
    for (final device in computers.all) {
      // The list can grow while this page shows.
      if (_asked.add(device.id)) unawaited(computers.look(device.id, ask: true));
    }
  }

  /// One of them showed its terminals: that is what this page waits for.
  void _seen() {
    if (computers.all.any((device) => computers.of(device.id).tabs != null)) _on();
  }

  void _on() {
    if (!phoneChoices.askedComputers) phoneChoices.askedComputers = true;
  }

  @override
  void dispose() {
    computers.removeListener(_seen);
    core.devices.removeListener(_ask);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final safe = MediaQuery.paddingOf(context);
    return Ground(
      child: ListenableBuilder(
        listenable: Listenable.merge([computers, core.devices]),
        builder: (context, _) => Column(
          children: [
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(18, safe.top + 40, 18, 16),
                children: [
                  const _ComputerDrawing(),
                  const SizedBox(height: 16),
                  Semantics(
                    header: true,
                    child: Text(
                      'Now say yes\non your computer',
                      textAlign: TextAlign.center,
                      style: sys(28, l.tx, weight: FontWeight.w700, line: 34),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('Each computer asks once. You can take the yes back there at any time.', textAlign: TextAlign.center, style: sys(16, l.t2, line: 21)),
                  const SizedBox(height: 16),
                  if (computers.all.isNotEmpty) RowCard([for (final device in computers.all) _row(device.id, device.name, device.os)]),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(18, 6, 18, safe.bottom + 4),
              child: SizedBox(
                width: double.infinity,
                child: SolidButton('Do This Later', onTap: _on),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String id, String name, String os) {
    final there = computers.of(id);
    return ListRow(
      icon: computerIcon(name),
      title: name,
      sub: there.asking ? 'Waiting for a yes' : sentence(there.problem ?? 'No answer yet'),
      subLines: 4,
      end: there.asking ? const Spinner() : null,
      onTap: there.asking ? null : () => unawaited(computers.look(id, ask: true)),
    );
  }
}

/// A laptop or a desktop, told by the name people gave it.
PhIcon computerIcon(String name) => name.toLowerCase().contains('book') || name.toLowerCase().contains('laptop') ? PhIcon.laptop : PhIcon.desktop;

/// A computer with Somme's question on its screen.
class _ComputerDrawing extends StatelessWidget {
  const _ComputerDrawing();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 346,
          height: 200,
          child: Stack(
            children: [
              Positioned(
                left: 14,
                right: 14,
                top: 0,
                height: 186,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3A3D47), Color(0xFF1C1D22)]),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(18), bottom: Radius.circular(6)),
                    border: Border.all(color: const Color(0xFF0B0C0E), width: 6),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 186,
                height: 12,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF6B6D76), Color(0xFF3B3C43)]),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(2), bottom: Radius.circular(12)),
                  ),
                ),
              ),
              Positioned(
                left: 58,
                right: 58,
                top: 26,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(11, 11, 11, 10),
                  decoration: BoxDecoration(
                    color: const Color(0xF534363D),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0x38FFFFFF), width: .5),
                    boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 40, offset: Offset(0, 16))],
                  ),
                  child: Column(
                    children: [
                      const SommeIcon(size: 30),
                      const SizedBox(height: 4),
                      Text(
                        'Let your phone see the terminals open here?',
                        textAlign: TextAlign.center,
                        textScaler: TextScaler.noScaling,
                        style: sys(13, const Color(0xFFFFFFFF), weight: FontWeight.w600, line: 17),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          for (final (label, color) in const [("Don't allow", Color(0x29FFFFFF)), ('Allow', Color(0xFF1E6EF4))]) ...[
                            if (label == 'Allow') const SizedBox(width: 8),
                            Expanded(
                              child: Container(
                                height: 28,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
                                child: Text(
                                  label,
                                  textScaler: TextScaler.noScaling,
                                  style: sys(12, const Color(0xFFFFFFFF), weight: FontWeight.w600, line: 16),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Wait extends StatelessWidget {
  const _Wait(this.what, {super.key});
  final String what;

  @override
  Widget build(BuildContext context) => Ground(
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SommeIcon(),
          const SizedBox(height: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Spinner(size: 18),
              const SizedBox(width: 8),
              Text(what, style: sys(16, Look.of(context).t2)),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Something went wrong before the app could show anything.
class ProblemPage extends StatelessWidget {
  const ProblemPage(this.problem, {super.key, this.onAgain});
  final String problem;
  final VoidCallback? onAgain;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Ground(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Ph(PhIcon.warningCircle, size: 44, color: l.t2),
              const SizedBox(height: 10),
              Text(problem, textAlign: TextAlign.center, style: sys(17, l.tx, line: 23)),
              if (onAgain != null) ...[const SizedBox(height: 16), SolidButton('Try Again', main: true, round: true, height: 44, onTap: onAgain)],
            ],
          ),
        ),
      ),
    );
  }
}
