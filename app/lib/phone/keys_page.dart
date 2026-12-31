import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../src/rust/api/data.dart' as data;
import 'icons.dart';
import 'look.dart';
import 'parts.dart';

void openKeys(BuildContext context) => unawaited(Navigator.of(context).push(pageOf<void>((_) => const KeysPage())));

/// The keys that open servers.
class KeysPage extends StatelessWidget {
  const KeysPage({super.key});

  Future<void> _make(BuildContext context) async {
    final name = await askText(
      context,
      title: 'New Key',
      text: 'Somme makes a new pair. The public half goes on your servers.',
      hint: 'My key',
      yes: 'Make Key',
    );
    if (name == null) return;
    try {
      await data.keyGenerate(label: name, algorithm: 'ed25519');
      await core.library.reload();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  Future<void> _bring(BuildContext context) async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!context.mounted) return;
    if (!text.contains('PRIVATE KEY')) return core.notes.show('There is no private key to paste. Copy one first.', bad: true);
    final name = await askText(context, title: 'Name This Key', hint: 'My key', yes: 'Save Key');
    if (name == null || !context.mounted) return;
    String? passphrase;
    while (true) {
      try {
        await data.keyImport(label: name, privateKey: text, passphrase: passphrase);
        break;
      } on Object catch (e) {
        final said = sayError(e);
        if (!said.toLowerCase().contains('passphrase') || !context.mounted) return core.notes.show(said, bad: true);
        passphrase = await askText(
          context,
          title: 'Its passphrase',
          text: passphrase == null ? 'This key is locked with one.' : 'That was not it.',
          hint: 'Passphrase',
          secret: true,
          yes: 'Go On',
        );
        if (passphrase == null) return;
      }
    }
    await core.library.reload();
    // The private half should not stay where every app can read it.
    await Clipboard.setData(const ClipboardData(text: ''));
  }

  Future<void> _delete(BuildContext context, data.KeyDto key) async {
    final used = core.library.hosts.where((host) => host.keyId == key.id).length;
    final yes = await askSheet(
      context,
      title: 'Delete “${key.label}”?',
      text: used == 0
          ? 'It goes from all your devices, and can’t be brought back.'
          : '${used == 1 ? 'One server uses' : '$used servers use'} it to sign in. It goes from all your devices, and can’t be brought back.',
      yes: 'Delete',
      danger: true,
    );
    if (!yes) return;
    try {
      await data.keyDelete(id: key.id);
      await core.library.reload();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _menu(BuildContext at, data.KeyDto key) => unawaited(
    showMenuOf(at, title: key.fingerprint, [
      MenuChoice('Copy Public Key', PhIcon.copy, () {
        unawaited(Clipboard.setData(ClipboardData(text: key.publicKey)));
        core.notes.show('Public key copied');
      }),
      MenuChoice('Rename', PhIcon.pencilSimple, () async {
        final name = await askText(at, title: 'Rename', start: key.label, yes: 'Rename');
        if (name == null) return;
        try {
          await data.keyRename(id: key.id, label: name);
          await core.library.reload();
        } on Object catch (e) {
          core.notes.show(sayError(e), bad: true);
        }
      }),
      MenuChoice('Delete', PhIcon.trash, () => unawaited(_delete(at, key)), danger: true),
    ]),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: core.library,
    builder: (context, _) {
      final l = Look.of(context);
      final keys = core.library.keys;
      return PhonePage(
        title: 'Keys',
        end: Builder(
          builder: (at) => RoundButton(
            PhIcon.plus,
            label: 'New key',
            onTap: () => unawaited(
              showMenuOf(at, [
                MenuChoice('Make a New Key', PhIcon.key, () => unawaited(_make(context))),
                MenuChoice('Paste a Private Key', PhIcon.clipboardText, () => unawaited(_bring(context))),
              ]),
            ),
          ),
        ),
        children: [
          if (keys.isEmpty)
            NothingYet(
              PhIcon.key,
              'No keys yet',
              'A key opens your servers without a password.',
              action: 'Make a Key',
              onAction: () => unawaited(_make(context)),
            )
          else ...[
            RowCard([
              for (final key in keys)
                Builder(
                  builder: (at) => ListRow(
                    icon: PhIcon.key,
                    title: key.label,
                    sub: '${key.algorithm} · ${whenWas(key.createdAt)}',
                    end: Ph(PhIcon.dotsThree, size: 22, color: l.t2),
                    onTap: () => _menu(at, key),
                  ),
                ),
            ]),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                'The private half stays in Somme, locked with your password. It is never shown.',
                textAlign: TextAlign.center,
                style: sys(14, l.t2, line: 19),
              ),
            ),
          ],
        ],
      );
    },
  );
}
