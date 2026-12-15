import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/models/page_spec.dart';
import '../../../shared/widgets/context_menu.dart';
import '../../drawing/render/ink_painter.dart';
import '../../drawing/render/ink_tile_cache.dart';
import '../../drawing/render/paper_painter.dart';
import '../application/notebook_session.dart';
import '../application/viewport_controller.dart';
import 'page_items_layer.dart';
import 'pdf_page_layer.dart';

/// Vertical list of page previews: navigation, reordering and page actions.
class PageStrip extends StatelessWidget {
  const PageStrip({
    super.key,
    required this.session,
    required this.viewport,
    required this.onDeletePage,
    required this.onBookmark,
    this.onMovePages,
  });

  /// Moves or copies pages to another document, starting from a page.
  final void Function(int index)? onMovePages;

  final NotebookSession session;
  final ViewportController viewport;
  final void Function(int index) onDeletePage;

  /// Asks for a bookmark name for the page at an index.
  final void Function(int index) onBookmark;

  static const _thumbWidth = 100.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pages = session.pages;
    return SizedBox(
      child: ListenableBuilder(
        listenable: viewport,
        builder: (context, _) => ReorderableListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 16),
          buildDefaultDragHandles: false,
          itemCount: pages.length,
          onReorderItem: session.movePage,
          proxyDecorator: (child, _, _) => Material(color: Colors.transparent, child: child),
          itemBuilder: (context, i) {
            final spec = pages[i];
            final selected = viewport.currentPage == i;
            return ReorderableDragStartListener(
              key: ValueKey(spec.id),
              index: i,
              child: ContextMenuRegion(
                entries: () => [
                  MenuEntry(
                    'Insert Page After',
                    icon: Icons.add,
                    onSelected: () => session.insertPage(afterIndex: i),
                  ),
                  MenuEntry('Duplicate Page', icon: Icons.copy_outlined, onSelected: () => session.duplicatePage(i)),
                  if (onMovePages != null)
                    MenuEntry(
                      'Move or Copy to Another Notebook…',
                      icon: Icons.drive_file_move_outline,
                      onSelected: () => onMovePages!(i),
                    ),
                  const MenuEntry.divider(),
                  if (spec.bookmark == null)
                    MenuEntry('Add Bookmark…', icon: Icons.bookmark_add_outlined, onSelected: () => onBookmark(i))
                  else ...[
                    MenuEntry('Rename Bookmark…', icon: Icons.edit_outlined, onSelected: () => onBookmark(i)),
                    MenuEntry(
                      'Remove Bookmark',
                      icon: Icons.bookmark_remove_outlined,
                      onSelected: () => session.setBookmark(i, null),
                    ),
                  ],
                  const MenuEntry.divider(),
                  if (i > 0)
                    MenuEntry('Move Up', icon: Icons.arrow_upward, onSelected: () => session.movePage(i, i - 1)),
                  if (i < pages.length - 1)
                    MenuEntry('Move Down', icon: Icons.arrow_downward, onSelected: () => session.movePage(i, i + 1)),
                  const MenuEntry.divider(),
                  MenuEntry(
                    'Delete Page…',
                    icon: Icons.delete_outline,
                    destructive: true,
                    onSelected: pages.length > 1 ? () => onDeletePage(i) : null,
                  ),
                ],
                child: GestureDetector(
                  onTap: () => viewport.goToPage(i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Column(
                      children: [
                        AnimatedContainer(
                          duration: Motion.fast,
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(Radii.sm),
                            border: Border.all(color: selected ? c.accent : Colors.transparent, width: 2),
                          ),
                          child: Stack(
                            children: [
                              _Thumb(session: session, spec: spec, width: _thumbWidth),
                              if (spec.bookmark != null)
                                Positioned(
                                  top: -2,
                                  right: 6,
                                  child: Tooltip(
                                    message: spec.bookmark!,
                                    child: Icon(Icons.bookmark, size: 18, color: c.accent),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${i + 1}',
                          style: context.text.labelMedium?.copyWith(color: selected ? c.accent : c.textTertiary),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Thumb extends StatefulWidget {
  const _Thumb({required this.session, required this.spec, required this.width});
  final NotebookSession session;
  final PageSpec spec;
  final double width;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  final _picture = InkPictureCache();
  final _tilesChanged = ValueNotifier(0);
  late final _tiles = InkTileCache(onInvalidated: () => _tilesChanged.value++);

  @override
  void dispose() {
    _picture.dispose();
    _tiles.dispose();
    _tilesChanged.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    final zoom = widget.width / spec.width;
    final size = Size(widget.width, spec.height * zoom);
    final ink = widget.session.ensureInk(spec.id);
    final pdf = widget.session.pdf;
    return Container(
      width: size.width,
      height: size.height,
      decoration: const BoxDecoration(
        color: PaperColors.paper,
        boxShadow: [BoxShadow(color: Color(0x22000000), blurRadius: 3, offset: Offset(0, 1))],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (spec.isPdf && pdf != null)
            PdfPageLayer(renderer: pdf, pageIndex: spec.background.pdfPageIndex ?? 0, displayWidth: size.width)
          else
            CustomPaint(
              painter: PaperPainter(background: spec.background, zoom: zoom, preview: true),
            ),
          if (ink != null)
            RepaintBoundary(
              child: PageItemsLayer(ink: ink, zoom: zoom, assetFile: widget.session.assetFile),
            ),
          if (ink != null)
            RepaintBoundary(
              child: CustomPaint(
                // At thumbnail size a whole page is a single tile.
                painter: InkPainter(
                  ink: ink,
                  picture: _picture,
                  tiles: _tiles..attach(ink),
                  zoom: zoom,
                  devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
                  visibleArea: () => Rect.fromLTWH(0, 0, spec.width, spec.height),
                  repaint: Listenable.merge([ink, _tilesChanged]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
