import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../src/rust/api/data.dart' as data;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/host_icon.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../library/common.dart';

/// What the editor is open on.
class HostEdit {
  /// Changes [host], or makes a new one when it is null. A new one starts
  /// in [group], the group being looked at.
  HostEdit(this.host, {this.group}) : from = host;

  /// Makes a new host that starts as a copy of [from].
  HostEdit.copyOf(data.HostDto this.from) : host = null, group = null;

  final data.HostDto? host;
  final data.HostDto? from;
  final String? group;
}

/// The colors a host can have, and what each is called.
const hostColors = [
  ('#3b82f6', 'Blue'),
  ('#22c55e', 'Green'),
  ('#eab308', 'Yellow'),
  ('#f97316', 'Orange'),
  ('#ef4444', 'Red'),
  ('#a855f7', 'Purple'),
  ('#ec4899', 'Pink'),
  ('#14b8a6', 'Teal'),
  ('#64748b', 'Gray'),
];

/// The panel that makes or changes a host.
class HostEditor extends StatefulWidget {
  const HostEditor({super.key, required this.edit, required this.onClose, this.onDelete});
  final HostEdit edit;
  final VoidCallback onClose;
  final VoidCallback? onDelete;

  @override
  State<HostEditor> createState() => _HostEditorState();
}

const _newGroup = '\u0000new';

class _HostEditorState extends State<HostEditor> {
  late final data.HostDto? _from = widget.edit.from;
  late final bool _copy = widget.edit.host == null && _from != null;
  late final _label = TextEditingController(text: _from == null ? '' : (_copy ? '${_from.label} copy' : _from.label));
  late final _address = TextEditingController(text: _from?.address ?? '');
  late final _port = TextEditingController(text: '${_from?.port ?? 22}');
  late final _user = TextEditingController(text: _from?.username ?? '');
  late final _tags = TextEditingController(text: _from?.tags.join(', ') ?? '');
  final _password = TextEditingController();
  final _groupName = TextEditingController();
  late String? _keyId = _from?.keyId;
  late String? _identityId = _from?.identityId;
  late String? _groupId = _from == null ? widget.edit.group : _from.groupId;
  late String? _color = _from?.color;
  late String? _jumpId = _from?.jumpHostId;
  late String? _snippetId = _from?.startupSnippetId;
  bool _clearPassword = false;
  bool _busy = false;
  String? _error;

  /// ssh, ftp, ftps or ftps-implicit.
  late String _protocol = _from?.protocol ?? 'ssh';

  /// The FTPS certificate the user trusted, and whether to forget it.
  late final String? _pin = _from?.certPin;
  bool _forgetPin = false;

  bool get _ftp => _protocol != 'ssh';

  static int _portOf(String protocol) => switch (protocol) {
    'ftp' || 'ftps' => 21,
    'ftps-implicit' => 990,
    _ => 22,
  };

  /// Switches what the host is reached with. A port that was the old one's
  /// usual port follows to the new one's.
  void _pick(String protocol) {
    if (protocol == _protocol) return;
    final port = int.tryParse(_port.text.trim());
    if (port == null || port == _portOf(_protocol)) _port.text = '${_portOf(protocol)}';
    setState(() => _protocol = protocol);
  }

  bool get _hasSaved => widget.edit.host?.hasPassword ?? false;

  @override
  void dispose() {
    for (final c in [_label, _address, _port, _user, _tags, _password, _groupName]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final port = int.tryParse(_port.text.trim());
    if (_address.text.trim().isEmpty) return setState(() => _error = 'Type the server\'s address.');
    if (port == null || port < 1 || port > 65535) return setState(() => _error = 'The port is a number from 1 to 65535.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var groupId = _groupId;
      if (groupId == _newGroup) {
        final name = _groupName.text.trim();
        groupId = name.isEmpty ? null : (await data.groupSave(name: name)).id;
      }
      final label = _label.text.trim();
      final user = _user.text.trim();
      await data.hostSave(
        draft: data.HostDraft(
          id: widget.edit.host?.id,
          label: label.isEmpty ? _address.text.trim() : label,
          address: _address.text.trim(),
          port: port,
          groupId: groupId,
          identityId: _identityId,
          username: user.isEmpty ? null : user,
          password: _password.text.isNotEmpty
              ? data.SecretChange.set_(value: _password.text)
              : (_clearPassword ? const data.SecretChange.clear() : const data.SecretChange.keep()),
          // An FTP server takes no key, jump host or startup script.
          keyId: _ftp ? null : _keyId,
          jumpHostId: _ftp ? null : _jumpId,
          startupSnippetId: _ftp ? null : _snippetId,
          protocol: _protocol,
          certPin: _forgetPin ? '' : null,
          tags: [
            for (final tag in _tags.text.split(','))
              if (tag.trim().isNotEmpty) tag.trim(),
          ],
          color: _color,
        ),
      );
      if (mounted) widget.onClose();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = sayError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final lib = core.library;
    final self = widget.edit.host?.id;
    Widget field(TextEditingController c, {String? hint, bool obscure = false, List<TextInputFormatter>? formatters}) => WField(
      controller: c,
      hint: hint,
      obscure: obscure,
      height: 30,
      radius: 8,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      formatters: formatters,
      onSubmitted: (_) => _save(),
    );
    const gap = SizedBox(height: 12);

    return Padding(
      padding: const EdgeInsets.only(bottom: 0),
      child: GlassPanel(
        solid: true,
        radius: 14,
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onClose},
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    Expanded(child: Text(widget.edit.host == null ? 'New host' : 'Edit host', style: t.title)),
                    WIconButton(icon: LucideIcons300.x, label: 'Close', size: 26, iconSize: 15, onTap: widget.onClose),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  children: [
                    FieldLabel(
                      'Name',
                      child: WField(
                        controller: _label,
                        autofocus: true,
                        hint: 'web-1',
                        height: 30,
                        radius: 8,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        onSubmitted: (_) => _save(),
                      ),
                    ),
                    gap,
                    FieldLabel(
                      'Connect with',
                      note: switch (_protocol) {
                        'ftp' => 'Plain FTP sends the password and files as they are. Use FTPS or SSH where the server has them.',
                        'ftps' || 'ftps-implicit' => 'FTP inside TLS: files only, encrypted. It opens in Files.',
                        _ => 'A terminal, and files over SFTP.',
                      },
                      child: Segmented(
                        items: const ['SSH', 'FTP', 'FTPS'],
                        index: switch (_protocol) {
                          'ftp' => 1,
                          'ftps' || 'ftps-implicit' => 2,
                          _ => 0,
                        },
                        onChanged: (i) => _pick(const ['ssh', 'ftp', 'ftps'][i]),
                      ),
                    ),
                    if (_protocol == 'ftps' || _protocol == 'ftps-implicit') ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text('Encrypted from the start, on port 990', style: t.small.copyWith(color: t.tx)),
                          ),
                          WSwitch(
                            value: _protocol == 'ftps-implicit',
                            label: 'Encrypted from the start',
                            onChanged: (on) => _pick(on ? 'ftps-implicit' : 'ftps'),
                          ),
                        ],
                      ),
                    ],
                    if (_ftp && _pin != null && !_forgetPin) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          AppIcon(LucideIcons300.shieldCheck, size: 14, color: t.ok),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Its own certificate is trusted: ${_pin.substring(0, _pin.length.clamp(0, 16)).toUpperCase()}…',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.small,
                            ),
                          ),
                          WButton(label: 'Forget', height: 26, radius: 7, onTap: () => setState(() => _forgetPin = true)),
                        ],
                      ),
                    ],
                    gap,
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: FieldLabel('Address', child: field(_address, hint: 'example.com or 10.0.0.5')),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 70,
                          child: FieldLabel(
                            'Port',
                            child: field(_port, formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)]),
                          ),
                        ),
                      ],
                    ),
                    gap,
                    FieldLabel('User', child: field(_user, hint: _ftp ? 'Empty for anonymous' : 'root')),
                    gap,
                    FieldLabel(
                      'Password',
                      note: _hasSaved && !_clearPassword ? 'A password is saved. Type a new one to change it.' : null,
                      child: Row(
                        children: [
                          Expanded(
                            child: field(_password, obscure: true, hint: _hasSaved && !_clearPassword ? 'Saved' : (_ftp ? 'None' : 'Asked when you connect')),
                          ),
                          if (_hasSaved && !_clearPassword) ...[
                            const SizedBox(width: 6),
                            WButton(label: 'Remove', height: 30, radius: 8, onTap: () => setState(() => _clearPassword = true)),
                          ],
                        ],
                      ),
                    ),
                    if (!_ftp) ...[
                      gap,
                      FieldLabel(
                        'Key',
                        child: WSelect<String?>(
                          value: _keyId,
                          choices: [const Choice(null, 'None'), for (final k in lib.keys) Choice(k.id, '${k.label} (${k.algorithm})')],
                          onChanged: (v) => setState(() => _keyId = v),
                        ),
                      ),
                    ],
                    if (lib.identities.isNotEmpty) ...[
                      gap,
                      FieldLabel(
                        'Identity',
                        note: 'A saved user, password and key, shared by many hosts.',
                        child: WSelect<String?>(
                          value: _identityId,
                          choices: [const Choice(null, 'None'), for (final i in lib.identities) Choice(i.id, '${i.label} (${i.username})')],
                          onChanged: (v) => setState(() => _identityId = v),
                        ),
                      ),
                    ],
                    gap,
                    FieldLabel(
                      'Group',
                      child: WSelect<String?>(
                        value: _groupId,
                        choices: [
                          const Choice(null, 'None'),
                          for (final g in groupsByPath()) Choice(g.id, groupPath(g.id)),
                          const Choice(_newGroup, 'New group…'),
                        ],
                        onChanged: (v) => setState(() => _groupId = v),
                      ),
                    ),
                    AnimatedSize(
                      duration: Motion.medium,
                      curve: Motion.smooth,
                      alignment: Alignment.topCenter,
                      child: _groupId == _newGroup
                          ? Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: field(_groupName, hint: 'Group name'),
                            )
                          : const SizedBox(width: double.infinity),
                    ),
                    gap,
                    FieldLabel('Tags', child: field(_tags, hint: 'prod, db')),
                    gap,
                    FieldLabel(
                      'Color',
                      child: Row(
                        children: [
                          _Swatch(color: null, name: 'No color', on: _color == null, onTap: () => setState(() => _color = null)),
                          for (final (hex, name) in hostColors)
                            _Swatch(color: parseHex(hex), name: name, on: _color?.toLowerCase() == hex, onTap: () => setState(() => _color = hex)),
                        ],
                      ),
                    ),
                    if (!_ftp && lib.hosts.any((h) => h.id != self && !h.isFtp)) ...[
                      gap,
                      FieldLabel(
                        'Connect through',
                        note: 'Somme reaches this host by way of another one.',
                        child: WSelect<String?>(
                          value: _jumpId,
                          choices: [
                            const Choice(null, 'Directly'),
                            for (final h in lib.hosts)
                              if (h.id != self && !h.isFtp) Choice(h.id, h.label),
                          ],
                          onChanged: (v) => setState(() => _jumpId = v),
                        ),
                      ),
                    ],
                    if (!_ftp && lib.snippets.isNotEmpty) ...[
                      gap,
                      FieldLabel(
                        'Run when connected',
                        child: WSelect<String?>(
                          value: _snippetId,
                          choices: [const Choice(null, 'Nothing'), for (final s in lib.snippets) Choice(s.id, s.label)],
                          onChanged: (v) => setState(() => _snippetId = v),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              AnimatedSize(
                duration: Motion.medium,
                curve: Motion.smooth,
                child: _error == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Text(_error!, style: t.small.copyWith(color: t.bad)),
                      ),
              ),
              const Hairline(),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Row(
                  children: [
                    if (widget.onDelete != null) WButton(label: 'Delete', danger: true, height: 28, onTap: widget.onDelete),
                    const Spacer(),
                    WButton(label: 'Cancel', height: 28, onTap: widget.onClose),
                    const SizedBox(width: 8),
                    WButton(label: _busy ? 'Saving' : 'Save', primary: true, height: 28, onTap: _busy ? null : _save),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One color to pick for a host. The one with no color is an empty ring.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.name, required this.on, required this.onTap});
  final Color? color;
  final String name;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Tooltip(
        message: name,
        waitDuration: const Duration(milliseconds: 600),
        child: Pressable(
          onTap: onTap,
          radius: 12,
          pressScale: .9,
          label: name,
          selected: on,
          builder: (context, s) => AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            width: 24,
            height: 24,
            padding: const EdgeInsets.all(3),
            // The picked color has a ring around it.
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: on ? t.tx : (s.hovered ? t.line2 : t.line2.withValues(alpha: 0)), width: 1.5),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: color == null ? Border.all(color: t.t3, width: 1) : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
