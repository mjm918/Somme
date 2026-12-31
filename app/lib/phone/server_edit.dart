import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../src/rust/api/data.dart' as data;
import 'icons.dart';
import 'look.dart';
import 'parts.dart';

/// How someone signs in to a server.
enum _By { password, ask, key, identity }

typedef _SignIn = (_By, String?);

/// Adds a server, or changes [host]. Gives the saved one, and whether to
/// connect to it now.
class ServerEdit extends StatefulWidget {
  const ServerEdit({super.key, this.host, this.address});
  final data.HostDto? host;

  /// What was typed in search, to begin with.
  final String? address;

  static Future<(data.HostDto, bool)?> show(BuildContext context, {data.HostDto? host, String? address}) =>
      Navigator.of(context).push(pageOf<(data.HostDto, bool)>(over: true, (_) => ServerEdit(host: host, address: address)));

  @override
  State<ServerEdit> createState() => _ServerEditState();
}

class _ServerEditState extends State<ServerEdit> {
  late final _address = TextEditingController(text: widget.host?.address);
  late final _name = TextEditingController(text: widget.host?.label);
  late final _user = TextEditingController(text: widget.host?.username);
  late final _port = TextEditingController(text: widget.host == null || widget.host!.port == _usualPort ? '' : '${widget.host!.port}');
  final _password = TextEditingController();

  late _SignIn _signIn = switch (widget.host) {
    data.HostDto(:final identityId?) => (_By.identity, identityId),
    data.HostDto(:final keyId?) => (_By.key, keyId),
    data.HostDto(hasPassword: false) => (_By.ask, null),
    null when core.library.keys.length == 1 => (_By.key, core.library.keys.single.id),
    _ => (_By.password, null),
  };
  late String? _through = widget.host?.jumpHostId;
  late String? _group = widget.host?.groupId;
  bool _saving = false;

  /// The name was typed, rather than taken from the address.
  late bool _named = widget.host != null;

  bool get _ftp => (widget.host?.protocol ?? 'ssh') != 'ssh';
  int get _usualPort => (widget.host?.protocol ?? 'ssh').startsWith('ftp') ? 21 : 22;

  @override
  void initState() {
    super.initState();
    for (final field in [_address, _name, _user, _port, _password]) {
      field.addListener(_redraw);
    }
    final address = widget.address;
    if (address != null) _take(address);
  }

  @override
  void dispose() {
    for (final field in [_address, _name, _user, _port, _password]) {
      field.dispose();
    }
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  /// Fills the fields from a line like `ssh deploy@10.0.0.7 -p 2222`.
  bool _take(String line) {
    final found = data.quickTarget(text: line.trim());
    if (found == null) return false;
    _address.text = found.address;
    _user.text = found.user ?? _user.text;
    _port.text = found.port == 22 ? '' : '${found.port}';
    if (!_named) _name.text = found.address;
    return true;
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted) return;
    if (!_take(text.split('\n').first)) core.notes.show('There is no ssh line to paste. Copy one like “ssh deploy@10.0.0.7” first.', bad: true);
  }

  bool get _ready => _address.text.trim().isNotEmpty && (_signIn.$1 == _By.identity || _user.text.trim().isNotEmpty);

  Future<void> _save({required bool connect}) async {
    final port = _port.text.trim().isEmpty ? _usualPort : int.tryParse(_port.text.trim());
    if (port == null || port < 1 || port > 65535) return core.notes.show('A port is a number from 1 to 65535.', bad: true);
    setState(() => _saving = true);
    final (by, which) = _signIn;
    final had = widget.host;
    final address = _address.text.trim();
    try {
      final saved = await data.hostSave(
        draft: data.HostDraft(
          id: had?.id,
          label: _name.text.trim().isEmpty ? address : _name.text.trim(),
          address: address,
          port: port,
          groupId: _group,
          identityId: by == _By.identity ? which : null,
          username: _user.text.trim().isEmpty ? null : _user.text.trim(),
          password: switch (by) {
            _By.password when _password.text.isNotEmpty => data.SecretChange.set_(value: _password.text),
            _By.password => const data.SecretChange.keep(),
            _ => const data.SecretChange.clear(),
          },
          keyId: by == _By.key ? which : null,
          jumpHostId: _through,
          startupSnippetId: had?.startupSnippetId,
          tags: had?.tags ?? const [],
          color: had?.color,
          protocol: had?.protocol,
        ),
      );
      await core.library.reload();
      if (mounted) Navigator.of(context).pop((saved, connect));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _newGroup() async {
    final name = await askText(context, title: 'New Group', hint: 'Production', yes: 'Make Group');
    if (name == null) return;
    try {
      final made = await data.groupSave(name: name);
      await core.library.reload();
      if (mounted) setState(() => _group = made.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  static const _new = '\u0000new';

  @override
  Widget build(BuildContext context) {
    final library = core.library, host = widget.host;
    final l = Look.of(context);
    final ready = _ready && !_saving;
    return PhonePage(
      title: host == null ? 'Add a Server' : 'Edit Server',
      close: true,
      spaced: 14,
      children: [
        if (host == null)
          RowCard([ListRow(icon: PhIcon.clipboardText, title: 'Paste an ssh line', sub: 'Like ssh deploy@10.0.0.7', onTap: () => unawaited(_paste()))]),
        RowCard([
          FieldRow(
            'Address',
            _address,
            hint: '10.0.0.7',
            code: true,
            keys: TextInputType.url,
            onChanged: (now) {
              if (!_named) _name.text = now.trim();
            },
          ),
          FieldRow('Name', _name, hint: 'web-1', onChanged: (now) => _named = now.isNotEmpty),
          FieldRow('User', _user, hint: _signIn.$1 == _By.identity ? 'From the identity' : 'deploy', code: true),
          FieldRow('Port', _port, hint: '$_usualPort', code: true, keys: TextInputType.number, next: _signIn.$1 == _By.password),
          if (_signIn.$1 == _By.password)
            FieldRow('Password', _password, hint: host?.hasPassword ?? false ? 'As saved' : 'Asked each time', secret: true, next: false),
        ]),
        RowCard([
          PickRow<_SignIn>(
            'Sign in with',
            value: _signIn,
            choices: [
              ((_By.password, null), 'A password', PhIcon.key),
              ((_By.ask, null), 'Ask each time', PhIcon.lockKey),
              if (!_ftp)
                for (final key in library.keys) ((_By.key, key.id), 'Key “${key.label}”', PhIcon.fingerprint),
              for (final identity in library.identities) ((_By.identity, identity.id), identity.label, PhIcon.user),
            ],
            onPick: (by) => setState(() => _signIn = by),
          ),
          if (!_ftp)
            PickRow<String?>(
              'Through',
              value: _through,
              choices: [
                (null, 'Straight there', PhIcon.arrowUp),
                for (final other in library.sshHosts)
                  if (other.id != host?.id) (other.id, other.label, PhIcon.hardDrives),
              ],
              onPick: (id) => setState(() => _through = id),
            ),
          PickRow<String?>(
            'Group',
            value: _group,
            choices: [
              (null, 'None', PhIcon.minus),
              for (final group in library.groups) (group.id, group.name, PhIcon.folder),
              (_new, 'New Group…', PhIcon.plus),
            ],
            onPick: (id) => id == _new ? unawaited(_newGroup()) : setState(() => _group = id),
          ),
        ]),
        if (_signIn.$1 == _By.ask || (_signIn.$1 == _By.key && host == null))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text(
              _signIn.$1 == _By.ask ? 'You type the password when you connect.' : 'The server must know this key already.',
              style: sys(14, l.t2, line: 19),
            ),
          ),
        const SizedBox(height: 2),
        SolidButton(
          host == null ? 'Save and Connect' : 'Save',
          main: true,
          busy: _saving,
          onTap: ready ? () => unawaited(_save(connect: host == null)) : null,
        ),
        if (host == null)
          Transform.translate(
            offset: const Offset(0, -10),
            child: SolidButton('Only Save', onTap: ready ? () => unawaited(_save(connect: false)) : null),
          ),
      ],
    );
  }
}
