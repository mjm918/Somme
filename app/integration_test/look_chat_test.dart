// The look of the whole app changes by chat. A changed look is on trial
// first: it shows everywhere, with a bar to keep it or go back. The LLM is
// a stand-in on this computer.
//
//   flutter drive -d macos --profile --driver test_driver/integration_test.dart \
//     --target integration_test/look_chat_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/looks/looks.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/ai.dart' as ai;
import 'package:somme/src/rust/api/looks.dart' as looks;
import 'package:somme/src/rust/api/terminal.dart' as rs;
import 'package:somme/theme/dress.dart';
import 'package:somme/theme/tokens.dart';
import 'package:somme/widgets/controls.dart';
import 'package:somme/widgets/surfaces.dart';

import 'fake_ai.dart';
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the look changes by chat, on trial first', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-look');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A left-over temp folder is fine.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.isNotEmpty, why: 'the first terminal');
    core.settings.set({'motion': 'off'});
    final term = core.work.pane!;
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 90, why: 'the first prompt');
    await settle(tester, 800);

    Tokens tokens() => Tokens.of(tester.element(find.byType(WindowGround).first));
    final bar = find.byKey(const ValueKey('look-trial-bar'));
    Future<void> say(String text) async {
      await fill(tester, 'Say what to change', text);
      await submit(tester, 'Say what to change');
      await settle(tester, 300);
    }

    // Something on screen that the model must never be sent.
    rs.termRun(id: term.id, text: 'echo PRIVATE-OUTPUT-9917');
    await settle(tester, 600);
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 40, why: 'the echo to finish');

    // Without AI, the chat says what it needs.
    openLookChat();
    await waitFor(tester, find.byKey(const ValueKey('look-chat')));
    await waitFor(tester, find.text('No AI model is set up'));
    expect(find.text('Open AI Settings'), findsOneWidget);
    expect(field('Say what to change'), findsNothing);

    // An LLM on this computer, and AI on.
    final fake = await FakeAi.start();
    addTearDown(fake.stop);
    final provider = ai.aiAddProvider();
    ai.aiSetProvider(id: provider, name: 'Tiny', baseUrl: '${fake.address}/v1', model: 'tiny-2');
    core.settings.set({
      'ai': {'on': true},
    });
    await waitUntil(tester, () => lookChat.model == 'tiny-2', seconds: 20, why: 'the look chat to find the model');
    await settle(tester, 300);
    expect(find.text('Say how Somme should look'), findsOneWidget);
    expect(find.text('tiny-2 gets this look, the names of stickers and your pictures, and your words. Nothing else.'), findsOneWidget);
    await shot(tester, 'look-1-chat-open');

    // A new look: warm colors, softer corners, more glass, bigger text. Its
    // text is far too faint, and it asks for something a look can't do.
    final paper = jsonEncode({
      'say': 'Warm paper colors with an amber accent.',
      'look': {
        'name': 'Paper Night',
        'colors': {
          'background': '#1a1612',
          'surface': '#221d18',
          'raised': '#2b251f',
          'text': '#2f2a25',
          'muted': '#a89c8c',
          'border': '#3a322a',
          'accent': '#e0913a',
          'onAccent': '#ffffff',
        },
        'terminal': {'background': '#16120f', 'text': '#ece4d8', 'cursor': '#e0913a'},
        'corners': 160,
        'glass': 80,
        'textSize': 15,
        'layout': {'toolbar': 'bottom'},
        'sidebar': {'place': 'right', 'picked': 'accent'},
        'icons': {'style': 'filled', 'color': '#e8c9a0'},
        'stickers': [
          {'sticker': 'kitty', 'x': 100, 'y': 100, 'size': 110, 'move': 'float'},
          {'sticker': 'no-such-sticker', 'x': 0, 'y': 0},
        ],
      },
    });
    fake.answers.add(paper);
    await say('Warm and calm, like paper at night');
    await waitFor(tester, bar);
    expect(find.text('Trying a new look'), findsOneWidget);
    expect(find.text('Warm paper colors with an amber accent.'), findsOneWidget);

    // It shows everywhere, at once.
    expect(tokens().theme.name, 'Paper Night');
    expect(tokens().accent, const Color(0xFFE0913A));
    expect(Shape.corner, greaterThan(1));
    expect(core.settings.uiFontSize, 15);
    expect(core.look.theme!.background, 0x16120f);
    // So do the side panel, the icons and the stickers there really are.
    expect(tokens().dress.sidebar.place, Place.right);
    expect(tester.getCenter(rail('Terminals')).dx, greaterThan(tester.getSize(find.byType(WindowGround).first).width - 60));
    expect(tokens().dress.iconStyle, IconStyle.filled);
    expect(tokens().dress.stickers.map((spot) => spot.name), ['kitty']);
    // Faint text was made readable, and the chat says so.
    expect(contrast(tokens().tx, const Color(0xFF1A1612)), greaterThanOrEqualTo(4.5));
    expect(find.textContaining('too faint to read'), findsOneWidget);
    // What changed is listed. One more “Stickers” is the panel's other page.
    for (final what in ['Name', 'Colors', 'Accent', 'Terminal', 'Glass', 'Corners', 'Text size', 'Side panel', 'Icons', 'Stickers']) {
      expect(
        find.descendant(of: find.byKey(const ValueKey('look-chat')), matching: find.text(what)),
        what == 'Stickers' ? findsNWidgets(2) : findsOneWidget,
        reason: what,
      );
    }
    // Nothing is saved yet.
    expect(core.settings.looks, isEmpty);
    expect(core.settings.text('darkTheme'), 'Somme Dark');
    expect(core.settings.number('uiFontSize', 14), 14);
    await shot(tester, 'look-2-on-trial');

    // The model got the look file and the words. Nothing of the screen,
    // no folder and no name.
    final sent = (fake.chats.last['messages'] as List).map((m) => '${(m as Map)['content']}').join('\n');
    expect(sent, contains('What I want: Warm and calm, like paper at night'));
    expect(sent, contains('"accent":"#0a6cf0"'), reason: 'the look in use went along');
    expect(sent, contains('"textSize":14'));
    expect(sent, contains('bubble-tea'), reason: 'the stickers there are went along by name');
    expect(sent, isNot(contains('PRIVATE-OUTPUT-9917')));
    expect(sent, isNot(contains(dir.path)));
    expect(sent, isNot(contains(Platform.environment['USER'] ?? 'no-user-name')));

    // Go Back: everything is as it was.
    await tester.tap(find.widgetWithText(WButton, 'Go Back'));
    await settle(tester, 600);
    expect(bar, findsNothing);
    expect(tokens().theme.name, 'Somme Dark');
    expect(Shape.corner, 1);
    expect(tokens().dress.sidebar.place, Place.left);
    expect(tokens().dress.stickers, isEmpty);
    expect(core.settings.uiFontSize, 14);
    expect(core.look.theme!.background, 0x1e1f22);
    expect(core.settings.looks, isEmpty);

    // What is done by hand while the model thinks is not lost.
    final slow = FakeHold(
      jsonEncode({
        'say': 'A green accent.',
        'look': {
          'colors': {'accent': '#2f9e5f'},
        },
      }),
    );
    fake.answers.add(slow);
    await say('Make the accent green');
    await waitUntil(tester, () => lookChat.busy, why: 'the model to think');
    addSticker('kitty');
    await settle(tester, 300);
    slow.go();
    await waitFor(tester, find.text('A green accent.'));
    await settle(tester, 600);
    expect(tokens().accent, const Color(0xFF2F9E5F));
    expect(tokens().dress.stickers.map((spot) => spot.name), ['kitty']);

    // Go Back while it thinks: its answer does not bring the look back.
    final late = FakeHold(
      jsonEncode({
        'say': 'A red accent.',
        'look': {
          'colors': {'accent': '#b03030'},
        },
      }),
    );
    fake.answers.add(late);
    await say('Now make it red');
    await waitUntil(tester, () => lookChat.busy, why: 'the model to think');
    await tester.tap(find.widgetWithText(WButton, 'Go Back'));
    late.go();
    await settle(tester, 1200);
    expect(bar, findsNothing);
    expect(tokens().theme.name, 'Somme Dark');
    expect(tokens().dress.stickers, isEmpty);

    // Asked again, and kept this time.
    fake.answers.add(paper);
    await say('The paper look again');
    await waitFor(tester, bar);
    final again = (fake.chats.last['messages'] as List).map((m) => '${(m as Map)['content']}').join('\n');
    expect(again, contains('Warm and calm, like paper at night'), reason: 'what was said before went along');
    await tester.tap(find.widgetWithText(WButton, 'Keep'));
    await settle(tester, 600);
    expect(bar, findsNothing);
    expect(core.settings.looks.single['name'], 'Paper Night');
    expect(core.settings.looks.single['from'], 'chat');
    expect(core.settings.looks.single.containsKey('textSize'), isFalse, reason: 'a kept look holds colors and shape only');
    expect(core.settings.text('darkTheme'), 'Paper Night');
    expect(core.settings.number('uiFontSize', 14), 15, reason: 'the text size became the setting');
    expect(tokens().theme.name, 'Paper Night');
    expect(core.look.theme!.background, 0x16120f, reason: 'terminals find the kept look by its name');

    // Something a look can't do: the model says so, and nothing is on trial.
    fake.answers.add(jsonEncode({'say': "A look can't add a button."}));
    await say('Add a button for lunch');
    await waitFor(tester, find.text("A look can't add a button."));
    expect(bar, findsNothing);
    // The kept look went along this time, under its own name.
    final third = (fake.chats.last['messages'] as List).map((m) => '${(m as Map)['content']}').join('\n');
    expect(third, contains('"name":"Paper Night"'));

    // An answer that is no look at all is an error, not a broken app.
    fake.answers.add('{"say": "half an ans');
    await say('Make it blue');
    await waitFor(tester, find.text('Try Again'));
    expect(bar, findsNothing);
    expect(tokens().theme.name, 'Paper Night');

    // Settings lists it, and it is picked like any theme.
    core.openSettings('General');
    await waitFor(tester, find.text('Your looks'));
    expect(find.text('Made by chat · Dark · In use'), findsOneWidget);
    expect(find.text('New Look by Chat'), findsOneWidget);
    expect(find.text('Load a File'), findsOneWidget);
    await shot(tester, 'look-3-settings');

    // A look is a small file: it reads back as it was written.
    final file = looks.lookFile(look: jsonEncode(core.settings.looks.single));
    final read = jsonDecode(looks.lookRead(text: file).look) as Map<String, dynamic>;
    expect(read['name'], 'Paper Night');
    expect(read['from'], 'file');
    expect((read['colors'] as Map)['accent'], '#e0913a');
    expect(() => looks.lookRead(text: 'hello'), throwsA(anything));

    // Somme Dark comes back at once. The look is still kept.
    resetLook();
    await settle(tester, 600);
    expect(tokens().theme.name, 'Somme Dark');
    expect(core.look.theme!.background, 0x1e1f22);
    expect(core.settings.looks.length, 1);
    expect(find.text('Made by chat · Dark'), findsOneWidget);

    // Deleting asks first.
    await tester.tap(find.widgetWithText(WButton, 'Delete'));
    await waitFor(tester, find.text('Delete the look Paper Night?'));
    await tester.tap(find.widgetWithText(WButton, 'Delete').last);
    await settle(tester, 800);
    expect(core.settings.looks, isEmpty);
    expect(find.text('Your looks'), findsNothing);
  });
}
