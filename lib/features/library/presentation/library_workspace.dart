import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/models/library_models.dart';
import '../../../shared/widgets/context_menu.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/window_drag_area.dart';
import '../application/library_providers.dart';
import 'document_tile.dart';
import 'library_flows.dart';

/// Main workspace: the documents of the current section or folder.
class LibraryWorkspace extends ConsumerWidget {
  const LibraryWorkspace({super.key, required this.scope});

  final LibraryScope scope;

  String _title(List<Folder> folders) => switch (scope) {
    SectionScope(section: LibrarySection.all) => 'All Notes',
    SectionScope(section: LibrarySection.recents) => 'Recents',
    SectionScope(section: LibrarySection.favorites) => 'Favorites',
    SectionScope(section: LibrarySection.notebooks) => 'Notebooks',
    SectionScope(section: LibrarySection.trash) => 'Trash',
    FolderScope(:final folderId) => folders.where((f) => f.id == folderId).map((f) => f.name).firstOrNull ?? 'Folder',
  };

  bool get _isTrash => scope == const SectionScope(LibrarySection.trash);
  bool get _isRecents => scope == const SectionScope(LibrarySection.recents);
  String? get _folderId => scope is FolderScope ? (scope as FolderScope).folderId : null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final options = ref.watch(libraryViewProvider);
    final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
    final docs = ref.watch(documentsProvider(DocumentQuery(scope, options.sort, options.filter)));
    final flows = LibraryFlows(context, ref);
    final window = ref.watch(windowServiceProvider);
    final count = docs.value?.length;
    final folderNames = {for (final f in folders) f.id: f.name};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WindowDragArea(child: SizedBox(height: window.topBarHeight - 16)),
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 24, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title(folders),
                      style: context.text.headlineSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      count == null
                          ? ' '
                          : _isTrash
                          ? '$count ${count == 1 ? 'item' : 'items'} · deleted after 30 days'
                          : '$count ${count == 1 ? 'item' : 'items'}',
                      style: context.text.bodySmall?.copyWith(color: c.textTertiary),
                    ),
                  ],
                ),
              ),
              if (_isTrash)
                OutlinedButton(onPressed: (count ?? 0) == 0 ? null : flows.emptyTrash, child: const Text('Empty Trash'))
              else ...[
                _FilterMenu(options: options),
                if (!_isRecents) _SortMenu(options: options),
                _LayoutToggle(layout: options.layout),
                const SizedBox(width: 10),
                _NewButton(folderId: _folderId),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        Divider(color: c.border, indent: 32, endIndent: 24),
        Expanded(
          child: docs.when(
            loading: () => const SizedBox.shrink(),
            error: (e, _) => EmptyState(icon: Icons.error_outline, title: 'Could not load the library', message: '$e'),
            data: (list) => list.isEmpty
                ? _empty(context, flows, options.filter)
                : options.layout == LibraryLayout.grid
                ? GridView.builder(
                    padding: const EdgeInsets.fromLTRB(32, 20, 24, 32),
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 190,
                      mainAxisSpacing: 22,
                      crossAxisSpacing: 20,
                      childAspectRatio: 0.66,
                    ),
                    itemCount: list.length,
                    itemBuilder: (_, i) => DocumentCard(key: ValueKey(list[i].id), doc: list[i]),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(22, 10, 18, 32),
                    itemExtent: 58,
                    itemCount: list.length,
                    itemBuilder: (_, i) => DocumentRow(
                      key: ValueKey(list[i].id),
                      doc: list[i],
                      folderName: scope is FolderScope ? null : folderNames[list[i].folderId],
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _empty(BuildContext context, LibraryFlows flows, KindFilter filter) {
    if (filter != KindFilter.any && !_isTrash) {
      return EmptyState(
        icon: Icons.filter_alt_off_outlined,
        title: 'No ${filter.label.toLowerCase()} here',
        message: 'Nothing matches the current filter.',
      );
    }
    final create = [
      FilledButton.icon(
        onPressed: () => flows.newNotebook(folderId: _folderId),
        icon: const Icon(Icons.edit_note, size: 18),
        label: const Text('New Notebook'),
      ),
      OutlinedButton.icon(
        onPressed: () => flows.importFiles(folderId: _folderId),
        icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
        label: const Text('Import'),
      ),
      OutlinedButton.icon(
        onPressed: () => flows.newNote(folderId: _folderId),
        icon: const Icon(Icons.notes, size: 16),
        label: const Text('New Note'),
      ),
    ];
    return switch (scope) {
      SectionScope(section: LibrarySection.all) => EmptyState(
        icon: Icons.auto_stories_outlined,
        title: 'Start your first notebook',
        message: 'Write by hand, annotate PDFs or type notes. Everything stays on this device.',
        actions: create,
      ),
      SectionScope(section: LibrarySection.recents) => const EmptyState(
        icon: Icons.schedule,
        title: 'Nothing recent yet',
        message: 'Notebooks you edit show up here.',
      ),
      SectionScope(section: LibrarySection.favorites) => const EmptyState(
        icon: Icons.star_border_rounded,
        title: 'No favorites',
        message: 'Star a notebook to keep it one click away.',
      ),
      SectionScope(section: LibrarySection.notebooks) => EmptyState(
        icon: Icons.menu_book_outlined,
        title: 'No handwritten notebooks',
        message: 'Create a notebook to start writing.',
        actions: [create.first],
      ),
      SectionScope(section: LibrarySection.trash) => const EmptyState(
        icon: Icons.delete_outline,
        title: 'Trash is empty',
        message: 'Deleted items stay here for 30 days before they are removed.',
      ),
      FolderScope() => EmptyState(
        icon: Icons.folder_open_outlined,
        title: 'This folder is empty',
        message: 'Create something here, or drag notebooks onto the folder in the sidebar.',
        actions: create,
      ),
    };
  }
}

class _NewButton extends ConsumerWidget {
  const _NewButton({this.folderId});
  final String? folderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flows = LibraryFlows(context, ref);
    final shortcuts = ref.watch(platformShortcutsProvider);
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      menuChildren: buildMenuItems(context, [
        MenuEntry(
          'Typed Note',
          icon: Icons.notes,
          shortcut: shortcuts.label('N', alt: true),
          onSelected: () => flows.newNote(folderId: folderId),
        ),
        MenuEntry(
          'Import…',
          icon: Icons.picture_as_pdf_outlined,
          shortcut: shortcuts.label('O'),
          onSelected: () => flows.importFiles(folderId: folderId),
        ),
      ]),
      builder: (context, controller, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.horizontal(left: Radius.circular(Radii.md)),
              ),
            ),
            onPressed: () => flows.newNotebook(folderId: folderId),
            icon: const Icon(Icons.add, size: 17),
            label: const Text('New Notebook'),
          ),
          const SizedBox(width: 1),
          FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(28, 32),
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.horizontal(right: Radius.circular(Radii.md)),
              ),
            ),
            onPressed: () => controller.isOpen ? controller.close() : controller.open(),
            child: const Icon(Icons.expand_more, size: 17, semanticLabel: 'More ways to create'),
          ),
        ],
      ),
    );
  }
}

class _FilterMenu extends ConsumerWidget {
  const _FilterMenu({required this.options});
  final LibraryViewOptions options;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    return MenuAnchor(
      menuChildren: [
        for (final f in KindFilter.values)
          MenuItemButton(
            leadingIcon: Icon(options.filter == f ? Icons.check : null, size: 16),
            onPressed: () => ref.read(libraryViewProvider.notifier).setFilter(f),
            child: Text(f.label),
          ),
      ],
      builder: (context, controller, _) => TextButton.icon(
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
        icon: Icon(Icons.filter_list, size: 16, color: options.filter == KindFilter.any ? c.textSecondary : c.accent),
        label: Text(
          options.filter == KindFilter.any ? 'All types' : options.filter.label,
          style: TextStyle(color: options.filter == KindFilter.any ? c.textSecondary : c.accent),
        ),
      ),
    );
  }
}

class _SortMenu extends ConsumerWidget {
  const _SortMenu({required this.options});
  final LibraryViewOptions options;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    return MenuAnchor(
      menuChildren: [
        for (final s in DocumentSort.values)
          MenuItemButton(
            leadingIcon: Icon(options.sort == s ? Icons.check : null, size: 16),
            onPressed: () => ref.read(libraryViewProvider.notifier).setSort(s),
            child: Text(s.label),
          ),
      ],
      builder: (context, controller, _) => TextButton.icon(
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
        icon: Icon(Icons.swap_vert, size: 16, color: c.textSecondary),
        label: Text(options.sort.label, style: TextStyle(color: c.textSecondary)),
      ),
    );
  }
}

class _LayoutToggle extends ConsumerWidget {
  const _LayoutToggle({required this.layout});
  final LibraryLayout layout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(libraryViewProvider.notifier);
    final c = context.colors;
    Widget button(LibraryLayout value, IconData icon, String tooltip) => IconButton(
      tooltip: tooltip,
      isSelected: layout == value,
      style: IconButton.styleFrom(backgroundColor: layout == value ? c.selected : null),
      icon: Icon(icon, size: 17, color: layout == value ? c.textPrimary : c.textTertiary),
      onPressed: () => notifier.setLayout(value),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(LibraryLayout.grid, Icons.grid_view_rounded, 'Grid'),
        button(LibraryLayout.list, Icons.view_list_rounded, 'List'),
      ],
    );
  }
}
