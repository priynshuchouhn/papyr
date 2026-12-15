import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/services/print_service.dart';
import '../../shared/widgets/dialogs.dart';
import 'backup_service.dart';
import 'export_dialog.dart';
import 'export_service.dart';

final exportServiceProvider = Provider(
  (ref) => ExportService(ref.watch(documentStoreProvider), ref.watch(appPathsProvider)),
);

final printServiceProvider = Provider<PrintService>((ref) => const NativePrintService());

final backupServiceProvider = Provider(
  (ref) => BackupService(
    ref.watch(appPathsProvider),
    ref.watch(documentStoreProvider),
    ref.watch(libraryRepositoryProvider),
    ref.watch(searchRepositoryProvider),
  ),
);

/// UI flows for export and backup: progress, save panel, cleanup.
class ExportFlows {
  ExportFlows(this.context, this.ref);

  final BuildContext context;
  final WidgetRef ref;

  Future<void> exportPdf(String docId) =>
      _export('Exporting PDF…', () => ref.read(exportServiceProvider).exportPdf(docId));

  /// Asks for format, pages and options, then exports.
  Future<void> exportWithOptions(String docId, {required int pageCount, required int currentPage}) async {
    final options = await showExportDialog(context, pageCount: pageCount, currentPage: currentPage);
    if (options == null || !context.mounted) return;
    await _export(
      options.format == ExportFormat.pdf ? 'Exporting PDF…' : 'Exporting pictures…',
      () => ref.read(exportServiceProvider).export(docId, options),
    );
  }

  /// The system print panel for the whole document.
  Future<void> print(String docId) async {
    final printer = ref.read(printServiceProvider);
    if (!printer.isAvailable) {
      showMessage(context, 'Printing is not available yet on this device. Export a PDF and print that.');
      return;
    }
    ExportResult? result;
    try {
      result = await runWithProgress(
        context,
        'Preparing to print…',
        () => ref.read(exportServiceProvider).exportPdf(docId),
      );
      if (result == null || !context.mounted) return;
      final title = result.suggestedName.replaceAll(RegExp(r'\.pdf$'), '');
      await printer.printPdf(result.file, title: title);
    } catch (e, st) {
      if (context.mounted) showError(context, e, st);
    } finally {
      final file = result?.file;
      if (file != null && await file.exists()) await file.delete();
    }
  }

  Future<void> exportJson(String docId) =>
      _export('Exporting JSON…', () => ref.read(exportServiceProvider).exportJson(docId));

  Future<void> exportMarkdown(String docId) =>
      _export('Exporting Markdown…', () => ref.read(exportServiceProvider).exportMarkdown(docId));

  Future<void> createBackup() async {
    final date = DateTime.now();
    final stamp = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    await _export('Creating backup…', () async {
      final file = await ref.read(backupServiceProvider).createBackup();
      return ExportResult(file, 'Papyr Backup $stamp.${BackupService.extension}', 'application/zip');
    });
  }

  Future<void> restoreBackup() async {
    final paths = await ref
        .read(filePickerProvider)
        .pickFiles(extensions: [BackupService.extension], title: 'Restore from Backup', multiple: false);
    if (paths.isEmpty || !context.mounted) return;
    final ok = await showConfirmDialog(
      context,
      title: 'Restore this backup?',
      message:
          'Notebooks and folders in the backup will be added to your library. '
          'Items that already exist with the same identity are replaced by the backup version.',
      confirmLabel: 'Restore',
    );
    if (!ok || !context.mounted) return;
    try {
      final summary = await runWithProgress(
        context,
        'Restoring backup…',
        () => ref.read(backupServiceProvider).restore(File(paths.single)),
      );
      if (summary != null && context.mounted) {
        showMessage(context, 'Restored ${summary.documents} documents and ${summary.folders} folders.');
      }
    } catch (e, st) {
      if (context.mounted) showError(context, e, st);
    }
  }

  Future<void> _export(String label, Future<ExportResult> Function() produce) async {
    ExportResult? result;
    try {
      result = await runWithProgress(context, label, produce);
      if (result == null || !context.mounted) return;
      final saved = await ref
          .read(filePickerProvider)
          .saveFile(source: result.file, suggestedName: result.suggestedName, mimeType: result.mimeType);
      if (saved && context.mounted) {
        final notice = result.notice;
        showMessage(
          context,
          notice == null ? 'Saved “${result.suggestedName}”' : 'Saved “${result.suggestedName}”. $notice',
        );
      }
    } catch (e, st) {
      if (context.mounted) showError(context, e, st);
    } finally {
      final file = result?.file;
      if (file != null && await file.exists()) await file.delete();
    }
  }
}
