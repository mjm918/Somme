import 'dart:async';
import 'dart:io' show Platform, exit;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:window_manager/window_manager.dart';

import 'core/core.dart';
import 'features/agents/guard_layer.dart';
import 'features/looks/looks.dart';
import 'features/looks/sticker_layer.dart';
import 'platform/native.dart';
import 'platform/open_with.dart';
import 'platform/platform_info.dart' show initWindowChrome;
import 'platform/window_buttons.dart';
import 'shell/app_shell.dart';
import 'shell/layers.dart';
import 'shell/menu_bar.dart';
import 'shell/palette.dart';
import 'src/rust/api/lsp.dart' as ls;
import 'src/rust/api/open_with.dart' as ow;
import 'src/rust/frb_generated.dart';
import 'theme/tokens.dart';
import 'widgets/stickers.dart';
import 'widgets/surfaces.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  // Only one Somme opens the database. A copy started while Somme runs
  // gives it what this copy was asked to open, and quits.
  if (const String.fromEnvironment('SOMME_TEST_DIR').isEmpty && ow.openHandOver(paths: OpenWith.fromArgs(args))) {
    exit(0);
  }
  await windowManager.ensureInitialized();
  await initWindowChrome();

  // On the Mac the window itself is set up in MainFlutterWindow.swift.
  if (!Platform.isMacOS) {
    const options = WindowOptions(size: Size(1320, 840), minimumSize: Size(720, 480), center: true, titleBarStyle: TitleBarStyle.hidden, title: 'Somme');
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }
  // Every animation moves on Apple's smooth spring unless it says otherwise,
  // and follows the Mac's Reduce motion.
  Animate.defaultCurve = Motion.smooth;
  unawaited(Native.watchMotion());
  runApp(const SommeApp());
  unawaited(OpenWith.instance.start(args));
}

/// Around the whole app, so tests can take a picture of it.
final appBoundaryKey = GlobalKey();

class SommeApp extends StatefulWidget {
  const SommeApp({super.key, this.testDir = const String.fromEnvironment('SOMME_TEST_DIR')});

  /// For tests: all data stays in this folder. Empty in the real app.
  final String testDir;

  @override
  State<SommeApp> createState() => _SommeAppState();
}

class _SommeAppState extends State<SommeApp> with WidgetsBindingObserver {
  bool _ready = false;
  String? _error;

  Brightness get _system => WidgetsBinding.instance.platformDispatcher.platformBrightness;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    core.settings.addListener(_syncLook);
    // Somme Dark comes back by its keys from anywhere, whatever has the
    // keyboard: the way out of a look gone wrong.
    HardwareKeyboard.instance.addHandler(resetLookKey);
    _start();
  }

  Future<void> _start() async {
    try {
      await core.start(testDir: widget.testDir.isEmpty ? null : widget.testDir);
      ownPictures.open(core.info.dataDir);
      _syncLook();
      if (mounted) setState(() => _ready = true);
      // The terminal colours are set by now, so the first tabs can open.
      watchFullScreen();
      unawaited(core.begin());
    } on Object catch (e) {
      if (mounted) setState(() => _error = sayError(e));
    }
  }

  /// Terminals follow the app theme.
  void _syncLook() => core.look.use(core.settings.theme(_system), core.settings);

  @override
  void didChangePlatformBrightness() {
    if (!_ready) return;
    _syncLook();
    setState(() {});
  }

  /// The app is asked to quit: the language servers it started go too.
  @override
  Future<AppExitResponse> didRequestAppExit() async {
    if (_ready) ls.lspStopAll();
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    core.settings.removeListener(_syncLook);
    HardwareKeyboard.instance.removeHandler(resetLookKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: core.settings,
      builder: (context, _) {
        final s = core.settings;
        // How much things move follows Settings. Drawn again below, every
        // animation picks up the new times.
        Motion.level = MotionLevel.named(s.text('motion', 'full'));
        Animate.defaultDuration = Motion.of(300);
        // How round corners are follows the look. Set before anything is
        // drawn again with the new theme.
        final theme = s.theme(_system);
        Shape.corner = theme.corners;
        return RepaintBoundary(
          key: appBoundaryKey,
          // Any use of the mouse counts as being here, for the idle lock.
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => core.touched(),
            onPointerHover: (_) => core.touched(),
            onPointerSignal: (_) => core.touched(),
            child: MaterialApp(
              title: 'Somme',
              debugShowCheckedModeBanner: false,
              navigatorKey: navKey,
              theme: sommeTheme(theme, uiScale: s.uiFontSize / 14, mono: s.fontFamily, fontFamily: s.fontEverywhere ? s.fontFamily : null),
              themeAnimationDuration: Motion.of(280),
              builder: (context, child) {
                // Fades only and no motion also reach Flutter's own widgets.
                // Always the same widgets here: a change of shape would
                // build the whole app again and lose what is open.
                final system = MediaQuery.of(context);
                return MediaQuery(
                  data: system.copyWith(disableAnimations: system.disableAnimations || Motion.level.index >= MotionLevel.fades.index),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      WindowFrame(child: child ?? const SizedBox.shrink()),
                      // Over every page and sheet: a look on trial can
                      // always be kept or undone.
                      const Positioned(top: 46, left: 0, right: 0, child: Center(child: LookTrialBar())),
                    ],
                  ),
                );
              },
              home: _Root(ready: _ready, error: _error),
            ),
          ),
        );
      },
    );
  }
}

/// The app, once the core is up. It starts in a terminal: the master
/// password is asked for only on the pages of saved things.
class _Root extends StatelessWidget {
  const _Root({required this.ready, required this.error});
  final bool ready;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Scaffold(
      backgroundColor: t.windowBase,
      body: WindowGround(
        child: AppMenuBar(
          child: Builder(
            builder: (context) {
              final Widget child;
              if (error != null) {
                child = Center(
                  key: const ValueKey('error'),
                  child: Text(error!, style: t.body.copyWith(color: t.bad)),
                );
              } else if (!ready) {
                child = const SizedBox.expand(key: ValueKey('wait'));
              } else {
                child = const AppShell(key: ValueKey('app'));
              }
              return Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedSwitcher(
                    duration: Motion.of(420),
                    switchInCurve: Motion.smooth,
                    switchOutCurve: Motion.exit,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(scale: Tween(begin: .985, end: 1.0).animate(animation), child: child),
                    ),
                    child: child,
                  ),
                  // The look's stickers: over the pages, under what asks.
                  if (ready && error == null) const StickerLayer(),
                  const PaletteLayer(),
                  const PromptLayer(),
                  const GuardLayer(),
                  const NotesLayer(),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
