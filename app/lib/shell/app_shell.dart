import 'dart:async';
import 'dart:io' show Directory, Platform;
import 'dart:math' as math;
import 'dart:ui' show AppExitType;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart' show CodeEditorTapRegion;
import 'package:window_manager/window_manager.dart';

import '../core/core.dart';
import '../core/work_tab.dart';
import '../features/looks/looks.dart';
import '../features/editor/editor_actions.dart';
import '../features/editor/editor_model.dart' show EditorFile, EditorGroup;
import '../features/editor/editor_pane.dart';
import '../features/editor/file_menu.dart';
import '../features/board/board_keep.dart';
import '../features/board/board_present.dart';
import '../features/board/board_tab.dart';
import '../features/board/board_view.dart';
import '../features/devices/computers_page.dart';
import '../features/files/files_page.dart';
import '../features/git/changes.dart';
import '../features/github/github_model.dart';
import '../features/github/github_widgets.dart';
import '../features/github/profile.dart';
import '../features/hosts/hosts_page.dart';
import '../features/library/forwards_page.dart';
import '../features/library/keychain_page.dart';
import '../features/library/known_hosts_page.dart';
import '../features/library/snippets_page.dart';
import '../features/settings/settings_page.dart';
import '../features/terminal/side_panel.dart';
import '../features/terminal/tab_view.dart';
import '../features/automations/automations_page.dart';
import '../features/notes/floating_notes.dart';
import '../features/notes/note_sheet.dart';
import '../features/notes/notes_model.dart';
import '../features/notes/notes_page.dart';
import '../features/secrets/secrets_page.dart';
import '../features/secrets/term_secrets.dart';
import '../features/terminal/term_tab.dart';
import '../features/update/update.dart';
import '../features/vault/vault_screen.dart';
import '../platform/platform_info.dart' as os;
import '../src/rust/api/terminal.dart' as rs;
import '../theme/dress.dart';
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';
import '../widgets/filled_icons.dart';
import '../widgets/controls.dart';
import '../widgets/host_icon.dart';
import '../widgets/menu.dart';
import '../widgets/motion.dart';
import '../widgets/pressable.dart';
import '../widgets/surfaces.dart';
import 'rail_item.dart';

export 'rail_item.dart' show SidebarRow;

extension SectionLook on Section {
  String get label => switch (this) {
    Section.hosts => 'Hosts',
    Section.files => 'Files',
    Section.keychain => 'Keychain',
    Section.forwards => 'Port Forwarding',
    Section.snippets => 'Snippets',
    Section.knownHosts => 'Known Hosts',
    Section.computers => 'Your computers',
    Section.automations => 'Automations',
    Section.notes => 'Notes',
    Section.secrets => 'Secrets',
    Section.settings => 'Settings',
  };

  IconData get icon => switch (this) {
    Section.hosts => LucideIcons300.server,
    Section.files => LucideIcons300.folderTree,
    Section.keychain => LucideIcons300.keyRound,
    Section.forwards => LucideIcons300.arrowLeftRight,
    Section.snippets => LucideIcons300.squareCode,
    Section.knownHosts => LucideIcons300.fingerprint,
    Section.computers => LucideIcons300.laptop,
    Section.automations => LucideIcons300.workflow,
    Section.notes => LucideIcons300.stickyNote,
    Section.secrets => LucideIcons300.keyRound,
    Section.settings => LucideIcons300.settings,
  };
}

/// The app: sidebar, tabs, and the page or terminal.
class AppShell extends StatelessWidget {
  const AppShell({super.key});

  @override
  Widget build(BuildContext context) {
    final work = core.work;
    final dress = context.tk.dress;
    return CallbackShortcuts(
      bindings: {
        os.appShortcut(LogicalKeyboardKey.keyT): work.openLocal,
        os.appShortcut(LogicalKeyboardKey.keyT, alt: true): work.openAdmin,
        os.appShortcutMore(LogicalKeyboardKey.keyU): () => work.go(Section.automations),
        os.appShortcut(LogicalKeyboardKey.keyN): work.newEditor,
        os.appShortcutMore(LogicalKeyboardKey.keyN): work.newBoard,
        quickNoteKey: quickNote,
        os.appShortcut(LogicalKeyboardKey.keyO): work.pickFiles,
        // Closes the pane with the keyboard, and the tab with its last pane.
        os.appShortcut(LogicalKeyboardKey.keyW): () => closeFront(context),
        os.appShortcutMore(LogicalKeyboardKey.keyW): () => closeFrontTab(context),
        // The Mac quits from its menu bar.
        if (!os.isMac) os.appShortcut(LogicalKeyboardKey.keyQ): () => ServicesBinding.instance.exitApplication(AppExitType.cancelable),
        os.appShortcut(LogicalKeyboardKey.keyD): () => work.split(Axis.horizontal),
        os.appShortcutMore(LogicalKeyboardKey.keyD): () => work.split(Axis.vertical),
        os.appShortcut(LogicalKeyboardKey.bracketRight): () => work.termTab?.step(1),
        os.appShortcut(LogicalKeyboardKey.bracketLeft): () => work.termTab?.step(-1),
        os.appShortcut(LogicalKeyboardKey.keyI, alt: true): () => work.termTab?.toggleBroadcast(),
        os.appShortcut(LogicalKeyboardKey.keyS, shift: true): toggleSidePanel,
        os.appShortcut(LogicalKeyboardKey.keyP): () => core.palette.value = !core.palette.value,
        os.appShortcut(LogicalKeyboardKey.comma): () => work.go(Section.settings),
        os.appShortcut(LogicalKeyboardKey.keyH, shift: true): () => work.go(Section.hosts),
        // The rail's places, in its order.
        os.appShortcut(LogicalKeyboardKey.digit1, alt: true): showTerminals,
        os.appShortcut(LogicalKeyboardKey.digit2, alt: true): showSsh,
        os.appShortcut(LogicalKeyboardKey.digit3, alt: true): () => work.go(Section.automations),
        os.appShortcut(LogicalKeyboardKey.digit4, alt: true): () => work.go(Section.notes),
        os.appShortcut(LogicalKeyboardKey.digit5, alt: true): () => work.go(Section.secrets),
        // Show Sidebar: ⌃⌘S on the Mac, Ctrl+Shift+B elsewhere.
        if (os.isMac) const SingleActivator(LogicalKeyboardKey.keyS, meta: true, control: true): toggleSideList,
        if (!os.isMac) os.appShortcut(LogicalKeyboardKey.keyB): toggleSideList,
        os.appShortcut(LogicalKeyboardKey.keyL, shift: true): lockVault,
        const SingleActivator(LogicalKeyboardKey.tab, control: true): () => work.step(1),
        const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true): () => work.step(-1),
        // With Shift held, the bracket keys come in under either name.
        for (final key in const [LogicalKeyboardKey.bracketRight, LogicalKeyboardKey.braceRight]) os.appShortcutMore(key): () => work.step(1),
        for (final key in const [LogicalKeyboardKey.bracketLeft, LogicalKeyboardKey.braceLeft]) os.appShortcutMore(key): () => work.step(-1),
        for (var i = 0; i < 8; i++)
          os.appShortcut(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i)): () {
            if (i < work.tabs.length) work.show(work.tabs[i]);
          },
        // Nine is the last tab, however many there are.
        os.appShortcut(LogicalKeyboardKey.digit9): () {
          if (work.tabs.isNotEmpty) work.show(work.tabs.last);
        },
      },
      child: _ShellFocus(
        child: CustomMultiChildLayout(
          delegate: _ShellLayout(bar: dress.sidebar, top: _barHeight),
          children: [
            LayoutId(id: _Part.rail, child: const _Sidebar()),
            LayoutId(id: _Part.bar, child: const _TabStrip()),
            LayoutId(id: _Part.body, child: _body(work, dress)),
          ],
        ),
      ),
    );
  }

  /// What is under the toolbar: the list, the page or tab, and the panels
  /// beside it. A look can put the list at the right.
  Widget _body(Workspace work, Dress dress) {
    final gap = 8 * dress.gap, rail = dress.sidebar.place;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        rail == Place.left ? 0 : gap * .5,
        0,
        // The list and the rail bring room of their own.
        dress.listRight || rail == Place.right ? 2 : gap,
        rail == Place.bottom ? 2 : gap,
      ),
      child: ListenableBuilder(
        listenable: work,
        builder: (context, _) {
          const lists = [_TabList(key: ValueKey('tab list')), _PageList(key: ValueKey('page list'))];
          return Row(
            children: [
              if (!dress.listRight) ...lists,
              ListenableBuilder(
                key: const ValueKey('room'),
                listenable: Listenable.merge([fullScreen, sideList, pageBar]),
                builder: (context, _) {
                  final bar = barLayout(fullScreen.value, dress);
                  return AnimatedContainer(
                    duration: Motion.medium,
                    curve: Motion.smooth,
                    width: work.active == null && bar.list == 0 ? bar.title - 4 : (bar.list == 0 && rail != Place.left ? gap * .5 : 0),
                  );
                },
              ),
              Expanded(
                key: const ValueKey('front'),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Offstage(
                      offstage: work.active != null,
                      child: TickerMode(
                        enabled: work.active == null,
                        child: AnimatedSwitcher(
                          duration: Motion.medium,
                          switchOutCurve: Motion.exit,
                          switchInCurve: Motion.smooth,
                          transitionBuilder: (child, animation) => FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: Tween(begin: Motion.reduce ? Offset.zero : const Offset(0, .012), end: Offset.zero).animate(animation),
                              child: child,
                            ),
                          ),
                          layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
                          child: KeyedSubtree(key: ValueKey(work.section), child: _page(work.section)),
                        ),
                      ),
                    ),
                    for (final tab in work.tabs)
                      Offstage(
                        key: ValueKey(tab.id),
                        offstage: tab != work.active,
                        child: TickerMode(
                          enabled: tab == work.active,
                          child: _ShowSoftly(
                            shown: tab == work.active,
                            child: switch (tab) {
                              TermTab() => TermTabView(tab: tab, front: tab == work.active),
                              EditorTab() => EditorPane(group: tab.group, front: tab == work.active, ownTab: true),
                              ChangesTab() => ChangesView(tab: tab),
                              BoardTab() => BoardView(tab: tab, front: tab == work.active),
                              _ => const SizedBox.shrink(),
                            },
                          ),
                        ),
                      ),
                    // Notes float over every tab, under the app's sheets.
                    const FloatingNotes(),
                  ],
                ),
              ),
              const _SidePanelSlot(key: ValueKey('side panel')),
              const _LookChatSlot(key: ValueKey('look chat')),
              if (dress.listRight) ...lists,
            ],
          );
        },
      ),
    );
  }

  /// The pages of saved things ask for the master password first.
  static Widget _page(Section section) => switch (section) {
    Section.hosts => const VaultGate(child: HostsPage()),
    Section.files => const VaultGate(child: FilesPage()),
    Section.keychain => const VaultGate(child: KeychainPage()),
    Section.forwards => const VaultGate(child: ForwardsPage()),
    Section.snippets => const VaultGate(child: SnippetsPage()),
    Section.knownHosts => const VaultGate(child: KnownHostsPage()),
    // The list of computers opens only with the master password.
    Section.computers => const VaultGate(child: ComputersPage()),
    Section.automations => const VaultGate(child: AutomationsPage()),
    // Notes are not secret: they open with the vault locked.
    Section.notes => const NotesPage(),
    Section.secrets => const VaultGate(child: SecretsPage()),
    Section.settings => const SettingsPage(),
  };
}

/// How high the toolbar is. On the Mac the window buttons sit in it.
double get _barHeight => os.isMac ? 46 : 42;

enum _Part { rail, bar, body }

/// Where the side panel, the toolbar and the rest go. The same three parts
/// whatever edge the panel is at, so moving it keeps everything open.
class _ShellLayout extends MultiChildLayoutDelegate {
  _ShellLayout({required this.bar, required this.top});
  final SidebarDress bar;
  final double top;

  @override
  void performLayout(Size size) {
    final thick = bar.thick;
    final rail = switch (bar.place) {
      Place.left => Rect.fromLTWH(0, 0, thick, size.height),
      Place.right => Rect.fromLTWH(size.width - thick, 0, thick, size.height),
      Place.top => Rect.fromLTWH(0, top, size.width, thick),
      Place.bottom => Rect.fromLTWH(0, size.height - thick, size.width, thick),
    };
    final left = bar.place == Place.left ? thick : 0.0, right = bar.place == Place.right ? thick : 0.0;
    final above = top + (bar.place == Place.top ? thick : 0), below = bar.place == Place.bottom ? thick : 0.0;
    void put(_Part part, Rect at) {
      layoutChild(part, BoxConstraints.tight(Size(at.width < 0 ? 0 : at.width, at.height < 0 ? 0 : at.height)));
      positionChild(part, at.topLeft);
    }

    put(_Part.rail, rail);
    put(_Part.bar, Rect.fromLTWH(left, 0, size.width - left - right, top));
    put(_Part.body, Rect.fromLTWH(left, above, size.width - left - right, size.height - above - below));
  }

  @override
  bool shouldRelayout(_ShellLayout old) => old.top != top || old.bar != bar;
}

/// Locks the vault. Terminals stay as they are.
Future<void> lockVault() async {
  if (!core.vault.unlocked) return;
  final error = await core.vault.lock();
  if (error != null) core.notes.show(error, bad: true);
}

/// Fades a tab in when it comes to the front.
class _ShowSoftly extends StatefulWidget {
  const _ShowSoftly({required this.shown, required this.child});
  final bool shown;
  final Widget child;

  @override
  State<_ShowSoftly> createState() => _ShowSoftlyState();
}

class _ShowSoftlyState extends State<_ShowSoftly> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.of(160), value: 1);

  @override
  void didUpdateWidget(_ShowSoftly old) {
    super.didUpdateWidget(old);
    if (widget.shown && !old.shown) _c.forward(from: .35);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _c, child: widget.child);
}

// ---------------------------------------------------------------- sidebar

/// Whether the list beside the rail shows: the tabs, or the SSH pages.
final sideList = ValueNotifier<bool>(true);

/// Shows or hides the list beside the rail.
void toggleSideList() => sideList.value = !sideList.value;

/// Shows the terminals: the one used last, or a new one.
void showTerminals() {
  final work = core.work;
  final last = work.last ?? work.tabs.lastOrNull;
  if (last != null) {
    work.show(last);
  } else {
    work.openLocal();
  }
}

/// Shows the SSH page looked at last.
void showSsh() => core.work.go(_lastSsh);

/// How wide the list of tabs is. With the window buttons over it, its name
/// and its + button need some more.
double _tabListWidth(Dress dress) => os.isMac && !dress.listRight && dress.sidebar.place != Place.left ? 264 : 228;

/// How the toolbar row lines up with the columns under it, as Mail and Notes
/// have it: over the list, its name and its + button; over the content, the
/// page's name where the content starts. Measured from the rail's right
/// edge, or from the window's when the rail is not at the left. [list] is a
/// list at the left, [right] one at the right.
({double lights, bool button, bool hasList, double list, double right, double lead, double title}) barLayout(bool full, Dress dress) {
  final work = core.work;
  final atLeft = dress.sidebar.place == Place.left;
  // The window buttons sit over the rail and a little past it.
  final double lights = os.isMac && !full ? math.max(0.0, 84 - (atLeft ? dress.sidebar.thick : 0)) : 0;
  final own = work.active == null && !sshPages.contains(work.section) ? pageBar.value?.listWidth ?? 0.0 : 0.0;
  final hasList = work.active != null || sshPages.contains(work.section) || own > 0;
  final list = !sideList.value ? 0.0 : (work.active != null ? _tabListWidth(dress) : (sshPages.contains(work.section) ? 214.0 : own));
  // A page's own list stays where the page has it.
  final right = dress.listRight && own == 0 ? list : 0.0;
  // The sidebar button comes right after the window buttons, a clear gap
  // from them, as Mac apps have it; in full screen, where they are gone, it
  // sits over the rail.
  final button = lights > 0 || !atLeft;
  final edge = lights > 0 ? lights : (atLeft ? 0.0 : 8.0);
  final lead = edge + (button && hasList ? 38.0 : 0.0);
  final left = list - right;
  final title = left > 0 ? left + 12 : (lead + 8 > 36 ? lead + 8 : 36.0);
  return (lights: edge, button: button, hasList: hasList, list: left, right: right, lead: lead, title: title);
}

/// Shows or hides the list beside the rail, as the sidebar button in a Mac
/// toolbar does.
class _SidebarButton extends StatelessWidget {
  const _SidebarButton();

  @override
  Widget build(BuildContext context) {
    final keys = os.isMac ? '⌃⌘S' : os.appShortcutLabel('B');
    return ValueListenableBuilder(
      valueListenable: sideList,
      builder: (context, shown, _) =>
          WIconButton(icon: LucideIcons300.panelLeft, label: '${shown ? 'Hide' : 'Show'} the sidebar ($keys)', size: 30, iconSize: 15, onTap: toggleSideList),
    );
  }
}

/// The SSH pages: the ones the list beside the rail holds.
const sshPages = [Section.hosts, Section.computers, Section.files, Section.keychain, Section.forwards, Section.snippets, Section.knownHosts];

/// The SSH page looked at last, to go back to.
Section _lastSsh = Section.hosts;

/// The rail: what kind of thing is in front. Terminals, the SSH pages
/// (their list shows beside it), Automations; at the end the account
/// and Settings. Holding the pointer on an icon says what it is. A look
/// says which edge it is at, how it is drawn and the order of its places.
class _Sidebar extends StatelessWidget {
  const _Sidebar();

  @override
  Widget build(BuildContext context) {
    final bar = context.tk.dress.sidebar;
    final panel = _panel(context, bar);
    if (bar.across) return Padding(padding: const EdgeInsets.fromLTRB(8, 3, 8, 7), child: panel);
    return ValueListenableBuilder(
      valueListenable: fullScreen,
      builder: (context, full, _) => Column(
        children: [
          // On the Mac the window buttons sit here, above the rail, at the
          // left of the row of tabs. Dragging here moves the window.
          DragToMoveArea(
            child: SizedBox(
              height: _barHeight,
              width: double.infinity,
              child: ListenableBuilder(
                listenable: Listenable.merge([core.work, sideList, pageBar]),
                builder: (context, _) {
                  final row = barLayout(full, context.tk.dress);
                  return AnimatedSwitcher(
                    duration: Motion.fast,
                    switchInCurve: Motion.smooth,
                    switchOutCurve: Motion.exit,
                    child: !row.button && row.hasList
                        ? const Padding(
                            key: ValueKey('sidebar'),
                            padding: EdgeInsets.only(left: 2, top: 2),
                            child: Center(child: _SidebarButton()),
                          )
                        : const SizedBox.shrink(),
                  );
                },
              ),
            ),
          ),
          Expanded(
            child: Padding(padding: bar.place == Place.left ? const EdgeInsets.fromLTRB(6, 0, 4, 6) : const EdgeInsets.fromLTRB(4, 0, 6, 6), child: panel),
          ),
        ],
      ),
    );
  }

  /// The places, on their panel. They scroll when the window is too small
  /// to show them all. Settings is at the far end, outside of what scrolls,
  /// so it is never out of sight.
  Widget _panel(BuildContext context, SidebarDress bar) {
    final direction = bar.across ? Axis.horizontal : Axis.vertical;
    final places = ListenableBuilder(
      listenable: Listenable.merge([core.work, core.vault]),
      builder: (context, _) {
        final first = Flex(direction: direction, mainAxisSize: MainAxisSize.min, children: _places(context, bar));
        final last = Flex(direction: direction, mainAxisSize: MainAxisSize.min, children: _ends(bar));
        final line = _line(context, bar);
        final floating = bar.shape == SidebarShape.floating;
        return LayoutBuilder(
          builder: (context, box) {
            final most = (bar.across ? box.maxWidth : box.maxHeight) * .75;
            return Flex(
              direction: direction,
              mainAxisSize: floating ? MainAxisSize.min : MainAxisSize.max,
              children: [
                Flexible(
                  fit: floating ? FlexFit.loose : FlexFit.tight,
                  child: Align(
                    alignment: bar.across ? Alignment.centerLeft : Alignment.topCenter,
                    widthFactor: floating || !bar.across ? 1 : null,
                    heightFactor: floating || bar.across ? 1 : null,
                    child: SingleChildScrollView(scrollDirection: direction, child: first),
                  ),
                ),
                if (floating) line,
                ConstrainedBox(
                  constraints: bar.across ? BoxConstraints(maxWidth: most) : BoxConstraints(maxHeight: most),
                  // From its end: with too little room even for these,
                  // Settings still shows.
                  child: SingleChildScrollView(scrollDirection: direction, reverse: true, child: last),
                ),
              ],
            );
          },
        );
      },
    );
    final Widget panel = bar.shape == SidebarShape.bare
        ? Padding(padding: const EdgeInsets.all(5), child: places)
        : GlassPanel(radius: bar.shape == SidebarShape.floating ? 15 : 11, color: bar.color, padding: const EdgeInsets.all(5), child: places);
    return bar.shape == SidebarShape.floating ? Center(child: panel) : panel;
  }

  Widget _line(BuildContext context, SidebarDress bar) {
    final color = RailInk.of(context.tk).line;
    return bar.across
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Container(width: 1, height: 18, color: color),
          )
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Container(width: 18, height: 1, color: color),
          );
  }

  /// The places themselves, in the look's order.
  List<Widget> _places(BuildContext context, SidebarDress bar) {
    final work = core.work;
    final page = work.active == null;
    final all = <String, Widget>{
      'search': SidebarRow(
        place: 'search',
        icon: LucideIcons300.search,
        label: 'Search',
        hint: 'Hosts, files, commands and snippets.',
        shortcut: os.appShortcutLabel('P'),
        onTap: () => core.palette.value = true,
      ),
      'terminals': SidebarRow(
        place: 'terminals',
        icon: LucideIcons300.squareTerminal,
        label: 'Terminals',
        hint: 'Your terminals and open files, in tabs.',
        shortcut: os.appShortcutLabel('1', alt: true),
        selected: !page,
        onTap: showTerminals,
      ),
      'ssh': SidebarRow(
        place: 'ssh',
        icon: LucideIcons300.server,
        label: 'SSH',
        hint: 'Hosts, your other computers, files, keys, port forwarding, snippets and known hosts.',
        shortcut: os.appShortcutLabel('2', alt: true),
        selected: page && sshPages.contains(work.section),
        onTap: showSsh,
      ),
      'automations': SidebarRow(
        place: 'automations',
        icon: Section.automations.icon,
        label: 'Automations',
        hint: 'Steps Somme runs for you, by hand or on a schedule.',
        shortcut: os.appShortcutLabel('3', alt: true),
        selected: page && work.section == Section.automations,
        onTap: () => work.go(Section.automations),
      ),
      'notes': SidebarRow(
        place: 'notes',
        icon: Section.notes.icon,
        label: 'Notes',
        hint: 'Checklists, commands and what to know about a server. Notes can float over your terminals.',
        shortcut: os.appShortcutLabel('4', alt: true),
        selected: page && work.section == Section.notes,
        onTap: () => work.go(Section.notes),
      ),
      'secrets': SidebarRow(
        place: 'secrets',
        icon: Section.secrets.icon,
        label: 'Secrets',
        hint: 'API keys, tokens and passwords, locked. Load them into a terminal without them showing.',
        shortcut: os.appShortcutLabel('5', alt: true),
        selected: page && work.section == Section.secrets,
        onTap: () => work.go(Section.secrets),
      ),
    };
    final names = [
      ...bar.order.where(all.containsKey),
      for (final name in all.keys)
        if (!bar.order.contains(name)) name,
    ]..removeWhere(bar.hide.contains);
    return [
      for (final (index, name) in names.indexed) ...[
        // Search is no page: a line sets it apart while it comes first.
        if (index > 0) index == 1 && names.first == 'search' ? _line(context, bar) : const SizedBox(width: 2, height: 2),
        KeyedSubtree(key: ValueKey(name), child: all[name]!),
      ],
    ];
  }

  /// What is at the far end: who is here, updates, sync, the account and
  /// Settings.
  List<Widget> _ends(SidebarDress bar) {
    final work = core.work;
    return [
      const _VisitRows(),
      const UpdateRow(),
      if (!bar.hide.contains('sync')) const _SyncRow(),
      if (!bar.hide.contains('account')) const _AccountRow(),
      SidebarRow(
        place: 'settings',
        icon: Section.settings.icon,
        label: 'Settings',
        hint: 'Look, terminals, AI, agents and your account.',
        shortcut: os.appShortcutLabel(','),
        quiet: true,
        selected: work.active == null && work.section == Section.settings,
        onTap: () => work.go(Section.settings),
      ),
      // There is nothing to lock while the vault is shut.
      if (core.vault.unlocked)
        SidebarRow(
          place: 'lock',
          icon: LucideIcons300.lock,
          label: 'Lock',
          hint: 'Closes the vault. Terminals keep running.',
          shortcut: os.appShortcutLabel('L', shift: true),
          quiet: true,
          onTap: lockVault,
        ),
    ];
  }
}

/// The tabs, down the side, grouped by the folder, server or computer they
/// work in. Pinned tabs come first. It shows while a tab is in front; the
/// top of the window is left free for dragging it.
class _TabList extends StatefulWidget {
  const _TabList({super.key});

  @override
  State<_TabList> createState() => _TabListState();
}

class _TabListState extends State<_TabList> {
  /// Each tab's row, to tell which row a dragged tab is over.
  final _rows = <WorkTab, GlobalKey>{};

  /// The terminals watched for a change of folder.
  final _watched = <Listenable>{};

  /// The groups folded away, by their key.
  final _folded = <String>{};

  /// The group whose name is being typed, by its key.
  String? _renaming;

  /// Every tab's group, the last time the list was drawn.
  String _groups = '';

  /// Follows the terminals of every tab. A `cd` changes a terminal, not its
  /// tab, so without this the list would only see it later.
  void _watch() {
    final want = <Listenable>{for (final tab in core.work.termTabs) ...tab.panes};
    for (final gone in _watched.difference(want)) {
      gone.removeListener(_check);
    }
    for (final added in want.difference(_watched)) {
      added.addListener(_check);
    }
    _watched
      ..clear()
      ..addAll(want);
  }

  /// A terminal changed: the list is drawn again only when a group did.
  void _check() {
    final groups = [for (final tab in core.work.tabs) _groupOf(tab).key].join('\n');
    if (groups != _groups && mounted) setState(() => _groups = groups);
  }

  @override
  void dispose() {
    for (final pane in _watched) {
      pane.removeListener(_check);
    }
    super.dispose();
  }

  /// A tab is dragged over the list: it takes the place of the row it is over.
  void _drag(WorkTab tab, Offset global) {
    final work = core.work;
    for (final MapEntry(key: other, value: key) in _rows.entries) {
      if (other == tab || !work.tabs.contains(other)) continue;
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      if (box.paintBounds.contains(box.globalToLocal(global))) {
        work.move(tab, work.tabs.indexOf(other));
        return;
      }
    }
  }

  /// What a tab is grouped under: its folder, its server or its computer,
  /// by the name the user gave the group if they gave one.
  static ({String key, String name, String full, IconData icon}) _groupOf(WorkTab tab) {
    final own = _ownGroupOf(tab);
    final given = (core.settings['groupNames'] as Map?)?[own.key];
    return given is String && given.trim().isNotEmpty ? (key: own.key, name: given.trim(), full: own.full, icon: own.icon) : own;
  }

  /// Whether the user gave a group a name of its own.
  static bool _named(String key) => (core.settings['groupNames'] as Map?)?.containsKey(key) ?? false;

  /// Gives a group a name, or with an empty one its own name back.
  static void _nameGroup(String key, String name) => core.settings.set({
    'groupNames': {key: name.trim()},
  });

  /// The group a tab falls in by itself: its folder, its server or its computer.
  static ({String key, String name, String full, IconData icon}) _ownGroupOf(WorkTab tab) {
    if (tab.pinned) return (key: ' pinned', name: 'Pinned', full: 'Pinned tabs', icon: LucideIcons300.pin);
    if (tab is TermTab) {
      final pane = tab.pane;
      final hostId = pane.hostId;
      if (hostId != null) {
        return (key: 'host $hostId', name: core.library.host(hostId)?.label ?? pane.label, full: 'On a server', icon: LucideIcons300.server);
      }
      // A terminal on another of your computers groups under that computer.
      if (pane.deviceId != null) return (key: 'device ${pane.deviceId}', name: pane.label, full: 'On ${pane.label}', icon: LucideIcons300.laptop);
      if (!pane.local) return (key: 'other ${pane.label}', name: pane.label, full: pane.label, icon: LucideIcons300.laptop);
      final frame = pane.frame;
      // The shell says /var/…, the system /private/var/…: on a Mac they
      // are the same folder.
      final raw = frame?.cwd ?? rs.termCurrentDir(id: pane.id);
      final dir = raw == null ? null : _folder(raw.startsWith('/private/') ? raw.substring(8) : raw);
      final short = frame?.cwdShort ?? (dir == null ? null : _homeShort(dir));
      return (key: 'dir $dir', name: _shortFolder(short ?? '~'), full: short ?? '~', icon: LucideIcons300.folder);
    }
    if (tab is EditorTab) {
      final path = tab.group.active?.path;
      if (path == null || !p.isAbsolute(path)) return (key: 'files', name: 'Files', full: 'Files', icon: LucideIcons300.fileCode);
      final dir = _folder(p.dirname(path));
      final short = _homeShort(dir);
      return (key: 'dir $dir', name: _shortFolder(short), full: short, icon: LucideIcons300.folder);
    }
    if (tab is ChangesTab) return (key: 'dir ${tab.dir}', name: _shortFolder(tab.dir), full: tab.dir, icon: LucideIcons300.folder);
    // A board groups with its folder, or with the other new ones.
    if (tab is BoardTab) {
      final path = tab.path;
      if (path == null || tab.scratch) return (key: 'boards', name: 'Boards', full: 'Boards', icon: LucideIcons300.presentation);
      final dir = path.substring(0, path.lastIndexOf('/').clamp(0, path.length));
      final short = dir.startsWith('/private/') ? dir.substring(8) : dir;
      return (key: 'dir $short', name: _shortFolder(short), full: short, icon: LucideIcons300.folder);
    }
    return (key: 'other', name: 'Other', full: 'Other tabs', icon: LucideIcons300.layers);
  }

  /// A folder by its own name, as Finder shows it. Home is ~.
  static String _shortFolder(String path) {
    if (path == '~' || path.isEmpty) return path.isEmpty ? '/' : path;
    // Windows folders are split at \ too, and C:\ keeps its name.
    final parts = path.split(RegExp(r'[/\\]')).where((part) => part.isNotEmpty).toList();
    return parts.isEmpty ? '/' : parts.last;
  }

  /// A folder as one name for it: Windows says C:\Users\ann\ for the same
  /// folder an editor's file is in as C:\Users\ann.
  static String _folder(String dir) {
    if (dir.length <= 1) return dir;
    final trimmed = dir.replaceFirst(RegExp(r'[/\\]+$'), '');
    // C:\ and / stay as they are.
    return trimmed.isEmpty || RegExp(r'^[A-Za-z]:$').hasMatch(trimmed) ? dir : trimmed;
  }

  /// [dir] from the home folder, as ~/code or ~\code.
  static String _homeShort(String dir) {
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home == null || home.isEmpty) return dir;
    final base = _folder(home);
    final same = Platform.isWindows ? dir.toLowerCase() == base.toLowerCase() : dir == base;
    if (same) return '~';
    final inside = Platform.isWindows ? p.isWithin(base.toLowerCase(), dir.toLowerCase()) : p.isWithin(base, dir);
    return inside ? '~${dir.substring(base.length)}' : dir;
  }

  /// Starts a terminal where a group's tabs are: the tab in front when it
  /// is in the group, else its first. Pinned tabs are from anywhere.
  static VoidCallback? _newIn(String key, List<WorkTab> tabs) {
    if (key == ' pinned' || tabs.isEmpty) return null;
    final active = core.work.active;
    final start = _terminalBeside(tabs.contains(active) ? active : tabs.first);
    return start == null ? null : () => start();
  }

  /// A group's menu: name it, put its tabs in order, close them.
  void _groupMenu(BuildContext context, ({String key, String name, String full, IconData icon, List<WorkTab> tabs}) group, Offset at) {
    final work = core.work;
    // Pinned tabs stay, and so do tabs with changes that are not saved, so
    // nothing typed is lost.
    final closing = [
      for (final tab in group.tabs)
        if (!tab.pinned && !work.hasChanges(tab)) tab,
    ];
    int byName(WorkTab a, WorkTab b) => _TabChipState._rowTitle(a).toLowerCase().compareTo(_TabChipState._rowTitle(b).toLowerCase());
    showPopMenu(
      context,
      at: at,
      width: 232,
      items: [
        if (_newIn(group.key, group.tabs) case final start?) ...[
          MenuEntry('New Terminal Here', icon: LucideIcons300.squareTerminal, onTap: start),
          MenuEntry.divider,
        ],
        MenuEntry('Rename Group…', icon: LucideIcons300.pencil, onTap: () => setState(() => _renaming = group.key)),
        if (_named(group.key)) MenuEntry('Use Automatic Name', icon: LucideIcons300.rotateCcw, onTap: () => _nameGroup(group.key, '')),
        MenuEntry.divider,
        MenuEntry('Sort by Name', icon: LucideIcons300.arrowDownAZ, onTap: group.tabs.length > 1 ? () => work.sortTabs(group.tabs, byName) : null),
        MenuEntry(
          'Sort by Date Opened',
          icon: LucideIcons300.clock,
          onTap: group.tabs.length > 1 ? () => work.sortTabs(group.tabs, (a, b) => a.id.compareTo(b.id)) : null,
        ),
        MenuEntry.divider,
        MenuEntry('Close All in “${group.name}”', icon: LucideIcons300.x, onTap: closing.isEmpty ? null : () => _closeAll(context, group.name, closing)),
      ],
    );
  }

  /// Closes a group's tabs, asking once when some are still connected.
  Future<void> _closeAll(BuildContext context, String name, List<WorkTab> tabs) async {
    final work = core.work;
    final running = tabs.where(work.isRunning).length;
    if (core.settings.flag('confirmCloseTab') && running > 0) {
      final yes = await confirm(
        context,
        title: 'Close ${tabs.length == 1 ? 'the tab' : 'all ${tabs.length} tabs'} in “$name”?',
        text: running == 1 ? 'One of them is still connected. It will be disconnected.' : '$running of them are still connected. They will be disconnected.',
        action: 'Close All',
      );
      if (!yes) return;
    }
    for (final tab in tabs) {
      if (work.tabs.contains(tab)) work.close(tab);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([core.work, sideList]),
      builder: (context, _) {
        final work = core.work;
        final shown = work.active != null && sideList.value;
        final right = context.tk.dress.listRight;
        _rows.removeWhere((tab, _) => !work.tabs.contains(tab));
        _watch();
        _groups = [for (final tab in work.tabs) _groupOf(tab).key].join('\n');
        return AnimatedSize(
          duration: Motion.medium,
          curve: Motion.smooth,
          alignment: right ? Alignment.centerRight : Alignment.centerLeft,
          child: !shown
              ? const SizedBox(height: double.infinity)
              : SizedBox(
                  width: _tabListWidth(context.tk.dress),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SizedBox(height: 2),
                            Expanded(
                              child: ListenableBuilder(
                                // A tab that moves to another folder changes group.
                                // A group's name may change in Settings too.
                                listenable: Listenable.merge([core.library, core.settings, ...work.tabs]),
                                builder: (context, _) {
                                  final groups = <String, ({String key, String name, String full, IconData icon, List<WorkTab> tabs})>{};
                                  for (final tab in work.tabs) {
                                    final g = _groupOf(tab);
                                    groups.putIfAbsent(g.key, () => (key: g.key, name: g.name, full: g.full, icon: g.icon, tabs: <WorkTab>[])).tabs.add(tab);
                                  }
                                  return ListView(
                                    padding: const EdgeInsets.fromLTRB(4, 0, 6, 12),
                                    children: [
                                      for (final group in groups.values) ...[
                                        _GroupHead(
                                          name: group.name,
                                          full: group.full,
                                          icon: group.icon,
                                          count: group.tabs.length,
                                          open: !_folded.contains(group.key),
                                          // Folded with the tab in front inside: the group
                                          // shows it, as a Mac outline does.
                                          front: _folded.contains(group.key) && group.tabs.contains(work.active) ? work.active : null,
                                          renaming: _renaming == group.key,
                                          onTap: () => setState(() {
                                            if (!_folded.remove(group.key)) _folded.add(group.key);
                                          }),
                                          onMenu: (at) => _groupMenu(context, group, at),
                                          onNew: _newIn(group.key, group.tabs),
                                          onRenamed: (name) {
                                            if (name != null && name.trim() != group.name) {
                                              // Its own name typed back takes the given one away.
                                              _nameGroup(group.key, name.trim() == _ownGroupOf(group.tabs.first).name ? '' : name);
                                            }
                                            setState(() => _renaming = null);
                                          },
                                        ),
                                        AnimatedSize(
                                          duration: Motion.medium,
                                          curve: Motion.smooth,
                                          alignment: Alignment.topCenter,
                                          child: _folded.contains(group.key)
                                              ? const SizedBox(width: double.infinity)
                                              : Padding(
                                                  // Inside its group, as a Mac outline shows it.
                                                  padding: const EdgeInsets.only(left: 14, bottom: 4),
                                                  child: Column(
                                                    children: [
                                                      for (final tab in group.tabs)
                                                        Padding(
                                                          key: _rows.putIfAbsent(tab, GlobalKey.new),
                                                          padding: const EdgeInsets.only(bottom: 1),
                                                          child: _TabChip(tab: tab, active: tab == work.active, vertical: true, onDrag: (at) => _drag(tab, at)),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                        ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

/// A group's header in the tab list, as a Mac outline draws one: an arrow
/// that folds it, its folder in the accent color, its name and how many.
/// Folded with the tab in front inside, it is filled as that tab's row is,
/// the way a Mac outline moves the selection up to a folded folder.
class _GroupHead extends StatefulWidget {
  const _GroupHead({
    required this.name,
    required this.full,
    required this.icon,
    required this.count,
    required this.open,
    required this.front,
    required this.renaming,
    required this.onTap,
    required this.onMenu,
    required this.onRenamed,
    this.onNew,
  });
  final String name;

  /// The whole folder, shown on hover.
  final String full;
  final IconData icon;
  final int count;
  final bool open;

  /// The tab in front, when it is folded away inside this group.
  final WorkTab? front;

  /// The name is being typed.
  final bool renaming;
  final VoidCallback onTap;

  /// A right click, where the pointer is.
  final ValueChanged<Offset> onMenu;

  /// The name typed, or null when the typing was cancelled.
  final ValueChanged<String?> onRenamed;

  /// Starts a terminal where the group's tabs are. Null for a group with
  /// no one place.
  final VoidCallback? onNew;

  @override
  State<_GroupHead> createState() => _GroupHeadState();
}

class _GroupHeadState extends State<_GroupHead> {
  TextEditingController? _name;
  final _nameFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus && _name != null) _end(save: true);
    });
    if (widget.renaming) _start();
  }

  @override
  void didUpdateWidget(_GroupHead old) {
    super.didUpdateWidget(old);
    if (widget.renaming && !old.renaming) _start();
  }

  @override
  void dispose() {
    _name?.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _start() {
    if (_name != null) return;
    _name = TextEditingController(text: widget.name)..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nameFocus.requestFocus();
    });
  }

  void _end({required bool save}) {
    final box = _name;
    if (box == null) return;
    if (_nameFocus.hasFocus) _keysToFront();
    setState(() => _name = null);
    widget.onRenamed(save ? box.text : null);
    WidgetsBinding.instance.addPostFrameCallback((_) => box.dispose());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final front = widget.front;
    final name = _name;
    final style = t.small.copyWith(fontWeight: FontWeight.w500, height: 1.2);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Tooltip(
        message: front == null ? widget.full : '${widget.full}\n“${_TabChipState._rowTitle(front)}” is in front, folded in here',
        waitDuration: const Duration(milliseconds: 600),
        child: Listener(
          onPointerDown: (e) {
            if (e.buttons & kSecondaryMouseButton != 0) widget.onMenu(e.position);
          },
          child: Pressable(
            onTap: name == null ? widget.onTap : null,
            radius: 7,
            selected: front != null,
            label: widget.open ? 'Fold ${widget.name}' : 'Open ${widget.name}',
            builder: (context, s) => AnimatedContainer(
              duration: Motion.fast,
              curve: Motion.smooth,
              height: 24,
              padding: const EdgeInsets.only(left: 2, right: 8),
              decoration: BoxDecoration(color: front != null ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(6)),
              child: Row(
                children: [
                  AnimatedRotation(
                    turns: widget.open ? .25 : 0,
                    duration: Motion.fast,
                    curve: Motion.smooth,
                    child: AppIcon(LucideIcons300.chevronRight, size: 11, color: t.t3),
                  ),
                  const SizedBox(width: 4),
                  AppIcon(widget.icon, size: 13, color: front != null ? t.tx : t.t3),
                  const SizedBox(width: 6),
                  Expanded(
                    child: name != null
                        ? Focus(
                            onKeyEvent: (_, e) {
                              if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
                                _end(save: false);
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            child: TextField(
                              controller: name,
                              focusNode: _nameFocus,
                              style: style.copyWith(color: t.tx),
                              cursorColor: t.accent,
                              cursorWidth: 1.5,
                              decoration: const InputDecoration(isCollapsed: true, border: InputBorder.none, hintText: 'Group name'),
                              onSubmitted: (_) => _end(save: true),
                            ),
                          )
                        : Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                  ),
                  // The pointer on the group shows where a new terminal goes.
                  if (widget.onNew != null && s.hovered && name == null)
                    Transform.translate(
                      offset: const Offset(5, 0),
                      child: WIconButton(icon: LucideIcons300.plus, label: 'New terminal in “${widget.name}”', size: 20, iconSize: 13, onTap: widget.onNew),
                    )
                  else
                    Text('${widget.count}', style: t.caption.copyWith(color: front != null ? t.t2 : t.t3)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The list beside the rail while an SSH page shows: each page by name, as
/// Wren lists its pages. It slides away for the other pages and terminals.
class _PageList extends StatelessWidget {
  const _PageList({super.key});

  static String _hint(Section s) => switch (s) {
    Section.hosts => 'Servers you saved',
    Section.computers => 'Your other computers, signed in',
    Section.files => 'This computer and your servers',
    Section.keychain => 'SSH keys and logins',
    Section.forwards => 'Ports through SSH',
    Section.snippets => 'Commands to run again',
    Section.knownHosts => 'Server keys you trust',
    _ => '',
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([core.work, core.library, core.devices, sideList]),
      builder: (context, _) {
        final work = core.work;
        final lib = core.library;
        final shown = work.active == null && sshPages.contains(work.section) && sideList.value;
        if (shown) _lastSsh = work.section;
        int? count(Section s) => switch (s) {
          Section.hosts => lib.hosts.length,
          Section.keychain => lib.keys.length + lib.identities.length,
          Section.forwards => lib.forwards.where((f) => f.active).length,
          Section.snippets => lib.snippets.length,
          Section.knownHosts => lib.knownHosts.length,
          Section.computers => core.devices.others.length,
          _ => null,
        };
        return AnimatedSize(
          duration: Motion.medium,
          curve: Motion.smooth,
          alignment: Alignment.centerLeft,
          child: !shown
              ? const SizedBox(height: double.infinity)
              : SizedBox(
                  width: 214,
                  child: Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(4, 6, 10, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final s in sshPages)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: NavRow(
                                    icon: s.icon,
                                    label: s.label,
                                    hint: _hint(s),
                                    count: count(s),
                                    selected: work.section == s,
                                    onTap: () => work.go(s),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

/// A page in the list beside the rail: its icon and name, as Wren's sidebar
/// rows are. The selected one has a soft fill; its font stays the same.
class NavRow extends StatelessWidget {
  const NavRow({super.key, required this.icon, required this.label, this.hint, this.count, this.selected = false, this.onTap});

  final IconData icon;
  final String label;
  final String? hint;
  final int? count;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Tooltip(
      message: hint ?? '',
      waitDuration: const Duration(milliseconds: 700),
      child: Pressable(
        onTap: onTap,
        radius: 8,
        selected: selected,
        label: label,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.smooth,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: selected ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(8)),
          child: Row(
            children: [
              AppIcon(icon, size: 15, color: selected ? t.tx : t.t2),
              const SizedBox(width: 9),
              Expanded(
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.2)),
              ),
              if (count != null && count! > 0) Text('$count', style: t.caption.copyWith(color: t.t3)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Whether the window fills the screen. macOS then shows the window buttons
/// only when the pointer is at the top, so no room is kept for them.
final fullScreen = ValueNotifier<bool>(false);

/// Follows full screen by asking the window itself, each time anything about
/// it changes: one missed message must not leave the toolbar laid out for
/// the wrong one, with its name under the window buttons.
class _FullScreenWatch with WindowListener {
  Timer? _soon;

  void check() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 120), () {
      unawaited(windowManager.isFullScreen().then((full) => fullScreen.value = full, onError: (_) {}));
    });
  }

  @override
  void onWindowEnterFullScreen() {
    fullScreen.value = true;
    check();
  }

  @override
  void onWindowLeaveFullScreen() {
    fullScreen.value = false;
    check();
  }

  @override
  void onWindowResized() => check();

  @override
  void onWindowResize() => check();

  @override
  void onWindowFocus() => check();

  @override
  void onWindowMaximize() => check();

  @override
  void onWindowUnmaximize() => check();

  @override
  void onWindowRestore() => check();
}

bool _watching = false;

/// Starts following whether the window fills the screen. Once.
void watchFullScreen() {
  if (_watching) return;
  _watching = true;
  final watch = _FullScreenWatch();
  windowManager.addListener(watch);
  watch.check();
  // Asked again once the window has settled after it opened.
  Timer(const Duration(seconds: 2), watch.check);
}

/// Terminals the user's other computers have open on this one: an icon
/// for each on the rail, for as long as it is open. Clicking one ends it.
class _VisitRows extends StatelessWidget {
  const _VisitRows();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ValueListenableBuilder(
      valueListenable: core.devices,
      builder: (context, _, _) => AnimatedSize(
        duration: Motion.medium,
        curve: Motion.smooth,
        alignment: Alignment.bottomCenter,
        child: Flex(
          direction: t.dress.sidebar.across ? Axis.horizontal : Axis.vertical,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final visit in core.devices.visits)
              Padding(
                padding: t.dress.sidebar.across ? const EdgeInsets.only(right: 2) : const EdgeInsets.only(bottom: 2),
                child: SidebarRow(
                  short: 'Here',
                  icon: LucideIcons300.monitorSmartphone,
                  label: visit.tab == null ? '${visit.device} is in a terminal here' : '${visit.device} is in a tab here',
                  hint: visit.tab == null
                      ? 'It can run any command on this computer, as you. Click to end it.'
                      : 'It sees that tab and types in it, as you. Click to end that. The tab stays open.',
                  onTap: () => core.devices.endVisit(visit.id),
                  badge: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
                  ),
                ).rise(),
              ),
          ],
        ),
      ),
    );
  }
}

/// Who is signed in. It shows their GitHub profile, or the account settings
/// when nobody is.
class _AccountRow extends StatelessWidget {
  const _AccountRow();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([core.account, github]),
      builder: (context, _) {
        final account = core.account.value;
        final signedIn = account != null && account.signedIn;
        final login = (signedIn ? account.login : null) ?? (github.fake ? GitHubHub.fakeLogin : null);
        return SidebarRow(
          place: 'account',
          short: login ?? 'Sign in',
          icon: LucideIcons300.circleUser,
          label: login == null ? 'Sign in' : '@$login',
          hint: login == null ? 'Sign in with GitHub to keep hosts, keys and themes the same on your computers.' : 'Your GitHub profile.',
          quiet: true,
          leading: login == null ? null : GhAvatar(signedIn ? account.avatarUrl : null, size: 20),
          onTap: () => login == null ? core.openSettings('Account') : showProfile(context, login),
        );
      },
    );
  }
}

/// How sync is going, when the user is signed in.
class _SyncRow extends StatelessWidget {
  const _SyncRow();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([core.sync, core.account]),
      builder: (context, _) {
        final sync = core.sync.value;
        final account = core.account.value;
        if (account == null || !account.signedIn || sync == null || !sync.enabled) return const SizedBox.shrink();
        final bad = sync.lastError != null;
        return SidebarRow(
          place: 'sync',
          short: 'Sync',
          icon: bad ? LucideIcons300.cloudOff : LucideIcons300.cloud,
          label: sync.syncing ? 'Syncing' : (bad ? 'Sync has a problem' : 'Synced'),
          hint: bad ? sync.lastError : 'Hosts, keys, snippets and themes are the same on your computers.',
          quiet: true,
          color: bad ? t.warn : null,
          leading: sync.syncing ? const PulseDot(size: 7) : null,
          onTap: () => core.openSettings('Account'),
        );
      },
    );
  }
}

// ---------------------------------------------------------------- tabs

class _TabStrip extends StatefulWidget {
  const _TabStrip();

  @override
  State<_TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<_TabStrip> {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _barHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DragToMoveArea(child: SizedBox.expand()),
          ValueListenableBuilder(
            valueListenable: fullScreen,
            builder: (context, full, _) => Padding(
              padding: const EdgeInsets.fromLTRB(0, 8, 8, 6),
              child: ListenableBuilder(
                listenable: Listenable.merge([core.work, sideList, pageBar]),
                builder: (context, _) {
                  final work = core.work;
                  final bar = barLayout(full, context.tk.dress);
                  final spec = work.active == null ? pageBar.value : null;
                  final ssh = work.active == null && sshPages.contains(work.section);
                  final t = context.tk;
                  return Builder(
                    builder: (context) {
                      return Row(
                        children: [
                          // Past the window buttons, a clear gap, then the
                          // sidebar button.
                          AnimatedContainer(duration: Motion.medium, curve: Motion.smooth, width: bar.lights),
                          if (bar.button && bar.hasList) ...[const _SidebarButton(), const SizedBox(width: 8)],
                          // Over the list: its name, and its + button at its end.
                          AnimatedSize(
                            duration: Motion.medium,
                            curve: Motion.smooth,
                            alignment: Alignment.centerLeft,
                            child: bar.list == 0
                                ? const SizedBox(height: 30)
                                : SizedBox(
                                    width: bar.list - bar.lead,
                                    child: _listHead(context, ssh, spec, indent: bar.button ? 0 : 12),
                                  ),
                          ),
                          // The page's name, where its content starts, as a Mac
                          // toolbar has it. The rest is free for dragging the
                          // window, but for the buttons.
                          Expanded(
                            child: ValueListenableBuilder(
                              valueListenable: pageBar,
                              builder: (context, spec, _) {
                                final page = work.active == null ? spec : null;
                                // Where the content starts, less what is before it in this row.
                                final before = bar.list > 0 ? bar.list : bar.lead;
                                return Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [
                                    if (work.active case final tab?)
                                      AnimatedPadding(
                                        duration: Motion.medium,
                                        curve: Motion.smooth,
                                        padding: EdgeInsets.only(left: bar.title - before),
                                        // Its group and its name, as the list has them: the
                                        // path is under the command box already.
                                        child: ListenableBuilder(
                                          listenable: Listenable.merge([tab, if (tab is TermTab) ...tab.panes]),
                                          builder: (context, _) {
                                            final group = _TabListState._groupOf(tab).name;
                                            final name = _TabChipState._rowTitle(tab);
                                            return Row(
                                              children: [
                                                Flexible(
                                                  child: Text(group, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.title),
                                                ),
                                                if (name.isNotEmpty && name != group) ...[
                                                  Padding(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                                    child: AppIcon(LucideIcons300.chevronRight, size: 14, color: t.t3),
                                                  ),
                                                  Flexible(
                                                    child: Text(
                                                      name,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: t.title.copyWith(fontWeight: FontWeight.w400, color: t.t2),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            );
                                          },
                                        ),
                                      ),
                                    if (page != null && page.title.isNotEmpty)
                                      AnimatedPadding(
                                        duration: Motion.medium,
                                        curve: Motion.smooth,
                                        padding: EdgeInsets.only(left: bar.title - before),
                                        child: Row(
                                          children: [
                                            Flexible(
                                              child: Text(page.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.title),
                                            ),
                                            if (page.note case final note?) ...[
                                              const SizedBox(width: 9),
                                              Padding(
                                                padding: const EdgeInsets.only(top: 1),
                                                child: Text(note, maxLines: 1, style: t.small),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    if (page?.middle case final middle?) Center(child: middle),
                                  ],
                                );
                              },
                            ),
                          ),
                          ValueListenableBuilder(
                            valueListenable: pageBar,
                            builder: (context, spec, _) {
                              final actions = work.active == null ? spec?.actions ?? const <Widget>[] : const <Widget>[];
                              return Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final a in actions) ...[a, const SizedBox(width: 8)],
                                ],
                              );
                            },
                          ),
                          if (work.termTab case final terms?) ...[
                            _GitHubButtons(tab: terms),
                            _GraphButton(tab: terms),
                            TermSecretsButton(tab: terms),
                            const _PanesButton(),
                          ],
                          // A board: AI, then Present, the main thing, last.
                          if (work.active case final BoardTab board) ...[
                            WIconButton(
                              icon: LucideIcons300.sparkles,
                              label: 'Draw with AI (${os.shortcutLabel('J')})',
                              size: 30,
                              iconSize: 14,
                              onTap: board.aiAsk.bump,
                            ),
                            const SizedBox(width: 6),
                            WButton(
                              label: 'Present',
                              icon: LucideIcons300.play,
                              primary: true,
                              height: 28,
                              onTap: () => Navigator.of(context, rootNavigator: true).push(
                                PageRouteBuilder<void>(
                                  pageBuilder: (context, a, b) => Present(board: board.board),
                                  transitionsBuilder: (context, a, b, child) => FadeTransition(
                                    opacity: CurvedAnimation(parent: a, curve: Motion.smooth, reverseCurve: Motion.exit),
                                    child: child,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (work.pane != null && !work.pane!.replay)
                            ListenableBuilder(
                              listenable: core.settings,
                              builder: (context, _) => WIconButton(
                                icon: LucideIcons300.panelRight,
                                label: 'Side panel (${os.appShortcutLabel('S', shift: true)})',
                                size: 30,
                                iconSize: 14,
                                active: core.settings.flag('sidePanel'),
                                onTap: toggleSidePanel,
                              ),
                            ),
                          // A list at the right has its name over it there.
                          if (bar.right > 0) SizedBox(width: bar.right - 6, child: _listHead(context, ssh, spec, indent: 14)),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The name over the list, and its + button.
Widget _listHead(BuildContext context, bool ssh, BarSpec? spec, {required double indent}) {
  final front = core.work.active != null;
  return Row(
    children: [
      SizedBox(width: indent),
      Expanded(
        child: Text(front ? 'Terminals' : (ssh ? 'SSH' : spec?.listTitle ?? ''), maxLines: 1, overflow: TextOverflow.ellipsis, style: context.tk.title),
      ),
      if (front) const _NewTabButton(),
      if (!ssh && !front) ...?spec?.listActions,
      const SizedBox(width: 6),
    ],
  );
}

/// Opens the commit graph beside the terminals. It shows for a shell on
/// this computer that is in a git repo. Signed out it stays in view but
/// can't be used, so it is clear what signing in brings.
class _GraphButton extends StatelessWidget {
  const _GraphButton({required this.tab});
  final TermTab tab;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([tab, core.account]),
      builder: (context, _) {
        final shown = tab.graph != null;
        if (!shown && tab.gitDir == null) return const SizedBox.shrink();
        final signedIn = core.account.value?.signedIn ?? false;
        return WIconButton(
          icon: LucideIcons300.gitGraph,
          label: signedIn || shown ? 'Commit graph' : 'Sign in with GitHub to use this (Settings › Account)',
          size: 30,
          iconSize: 14,
          active: shown,
          onTap: signedIn || shown ? tab.toggleGraph : null,
        );
      },
    );
  }
}

/// Open the pull requests or the issues of the GitHub repository the front
/// shell is in, each with how many are open. Signed out they stay in view
/// but can't be used.
class _GitHubButtons extends StatefulWidget {
  const _GitHubButtons({required this.tab});
  final TermTab tab;

  @override
  State<_GitHubButtons> createState() => _GitHubButtonsState();
}

class _GitHubButtonsState extends State<_GitHubButtons> {
  Timer? _watch;

  bool get _signedIn => (core.account.value?.signedIn ?? false) || github.fake;

  @override
  void initState() {
    super.initState();
    // Each look is cheap: GitHub is only asked when the numbers are missing or old.
    _watch = Timer.periodic(const Duration(seconds: 5), (_) => _ask());
  }

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }

  void _ask() {
    final repo = widget.tab.repo;
    if (repo != null && _signedIn) github.refresh(repo);
  }

  @override
  Widget build(BuildContext context) {
    final tab = widget.tab;
    return ListenableBuilder(
      listenable: Listenable.merge([tab, core.account, github]),
      builder: (context, _) {
        final repo = tab.repo;
        if (repo == null) return const SizedBox.shrink();
        if (!_signedIn) {
          const why = 'Sign in with GitHub to use this (Settings › Account)';
          return const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _CountButton(icon: LucideIcons300.gitPullRequest, label: why),
              _CountButton(icon: LucideIcons300.circleDot, label: why),
            ],
          );
        }
        _ask();
        final summary = github.summary(repo);
        final name = repoName(summary?.repo ?? repo);
        final shown = tab.github?.kind;
        String tip(int? count, String one) => count == null ? 'Open ${one}s in $name' : '$count open ${count == 1 ? one : '${one}s'} in $name';
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _CountButton(
              icon: LucideIcons300.gitPullRequest,
              label: tip(summary?.pulls, 'pull request'),
              count: summary?.pulls,
              active: shown == GhKind.pulls,
              onTap: () => tab.toggleGitHub(GhKind.pulls),
            ),
            _CountButton(
              icon: LucideIcons300.circleDot,
              label: tip(summary?.issues, 'issue'),
              count: summary?.issues,
              active: shown == GhKind.issues,
              onTap: () => tab.toggleGitHub(GhKind.issues),
            ),
          ],
        );
      },
    );
  }
}

/// An icon with a number beside it, for the tab bar.
class _CountButton extends StatelessWidget {
  const _CountButton({required this.icon, required this.label, this.count, this.active = false, this.onTap});
  final IconData icon;
  final String label;
  final int? count;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final number = count;
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 600),
      child: Pressable(
        onTap: onTap,
        pressScale: .94,
        label: label,
        builder: (context, s) {
          final on = (s.hovered && onTap != null) || active;
          return AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            height: 30,
            constraints: const BoxConstraints(minWidth: 30),
            padding: EdgeInsets.symmetric(horizontal: number != null && number > 0 ? 8 : 0),
            decoration: BoxDecoration(color: on ? t.f2 : Colors.transparent, borderRadius: rounded(7)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AppIcon(icon, size: 14, color: on ? t.tx : (onTap == null ? t.t3 : t.t2)),
                if (number != null && number > 0) ...[
                  const SizedBox(width: 5),
                  Text(
                    number > 999 ? '999+' : '$number',
                    style: t.caption.copyWith(color: on ? t.tx : t.t2, height: 1.2, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Keeps the app's shortcuts alive. When nothing in the window has the
/// keyboard, as after a click on a button, the shell takes it, so keys
/// like the one for a new tab still reach it.
class _ShellFocus extends StatefulWidget {
  const _ShellFocus({required this.child});
  final Widget child;

  @override
  State<_ShellFocus> createState() => _ShellFocusState();
}

class _ShellFocusState extends State<_ShellFocus> {
  final _node = FocusNode(debugLabel: 'app shell', skipTraversal: true);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_moved);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_moved);
    _node.dispose();
    super.dispose();
  }

  void _moved() {
    if (!mounted) return;
    final now = FocusManager.instance.primaryFocus;
    // The keyboard fell back to the window itself: no field, no terminal.
    if (now != null && now == _node.enclosingScope) _node.requestFocus();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    autofocus: true,
    // A click on a button elsewhere in the window must not take the
    // keyboard away from the code editor, as it does not from a terminal.
    // Something that wants the keyboard takes it by itself.
    child: CodeEditorTapRegion(child: widget.child),
  );
}

/// Shows or hides the panel beside the terminals.
void toggleSidePanel() => core.settings.set({'sidePanel': !core.settings.flag('sidePanel')});

/// The panel beside the terminal in front. It follows the pane with the
/// keyboard. A played-back log gets none.
class _SidePanelSlot extends StatelessWidget {
  const _SidePanelSlot({super.key});

  @override
  Widget build(BuildContext context) {
    final work = core.work;
    // The tab in front can change, and so can the pane picked in it.
    return ListenableBuilder(
      listenable: work,
      builder: (context, _) => ListenableBuilder(
        listenable: Listenable.merge([core.settings, lookChatOpen, ?work.termTab?.shape]),
        builder: (context, _) {
          final pane = work.pane;
          // The look chat takes this place while it is open.
          if (pane == null || pane.replay || lookChatOpen.value || !core.settings.flag('sidePanel')) return const SizedBox.shrink();
          // The room is taken at once, so the terminal is sized one time.
          // Only the panel itself slides in.
          return Padding(
            padding: const EdgeInsets.only(left: 6),
            child: SidePanel(term: pane).animate().fadeIn(duration: Motion.medium).moveX(begin: 14, end: 0, duration: Motion.medium, curve: Motion.smooth),
          );
        },
      ),
    );
  }
}

/// The look chat, while it is open. It shows beside every page and tab, so
/// a change can be seen wherever the user is.
class _LookChatSlot extends StatelessWidget {
  const _LookChatSlot({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: lookChatOpen,
    builder: (context, open, _) => open ? const Padding(padding: EdgeInsets.only(left: 6), child: LookChatPanel()) : const SizedBox.shrink(),
  );
}

/// Closes a tab. Asks first when its terminals are still connected, if the
/// setting says to.
Future<void> askToClose(BuildContext context, WorkTab tab) async {
  final work = core.work;
  if (tab is BoardTab) {
    await tab.settle();
    if (!context.mounted) return;
  }
  if (work.hasChanges(tab)) {
    final yes = await confirm(
      context,
      title: 'Close this tab without saving?',
      text: 'Files open in it have changes that are not saved. They will be lost.',
      action: 'Close Without Saving',
    );
    if (!yes) return;
    if (!context.mounted) return;
  }
  if (core.settings.flag('confirmCloseTab') && work.isRunning(tab)) {
    final yes = await confirm(
      context,
      title: 'Close this tab?',
      text: 'The sessions in this tab are still connected. They will be disconnected.',
      action: 'Close',
    );
    if (!yes) return;
  }
  work.close(tab);
}

/// Closes what is in front in the tab in front: the terminal with the
/// keyboard, or the file shown in an editor tab. The tab goes with its last.
void closeFront(BuildContext context) {
  final work = core.work;
  final tab = work.active;
  if (tab is TermTab && tab.panes.length > 1) {
    work.closePane(tab.pane);
  } else if (tab is EditorTab && tab.group.files.length > 1) {
    closeFiles(tab.group, [tab.group.active!]);
  } else {
    closeFrontTab(context);
  }
}

/// Closes the tab in front, or the window when a page is in front. A
/// pinned tab closes only from its own menu.
void closeFrontTab(BuildContext context) {
  final tab = core.work.active;
  if (tab == null) {
    // A test's window is not its own to close.
    if (!core.testing) windowManager.close();
  } else if (!tab.pinned) {
    askToClose(context, tab);
  }
}

/// How to start a terminal where a tab is: in its folder on this
/// computer, on its server or on its computer. Null when it is in no one
/// place.
TermTab? Function()? _terminalBeside(WorkTab? tab) {
  final work = core.work;
  return switch (tab) {
    TermTab(:final pane) when pane.hostId != null => () {
      // In the same folder on the server, when the shell said where it is.
      final dir = rs.termCurrentDir(id: pane.id);
      if (dir != null) return work.openAt(pane, dir);
      final host = core.library.host(pane.hostId);
      return host == null ? null : work.openHost(host);
    },
    TermTab(:final pane) when pane.deviceId != null => () => work.openDevice(pane.deviceId!, pane.label),
    TermTab(:final pane) when pane.local => () => work.openLocal(dir: rs.termCurrentDir(id: pane.id)),
    EditorTab(group: EditorGroup(active: EditorFile(disk: 0, scratch: false, :final path))) => () => work.openLocal(dir: p.dirname(path)),
    BoardTab(path: final path?, scratch: false) => () => work.openLocal(dir: p.dirname(path)),
    // A server's changes are not in a folder here.
    ChangesTab(:final dir) when Directory(dir).existsSync() => () => work.openLocal(dir: dir),
    _ => null,
  };
}

/// Opens a terminal where the tab in front is, so it joins that tab's
/// group. With nothing in front, where the last terminal was.
TermTab? openTerminalHere() => (_terminalBeside(core.work.active) ?? core.work.openLocal)();

/// A new terminal where the tab in front is, and beside it a menu of what
/// else a new tab can hold. A right click on the + shows that menu too.
class _NewTabButton extends StatelessWidget {
  const _NewTabButton();

  @override
  Widget build(BuildContext context) {
    final work = core.work;
    void more(BuildContext context) => showPopMenuBelow(
      context,
      width: 216,
      items: [
        MenuEntry('Local Terminal', icon: LucideIcons300.squareTerminal, hint: os.appShortcutLabel('T'), onTap: work.openLocal),
        MenuEntry('Admin Terminal', icon: LucideIcons300.shield, hint: os.appShortcutLabel('T', alt: true), onTap: work.openAdmin),
        // A terminal on another of your computers, in one click.
        for (final d in core.devices.others)
          MenuEntry(
            'Terminal on ${d.name}',
            icon: d.os == 'macos' ? LucideIcons300.laptop : LucideIcons300.monitor,
            onTap: () => work.openDevice(d.id, d.name),
          ),
        MenuEntry('Text Editor', icon: LucideIcons300.filePen, hint: os.appShortcutLabel('N'), onTap: work.newEditor),
        MenuEntry('Board', icon: LucideIcons300.presentation, hint: os.appShortcutMoreLabel('N'), onTap: work.newBoard),
        MenuEntry('Open File…', icon: LucideIcons300.folderOpen, hint: os.appShortcutLabel('O'), onTap: work.pickFiles),
        // The boards kept in Somme. Search has all of them.
        if (keptBoards.all.isNotEmpty) ...[
          MenuEntry.divider,
          for (final board in keptBoards.all.take(6)) MenuEntry(board.name, icon: LucideIcons300.presentation, onTap: () => work.openKept(board.id)),
        ],
      ],
    );
    return ListenableBuilder(
      listenable: work,
      builder: (context, _) {
        final active = work.active;
        final here = _terminalBeside(active) == null || active == null ? null : _TabListState._groupOf(active).name;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Listener(
              onPointerDown: (e) {
                if (e.buttons & kSecondaryMouseButton != 0) more(context);
              },
              child: WIconButton(
                icon: LucideIcons300.plus,
                label: '${here == null ? 'New terminal' : 'New terminal in “$here”'}\nRight-click for a new editor, board or file',
                size: 30,
                iconSize: 15,
                onTap: openTerminalHere,
              ),
            ),
            Builder(
              builder: (context) => WIconButton(icon: LucideIcons300.chevronDown, label: 'New tab', size: 30, iconSize: 13, onTap: () => more(context)),
            ),
          ],
        );
      },
    );
  }
}

/// Opens the menu for cutting the tab in front into panes.
class _PanesButton extends StatelessWidget {
  const _PanesButton();

  @override
  Widget build(BuildContext context) {
    final work = core.work;
    return Builder(
      builder: (context) => WIconButton(
        icon: LucideIcons300.columns2,
        label: 'Split and broadcast',
        size: 30,
        iconSize: 14,
        onTap: () {
          final tab = work.termTab;
          if (tab == null) return;
          showPopMenuBelow(
            context,
            width: 236,
            items: [
              MenuEntry('Split Right', icon: LucideIcons300.columns2, hint: os.appShortcutLabel('D'), onTap: () => work.split(Axis.horizontal)),
              MenuEntry('Split Left', icon: LucideIcons300.columns2, onTap: () => work.split(Axis.horizontal, before: true)),
              MenuEntry('Split Down', icon: LucideIcons300.rows2, hint: os.appShortcutMoreLabel('D'), onTap: () => work.split(Axis.vertical)),
              MenuEntry('Split Up', icon: LucideIcons300.rows2, onTap: () => work.split(Axis.vertical, before: true)),
              MenuEntry.divider,
              MenuEntry(
                'Broadcast Input',
                icon: LucideIcons300.radioTower,
                hint: os.appShortcutLabel('I', alt: true),
                checked: tab.broadcast,
                onTap: tab.toggleBroadcast,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TabChip extends StatefulWidget {
  const _TabChip({required this.tab, required this.active, required this.onDrag, this.vertical = false});
  final WorkTab tab;
  final bool active;

  /// A row in the list down the side, not a tab along the top.
  final bool vertical;

  /// The tab is dragged along the row. It is told where the mouse is.
  final ValueChanged<Offset> onDrag;

  @override
  State<_TabChip> createState() => _TabChipState();
}

/// Enter or Esc in a name being typed leaves the keyboard with no one: the
/// terminal in front takes it back. After a click elsewhere it is there already.
void _keysToFront() {
  if (core.work.active case final TermTab front) front.pane.focusAsk.value++;
}

class _TabChipState extends State<_TabChip> {
  WorkTab get tab => widget.tab;

  /// Set while the name is being typed.
  TextEditingController? _name;
  final _nameFocus = FocusNode();

  /// Where the mouse went down, and whether it has moved far enough since
  /// to be dragging the tab to a new place.
  Offset? _downAt;
  bool _dragging = false;

  void _drop() {
    _downAt = null;
    if (_dragging) setState(() => _dragging = false);
  }

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus && _name != null) _endRename(save: true);
    });
    tab.renameAsk.addListener(_rename);
  }

  @override
  void didUpdateWidget(_TabChip old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab) {
      old.tab.renameAsk.removeListener(_rename);
      widget.tab.renameAsk.addListener(_rename);
    }
  }

  @override
  void dispose() {
    tab.renameAsk.removeListener(_rename);
    _name?.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _rename() {
    if (!mounted || _name != null) return;
    final text = tab.title;
    setState(() {
      _name = TextEditingController(text: text)..selection = TextSelection(baseOffset: 0, extentOffset: text.length);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nameFocus.requestFocus();
    });
  }

  void _endRename({required bool save}) {
    final box = _name;
    if (box == null) return;
    if (_nameFocus.hasFocus) _keysToFront();
    if (save) tab.rename(box.text);
    setState(() => _name = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => box.dispose());
  }

  void _menu(BuildContext context, Offset at) {
    final work = core.work;
    final tab = this.tab;
    final here = work.tabs.indexOf(tab);
    // Pinned tabs stay, and so do tabs with changes that are not saved, so
    // nothing typed is lost.
    void closeWhere(bool Function(int i) pick) {
      final all = [...work.tabs];
      final front = work.active;
      for (var i = 0; i < all.length; i++) {
        if (pick(i) && !all[i].pinned && !work.hasChanges(all[i])) work.close(all[i]);
      }
      // The tab in front stays there. When it closed, this one comes forward.
      if (front == null) return;
      if (work.tabs.contains(front)) {
        work.show(front);
      } else if (work.tabs.contains(tab)) {
        work.show(tab);
      }
    }

    // The tabs are a list grouped by folder, so closing goes by the group,
    // not by a side. Pinned tabs stay.
    final group = _TabListState._groupOf(tab);
    bool inGroup(int i) => _TabListState._groupOf(work.tabs[i]).key == group.key;
    final others = work.tabs.indexed.any((e) => e.$1 != here && !e.$2.pinned);
    final grouped = work.tabs.indexed.where((e) => inGroup(e.$1)).length > 1;
    // A tab that shows a saved file: the file in front of an editor, or a
    // board that has one.
    final shown = switch (tab) {
      EditorTab(group: EditorGroup(active: final file?)) when !file.scratch => (path: file.path, local: file.disk == 0),
      BoardTab(path: final path?) when !tab.scratch => (path: path, local: true),
      _ => null,
    };
    showPopMenu(
      context,
      at: at,
      width: 232,
      items: [
        MenuEntry('Rename…', icon: LucideIcons300.pencil, onTap: _rename),
        if (tab.name != null) MenuEntry('Use Automatic Name', icon: LucideIcons300.rotateCcw, onTap: () => tab.rename('')),
        MenuEntry(tab.pinned ? 'Unpin Tab' : 'Pin Tab', icon: tab.pinned ? LucideIcons300.pinOff : LucideIcons300.pin, onTap: () => work.togglePin(tab)),
        if (tab is TermTab) ...[
          MenuEntry.divider,
          MenuEntry('Split Right', icon: LucideIcons300.columns2, hint: os.appShortcutLabel('D'), onTap: () => (work..show(tab)).split(Axis.horizontal)),
          MenuEntry('Split Down', icon: LucideIcons300.rows2, hint: os.appShortcutMoreLabel('D'), onTap: () => (work..show(tab)).split(Axis.vertical)),
          MenuEntry(
            'Broadcast Input',
            icon: LucideIcons300.radioTower,
            hint: os.appShortcutLabel('I', alt: true),
            checked: tab.broadcast,
            onTap: tab.toggleBroadcast,
          ),
          MenuEntry(
            'Clear',
            icon: LucideIcons300.eraser,
            onTap: () => rs.termClear(id: tab.pane.id),
          ),
        ],
        if (shown != null) ...[MenuEntry.divider, ...fileEntries(shown.path, local: shown.local)],
        if (tab is BoardTab && tab.kept != null) ...[
          MenuEntry.divider,
          MenuEntry('Save as File…', icon: LucideIcons300.download, onTap: () => tab.save(askWhere: true)),
          MenuEntry('Delete Board…', icon: LucideIcons300.trash2, danger: true, onTap: () => _deleteBoard(context, tab)),
        ],
        MenuEntry.divider,
        MenuEntry('Close Tab', icon: LucideIcons300.x, hint: os.appShortcutMoreLabel('W'), onTap: () => askToClose(context, tab)),
        MenuEntry('Close Other Tabs', onTap: others ? () => closeWhere((i) => i != here) : null),
        if (grouped) MenuEntry('Close Tabs in “${group.name}”', onTap: () => closeWhere(inGroup)),
        MenuEntry('Close All Tabs', onTap: others || !tab.pinned ? () => closeWhere((_) => true) : null),
      ],
    );
  }

  Future<void> _deleteBoard(BuildContext context, BoardTab tab) async {
    final kept = tab.kept;
    if (kept == null) return;
    final yes = await confirm(context, title: 'Delete “${kept.name}”?', text: 'It goes from all your devices. This can not be undone.', action: 'Delete');
    if (yes) await core.work.deleteKept(kept.id);
  }

  /// A tab's name in the list down the side. Its folder is the group's
  /// name, so a terminal says what runs in it instead.
  static String _rowTitle(WorkTab tab) {
    if (tab.name != null || tab is! TermTab) return tab.title;
    final pane = tab.pane;
    final frame = pane.frame;
    final running = pane.blocks.where((block) => block.phase == rs.BlockPhase.running).lastOrNull?.command.trim();
    if (running != null && running.isNotEmpty) return running;
    if (tab.panes.length > 1) return '${tab.panes.length} terminals';
    if (pane.joined) return pane.title;
    if (pane.admin) return 'Administrator';
    if (!pane.local) return 'Terminal';
    final title = frame?.title ?? '';
    // A shell's own title is mostly its folder, which the group shows.
    if (title.isEmpty || title == frame?.cwdShort || title == frame?.cwd || title.contains('/') || title == '~') return 'Terminal';
    return title;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final active = widget.active;
    return Listener(
      onPointerDown: (e) {
        // A pinned tab closes only from its menu.
        if (e.buttons & kMiddleMouseButton != 0 && !tab.pinned) askToClose(context, tab);
        if (e.buttons & kSecondaryMouseButton != 0) _menu(context, e.position);
        if (e.buttons == kPrimaryButton && _name == null) _downAt = e.position;
      },
      // Dragging a tab along the row moves it. A click that slips a little
      // is still a click.
      onPointerMove: (e) {
        final from = _downAt;
        if (from == null || e.buttons & kPrimaryButton == 0) return;
        if (!_dragging) {
          final moved = widget.vertical ? (e.position.dy - from.dy).abs() : (e.position.dx - from.dx).abs();
          if (moved < 8) return;
          setState(() => _dragging = true);
        }
        widget.onDrag(e.position);
      },
      onPointerUp: (_) => _drop(),
      onPointerCancel: (_) => _drop(),
      child: GestureDetector(
        onDoubleTap: _rename,
        child: Pressable(
          onTap: () => core.work.show(tab),
          radius: 8,
          selected: active,
          builder: (context, s) => AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.smooth,
            height: 28,
            padding: EdgeInsets.only(left: 9, right: tab.pinned ? 8 : 4),
            // Every tab has a shape of its own, so the row reads as tabs; the
            // one in front is lifted off the window.
            decoration: widget.vertical
                // In the list, as a Mac sidebar: the one in front softly
                // filled, the others plain until the pointer is on them.
                ? BoxDecoration(color: active ? t.f2 : (_dragging || s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: rounded(6))
                : BoxDecoration(
                    color: active || _dragging ? t.card : (s.hovered ? t.f2 : t.f1),
                    borderRadius: rounded(8),
                    border: Border.all(color: active || _dragging ? t.cardRim : t.line),
                    boxShadow: active || _dragging
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: t.dark ? .32 : .08),
                              blurRadius: 6,
                              offset: const Offset(0, 1.5),
                            ),
                          ]
                        : const [],
                  ),
            child: ListenableBuilder(
              // A row in the list says what runs in its terminal, so it
              // follows the terminal too.
              listenable: widget.vertical && tab is TermTab
                  ? Listenable.merge([tab, core.devices, ...(tab as TermTab).panes])
                  : Listenable.merge([tab, core.devices]),
              builder: (context, _) {
                final tab = this.tab;
                final pane = tab is TermTab ? tab.pane : null;
                final onFill = widget.vertical && active;
                final Widget mark = pane == null
                    ? AppIcon(
                        tab is ChangesTab
                            ? (tab.commit != null ? LucideIcons300.gitCommitHorizontal : LucideIcons300.fileDiff)
                            : (tab is BoardTab ? LucideIcons300.presentation : LucideIcons300.fileCode),
                        size: 13,
                        color: onFill ? t.tx : t.t2,
                      )
                    : switch (pane.frame?.status) {
                        rs.StatusKind.connecting => const PulseDot(size: 7),
                        rs.StatusKind.failed => AppIcon(LucideIcons300.circleAlert, size: 13, color: t.bad),
                        rs.StatusKind.closed => AppIcon(LucideIcons300.circleOff, size: 13, color: t.t3),
                        // A shell with administrator rights says so before anything else.
                        _ when pane.admin => Tooltip(
                          message: 'Administrator rights',
                          child: FilledIcon(FilledShape.shield, size: 13, color: onFill ? t.tx : t.t2),
                        ),
                        _ => switch (pane.hostId == null ? null : core.library.host(pane.hostId)) {
                          final host? => HostGlyph(host, size: 13, plain: onFill ? t.tx : t.t2),
                          null => AppIcon(
                            pane.joined ? LucideIcons300.monitorSmartphone : (pane.local ? LucideIcons300.terminal : LucideIcons300.server),
                            size: 13,
                            color: onFill ? t.tx : t.t2,
                          ),
                        },
                      };
                final style = widget.vertical
                    ? t.body.copyWith(height: 1.2, color: t.tx)
                    : t.label.copyWith(color: active || s.hovered ? t.tx : t.t2, fontWeight: FontWeight.w400);
                final name = _name;
                return Row(
                  children: [
                    SizedBox(width: 14, child: Center(child: mark)),
                    if (tab is TermTab && tab.broadcast) ...[
                      const SizedBox(width: 6),
                      Tooltip(
                        message: 'What you type goes to every pane',
                        child: AppIcon(LucideIcons300.radioTower, size: 12, color: t.warn),
                      ),
                    ],
                    const SizedBox(width: 7),
                    Expanded(
                      child: name != null
                          ? Focus(
                              onKeyEvent: (_, e) {
                                if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
                                  _endRename(save: false);
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              child: TextField(
                                controller: name,
                                focusNode: _nameFocus,
                                style: style.copyWith(color: t.tx),
                                cursorColor: t.accent,
                                cursorWidth: 1.5,
                                decoration: const InputDecoration(isCollapsed: true, border: InputBorder.none, hintText: 'Tab name'),
                                onSubmitted: (_) => _endRename(save: true),
                              ),
                            )
                          : Text(
                              widget.vertical ? _rowTitle(tab) : tab.title,
                              maxLines: 1,
                              overflow: widget.vertical ? TextOverflow.ellipsis : TextOverflow.fade,
                              softWrap: false,
                              style: style,
                            ),
                    ),
                    if (tab.pinned)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, right: 2),
                        child: AppIcon(LucideIcons300.pin, size: 11, color: t.t3),
                      ),
                    // Another of the user's computers sees this tab and types in it.
                    if (tab is TermTab && core.devices.inTab(tab.panes) != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, right: 2),
                        child: Tooltip(
                          message: '${core.devices.inTab(tab.panes)} is in this tab',
                          child: AppIcon(LucideIcons300.monitorSmartphone, size: 12, color: t.accent),
                        ),
                      ),
                    // A file in the tab has changes that are not saved yet.
                    if ((tab is EditorTab && tab.group.files.any((file) => file.dirty && !file.scratch)) || (tab is BoardTab && tab.dirty))
                      Padding(
                        padding: const EdgeInsets.only(left: 5, right: 3),
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(color: t.t2, shape: BoxShape.circle),
                        ),
                      ),
                    // A pinned tab has no close button: it closes from its menu.
                    if (!tab.pinned)
                      AnimatedOpacity(
                        opacity: active || s.hovered ? 1 : 0,
                        duration: Motion.fast,
                        curve: Motion.smooth,
                        child: WIconButton(
                          icon: LucideIcons300.x,
                          label: 'Close',
                          size: 20,
                          iconSize: 12,
                          color: onFill ? t.t2 : null,
                          onTap: () => askToClose(context, tab),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// What the page in front puts in the window's toolbar: its name, a few
/// words, its buttons, and in the middle what picks its parts.
class BarSpec {
  const BarSpec({required this.title, this.note, this.actions = const [], this.middle, this.listTitle, this.listActions = const [], this.listWidth = 0});
  final String title;
  final String? note;
  final List<Widget> actions;
  final Widget? middle;

  /// The page's own list, at its start, beside the rail: its name and
  /// buttons go in the toolbar over it, as the SSH list's do.
  final String? listTitle;
  final List<Widget> listActions;
  final double listWidth;
}

/// The toolbar of the page in front. Null while no page says.
final pageBar = ValueNotifier<BarSpec?>(null);

/// The top of a page, as a Mac window has it: its name at the start of
/// the toolbar, its buttons at the end. Nothing of it is drawn in the page.
class PageHeader extends StatefulWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.note,
    this.actions = const [],
    this.middle,
    this.listTitle,
    this.listActions = const [],
    this.listWidth = 0,
  });
  final String title;
  final String? note;
  final List<Widget> actions;
  final Widget? middle;
  final String? listTitle;
  final List<Widget> listActions;
  final double listWidth;

  @override
  State<PageHeader> createState() => _PageHeaderState();
}

class _PageHeaderState extends State<PageHeader> {
  /// The header whose page is in the toolbar now.
  static _PageHeaderState? _shown;

  /// Headers in the order they came. The newest page has the toolbar: the
  /// page going away still draws while it fades, and must not take it back.
  static int _made = 0, _newest = 0;
  final int _born = ++_made;

  /// Puts this page in the toolbar, after this frame: the toolbar can't
  /// change while the page is drawn.
  void _put() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _born < _newest) return;
      _newest = _born;
      _shown = this;
      pageBar.value = BarSpec(
        title: widget.title,
        note: widget.note,
        actions: widget.actions,
        middle: widget.middle,
        listTitle: widget.listTitle,
        listActions: widget.listActions,
        listWidth: widget.listWidth,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    _put();
  }

  @override
  void didUpdateWidget(PageHeader old) {
    super.didUpdateWidget(old);
    _put();
  }

  @override
  void dispose() {
    if (_shown == this) {
      _shown = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_shown == null) pageBar.value = null;
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(height: 6);
}

/// What a page shows when it has nothing to list yet.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.text, this.actions = const []});
  final IconData icon;
  final String title, text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphTile(icon: icon, size: 52).pop(origin: Alignment.center),
            const SizedBox(height: 14),
            Text(title, style: t.title).rise(1),
            const SizedBox(height: 4),
            Text(text, textAlign: TextAlign.center, style: t.small.copyWith(height: 1.45)).rise(2),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 16),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, a) in actions.indexed) ...[if (i > 0) const SizedBox(width: 8), a],
                ],
              ).rise(3),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks before something that cannot be undone. True when the user agreed.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  String cancel = 'Cancel',
  bool danger = true,
}) async {
  final t = context.tk;
  final yes = await showSheet<bool>(
    context,
    width: 360,
    builder: (context) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: t.title),
          const SizedBox(height: 5),
          Text(text, style: t.small.copyWith(height: 1.45)),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              WButton(label: cancel, height: 28, onTap: () => Navigator.of(context).pop(false)),
              const SizedBox(width: 8),
              WButton(label: action, height: 28, danger: danger, primary: !danger, onTap: () => Navigator.of(context).pop(true)),
            ],
          ),
        ],
      ),
    ),
  );
  return yes ?? false;
}
