import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/core.dart';
import '../src/rust/api/data.dart' as data;
import 'icons.dart';
import 'look.dart';
import 'parts.dart';
import 'server_page.dart';

void openSnippets(BuildContext context, {data.HostDto? on}) => unawaited(Navigator.of(context).push(pageOf<void>((_) => SnippetsPage(on: on))));

void openSnippet(BuildContext context, data.SnippetDto? snippet, {String script = ''}) =>
    unawaited(Navigator.of(context).push(pageOf<void>(over: true, (_) => SnippetPage(snippet, script: script))));

/// Picks a server from a menu and runs something there, in a new terminal.
Future<void> runSomewhere(BuildContext at, String script) async {
  final hosts = [
    for (final host in core.library.sshHosts)
      if (core.work.canOpen(host)) host,
  ];
  if (hosts.isEmpty) return core.notes.show('Add a server first.', bad: true);
  await showMenuOf(at, title: 'Run it on', [for (final host in hosts) MenuChoice(host.label, PhIcon.hardDrives, () => openTerminalOn(at, host, run: script))]);
}

/// Commands to run again.
class SnippetsPage extends StatelessWidget {
  const SnippetsPage({super.key, this.on});

  /// Runs them on this server, without asking which.
  final data.HostDto? on;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: core.library,
    builder: (context, _) {
      final snippets = core.library.snippets;
      return PhonePage(
        title: 'Snippets',
        sub: on?.label,
        end: RoundButton(PhIcon.plus, label: 'New snippet', onTap: () => openSnippet(context, null)),
        children: [
          if (snippets.isEmpty)
            NothingYet(
              PhIcon.codeBlock,
              'Commands to run again',
              'Save a command once, and run it on any server with one tap.',
              action: 'New Snippet',
              onAction: () => openSnippet(context, null),
            )
          else
            RowCard([
              for (final snippet in snippets)
                ListRow(
                  title: snippet.label,
                  sub: oneLine(snippet.script),
                  code: true,
                  onTap: () => openSnippet(context, snippet),
                  end: Builder(
                    builder: (at) => SolidButton(
                      'Run',
                      round: true,
                      height: 36,
                      size: 16,
                      onTap: () => on == null ? unawaited(runSomewhere(at, snippet.script)) : openTerminalOn(context, on!, run: snippet.script),
                    ),
                  ),
                ),
            ]),
        ],
      );
    },
  );
}

/// One snippet, to read or change.
class SnippetPage extends StatefulWidget {
  const SnippetPage(this.snippet, {super.key, this.script = ''});
  final data.SnippetDto? snippet;
  final String script;

  @override
  State<SnippetPage> createState() => _SnippetPageState();
}

class _SnippetPageState extends State<SnippetPage> {
  late final _name = TextEditingController(text: widget.snippet?.label);
  late final _script = TextEditingController(text: widget.snippet?.script ?? widget.script);
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name.addListener(_redraw);
    _script.addListener(_redraw);
  }

  @override
  void dispose() {
    _name.dispose();
    _script.dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  bool get _changed => _name.text != (widget.snippet?.label ?? '') || _script.text != (widget.snippet?.script ?? '');

  Future<void> _save() async {
    setState(() => _saving = true);
    final name = _name.text.trim();
    try {
      await data.snippetSave(id: widget.snippet?.id, label: name.isEmpty ? oneLine(_script.text) : name, script: _script.text.trimRight());
      await core.library.reload();
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final yes = await askSheet(context, title: 'Delete “${widget.snippet!.label}”?', text: 'It goes from all your devices.', yes: 'Delete', danger: true);
    if (!yes) return;
    try {
      await data.snippetDelete(id: widget.snippet!.id);
      await core.library.reload();
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return PhonePage(
      title: widget.snippet == null ? 'New Snippet' : 'Snippet',
      close: true,
      spaced: 10,
      end: SolidButton(
        'Save',
        main: true,
        round: true,
        height: 44,
        busy: _saving,
        onTap: _script.text.trim().isNotEmpty && _changed ? () => unawaited(_save()) : null,
      ),
      children: [
        LineField(controller: _name, hint: 'Name'),
        RaisedCard(
          child: CupertinoTextField(
            controller: _script,
            decoration: const BoxDecoration(),
            padding: const EdgeInsets.all(12),
            minLines: 8,
            maxLines: null,
            style: mono(14, l.tx, line: 21),
            placeholder: 'sudo systemctl restart shop-api',
            placeholderStyle: mono(14, l.t2, line: 21),
            cursorColor: l.blue,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.none,
            autocorrect: false,
            enableSuggestions: false,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            keyboardAppearance: l.dark ? Brightness.dark : Brightness.light,
          ),
        ),
        if (widget.snippet != null) ...[
          const SizedBox(height: 4),
          Builder(
            builder: (at) => SolidButton('Run', icon: PhIcon.play, onTap: () => unawaited(runSomewhere(at, _script.text))),
          ),
          SolidButton('Delete Snippet', onTap: () => unawaited(_delete())),
        ],
      ],
    );
  }
}
