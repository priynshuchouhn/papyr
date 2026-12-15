import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/models/page_spec.dart';
import '../../../shared/widgets/paper_picker.dart';

/// Result of the "New Notebook" dialog.
class NotebookSpec {
  const NotebookSpec({
    required this.title,
    required this.background,
    required this.width,
    required this.height,
    this.savedSize,
  });
  final String title;
  final PageBackground background;
  final double width;
  final double height;

  /// A custom size the user asked to keep for next time.
  final PageSizeOption? savedSize;
}

const _mmToPt = 72 / 25.4;

Future<NotebookSpec?> showNewNotebookDialog(
  BuildContext context, {
  required PaperStyle defaultPaper,
  required PageSizeOption defaultSize,
  required List<PageSizeOption> sizes,
}) => showDialog<NotebookSpec>(
  context: context,
  builder: (_) => _NewNotebookDialog(defaultPaper: defaultPaper, defaultSize: defaultSize, sizes: sizes),
);

class _NewNotebookDialog extends StatefulWidget {
  const _NewNotebookDialog({required this.defaultPaper, required this.defaultSize, required this.sizes});
  final PaperStyle defaultPaper;
  final PageSizeOption defaultSize;

  /// Presets and saved sizes.
  final List<PageSizeOption> sizes;

  @override
  State<_NewNotebookDialog> createState() => _NewNotebookDialogState();
}

class _NewNotebookDialogState extends State<_NewNotebookDialog> {
  final _title = TextEditingController(text: 'Untitled Notebook');
  late PaperStyle _paper = widget.defaultPaper;
  PageSizeOption? _preset; // null: custom
  bool _landscape = false;
  final _customW = TextEditingController(text: '210');
  final _customH = TextEditingController(text: '297');
  final _saveAs = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _preset = widget.sizes.contains(widget.defaultSize) ? widget.defaultSize : widget.sizes.first;
    // A saved landscape size opens in landscape.
    _landscape = _preset!.width > _preset!.height;
    _title.selection = TextSelection(baseOffset: 0, extentOffset: _title.text.length);
  }

  @override
  void dispose() {
    _title.dispose();
    _customW.dispose();
    _customH.dispose();
    _saveAs.dispose();
    super.dispose();
  }

  Size? _size() {
    double w, h;
    final preset = _preset;
    if (preset != null) {
      // Presets and saved sizes are stored as drawn; orientation flips them.
      w = preset.width < preset.height ? preset.width : preset.height;
      h = preset.width < preset.height ? preset.height : preset.width;
    } else {
      final cw = double.tryParse(_customW.text.trim());
      final ch = double.tryParse(_customH.text.trim());
      if (cw == null || ch == null) return null;
      w = cw * _mmToPt;
      h = ch * _mmToPt;
      if (w < minPageDimension || h < minPageDimension || w > maxPageDimension || h > maxPageDimension) return null;
    }
    return _landscape ? Size(h, w) : Size(w, h);
  }

  void _submit() {
    final size = _size();
    if (size == null) {
      setState(() => _error = 'Custom sizes must be between 51 and 1016 mm.');
      return;
    }
    final name = _saveAs.text.trim();
    Navigator.of(context).pop(
      NotebookSpec(
        title: _title.text.trim().isEmpty ? 'Untitled Notebook' : _title.text.trim(),
        background: PageBackground(style: _paper),
        width: size.width,
        height: size.height,
        savedSize: _preset == null && name.isNotEmpty
            ? PageSizeOption.saved(name, width: size.width, height: size.height)
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final label = context.text.labelSmall;
    return AlertDialog(
      title: const Text('New Notebook'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(controller: _title, autofocus: true, onSubmitted: (_) => _submit()),
            const SizedBox(height: Insets.xl),
            PaperPicker(
              selected: _paper,
              pageSize: _size() ?? const Size(595, 842),
              onSelected: (style) => setState(() => _paper = style),
            ),
            const SizedBox(height: Insets.xl),
            Text('PAGE SIZE', style: label),
            const SizedBox(height: Insets.sm),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<PageSizeOption?>(
                    initialValue: _preset,
                    isDense: true,
                    items: [
                      for (final p in widget.sizes)
                        DropdownMenuItem(
                          value: p,
                          child: Text(p.isSaved ? '${p.label}  ·  ${p.millimetres}' : p.label),
                        ),
                      const DropdownMenuItem(value: null, child: Text('Custom…')),
                    ],
                    onChanged: (v) => setState(() {
                      _preset = v;
                      _error = null;
                    }),
                  ),
                ),
                const SizedBox(width: Insets.sm),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, icon: Icon(Icons.crop_portrait, size: 16), tooltip: 'Portrait'),
                    ButtonSegment(value: true, icon: Icon(Icons.crop_landscape, size: 16), tooltip: 'Landscape'),
                  ],
                  selected: {_landscape},
                  onSelectionChanged: (s) => setState(() => _landscape = s.first),
                ),
              ],
            ),
            if (_preset == null) ...[
              const SizedBox(height: Insets.sm),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _customW,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(suffixText: 'mm', labelText: 'Width'),
                    ),
                  ),
                  const SizedBox(width: Insets.sm),
                  Expanded(
                    child: TextField(
                      controller: _customH,
                      decoration: const InputDecoration(suffixText: 'mm', labelText: 'Height'),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Insets.sm),
              TextField(
                controller: _saveAs,
                decoration: const InputDecoration(
                  labelText: 'Save size as (optional)',
                  hintText: 'e.g. Field notebook',
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: Insets.sm),
              Text(_error!, style: context.text.bodySmall?.copyWith(color: c.danger)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Create')),
      ],
    );
  }
}
