import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/voice.dart' as vo;
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/pressable.dart';
import '../files/files_page.dart' show sizeText;
import '../github/github_widgets.dart' show Busy;
import '../settings/parts.dart';
import '../settings/settings_page.dart' show SettingRow;
import '../terminal/terminal_view.dart' show Pane;

// Voice typing: talk, and the words go into the command box. The speech
// model runs on this computer, so nothing said is sent anywhere.

/// The shortcut, as shown in hints.
final voiceShortcut = os.isMac ? '⌘⇧Space' : 'Ctrl+Shift+Space';

/// What voice typing is doing, for the whole app: there is one microphone.
class VoiceHub extends ChangeNotifier {
  vo.VoiceDto? state;

  /// Asks the core again. Called when it says something changed.
  void refresh() {
    try {
      state = vo.voiceState();
    } on Object {
      state = null;
    }
    notifyListeners();
  }

  vo.VoicePhase get phase => state?.phase ?? vo.VoicePhase.idle;

  /// The model picked in settings is downloaded.
  bool get ready => state?.ready ?? false;
  bool listeningFor(int term) => phase == vo.VoicePhase.listening && state?.owner == term;
  bool writingFor(int term) => phase == vo.VoicePhase.writing && state?.owner == term;

  /// The model picked in settings: `best` or `small`.
  String get chosen => core.settings.text('voiceModel', 'best');

  /// A model's download size, like "575 MB".
  String size(String model) => (model == 'small' ? state?.smallSize : state?.bestSize) ?? '';

  /// Picks a model and downloads it. Says why when it can't.
  void download(String model) {
    core.settings.set({'voiceModel': model});
    try {
      vo.voiceDownload(name: model);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    refresh();
  }
}

final voice = VoiceHub();

/// The mic at the end of the chips over the command box. A click starts
/// and stops listening for the terminal [term].
class MicChip extends StatelessWidget {
  const MicChip({super.key, required this.term, required this.pane, required this.offer, required this.onTap});
  final int term;
  final Pane pane;

  /// The offer to download the model shows.
  final bool offer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final style = TextStyle(fontSize: 11.5 * t.uiScale, height: 1.2, color: pane.dim, letterSpacing: sfTracking(11.5));
    return ListenableBuilder(
      listenable: voice,
      builder: (context, _) {
        final listening = voice.listeningFor(term), writing = voice.writingFor(term);
        final download = voice.state?.download;
        final share = download == null ? null : '${download.done * 100 ~/ math.max(download.total, 1)}%';
        return Tooltip(
          message: listening ? 'Listening. Let go of Space, or click, to stop' : 'Voice typing: hold Space and talk ($voiceShortcut)',
          waitDuration: const Duration(milliseconds: 700),
          child: Pressable(
            onTap: writing ? null : onTap,
            radius: 6,
            label: 'Voice typing',
            builder: (context, s) => AnimatedContainer(
              duration: Motion.of(110),
              curve: Motion.smooth,
              height: 20,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: listening ? pane.bad.withValues(alpha: s.hovered ? .26 : .18) : (offer ? pane.fill2 : (s.hovered ? pane.fill : const Color(0x00000000))),
                borderRadius: rounded(6),
              ),
              child: listening
                  ? VoiceWave(color: pane.bad)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (writing) ...[
                          const Busy(size: 10),
                          const SizedBox(width: 6),
                          Text('Writing…', style: style),
                        ] else ...[
                          AppIcon(LucideIcons300.mic, size: 12, color: offer ? pane.accent : pane.faint),
                          if (share != null) ...[const SizedBox(width: 5), Text(share, style: style)],
                        ],
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// Bars that rise and fall with the microphone. They keep moving a little,
/// so they show it is listening even in a quiet room.
class VoiceWave extends StatefulWidget {
  const VoiceWave({super.key, required this.color});
  final Color color;

  @override
  State<VoiceWave> createState() => _VoiceWaveState();
}

class _VoiceWaveState extends State<VoiceWave> with SingleTickerProviderStateMixin {
  /// How tall each bar is next to the middle one, so the wave rises in the centre.
  static const _shape = [0.35, 0.55, 0.75, 0.9, 1.0, 0.9, 0.75, 0.55, 0.35];

  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  double _level = 0, _time = 0;

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration now) {
    final passed = (now - _last).inMicroseconds / 1e6;
    _last = now;
    // Falls back slowly, so the wave moves smoothly.
    final heard = vo.voiceLevel();
    setState(() {
      _level = math.max(heard, _level * math.pow(0.8, passed / 0.05));
      _time = now.inMicroseconds / 1e6;
    });
  }

  @override
  Widget build(BuildContext context) {
    final loud = math.sqrt(_level * 12).clamp(0.0, 1.0);
    return SizedBox(
      height: 14,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, shape) in _shape.indexed) ...[
            if (i > 0) const SizedBox(width: 2),
            Container(
              width: 2,
              height: 3 + 11 * shape * (0.15 + 0.85 * loud) * (0.6 + 0.4 * math.sin(_time * 9 + i * 0.9)),
              decoration: BoxDecoration(color: widget.color, borderRadius: rounded(1)),
            ),
          ],
        ],
      ),
    );
  }
}

/// The offer to download the speech model, over the command box.
class VoiceOffer extends StatelessWidget {
  const VoiceOffer({super.key, required this.pane, required this.onClose, required this.onStart});
  final Pane pane;
  final VoidCallback onClose;

  /// Starts listening, once the model is here.
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final text = TextStyle(fontSize: 12.5 * t.uiScale, height: 1.45, color: pane.fg.withValues(alpha: .9));
    final small = TextStyle(fontSize: 11.5 * t.uiScale, height: 1.4, color: pane.dim);
    return ListenableBuilder(
      listenable: voice,
      builder: (context, _) {
        final state = voice.state;
        final download = state?.download;
        final List<Widget> body;
        if (download != null) {
          body = [
            Text('Downloading the speech model… ${sizeText(download.done)} of ${sizeText(download.total)}', style: text),
            const SizedBox(height: 8),
            _Bar(download.total == 0 ? 0 : (download.done / download.total).clamp(0, 1).toDouble(), pane),
            const SizedBox(height: 10),
            Row(
              children: [
                _PaneButton('Stop download', pane: pane, onTap: vo.voiceCancelDownload),
                const SizedBox(width: 8),
                _PaneButton('Hide', pane: pane, quiet: true, onTap: onClose),
              ],
            ),
          ];
        } else if (voice.ready) {
          body = [
            Text('The speech model is ready. Hold Space and talk, then let go. Or click the mic or press $voiceShortcut to start and stop.', style: text),
            const SizedBox(height: 10),
            Row(
              children: [
                _PaneButton('Start talking', icon: LucideIcons300.mic, pane: pane, primary: true, onTap: onStart),
                const SizedBox(width: 8),
                _PaneButton('Close', pane: pane, quiet: true, onTap: onClose),
              ],
            ),
          ];
        } else {
          body = [
            Text(
              'Talk, and your words are typed here. The speech model runs on this computer, so nothing you say leaves it. It is downloaded once.',
              style: text,
            ),
            if (state?.downloadError case final String error) ...[const SizedBox(height: 6), Text(error, style: small.copyWith(color: pane.bad))],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _PaneButton('Download (${voice.size('best')})', icon: LucideIcons300.download, pane: pane, primary: true, onTap: () => voice.download('best')),
                _PaneButton('Small model (${voice.size('small')})', pane: pane, onTap: () => voice.download('small')),
                _PaneButton('Not now', pane: pane, quiet: true, onTap: onClose),
              ],
            ),
            const SizedBox(height: 8),
            Text('The small model is less accurate, but quicker on older computers.', style: small),
          ];
        }
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 9),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
          decoration: BoxDecoration(
            color: pane.fill,
            borderRadius: rounded(10),
            border: Border.all(color: pane.line, width: .5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AppIcon(LucideIcons300.mic, size: 12, color: pane.dim),
                  const SizedBox(width: 6),
                  Text('Voice typing', style: small.copyWith(fontWeight: FontWeight.w600)),
                ],
              ),
              const SizedBox(height: 6),
              ...body,
            ],
          ),
        );
      },
    );
  }
}

/// A button drawn in the terminal's own colors.
class _PaneButton extends StatelessWidget {
  const _PaneButton(this.label, {required this.pane, required this.onTap, this.icon, this.primary = false, this.quiet = false});
  final String label;
  final Pane pane;
  final VoidCallback onTap;
  final IconData? icon;
  final bool primary, quiet;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final ink = primary ? pane.bg : pane.fg.withValues(alpha: quiet ? .7 : .92);
    return Pressable(
      onTap: onTap,
      radius: 7,
      label: label,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.of(110),
        curve: Motion.smooth,
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: primary
              ? pane.accent.withValues(alpha: s.pressed ? .8 : (s.hovered ? .92 : 1))
              : pane.fg.withValues(alpha: quiet ? (s.hovered ? .07 : 0) : (s.hovered ? .13 : .085)),
          borderRadius: rounded(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[AppIcon(icon, size: 12, color: ink), const SizedBox(width: 6)],
            Text(
              label,
              style: TextStyle(fontSize: 12 * t.uiScale, height: 1.2, color: ink, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

/// How much of the download is here.
class _Bar extends StatelessWidget {
  const _Bar(this.part, this.pane);
  final double part;
  final Pane pane;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: rounded(2),
    child: Container(
      height: 4,
      color: pane.fill2,
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: part,
        heightFactor: 1,
        child: ColoredBox(color: pane.accent),
      ),
    ),
  );
}

/// Settings: the model, the language, and the download.
class VoiceSettings extends StatelessWidget {
  const VoiceSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([voice, core.settings]),
      builder: (context, _) {
        final s = core.settings;
        final state = voice.state;
        final model = voice.chosen;
        final download = state?.download;
        final languages = vo.voiceLanguages();
        final language = s.text('voiceLanguage', 'auto');
        final String status;
        final Widget button;
        if (download != null) {
          status = 'Downloading… ${sizeText(download.done)} of ${sizeText(download.total)}';
          button = SetButton('Stop', onTap: vo.voiceCancelDownload);
        } else if (voice.ready) {
          status = 'Downloaded (${voice.size(model)})';
          button = SetButton(
            'Delete',
            icon: LucideIcons300.trash2,
            onTap: () {
              vo.voiceDelete(name: model);
              voice.refresh();
            },
          );
        } else {
          status = 'Not downloaded (${voice.size(model)})';
          button = SetButton('Download', icon: LucideIcons300.download, primary: true, onTap: () => voice.download(model));
        }
        return SettingGroup(
          'Voice typing',
          note:
              'Click the mic in the command box, or press $voiceShortcut, and talk. Press it again to stop, and your words are typed in. '
              'The speech model runs on this ${os.deviceWord}, so nothing you say is sent anywhere.',
          children: [
            SettingRow(
              title: 'Model',
              note: 'Best is the most accurate. Small is quicker on older computers.',
              control: SizedBox(
                width: 210,
                child: WSelect<String>(
                  value: model,
                  height: 28,
                  choices: const [Choice('best', 'Best (large-v3-turbo)'), Choice('small', 'Small, for older computers')],
                  onChanged: (value) {
                    s.set({'voiceModel': value});
                    voice.refresh();
                  },
                ),
              ),
            ),
            SettingRow(
              title: 'Language',
              note: 'Picking yours is quicker and more accurate than letting it guess.',
              control: SizedBox(
                width: 210,
                child: WSelect<String>(
                  value: languages.any((one) => one.code == language) ? language : 'auto',
                  height: 28,
                  choices: [for (final one in languages) Choice(one.code, one.name)],
                  onChanged: (value) => s.set({'voiceLanguage': value}),
                ),
              ),
            ),
            SettingRow(title: 'Speech model', note: state?.downloadError == null ? status : '$status\n${state!.downloadError}', control: button),
          ],
        );
      },
    );
  }
}
