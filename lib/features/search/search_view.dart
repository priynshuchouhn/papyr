import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme/tokens.dart';
import '../../core/models/document_kind.dart';
import '../../core/utils/formatting.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/window_drag_area.dart';
import '../library/presentation/library_flows.dart';
import 'search_providers.dart';
import 'search_repository.dart';

class SearchView extends ConsumerWidget {
  const SearchView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final query = ref.watch(searchQueryProvider);
    final results = ref.watch(searchResultsProvider);
    final window = ref.watch(windowServiceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WindowDragArea(child: SizedBox(height: window.topBarHeight - 16)),
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 24, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Search', style: context.text.headlineSmall),
              const SizedBox(height: 2),
              Text(
                query.trim().isEmpty
                    ? 'Titles, folders, typed notes and PDF text'
                    : '${results.value?.length ?? 0} results for “${query.trim()}”',
                style: context.text.bodySmall?.copyWith(color: c.textTertiary),
              ),
            ],
          ),
        ),
        Divider(color: c.border, indent: 32, endIndent: 24),
        Expanded(
          child: query.trim().isEmpty
              ? const EmptyState(
                  icon: Icons.search,
                  title: 'Search your library',
                  message: 'Type in the search field to find notebooks, folders, notes and PDF text.',
                )
              : results.when(
                  loading: () => const SizedBox.shrink(),
                  error: (e, _) => EmptyState(icon: Icons.error_outline, title: 'Search failed', message: '$e'),
                  data: (hits) => hits.isEmpty
                      ? const EmptyState(
                          icon: Icons.search_off,
                          title: 'No results',
                          message: 'Try a different word or a shorter search.',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(22, 12, 18, 32),
                          itemCount: hits.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 2),
                          itemBuilder: (context, i) => _ResultRow(hit: hits[i]),
                        ),
                ),
        ),
      ],
    );
  }
}

class _ResultRow extends StatefulWidget {
  const _ResultRow({required this.hit});
  final SearchHit hit;

  @override
  State<_ResultRow> createState() => _ResultRowState();
}

class _ResultRowState extends State<_ResultRow> {
  bool _hover = false;

  void _open() {
    final hit = widget.hit;
    if (hit.type == SearchEntityType.folder) {
      context.go('/folder/${hit.entityId}');
    } else {
      LibraryFlows.openDocument(context, hit.entityId, hit.kind ?? DocumentKind.notebook);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final hit = widget.hit;
    final icon = hit.type == SearchEntityType.folder
        ? Icons.folder_outlined
        : switch (hit.kind) {
            DocumentKind.pdf => Icons.picture_as_pdf_outlined,
            DocumentKind.note => Icons.notes,
            _ => Icons.gesture,
          };
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: _open,
        child: AnimatedContainer(
          duration: Motion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _hover ? c.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon, size: 18, color: c.textSecondary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(hit.title, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (hit.snippet.trim().isNotEmpty) ...[const SizedBox(height: 3), _Snippet(text: hit.snippet)],
                  ],
                ),
              ),
              if (hit.updatedAt != null)
                Text(
                  formatRelativeDate(hit.updatedAt!),
                  style: context.text.bodySmall?.copyWith(color: c.textTertiary),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders an FTS snippet, highlighting the `[`…`]` marked matches.
class _Snippet extends StatelessWidget {
  const _Snippet({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final base = context.text.bodySmall?.copyWith(color: c.textSecondary, height: 1.45);
    final spans = <TextSpan>[];
    final re = RegExp(r'\[([^\]]*)\]');
    var pos = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > pos) spans.add(TextSpan(text: text.substring(pos, m.start)));
      spans.add(
        TextSpan(
          text: m.group(1),
          style: TextStyle(color: c.textPrimary, backgroundColor: c.accentSoft, fontWeight: FontWeight.w600),
        ),
      );
      pos = m.end;
    }
    if (pos < text.length) spans.add(TextSpan(text: text.substring(pos)));
    return Text.rich(
      TextSpan(style: base, children: spans),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}
