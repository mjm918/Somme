import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemEntity;

import 'package:flutter/painting.dart' show Axis;

import '../features/terminal/term_controller.dart';
import '../features/terminal/term_tab.dart';
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/terminal.dart' as term;
import 'core.dart';

/// Brings the terminal tabs back after Somme was updated or force quit.
///
/// Shells on this computer went on running, and show as they are now. A
/// server or another computer is connected to again, once the vault is
/// open. Quitting Somme ends all of it, so then nothing comes back.
class OpenTerms {
  OpenTerms(this.work);
  final Workspace work;

  /// A change is written down this long after it, with all that came since.
  static const _wait = Duration(seconds: 2);

  /// Starts in a row that did not last until the tabs were written down
  /// anew. After this many, what comes back may be what ends Somme.
  static const _mostTries = 3;

  /// Somme has started well once it ran this long.
  static const _well = Duration(seconds: 30);
  int _tries = 0;

  Timer? _soon;
  String? _saved;
  bool _on = false;

  /// Tabs with a pane that needs the vault, by their place in the row.
  final List<(int, Map<String, dynamic>, TermTab?)> _waiting = [];

  /// Where in the row each tab that came back was.
  final Map<TermTab, int> _places = {};

  // ------------------------------------------------------------ writing

  /// Something about the tabs changed: they are written down in a moment.
  void changed() {
    if (!_on) return;
    _soon ??= Timer(_wait, save);
  }

  /// Writes the tabs down now.
  void save() {
    _soon?.cancel();
    _soon = null;
    if (!_on) return;
    final text = jsonEncode(_written());
    if (text == _saved) return;
    _saved = text;
    data.openTabsSave(tabs: text);
  }

  /// Somme is quit: its terminals end, and none comes back.
  void forget() {
    _on = false;
    _soon?.cancel();
    data.openTabsSave(tabs: null);
  }

  Map<String, dynamic> _written() {
    final tabs = <Map<String, dynamic>>[];
    int? front;
    for (final tab in work.termTabs) {
      final waits = _waiting.where((one) => one.$3 == tab).firstOrNull;
      final made = waits?.$2 ?? _tab(tab);
      if (made == null) continue;
      if (tab == (work.termTab ?? work.last)) front = tabs.length;
      tabs.add(made);
    }
    tabs.addAll(_waiting.where((one) => one.$3 == null).map((one) => one.$2));
    return {'tabs': tabs, 'front': ?front, if (_tries > 0) 'tries': _tries};
  }

  /// A tab, or null when nothing in it can come back.
  static Map<String, dynamic>? _tab(TermTab tab) {
    final panes = <TermController>[];
    final root = _node(tab.root, panes);
    if (root == null) return null;
    int? at(TermController? pane) {
      final found = pane == null ? -1 : panes.indexOf(pane);
      return found < 0 ? null : found;
    }

    return {
      'root': root,
      if (tab.name != null) 'name': tab.name,
      if (tab.pinned) 'pinned': true,
      'pane': ?at(tab.pane),
      'big': ?at(tab.maximized),
      if (tab.minimized.isNotEmpty) 'small': [for (final pane in tab.minimized) ?at(pane)],
    };
  }

  static Map<String, dynamic>? _node(PaneNode node, List<TermController> panes) {
    switch (node) {
      case PaneLeaf(:final term):
        final made = _pane(term);
        if (made != null) panes.add(term);
        return made;
      case PaneSplit(:final axis, :final children, :final parts):
        final made = <Map<String, dynamic>>[], sizes = <double>[];
        for (final (i, child) in children.indexed) {
          final one = _node(child, panes);
          if (one == null) continue;
          made.add(one);
          sizes.add(parts[i]);
        }
        if (made.length < 2) return made.firstOrNull;
        return {'across': axis == Axis.horizontal, 'of': made, 'parts': sizes};
    }
  }

  /// One terminal. One with administrator rights is not opened again by
  /// itself, and a recording has nothing to go on with.
  static Map<String, dynamic>? _pane(TermController pane) {
    if (pane.admin || pane.replay) return null;
    if (pane.hostId != null) return {'host': pane.hostId};
    if (pane.deviceId != null) return {'device': pane.deviceId, 'tab': ?pane.joinedTab};
    if (!pane.local) return null;
    return {'kept': ?pane.kept, 'dir': ?(pane.frame?.cwd ?? term.termCurrentDir(id: pane.id))};
  }

  // ------------------------------------------------------------ reading

  /// Opens what the last Somme had open, when it was not quit. False when
  /// there is nothing to bring back.
  Future<bool> open() async {
    var waiting = <String>{};
    try {
      waiting = {...await term.termWaiting()};
    } on Object {
      // None is there.
    }
    final (:tabs, :front, :tries) = _read(data.openTabsLoad());
    _on = true;
    if (tries >= _mostTries) {
      core.notes.show(
        waiting.isEmpty
            ? 'Somme closed several times while it opened your last terminals again, so it started without them.'
            : 'Somme closed several times while it opened your last terminals again, so it started without them. They run on until you quit Somme.',
        bad: true,
      );
      return false;
    }
    // Turned off, only a shell that still runs shows: it must not be lost.
    final all = core.settings.flag('resumeTerminals') ? tabs : const <Map<String, dynamic>>[];
    if (all.isEmpty && waiting.isEmpty) return false;
    _tries = tries + 1;
    data.openTabsSave(tabs: jsonEncode({'tabs': tabs, 'front': ?front, 'tries': _tries}));
    Timer(_well, () {
      _tries = 0;
      changed();
    });

    TermTab? ahead;
    for (final (place, written) in all.indexed) {
      final tab = _open(written, waiting);
      if (tab != null) _places[tab] = place;
      if (tab != null && place == front) ahead = tab;
      if (_needsVault(written['root'])) _waiting.add((place, written, tab));
      if (tab == null && place == front) _frontWaits = place;
    }
    // Shells that were opened just before the end, and not written down.
    for (final kept in waiting) {
      _resume(kept, null);
    }
    work.cameBack(ahead);
    changed();
    return work.termTabs.isNotEmpty || waits;
  }

  static ({List<Map<String, dynamic>> tabs, int? front, int tries}) _read(String? text) {
    try {
      if (jsonDecode(text ?? '') case {'tabs': final List tabs} && final Map all) {
        final (front, tries) = (all['front'], all['tries']);
        return (
          tabs: [
            for (final tab in tabs)
              if (tab is Map<String, dynamic> && tab['root'] is Map<String, dynamic>) tab,
          ],
          front: front is int ? front : null,
          tries: tries is int ? tries : 0,
        );
      }
    } on FormatException {
      // Written by no Somme.
    }
    return (tabs: const [], front: null, tries: 0);
  }

  static bool _needsVault(Object? node) => switch (node) {
    {'of': final List all} => all.any(_needsVault),
    {'host': String _} || {'device': String _} => true,
    _ => false,
  };

  /// The panes of a tab that can open now, in a tab. Null with none.
  TermTab? _open(Map<String, dynamic> written, Set<String> waiting) {
    final panes = <TermController?>[];
    final root = _build(written['root'], panes, (node) => _local(node, waiting));
    return root == null ? null : _show(written, root, panes);
  }

  TermTab _show(Map<String, dynamic> written, PaneNode root, List<TermController?> panes) {
    final tab = work.addBack(root);
    _dress(tab, written, panes);
    return tab;
  }

  /// Names the tab and sets its panes as they were.
  static void _dress(TermTab tab, Map<String, dynamic> written, List<TermController?> panes) {
    TermController? at(Object? place) => place is int && place >= 0 && place < panes.length ? panes[place] : null;
    if (written['name'] case final String name) tab.rename(name);
    if (written['pinned'] == true) tab.setPinned(true);
    final small = switch (written['small']) {
      final List all => [for (final place in all) ?at(place)],
      _ => const <TermController>[],
    };
    tab.arrange(pane: at(written['pane']), maximized: at(written['big']), minimized: small);
  }

  /// The panes of `node`, made by `make`. The ones it makes none for are
  /// left out, with a null in `panes`.
  static PaneNode? _build(Object? node, List<TermController?> panes, TermController? Function(Map<String, dynamic> node) make) {
    if (node is! Map<String, dynamic>) return null;
    final of = node['of'];
    if (of is! List) {
      final made = make(node);
      panes.add(made);
      return made == null ? null : PaneLeaf(made);
    }
    final sizes = node['parts'];
    final children = <PaneNode>[], parts = <double>[];
    for (final (i, child) in of.indexed) {
      final made = _build(child, panes, make);
      if (made == null) continue;
      children.add(made);
      final size = sizes is List && i < sizes.length ? sizes[i] : null;
      parts.add(size is num && size.isFinite && size > 0 ? size.toDouble() : 1 / of.length);
    }
    if (children.length < 2) return children.firstOrNull;
    final sum = parts.fold<double>(0, (a, b) => a + b);
    return PaneSplit(node['across'] == false ? Axis.vertical : Axis.horizontal, children, [for (final part in parts) part / sum]);
  }

  /// A shell on this computer: the one that went on, or a new one in the
  /// same folder.
  TermController? _local(Map<String, dynamic> node, Set<String> waiting) {
    if (node['host'] != null || node['device'] != null) return null;
    final dir = switch (node['dir']) {
      final String dir when FileSystemEntity.isDirectorySync(dir) => dir,
      _ => null,
    };
    final kept = node['kept'];
    try {
      final id = kept is String && waiting.remove(kept) ? term.termResume(kept: kept, dir: dir) : term.termOpenLocal(dir: dir);
      return TermController(id, label: 'Terminal', local: true);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  void _resume(String kept, String? dir) {
    try {
      work.addBack(PaneLeaf(TermController(term.termResume(kept: kept, dir: dir), label: 'Terminal', local: true)));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  /// The tab that was in front, when it is one that waits, and whether it
  /// comes to the front again.
  int? _frontWaits;
  bool showsFront = false;

  /// Something waits for the vault.
  bool get waits => _waiting.isNotEmpty;

  /// The pinned servers among what waits. They stay pinned.
  Iterable<String> get waitingPins sync* {
    for (final (_, written, tab) in _waiting) {
      if (tab == null && written['pinned'] == true) yield* _firstHost(written['root']);
    }
  }

  static Iterable<String> _firstHost(Object? node) => switch (node) {
    {'of': [final Object? first, ...]} => _firstHost(first),
    {'host': final String host} => [host],
    _ => const [],
  };

  /// Connects to the servers and other computers once the vault is open and
  /// what is saved was read.
  void openWaiting() {
    if (!waits) return;
    final waiting = [..._waiting];
    _waiting.clear();
    for (final (place, written, tab) in waiting) {
      if (tab != null && !work.tabs.contains(tab)) continue; // Closed since.
      final here = [...?tab?.panes];
      final left = [...here];
      final panes = <TermController?>[];
      final root = _build(written['root'], panes, (node) {
        if (_needsVault(node)) return _remote(node);
        // The local ones are open already, in the same order.
        return left.isEmpty ? null : left.removeAt(0);
      });
      if (root == null) continue;
      if (tab == null) {
        _places[_show(written, root, panes)] = place;
      } else if (tab.grow(root)) {
        _dress(tab, written, panes);
      }
    }
    work.sortBack(_places);
    if (showsFront && work.active == null && work.tabs.isNotEmpty) {
      final front = _places.entries.where((one) => one.value == _frontWaits).firstOrNull?.key;
      work.show(front ?? work.tabs.first);
    }
    showsFront = false;
    changed();
  }

  /// A terminal on a saved host or another computer. One that is not there
  /// any more is left out.
  TermController? _remote(Map<String, dynamic> node) {
    try {
      if (node['host'] case final String id) {
        final host = core.library.host(id);
        return host == null || !work.canOpen(host) ? null : work.hostPane(host);
      }
      final device = core.devices.others.where((device) => device.id == node['device']).firstOrNull;
      if (device == null) return null;
      final tab = node['tab'];
      return tab is int ? work.joinedPane(device.id, device.name, tab) : work.devicePane(device.id, device.name);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }
}
