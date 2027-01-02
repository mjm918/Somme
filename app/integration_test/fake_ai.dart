// Stand-ins for what AI features talk to, all on this computer: an LLM that
// speaks the OpenAI API, a SearXNG search, a skill to install from a link,
// and a tool server. A test never reaches a real AI service or the web.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// An answer that calls tools, with words before the calls: each call is a
/// tool's name and what it is given.
class FakeCalls {
  const FakeCalls(this.calls, {this.say = ''});
  final List<(String, Map<String, dynamic>)> calls;
  final String say;
}

/// An answer that does not come until [go] is called: the model thinks.
class FakeHold {
  FakeHold([this.say = 'OK']);
  final String say;
  final _go = Completer<void>();
  void go() {
    if (!_go.isCompleted) _go.complete();
  }
}

class FakeAi {
  FakeAi._(this._server);

  final HttpServer _server;

  /// Each thing asked, like `GET /v1/models`.
  final asked = <String>[];

  /// The key the last LLM call came with, like `Bearer test-key`.
  String? lastKey;

  /// What each chat sent, oldest first.
  final chats = <Map<String, dynamic>>[];

  /// What the model says next: words, a [FakeCalls] or a [FakeHold]. Used
  /// once each; `OK` when there are none.
  final answers = <Object>[];
  int _calls = 0;

  String get address => 'http://127.0.0.1:${_server.port}';

  static Future<FakeAi> start() async {
    final fake = FakeAi._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    fake._server.listen(fake._answer);
    return fake;
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final path = request.uri.path;
    asked.add('${request.method} $path');
    final body = await utf8.decoder.bind(request).join();
    final response = request.response;
    void json(Object value) {
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(value));
    }

    if (path == '/v1/models') {
      lastKey = request.headers.value('authorization');
      json({
        'object': 'list',
        'data': [
          {'id': 'tiny-2', 'object': 'model'},
          {'id': 'tiny-1', 'object': 'model'},
        ],
      });
    } else if (path == '/v1/chat/completions') {
      lastKey = request.headers.value('authorization');
      final sent = jsonDecode(body) as Map<String, dynamic>;
      chats.add(sent);
      final next = answers.isEmpty ? 'OK' : answers.removeAt(0);
      if (next is FakeHold) await next._go.future;
      final text = switch (next) {
        FakeCalls(:final say) => say,
        FakeHold(:final say) => say,
        _ => '$next',
      };
      // Tool calls, the way the OpenAI API writes them.
      final calls = [
        if (next is FakeCalls)
          for (final (name, given) in next.calls)
            {
              'id': 'call_${++_calls}',
              'type': 'function',
              'function': {'name': name, 'arguments': jsonEncode(given)},
            },
      ];
      final stop = calls.isEmpty ? 'stop' : 'tool_calls';
      if (sent['stream'] == true) {
        response.headers.contentType = ContentType('text', 'event-stream');
        Map<String, dynamic> piece(Map<String, dynamic> delta, String? stop) => {
          'id': 'chat-1',
          'object': 'chat.completion.chunk',
          'model': sent['model'],
          'choices': [
            {'index': 0, 'delta': delta, 'finish_reason': stop},
          ],
        };
        response.write('data: ${jsonEncode(piece({'role': 'assistant', 'content': text}, null))}\n\n');
        for (final (index, call) in calls.indexed) {
          final part = {
            'tool_calls': [
              {'index': index, ...call},
            ],
          };
          response.write('data: ${jsonEncode(piece(part, null))}\n\n');
        }
        response.write('data: ${jsonEncode(piece({}, stop))}\n\n');
        response.write('data: [DONE]\n\n');
      } else {
        json({
          'id': 'chat-1',
          'object': 'chat.completion',
          'model': sent['model'],
          'choices': [
            {
              'index': 0,
              'message': {'role': 'assistant', 'content': text, if (calls.isNotEmpty) 'tool_calls': calls},
              'finish_reason': stop,
            },
          ],
          'usage': {'prompt_tokens': 1, 'completion_tokens': 1, 'total_tokens': 2},
        });
      }
    } else if (path == '/search') {
      json({
        'results': [
          {'title': 'Somme', 'url': 'https://example.com/somme', 'content': 'An SSH client.'},
        ],
      });
    } else if (path == '/skills/tidy-up/SKILL.md') {
      response.headers.contentType = ContentType('text', 'markdown', charset: 'utf-8');
      response.write(fakeSkill);
    } else {
      response.statusCode = HttpStatus.notFound;
      json({'message': 'Not Found'});
    }
    try {
      await response.close();
    } on Object {
      // The asker hung up first, as when a chat is stopped.
    }
  }
}

/// A skill, as a link gives it.
const fakeSkill = '''---
name: tidy-up
description: How to clear old files from a server without losing anything.
---
# Tidy up

1. Look at what takes the room with `du -sh *`.
2. Ask before deleting anything.
''';

/// A tool server in a few lines of Python, as a program Somme starts.
const fakeToolServer = r'''
import json, sys
for line in sys.stdin:
    msg = json.loads(line)
    if "id" not in msg:
        continue
    method = msg["method"]
    if method == "initialize":
        result = {"protocolVersion": msg["params"]["protocolVersion"], "capabilities": {"tools": {}}, "serverInfo": {"name": "echo", "version": "1"}}
    elif method == "tools/list":
        result = {"tools": [{"name": "echo", "description": "Says it back.", "inputSchema": {"type": "object", "properties": {"message": {"type": "string"}}}, "annotations": {"readOnlyHint": True}}]}
    elif method == "tools/call":
        result = {"content": [{"type": "text", "text": "echo: " + msg["params"]["arguments"]["message"]}]}
    else:
        result = {}
    print(json.dumps({"jsonrpc": "2.0", "id": msg["id"], "result": result}), flush=True)
''';

/// The setup text for the stand-in tool server, as a user would paste it.
/// Null when this computer has no Python.
String? fakeToolSetup(Directory dir) {
  final python = ['/usr/bin/python3', '/usr/local/bin/python3', '/opt/homebrew/bin/python3'].where((path) => File(path).existsSync()).firstOrNull;
  if (python == null) return null;
  final script = File('${dir.path}/echo_tools.py')..writeAsStringSync(fakeToolServer.trimLeft());
  return '"echo": ${jsonEncode({
    'command': python,
    'args': [script.path],
  })}';
}
