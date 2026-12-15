import 'dart:io';

import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/widgets/context_menu.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../../shared/widgets/tool_button.dart';
import '../application/notebook_session.dart';
import '../application/viewport_controller.dart';
import 'page_strip.dart';

enum NavigatorView { pages, bookmarks, contents }

/// The sidebar beside the pages: page previews, bookmarks, and the imported
/// PDF's table of contents (when it has one).
class PageNavigator extends StatefulWidget {
  const PageNavigator({
    super.key,
    required this.session,
    required this.viewport,
    required this.onDeletePage,
    this.onMovePages,
  });

  /// Moves or copies pages to another document, starting from a page.
  final void Function(int index)? onMovePages;

  final NotebookSession session;
  final ViewportController viewport;
  final void Function(int index) onDeletePage;

  static const width = 168.0;

  @override
  State<PageNavigator> createState() => _PageNavigatorState();
}

class _PageNavigatorState extends State<PageNavigator> {
  var _view = NavigatorView.pages;
  List<OutlineEntry> _outline = const [];

  NotebookSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _loadOutline();
  }

  Future<void> _loadOutline() async {
    if (_session.pdf == null) return;
    final outline = await _session.outline();
    if (mounted) setState(() => _outline = outline);
  }

  void _goTo(String pageId) {
    final i = _session.indexOfPage(pageId);
    if (i >= 0) widget.viewport.goToPage(i);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final hasContents = _outline.isNotEmpty;
    final view = _view == NavigatorView.contents && !hasContents ? NavigatorView.pages : _view;
    return Container(
      width: PageNavigator.width,
      decoration: BoxDecoration(
        color: c.sidebar,
        border: Border(right: BorderSide(color: c.border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ToolButton(
                  icon: Icons.view_agenda_outlined,
                  tooltip: 'Pages',
                  selected: view == NavigatorView.pages,
                  onPressed: () => setState(() => _view = NavigatorView.pages),
                ),
                const SizedBox(width: 4),
                ToolButton(
                  icon: Icons.bookmarks_outlined,
                  tooltip: 'Bookmarks',
                  selected: view == NavigatorView.bookmarks,
                  onPressed: () => setState(() => _view = NavigatorView.bookmarks),
                ),
                if (hasContents) ...[
                  const SizedBox(width: 4),
                  ToolButton(
                    icon: Icons.toc,
                    tooltip: 'Contents',
                    selected: view == NavigatorView.contents,
                    onPressed: () => setState(() => _view = NavigatorView.contents),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: switch (view) {
              NavigatorView.pages => PageStrip(
                session: _session,
                viewport: widget.viewport,
                onDeletePage: widget.onDeletePage,
                onMovePages: widget.onMovePages,
                onBookmark: (i) => bookmarkPage(context, _session, i),
              ),
              NavigatorView.bookmarks => ListenableBuilder(
                listenable: Listenable.merge([_session, widget.viewport]),
                builder: (context, _) => _BookmarkList(session: _session, viewport: widget.viewport),
              ),
              NavigatorView.contents => ListenableBuilder(
                listenable: widget.viewport,
                builder: (context, _) => ListView(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  children: [for (final e in _outline) ..._outlineRows(context, e, 0)],
                ),
              ),
            },
          ),
        ],
      ),
    );
  }

  Iterable<Widget> _outlineRows(BuildContext context, OutlineEntry e, int depth) sync* {
    final index = e.pageId == null ? -1 : _session.indexOfPage(e.pageId!);
    yield _NavRow(
      title: e.title,
      trailing: index >= 0 ? '${index + 1}' : null,
      indent: depth * 12.0,
      selected: index >= 0 && widget.viewport.currentPage == index,
      onTap: index >= 0 ? () => _goTo(e.pageId!) : null,
      tooltip: index >= 0 ? null : 'This page was deleted',
    );
    for (final child in e.children) {
      yield* _outlineRows(context, child, depth + 1);
    }
  }
}

/// Asks for a bookmark name for page [index] (pre-filled when renaming).
Future<void> bookmarkPage(BuildContext context, NotebookSession session, int index) async {
  final current = session.pages[index].bookmark;
  final name = await showTextInputDialog(
    context,
    title: current == null ? 'Bookmark Page ${index + 1}' : 'Rename Bookmark',
    initial: current ?? 'Page ${index + 1}',
    hint: 'Bookmark name',
    confirmLabel: current == null ? 'Add' : 'Rename',
  );
  if (name != null && index < session.pages.length) session.setBookmark(index, name);
}

class _BookmarkList extends StatelessWidget {
  const _BookmarkList({required this.session, required this.viewport});
  final NotebookSession session;
  final ViewportController viewport;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final marks = session.bookmarks;
    if (marks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          Platform.isIOS
              ? 'No bookmarks yet.\n\nPress and hold a page in the page list and choose Add Bookmark.'
              : 'No bookmarks yet.\n\nRight-click a page, or choose Page › Bookmark Page (⇧⌘B).',
          textAlign: TextAlign.center,
          style: context.text.bodySmall?.copyWith(color: c.textTertiary),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 10),
      children: [
        for (final m in marks)
          ContextMenuRegion(
            entries: () => [
              MenuEntry(
                'Rename Bookmark…',
                icon: Icons.edit_outlined,
                onSelected: () => bookmarkPage(context, session, m.index),
              ),
              MenuEntry(
                'Remove Bookmark',
                icon: Icons.bookmark_remove_outlined,
                onSelected: () => session.setBookmark(m.index, null),
              ),
            ],
            child: _NavRow(
              title: m.page.bookmark!,
              trailing: '${m.index + 1}',
              icon: Icons.bookmark,
              selected: viewport.currentPage == m.index,
              onTap: () => viewport.goToPage(m.index),
            ),
          ),
      ],
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.title,
    required this.onTap,
    this.trailing,
    this.indent = 0,
    this.selected = false,
    this.icon,
    this.tooltip,
  });

  final String title;
  final String? trailing;
  final double indent;
  final bool selected;
  final IconData? icon;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = onTap == null ? c.textTertiary : (selected ? c.accent : c.textPrimary);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Material(
        color: selected ? c.accent.withValues(alpha: 0.1) : Colors.transparent,
        borderRadius: BorderRadius.circular(Radii.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.sm),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(8 + indent, 7, 8, 7),
            child: Row(
              children: [
                if (icon != null) ...[Icon(icon, size: 14, color: c.accent), const SizedBox(width: 6)],
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodySmall?.copyWith(color: color),
                  ),
                ),
                if (trailing != null) Text(trailing!, style: context.text.labelSmall?.copyWith(color: c.textTertiary)),
              ],
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? row : Tooltip(message: tooltip!, child: row);
  }
}
