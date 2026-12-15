import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/models/document_kind.dart';
import '../../../core/models/library_models.dart';
import '../../../shared/widgets/dialogs.dart';
import '../application/notebook_session.dart';

/// What the move/copy dialog decided.
sealed class PagesSent {
  const PagesSent(this.count, {required this.moved});
  final int count;
  final bool moved;
}

/// Pages went to an existing document.
final class PagesSentTo extends PagesSent {
  const PagesSentTo(super.count, this.title, {required super.moved});
  final String title;
}

/// Pages became a new notebook.
final class PagesExtracted extends PagesSent {
  const PagesExtracted(super.count, this.documentId, this.title, {required super.moved});
  final String documentId;
  final String title;
}

/// Moves or copies pages of the open notebook to another notebook, or into
/// a new one. Returns null when cancelled.
Future<PagesSent?> showMovePagesDialog(
  BuildContext context,
  WidgetRef ref,
  NotebookSession session, {
  required int pageIndex,
}) async {
  final choice = await showDialog<_SendChoice>(
    context: context,
    builder: (_) => _MovePagesDialog(session: session, pageIndex: pageIndex),
  );
  if (choice == null || !context.mounted) return null;
  final indexes = [for (var i = choice.from; i <= choice.to; i++) i];
  return runWithProgress(context, choice.move ? 'Moving pages…' : 'Copying pages…', () async {
    final target = choice.target;
    if (target == null) {
      final id = await session.extractPages(indexes, title: choice.newTitle, move: choice.move);
      return PagesExtracted(indexes.length, id, choice.newTitle, moved: choice.move);
    }
    await session.sendPages(indexes, target.id, move: choice.move);
    return PagesSentTo(indexes.length, target.title, moved: choice.move);
  });
}

/// Inserts pages of another document after [afterIndex]. Returns the index
/// of the first inserted page, or null when cancelled.
Future<int?> showInsertPagesDialog(
  BuildContext context,
  WidgetRef ref,
  NotebookSession session, {
  required int afterIndex,
}) async {
  final picked = await showDialog<(LibraryDocument, int, int)>(
    context: context,
    builder: (_) => _InsertPagesDialog(session: session),
  );
  if (picked == null || !context.mounted) return null;
  final (doc, from, to) = picked;
  return runWithProgress(
    context,
    'Inserting pages…',
    () => session.insertPagesFrom(doc.id, [for (var i = from; i <= to; i++) i], afterIndex: afterIndex),
  );
}

class _SendChoice {
  const _SendChoice({
    required this.from,
    required this.to,
    required this.move,
    required this.target,
    required this.newTitle,
  });
  final int from;
  final int to;
  final bool move;

  /// Null for a new notebook.
  final LibraryDocument? target;
  final String newTitle;
}

/// Notebooks and PDFs pages can go to (or come from), most recent first.
final _pageDocumentsProvider = StreamProvider.autoDispose<List<LibraryDocument>>(
  (ref) => ref
      .watch(libraryRepositoryProvider)
      .watchDocuments(const SectionScope(LibrarySection.all))
      .map(
        (docs) => [
          for (final d in docs)
            if (d.kind != DocumentKind.note) d,
        ],
      ),
);

class _MovePagesDialog extends ConsumerStatefulWidget {
  const _MovePagesDialog({required this.session, required this.pageIndex});
  final NotebookSession session;
  final int pageIndex;

  @override
  ConsumerState<_MovePagesDialog> createState() => _MovePagesDialogState();
}

class _MovePagesDialogState extends ConsumerState<_MovePagesDialog> {
  late final _from = TextEditingController(text: '${widget.pageIndex + 1}');
  late final _to = TextEditingController(text: '${widget.pageIndex + 1}');
  late final _title = TextEditingController();
  bool _move = false;
  bool _newNotebook = false;
  LibraryDocument? _target;

  int get _count => widget.session.pages.length;

  (int, int)? get _range {
    final a = int.tryParse(_from.text.trim()), b = int.tryParse(_to.text.trim());
    if (a == null || b == null || a < 1 || b < a || b > _count) return null;
    return (a - 1, b - 1);
  }

  String get _defaultTitle {
    final r = _range;
    final title = widget.session.title;
    if (r == null) return title;
    return r.$1 == r.$2 ? '$title – page ${r.$1 + 1}' : '$title – pages ${r.$1 + 1}–${r.$2 + 1}';
  }

  String? get _problem {
    final r = _range;
    if (r == null) return 'Pages must be between 1 and $_count.';
    if (_move && r.$2 - r.$1 + 1 >= _count) return 'A document needs at least one page. Copy them instead.';
    if (!_newNotebook && _target == null) return null;
    return null;
  }

  bool get _ready => _problem == null && (_newNotebook || _target != null);

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _title.dispose();
    super.dispose();
  }

  void _submit() {
    final r = _range;
    if (!_ready || r == null) return;
    final title = _title.text.trim().isEmpty ? _defaultTitle : _title.text.trim();
    Navigator.of(context)
        .pop(_SendChoice(from: r.$1, to: r.$2, move: _move, target: _newNotebook ? null : _target, newTitle: title));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final docs = ref.watch(_pageDocumentsProvider).value ?? const [];
    final others = [
      for (final d in docs)
        if (d.id != widget.session.documentId) d,
    ];
    final problem = _problem;
    return AlertDialog(
      title: const Text('Move or Copy Pages'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Copy'), icon: Icon(Icons.copy_outlined)),
                ButtonSegment(value: true, label: Text('Move'), icon: Icon(Icons.drive_file_move_outline)),
              ],
              selected: {_move},
              onSelectionChanged: (v) => setState(() => _move = v.single),
            ),
            const SizedBox(height: Insets.lg),
            Row(
              children: [
                const Text('Pages'),
                const SizedBox(width: Insets.md),
                _PageField(controller: _from, label: 'From', onChanged: () => setState(() {})),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('to')),
                _PageField(controller: _to, label: 'To', onChanged: () => setState(() {})),
                const SizedBox(width: Insets.md),
                Text('of $_count', style: context.text.bodySmall),
              ],
            ),
            const SizedBox(height: Insets.lg),
            Text('To', style: context.text.labelMedium),
            const SizedBox(height: Insets.xs),
            Container(
              height: 220,
              decoration: BoxDecoration(
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: ListView(
                children: [
                  _DocTile(
                    icon: Icons.note_add_outlined,
                    title: 'New Notebook',
                    subtitle: 'In the same folder as this one',
                    selected: _newNotebook,
                    onTap: () => setState(() {
                      _newNotebook = true;
                      _target = null;
                    }),
                  ),
                  for (final d in others)
                    _DocTile(
                      icon: d.kind == DocumentKind.pdf ? Icons.picture_as_pdf_outlined : Icons.menu_book_outlined,
                      title: d.title,
                      subtitle: '${d.pageCount} ${d.pageCount == 1 ? 'page' : 'pages'}',
                      selected: _target?.id == d.id,
                      onTap: () => setState(() {
                        _target = d;
                        _newNotebook = false;
                      }),
                    ),
                ],
              ),
            ),
            if (_newNotebook) ...[
              const SizedBox(height: Insets.md),
              TextField(
                controller: _title,
                autofocus: true,
                decoration: InputDecoration(labelText: 'Title', hintText: _defaultTitle),
                onSubmitted: (_) => _submit(),
              ),
            ],
            if (problem != null) ...[
              const SizedBox(height: Insets.md),
              Text(problem, style: context.text.bodySmall?.copyWith(color: c.danger)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _ready ? _submit : null, child: Text(_move ? 'Move' : 'Copy')),
      ],
    );
  }
}

class _InsertPagesDialog extends ConsumerStatefulWidget {
  const _InsertPagesDialog({required this.session});
  final NotebookSession session;

  @override
  ConsumerState<_InsertPagesDialog> createState() => _InsertPagesDialogState();
}

class _InsertPagesDialogState extends ConsumerState<_InsertPagesDialog> {
  LibraryDocument? _doc;
  final _from = TextEditingController(text: '1');
  final _to = TextEditingController();

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  (int, int)? get _range {
    final doc = _doc;
    if (doc == null) return null;
    final a = int.tryParse(_from.text.trim()), b = int.tryParse(_to.text.trim());
    if (a == null || b == null || a < 1 || b < a || b > doc.pageCount) return null;
    return (a - 1, b - 1);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final docs = ref.watch(_pageDocumentsProvider).value ?? const [];
    final others = [
      for (final d in docs)
        if (d.id != widget.session.documentId) d,
    ];
    final doc = _doc;
    final range = _range;
    return AlertDialog(
      title: const Text('Insert Pages from a Document'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: others.isEmpty
                  ? Center(child: Text('No other notebooks or PDFs yet', style: context.text.bodySmall))
                  : ListView(
                      children: [
                        for (final d in others)
                          _DocTile(
                            icon: d.kind == DocumentKind.pdf ? Icons.picture_as_pdf_outlined : Icons.menu_book_outlined,
                            title: d.title,
                            subtitle: '${d.pageCount} ${d.pageCount == 1 ? 'page' : 'pages'}',
                            selected: doc?.id == d.id,
                            onTap: () => setState(() {
                              _doc = d;
                              _from.text = '1';
                              _to.text = '${d.pageCount}';
                            }),
                          ),
                      ],
                    ),
            ),
            if (doc != null) ...[
              const SizedBox(height: Insets.lg),
              Row(
                children: [
                  const Text('Pages'),
                  const SizedBox(width: Insets.md),
                  _PageField(controller: _from, label: 'From', onChanged: () => setState(() {})),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('to')),
                  _PageField(controller: _to, label: 'To', onChanged: () => setState(() {})),
                  const SizedBox(width: Insets.md),
                  Text('of ${doc.pageCount}', style: context.text.bodySmall),
                ],
              ),
              const SizedBox(height: Insets.sm),
              Text(
                'Copies go after the current page. The other document is not changed.',
                style: context.text.bodySmall,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: doc != null && range != null ? () => Navigator.of(context).pop((doc, range.$1, range.$2)) : null,
          child: const Text('Insert'),
        ),
      ],
    );
  }
}

class _PageField extends StatelessWidget {
  const _PageField({required this.controller, required this.label, required this.onChanged});
  final TextEditingController controller;
  final String label;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 64,
    child: TextField(
      controller: controller,
      textAlign: TextAlign.center,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(isDense: true, semanticCounterText: label),
      onChanged: (_) => onChanged(),
    ),
  );
}

class _DocTile extends StatelessWidget {
  const _DocTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListTile(
      dense: true,
      leading: Icon(icon, size: 20, color: selected ? c.accent : c.textSecondary),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle),
      selected: selected,
      selectedTileColor: c.selected,
      onTap: onTap,
    );
  }
}
