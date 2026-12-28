import 'package:flutter/material.dart';

import '../../core/core.dart';
import '../../src/rust/api/app.dart' as api;
import '../../src/rust/api/data.dart' as data;
import '../../theme/tokens.dart';
import '../../widgets/menu.dart';
import '../library/common.dart';

/// The fingerprint in an FTPS refusal, when this computer did not trust
/// the server's certificate.
String? untrustedCertificate(Object error) {
  if (error is! api.ApiError || error.kind != 'certificate') return null;
  return RegExp(r'[0-9a-f]{64}').firstMatch(error.message)?.group(0);
}

/// Asks whether to trust a server's own certificate, as a home NAS has:
/// its fingerprint shown to check against the server's. Yes pins it to the
/// host, so only that certificate is taken from then on.
Future<data.HostDto?> askTrustCertificate(data.HostDto host, String fingerprint) async {
  final context = navKey.currentContext;
  if (context == null || !context.mounted) return null;
  return showSheet<data.HostDto>(
    context,
    width: 460,
    builder: (context) => _Trust(host: host, fingerprint: fingerprint),
  );
}

class _Trust extends StatefulWidget {
  const _Trust({required this.host, required this.fingerprint});
  final data.HostDto host;
  final String fingerprint;

  @override
  State<_Trust> createState() => _TrustState();
}

class _TrustState extends State<_Trust> {
  bool _busy = false;
  String? _error;

  Future<void> _trust() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await data.hostPinCertificate(id: widget.host.id, pin: widget.fingerprint);
      await core.library.reload();
      if (mounted) Navigator.of(context).pop(saved);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not save it: ${sayError(e)}';
        });
      }
    }
  }

  /// `AB:CD:EF…`, in four lines, as servers show it.
  String get _shown {
    final pairs = [for (var i = 0; i + 1 < widget.fingerprint.length; i += 2) widget.fingerprint.substring(i, i + 2).toUpperCase()];
    return [for (var i = 0; i < pairs.length; i += 8) pairs.skip(i).take(8).join(':')].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return SheetBody(
      title: 'Trust ${widget.host.label}’s certificate?',
      text:
          'This computer does not know the certificate ${widget.host.address} shows, as with a home NAS that made its own. '
          'If it is your server, check that this fingerprint is the one it shows. Somme then takes only this certificate from it.',
      action: 'Trust',
      onAction: _busy ? null : _trust,
      busy: _busy,
      error: _error,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: t.f1, borderRadius: rounded(8)),
          child: SelectableText(_shown, style: t.code.copyWith(fontSize: 12, height: 1.6, color: t.tx)),
        ),
      ],
    );
  }
}
