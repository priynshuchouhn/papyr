import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/menu/app_commands.dart';
import '../../../app/providers.dart';
import '../../export/export_flows.dart';
import '../../../app/theme/tokens.dart';
import '../../search/search_providers.dart';
import '../../updates/update_dialog.dart';
import 'library_flows.dart';
import 'library_location_flows.dart';
import 'sidebar.dart';

/// Sidebar + workspace layout for library, search and settings routes.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  String? get _folderId => location.startsWith('/folder/') ? location.substring('/folder/'.length) : null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final s = ref.watch(platformShortcutsProvider);
    final flows = LibraryFlows(context, ref);
    Future<void> newFolder() async {
      final id = await flows.newFolder(parentId: _folderId);
      if (id != null && context.mounted) context.go('/folder/$id');
    }

    void newNotebook() => flows.newNotebook(folderId: _folderId);
    void newNote() => flows.newNote(folderId: _folderId);
    void importPdf() => flows.importFiles(folderId: _folderId);
    void find() => ref.read(searchFocusProvider).requestFocus();
    void settings() => context.go('/settings');

    return Scaffold(
      body: CommandScope(
        commands: {
          AppCommand.newNotebook: newNotebook,
          AppCommand.newNote: newNote,
          AppCommand.newFolder: newFolder,
          AppCommand.importPdf: importPdf,
          AppCommand.find: find,
          AppCommand.settings: settings,
          AppCommand.checkForUpdates: () => checkForUpdates(context, ref),
          AppCommand.createBackup: () => ExportFlows(context, ref).createBackup(),
          AppCommand.restoreBackup: () => ExportFlows(context, ref).restoreBackup(),
        },
        child: CallbackShortcuts(
          bindings: {
            s.primary(LogicalKeyboardKey.keyN): newNotebook,
            s.primary(LogicalKeyboardKey.keyN, alt: true): newNote,
            s.primary(LogicalKeyboardKey.keyN, shift: true): newFolder,
            s.primary(LogicalKeyboardKey.keyO): importPdf,
            s.primary(LogicalKeyboardKey.keyF): find,
            s.primary(LogicalKeyboardKey.comma): settings,
          },
          child: Focus(
            autofocus: true,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final sidebarWidth = constraints.maxWidth < 900 ? 210.0 : 240.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: sidebarWidth,
                      child: Sidebar(location: location),
                    ),
                    VerticalDivider(width: 1, color: c.border),
                    Expanded(
                      child: ColoredBox(
                        color: c.workspace,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (ref.watch(missingLibraryLocationProvider) case final missing?)
                              _MissingLibraryBanner(path: missing),
                            Expanded(child: child),
                          ],
                        ),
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

/// The library folder chosen in Settings could not be opened (a drive that
/// is not connected, a sync service that was removed, access withdrawn).
class _MissingLibraryBanner extends ConsumerWidget {
  const _MissingLibraryBanner({required this.path});
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final flows = LibraryLocationFlows(context, ref);
    return Material(
      color: c.surface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
        child: Row(
          children: [
            Icon(Icons.cloud_off_outlined, size: 18, color: c.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Papyr can’t open your library folder “$path”. '
                'You are seeing the library kept on this device; anything you make here stays here.',
                style: context.text.bodySmall,
              ),
            ),
            const SizedBox(width: 12),
            TextButton(onPressed: flows.retry, child: const Text('Try Again')),
            TextButton(onPressed: flows.chooseFolder, child: const Text('Choose Folder…')),
          ],
        ),
      ),
    );
  }
}
