import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/core.dart';
import '../src/rust/api/data.dart' as data;
import 'icons.dart';
import 'look.dart';
import 'parts.dart';

void openTunnels(BuildContext context, data.HostDto host) => unawaited(Navigator.of(context).push(pageOf<void>((_) => TunnelsPage(host))));

/// Ways to a page or a service that only the server can reach.
///
/// The phone cuts them off while Somme is put away. So a page behind one
/// opens inside Somme.
class TunnelsPage extends StatefulWidget {
  const TunnelsPage(this.host, {super.key});
  final data.HostDto host;

  @override
  State<TunnelsPage> createState() => _TunnelsPageState();
}

class _TunnelsPageState extends State<TunnelsPage> {
  /// Those being opened or shut now.
  final _busy = <String>{};

  /// Opened on this page, to shut them again when it is left.
  static const _here = '127.0.0.1';

  Future<void> _set(data.ForwardDto rule, bool on) async {
    if (!_busy.add(rule.id)) return;
    setState(() {});
    try {
      on ? await data.forwardStart(id: rule.id) : await data.forwardStop(id: rule.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    await core.library.reload();
    _busy.remove(rule.id);
    if (mounted) setState(() {});
  }

  Future<void> _open(data.ForwardDto rule) async {
    if (!rule.active) await _set(rule, true);
    final now = core.library.forwards.where((one) => one.id == rule.id).firstOrNull;
    if (now == null || !now.active) return;
    final port = now.targetPort;
    final secure = port == 443 || port == 8443;
    try {
      await launchUrl(
        Uri(scheme: secure ? 'https' : 'http', host: _here, port: now.bindPort),
        mode: LaunchMode.inAppBrowserView,
      );
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  Future<void> _delete(data.ForwardDto rule) async {
    try {
      if (rule.active) await data.forwardStop(id: rule.id);
      await data.forwardDelete(id: rule.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    await core.library.reload();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: core.library,
    builder: (context, _) {
      final l = Look.of(context);
      // Those the other way round, and proxies, are of no use on a phone.
      final rules = [
        for (final rule in core.library.forwards)
          if (rule.hostId == widget.host.id && rule.kind == 'local') rule,
      ];
      return PhonePage(
        title: 'Tunnels',
        sub: widget.host.label,
        end: RoundButton(PhIcon.plus, label: 'New tunnel', onTap: () => unawaited(_NewTunnel.show(context, widget.host))),
        children: [
          if (rules.isEmpty)
            NothingYet(
              PhIcon.arrowsLeftRight,
              'Open a page only the server sees',
              'A tunnel leads from this phone to a port there, like the page of an app you are building.',
              action: 'New Tunnel',
              onAction: () => unawaited(_NewTunnel.show(context, widget.host)),
            )
          else
            RowCard([
              for (final rule in rules)
                Builder(
                  builder: (at) => Tap(
                    onTap: () => unawaited(_open(rule)),
                    onLong: () =>
                        unawaited(showMenuOf(at, title: rule.label, [MenuChoice('Delete', PhIcon.trash, () => unawaited(_delete(rule)), danger: true)])),
                    scale: .985,
                    child: ListRow(
                      icon: PhIcon.globe,
                      title: rule.label,
                      sub: '${rule.targetHost ?? 'localhost'}:${rule.targetPort ?? ''}',
                      code: true,
                      end: _busy.contains(rule.id)
                          ? const Spinner()
                          : Semantics(
                              label: 'Tunnel ${rule.label}',
                              child: OnOff(rule.active, onChanged: (on) => unawaited(_set(rule, on))),
                            ),
                    ),
                  ),
                ),
            ]),
          if (rules.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text('Tap one to see its page. A tunnel works while Somme is in front.', textAlign: TextAlign.center, style: sys(14, l.t2, line: 19)),
            ),
        ],
      );
    },
  );
}

class _NewTunnel extends StatefulWidget {
  const _NewTunnel(this.host);
  final data.HostDto host;

  static Future<void> show(BuildContext context, data.HostDto host) => showSheetOf<void>(context, (_) => _NewTunnel(host), mayDismiss: false);

  @override
  State<_NewTunnel> createState() => _NewTunnelState();
}

class _NewTunnelState extends State<_NewTunnel> {
  final _name = TextEditingController(), _port = TextEditingController(), _to = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    _to.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final port = int.tryParse(_port.text.trim());
    if (port == null || port < 1 || port > 65535) return core.notes.show('A port is a number from 1 to 65535.', bad: true);
    setState(() => _saving = true);
    // The same number on the phone, unless it is one a phone may not use or
    // another tunnel has it.
    final taken = {for (final rule in core.library.forwards) rule.bindPort};
    var here = port < 1024 ? port + 8000 : port;
    while (taken.contains(here)) {
      here = here >= 65000 ? 20000 : here + 1;
    }
    try {
      final rule = await data.forwardSave(
        draft: data.ForwardDraft(
          label: _name.text.trim().isEmpty ? 'Port $port' : _name.text.trim(),
          hostId: widget.host.id,
          kind: 'local',
          bindAddress: '127.0.0.1',
          bindPort: here,
          targetHost: _to.text.trim().isEmpty ? '127.0.0.1' : _to.text.trim(),
          targetPort: port,
        ),
      );
      if (mounted) Navigator.of(context).pop();
      await data.forwardStart(id: rule.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      if (mounted) setState(() => _saving = false);
    }
    await core.library.reload();
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'New Tunnel',
          textAlign: TextAlign.center,
          style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
        ),
        const SizedBox(height: 4),
        Text('Which port on ${widget.host.label}?', textAlign: TextAlign.center, style: sys(16, l.t2, line: 21)),
        const SizedBox(height: 14),
        RowCard([
          FieldRow('Port', _port, hint: '3000', code: true, keys: TextInputType.number),
          FieldRow('Name', _name, hint: 'My app'),
          FieldRow('Machine', _to, hint: 'The server itself', code: true, keys: TextInputType.url, next: false),
        ]),
        const SizedBox(height: 14),
        SolidButton('Open Tunnel', main: true, busy: _saving, onTap: () => unawaited(_save())),
        const SizedBox(height: 8),
        SolidButton('Cancel', onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}
