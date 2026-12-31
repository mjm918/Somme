import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../src/rust/api/terminal.dart' as rs;
import 'icons.dart';
import 'look.dart';

/// The model that answers questions, or null when AI is off or no key is
/// saved in the account.
Future<String?> askModel() async {
  try {
    return await rs.termAskModel();
  } on Object {
    return null;
  }
}

/// A command that ran, and the end of what it printed.
typedef AskAbout = ({String command, String output, bool failed});

/// Asks the account's AI for a command, or about one that ran. Gives the
/// command the user wants, and whether to run it at once.
Future<({String script, bool run})?> askAi(BuildContext context, {required int term, required String model, AskAbout? about}) =>
    showSheetOf<({String script, bool run})>(context, (_) => _AskSheet(term, model, about), mayDismiss: false);

class _AskSheet extends StatefulWidget {
  const _AskSheet(this.term, this.model, this.about);
  final int term;
  final String model;
  final AskAbout? about;

  @override
  State<_AskSheet> createState() => _AskSheetState();
}

class _AskSheetState extends State<_AskSheet> {
  late final _box = TextEditingController(text: widget.about?.failed ?? false ? 'Why did it fail, and what fixes it?' : '');
  final _before = <rs.AskTurn>[];
  rs.AskAnswer? _answer;
  String? _problem;
  bool _asking = false;
  int _round = 0;

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  /// The end of what it printed: that is where errors are.
  static const _lines = 40, _letters = 3000;

  String _whole(String question) {
    final about = widget.about;
    if (about == null || _before.isNotEmpty) return question;
    final lines = about.output.trimRight().split('\n');
    var end = lines.skip(lines.length > _lines ? lines.length - _lines : 0).join('\n');
    if (end.length > _letters) end = end.substring(end.length - _letters);
    return '$question\n\nIt is about this command:\n${about.command}\n\nThe end of what it printed:\n$end';
  }

  Future<void> _ask() async {
    final question = _box.text.trim();
    if (question.isEmpty || _asking) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final round = ++_round, whole = _whole(question);
    setState(() {
      _asking = true;
      _problem = null;
      _answer = null;
    });
    rs.AskAnswer? got;
    String? problem;
    try {
      got = await rs.termAsk(id: widget.term, question: whole, before: _before);
    } on Object catch (e) {
      problem = sayError(e);
    }
    if (!mounted || round != _round) return;
    if (got != null) _before.add(rs.AskTurn(question: whole, script: got.script));
    setState(() {
      _asking = false;
      _answer = got;
      _problem = problem;
      if (got != null) _box.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final about = widget.about, answer = _answer;
    final script = answer?.script ?? '';
    void give(bool run) => Navigator.of(context).pop((script: script, run: run));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          about == null ? 'Ask for a command' : 'Ask about this command',
          textAlign: TextAlign.center,
          style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
        ),
        const SizedBox(height: 4),
        Text(
          about == null ? '${widget.model} writes it. Nothing runs by itself.' : '${widget.model} gets the command and the end of what it printed.',
          textAlign: TextAlign.center,
          style: sys(16, l.t2, line: 21),
        ),
        const SizedBox(height: 12),
        if (about != null && answer == null) ...[
          RaisedCard(
            padding: const EdgeInsets.all(11),
            child: Text(about.command, maxLines: 3, overflow: TextOverflow.ellipsis, style: mono(13, l.tx, line: 19)),
          ),
          const SizedBox(height: 8),
        ],
        if (answer != null) ...[
          RaisedCard(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: CupertinoScrollbar(
                child: SingleChildScrollView(
                  primary: true,
                  padding: const EdgeInsets.all(11),
                  child: script.isEmpty ? Text(answer.said, style: sys(16, l.tx, line: 22)) : Text(script, style: mono(14, l.tx, line: 21)),
                ),
              ),
            ),
          ),
          if (script.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              answer.looksOnly ? 'It only looks and changes nothing.' : '${answer.warning} Read it before you run it.'.trim(),
              textAlign: TextAlign.center,
              style: sys(14, l.t2, line: 19),
            ),
          ],
          const SizedBox(height: 10),
          if (script.isNotEmpty) ...[
            SolidButton('Put in the Box', main: true, icon: PhIcon.arrowElbowDownLeft, onTap: () => give(false)),
            const SizedBox(height: 8),
            if (answer.looksOnly) ...[SolidButton('Run', icon: PhIcon.play, onTap: () => give(true)), const SizedBox(height: 8)],
            SolidButton(
              'Copy',
              icon: PhIcon.copy,
              onTap: () {
                unawaited(Clipboard.setData(ClipboardData(text: script)));
                core.notes.show('Command copied');
              },
            ),
            const SizedBox(height: 10),
          ],
        ],
        if (_problem != null) ...[Text(sentence(_problem!), textAlign: TextAlign.center, style: sys(15, l.red, line: 20)), const SizedBox(height: 8)],
        LineField(
          controller: _box,
          hint: answer == null ? (about == null ? 'Like: which files here are the biggest' : 'What do you want to know?') : 'Ask something more',
          autofocus: about == null,
          done: TextInputAction.send,
          onChanged: (_) => setState(() {}),
          onDone: () => unawaited(_ask()),
        ),
        const SizedBox(height: 8),
        SolidButton('Ask', main: answer == null, busy: _asking, onTap: _box.text.trim().isEmpty ? null : () => unawaited(_ask())),
        const SizedBox(height: 8),
        SolidButton('Close', onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}
