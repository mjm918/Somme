import 'dart:io' show exit;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shell/rail_item.dart';
import '../../core/core.dart';
import '../../shell/app_shell.dart' show confirm;
import '../../src/rust/api/app.dart' as api;
import '../../src/rust/api/update.dart' as up;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../files/files_page.dart' show sizeText;
import '../settings/parts.dart' show Dim;

/// What is known about a newer Somme, and the few things to do with it.
class UpdateModel extends ChangeNotifier {
  /// The update to show. Null while there is none, it was put off with
  /// Later, or checks are off.
  up.UpdateDto? shown;

  /// When GitHub was last asked. Null before the first check.
  up.UpdateLastDto? last;

  /// A check asked for by hand is running.
  bool checking = false;

  /// Asks the core again. Called when it says something changed, and when
  /// settings do.
  void refresh() {
    up.UpdateDto? next;
    up.UpdateLastDto? nextLast;
    try {
      next = up.updateShown();
      nextLast = up.updateLast();
    } on Object {
      next = null;
    }
    if (next == shown && nextLast == last) return;
    shown = next;
    last = nextLast;
    notifyListeners();
  }

  /// When GitHub was last asked, in words. Null before the first check.
  String? lastText(BuildContext context) {
    final last = this.last;
    if (last == null) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(last.atMs.toInt());
    final now = DateTime.now();
    final time = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(at), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
    final day = DateUtils.dateOnly(now).difference(DateUtils.dateOnly(at)).inDays;
    final when = switch (day) {
      0 => 'today at $time',
      1 => 'yesterday at $time',
      _ => 'on ${MaterialLocalizations.of(context).formatMediumDate(at)} at $time',
    };
    final error = last.error;
    return error == null ? 'Last checked $when.' : "Last check failed $when. $error";
  }

  /// Asks GitHub now, as Check for Updates does, and always says what came
  /// of it: the update, that this is the newest, or why it couldn't ask.
  Future<void> checkNow(BuildContext context) async {
    if (checking) return;
    checking = true;
    notifyListeners();
    // Asked by hand, one put off with Later shows again.
    if (core.settings['updateLater'] != null) core.settings.set({'updateLater': null});
    bool answered;
    try {
      answered = await up.updateCheckNow();
    } on Object {
      answered = false;
    }
    checking = false;
    refresh();
    notifyListeners();
    if (!context.mounted) return;
    if (answered && shown != null) return showUpdate(context);
    await showSheet<void>(
      context,
      width: 340,
      builder: (_) => answered
          ? _Told(icon: LucideIcons300.circleCheck, title: "You're up to date", text: 'Somme ${core.info.version} is the newest version.')
          : _Told(icon: LucideIcons300.circleAlert, title: "Couldn't check for updates", text: last?.error ?? "Couldn't reach GitHub."),
    );
  }

  /// Downloaded and checked, waiting for Somme to quit.
  bool get ready => shown?.stage is up.UpdateStage_Ready;

  bool get busy => switch (shown?.stage) {
    up.UpdateStage_Downloading() || up.UpdateStage_Checking() || up.UpdateStage_Restarting() => true,
    _ => false,
  };

  /// Somme is quitting: puts a downloaded update in place once it is gone.
  void installOnQuit() => up.updateInstallOnQuit();

  /// Hides the update until a newer one comes out.
  void later() {
    final version = shown?.version;
    if (version == null) return;
    core.settings.set({'updateLater': version});
    refresh();
  }

  /// Opens the release on github.com.
  void openPage() {
    final page = shown?.page;
    if (page != null) launchUrl(Uri.parse(page));
  }

  /// Downloads and checks the update, then quits so the new app can take
  /// this one's place. What goes wrong shows in the stage.
  Future<void> install() async {
    if (busy) return;
    try {
      if (!await up.updateInstall()) return;
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    // The script waits for Somme to be gone.
    // The terminals go on, and the new one shows them again.
    core.work.back.save();
    try {
      await api.shutdown(keepTerminals: true).timeout(const Duration(seconds: 3));
    } on Object {
      // Quitting lets go of them anyway.
    }
    exit(0);
  }
}

final updates = UpdateModel();

/// The row in the sidebar while an update is out. It opens what is new.
class UpdateRow extends StatelessWidget {
  const UpdateRow({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final shown = updates.shown;
        return AnimatedSize(
          duration: Motion.medium,
          curve: Motion.smooth,
          alignment: Alignment.bottomCenter,
          child: shown == null
              ? SizedBox(width: t.dress.sidebar.across ? 0 : 36)
              : Padding(
                  padding: t.dress.sidebar.across ? const EdgeInsets.only(right: 2) : const EdgeInsets.only(bottom: 2),
                  child: SidebarRow(
                    place: 'update',
                    short: 'Update',
                    icon: LucideIcons300.circleArrowDown,
                    label: 'Update to ${shown.version}',
                    hint: updates.ready
                        ? 'Somme ${shown.version} is downloaded. It goes in place when you quit, or click to restart now.'
                        : 'A new version of Somme is ready. Click to see what is new.',
                    onTap: () => showUpdate(context),
                    // A dot to catch the eye.
                    badge: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

/// Shows what is new, and the way to get it.
Future<void> showUpdate(BuildContext context) => showSheet<void>(context, width: 380, builder: (_) => const _UpdateSheet());

class _UpdateSheet extends StatelessWidget {
  const _UpdateSheet();

  Future<void> _install(BuildContext context) async {
    if (core.work.tabs.any(core.work.hasChanges)) {
      final yes = await confirm(
        context,
        title: 'Update and lose unsaved changes?',
        text: "Some open files have changes that aren't saved. Somme closes to update, and the changes will be lost.",
        action: 'Update',
      );
      if (!yes) return;
    }
    await updates.install();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final shown = updates.shown;
        // Put off, or checks turned off, while this was open.
        if (shown == null) {
          // Only this sheet closes: one opened since may be on top of it.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            final route = ModalRoute.of(context);
            if (route == null || !route.isActive) return;
            final navigator = Navigator.of(context);
            route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
          });
          return const SizedBox(height: 80);
        }
        final busy = updates.busy;
        final small = t.caption.copyWith(height: 1.45);
        final Widget? status = switch (shown.stage) {
          up.UpdateStage_Downloading(:final done, :final total) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Bar(total == 0 ? 0 : (done / total).clamp(0, 1).toDouble()),
              const SizedBox(height: 6),
              Text('Downloading… ${sizeText(done)} of ${sizeText(total)}', style: small),
            ],
          ),
          up.UpdateStage_Checking() => Text('Checking the download…', style: small),
          up.UpdateStage_Ready() => Text('Downloaded. It goes in place when you quit Somme.', style: small),
          up.UpdateStage_Restarting() => Text('Opening the new Somme…', style: small),
          up.UpdateStage_Failed(:final field0) => Text(field0, style: small.copyWith(color: t.bad)),
          up.UpdateStage_Idle() => shown.why == null ? null : Text(shown.why!, style: small),
        };
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  AppIcon(LucideIcons300.circleArrowDown, size: 24, color: t.accentText),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Somme ${shown.version} is out', style: t.title),
                        const SizedBox(height: 1),
                        Text('You have ${shown.running}.', style: t.caption),
                      ],
                    ),
                  ),
                ],
              ),
              if (shown.notes.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text("What's new", style: t.captionStrong),
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    child: Text(shown.notes, style: t.small.copyWith(height: 1.45, color: t.t2)),
                  ),
                ),
              ],
              if (status != null) ...[const SizedBox(height: 14), status],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Dim(
                    off: busy,
                    child: WButton(
                      label: 'Later',
                      height: 28,
                      onTap: () {
                        updates.later();
                        Navigator.of(context).maybePop();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (shown.installs)
                    Dim(
                      off: busy,
                      child: WButton(label: updates.ready ? 'Restart Now' : 'Update & relaunch', height: 28, primary: true, onTap: () => _install(context)),
                    )
                  else
                    WButton(
                      label: 'Open release page',
                      icon: LucideIcons300.externalLink,
                      height: 28,
                      primary: true,
                      onTap: () {
                        updates.openPage();
                        Navigator.of(context).maybePop();
                      },
                    ),
                ],
              ),
              if (shown.installs && !busy) ...[
                const SizedBox(height: 10),
                Text(
                  'Somme closes and opens again. Open terminals will close.',
                  textAlign: TextAlign.end,
                  style: small.copyWith(color: t.t3),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// What a check asked for by hand came to, when there is nothing to update.
class _Told extends StatelessWidget {
  const _Told({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppIcon(icon, size: 24, color: t.accentText),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: t.title),
                    const SizedBox(height: 3),
                    Text(text, style: t.caption.copyWith(height: 1.45)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: WButton(label: 'OK', height: 28, primary: true, onTap: () => Navigator.of(context).maybePop()),
          ),
        ],
      ),
    );
  }
}

/// How much of the download is here.
class _Bar extends StatelessWidget {
  const _Bar(this.part);
  final double part;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ClipRRect(
      borderRadius: rounded(3),
      child: Container(
        height: 5,
        color: t.f2,
        alignment: Alignment.centerLeft,
        child: AnimatedFractionallySizedBox(
          duration: Motion.fast,
          widthFactor: part,
          heightFactor: 1,
          child: ColoredBox(color: t.accent),
        ),
      ),
    );
  }
}
