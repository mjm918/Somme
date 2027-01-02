import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../core/core.dart';
import '../src/rust/api/app.dart' as api;
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';
import '../widgets/controls.dart';
import '../widgets/motion.dart';
import '../widgets/surfaces.dart';

/// Questions from the core (a password, a new host key), one at a time,
/// over everything else.
class PromptLayer extends StatelessWidget {
  const PromptLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: core.prompts,
      builder: (context, _) {
        final request = core.prompts.current;
        return IgnorePointer(
          ignoring: request == null,
          child: Swap(
            duration: Motion.medium,
            child: request == null ? const SizedBox.expand(key: ValueKey('none')) : _PromptSheet(key: ValueKey(request.id), request: request),
          ),
        );
      },
    );
  }
}

class _PromptSheet extends StatefulWidget {
  const _PromptSheet({super.key, required this.request});
  final PromptRequest request;

  @override
  State<_PromptSheet> createState() => _PromptSheetState();
}

class _PromptSheetState extends State<_PromptSheet> {
  late final List<TextEditingController> _fields;
  late final List<FocusNode> _nodes;

  /// What had the keyboard before, so it gets it back.
  final _keyboard = FocusReturn();

  api.PromptKindDto get _kind => widget.request.kind;

  @override
  void initState() {
    super.initState();
    final count = switch (_kind) {
      api.PromptKindDto_KeyboardInteractive(:final prompts) => prompts.length,
      api.PromptKindDto_HostKey() || api.PromptKindDto_Device() || api.PromptKindDto_Keep() => 0,
      _ => 1,
    };
    _fields = List.generate(count, (_) => TextEditingController());
    _nodes = List.generate(count, (_) => FocusNode());
  }

  @override
  void dispose() {
    for (final f in _fields) {
      f.dispose();
    }
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _cancel() {
    core.prompts.answer(widget.request, const api.PromptReply.cancel());
    _keyboard.giveBack();
  }

  void _ok() {
    final reply = _kind is api.PromptKindDto_HostKey || _kind is api.PromptKindDto_Device || _kind is api.PromptKindDto_Keep
        ? const api.PromptReply.accept()
        : api.PromptReply.answers(answers: [for (final f in _fields) f.text]);
    core.prompts.answer(widget.request, reply);
    _keyboard.giveBack();
  }

  /// Another computer may open terminals here from now on, without asking.
  void _always() {
    core.prompts.answer(widget.request, const api.PromptReply.answers(answers: ['always']));
    _keyboard.giveBack();
  }

  void _next(int i) {
    if (i + 1 < _nodes.length) {
      _nodes[i + 1].requestFocus();
    } else {
      _ok();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final kind = _kind;
    final (IconData icon, String hint, String action) = switch (kind) {
      api.PromptKindDto_Password(:final username, :final host) => (LucideIcons300.keyRound, 'Password for $username@$host', 'Connect'),
      api.PromptKindDto_Passphrase(:final keyLabel) => (LucideIcons300.keyRound, 'Passphrase for the key "$keyLabel"', 'Unlock'),
      // The server's own name for what it asks comes first, as it sent it.
      api.PromptKindDto_KeyboardInteractive(:final name, :final instructions) => (
        LucideIcons300.messageSquareLock,
        [name, instructions].where((line) => line.trim().isNotEmpty).join('\n'),
        'Continue',
      ),
      api.PromptKindDto_HostKey(:final previousFingerprint) =>
        previousFingerprint == null
            ? (LucideIcons300.fingerprint, 'Somme has not seen this server before. Check that the key is the one you expect.', 'Trust and connect')
            : (
                LucideIcons300.triangleAlert,
                'The key of this server changed. Someone may be between you and the server. Go on only if you know why it changed.',
                'Trust the new key',
              ),
      api.PromptKindDto_Device(:final name, :final tabs) => (
        LucideIcons300.monitorSmartphone,
        tabs
            ? '$name wants to see the terminals open on this computer and type in one. It can run any command here, as you. '
                  'With Always, a phone also shows what your agents ask, and can answer them.'
            : '$name wants to open a terminal on this computer. It can run any command here, as you.',
        'Allow once',
      ),
      // Only a phone asks this: it sleeps, and a computer rarely does.
      api.PromptKindDto_Keep() => (
        LucideIcons300.server,
        'They go on there while Somme is away. For that, Somme puts a small program into your own folder on this server.',
        'Keep them running',
      ),
    };
    // Letting another computer in is weighed like a changed server key.
    final changed = kind is api.PromptKindDto_HostKey && kind.previousFingerprint != null;

    final fields = <Widget>[];
    if (kind is api.PromptKindDto_KeyboardInteractive) {
      for (var i = 0; i < kind.prompts.length; i++) {
        fields.add(
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: FieldLabel(
              kind.prompts[i].text,
              child: WField(
                controller: _fields[i],
                focusNode: _nodes[i],
                autofocus: i == 0,
                obscure: !kind.prompts[i].echo,
                height: 32,
                radius: 8,
                onSubmitted: (_) => _next(i),
              ),
            ),
          ),
        );
      }
    } else if (kind is api.PromptKindDto_HostKey) {
      fields.add(const SizedBox(height: 12));
      fields.add(_KeyFacts(kind: kind));
    } else if (kind is api.PromptKindDto_Device || kind is api.PromptKindDto_Keep) {
      // A yes or a no: nothing to type.
    } else {
      fields.add(
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: WField(
            controller: _fields[0],
            focusNode: _nodes[0],
            autofocus: true,
            obscure: true,
            height: 32,
            radius: 8,
            hint: kind is api.PromptKindDto_Passphrase ? 'Passphrase' : 'Password',
            onSubmitted: (_) => _ok(),
          ),
        ),
      );
    }

    // Its own scope, so its fields take the keyboard from a terminal.
    return FocusScope(child: _sheet(t, kind, icon, hint, action, changed, fields));
  }

  Widget _sheet(Tokens t, api.PromptKindDto kind, IconData icon, String hint, String action, bool changed, List<Widget> fields) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _cancel,
        if (kind is api.PromptKindDto_HostKey && !changed) const SingleActivator(LogicalKeyboardKey.enter): _ok,
      },
      child: Focus(
        autofocus: kind is api.PromptKindDto_HostKey || kind is api.PromptKindDto_Device,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // A click beside the sheet must not throw away what was typed:
            // only Cancel and Esc back out.
            ColoredBox(color: t.scrim),
            Center(
              child: SizedBox(
                width: 400,
                child: Material(
                  type: MaterialType.transparency,
                  child: PopPanel(
                    radius: 14,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(color: t.f2, borderRadius: rounded(9)),
                                child: AppIcon(icon, size: 17, color: changed ? t.warn : t.accentText),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(widget.request.title, style: t.title),
                                    if (hint.isNotEmpty) ...[const SizedBox(height: 3), Text(hint, style: t.small)],
                                  ],
                                ),
                              ),
                            ],
                          ),
                          ...fields,
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              WButton(label: kind is api.PromptKindDto_Device ? "Don't allow" : 'Cancel', height: 28, onTap: _cancel),
                              const SizedBox(width: 8),
                              if (kind is api.PromptKindDto_Device) ...[
                                WButton(label: action, height: 28, onTap: _ok),
                                const SizedBox(width: 8),
                                WButton(label: 'Always allow', height: 28, primary: true, onTap: _always),
                              ] else
                                WButton(label: action, height: 28, primary: !changed, danger: changed, onTap: _ok),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ).pop(origin: Alignment.center),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KeyFacts extends StatelessWidget {
  const _KeyFacts({required this.kind});
  final api.PromptKindDto_HostKey kind;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget row(String name, String value, {bool mono = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 86, child: Text(name, style: t.small)),
          Expanded(
            child: SelectableText(value, style: mono ? t.code.copyWith(fontSize: 11.5 * t.uiScale) : t.body.copyWith(height: 1.3)),
          ),
        ],
      ),
    );
    final was = kind.previousFingerprint;
    return WCard(
      radius: 10,
      child: Column(
        children: [
          row('Server', '${kind.host}:${kind.port}'),
          const Hairline(indent: 12),
          row('Key type', kind.keyType),
          const Hairline(indent: 12),
          row('Fingerprint', kind.fingerprint, mono: true),
          if (was != null) ...[const Hairline(indent: 12), row('Was', was, mono: true)],
        ],
      ),
    );
  }
}

/// Short messages at the bottom of the window.
class NotesLayer extends StatelessWidget {
  const NotesLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: core.notes,
      builder: (context, _) {
        final t = context.tk;
        return IgnorePointer(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final note in core.notes.showing)
                    Padding(
                      key: ValueKey(note.id),
                      padding: const EdgeInsets.only(top: 6),
                      child: Material(
                        type: MaterialType.transparency,
                        child: PopPanel(
                          radius: 9,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AppIcon(note.bad ? LucideIcons300.circleAlert : LucideIcons300.check, size: 14, color: note.bad ? t.bad : t.ok),
                                const SizedBox(width: 8),
                                Flexible(child: Text(note.text, style: t.body.copyWith(height: 1.25))),
                              ],
                            ),
                          ),
                        ),
                      ).rise(),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
