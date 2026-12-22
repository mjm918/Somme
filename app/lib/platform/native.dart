import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../theme/tokens.dart';

/// What only the system can do for the app: notes in its notification
/// center, and the bar over every app while an agent uses the screen.
class Native {
  Native._();

  static const _channel = MethodChannel('somme/native');
  static bool _started = false;

  /// Run when the user presses Stop in the bar.
  static void Function()? onStopScreen;

  static void _start() {
    if (_started) return;
    _started = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'stopScreen') onStopScreen?.call();
      if (call.method == 'reduceMotion') Motion.systemReduce = call.arguments == true;
    });
  }

  /// Posts a note to the system's notification center. A newer note with
  /// the same title replaces the older one. Tests post nothing.
  static Future<void> notify(String title, String body) {
    if (core.testing) return Future.value();
    if (Platform.isLinux) return _linuxNote(title, body);
    if (Platform.isWindows) return _windowsNote(title, body);
    return _send('notify', {'title': title, 'body': body});
  }

  /// Reads the Mac's "Reduce motion", and follows it when it changes.
  static Future<void> watchMotion() async {
    if (!Platform.isMacOS) return;
    _start();
    try {
      Motion.systemReduce = await _channel.invokeMethod<bool>('reduceMotion') ?? false;
    } on Object {
      // An older system side: motion as usual.
    }
  }

  /// The picture on the clipboard, or null. Only the Mac says so far.
  static Future<Uint8List?> pasteImage() async {
    if (!Platform.isMacOS) return null;
    _start();
    try {
      return await _channel.invokeMethod<Uint8List>('pasteImage');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The name of a clipboard of its own for a test, so it leaves the
  /// user's alone.
  @visibleForTesting
  static String? testBoard;

  /// Files on this computer that hold the pictures a paste into a terminal
  /// means: picture files copied in Finder, or a copied picture saved to a
  /// new file. Empty when the clipboard holds text or nothing. Only the Mac
  /// says so far.
  static Future<List<String>> pastePictures() async {
    if (!Platform.isMacOS) return const [];
    _start();
    try {
      final found = await _channel.invokeListMethod<Map<Object?, Object?>>('pastePictures', {'board': testBoard});
      final paths = <String>[];
      for (final picture in found ?? const <Map<Object?, Object?>>[]) {
        if (picture['path'] case final String path) {
          paths.add(path);
        } else if (picture case {'bytes': final Uint8List bytes, 'ending': final String ending}) {
          // A folder of its own that only the user may look into. The system
          // clears it out after some days.
          final dir = await Directory.systemTemp.createTemp('somme-');
          final file = File('${dir.path}/picture.$ending');
          await file.writeAsBytes(bytes, flush: true);
          paths.add(file.path);
        }
      }
      return paths;
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Shows the bar that says [who] uses this computer's screen, or takes
  /// it away when [who] is null.
  static Future<void> screenBar(String? who) {
    if (core.testing) return Future.value();
    if (Platform.isMacOS) return _send('screenBar', {'who': who});
    // Only the Mac draws the bar over other apps so far. Elsewhere a note
    // says it, and Esc stops the agent all the same.
    if (who == null) return Future.value();
    return notify('Somme is controlling this computer', 'For $who. Press Esc to stop.');
  }

  /// Linux desktops take notes from `notify-send`. Where it is missing,
  /// the app's own note is all there is.
  static Future<void> _linuxNote(String title, String body) async {
    try {
      await Process.run('notify-send', [
        '--app-name=Somme',
        '--icon=app.somme.desktop',
        // A newer note with the same title takes the older one's place.
        '--hint=string:x-canonical-private-synchronous:$title',
        '--',
        title,
        body,
      ]);
    } on Object {
      // No notify-send here.
    }
  }

  /// Shows a Windows toast. The words go in by the environment, so nothing
  /// in them is read as script.
  static const _toast = r'''
$ErrorActionPreference = 'Stop'
[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
[void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
$title = [System.Security.SecurityElement]::Escape($env:SOMME_NOTE_TITLE)
$body = [System.Security.SecurityElement]::Escape($env:SOMME_NOTE_BODY)
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml("<toast><visual><binding template='ToastGeneric'><text>$title</text><text>$body</text></binding></visual></toast>")
$toast = New-Object Windows.UI.Notifications.ToastNotification $xml
$from = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($from).Show($toast)
''';

  static Future<void> _windowsNote(String title, String body) async {
    try {
      await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', _toast],
        environment: {'SOMME_NOTE_TITLE': title, 'SOMME_NOTE_BODY': body},
      );
    } on Object {
      // No PowerShell here.
    }
  }

  static Future<void> _send(String method, Map<String, Object?> args) async {
    if (core.testing) return;
    _start();
    try {
      await _channel.invokeMethod<void>(method, args);
    } on Object {
      // No one answers where the system side is not written yet. The app
      // shows its own note either way.
    }
  }
}
