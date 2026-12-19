import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/models/document_kind.dart';
import '../../../core/models/library_models.dart';
import '../../../core/utils/formatting.dart';
import '../../../shared/widgets/context_menu.dart';
import '../../drawing/render/paper_painter.dart';
import '../../export/export_flows.dart';
import 'library_flows.dart';
import 'sidebar.dart';

List<MenuEntry> documentMenu(BuildContext context, WidgetRef ref, LibraryDocument doc) {
  final flows = LibraryFlows(context, ref);
  if (doc.isTrashed) {
    return [
      MenuEntry('Restore', icon: Icons.restore, onSelected: () => flows.restore([doc])),
      const MenuEntry.divider(),
      MenuEntry(
        'Delete Permanently…',
        icon: Icons.delete_forever_outlined,
        destructive: true,
        onSelected: () => flows.deleteForever([doc]),
      ),
    ];
  }
  final export = ExportFlows(context, ref);
  return [
    MenuEntry('Open', icon: Icons.open_in_new, onSelected: () => flows.open(doc)),
    const MenuEntry.divider(),
    MenuEntry('Rename…', icon: Icons.drive_file_rename_outline, onSelected: () => flows.rename(doc)),
    MenuEntry(
      doc.isFavorite ? 'Remove from Favorites' : 'Add to Favorites',
      icon: doc.isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
      onSelected: () => flows.toggleFavorite(doc),
    ),
    MenuEntry('Move to…', icon: Icons.drive_file_move_outline, onSelected: () => flows.moveTo([doc])),
    MenuEntry('Version History…', icon: Icons.history, onSelected: () => flows.versionHistory(doc)),
    const MenuEntry.divider(),
    MenuEntry('Export as PDF…', icon: Icons.picture_as_pdf_outlined, onSelected: () => export.exportPdf(doc.id)),
    if (doc.kind == DocumentKind.note)
      MenuEntry('Export as Markdown…', icon: Icons.notes, onSelected: () => export.exportMarkdown(doc.id)),
    MenuEntry('Export as JSON…', icon: Icons.data_object, onSelected: () => export.exportJson(doc.id)),
    const MenuEntry.divider(),
    MenuEntry('Move to Trash', icon: Icons.delete_outline, destructive: true, onSelected: () => flows.trash([doc])),
  ];
}

/// Grid card for a document.
class DocumentCard extends ConsumerStatefulWidget {
  const DocumentCard({super.key, required this.doc});
  final LibraryDocument doc;

  @override
  ConsumerState<DocumentCard> createState() => _DocumentCardState();
}

class _DocumentCardState extends ConsumerState<DocumentCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final doc = widget.doc;
    final card = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: doc.isTrashed ? null : () => LibraryFlows(context, ref).open(doc),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.curve,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(Radii.sm),
                  border: Border.all(color: _hover ? c.borderStrong : c.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: _hover ? 0.10 : 0.04),
                      blurRadius: _hover ? 14 : 4,
                      offset: Offset(0, _hover ? 5 : 1),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DocumentPreview(doc: doc),
                    if (doc.isFavorite || _hover) Positioned(top: 6, right: 6, child: _FavoriteBadge(doc: doc)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
            const SizedBox(height: 2),
            Row(
              children: [
                _KindIcon(kind: doc.kind),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    formatRelativeDate(doc.trashedAt ?? doc.updatedAt),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodySmall?.copyWith(color: c.textTertiary),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return Semantics(
      label: '${doc.kind.label} ${doc.title}',
      button: true,
      child: ContextMenuRegion(
        entries: () => documentMenu(context, ref, doc),
        child: doc.isTrashed ? card : _draggable(doc, card),
      ),
    );
  }
}

Widget _draggable(LibraryDocument doc, Widget child) => Draggable<DocumentDragData>(
  data: DocumentDragData(doc.id, doc.title),
  dragAnchorStrategy: pointerDragAnchorStrategy,
  feedback: Builder(
    builder: (context) {
      final c = context.colors;
      return Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: c.surfaceRaised,
            borderRadius: BorderRadius.circular(Radii.md),
            border: Border.all(color: c.accent),
            boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, 4))],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _KindIcon(kind: doc.kind),
              const SizedBox(width: 6),
              Text(doc.title, style: context.text.labelLarge),
            ],
          ),
        ),
      );
    },
  ),
  childWhenDragging: Opacity(opacity: 0.45, child: child),
  child: child,
);

/// List row for a document.
class DocumentRow extends ConsumerStatefulWidget {
  const DocumentRow({super.key, required this.doc, this.folderName});
  final LibraryDocument doc;
  final String? folderName;

  @override
  ConsumerState<DocumentRow> createState() => _DocumentRowState();
}

class _DocumentRowState extends ConsumerState<DocumentRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final doc = widget.doc;
    final row = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: doc.isTrashed ? null : () => LibraryFlows(context, ref).open(doc),
        child: AnimatedContainer(
          duration: Motion.fast,
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hover ? c.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: c.border),
                  color: c.surface,
                ),
                clipBehavior: Clip.antiAlias,
                child: DocumentPreview(doc: doc, compact: true),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 5,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      [
                        doc.kind.label,
                        if (doc.kind != DocumentKind.note) '${doc.pageCount} ${doc.pageCount == 1 ? 'page' : 'pages'}',
                        ?widget.folderName,
                      ].join(' · '),
                      style: context.text.bodySmall?.copyWith(color: c.textTertiary),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  formatRelativeDate(doc.trashedAt ?? doc.updatedAt),
                  style: context.text.bodySmall,
                  textAlign: TextAlign.right,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 28,
                child: doc.isTrashed ? null : _FavoriteBadge(doc: doc, subtle: !_hover),
              ),
              MoreMenuButton(entries: () => documentMenu(context, ref, doc)),
            ],
          ),
        ),
      ),
    );
    return ContextMenuRegion(
      entries: () => documentMenu(context, ref, doc),
      child: doc.isTrashed ? row : _draggable(doc, row),
    );
  }
}

class _KindIcon extends StatelessWidget {
  const _KindIcon({required this.kind});
  final DocumentKind kind;

  @override
  Widget build(BuildContext context) => Icon(
    switch (kind) {
      DocumentKind.notebook => Icons.gesture,
      DocumentKind.pdf => Icons.picture_as_pdf_outlined,
      DocumentKind.note => Icons.notes,
    },
    size: 13,
    color: context.colors.textTertiary,
  );
}

class _FavoriteBadge extends ConsumerWidget {
  const _FavoriteBadge({required this.doc, this.subtle = false});
  final LibraryDocument doc;
  final bool subtle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    if (subtle && !doc.isFavorite) return const SizedBox.shrink();
    return Tooltip(
      message: doc.isFavorite ? 'Remove from Favorites' : 'Add to Favorites',
      child: GestureDetector(
        onTap: () => LibraryFlows(context, ref).toggleFavorite(doc),
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(color: c.surface.withValues(alpha: 0.9), shape: BoxShape.circle),
          child: Icon(
            doc.isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
            size: 16,
            color: doc.isFavorite ? c.favorite : c.textTertiary,
          ),
        ),
      ),
    );
  }
}

/// Preview of a document: its first page for a notebook or PDF, the
/// opening lines for a typed note.
class DocumentPreview extends ConsumerStatefulWidget {
  const DocumentPreview({super.key, required this.doc, this.compact = false});
  final LibraryDocument doc;
  final bool compact;

  @override
  ConsumerState<DocumentPreview> createState() => _DocumentPreviewState();
}

class _DocumentPreviewState extends ConsumerState<DocumentPreview> {
  /// Bumped when a missing preview has been made, to load the new file.
  int _made = 0;

  @override
  void initState() {
    super.initState();
    _ensure();
  }

  @override
  void didUpdateWidget(DocumentPreview old) {
    super.didUpdateWidget(old);
    if (old.doc.id != widget.doc.id) _ensure();
  }

  Future<void> _ensure() async {
    final doc = widget.doc;
    if (doc.kind == DocumentKind.note) return;
    if (await ref.read(documentStoreProvider).thumbnailFile(doc.id).exists()) return;
    if (!mounted) return;
    final made = await ref.read(previewServiceProvider).ensure(doc.id);
    if (made && mounted && widget.doc.id == doc.id) setState(() => _made++);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final doc = widget.doc;
    final compact = widget.compact;
    if (doc.kind == DocumentKind.note) {
      return Container(
        color: c.surface,
        padding: EdgeInsets.all(compact ? 3 : 14),
        alignment: Alignment.topLeft,
        child: Text(
          doc.excerpt.isEmpty ? (compact ? '' : 'Empty note') : doc.excerpt,
          overflow: TextOverflow.fade,
          style: context.text.bodySmall?.copyWith(
            fontSize: compact ? 3.5 : 10.5,
            height: 1.45,
            color: doc.excerpt.isEmpty ? c.textTertiary : c.textSecondary,
          ),
        ),
      );
    }
    final file = ref.watch(documentStoreProvider).thumbnailFile(doc.id);
    return Image.file(
      file,
      key: ValueKey('${doc.id}-${doc.updatedAt.millisecondsSinceEpoch}-$_made'),
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      // Shown only for the moment it takes to draw a missing preview.
      errorBuilder: (context, _, _) => const ColoredBox(color: PaperColors.paper),
    );
  }
}
