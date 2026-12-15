import '../../core/filesystem/document_store.dart';
import '../../core/filesystem/version_store.dart';
import '../../core/models/document_kind.dart';
import '../../core/models/document_manifest.dart';
import '../../core/utils/ids.dart';
import '../library/data/library_repository.dart';
import '../notes/markdown_syntax.dart';
import '../search/handwriting_index.dart';
import '../search/search_repository.dart';

/// Puts saved versions back: over the document, or beside it as a copy.
/// The document must not be open in an editor.
class VersionService {
  VersionService({
    required this._store,
    required this._versions,
    required this._library,
    required this._search,
    this._handwriting,
  });

  final DocumentStore _store;
  final VersionStore _versions;
  final LibraryRepository _library;
  final SearchRepository _search;
  final HandwritingIndexer? _handwriting;

  static const beforeRestoreLabel = 'Before restoring';

  /// Replaces the document with version [versionId]. What it held until now
  /// is saved as a version first, so a restore can itself be undone.
  Future<void> restore(String docId, String versionId) async {
    await _versions.snapshot(docId, label: beforeRestoreLabel);
    final current = await _store.readManifest(docId);
    final restored = await _versions.writeInto(docId, versionId, docId);
    // The title is the document's name in the library, not part of its content.
    final manifest = DocumentManifest(
      id: docId,
      kind: current.kind,
      title: current.title,
      createdAt: current.createdAt,
      updatedAt: DateTime.now(),
      pages: restored.pages,
    );
    await _store.writeManifest(manifest);
    await _reindex(manifest, pdfText: null);
  }

  /// Makes a new document from version [versionId], next to the original.
  /// Returns its id.
  Future<String> restoreAsCopy(String docId, String versionId, {required DateTime versionDate}) async {
    final original = await _library.getDocument(docId);
    final id = newId();
    final source = _store.sourcePdf(docId);
    if (await source.exists()) await _store.importSourcePdf(id, source);
    try {
      final restored = await _versions.writeInto(docId, versionId, id);
      final now = DateTime.now();
      final manifest = DocumentManifest(
        id: id,
        kind: restored.kind,
        title: '${original?.title ?? restored.title} (${_date(versionDate)})',
        createdAt: now,
        updatedAt: now,
        pages: restored.pages,
      );
      await _library.registerDocument(manifest, folderId: original?.folderId);
      await _reindex(manifest, pdfText: restored.kind == DocumentKind.note ? null : await _search.bodyOf(docId));
      return id;
    } catch (_) {
      await _store.deleteDocument(id);
      rethrow;
    }
  }

  Future<void> _reindex(DocumentManifest manifest, {required String? pdfText}) async {
    final id = manifest.id;
    if (manifest.kind == DocumentKind.note) {
      final text = await _store.readNote(id);
      await _search.indexDocument(id, title: manifest.title, body: MarkdownSyntax.toPlainText(text));
      await _library.recordSave(id, excerpt: MarkdownSyntax.excerpt(text));
      return;
    }
    if (pdfText != null && pdfText.isNotEmpty) await _search.indexDocument(id, title: manifest.title, body: pdfText);
    await _library.recordSave(id, pageCount: manifest.pages.length);
    // Text boxes now; handwriting once it has been read again.
    await DocumentText.refresh(_store, _library, id, handwriting: false);
    _handwriting?.schedule(id);
  }

  static String _date(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}.${two(d.minute)}';
  }
}
