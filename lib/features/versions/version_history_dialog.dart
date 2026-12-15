import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme/tokens.dart';
import '../../core/filesystem/version_store.dart';
import '../../core/models/document_kind.dart';
import '../../shared/widgets/dialogs.dart';
import '../drawing/render/paper_painter.dart';

/// What happened in the Version History window.
sealed class VersionOutcome {
  const VersionOutcome();
}

/// The document was replaced by an older version; reopen it.
class VersionRestored extends VersionOutcome {
  const VersionRestored();
}

/// A version was kept as a new document.
class VersionCopied extends VersionOutcome {
  const VersionCopied(this.documentId);
  final String documentId;
}

/// Shows the saved versions of a document.
///
/// [saveVersion] saves the document as it is now under a name (an open
/// editor passes its own, so it runs between saves). [beforeRestore] closes
/// an open editor before its files are replaced.
Future<VersionOutcome?> showVersionHistory(
  BuildContext context, {
  required String documentId,
  required String title,
  required DocumentKind kind,
  Future<void> Function(String label)? saveVersion,
  Future<void> Function()? beforeRestore,
}) => showDialog<VersionOutcome>(
  context: context,
  builder: (context) => _VersionHistoryDialog(
    documentId: documentId,
    title: title,
    kind: kind,
    saveVersion: saveVersion,
    beforeRestore: beforeRestore,
  ),
);

class _VersionHistoryDialog extends ConsumerStatefulWidget {
  const _VersionHistoryDialog({
    required this.documentId,
    required this.title,
    required this.kind,
    this.saveVersion,
    this.beforeRestore,
  });

  final String documentId;
  final String title;
  final DocumentKind kind;
  final Future<void> Function(String label)? saveVersion;
  final Future<void> Function()? beforeRestore;

  @override
  ConsumerState<_VersionHistoryDialog> createState() => _VersionHistoryDialogState();
}

class _VersionHistoryDialogState extends ConsumerState<_VersionHistoryDialog> {
  List<VersionInfo>? _versions;
  bool _busy = false;

  VersionStore get _store => ref.read(versionStoreProvider);
  String get _what => widget.kind == DocumentKind.note ? 'note' : 'notebook';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await _store.list(widget.documentId);
    if (mounted) setState(() => _versions = list);
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveNow() async {
    final label = await showTextInputDialog(
      context,
      title: 'Save Version',
      hint: 'Name, e.g. "Before exam edits"',
      confirmLabel: 'Save',
    );
    if (label == null) return;
    await _run(() async {
      final save = widget.saveVersion;
      if (save != null) {
        await save(label);
      } else {
        await _store.snapshot(widget.documentId, label: label);
      }
      await _load();
    });
  }

  Future<void> _restore(VersionInfo v) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Restore this version?',
      message:
          'The $_what goes back to how it was on ${describeTime(v.createdAt)}. '
          'What it holds now is saved as a version first, so you can come back to it.',
      confirmLabel: 'Restore',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final service = ref.read(versionServiceProvider);
    var restored = false;
    try {
      await widget.beforeRestore?.call();
      await service.restore(widget.documentId, v.id);
      restored = true;
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
    if (!mounted) return;
    // An editor closed for the restore reopens either way.
    if (restored || widget.beforeRestore != null) {
      Navigator.of(context).pop(const VersionRestored());
    } else {
      setState(() => _busy = false);
    }
  }

  Future<void> _copy(VersionInfo v) async {
    await _run(() async {
      final id = await ref
          .read(versionServiceProvider)
          .restoreAsCopy(widget.documentId, v.id, versionDate: v.createdAt);
      if (mounted) Navigator.of(context).pop(VersionCopied(id));
    });
  }

  Future<void> _delete(VersionInfo v) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete this version?',
      message: 'The version from ${describeTime(v.createdAt)} will be deleted. This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    await _run(() async {
      await _store.delete(widget.documentId, v.id);
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final versions = _versions;
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text('Versions of “${widget.title}”', overflow: TextOverflow.ellipsis)),
          if (_busy) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ],
      ),
      content: SizedBox(
        width: 520,
        height: 420,
        child: versions == null
            ? const Center(child: CircularProgressIndicator())
            : versions.isEmpty
            ? Center(
                child: Text(
                  'No versions yet.\n\nPapyr saves a version when you start editing, every 10 minutes '
                  'while you work, and when you close the $_what.',
                  textAlign: TextAlign.center,
                  style: context.text.bodyMedium?.copyWith(color: c.textSecondary),
                ),
              )
            : ListView.separated(
                itemCount: versions.length,
                separatorBuilder: (_, _) => Divider(height: 1, color: c.border),
                itemBuilder: (context, i) => _VersionRow(
                  version: versions[i],
                  isNote: widget.kind == DocumentKind.note,
                  enabled: !_busy,
                  onRestore: () => _restore(versions[i]),
                  onCopy: () => _copy(versions[i]),
                  onDelete: () => _delete(versions[i]),
                ),
              ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : _saveNow, child: const Text('Save Version Now…')),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
      ],
    );
  }
}

class _VersionRow extends StatelessWidget {
  const _VersionRow({
    required this.version,
    required this.isNote,
    required this.enabled,
    required this.onRestore,
    required this.onCopy,
    required this.onDelete,
  });

  final VersionInfo version;
  final bool isNote;
  final bool enabled;
  final VoidCallback onRestore;
  final VoidCallback onCopy;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final thumb = version.thumbnail;
    final label = version.label;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 58,
            decoration: BoxDecoration(
              color: PaperColors.paper,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: c.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: thumb == null
                ? Icon(isNote ? Icons.notes : Icons.description_outlined, size: 18, color: c.textTertiary)
                : Image.file(thumb, fit: BoxFit.cover, cacheWidth: 120),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(describeTime(version.createdAt), style: context.text.bodyMedium),
                const SizedBox(height: 2),
                Text(
                  [
                    ?label,
                    if (!isNote) '${version.pageCount} ${version.pageCount == 1 ? 'page' : 'pages'}',
                  ].join(' · '),
                  style: context.text.bodySmall?.copyWith(color: label == null ? c.textTertiary : c.accent),
                ),
              ],
            ),
          ),
          TextButton(onPressed: enabled ? onRestore : null, child: const Text('Restore')),
          PopupMenuButton<VoidCallback>(
            enabled: enabled,
            tooltip: 'More',
            icon: Icon(Icons.more_horiz, color: c.textSecondary),
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              PopupMenuItem(value: onCopy, child: const Text('Restore as a Copy')),
              PopupMenuItem(value: onDelete, child: const Text('Delete Version…')),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Today, 14:05", "Yesterday, 09:12" or "3 Dec 2026, 18:40".
String describeTime(DateTime t, {DateTime? now}) {
  final today = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final time = '${two(t.hour)}:${two(t.minute)}';
  final day = DateTime(t.year, t.month, t.day);
  final diff = DateTime(today.year, today.month, today.day).difference(day).inDays;
  if (diff == 0) return 'Today, $time';
  if (diff == 1) return 'Yesterday, $time';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${t.day} ${months[t.month - 1]} ${t.year}, $time';
}
