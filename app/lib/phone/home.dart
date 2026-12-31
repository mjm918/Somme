import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../features/terminal/term_controller.dart';
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/devices.dart' as dv;
import '../src/rust/api/terminal.dart' as rs;
import 'activity.dart';
import 'activity_page.dart';
import 'alerts.dart';
import 'big_page.dart';
import 'computers.dart';
import 'icons.dart';
import 'library_page.dart';
import 'look.dart';
import 'now_bar.dart';
import 'open_terms.dart';
import 'parts.dart';
import 'search_page.dart';
import 'server_page.dart';
import 'settings.dart';
import 'small_term.dart';
import 'terminal_page.dart';
import 'way_in.dart' show computerIcon, signInOnPhone;

/// The pages of the phone app, with the bar that switches between them.
class PhoneHome extends StatefulWidget {
  const PhoneHome({super.key});

  @override
  State<PhoneHome> createState() => _PhoneHomeState();
}

class _PhoneHomeState extends State<PhoneHome> {
  int _at = 0;

  static const _pages = [(PhIcon.terminalWindow, 'Terminals'), (PhIcon.hardDrives, 'Servers'), (PhIcon.books, 'Library'), (PhIcon.bell, 'Activity')];

  void _go(int at) => setState(() => _at = at);

  @override
  void initState() {
    super.initState();
    alerts.tapped.addListener(_tapped);
    core.vault.addListener(_tapped);
    activity.addListener(_asked);
    scheduleMicrotask(_tapped);
  }

  @override
  void dispose() {
    alerts.tapped.removeListener(_tapped);
    core.vault.removeListener(_tapped);
    activity.removeListener(_asked);
    super.dispose();
  }

  /// The computer whose question the user came for. It tells it once there
  /// is a link again.
  String? _wants;
  Timer? _waited;

  /// An alert was tapped. What it is about waits until the vault is open.
  void _tapped() {
    final alert = alerts.tapped.value;
    if (alert == null || !mounted || !core.vault.unlocked) return;
    alerts.tapped.value = null;
    // A page that lies over this one stays: a file there may not be saved.
    _go(alert.about == 'ended' ? 0 : 3);
    if (alert.about != 'ask') return;
    _wants = alert.on;
    _waited?.cancel();
    _waited = Timer(const Duration(seconds: 30), () => _wants = null);
    _asked();
  }

  void _asked() {
    final asked = activity.asks.where((one) => one.on.id == _wants).firstOrNull;
    if (asked == null || !mounted) return;
    _wants = null;
    _waited?.cancel();
    unawaited(showSheetOf<void>(context, (_) => AskSheet(asked)));
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Ground(
      child: Stack(
        fit: StackFit.expand,
        children: [
          IndexedStack(
            index: _at,
            children: [
              TickerMode(
                enabled: _at == 0,
                child: TerminalsPage(onServers: () => _go(1)),
              ),
              TickerMode(enabled: _at == 1, child: const ServersPage()),
              TickerMode(enabled: _at == 2, child: const LibraryPage()),
              TickerMode(enabled: _at == 3, child: const ActivityPage()),
            ],
          ),
          if (you)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Column(
                children: [
                  const NowBar(),
                  ColoredBox(
                    color: l.card,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(8, 6, 8, 2 + MediaQuery.paddingOf(context).bottom),
                      child: ListenableBuilder(
                        listenable: activity,
                        builder: (context, _) => Row(
                          children: [
                            for (final (i, (icon, name)) in _pages.indexed)
                              Expanded(
                                child: _Way(icon, name, on: i == _at, count: i == 3 ? activity.asks.length : 0, onTap: () => _go(i)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Positioned(
              left: 0,
              right: 0,
              bottom: (MediaQuery.paddingOf(context).bottom - 12).clamp(12, 40),
              child: Column(
                children: [
                  const NowBar(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Semantics(
                        container: true,
                        label: 'Pages',
                        child: Glass(
                          radius: 29,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: ListenableBuilder(
                              listenable: activity,
                              builder: (context, _) => Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final (i, (icon, name)) in _pages.indexed)
                                    _Way(icon, name, on: i == _at, count: i == 3 ? activity.asks.length : 0, onTap: () => _go(i)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tap(
                        label: 'Search',
                        onTap: () => openSearch(context),
                        scale: .92,
                        child: Glass(
                          radius: 29,
                          child: SizedBox.square(
                            dimension: 58,
                            child: Center(child: Ph(PhIcon.magnifyingGlass, size: 24, color: l.tx)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The way to one of the pages.
class _Way extends StatelessWidget {
  const _Way(this.icon, this.name, {required this.on, this.count = 0, required this.onTap});
  final PhIcon icon;
  final String name;
  final bool on;

  /// How many things wait there.
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    if (you) return _onAndroid(context, l);
    final ink = on ? l.blue : l.tx;
    return Tap(
      onTap: onTap,
      selected: on,
      label: count == 0 ? null : '$name, $count waiting',
      scale: .94,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: 73,
        height: 50,
        decoration: BoxDecoration(color: on ? l.selected : l.selected.withValues(alpha: 0), borderRadius: BorderRadius.circular(25)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Ph(icon, size: 25, color: ink),
                if (count > 0) Positioned(left: 15, top: -4, child: _badge(l)),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              name,
              textScaler: TextScaler.noScaling,
              style: sys(11, ink, weight: FontWeight.w600, line: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _badge(Look l) => Container(
    constraints: const BoxConstraints(minWidth: 18),
    height: 18,
    padding: const EdgeInsets.symmetric(horizontal: 5),
    alignment: Alignment.center,
    decoration: BoxDecoration(color: l.danger, borderRadius: BorderRadius.circular(9)),
    child: Text(
      '$count',
      textScaler: TextScaler.noScaling,
      style: sys(12, l.onDanger, weight: FontWeight.w700, line: 14),
    ),
  );

  /// The sign lies in a pill while its page shows, with the name under it.
  Widget _onAndroid(BuildContext context, Look l) => Tap(
    onTap: onTap,
    selected: on,
    label: count == 0 ? null : '$name, $count waiting',
    scale: 1,
    child: Column(
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              width: 56,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? l.selected : l.selected.withValues(alpha: 0), borderRadius: BorderRadius.circular(16)),
              child: Ph(icon, size: 24, color: on ? l.onFill : l.t2),
            ),
            if (count > 0) Positioned(left: 32, top: -2, child: _badge(l)),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          name,
          textScaler: TextScaler.noScaling,
          style: sys(12, on ? l.tx : l.t2, weight: FontWeight.w500, line: 16),
        ),
        const SizedBox(height: 4),
      ],
    ),
  );
}

void openTerminal(BuildContext context, TermController Function() open, String place) {
  try {
    final term = open();
    unawaited(Navigator.of(context).push(pageOf<void>((_) => TerminalPage(term, place: place))));
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
  }
}

/// Every terminal in reach: those on the user's computers, and those this
/// phone has open on a server.
class TerminalsPage extends StatefulWidget {
  const TerminalsPage({super.key, required this.onServers});
  final VoidCallback onServers;

  @override
  State<TerminalsPage> createState() => _TerminalsPageState();
}

class _TerminalsPageState extends State<TerminalsPage> {
  Timer? _timer;
  Set<String> _known = const {};

  @override
  void initState() {
    super.initState();
    core.devices.addListener(_listed);
    _listed();
    // What is open there changes while the user looks on. The phone stops
    // this by itself when Somme is put away.
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted || !core.vault.unlocked || ModalRoute.of(context)?.isCurrent != true) return;
      for (final device in computers.all) {
        if (computers.of(device.id).tabs != null) unawaited(computers.look(device.id));
      }
    });
  }

  /// A computer that is new in the list is looked at, at once.
  void _listed() {
    final now = {for (final device in computers.all) device.id};
    for (final id in now.difference(_known)) {
      final there = computers.of(id);
      if (there.tabs == null && !there.asks) unawaited(computers.look(id));
    }
    _known = now;
  }

  @override
  void dispose() {
    core.devices.removeListener(_listed);
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _pull() async {
    await core.devices.refresh();
    // The wheel need not turn for a computer that is far away or off.
    await Future.any([computers.lookAll(), Future<void>.delayed(const Duration(seconds: 6))]);
  }

  void _new(BuildContext at) {
    final ready = [
      for (final device in computers.all)
        if (computers.of(device.id).tabs != null) device,
    ];
    unawaited(
      showMenuOf(at, title: 'New terminal on', [
        for (final device in ready)
          MenuChoice(device.name, computerIcon(device.name), () => openTerminal(context, () => openTerms.openOn(device.id, device.name), device.name)),
        MenuChoice('A server', PhIcon.hardDrives, widget.onServers),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([computers, core.devices, openTerms, core.account]),
    builder: (context, _) {
      final all = computers.all;
      final servers = openTerms.onServers;
      return BigPage(
        title: 'Terminals',
        onPull: _pull,
        buttons: Builder(
          builder: (at) => ButtonPair([
            (PhIcon.plus, 'New terminal', () => _new(at)),
            (PhIcon.user, 'You and settings', () => unawaited(Navigator.of(context).push(pageOf<void>((_) => const PhoneSettings())))),
          ]),
        ),
        children: [
          if (all.isEmpty) const _NoComputers(),
          for (final device in all) ...[_Computer(device), const SizedBox(height: 16)],
          if (servers.isNotEmpty) ...[
            const PartHead('Servers', icon: PhIcon.hardDrives),
            const SizedBox(height: 8),
            CardGrid([for (final term in servers) _OpenCard(term, place: term.label)]),
          ],
        ],
      );
    },
  );
}

class _Computer extends StatelessWidget {
  const _Computer(this.device);
  final dv.DeviceDto device;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final there = computers.of(device.id);
    final tabs = there.tabs;
    final listed = {for (final tab in tabs ?? const <dv.OpenTabDto>[]) tab.id};
    // What this phone has open there and the list does not show: terminals of
    // its own, and joined ones while that computer keeps its list to itself.
    final own = [
      for (final term in openTerms.on(device.id))
        if (!listed.contains(term.joinedTab)) term,
    ];
    void open() => openTerminal(context, () => openTerms.openOn(device.id, device.name), device.name);

    final Widget? below;
    if (tabs != null) {
      below = tabs.isEmpty && own.isEmpty ? RowCard([ListRow(icon: PhIcon.plus, title: 'New Terminal', sub: 'None is open there now', onTap: open)]) : null;
    } else if (there.asking) {
      below = RowCard([ListRow(icon: computerIcon(device.name), title: 'Say yes on ${device.name}', sub: 'It shows the question now', end: const Spinner())]);
    } else if (there.asks && there.problem == null) {
      below = RowCard([
        ListRow(
          icon: PhIcon.lockKey,
          title: 'It wants your yes',
          sub: 'Before it shows what is open',
          end: SolidButton('Ask', main: true, round: true, height: 40, size: 16, onTap: () => unawaited(computers.look(device.id, ask: true))),
        ),
      ]);
    } else if (there.problem != null) {
      below = RaisedCard(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(sentence(there.problem!), style: sys(15, l.t2, line: 20)),
            const SizedBox(height: 8),
            SolidButton(
              'Try Again',
              round: true,
              height: 40,
              size: 16,
              busy: there.looking,
              onTap: () => unawaited(computers.look(device.id, ask: there.asks)),
            ),
          ],
        ),
      );
    } else {
      below = RowCard([ListRow(icon: computerIcon(device.name), title: 'Looking what is open', end: const Spinner())]);
    }
    final cards = [
      for (final term in own) _OpenCard(term, place: device.name),
      for (final tab in tabs ?? const <dv.OpenTabDto>[]) _TabCard(device, tab, key: ValueKey((device.id, tab.id))),
    ];
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [if (cards.isNotEmpty) CardGrid(cards), if (cards.isNotEmpty && below != null) const SizedBox(height: 8), ?below],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PartHead(
          device.name,
          icon: computerIcon(device.name),
          end: tabs == null
              ? const SizedBox(height: 30)
              : Tap(
                  label: 'New terminal on ${device.name}',
                  onTap: open,
                  scale: .9,
                  child: Container(
                    width: 44,
                    height: 30,
                    alignment: Alignment.centerRight,
                    child: Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: l.fill, shape: BoxShape.circle),
                      child: Ph(PhIcon.plus, size: 16, color: l.tx),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 8),
        AnimatedSize(
          duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 260),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: body,
        ),
      ],
    );
  }
}

/// A card with a terminal on it, and its name under that.
class _Card extends StatelessWidget {
  const _Card({required this.screen, required this.title, required this.sub, required this.onTap, this.onLong});
  final Widget screen;
  final String title, sub;
  final VoidCallback onTap;
  final VoidCallback? onLong;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final theme = core.look.theme;
    // A white terminal on a white card would have no edge.
    final ground = theme == null
        ? l.solid
        : Color.alphaBlend(Color(theme.foreground).withValues(alpha: l.dark ? 0 : .05), Color(0xFF000000 | theme.background));
    return Tap(
      onTap: onTap,
      onLong: onLong,
      child: RaisedCard(
        radius: 16,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: ground,
              child: SizedBox(height: 116, child: ExcludeSemantics(child: screen)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sys(15, l.tx, weight: FontWeight.w600, line: 20),
                  ),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: sys(13, l.t2, line: 17)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The last part of a folder's path, as its name.
String folderName(String path) {
  if (path == '~') return 'Home folder';
  final parts = path.split('/').where((part) => part.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

/// What a terminal does now, in a few words.
String termDoing(TermController term) => switch (term.frame?.status) {
  _ when term.finding => 'Finding it again',
  null || rs.StatusKind.connecting => 'Connecting',
  rs.StatusKind.closed => 'Ended',
  rs.StatusKind.failed => 'Not connected',
  rs.StatusKind.connected => !term.frame!.showsBlocks && !term.frame!.altScreen ? 'Open' : (term.busy ? 'Running' : 'Quiet'),
};

/// A terminal this phone has open.
class _OpenCard extends StatelessWidget {
  const _OpenCard(this.term, {required this.place, this.name});
  final TermController term;
  final String place;
  final String? name;

  Future<void> _close(BuildContext context) async {
    if (await mayClose(context, term)) openTerms.close(term);
  }

  @override
  Widget build(BuildContext context) => _Card(
    screen: SmallTerm(term),
    title: name ?? computers.nameOf(term.deviceId, term.joinedTab) ?? (term.hostId != null ? term.label : folderName(term.frame?.cwdShort ?? term.title)),
    sub: termDoing(term),
    onTap: () => unawaited(Navigator.of(context).push(pageOf<void>((_) => TerminalPage(term, place: place)))),
    onLong: () => unawaited(showMenuOf(context, [MenuChoice(term.joined ? 'Leave It on $place' : 'Close', PhIcon.x, () => unawaited(_close(context)))])),
  );
}

/// A terminal open on a computer. Its screen shows once this phone joined
/// it: joining gives it the phone's size, so that waits for a tap.
class _TabCard extends StatelessWidget {
  const _TabCard(this.device, this.tab, {super.key});
  final dv.DeviceDto device;
  final dv.OpenTabDto tab;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final term = openTerms.joined(device.id, tab.id);
    final name = tab.name ?? tab.server ?? folderName(tab.title);
    if (term != null) return _OpenCard(term, place: device.name, name: name);
    final doing = tab.doing;
    final theme = core.look.theme;
    final ink = theme == null ? l.tx : Color(0xFF000000 | theme.foreground);
    return _Card(
      title: name,
      sub: doing == null ? 'Quiet' : 'Running',
      onTap: () => openTerminal(context, () => openTerms.join(device.id, device.name, tab.id), device.name),
      screen: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 8, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tab.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(10, ink.withValues(alpha: .6), line: 15)),
            if (doing != null)
              Text(
                doing,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: mono(11, ink, weight: FontWeight.w500, line: 16),
              ),
          ],
        ),
      ),
    );
  }
}

class _NoComputers extends StatelessWidget {
  const _NoComputers();

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder(valueListenable: core.account, builder: (context, account, _) => _card(context, account?.signedIn ?? false));

  Widget _card(BuildContext context, bool signedIn) {
    final l = Look.of(context);
    return RaisedCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IconTile(PhIcon.laptop, size: 38),
          const SizedBox(height: 10),
          Text('Your computers show here', style: sys(20, l.tx, weight: FontWeight.w700, line: 25)),
          const SizedBox(height: 4),
          Text(
            signedIn
                ? 'Open Somme on your computer, signed in to the same account. Under Your computers, turn on “Let my other computers open terminals here”.'
                : 'Sign in with the GitHub account you use on your computer, and its terminals show here.',
            style: sys(16, l.t2, line: 21),
          ),
          if (!signedIn) ...[
            const SizedBox(height: 12),
            SolidButton('Continue with GitHub', main: true, round: true, height: 44, icon: PhIcon.githubLogo, onTap: signInOnPhone),
          ],
        ],
      ),
    );
  }
}

/// The saved servers.
class ServersPage extends StatelessWidget {
  const ServersPage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([core.library, openTerms]),
    builder: (context, _) {
      final l = Look.of(context);
      final library = core.library;
      final groups = {for (final group in library.groups) group.id: group.name};
      final parts = <String?, List<data.HostDto>>{};
      for (final host in library.hosts) {
        (parts[groups.containsKey(host.groupId) ? host.groupId : null] ??= []).add(host);
      }
      final order = parts.keys.toList()..sort((a, b) => (groups[a] ?? '\uffff').toLowerCase().compareTo((groups[b] ?? '\uffff').toLowerCase()));
      return BigPage(
        title: 'Servers',
        onPull: library.reload,
        buttons: RoundButton(PhIcon.plus, label: 'Add a server', onTap: () => unawaited(addServer(context))),
        children: [
          if (library.hosts.isEmpty)
            library.loaded
                ? NothingYet(
                    PhIcon.hardDrives,
                    'No servers yet',
                    'Add one here, or save it in Somme on your computer. They show on all your devices.',
                    action: 'Add a Server',
                    onAction: () => unawaited(addServer(context)),
                  )
                : const RowCard([ListRow(icon: PhIcon.hardDrives, title: 'Reading your servers', end: Spinner())]),
          for (final id in order) ...[
            if (order.length > 1 || id != null) ...[PartHead(groups[id] ?? 'Others'), const SizedBox(height: 8)],
            RowCard([
              for (final host in parts[id]!)
                ListRow(
                  icon: PhIcon.hardDrives,
                  title: host.label,
                  sub: addressOf(host),
                  end: openTerms.onHost(host.id).any((term) => term.frame?.status == rs.StatusKind.connected)
                      ? Text('Connected', style: sys(15, l.t2, line: 20))
                      : null,
                  chevron: true,
                  onTap: () => openServer(context, host),
                ),
            ]),
            const SizedBox(height: 16),
          ],
        ],
      );
    },
  );
}
