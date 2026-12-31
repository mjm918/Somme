import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/phone/activity.dart';
import 'package:somme/phone/activity_page.dart';
import 'package:somme/phone/alerts.dart';
import 'package:somme/phone/look.dart';
import 'package:somme/phone/parts.dart';
import 'package:somme/phone/system.dart';
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/devices.dart' as dv;
import 'package:somme/src/rust/api/news.dart' as nw;

import 'phone_test.dart';

/// Which alerts come, what Somme's server hears of it, and what a tapped one
/// opens. The phone's own question is left out: it would wait for a person.
Future<void> alertSteps(WidgetTester tester) async {
  final look = tester.platformDispatcher;
  Future<void> light(String name) async {
    look.platformBrightnessTestValue = Brightness.light;
    await settle(tester, 300);
    await shot(tester, name);
    look.platformBrightnessTestValue = Brightness.dark;
    await settle(tester, 200);
  }

  Future<void> tap(Finder what) async {
    await see(tester, what);
    await settle(tester, 350);
    await tester.tap(what.last);
    await settle(tester, 700);
  }

  Finder flip(String label) => find.descendant(of: find.widgetWithText(SwitchRow, label), matching: find.byType(OnOff));

  /// What the script's stand-in for Somme's server was told of phones.
  Future<List<Object?>> phones() async {
    final client = HttpClient();
    try {
      final answer = await (await client.getUrl(Uri.parse('${given('SOMME_CLOUD_URL')}/test/phones'))).close();
      return jsonDecode(await answer.transform(utf8.decoder).join()) as List<Object?>;
    } finally {
      client.close();
    }
  }

  const token = '0a1b2c3d';
  await part(tester, 'alerts, chosen in settings', () async {
    await tap(find.text('Activity'));
    await tap(find.bySemanticsLabel('You and settings'));
    await see(tester, find.text('Tell me when'));
    await shot(tester, '120-tell-me');
    // The phone can't say where: the switch goes back.
    PhoneSystem.testAlerts = (token: null, trial: false, why: 'failed');
    await tap(flip('Something needs a yes'));
    expect(phoneChoices.alerts.any, isFalse);
    await see(tester, find.text('This phone can’t get alerts right now.'));
    // Its owner said no to the phone once.
    PhoneSystem.testAlerts = (token: null, trial: false, why: 'denied');
    await tap(flip('Something needs a yes'));
    await see(tester, find.text('Allow Alerts in Settings'));
    expect(tester.widget<OnOff>(flip('Something needs a yes')).on, isTrue);
    await shot(tester, '121-not-allowed');
    expect(await phones(), isEmpty);
    PhoneSystem.testAlerts = (token: token, trial: true, why: null);
    await alerts.renew();
    await settle(tester, 500);
    expect(find.text('Allow Alerts in Settings'), findsNothing);
    expect(await phones(), [
      {'token': token, 'trial': true, 'asks': true, 'fails': false, 'endsAfter': null},
    ]);
    await tap(flip('A long command ends'));
    await tap(find.text('Long is'));
    await tap(find.text('5 minutes or more'));
    await until(tester, () => !alerts.denied && phoneChoices.alerts.after == 5, 'the choice');
    await settle(tester, 500);
    expect((await phones()).single, containsPair('endsAfter', 300));
    await shot(tester, '122-chosen');
    await light('122-chosen-light');
    await tap(flip('A long command ends'));
    await tap(flip('Something needs a yes'));
    await settle(tester, 500);
    expect(await phones(), isEmpty);
    expect(phoneChoices.alertsAt, isNull);
  });

  final laptop = dv.DeviceDto(id: 'laptop', name: 'MacBook Pro', os: 'macos', seen: DateTime.now().millisecondsSinceEpoch ~/ 1000);
  void tell(List<Object> asks) => activity.pretend(laptop, nw.NewsEvent.news(json: jsonEncode({'asks': asks, 'runs': <Object>[]})));
  await part(tester, 'alerts, offered once', () async {
    phoneChoices.offeredAlerts = false;
    // A page that opens reads the account's computers, and this one is not
    // among them: it speaks up after that.
    await tap(find.text('Activity'));
    tell([]);
    await see(tester, find.text('Get alerts when Somme is closed?'));
    await shot(tester, '123-offer');
    await light('123-offer-light');
    await tap(find.text('Turn On'));
    await until(tester, () => find.text('Turn On').evaluate().isEmpty, 'the offer to go');
    expect((await phones()).single, allOf(containsPair('asks', true), containsPair('fails', true)));
  });

  await part(tester, 'an alert that was tapped', () async {
    await tap(find.text('Library'));
    alerts.tapped.value = (about: 'ask', on: 'laptop');
    await settle(tester, 600);
    expect(find.byType(AskSheet), findsNothing);
    // The computer says what it is once there is a link.
    tell([
      {
        'id': 7,
        'who': 'Claude Code',
        'host': 'web-1',
        'script': 'systemctl restart shop',
        'reason': 'It restarts a service.',
        'since': DateTime.now().millisecondsSinceEpoch,
      },
    ]);
    await see(tester, find.byType(AskSheet));
    await settle(tester, 600);
    await shot(tester, '124-tapped');
    tell([]);
    await until(tester, () => find.byType(AskSheet).evaluate().isEmpty, 'the question to go');
    // Any other one only shows the page.
    await tap(find.text('Library'));
    alerts.tapped.value = (about: 'failed', on: 'laptop');
    await see(tester, find.text('Earlier').evaluate().isEmpty ? find.text('Activity') : find.text('Earlier'));
    await settle(tester, 400);
    expect(alerts.tapped.value, isNull);
  });

  await part(tester, 'signing out ends alerts', () async {
    core.account.value = await data.signOut();
    await settle(tester, 1500);
    expect(await phones(), isEmpty);
  });
}
