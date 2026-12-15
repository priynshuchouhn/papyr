import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme/tokens.dart';
import '../../core/models/document_kind.dart';
import '../../core/models/library_models.dart';
import 'open_tabs.dart';

/// Opening, switching and closing document tabs.
abstract final class TabNavigation {
  /// Opens a document from the library, in its tab.
  static void open(BuildContext context, String id, DocumentKind kind) {
    final tabs = ProviderScope.containerOf(context, listen: false).read(openTabsProvider)..open(id, kind);
    context.push(tabs.tab(id)!.route);
  }

  /// From an open document, shows [tab] in its place.
  static void switchTo(BuildContext context, DocumentTab tab) {
    final tabs = ProviderScope.containerOf(context, listen: false).read(openTabsProvider);
    if (tabs.activeId == tab.id) return;
    tabs.open(tab.id, tab.kind);
    GoRouter.of(context).pushReplacement(tab.route);
  }

  /// Closes the tab of the document being shown: the next tab takes its
  /// place, or the library when it was the last.
  static void closeCurrent(BuildContext context, String id) {
    final tabs = ProviderScope.containerOf(context, listen: false).read(openTabsProvider);
    final next = tabs.close(id);
    if (next == null) {
      context.pop();
    } else {
      tabs.open(next.id, next.kind);
      GoRouter.of(context).pushReplacement(next.route);
    }
  }

  /// The next (1) or previous (−1) tab, wrapping around.
  static void cycle(BuildContext context, int offset) {
    final tabs = ProviderScope.containerOf(context, listen: false).read(openTabsProvider);
    final next = tabs.neighbour(offset);
    if (next != null) switchTo(context, next);
  }
}

final _tabTitleProvider = StreamProvider.autoDispose.family<LibraryDocument?, String>(
  (ref, id) => ref.watch(libraryRepositoryProvider).watchDocument(id),
);

/// The open documents as tabs, under the editor's top bar. Hidden with
/// only one document open.
class DocumentTabsBar extends ConsumerWidget {
  const DocumentTabsBar({super.key, required this.currentId, this.onLeave});

  /// The document being shown.
  final String currentId;

  /// Called before another tab is shown or this one is closed (to save).
  final Future<void> Function()? onLeave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabs = ref.watch(openTabsProvider);
    return ListenableBuilder(
      listenable: tabs,
      builder: (context, _) {
        final list = tabs.tabs;
        if (list.length < 2) return const SizedBox.shrink();
        final c = context.colors;
        return Container(
          height: 34,
          decoration: BoxDecoration(
            color: c.sidebar,
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          padding: const EdgeInsets.only(left: 6, right: 6, top: 4),
          child: Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final width = (box.maxWidth / list.length).clamp(90.0, 220.0);
                    return ReorderableListView.builder(
                      scrollDirection: Axis.horizontal,
                      buildDefaultDragHandles: false,
                      itemCount: list.length,
                      onReorderItem: tabs.reorder,
                      proxyDecorator: (child, _, _) => Material(color: Colors.transparent, child: child),
                      itemBuilder: (context, i) => ReorderableDragStartListener(
                        key: ValueKey(list[i].id),
                        index: i,
                        child: SizedBox(
                          width: width,
                          child: _Tab(
                            tab: list[i],
                            active: list[i].id == currentId,
                            onSelect: () async {
                              await onLeave?.call();
                              if (context.mounted) TabNavigation.switchTo(context, list[i]);
                            },
                            onClose: () async {
                              if (list[i].id == currentId) {
                                await onLeave?.call();
                                if (context.mounted) TabNavigation.closeCurrent(context, currentId);
                              } else {
                                tabs.close(list[i].id);
                                // Closing a background tab leaves this one in front.
                                tabs.open(currentId, list.firstWhere((t) => t.id == currentId).kind);
                              }
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Tab extends ConsumerStatefulWidget {
  const _Tab({required this.tab, required this.active, required this.onSelect, required this.onClose});
  final DocumentTab tab;
  final bool active;
  final VoidCallback onSelect;
  final VoidCallback onClose;

  @override
  ConsumerState<_Tab> createState() => _TabState();
}

class _TabState extends ConsumerState<_Tab> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final doc = ref.watch(_tabTitleProvider(widget.tab.id)).value;
    final title = doc?.title ?? '…';
    final icon = switch (widget.tab.kind) {
      DocumentKind.note => Icons.notes,
      DocumentKind.pdf => Icons.picture_as_pdf_outlined,
      DocumentKind.notebook => Icons.menu_book_outlined,
    };
    final active = widget.active;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Tooltip(
        message: title,
        waitDuration: const Duration(milliseconds: 600),
        child: GestureDetector(
          onTap: widget.onSelect,
          // Middle-click closes, as in browsers.
          onTertiaryTapUp: (_) => widget.onClose(),
          child: Container(
            margin: const EdgeInsets.only(right: 2),
            padding: const EdgeInsets.only(left: 10, right: 4),
            decoration: BoxDecoration(
              color: active ? c.workspace : (_hover ? c.hover : Colors.transparent),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(7)),
              border: active ? Border(top: BorderSide(color: c.accent, width: 2)) : null,
            ),
            child: Row(
              children: [
                Icon(icon, size: 14, color: active ? c.accent : c.textTertiary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelMedium?.copyWith(
                      color: active ? c.textPrimary : c.textSecondary,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                Opacity(
                  opacity: active || _hover ? 1 : 0,
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      iconSize: 13,
                      tooltip: 'Close Tab',
                      onPressed: widget.onClose,
                      icon: Icon(Icons.close, color: c.textSecondary),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
