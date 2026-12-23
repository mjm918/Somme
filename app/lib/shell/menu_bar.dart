import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/looks/looks.dart';
import '../features/notes/note_sheet.dart';
import '../core/core.dart';
import '../features/board/board_tab.dart';
import '../features/editor/big_model.dart';
import '../features/editor/editor_actions.dart';
import '../features/editor/editor_model.dart';
import '../features/terminal/term_tab.dart';
import '../features/terminal/side_panel.dart';
import '../features/terminal/term_controller.dart';
import '../features/update/update.dart' show updates;
import '../platform/platform_info.dart' as os;
import 'app_shell.dart';

const _repository = 'https://github.com/mjm918/Somme';

/// The menu bar at the top of the screen on a Mac. Other systems have no
/// such bar: there the same things are done with keys, the palette and the
/// menus in the window.
class AppMenuBar extends StatelessWidget {
  const AppMenuBar({super.key, required this.child});
  final Widget child;

  /// Asks the terminal in front. When the command is not for it, like a
  /// copy while a text field has the keyboard, the field gets [orElse].
  /// The file being typed in, when the keyboard is in a code editor.
  static EditorFile? get _file {
    final file = core.work.editor?.active;
    return file != null && file.focus.hasFocus ? file : null;
  }

  /// The file the keyboard is in: in its code, or in its Markdown preview.
  static EditorFile? get _fileInFront {
    final file = core.work.editor?.active;
    return file != null && file.hasKeys ? file : null;
  }

  static void _term(TermCommand what, [Intent? orElse]) {
    final work = core.work;
    // The code editor has its own way to do these.
    final file = _file;
    // A big file keeps its text in the core, and has its own find bar.
    final big = core.work.editor?.active?.bigDoc;
    if (big != null && (file != null || big.queryFocus.hasFocus)) {
      final inText = file != null;
      switch (what) {
        case TermCommand.copy when inText:
          big.copy();
        case TermCommand.paste when inText:
          big.paste();
        case TermCommand.selectAll when inText:
          big.selectAll();
        case TermCommand.find:
          big.openBar(BigBar.find);
        case TermCommand.findNext:
          big.findOrOpen(forward: true);
        case TermCommand.findPrevious:
          big.findOrOpen(forward: false);
        default:
          // The box in the find bar does the rest itself.
          final at = FocusManager.instance.primaryFocus?.context;
          if (!inText && orElse != null && at != null) Actions.maybeInvoke(at, orElse);
      }
      return;
    }
    if (file != null) {
      switch (what) {
        case TermCommand.copy:
          file.code.copy();
        case TermCommand.paste:
          file.code.paste();
        case TermCommand.selectAll:
          file.code.selectAll();
        case TermCommand.find:
          file.find.findMode();
        case TermCommand.findNext:
          file.find.nextMatch();
        case TermCommand.findPrevious:
          file.find.previousMatch();
        default:
          break;
      }
      return;
    }
    final pane = work.pane;
    if (pane != null && pane.command(what)) return;
    final at = FocusManager.instance.primaryFocus?.context;
    if (orElse != null && at != null) Actions.maybeInvoke(at, orElse);
  }

  /// Undo, redo and cut: in the code editor, or in the box being typed in.
  static void _edit(void Function(EditorFile file) inCode, Intent orElse) {
    final file = _file;
    if (file != null) return inCode(file);
    final at = FocusManager.instance.primaryFocus?.context;
    if (at != null) Actions.maybeInvoke(at, orElse);
  }

  @override
  Widget build(BuildContext context) {
    if (!os.isMac) return child;
    return ListenableBuilder(
      listenable: Listenable.merge([core.work, core.vault]),
      builder: (context, _) {
        final work = core.work;
        // Menus work once the first tabs are up. Only locking needs the vault.
        final open = core.up;
        final tab = open ? work.active : null;
        final terms = tab is TermTab ? tab : null;
        final live = terms != null && !terms.pane.replay;
        final files = open ? work.editor : null;
        PlatformMenuItem item(String label, VoidCallback? run, {MenuSerializableShortcut? key}) =>
            PlatformMenuItem(label: label, shortcut: key, onSelected: run);
        VoidCallback? when(bool ok, VoidCallback run) => ok ? run : null;
        VoidCallback? term(TermCommand what, [Intent? orElse]) =>
            () => _term(what, orElse);
        SingleActivator cmd(LogicalKeyboardKey key, {bool shift = false, bool alt = false}) => SingleActivator(key, meta: true, shift: shift, alt: alt);
        void go(Section s) => work.go(s);
        return PlatformMenuBar(
          menus: [
            PlatformMenu(
              label: 'Somme',
              menus: [
                PlatformMenuItemGroup(
                  members: [
                    const PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.about),
                    item('Check for Updates…', when(open, () => updates.checkNow(context))),
                  ],
                ),
                PlatformMenuItemGroup(members: [item('Settings…', when(open, () => go(Section.settings)), key: cmd(LogicalKeyboardKey.comma))]),
                const PlatformMenuItemGroup(members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.servicesSubmenu)]),
                const PlatformMenuItemGroup(
                  members: [
                    PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.hide),
                    PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.hideOtherApplications),
                    PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.showAllApplications),
                  ],
                ),
                const PlatformMenuItemGroup(members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.quit)]),
              ],
            ),
            PlatformMenu(
              label: 'File',
              menus: [
                PlatformMenuItemGroup(
                  members: [
                    item('New Tab', when(open, work.openLocal), key: cmd(LogicalKeyboardKey.keyT)),
                    item('New Admin Terminal', when(open, work.openAdmin), key: cmd(LogicalKeyboardKey.keyT, alt: true)),
                    item('New Text Editor', when(open, work.newEditor), key: cmd(LogicalKeyboardKey.keyN)),
                    item('New Board', when(open, work.newBoard), key: cmd(LogicalKeyboardKey.keyN, shift: true)),
                    item('New Note', when(open, quickNote), key: cmd(LogicalKeyboardKey.keyN, alt: true)),
                    item('Open File…', when(open, work.pickFiles), key: cmd(LogicalKeyboardKey.keyO)),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item(
                      'Save',
                      when(files?.active != null || work.active is BoardTab, () {
                        if (core.work.active case final BoardTab board) {
                          board.save();
                          return;
                        }
                        final file = core.work.editor?.active;
                        if (file != null) saveFile(file);
                      }),
                      key: cmd(LogicalKeyboardKey.keyS),
                    ),
                    if (work.active is BoardTab)
                      item('Save As…', () => (core.work.active as BoardTab).save(askWhere: true), key: cmd(LogicalKeyboardKey.keyS, shift: true)),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item('Split Right', when(live, () => work.split(Axis.horizontal)), key: cmd(LogicalKeyboardKey.keyD)),
                    item('Split Left', when(live, () => work.split(Axis.horizontal, before: true))),
                    item('Split Down', when(live, () => work.split(Axis.vertical)), key: cmd(LogicalKeyboardKey.keyD, shift: true)),
                    item('Split Up', when(live, () => work.split(Axis.vertical, before: true))),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [item('Command Palette…', when(open, () => core.palette.value = !core.palette.value), key: cmd(LogicalKeyboardKey.keyP))],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item(
                      'Close Pane',
                      when(tab != null, () {
                        // In a code editor it closes the file being typed in.
                        final file = _fileInFront;
                        final group = core.work.editor;
                        if (file != null && group != null) {
                          closeFiles(group, [file]);
                        } else {
                          closeFront(context);
                        }
                      }),
                      key: cmd(LogicalKeyboardKey.keyW),
                    ),
                    item('Close Tab', when(tab != null, () => askToClose(context, tab!)), key: cmd(LogicalKeyboardKey.keyW, shift: true)),
                  ],
                ),
              ],
            ),
            PlatformMenu(
              label: 'Edit',
              menus: [
                PlatformMenuItemGroup(
                  members: [
                    item(
                      'Undo',
                      () => _edit((file) => file.bigDoc == null ? file.code.undo() : file.bigDoc!.undo(), const UndoTextIntent(SelectionChangedCause.keyboard)),
                      key: cmd(LogicalKeyboardKey.keyZ),
                    ),
                    item(
                      'Redo',
                      () => _edit((file) => file.bigDoc == null ? file.code.redo() : file.bigDoc!.redo(), const RedoTextIntent(SelectionChangedCause.keyboard)),
                      key: cmd(LogicalKeyboardKey.keyZ, shift: true),
                    ),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item(
                      'Cut',
                      () => _edit(
                        (file) => file.bigDoc == null ? file.code.cut() : file.bigDoc!.cut(),
                        const CopySelectionTextIntent.cut(SelectionChangedCause.keyboard),
                      ),
                      key: cmd(LogicalKeyboardKey.keyX),
                    ),
                    item('Copy', term(TermCommand.copy, CopySelectionTextIntent.copy), key: cmd(LogicalKeyboardKey.keyC)),
                    item('Paste', term(TermCommand.paste, const PasteTextIntent(SelectionChangedCause.keyboard)), key: cmd(LogicalKeyboardKey.keyV)),
                    item(
                      'Select All',
                      term(TermCommand.selectAll, const SelectAllTextIntent(SelectionChangedCause.keyboard)),
                      key: cmd(LogicalKeyboardKey.keyA),
                    ),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item('Find…', when(tab != null, term(TermCommand.find)!), key: cmd(LogicalKeyboardKey.keyF)),
                    item('Find Next', when(tab != null, term(TermCommand.findNext)!), key: cmd(LogicalKeyboardKey.keyG)),
                    item('Find Previous', when(tab != null, term(TermCommand.findPrevious)!), key: cmd(LogicalKeyboardKey.keyG, shift: true)),
                  ],
                ),
              ],
            ),
            PlatformMenu(
              label: 'View',
              menus: [
                PlatformMenuItemGroup(
                  members: [
                    item('Show or Hide Sidebar', toggleSideList, key: const SingleActivator(LogicalKeyboardKey.keyS, meta: true, control: true)),
                    item('Toggle Side Panel', when(live, toggleSidePanel), key: cmd(LogicalKeyboardKey.keyS, shift: true)),
                    item(
                      'Session Logs',
                      when(live, () {
                        sidePart.value = SidePart.logs;
                        if (!core.settings.flag('sidePanel')) core.settings.set({'sidePanel': true});
                      }),
                    ),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item('Zoom In', when(tab != null, term(TermCommand.zoomIn)!), key: cmd(LogicalKeyboardKey.equal)),
                    item('Zoom Out', when(tab != null, term(TermCommand.zoomOut)!), key: cmd(LogicalKeyboardKey.minus)),
                    item('Actual Size', when(tab != null, term(TermCommand.zoomReset)!), key: cmd(LogicalKeyboardKey.digit0)),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item('Change Look by Chat', when(open, openLookChat)),
                    item('Reset Look to Somme Dark', resetLook, key: cmd(LogicalKeyboardKey.digit0, alt: true)),
                  ],
                ),
                const PlatformMenuItemGroup(members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.toggleFullScreen)]),
              ],
            ),
            PlatformMenu(
              label: 'Tab',
              menus: [
                PlatformMenuItemGroup(
                  members: [
                    item('Next Tab', when(open && work.tabs.isNotEmpty, () => work.step(1)), key: cmd(LogicalKeyboardKey.bracketRight, shift: true)),
                    item('Previous Tab', when(open && work.tabs.isNotEmpty, () => work.step(-1)), key: cmd(LogicalKeyboardKey.bracketLeft, shift: true)),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item('Rename Tab…', when(tab != null, () => tab!.renameAsk.value++)),
                    item(terms != null && terms.pinned ? 'Unpin Tab' : 'Pin Tab', when(live, () => work.togglePin(terms!))),
                    item(
                      terms != null && terms.broadcast ? 'Stop Broadcasting Input' : 'Broadcast Input to All Panes',
                      when(live, () => terms!.toggleBroadcast()),
                      key: cmd(LogicalKeyboardKey.keyI, alt: true),
                    ),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item('Next Pane', when(terms != null && terms.isSplit, () => terms!.step(1)), key: cmd(LogicalKeyboardKey.bracketRight)),
                    item('Previous Pane', when(terms != null && terms.isSplit, () => terms!.step(-1)), key: cmd(LogicalKeyboardKey.bracketLeft)),
                  ],
                ),
              ],
            ),
            PlatformMenu(
              label: 'Blocks',
              menus: [
                PlatformMenuItemGroup(
                  members: [
                    item('Copy Last Command', when(tab != null, term(TermCommand.copyLastCommand)!)),
                    item('Copy Last Output', when(tab != null, term(TermCommand.copyLastOutput)!)),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item('Scroll to Top', when(tab != null, term(TermCommand.scrollTop)!), key: cmd(LogicalKeyboardKey.home)),
                    item('Scroll to Bottom', when(tab != null, term(TermCommand.scrollBottom)!), key: cmd(LogicalKeyboardKey.end)),
                  ],
                ),
                PlatformMenuItemGroup(members: [item('Clear Blocks', when(tab != null, term(TermCommand.clear)!), key: cmd(LogicalKeyboardKey.keyK))]),
              ],
            ),
            PlatformMenu(
              label: 'SSH',
              menus: [
                PlatformMenuItemGroup(
                  members: [
                    item('Terminals', when(open, showTerminals), key: cmd(LogicalKeyboardKey.digit1, alt: true)),
                    item('SSH', when(open, showSsh), key: cmd(LogicalKeyboardKey.digit2, alt: true)),
                    item('Hosts', when(open, () => go(Section.hosts)), key: cmd(LogicalKeyboardKey.keyH, shift: true)),
                    item('Files', when(open, () => go(Section.files))),
                    item('Keychain', when(open, () => go(Section.keychain))),
                    item('Snippets', when(open, () => go(Section.snippets))),
                    item('Port Forwarding', when(open, () => go(Section.forwards))),
                    item('Known Hosts', when(open, () => go(Section.knownHosts))),
                    item('Automations', when(open, () => go(Section.automations)), key: cmd(LogicalKeyboardKey.digit3, alt: true)),
                    item('Notes', when(open, () => go(Section.notes)), key: cmd(LogicalKeyboardKey.digit4, alt: true)),
                    item('Secrets', when(open, () => go(Section.secrets)), key: cmd(LogicalKeyboardKey.digit5, alt: true)),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item(
                      'Lock Saved Servers and Keys',
                      when(core.vault.unlocked, () async {
                        final error = await core.vault.lock();
                        if (error != null) core.notes.show(error, bad: true);
                      }),
                      key: cmd(LogicalKeyboardKey.keyL, shift: true),
                    ),
                  ],
                ),
              ],
            ),
            const PlatformMenu(
              label: 'Window',
              menus: [
                PlatformMenuItemGroup(
                  members: [
                    PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.minimizeWindow),
                    PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.zoomWindow),
                  ],
                ),
                PlatformMenuItemGroup(members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.arrangeWindowsInFront)]),
              ],
            ),
            PlatformMenu(
              label: 'Help',
              menus: [
                item('Somme on GitHub', () => launchUrl(Uri.parse(_repository))),
                item('Report an Issue', () => launchUrl(Uri.parse('$_repository/issues/new'))),
              ],
            ),
          ],
          child: child,
        );
      },
    );
  }
}
