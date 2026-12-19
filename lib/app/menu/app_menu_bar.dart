import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/platform_shortcuts.dart';
import '../../features/help/help_flows.dart';
import '../config/app_config.dart';
import 'app_commands.dart';

/// The native macOS menu bar. Items call into [CommandRegistry]; Edit
/// commands go to the focused text field first when one has focus.
///
/// Key presses reach the app's own shortcuts before the menu: the menu only
/// handles a key combination when no widget did, so nothing runs twice.
class AppMenuBar extends ConsumerStatefulWidget {
  const AppMenuBar({super.key, required this.child, this.navigatorContext});

  final Widget child;

  /// A context under the app's navigator, for Help windows.
  final BuildContext? Function()? navigatorContext;

  /// Whether this platform gets a native menu bar.
  static bool get isSupported => defaultTargetPlatform == TargetPlatform.macOS;

  @override
  ConsumerState<AppMenuBar> createState() => _AppMenuBarState();
}

class _AppMenuBarState extends ConsumerState<AppMenuBar> {
  bool _textFocused = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusChanged);
    _textFocused = _focusedText() != null;
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    super.dispose();
  }

  void _focusChanged() {
    final focused = _focusedText() != null;
    if (focused != _textFocused && mounted) setState(() => _textFocused = focused);
  }

  /// Context of the focused editable text, if any.
  static BuildContext? _focusedText() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null || !context.mounted) return null;
    return context.findAncestorStateOfType<EditableTextState>() == null ? null : context;
  }

  @override
  Widget build(BuildContext context) {
    if (!AppMenuBar.isSupported) {
      // No menu bar: F1 and Ctrl+/ open help from anywhere.
      final s = PlatformShortcuts.current();
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.f1): () => _help(HelpFlows.help),
          s.primary(LogicalKeyboardKey.slash): () => _help(HelpFlows.shortcuts),
        },
        child: widget.child,
      );
    }
    final registry = ref.watch(commandRegistryProvider);
    return ListenableBuilder(
      listenable: registry,
      builder: (context, child) => PlatformMenuBar(menus: _menus(registry), child: child),
      child: widget.child,
    );
  }

  void _help(Future<void> Function(BuildContext) open) {
    final context = widget.navigatorContext?.call();
    if (context != null && context.mounted) unawaited(open(context));
  }

  List<PlatformMenuItem> _menus(CommandRegistry registry) {
    PlatformMenuItem item(String label, AppCommand command, [MenuSerializableShortcut? shortcut]) => PlatformMenuItem(
      label: label,
      shortcut: shortcut,
      onSelected: registry.isAvailable(command) ? () => registry.invoke(command) : null,
    );

    /// Edit commands act on the focused text field, else on the screen.
    PlatformMenuItem edit(String label, Intent textIntent, AppCommand? command, MenuSerializableShortcut shortcut) {
      final enabled = _textFocused || (command != null && registry.isAvailable(command));
      return PlatformMenuItem(
        label: label,
        shortcut: shortcut,
        onSelected: enabled
            ? () {
                final text = _focusedText();
                if (text != null) {
                  Actions.maybeInvoke(text, textIntent);
                } else if (command != null) {
                  registry.invoke(command);
                }
              }
            : null,
      );
    }

    const cmd = _Cmd.new;
    const cause = SelectionChangedCause.keyboard;
    return [
      PlatformMenu(
        label: AppConfig.name,
        menus: [
          const PlatformMenuItemGroup(members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.about)]),
          PlatformMenuItemGroup(
            members: [
              item('Check for Updates…', AppCommand.checkForUpdates),
              item('Settings…', AppCommand.settings, cmd(LogicalKeyboardKey.comma)),
            ],
          ),
          const PlatformMenuItemGroup(
            members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.servicesSubmenu)],
          ),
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
              item('New Notebook…', AppCommand.newNotebook, cmd(LogicalKeyboardKey.keyN)),
              item('New Note', AppCommand.newNote, cmd(LogicalKeyboardKey.keyN, alt: true)),
              item('New Folder…', AppCommand.newFolder, cmd(LogicalKeyboardKey.keyN, shift: true)),
              item('Import…', AppCommand.importPdf, cmd(LogicalKeyboardKey.keyO)),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Close', AppCommand.close, cmd(LogicalKeyboardKey.keyW)),
              item('Save Now', AppCommand.save, cmd(LogicalKeyboardKey.keyS)),
              item('Version History…', AppCommand.versionHistory),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Export…', AppCommand.exportPdf, cmd(LogicalKeyboardKey.keyE)),
              item('Export as Markdown…', AppCommand.exportMarkdown),
              item('Export as JSON…', AppCommand.exportJson),
            ],
          ),
          PlatformMenuItemGroup(members: [item('Print…', AppCommand.print, cmd(LogicalKeyboardKey.keyP))]),
          PlatformMenuItemGroup(
            members: [
              item('Create Backup…', AppCommand.createBackup),
              item('Restore from Backup…', AppCommand.restoreBackup),
            ],
          ),
        ],
      ),
      PlatformMenu(
        label: 'Edit',
        menus: [
          PlatformMenuItemGroup(
            members: [
              edit('Undo', const UndoTextIntent(cause), AppCommand.undo, cmd(LogicalKeyboardKey.keyZ)),
              edit('Redo', const RedoTextIntent(cause), AppCommand.redo, cmd(LogicalKeyboardKey.keyZ, shift: true)),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              edit('Cut', const CopySelectionTextIntent.cut(cause), AppCommand.cut, cmd(LogicalKeyboardKey.keyX)),
              edit('Copy', CopySelectionTextIntent.copy, AppCommand.copy, cmd(LogicalKeyboardKey.keyC)),
              edit('Paste', const PasteTextIntent(cause), AppCommand.paste, cmd(LogicalKeyboardKey.keyV)),
              edit('Select All', const SelectAllTextIntent(cause), AppCommand.selectAll, cmd(LogicalKeyboardKey.keyA)),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Duplicate', AppCommand.duplicate, cmd(LogicalKeyboardKey.keyD)),
              item('Delete Selection', AppCommand.delete),
            ],
          ),
          PlatformMenuItemGroup(members: [item('Find…', AppCommand.find, cmd(LogicalKeyboardKey.keyF))]),
        ],
      ),
      PlatformMenu(
        label: 'Format',
        menus: [
          PlatformMenuItemGroup(
            members: [
              item('Bold', AppCommand.bold, cmd(LogicalKeyboardKey.keyB)),
              item('Italic', AppCommand.italic, cmd(LogicalKeyboardKey.keyI)),
              item('Underline', AppCommand.underline, cmd(LogicalKeyboardKey.keyU)),
              item('Strikethrough', AppCommand.strikethrough, cmd(LogicalKeyboardKey.keyX, shift: true)),
              item('Link…', AppCommand.link, cmd(LogicalKeyboardKey.keyK)),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Heading 1', AppCommand.heading1, cmd(LogicalKeyboardKey.digit1, alt: true)),
              item('Heading 2', AppCommand.heading2, cmd(LogicalKeyboardKey.digit2, alt: true)),
              item('Heading 3', AppCommand.heading3, cmd(LogicalKeyboardKey.digit3, alt: true)),
              item('Body Text', AppCommand.body, cmd(LogicalKeyboardKey.digit0, alt: true)),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Bulleted List', AppCommand.bulletList, cmd(LogicalKeyboardKey.digit8, shift: true)),
              item('Numbered List', AppCommand.numberedList, cmd(LogicalKeyboardKey.digit7, shift: true)),
              item('Code Block', AppCommand.codeBlock),
            ],
          ),
        ],
      ),
      PlatformMenu(
        label: 'View',
        menus: [
          PlatformMenuItemGroup(
            members: [
              item('Zoom In', AppCommand.zoomIn, cmd(LogicalKeyboardKey.equal)),
              item('Zoom Out', AppCommand.zoomOut, cmd(LogicalKeyboardKey.minus)),
              item('Fit Width', AppCommand.fitWidth, cmd(LogicalKeyboardKey.digit0)),
              item('Actual Size', AppCommand.actualSize, cmd(LogicalKeyboardKey.digit1)),
            ],
          ),
          PlatformMenuItemGroup(
            members: [item('Show or Hide Pages', AppCommand.togglePageStrip, cmd(LogicalKeyboardKey.backslash))],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Show Next Tab', AppCommand.nextTab, cmd(LogicalKeyboardKey.bracketRight, shift: true)),
              item('Show Previous Tab', AppCommand.previousTab, cmd(LogicalKeyboardKey.bracketLeft, shift: true)),
            ],
          ),
          const PlatformMenuItemGroup(
            members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.toggleFullScreen)],
          ),
        ],
      ),
      PlatformMenu(
        label: 'Page',
        menus: [
          PlatformMenuItemGroup(
            members: [
              // PageUp/PageDown work on the canvas; plain keys are left out of
              // the menu so they never compete with typing.
              item('Previous Page', AppCommand.previousPage),
              item('Next Page', AppCommand.nextPage),
              item('Go to Page…', AppCommand.goToPage, cmd(LogicalKeyboardKey.keyG, alt: true)),
              item('Bookmark Page…', AppCommand.bookmarkPage, cmd(LogicalKeyboardKey.keyB, shift: true)),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Insert Page', AppCommand.insertPage, cmd(LogicalKeyboardKey.enter)),
              item('Duplicate Page', AppCommand.duplicatePage),
              item('Delete Page…', AppCommand.deletePage),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Move or Copy Pages…', AppCommand.movePages),
              item('Insert Pages from Notebook…', AppCommand.insertPagesFromDocument),
              item('Insert PDF…', AppCommand.insertPdf),
              item('Insert Pictures as Pages…', AppCommand.insertImagePages),
            ],
          ),
          PlatformMenuItemGroup(
            members: [item('Insert Image…', AppCommand.insertImage, cmd(LogicalKeyboardKey.keyI, shift: true))],
          ),
        ],
      ),
      PlatformMenu(
        label: 'Tools',
        menus: [
          PlatformMenuItemGroup(
            members: [
              item('Pen', AppCommand.toolPen),
              item('Pencil', AppCommand.toolPencil),
              item('Highlighter', AppCommand.toolHighlighter),
              item('Eraser', AppCommand.toolEraser),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Select', AppCommand.toolSelect),
              item('Lasso', AppCommand.toolLasso),
              item('Shapes', AppCommand.toolShape),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Text', AppCommand.toolText),
              item('Laser Pointer', AppCommand.toolLaser),
              item('Show/Hide Ruler', AppCommand.toggleRuler),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item('Start/Stop Recording', AppCommand.recordAudio, cmd(LogicalKeyboardKey.keyR, alt: true)),
              item('Pause/Resume Recording', AppCommand.pauseRecording),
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
          PlatformMenuItemGroup(
            members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.arrangeWindowsInFront)],
          ),
        ],
      ),
      PlatformMenu(
        label: 'Help',
        menus: [
          PlatformMenuItemGroup(
            members: [
              PlatformMenuItem(
                label: '${AppConfig.name} Help',
                shortcut: cmd(LogicalKeyboardKey.slash, shift: true),
                onSelected: () => _help(HelpFlows.help),
              ),
              PlatformMenuItem(
                label: 'Keyboard Shortcuts',
                shortcut: cmd(LogicalKeyboardKey.slash),
                onSelected: () => _help(HelpFlows.shortcuts),
              ),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              PlatformMenuItem(
                label: 'Welcome to ${AppConfig.name}',
                onSelected: () => _help((context) => HelpFlows.welcome(context, registry)),
              ),
            ],
          ),
        ],
      ),
    ];
  }
}

/// ⌘-based shortcut; the menu bar only exists on macOS.
class _Cmd extends SingleActivator {
  const _Cmd(super.trigger, {super.shift, super.alt}) : super(meta: true);
}
