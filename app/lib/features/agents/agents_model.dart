import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Offset;

import '../../core/core.dart';
import '../../platform/native.dart';
import '../../src/rust/api/agents.dart' as ag;
import '../automations/automations_model.dart';
import '../board/board_ai.dart';
import '../board/board_model.dart';

/// The agents' side of the app: whether they can connect, what they ran,
/// and the questions the guard has for the user.
class AgentsModel extends ChangeNotifier {
  ag.AgentsStateDto? state;
  final List<ag.GuardAskDto> _asks = [];
  StreamSubscription<ag.AgentsEvent>? _events;

  /// The question waiting for an answer now.
  ag.GuardAskDto? get asking => _asks.isEmpty ? null : _asks.first;

  /// Starts listening. One stream for the whole life of the app.
  void start() {
    _events ??= ag.agentsEvents().listen(_on);
    refresh();
  }

  void refresh() {
    try {
      state = ag.agentsState();
    } on Object {
      // The core is still starting. It says when there is something new.
    }
    notifyListeners();
  }

  void _on(ag.AgentsEvent event) {
    switch (event) {
      case ag.AgentsEvent_Changed():
        refresh();
      case ag.AgentsEvent_Settings():
        core.settings.load();
        refresh();
      case ag.AgentsEvent_Ask(:final field0):
        _asks.add(field0);
        // The user may be in another app.
        Native.notify('Somme is waiting for you', switch ((field0.question, field0.secrets)) {
          (_, final secrets?) => '${field0.who} asks for ${secrets.names.join(', ')}.',
          (final question?, _) => '${field0.who} asks: $question',
          _ => '${field0.who} wants to run a command on ${field0.host}.',
        });
        notifyListeners();
      case ag.AgentsEvent_Answered(:final id, :final allow, :final by):
        _asks.removeWhere((ask) => ask.id == id);
        core.notes.show('${allow ? 'Allowed' : 'Denied'} on $by.');
        notifyListeners();
      case ag.AgentsEvent_Board(:final field0):
        unawaited(_draw(field0));
      case ag.AgentsEvent_Added():
        // Servers and secrets are read again with the rest of the data.
        unawaited(automations.reload());
    }
  }

  /// Draws a board an agent made, in a tab behind the one in front: the user
  /// may be typing there.
  Future<void> _draw(ag.AgentBoardDto from) async {
    try {
      final board = Board();
      final run = AiRun(board: board, anchor: Offset.zero, onChange: () {})
        ..feed('${from.lines}\n')
        ..finish();
      if (run.made.isEmpty) return ag.agentBoardDrawn(id: from.id, things: 0, problem: 'Somme could not read anything on that board.');
      board.picked.clear();
      await core.work.addBoard(board, from.name);
      ag.agentBoardDrawn(id: from.id, things: run.made.length);
      core.notes.show('${from.who} drew the board \u201c${from.name}\u201d. It is in your tabs.');
    } on Object catch (e) {
      ag.agentBoardDrawn(id: from.id, things: 0, problem: 'Somme could not draw the board: ${sayError(e)}');
    }
  }

  /// [always]: an agent asking for secrets gets them from there without
  /// asking again, until Somme quits.
  void answer(ag.GuardAskDto ask, {required bool allow, bool always = false}) {
    if (always) {
      ag.guardAnswerAlways(id: ask.id);
    } else {
      ag.guardAnswer(id: ask.id, allow: allow);
    }
    _asks.remove(ask);
    notifyListeners();
  }
}

final agentsModel = AgentsModel();
