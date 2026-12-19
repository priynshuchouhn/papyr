import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/app_config.dart';
import '../../app/providers.dart';
import '../../app/theme/tokens.dart';
import '../../core/models/page_spec.dart';
import '../../shared/widgets/window_drag_area.dart';
import '../export/export_flows.dart';
import '../library/data/library_sync.dart';
import '../library/presentation/library_location_flows.dart';
import '../updates/update_controller.dart';
import '../updates/update_dialog.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final prefs = ref.watch(preferencesProvider);
    final notifier = ref.read(preferencesProvider.notifier);
    final window = ref.watch(windowServiceProvider);
    final paths = ref.watch(appPathsProvider);
    final export = ExportFlows(context, ref);
    final location = LibraryLocationFlows(context, ref);
    final sync = ref.watch(librarySyncProvider);
    final updates = ref.watch(updateControllerProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WindowDragArea(child: SizedBox(height: window.topBarHeight - 16)),
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 24, 18),
          child: Text('Settings', style: context.text.headlineSmall),
        ),
        Divider(color: c.border, indent: 32, endIndent: 24),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(32, 20, 32, 40),
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Section(
                        title: 'Appearance',
                        children: [
                          _Row(
                            label: 'Theme',
                            child: SegmentedButton<ThemeMode>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(value: ThemeMode.system, label: Text('System')),
                                ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                                ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                              ],
                              selected: {prefs.themeMode},
                              onSelectionChanged: (s) => notifier.update((p) => p.copyWith(themeMode: s.first)),
                            ),
                          ),
                        ],
                      ),
                      _Section(
                        title: 'New notebooks',
                        children: [
                          _Row(
                            label: 'Paper',
                            child: DropdownButton<PaperStyle>(
                              value: prefs.defaultPaper,
                              underline: const SizedBox.shrink(),
                              items: [
                                for (final s in PaperStyle.paperStyles)
                                  DropdownMenuItem(value: s, child: Text(s.label)),
                              ],
                              onChanged: (v) => v == null ? null : notifier.update((p) => p.copyWith(defaultPaper: v)),
                            ),
                          ),
                          _Row(
                            label: 'Page size',
                            description: 'Save your own sizes from Custom… in the New Notebook dialog.',
                            child: DropdownButton<String>(
                              value: prefs.defaultPageSize.id,
                              underline: const SizedBox.shrink(),
                              items: [
                                for (final o in prefs.pageSizes) DropdownMenuItem(value: o.id, child: Text(o.label)),
                              ],
                              onChanged: (v) =>
                                  v == null ? null : notifier.update((p) => p.copyWith(defaultPageSizeId: v)),
                            ),
                          ),
                          for (final o in prefs.savedPageSizes)
                            _Row(
                              label: o.label,
                              description: 'Saved page size, ${o.millimetres}',
                              child: IconButton(
                                icon: const Icon(Icons.delete_outline, size: 18),
                                tooltip: 'Delete ${o.label}',
                                onPressed: () => notifier.update((p) => p.withoutSavedSize(o.id)),
                              ),
                            ),
                        ],
                      ),
                      _Section(
                        title: 'Input',
                        children: [
                          _Row(
                            label: Platform.isIOS ? 'Draw with Apple Pencil only' : 'Draw with stylus only',
                            description: Platform.isIOS
                                ? 'When on, only the Pencil writes; fingers scroll, pinch to zoom and select. '
                                      'When off, fingers write too, and two fingers scroll.'
                                : 'When on, the mouse and touch do not draw with pens; use a tablet stylus.',
                            child: Switch(
                              value: prefs.stylusOnlyDrawing,
                              onChanged: (v) => notifier.update((p) => p.copyWith(stylusOnlyDrawing: v)),
                            ),
                          ),
                        ],
                      ),
                      if (ref.watch(handwritingRecognizerProvider).isAvailable)
                        _Section(
                          title: 'Search',
                          children: [
                            _Row(
                              label: 'Search handwriting',
                              description:
                                  'Reads your handwriting on this device, in the background, so search can find it. '
                                  'Nothing leaves your device.',
                              child: Switch(
                                value: prefs.searchHandwriting,
                                onChanged: (v) => notifier.update((p) => p.copyWith(searchHandwriting: v)),
                              ),
                            ),
                          ],
                        ),
                      _Section(
                        title: 'Backup',
                        children: [
                          _Row(
                            label: 'Back up library',
                            description: 'Saves every notebook, PDF, note and folder to a single file.',
                            child: OutlinedButton(onPressed: export.createBackup, child: const Text('Create Backup…')),
                          ),
                          _Row(
                            label: 'Restore',
                            description: 'Adds the contents of a backup file to this library.',
                            child: OutlinedButton(onPressed: export.restoreBackup, child: const Text('Restore…')),
                          ),
                        ],
                      ),
                      _Section(
                        title: 'Library & Sync',
                        children: [
                          _Row(
                            label: 'Library folder',
                            description: paths.libraryIsElsewhere
                                ? paths.libraryRoot.path
                                : 'On this device only. Choose a folder in iCloud Drive, Dropbox or OneDrive '
                                      'to use the same library on your other devices.',
                            child: OutlinedButton(
                              onPressed: location.chooseFolder,
                              child: Text(paths.libraryIsElsewhere ? 'Change…' : 'Choose Folder…'),
                            ),
                          ),
                          if (paths.libraryIsElsewhere) ...[
                            ListenableBuilder(
                              listenable: sync,
                              builder: (context, _) => _Row(
                                label: 'Changes from other devices',
                                description: _syncStatus(sync),
                                child: OutlinedButton(
                                  onPressed: sync.scanning ? null : sync.scanNow,
                                  child: const Text('Check Now'),
                                ),
                              ),
                            ),
                            _Row(
                              label: 'Stop syncing',
                              description: 'Copies the library back to this device. The folder is left as it is.',
                              child: OutlinedButton(
                                onPressed: location.useLocalFolder,
                                child: const Text('Keep on This Device…'),
                              ),
                            ),
                          ],
                          if (!Platform.isIOS)
                            _Row(
                              label: paths.libraryIsElsewhere ? 'Show library' : 'Data folder',
                              description: paths.libraryIsElsewhere
                                  ? 'Search index, version history and settings stay on this device, in ${paths.root.path}'
                                  : paths.root.path,
                              child: OutlinedButton(
                                onPressed: () => ref.read(externalOpenerProvider).revealDirectory(paths.libraryRoot),
                                child: Text(
                                  Platform.isMacOS
                                      ? 'Show in Finder'
                                      : (Platform.isWindows ? 'Show in Explorer' : 'Open Folder'),
                                ),
                              ),
                            ),
                        ],
                      ),
                      ListenableBuilder(
                        listenable: updates,
                        builder: (context, _) => _Section(
                          title: 'Updates',
                          children: [
                            _Row(
                              label: '${AppConfig.name} ${AppConfig.version}',
                              description: switch (updates.status) {
                                UpdateStatus.checking => 'Checking…',
                                UpdateStatus.upToDate => 'This is the newest version.',
                                UpdateStatus.available => 'Version ${updates.available!.version} is available.',
                                UpdateStatus.failed => updates.error,
                                UpdateStatus.idle => 'New versions are published on GitHub.',
                              },
                              child: updates.status == UpdateStatus.available
                                  ? FilledButton(
                                      onPressed: () => showUpdateDialog(context, ref, updates.available!),
                                      child: const Text('Get Update…'),
                                    )
                                  : OutlinedButton(
                                      onPressed: updates.status == UpdateStatus.checking ? null : updates.check,
                                      child: const Text('Check for Updates'),
                                    ),
                            ),
                            _Row(
                              label: 'Check automatically',
                              description:
                                  'Once a day, Papyr asks GitHub whether a newer version exists. '
                                  'Nothing about you or your notes is sent.',
                              child: Switch(
                                value: prefs.checkForUpdates,
                                onChanged: (v) => notifier.update((p) => p.copyWith(checkForUpdates: v)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        paths.libraryIsElsewhere
                            ? '${AppConfig.name} ${AppConfig.version} · Papyr sends your notes nowhere: '
                                  'your sync service copies the library folder between your devices.'
                            : '${AppConfig.name} ${AppConfig.version} · Everything is stored locally on this device.',
                        style: context.text.bodySmall?.copyWith(color: c.textTertiary),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

String _syncStatus(LibrarySync sync) {
  if (sync.scanning) return 'Checking…';
  if (sync.lastError != null) return 'The library folder could not be read. Papyr will try again.';
  final last = sync.lastScan;
  if (last == null) return 'Picked up automatically while Papyr is open.';
  final ago = DateTime.now().difference(last);
  final when = ago.inSeconds < 60 ? 'just now' : (ago.inMinutes < 60 ? '${ago.inMinutes} min ago' : 'earlier');
  return 'Picked up automatically while Papyr is open. Last checked $when.';
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title.toUpperCase(), style: context.text.labelSmall),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(Radii.lg),
              border: Border.all(color: c.border),
            ),
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) Divider(color: c.border, height: 1),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.child, this.description});
  final String label;
  final String? description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
                if (description != null) ...[
                  const SizedBox(height: 2),
                  SelectableText(description!, style: context.text.bodySmall?.copyWith(color: c.textTertiary)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          child,
        ],
      ),
    );
  }
}
