import '../../updates/update_controller.dart';
import '../../updates/update_dialog.dart';
import '../../help/help_flows.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/models/library_models.dart';
import '../../../shared/widgets/context_menu.dart';
import '../../../shared/widgets/papyr_logo.dart';
import '../../../shared/widgets/window_drag_area.dart';
import '../../search/search_providers.dart';
import '../application/library_providers.dart';
import 'library_flows.dart';

/// Payload of a document being dragged onto a folder.
class DocumentDragData {
  const DocumentDragData(this.id, this.title);
  final String id;
  final String title;
}

class Sidebar extends ConsumerWidget {
  const Sidebar({super.key, required this.location});

  /// Current route path, used to highlight the active item.
  final String location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final window = ref.watch(windowServiceProvider);
    final shortcuts = ref.watch(platformShortcutsProvider);
    final flows = LibraryFlows(context, ref);
    final trashCount = ref.watch(trashCountProvider).value ?? 0;

    return Container(
      color: c.sidebar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WindowDragArea(
            child: SizedBox(
              height: window.topBarHeight,
              child: Padding(
                padding: EdgeInsets.only(left: window.titleBarInsets.left + 4, right: 10),
                child: Row(
                  children: [
                    if (window.titleBarInsets.left == 0) ...[
                      const PapyrLogo(size: 20),
                      const SizedBox(width: 8),
                      Text('Papyr', style: context.text.titleMedium),
                    ],
                    const Spacer(),
                    MenuAnchor(
                      menuChildren: buildMenuItems(context, [
                        MenuEntry(
                          'New Notebook',
                          icon: Icons.edit_note,
                          shortcut: shortcuts.label('N'),
                          onSelected: () => flows.newNotebook(folderId: _currentFolder),
                        ),
                        MenuEntry(
                          'New Typed Note',
                          icon: Icons.notes,
                          shortcut: shortcuts.label('N', alt: true),
                          onSelected: () => flows.newNote(folderId: _currentFolder),
                        ),
                        MenuEntry(
                          'Import…',
                          icon: Icons.picture_as_pdf_outlined,
                          shortcut: shortcuts.label('O'),
                          onSelected: () => flows.importFiles(folderId: _currentFolder),
                        ),
                        const MenuEntry.divider(),
                        MenuEntry(
                          'New Folder',
                          icon: Icons.create_new_folder_outlined,
                          shortcut: shortcuts.label('N', shift: true),
                          onSelected: flows.newFolder,
                        ),
                      ]),
                      builder: (context, controller, _) => IconButton(
                        tooltip: 'New',
                        icon: const Icon(Icons.add, size: 20),
                        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (window.titleBarInsets.left > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Row(
                children: [
                  const PapyrLogo(size: 22),
                  const SizedBox(width: 9),
                  Text('Papyr', style: context.text.titleLarge?.copyWith(letterSpacing: -0.4)),
                ],
              ),
            ),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: _SearchField()),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              children: [
                _NavItem(
                  icon: Icons.layers_outlined,
                  label: 'All Notes',
                  selected: location == '/library/all',
                  onTap: () => context.go('/library/all'),
                  onDropDocument: (d) => flows.moveToFolder(d.id, null),
                ),
                _NavItem(
                  icon: Icons.schedule,
                  label: 'Recents',
                  selected: location == '/library/recents',
                  onTap: () => context.go('/library/recents'),
                ),
                _NavItem(
                  icon: Icons.star_border_rounded,
                  label: 'Favorites',
                  selected: location == '/library/favorites',
                  onTap: () => context.go('/library/favorites'),
                ),
                _NavItem(
                  icon: Icons.menu_book_outlined,
                  label: 'Notebooks',
                  selected: location == '/library/notebooks',
                  onTap: () => context.go('/library/notebooks'),
                ),
                const SizedBox(height: 18),
                _SectionHeader(
                  label: 'FOLDERS',
                  action: IconButton(
                    tooltip: 'New Folder',
                    iconSize: 16,
                    style: IconButton.styleFrom(minimumSize: const Size(24, 24), padding: EdgeInsets.zero),
                    icon: const Icon(Icons.add),
                    onPressed: () async {
                      final id = await flows.newFolder();
                      if (id != null && context.mounted) context.go('/folder/$id');
                    },
                  ),
                ),
                _FolderTree(location: location),
              ],
            ),
          ),
          Divider(color: c.border),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                const UpdateNotice(),
                _NavItem(
                  icon: Icons.delete_outline,
                  label: 'Trash',
                  count: trashCount == 0 ? null : trashCount,
                  selected: location == '/library/trash',
                  onTap: () => context.go('/library/trash'),
                ),
                _NavItem(
                  icon: Icons.help_outline,
                  label: 'Help',
                  selected: false,
                  onTap: () => HelpFlows.help(context),
                ),
                _NavItem(
                  icon: Icons.settings_outlined,
                  label: 'Settings',
                  selected: location == '/settings',
                  onTap: () => context.go('/settings'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String? get _currentFolder => location.startsWith('/folder/') ? location.substring('/folder/'.length) : null;
}

class _SearchField extends ConsumerStatefulWidget {
  const _SearchField();

  @override
  ConsumerState<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends ConsumerState<_SearchField> {
  late final _controller = TextEditingController(text: ref.read(searchQueryProvider));

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final shortcuts = ref.watch(platformShortcutsProvider);
    ref.listen(searchQueryProvider, (_, next) {
      if (_controller.text != next) _controller.text = next;
    });
    return SizedBox(
      height: 32,
      child: TextField(
        controller: _controller,
        focusNode: ref.watch(searchFocusProvider),
        style: context.text.bodyMedium,
        decoration: InputDecoration(
          hintText: 'Search',
          fillColor: c.hover,
          contentPadding: const EdgeInsets.symmetric(vertical: 6),
          prefixIcon: Icon(Icons.search, size: 16, color: c.textTertiary),
          prefixIconConstraints: const BoxConstraints(minWidth: 32),
          suffixIcon: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(shortcuts.label('F'), style: context.text.bodySmall?.copyWith(color: c.textTertiary)),
          ),
          suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.md), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.md), borderSide: BorderSide.none),
        ),
        onChanged: (value) {
          ref.read(searchQueryProvider.notifier).set(value);
          final router = GoRouter.of(context);
          final onSearch = router.routerDelegate.currentConfiguration.uri.path == '/search';
          if (value.trim().isNotEmpty && !onSearch) context.go('/search');
        },
        onSubmitted: (_) => context.go('/search'),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, this.action});
  final String label;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 2, 4),
      child: Row(
        children: [
          Text(label, style: context.text.labelSmall),
          const Spacer(),
          ?action,
        ],
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.indent = 0,
    this.leading,
    this.onDropDocument,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;
  final double indent;
  final Widget? leading;
  final void Function(DocumentDragData)? onDropDocument;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget item(bool dropping) {
      final bg = dropping
          ? c.accentSoft
          : widget.selected
          ? c.selected
          : _hover
          ? c.hover
          : Colors.transparent;
      return Semantics(
        button: true,
        selected: widget.selected,
        label: widget.label,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: Motion.fast,
              height: 30,
              margin: const EdgeInsets.symmetric(vertical: 1),
              padding: EdgeInsets.only(left: 8 + widget.indent, right: 8),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(Radii.sm),
                border: dropping ? Border.all(color: c.accent) : null,
              ),
              child: Row(
                children: [
                  ?widget.leading,
                  Icon(widget.icon, size: 17, color: widget.selected ? c.accent : c.textSecondary),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyMedium?.copyWith(
                        fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w400,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  if (widget.count != null)
                    Text('${widget.count}', style: context.text.bodySmall?.copyWith(color: c.textTertiary)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final onDrop = widget.onDropDocument;
    if (onDrop == null) return item(false);
    return DragTarget<DocumentDragData>(
      onAcceptWithDetails: (d) => onDrop(d.data),
      builder: (context, candidates, _) => item(candidates.isNotEmpty),
    );
  }
}

class _FolderTree extends ConsumerWidget {
  const _FolderTree({required this.location});
  final String location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
    final counts = ref.watch(folderCountsProvider).value ?? const <String?, int>{};
    final expanded = ref.watch(expandedFoldersProvider);
    final flows = LibraryFlows(context, ref);
    final c = context.colors;

    if (folders.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
        child: Text(
          'Group notebooks into folders. Drag a notebook onto a folder to move it.',
          style: context.text.bodySmall?.copyWith(color: c.textTertiary, height: 1.45),
        ),
      );
    }

    final byParent = <String?, List<Folder>>{};
    for (final f in folders) {
      byParent.putIfAbsent(f.parentId, () => []).add(f);
    }
    final rows = <Widget>[];
    void walk(String? parent, int depth) {
      for (final f in byParent[parent] ?? const <Folder>[]) {
        final hasChildren = byParent.containsKey(f.id);
        final isOpen = expanded.contains(f.id);
        rows.add(
          ContextMenuRegion(
            entries: () => [
              MenuEntry(
                'New Notebook Here',
                icon: Icons.edit_note,
                onSelected: () => flows.newNotebook(folderId: f.id),
              ),
              MenuEntry(
                'New Subfolder',
                icon: Icons.create_new_folder_outlined,
                onSelected: () async {
                  final id = await flows.newFolder(parentId: f.id);
                  if (id != null) ref.read(expandedFoldersProvider.notifier).expand(f.id);
                },
              ),
              const MenuEntry.divider(),
              MenuEntry('Rename…', icon: Icons.drive_file_rename_outline, onSelected: () => flows.renameFolder(f)),
              MenuEntry('Move to…', icon: Icons.drive_file_move_outline, onSelected: () => flows.moveFolder(f)),
              const MenuEntry.divider(),
              MenuEntry(
                'Delete Folder…',
                icon: Icons.delete_outline,
                destructive: true,
                onSelected: () async {
                  final deleted = await flows.deleteFolder(f);
                  if (deleted && context.mounted && location == '/folder/${f.id}') context.go('/library/all');
                },
              ),
            ],
            child: _NavItem(
              icon: isOpen && hasChildren ? Icons.folder_open_outlined : Icons.folder_outlined,
              label: f.name,
              count: counts[f.id],
              indent: depth * 14.0,
              selected: location == '/folder/${f.id}',
              onTap: () => context.go('/folder/${f.id}'),
              onDropDocument: (d) => flows.moveToFolder(d.id, f.id),
              leading: SizedBox(
                width: 16,
                child: hasChildren
                    ? GestureDetector(
                        onTap: () => ref.read(expandedFoldersProvider.notifier).toggle(f.id),
                        child: AnimatedRotation(
                          turns: isOpen ? 0.25 : 0,
                          duration: Motion.fast,
                          child: Icon(Icons.chevron_right, size: 15, color: c.textTertiary),
                        ),
                      )
                    : null,
              ),
            ),
          ),
        );
        if (hasChildren && isOpen) walk(f.id, depth + 1);
      }
    }

    walk(null, 0);
    return Column(children: rows);
  }
}

/// Appears above Trash when a newer version of the app has been found.
/// Showing the sidebar is also what starts the quiet daily check.
class UpdateNotice extends ConsumerStatefulWidget {
  const UpdateNotice({super.key});

  @override
  ConsumerState<UpdateNotice> createState() => _UpdateNoticeState();
}

class _UpdateNoticeState extends ConsumerState<UpdateNotice> {
  @override
  void initState() {
    super.initState();
    if (ref.read(preferencesProvider).checkForUpdates) ref.read(updateControllerProvider).checkIfDue();
  }

  @override
  Widget build(BuildContext context) {
    final updates = ref.watch(updateControllerProvider);
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final info = updates.available;
        if (updates.status != UpdateStatus.available || info == null) return const SizedBox.shrink();
        return _NavItem(
          icon: Icons.arrow_circle_down_outlined,
          label: 'Update to ${info.version}',
          selected: false,
          onTap: () => showUpdateDialog(context, ref, info),
        );
      },
    );
  }
}
