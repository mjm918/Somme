import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show confirm;
import '../../src/rust/api/data.dart' as data;
import '../../src/rust/api/terminal.dart' as rs;
import '../../theme/app_themes.dart';
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../settings/parts.dart' show FontPick, NumberField, chooseAppTheme, chooseTermTheme, fontMissingNote;
import 'term_controller.dart';

const double sidePanelWidth = 284;

enum SidePart { snippets, logs, look }

/// The part of the panel that shows. Kept while the panel is hidden, and
/// set from a menu to open it on the logs.
final sidePart = ValueNotifier<SidePart>(SidePart.snippets);

/// The panel on the right of a terminal: snippets to paste or run, this
/// host's recorded sessions, and quick font and theme changes.
class SidePanel extends StatefulWidget {
  const SidePanel({super.key, required this.term});

  /// The terminal with the keyboard. Snippets go to it, and the logs are
  /// those of its host.
  final TermController term;

  @override
  State<SidePanel> createState() => _SidePanelState();
}

class _SidePanelState extends State<SidePanel> {
  SidePart get _part => sidePart.value;
  final _search = TextEditingController();

  List<data.LogDto> _logs = const [];
  bool _logsRead = false;
  int _round = 0;

  late final List<String> _termThemes = [for (final t in rs.termThemes()) t.name];

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    sidePart.addListener(_partChanged);
    if (_part == SidePart.logs) _readLogs();
  }

  void _partChanged() {
    if (!mounted) return;
    setState(() {});
    // A session started since the last look adds a log.
    if (_part == SidePart.logs) _readLogs();
  }

  @override
  void didUpdateWidget(SidePanel old) {
    super.didUpdateWidget(old);
    // The list follows the terminal in front, so it is about its host.
    if (old.term.hostId != widget.term.hostId && _part == SidePart.logs) _readLogs();
  }

  @override
  void dispose() {
    sidePart.removeListener(_partChanged);
    _search.dispose();
    super.dispose();
  }

  void _show(SidePart part) {
    if (sidePart.value == part) {
      if (part == SidePart.logs) _readLogs();
      return;
    }
    sidePart.value = part;
  }

  Future<void> _readLogs() async {
    final round = ++_round;
    try {
      final logs = await data.logsList(hostId: widget.term.hostId);
      if (!mounted || round != _round) return;
      setState(() {
        _logs = logs;
        _logsRead = true;
      });
    } on Object catch (e) {
      if (mounted) core.notes.show(sayError(e), bad: true);
    }
  }

  Future<void> _deleteLogs(List<data.LogDto> logs, String title) async {
    final yes = await confirm(context, title: title, text: 'Deleted logs cannot be brought back.', action: 'Delete');
    if (!yes) return;
    try {
      await data.logsDelete(files: [for (final log in logs) log.file]);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    await _readLogs();
  }

  /// Whose logs the list shows.
  String get _logsTitle {
    final id = widget.term.hostId;
    if (id == null) return 'Local terminal';
    return core.library.host(id)?.label ?? (_logs.isEmpty ? 'This server' : _logs.first.label);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget tab(IconData icon, String name, SidePart part) =>
        WIconButton(icon: icon, label: name, size: 28, iconSize: 14, active: _part == part, onTap: () => _show(part));
    return GlassPanel(
      radius: 12,
      child: SizedBox(
        width: sidePanelWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 6, 7),
              child: Row(
                children: [
                  tab(LucideIcons300.squareCode, 'Snippets', SidePart.snippets),
                  const SizedBox(width: 2),
                  tab(LucideIcons300.clock, 'Logs', SidePart.logs),
                  const SizedBox(width: 2),
                  tab(LucideIcons300.palette, 'Appearance', SidePart.look),
                ],
              ),
            ),
            Container(height: 1, color: t.line),
            Expanded(
              child: Swap(
                child: KeyedSubtree(
                  key: ValueKey(_part),
                  child: switch (_part) {
                    SidePart.snippets => _snippets(context),
                    SidePart.logs => _logsList(context),
                    SidePart.look => _look(context),
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ snippets

  Widget _snippets(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: core.library,
      builder: (context, _) {
        final all = core.library.snippets;
        final query = _search.text.trim().toLowerCase();
        final shown = [
          for (final s in all)
            if (query.isEmpty || s.label.toLowerCase().contains(query) || s.script.toLowerCase().contains(query)) s,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
              child: WField(
                controller: _search,
                hint: 'Search snippets',
                height: 28,
                radius: 8,
                fontSize: 12.5,
                leading: AppIcon(LucideIcons300.search, size: 13, color: t.t3),
                padding: const EdgeInsets.only(left: 9, right: 4),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 0, 10, 4),
              child: Text('Click to paste. Press ▶ to run.', style: t.caption),
            ),
            Expanded(
              child: shown.isEmpty
                  ? _Empty(all.isEmpty ? 'No snippets yet.' : 'No matches.')
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final s = shown[i];
                        final first = s.script.split('\n').map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => '');
                        return Pressable(
                          onTap: () => widget.term.insert(s.script),
                          radius: 7,
                          builder: (context, st) => AnimatedContainer(
                            duration: Motion.fast,
                            curve: Motion.smooth,
                            padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                            decoration: BoxDecoration(color: st.hovered ? t.f2 : t.f2.withValues(alpha: 0), borderRadius: rounded(7)),
                            child: Row(
                              children: [
                                AppIcon(LucideIcons300.squareCode, size: 14, color: t.t3),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.25)),
                                      const SizedBox(height: 2),
                                      Text(
                                        first,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: t.code.copyWith(fontSize: 11 * t.uiScale, color: t.t3),
                                      ),
                                    ],
                                  ),
                                ),
                                WIconButton(icon: LucideIcons300.play, label: 'Run', size: 24, iconSize: 12, onTap: () => widget.term.run(s.script)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Container(height: 1, color: t.line),
            Padding(
              padding: const EdgeInsets.all(8),
              child: WButton(
                label: all.isEmpty ? 'New snippet' : 'Manage snippets',
                icon: LucideIcons300.plus,
                height: 28,
                expand: true,
                onTap: () => core.work.go(Section.snippets),
              ),
            ),
          ],
        );
      },
    );
  }

  // ------------------------------------------------------------ logs

  Widget _logsList(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: core.settings,
      builder: (context, _) {
        final recording = core.settings.flag('logSessions');
        final local = widget.term.hostId == null;
        final String empty = !recording
            ? 'Recording is off. Turn it on to keep a copy of what each session prints.'
            : (local ? 'No logs for local terminals yet. New sessions are recorded.' : 'No logs for this server yet. New sessions are recorded.');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 9, 10, 2),
              child: Text(_logsTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 4, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Record new sessions', style: t.small.copyWith(color: t.tx)),
                  ),
                  WSwitch(value: recording, label: 'Record new sessions', onChanged: (v) => core.settings.set({'logSessions': v})),
                ],
              ),
            ),
            Container(height: 1, color: t.line),
            Expanded(
              child: !_logsRead
                  ? const SizedBox.shrink()
                  : _logs.isEmpty
                  ? _Empty(empty)
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
                      itemCount: _logs.length,
                      itemBuilder: (context, i) {
                        final log = _logs[i];
                        return Pressable(
                          onTap: () => core.work.openLog(log),
                          radius: 7,
                          label: 'Play back',
                          builder: (context, st) => AnimatedContainer(
                            duration: Motion.fast,
                            curve: Motion.smooth,
                            padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                            decoration: BoxDecoration(color: st.hovered ? t.f2 : t.f2.withValues(alpha: 0), borderRadius: rounded(7)),
                            child: Row(
                              children: [
                                AppIcon(LucideIcons300.clock, size: 14, color: t.t3),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(sayWhen(log.startedAt), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.25)),
                                      const SizedBox(height: 2),
                                      Text('${sayAgo(log.startedAt)} · ${saySize(log.size)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                                    ],
                                  ),
                                ),
                                AnimatedOpacity(
                                  opacity: st.hovered ? 1 : 0,
                                  duration: Motion.fast,
                                  curve: Motion.smooth,
                                  child: WIconButton(
                                    icon: LucideIcons300.trash2,
                                    label: 'Delete log',
                                    size: 24,
                                    iconSize: 12,
                                    onTap: () => _deleteLogs([log], 'Delete the log from ${sayWhen(log.startedAt)}?'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (_logs.isNotEmpty) ...[
              Container(height: 1, color: t.line),
              Padding(
                padding: const EdgeInsets.all(8),
                child: WButton(
                  label: 'Delete these logs',
                  icon: LucideIcons300.trash2,
                  height: 28,
                  expand: true,
                  onTap: () => _deleteLogs(_logs, 'Delete all ${_logs.length} logs of $_logsTitle?'),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  // ------------------------------------------------------------ look

  Widget _look(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([core.settings, core.look]),
      builder: (context, _) {
        final s = core.settings;
        void set(String name, Object? value) => s.set({name: value});
        Widget head(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(3, 14, 3, 7),
          child: Text(text, style: t.captionStrong.copyWith(color: t.t2)),
        );
        Widget line(String label, Widget control) => Padding(
          padding: const EdgeInsets.fromLTRB(3, 3, 0, 3),
          child: Row(
            children: [
              Expanded(
                child: Text(label, style: t.small.copyWith(color: t.tx)),
              ),
              control,
            ],
          ),
        );
        final matching = s.flag('terminalMatchesTheme');
        final missing = fontMissingNote;
        // The theme of the mode showing now comes first.
        final dark = t.dark;
        Widget themesOf(bool darkOnes) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            head(darkOnes ? 'Dark app theme' : 'Light app theme'),
            WSelect<String>(
              value: s.text(darkOnes ? 'darkTheme' : 'lightTheme', darkOnes ? defaultDark : defaultLight),
              height: 28,
              choices: [
                for (final theme in [...appThemes, ...s.lookThemes])
                  if (theme.dark == darkOnes) Choice(theme.name, theme.name),
              ],
              onChanged: (v) => chooseAppTheme(v, dark: darkOnes),
            ),
          ],
        );
        return ListView(
          padding: const EdgeInsets.fromLTRB(9, 0, 9, 12),
          children: [
            head('Font'),
            const FontPick(),
            if (missing != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(3, 6, 3, 0),
                child: Text(missing, style: t.caption.copyWith(height: 1.4)),
              ),
            const SizedBox(height: 6),
            line('Use for the whole app', WSwitch(value: s.flag('fontEverywhere'), label: 'Use for the whole app', onChanged: (v) => set('fontEverywhere', v))),
            line('App size', NumberField(value: s.uiFontSize, min: 12, max: 24, onChanged: (v) => set('uiFontSize', v))),
            line('Terminal size', NumberField(value: s.fontSize, min: 8, max: 32, onChanged: (v) => set('fontSize', v))),
            themesOf(dark),
            head('Terminal colors'),
            line('Match app theme', WSwitch(value: matching, label: 'Match app theme', onChanged: (v) => set('terminalMatchesTheme', v))),
            const SizedBox(height: 4),
            // While they follow the app, this shows the scheme in use now.
            // Picking one by hand stops them following it.
            WSelect<String>(
              value: matching ? (core.look.theme?.name ?? '') : s.text('terminalTheme'),
              height: 28,
              // A look the user keeps brings its own scheme, under its name.
              choices: [
                for (final name in _termThemes) Choice(name, name),
                if (core.look.theme?.name case final String own when matching && !_termThemes.contains(own)) Choice(own, own),
              ],
              onChanged: chooseTermTheme,
            ),
            themesOf(!dark),
          ],
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 26, 18, 0),
        child: Text(text, textAlign: TextAlign.center, style: t.small.copyWith(height: 1.45)),
      ),
    );
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// When something happened, like "Oct 18, 2026 12:28". `secs` counts from 1970.
String sayWhen(int secs) {
  final d = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_months[d.month - 1]} ${d.day}, ${d.year} ${two(d.hour)}:${two(d.minute)}';
}

/// How long ago, like "5 min ago" or "3 days ago".
String sayAgo(int secs) {
  final gone = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(secs * 1000));
  String many(int n, String one) => '$n $one${n == 1 ? '' : 's'} ago';
  if (gone.inSeconds < 60) return 'just now';
  if (gone.inMinutes < 60) return '${gone.inMinutes} min ago';
  if (gone.inHours < 24) return many(gone.inHours, 'hour');
  if (gone.inDays < 30) return many(gone.inDays, 'day');
  if (gone.inDays < 365) return many(gone.inDays ~/ 30, 'month');
  return many(gone.inDays ~/ 365, 'year');
}

/// A size in bytes, like "12 KB" or "3.4 MB".
String saySize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var size = bytes / 1024;
  var unit = 0;
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024;
    unit++;
  }
  return '${size >= 10 ? size.round() : size.toStringAsFixed(1)} ${units[unit]}';
}
