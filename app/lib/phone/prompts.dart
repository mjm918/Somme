import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../src/rust/api/app.dart' as api;
import 'icons.dart';
import 'look.dart';

/// Shows the questions a connection waits on, one after the other: a
/// password, a code, a server's key.
class PromptSheets extends StatefulWidget {
  const PromptSheets({super.key});

  @override
  State<PromptSheets> createState() => _PromptSheetsState();
}

class _PromptSheetsState extends State<PromptSheets> {
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    core.prompts.addListener(_next);
    WidgetsBinding.instance.addPostFrameCallback((_) => _next());
  }

  @override
  void dispose() {
    core.prompts.removeListener(_next);
    super.dispose();
  }

  Future<void> _next() async {
    if (_showing || !mounted) return;
    final request = core.prompts.current;
    if (request == null) return;
    _showing = true;
    final reply = await showSheetOf<api.PromptReply>(context, (_) => _Prompt(request), mayDismiss: false);
    _showing = false;
    // Swiped or tapped away counts as no.
    core.prompts.answer(request, reply ?? const api.PromptReply.cancel());
    if (mounted) unawaited(_next());
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _Prompt extends StatefulWidget {
  const _Prompt(this.request);
  final PromptRequest request;

  @override
  State<_Prompt> createState() => _PromptState();
}

class _PromptState extends State<_Prompt> {
  late final List<TextEditingController> _fields = [for (var i = 0; i < _count; i++) TextEditingController()];
  late final List<FocusNode> _nodes = [for (var i = 0; i < _count; i++) FocusNode()];

  api.PromptKindDto get _kind => widget.request.kind;

  int get _count => switch (_kind) {
    api.PromptKindDto_KeyboardInteractive(:final prompts) => prompts.length,
    api.PromptKindDto_HostKey() || api.PromptKindDto_Device() || api.PromptKindDto_Keep() => 0,
    _ => 1,
  };

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _send() => Navigator.of(context).pop(
    _count == 0 && _kind is! api.PromptKindDto_KeyboardInteractive
        ? const api.PromptReply.accept()
        : api.PromptReply.answers(answers: [for (final field in _fields) field.text]),
  );

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final kind = _kind;
    final (PhIcon icon, String title, String text, String yes) = switch (kind) {
      api.PromptKindDto_Password(:final username, :final host) => (PhIcon.key, 'Password', 'For $username@$host', 'Connect'),
      api.PromptKindDto_Passphrase(:final keyLabel) => (PhIcon.key, 'Passphrase', 'For the key “$keyLabel”', 'Unlock'),
      // The server's own words for what it asks come first, as it sent them.
      api.PromptKindDto_KeyboardInteractive(:final name, :final instructions) => (
        PhIcon.lockKey,
        widget.request.title,
        [name, instructions].where((line) => line.trim().isNotEmpty).join('\n'),
        'Continue',
      ),
      api.PromptKindDto_HostKey(:final host, :final previousFingerprint) when previousFingerprint == null => (
        PhIcon.hardDrives,
        'A server Somme has not seen',
        'Check that $host shows the same key.',
        'Trust and Connect',
      ),
      api.PromptKindDto_HostKey(:final host) => (
        PhIcon.warningCircle,
        'The key of this server changed',
        'Someone may be between you and $host. Go on only if you know why it changed.',
        'Trust the New Key',
      ),
      api.PromptKindDto_Keep() => (
        PhIcon.terminalWindow,
        'Keep terminals running on ${widget.request.title}?',
        'What you start there then goes on while your phone sleeps or has no network, and you see all of it when you are back.\n\n'
            'For this, Somme puts a small program into your own folder on that server.',
        'Keep Them Running',
      ),
      // Nothing connects to a phone, so this one never comes.
      api.PromptKindDto_Device() => (PhIcon.lockKey, widget.request.title, '', 'Allow Once'),
    };
    final risky = kind is api.PromptKindDto_HostKey && kind.previousFingerprint != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: IconTile(icon, size: 44)),
        const SizedBox(height: 10),
        Text(
          title,
          textAlign: TextAlign.center,
          style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
        ),
        if (text.isNotEmpty) ...[const SizedBox(height: 4), Text(text, textAlign: TextAlign.center, style: sys(16, l.t2, line: 21))],
        const SizedBox(height: 14),
        if (kind is api.PromptKindDto_HostKey) ...[
          RaisedCard(
            padding: const EdgeInsets.all(11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(risky ? 'New key, ${kind.keyType}' : kind.keyType, style: sys(14, l.t2, line: 18)),
                const SizedBox(height: 4),
                Text(kind.fingerprint, style: mono(13, l.tx, line: 19)),
                if (kind.previousFingerprint != null) ...[
                  const SizedBox(height: 8),
                  Text('The one before', style: sys(14, l.t2, line: 18)),
                  const SizedBox(height: 4),
                  Text(kind.previousFingerprint!, style: mono(13, l.tx, line: 19)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        for (var i = 0; i < _fields.length; i++) ...[
          LineField(
            controller: _fields[i],
            focus: _nodes[i],
            autofocus: i == 0,
            hint: switch (kind) {
              api.PromptKindDto_KeyboardInteractive(:final prompts) => prompts[i].text.trim().replaceFirst(RegExp(r':$'), ''),
              api.PromptKindDto_Passphrase() => 'Passphrase',
              _ => 'Password',
            },
            secret: kind is! api.PromptKindDto_KeyboardInteractive || !kind.prompts[i].echo,
            done: i + 1 < _fields.length ? TextInputAction.next : TextInputAction.go,
            onDone: i + 1 < _fields.length ? _nodes[i + 1].requestFocus : _send,
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 4),
        // A changed key is a warning: turning back is the easy way.
        if (risky) ...[
          SolidButton('Do Not Connect', main: true, onTap: () => Navigator.of(context).pop(const api.PromptReply.cancel())),
          const SizedBox(height: 8),
          SolidButton(yes, onTap: _send),
        ] else ...[
          SolidButton(yes, main: true, onTap: _send),
          const SizedBox(height: 8),
          if (kind is api.PromptKindDto_Keep)
            SolidButton('Not on This Server', onTap: () => Navigator.of(context).pop(const api.PromptReply.answers(answers: ['never'])))
          else
            SolidButton('Cancel', onTap: () => Navigator.of(context).pop(const api.PromptReply.cancel())),
        ],
      ],
    );
  }
}

/// Short words at the top of the screen for a moment.
class Toasts extends StatelessWidget {
  const Toasts({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: core.notes,
    builder: (context, _) {
      final l = Look.of(context);
      final note = core.notes.showing.lastOrNull;
      final still = MediaQuery.disableAnimationsOf(context);
      return Positioned(
        top: MediaQuery.paddingOf(context).top + 2,
        left: 12,
        right: 12,
        child: IgnorePointer(
          child: AnimatedSwitcher(
            duration: Duration(milliseconds: still ? 0 : 260),
            switchInCurve: Curves.easeOutCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, -.4), end: Offset.zero).animate(animation),
                child: child,
              ),
            ),
            child: note == null
                ? const SizedBox.shrink()
                : Center(
                    key: ValueKey(note.id),
                    child: Semantics(
                      liveRegion: true,
                      child: Glass(
                        radius: 22,
                        child: ColoredBox(
                          color: l.solid.withValues(alpha: .6),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            child: Text(
                              note.text,
                              textAlign: TextAlign.center,
                              style: sys(15, l.tx, weight: FontWeight.w500, line: 20),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      );
    },
  );
}
