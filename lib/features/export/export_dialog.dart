import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';
import 'export_service.dart';

/// Which pages: every page, the current one, or a list such as `1-3, 5`.
enum PageChoice { all, current, list }

/// Parses `1-3, 5, 8–9` into sorted 0-based indexes, or null if any part is
/// not a page of a document with [count] pages.
List<int>? parsePageList(String text, int count) {
  final pages = <int>{};
  final parts = text.split(RegExp(r'[,;\s]+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return null;
  for (final part in parts) {
    final m = RegExp(r'^(\d+)(?:\s*[-–]\s*(\d+))?$').firstMatch(part);
    if (m == null) return null;
    final a = int.parse(m[1]!), b = int.parse(m[2] ?? m[1]!);
    if (a < 1 || b < a || b > count) return null;
    for (var i = a; i <= b; i++) {
      pages.add(i - 1);
    }
  }
  return pages.toList()..sort();
}

/// Asks how to export a notebook or PDF; null if cancelled.
Future<ExportOptions?> showExportDialog(BuildContext context, {required int pageCount, required int currentPage}) =>
    showDialog<ExportOptions>(
      context: context,
      builder: (_) => _ExportDialog(pageCount: pageCount, currentPage: currentPage),
    );

class _ExportDialog extends StatefulWidget {
  const _ExportDialog({required this.pageCount, required this.currentPage});
  final int pageCount;
  final int currentPage;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  var _format = ExportFormat.pdf;
  var _pages = PageChoice.all;
  late final _list = TextEditingController(text: '1-${widget.pageCount}');
  bool _flatten = false;
  bool _annotations = true;
  double _scale = 2;

  static const _dpis = [72, 144, 216, 300];

  List<int>? get _chosen => switch (_pages) {
    PageChoice.all => null,
    PageChoice.current => [widget.currentPage],
    PageChoice.list => parsePageList(_list.text, widget.pageCount),
  };

  bool get _valid => _pages != PageChoice.list || _chosen != null;
  bool get _images => _format != ExportFormat.pdf;

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_valid) return;
    Navigator.of(context).pop(
      ExportOptions(
        format: _format,
        pages: _chosen,
        flatten: _format == ExportFormat.pdf && _flatten,
        annotations: _annotations,
        imageScale: _scale,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = _chosen?.length ?? widget.pageCount;
    final listError = _pages == PageChoice.list && _chosen == null;
    return AlertDialog(
      title: const Text('Export'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SegmentedButton<ExportFormat>(
              segments: const [
                ButtonSegment(value: ExportFormat.pdf, label: Text('PDF'), icon: Icon(Icons.picture_as_pdf_outlined)),
                ButtonSegment(value: ExportFormat.png, label: Text('PNG'), icon: Icon(Icons.image_outlined)),
                ButtonSegment(value: ExportFormat.jpeg, label: Text('JPEG'), icon: Icon(Icons.photo_outlined)),
              ],
              selected: {_format},
              onSelectionChanged: (v) => setState(() => _format = v.single),
            ),
            const SizedBox(height: Insets.lg),
            Text('Pages', style: context.text.labelMedium),
            RadioGroup<PageChoice>(
              groupValue: _pages,
              onChanged: (v) => setState(() => _pages = v ?? _pages),
              child: Column(
                children: [
                  RadioListTile(
                    value: PageChoice.all,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(widget.pageCount == 1 ? 'The only page' : 'All ${widget.pageCount} pages'),
                  ),
                  RadioListTile(
                    value: PageChoice.current,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Current page (${widget.currentPage + 1})'),
                  ),
                  RadioListTile(
                    value: PageChoice.list,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Row(
                      children: [
                        const Text('Pages'),
                        const SizedBox(width: Insets.md),
                        SizedBox(
                          width: 170,
                          child: TextField(
                            controller: _list,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'e.g. 1-3, 5',
                              errorText: listError
                                  ? (widget.pageCount == 1 ? 'There is only page 1' : 'Pages 1–${widget.pageCount}')
                                  : null,
                            ),
                            onTap: () => setState(() => _pages = PageChoice.list),
                            onChanged: (_) => setState(() => _pages = PageChoice.list),
                            onSubmitted: (_) => _submit(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Insets.sm),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _annotations,
              onChanged: (v) => setState(() => _annotations = v),
              title: const Text('Include ink, text and images'),
              subtitle: const Text('Off: only the paper or the original PDF pages'),
            ),
            if (_format == ExportFormat.pdf)
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _flatten,
                onChanged: (v) => setState(() => _flatten = v),
                title: const Text('Flatten pages'),
                subtitle: Text(
                  _flatten
                      ? 'Each page becomes one picture: nothing can be selected, edited or separated'
                      : 'Editable: ink stays vector, PDF text stays selectable',
                ),
              ),
            if (_images || _flatten)
              Padding(
                padding: const EdgeInsets.only(top: Insets.sm),
                child: Row(
                  children: [
                    const Text('Resolution'),
                    const Spacer(),
                    DropdownButton<double>(
                      value: _scale,
                      underline: const SizedBox(),
                      items: [for (final dpi in _dpis) DropdownMenuItem(value: dpi / 72, child: Text('$dpi dpi'))],
                      onChanged: (v) => setState(() => _scale = v ?? _scale),
                    ),
                  ],
                ),
              ),
            if (_images && count > 1)
              Padding(
                padding: const EdgeInsets.only(top: Insets.sm),
                child: Text('$count pictures, saved together in a .zip file.', style: context.text.bodySmall),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _valid ? _submit : null, child: const Text('Export…')),
      ],
    );
  }
}
