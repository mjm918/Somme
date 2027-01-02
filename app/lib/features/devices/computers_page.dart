import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show EmptyState, PageHeader;
import '../../src/rust/api/devices.dart' as dv;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../library/common.dart';
import '../settings/parts.dart' show SetButton;
import '../settings/settings_page.dart' show SettingRow;
import 'devices_model.dart';

/// Your computers: everything about terminals between them, in one place.
/// This computer's switch, the others with a button to open a terminal on
/// each, and the ones that may come in without asking.
class ComputersPage extends StatefulWidget {
  const ComputersPage({super.key});

  @override
  State<ComputersPage> createState() => _ComputersPageState();
}

class _ComputersPageState extends State<ComputersPage> {
  /// How often the open terminals are read again while the page shows.
  static const _again = Duration(seconds: 10);
  late final Timer _timer;
  String _known = '';

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_again, (_) => core.devices.lookAll());
    core.devices.addListener(_devicesChanged);
    _devicesChanged();
  }

  @override
  void dispose() {
    _timer.cancel();
    core.devices.removeListener(_devicesChanged);
    super.dispose();
  }

  /// Another computer joined the account: what is open there shows at once.
  void _devicesChanged() {
    final now = [for (final device in core.devices.others) device.id].join(' ');
    if (now == _known) return;
    _known = now;
    core.devices.lookAll();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([core.devices, core.account]),
      builder: (context, _) {
        final signedIn = core.account.value?.signedIn ?? false;
        final value = core.devices.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Its name in the toolbar, as on every page.
            const PageHeader(title: 'Your computers'),
            Expanded(
              child: !signedIn
                  ? EmptyState(
                      icon: LucideIcons300.laptop,
                      title: 'Sign in to see your other computers',
                      text: 'Sign in with the same GitHub account and master password on each computer. Then they show here.',
                      actions: [WButton(label: 'Sign in with GitHub', primary: true, height: 28, onTap: () => core.openSettings('Account'))],
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 20),
                      children: [
                        // At the start, under the toolbar's name, as wide as
                        // reads well, as in Settings.
                        Align(
                          alignment: Alignment.topLeft,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 680),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(8, 0, 6, 14),
                                  child: Text(
                                    'Open a terminal on any computer signed in to your Somme account, or join one already open there and go on where you were. They connect directly, or through public relays, encrypted end to end.',
                                    style: t.small,
                                  ),
                                ),
                                _Head('This computer'),
                                RowCard(
                                  children: [
                                    SettingRow(
                                      title: 'Let my other computers open terminals here',
                                      note:
                                          '${value?.thisName ?? 'This computer'} asks you the first time each one does. They also see and join the terminals already open here, and can run any command, as you.',
                                      control: WSwitch(
                                        value: core.devices.allowed,
                                        label: 'Let my other computers open terminals here',
                                        onChanged: (v) => unawaited(core.devices.allow(v)),
                                      ),
                                    ),
                                  ],
                                ).rise(),
                                const SizedBox(height: 18),
                                _Head('Other computers'),
                                if (core.devices.others.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(8, 2, 8, 0),
                                    child: Text(
                                      'None yet. Open Somme on another computer, sign in to the same account with the same master password, and it shows here.',
                                      style: t.small,
                                    ),
                                  )
                                else
                                  RowCard(children: [for (final d in core.devices.others) _Computer(d, key: ValueKey(d.id))]).rise(1),
                                if ((value?.approved ?? const []).isNotEmpty) ...[
                                  const SizedBox(height: 18),
                                  _Head('Come in without asking'),
                                  RowCard(
                                    children: [
                                      for (final d in value!.approved)
                                        SettingRow(
                                          title: d.name,
                                          note: 'Opens terminals here without asking you first.',
                                          control: SetButton('Forget', onTap: () => core.devices.forget(d.id)),
                                        ),
                                    ],
                                  ).rise(2),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _Head extends StatelessWidget {
  const _Head(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
    child: Text(text, style: context.tk.captionStrong),
  );
}

/// Another computer, and under it the terminals open there.
class _Computer extends StatelessWidget {
  const _Computer(this.device, {super.key});
  final dv.DeviceDto device;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ComputerRow(device),
        ValueListenableBuilder(
          valueListenable: core.devices.open,
          builder: (context, all, _) {
            final there = all[device.id];
            return AnimatedSize(
              duration: Motion.medium,
              curve: Motion.smooth,
              alignment: Alignment.topCenter,
              child: there == null ? const SizedBox(width: double.infinity) : _OpenThere(device, there),
            );
          },
        ),
      ],
    );
  }
}

/// The terminals open on another computer. A click joins one.
class _OpenThere extends StatelessWidget {
  const _OpenThere(this.device, this.there);
  final dv.DeviceDto device;
  final OpenThere there;

  /// Under the computer's name, past its picture.
  static const _indent = 57.0;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final tabs = there.tabs;
    if (tabs != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(_indent - 10, 0, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
              child: Text(tabs.isEmpty ? 'No terminals open there' : 'Open there now', style: t.caption),
            ),
            for (final tab in tabs) _OpenTab(device, tab, key: ValueKey(tab.id)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(_indent, 0, 10, 10),
      child: Row(
        children: [
          Expanded(
            child: there.busy
                ? ShimmerText('Waiting for a yes on ${device.name}', style: t.caption)
                : Text(
                    there.problem ?? 'To see the terminals open there, someone at ${device.name} says yes first.',
                    style: t.caption.copyWith(color: there.problem == null ? null : t.bad),
                  ),
          ),
          const SizedBox(width: 10),
          SetButton('Ask to see them', onTap: there.busy ? null : () => core.devices.look(device.id, ask: true)),
        ],
      ),
    );
  }
}

class _OpenTab extends StatelessWidget {
  const _OpenTab(this.device, this.tab, {super.key});
  final dv.DeviceDto device;
  final dv.OpenTabDto tab;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    // What runs says most; then the name it was given, or its folder.
    final place = tab.name ?? tab.title;
    final title = tab.name ?? tab.doing ?? tab.title;
    final rest = [
      if (tab.name != null && tab.doing != null) tab.doing!,
      if (tab.title != title) tab.title,
      if (tab.server case final server? when server != place && server != tab.title) 'on $server',
    ].join(' · ');
    return Pressable(
      onTap: () => core.work.openJoined(device.id, device.name, tab.id),
      radius: 8,
      label: 'Join $title on ${device.name}',
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        decoration: BoxDecoration(color: s.hovered ? t.f1 : t.f1.withValues(alpha: 0), borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Row(
          children: [
            AppIcon(tab.server == null ? LucideIcons300.squareTerminal : LucideIcons300.server, size: 15, color: t.t2),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.25)),
                  if (rest.isNotEmpty) Text(rest, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text('Join', style: t.label.copyWith(color: t.accent)),
          ],
        ),
      ),
    );
  }
}

/// The computer itself: its name, when Somme last ran there, and a button to
/// open a terminal on it. Clicking the row does the same.
class _ComputerRow extends StatelessWidget {
  const _ComputerRow(this.device);
  final dv.DeviceDto device;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    void open() => core.work.openDevice(device.id, device.name);
    return Pressable(
      onTap: open,
      label: 'Open a terminal on ${device.name}',
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        color: s.hovered ? t.f1 : t.f1.withValues(alpha: 0),
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        child: Row(
          children: [
            GlyphTile(icon: device.os == 'macos' ? LucideIcons300.laptop : LucideIcons300.monitor, size: 34, iconSize: 16),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(fontWeight: FontWeight.w500, height: 1.25),
                  ),
                  Text('${systemName(device.os)} · ${seenWhen(device.seen)}', style: t.caption),
                ],
              ),
            ),
            WButton(label: 'Open terminal', icon: LucideIcons300.squareTerminal, height: 28, onTap: open),
          ],
        ),
      ),
    );
  }
}
