import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';
import '../../core/models/page_spec.dart';
import '../../features/drawing/render/paper_painter.dart';

/// Grid of paper previews: plain patterns, then templates. Each preview is
/// a whole page of [pageSize] drawn by the same painter as the editor.
class PaperPicker extends StatelessWidget {
  const PaperPicker({
    super.key,
    required this.selected,
    required this.onSelected,
    this.pageSize = const Size(595, 842),
  });

  final PaperStyle? selected;
  final ValueChanged<PaperStyle> onSelected;
  final Size pageSize;

  @override
  Widget build(BuildContext context) {
    final label = context.text.labelSmall;
    Widget group(String title, List<PaperStyle> styles) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: label),
        const SizedBox(height: Insets.sm),
        Wrap(
          spacing: Insets.sm,
          runSpacing: Insets.sm,
          children: [
            for (final style in styles)
              _PaperTile(style: style, pageSize: pageSize, selected: selected == style, onTap: () => onSelected(style)),
          ],
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        group('PAPER', PaperStyle.patterns),
        const SizedBox(height: Insets.lg),
        group('TEMPLATES', PaperStyle.templates),
      ],
    );
  }
}

class _PaperTile extends StatelessWidget {
  const _PaperTile({required this.style, required this.pageSize, required this.selected, required this.onTap});
  final PaperStyle style;
  final Size pageSize;
  final bool selected;
  final VoidCallback onTap;

  static const _box = 70.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Fit the page's shape into a square box.
    final aspect = pageSize.width / pageSize.height;
    final preview = aspect <= 1 ? Size(_box * aspect, _box) : Size(_box, _box / aspect);
    return Semantics(
      button: true,
      selected: selected,
      label: style.label,
      child: Tooltip(
        message: style.label,
        waitDuration: const Duration(milliseconds: 600),
        child: GestureDetector(
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: SizedBox(
              width: _box + 8,
              child: Column(
                children: [
                  SizedBox(
                    height: _box + 4,
                    child: Center(
                      child: AnimatedContainer(
                        duration: Motion.fast,
                        width: preview.width + 4,
                        height: preview.height + 4,
                        padding: const EdgeInsets.all(1),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: selected ? c.accent : c.border, width: selected ? 2 : 1),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: CustomPaint(
                            size: preview,
                            painter: PaperPainter(
                              background: PageBackground(style: style),
                              zoom: preview.width / pageSize.width,
                              preview: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    style.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelSmall?.copyWith(
                      letterSpacing: 0,
                      color: selected ? c.accent : c.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where a paper change applies in the editor.
enum PaperScope { thisPage, allPages }

/// Lets the user pick paper for the current page or all pages.
/// [canChangeThisPage] is false on an imported PDF page.
Future<(PaperStyle, PaperScope)?> showPaperDialog(
  BuildContext context, {
  required PaperStyle current,
  required Size pageSize,
  required bool canChangeThisPage,
}) => showDialog<(PaperStyle, PaperScope)>(
  context: context,
  builder: (context) {
    var style = current == PaperStyle.pdf ? PaperStyle.ruled : current;
    return StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Paper'),
        content: SizedBox(
          width: 520,
          child: PaperPicker(selected: style, pageSize: pageSize, onSelected: (s) => setState(() => style = s)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop((style, PaperScope.allPages)),
            child: const Text('Apply to All Pages'),
          ),
          FilledButton(
            onPressed: canChangeThisPage ? () => Navigator.of(context).pop((style, PaperScope.thisPage)) : null,
            child: const Text('Apply to This Page'),
          ),
        ],
      ),
    );
  },
);
