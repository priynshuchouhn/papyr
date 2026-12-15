import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../tabs/document_tabs_bar.dart';
import '../../../app/providers.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/models/document_kind.dart';
import '../../../core/models/library_models.dart';
import '../../../shared/widgets/dialogs.dart';
import '../application/library_providers.dart';
import '../data/document_importer.dart';
import 'move_to_dialog.dart';
import 'new_notebook_dialog.dart';
import '../../versions/version_history_dialog.dart';

/// User-facing library flows: they sequence dialogs, repository calls and
/// navigation. Business rules live in the repositories.
class LibraryFlows {
  LibraryFlows(this.context, this.ref);

  final BuildContext context;
  final WidgetRef ref;

  void open(LibraryDocument doc) => openDocument(context, doc.id, doc.kind);

  Future<void> versionHistory(LibraryDocument doc) async {
    final outcome = await showVersionHistory(context, documentId: doc.id, title: doc.title, kind: doc.kind);
    if (outcome case VersionCopied(:final documentId) when context.mounted) {
      openDocument(context, documentId, doc.kind);
    }
  }

  static void openDocument(BuildContext context, String id, DocumentKind kind) => TabNavigation.open(context, id, kind);

  Future<void> newNotebook({String? folderId}) async {
    final prefs = ref.read(preferencesProvider);
    final spec = await showNewNotebookDialog(
      context,
      defaultPaper: prefs.defaultPaper,
      defaultSize: prefs.defaultPageSize,
      sizes: prefs.pageSizes,
    );
    if (spec == null || !context.mounted) return;
    final saved = spec.savedSize;
    if (saved != null) await ref.read(preferencesProvider.notifier).update((p) => p.withSavedSize(saved));
    if (!context.mounted) return;
    try {
      final id = await ref
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: spec.title,
            folderId: folderId,
            width: spec.width,
            height: spec.height,
            background: spec.background,
          );
      if (context.mounted) openDocument(context, id, DocumentKind.notebook);
    } catch (e, st) {
      if (context.mounted) showError(context, e, st);
    }
  }

  Future<void> newNote({String? folderId}) async {
    try {
      final id = await ref.read(libraryRepositoryProvider).createNote(title: 'Untitled Note', folderId: folderId);
      if (context.mounted) openDocument(context, id, DocumentKind.note);
    } catch (e, st) {
      if (context.mounted) showError(context, e, st);
    }
  }

  /// PDFs, pictures (together as one notebook) and Markdown or text
  /// files (each a note).
  Future<void> importFiles({String? folderId}) async {
    final paths = await ref
        .read(filePickerProvider)
        .pickFiles(extensions: DocumentImporter.extensions, title: 'Import PDFs, Pictures or Text');
    if (paths.isEmpty || !context.mounted) return;
    await importPaths(paths, folderId: folderId);
  }

  Future<void> importPaths(List<String> paths, {String? folderId}) async {
    final byKind = <ImportKind, List<String>>{};
    for (final path in paths) {
      final kind = DocumentImporter.kindOf(path);
      if (kind != null) (byKind[kind] ??= []).add(path);
    }
    if (byKind.isEmpty) {
      showMessage(context, 'Papyr imports PDFs, pictures, and Markdown or text files.');
      return;
    }
    final pdfs = byKind[ImportKind.pdf] ?? const <String>[];
    final images = byKind[ImportKind.image] ?? const <String>[];
    final texts = byKind[ImportKind.text] ?? const <String>[];
    if (images.isEmpty && texts.isEmpty) return importPdfPaths(pdfs, folderId: folderId);

    final importer = ref.read(documentImporterProvider);
    final service = ref.read(pdfImportServiceProvider);
    final imported = <(String, DocumentKind)>[];
    final failures = <String>[];
    Future<void> attempt(Future<(String, DocumentKind)> Function() run) async {
      try {
        imported.add(await run());
      } on AppException catch (e) {
        failures.add(e.message);
      }
    }

    await runWithProgress(context, 'Importing…', () async {
      for (final path in pdfs) {
        await attempt(() async => (await service.importPdf(File(path), folderId: folderId), DocumentKind.pdf));
      }
      if (images.isNotEmpty) {
        await attempt(
          () async => (
            await importer.importImages([for (final i in images) File(i)], folderId: folderId),
            DocumentKind.notebook,
          ),
        );
      }
      for (final path in texts) {
        await attempt(() async => (await importer.importText(File(path), folderId: folderId), DocumentKind.note));
      }
    });
    if (!context.mounted) return;
    if (failures.isNotEmpty) {
      showMessage(context, failures.length == 1 ? failures.single : '${failures.length} files could not be imported.');
    }
    if (imported.length == 1 && failures.isEmpty) {
      final (id, kind) = imported.single;
      openDocument(context, id, kind);
    } else if (imported.length > 1) {
      showMessage(context, 'Imported ${imported.length} documents.');
    }
  }

  Future<void> importPdfPaths(List<String> paths, {String? folderId}) async {
    final service = ref.read(pdfImportServiceProvider);
    final imported = <String>[];
    final failures = <String>[];
    await runWithProgress(context, paths.length == 1 ? 'Importing PDF…' : 'Importing ${paths.length} PDFs…', () async {
      for (final path in paths) {
        try {
          imported.add(await service.importPdf(File(path), folderId: folderId));
        } on AppException catch (e) {
          failures.add(e.message);
        }
      }
    });
    if (!context.mounted) return;
    if (failures.isNotEmpty) {
      showMessage(context, failures.length == 1 ? failures.single : '${failures.length} files could not be imported.');
    }
    if (imported.length == 1 && failures.isEmpty) openDocument(context, imported.single, DocumentKind.pdf);
  }

  Future<void> rename(LibraryDocument doc) async {
    final title = await showTextInputDialog(context, title: 'Rename', initial: doc.title);
    if (title == null) return;
    await _guard(() => ref.read(libraryRepositoryProvider).renameDocument(doc.id, title));
  }

  Future<void> toggleFavorite(LibraryDocument doc) =>
      _guard(() => ref.read(libraryRepositoryProvider).setFavorite(doc.id, !doc.isFavorite));

  Future<void> moveTo(List<LibraryDocument> docs) async {
    if (docs.isEmpty) return;
    final folders = (ref.read(foldersProvider).value ?? const <Folder>[]);
    final target = await showMoveToDialog(
      context,
      folders: folders,
      currentFolderId: docs.length == 1 ? docs.single.folderId : null,
    );
    if (target == null) return;
    await _guard(
      () => ref
          .read(libraryRepositoryProvider)
          .moveDocuments(docs.map((d) => d.id), target == rootFolderChoice ? null : target),
    );
  }

  Future<void> moveToFolder(String docId, String? folderId) =>
      _guard(() => ref.read(libraryRepositoryProvider).moveDocuments([docId], folderId));

  Future<void> trash(List<LibraryDocument> docs) async {
    await _guard(() => ref.read(libraryRepositoryProvider).trashDocuments(docs.map((d) => d.id)));
    if (context.mounted) {
      showMessage(
        context,
        docs.length == 1 ? '“${docs.single.title}” moved to Trash' : '${docs.length} items moved to Trash',
      );
    }
  }

  Future<void> restore(List<LibraryDocument> docs) =>
      _guard(() => ref.read(libraryRepositoryProvider).restoreDocuments(docs.map((d) => d.id)));

  Future<void> deleteForever(List<LibraryDocument> docs) async {
    final ok = await showConfirmDialog(
      context,
      title: docs.length == 1
          ? 'Delete “${docs.single.title}” permanently?'
          : 'Delete ${docs.length} items permanently?',
      message: 'This cannot be undone. Handwriting, annotations and imported files will be removed.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    await _guard(() => ref.read(libraryRepositoryProvider).deletePermanently(docs.map((d) => d.id)));
  }

  Future<void> emptyTrash() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Empty Trash?',
      message: 'All items in the Trash will be permanently deleted. This cannot be undone.',
      confirmLabel: 'Empty Trash',
      destructive: true,
    );
    if (!ok) return;
    await _guard(() => ref.read(libraryRepositoryProvider).emptyTrash());
  }

  Future<String?> newFolder({String? parentId}) async {
    final name = await showTextInputDialog(context, title: 'New Folder', initial: 'New Folder', confirmLabel: 'Create');
    if (name == null) return null;
    String? id;
    await _guard(() async => id = await ref.read(libraryRepositoryProvider).createFolder(name, parentId: parentId));
    return id;
  }

  Future<void> renameFolder(Folder folder) async {
    final name = await showTextInputDialog(context, title: 'Rename Folder', initial: folder.name);
    if (name == null) return;
    await _guard(() => ref.read(libraryRepositoryProvider).renameFolder(folder.id, name));
  }

  Future<void> moveFolder(Folder folder) async {
    final folders = (ref.read(foldersProvider).value ?? const <Folder>[]).where((f) => f.id != folder.id).toList();
    final target = await showMoveToDialog(context, folders: folders, currentFolderId: folder.parentId);
    if (target == null) return;
    await _guard(
      () => ref.read(libraryRepositoryProvider).moveFolder(folder.id, target == rootFolderChoice ? null : target),
    );
  }

  Future<bool> deleteFolder(Folder folder) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete “${folder.name}”?',
      message:
          'The folder and its subfolders will be deleted. Notebooks inside are moved to the Trash, '
          'where they can be restored for 30 days.',
      confirmLabel: 'Delete Folder',
      destructive: true,
    );
    if (!ok) return false;
    await _guard(() => ref.read(libraryRepositoryProvider).deleteFolder(folder.id));
    return true;
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (e, st) {
      if (context.mounted) showError(context, e, st);
    }
  }
}
