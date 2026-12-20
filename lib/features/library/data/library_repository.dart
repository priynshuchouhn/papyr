import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import '../../../core/database/app_database.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/filesystem/document_store.dart';
import '../../../core/filesystem/library_files.dart';
import '../../../core/models/document_kind.dart';
import '../../../core/models/document_manifest.dart';
import '../../../core/models/library_models.dart';
import '../../../core/models/page_spec.dart';
import '../../../core/utils/ids.dart';
import '../../search/search_repository.dart';

final _log = Logger('LibraryRepository');

/// Notebook and folder management. Owns the consistency between the SQLite
/// row, the on-disk manifest and the search index of each document.
class LibraryRepository {
  LibraryRepository(this._db, this._store, this._search);

  final AppDatabase _db;
  final DocumentStore _store;
  final SearchRepository _search;

  /// Folder and placement files, so the library can live in a synced folder.
  late final LibraryFiles files = LibraryFiles(_store.paths);

  static const recentsLimit = 40;
  static const trashRetention = Duration(days: 30);

  int _now() => DateTime.now().millisecondsSinceEpoch;

  // ---------------------------------------------------------------- queries

  Stream<List<Folder>> watchFolders() =>
      (_db.select(_db.folders)..orderBy([(f) => OrderingTerm.asc(f.name.collate(Collate.noCase))])).watch().map(
        (rows) => rows.map(_folder).toList(),
      );

  Stream<List<LibraryDocument>> watchDocuments(
    LibraryScope scope, {
    DocumentSort sort = DocumentSort.modified,
    KindFilter filter = KindFilter.any,
  }) {
    final q = _db.select(_db.documents);
    final isTrash = scope is SectionScope && scope.section == LibrarySection.trash;
    q.where((d) => isTrash ? d.trashedAt.isNotNull() : d.trashedAt.isNull());
    switch (scope) {
      case SectionScope(section: LibrarySection.favorites):
        q.where((d) => d.isFavorite.equals(true));
      case SectionScope(section: LibrarySection.notebooks):
        q.where((d) => d.kind.equalsValue(DocumentKind.notebook));
      case FolderScope(:final folderId):
        q.where((d) => d.folderId.equals(folderId));
      case SectionScope():
        break;
    }
    if (filter != KindFilter.any) {
      final kinds = DocumentKind.values.where(filter.matches).map((k) => k.index);
      q.where((d) => d.kind.isIn(kinds));
    }
    final isRecents = scope is SectionScope && scope.section == LibrarySection.recents;
    if (isRecents) {
      q
        ..where((d) => d.openedAt.isNotNull())
        ..orderBy([(d) => OrderingTerm.desc(d.openedAt)])
        ..limit(recentsLimit);
    } else if (isTrash) {
      q.orderBy([(d) => OrderingTerm.desc(d.trashedAt)]);
    } else {
      q.orderBy([
        (d) => switch (sort) {
          DocumentSort.modified => OrderingTerm.desc(d.updatedAt),
          DocumentSort.created => OrderingTerm.desc(d.createdAt),
          DocumentSort.title => OrderingTerm.asc(d.title.collate(Collate.noCase)),
        },
      ]);
    }
    return q.watch().map((rows) => rows.map(_document).toList());
  }

  Stream<LibraryDocument?> watchDocument(String id) => (_db.select(
    _db.documents,
  )..where((d) => d.id.equals(id))).watchSingleOrNull().map((r) => r == null ? null : _document(r));

  Future<LibraryDocument?> getDocument(String id) async {
    final row = await (_db.select(_db.documents)..where((d) => d.id.equals(id))).getSingleOrNull();
    return row == null ? null : _document(row);
  }

  /// Number of live documents per folder id (null key = no folder).
  Stream<Map<String?, int>> watchFolderCounts() {
    final count = _db.documents.id.count();
    final q = _db.selectOnly(_db.documents)
      ..addColumns([_db.documents.folderId, count])
      ..where(_db.documents.trashedAt.isNull())
      ..groupBy([_db.documents.folderId]);
    return q.watch().map((rows) => {for (final r in rows) r.read(_db.documents.folderId): r.read(count) ?? 0});
  }

  Stream<int> watchTrashCount() {
    final count = _db.documents.id.count();
    final q = _db.selectOnly(_db.documents)
      ..addColumns([count])
      ..where(_db.documents.trashedAt.isNotNull());
    return q.watchSingle().map((r) => r.read(count) ?? 0);
  }

  // --------------------------------------------------------------- creation

  Future<String> createNotebook({
    required String title,
    String? folderId,
    required double width,
    required double height,
    required PageBackground background,
  }) async {
    final id = newId();
    final now = DateTime.now();
    final manifest = DocumentManifest(
      id: id,
      kind: DocumentKind.notebook,
      title: _cleanTitle(title),
      createdAt: now,
      updatedAt: now,
      pages: [PageSpec(id: newId(), width: width, height: height, background: background)],
    );
    await _createDocument(manifest, folderId: folderId);
    return id;
  }

  Future<String> createNote({required String title, String? folderId}) async {
    final id = newId();
    final now = DateTime.now();
    final manifest = DocumentManifest(
      id: id,
      kind: DocumentKind.note,
      title: _cleanTitle(title),
      createdAt: now,
      updatedAt: now,
      pages: const [],
    );
    await _store.writeNote(id, '');
    await _createDocument(manifest, folderId: folderId);
    return id;
  }

  /// Registers a document whose files are already in place (a restored
  /// version kept as a copy).
  Future<void> registerDocument(DocumentManifest manifest, {String? folderId}) =>
      _createDocument(manifest, folderId: folderId);

  /// Registers an already-copied PDF document. [pages] come from the PDF.
  Future<void> registerImportedPdf(DocumentManifest manifest, {String? folderId}) =>
      _createDocument(manifest, folderId: folderId);

  Future<void> _createDocument(DocumentManifest manifest, {String? folderId}) async {
    try {
      await _store.writeManifest(manifest);
      await files.writeMeta(manifest.id, DocumentMeta(folderId: folderId));
      await _db
          .into(_db.documents)
          .insertOnConflictUpdate(
            DocumentsCompanion.insert(
              id: manifest.id,
              title: manifest.title,
              kind: manifest.kind,
              folderId: Value(folderId),
              pageCount: Value(manifest.pages.length),
              createdAt: manifest.createdAt.millisecondsSinceEpoch,
              updatedAt: manifest.updatedAt.millisecondsSinceEpoch,
            ),
          );
      await _search.indexDocument(manifest.id, title: manifest.title);
    } catch (e) {
      // Roll back the on-disk part so no orphan directory is left behind.
      await _store.deleteDocument(manifest.id);
      rethrow;
    }
  }

  /// Makes a notebook's text boxes searchable.
  Future<void> indexPageText(String id, {required String title, required String text}) =>
      _search.indexPageText(id, title: title, text: text);

  // ------------------------------------------------------------- mutations

  Future<void> renameDocument(String id, String title) async {
    final clean = _cleanTitle(title);
    final manifest = await _store.readManifest(id);
    await _store.writeManifest(manifest.copyWith(title: clean));
    await (_db.update(
      _db.documents,
    )..where((d) => d.id.equals(id))).write(DocumentsCompanion(title: Value(clean), updatedAt: Value(_now())));
    await _search.updateTitle(id, clean);
  }

  Future<void> setFavorite(String id, bool favorite) async {
    await (_db.update(
      _db.documents,
    )..where((d) => d.id.equals(id))).write(DocumentsCompanion(isFavorite: Value(favorite)));
    await _saveMeta([id]);
  }

  Future<void> moveDocuments(Iterable<String> ids, String? folderId) async {
    final list = ids.toList();
    await (_db.update(
      _db.documents,
    )..where((d) => d.id.isIn(list))).write(DocumentsCompanion(folderId: Value(folderId)));
    await _saveMeta(list);
  }

  Future<void> markOpened(String id) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(DocumentsCompanion(openedAt: Value(_now())));

  /// Called by editors after a successful save.
  Future<void> recordSave(String id, {int? pageCount, String? excerpt}) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
        DocumentsCompanion(
          updatedAt: Value(_now()),
          pageCount: pageCount == null ? const Value.absent() : Value(pageCount),
          excerpt: excerpt == null ? const Value.absent() : Value(excerpt),
        ),
      );

  Future<void> trashDocuments(Iterable<String> ids) async {
    final list = ids.toList();
    await (_db.update(
      _db.documents,
    )..where((d) => d.id.isIn(list))).write(DocumentsCompanion(trashedAt: Value(_now())));
    await _saveMeta(list);
  }

  /// Restores from trash. Documents whose folder no longer exists go to the root.
  Future<void> restoreDocuments(Iterable<String> ids) async {
    final list = ids.toList();
    await (_db.update(
      _db.documents,
    )..where((d) => d.id.isIn(list))).write(const DocumentsCompanion(trashedAt: Value(null)));
    await _saveMeta(list);
  }

  Future<void> deletePermanently(Iterable<String> ids) async {
    final list = ids.toList();
    await (_db.delete(_db.documents)..where((d) => d.id.isIn(list))).go();
    for (final id in list) {
      await _search.remove(id);
      try {
        await _store.deleteDocument(id);
      } catch (e, st) {
        _log.warning('Could not delete files of $id', e, st);
      }
    }
  }

  Future<int> emptyTrash() async {
    final rows = await (_db.select(_db.documents)..where((d) => d.trashedAt.isNotNull())).get();
    await deletePermanently(rows.map((r) => r.id));
    return rows.length;
  }

  /// Deletes documents that have been in the trash longer than [trashRetention].
  Future<int> purgeExpiredTrash() async {
    final cutoff = DateTime.now().subtract(trashRetention).millisecondsSinceEpoch;
    final rows = await (_db.select(_db.documents)..where((d) => d.trashedAt.isSmallerThanValue(cutoff))).get();
    if (rows.isNotEmpty) await deletePermanently(rows.map((r) => r.id));
    return rows.length;
  }

  // ---------------------------------------------------------------- folders

  Future<String> createFolder(String name, {String? parentId}) async {
    final id = newId();
    final now = _now();
    final clean = _cleanTitle(name, fallback: 'New Folder');
    await _db
        .into(_db.folders)
        .insert(
          FoldersCompanion.insert(id: id, name: clean, parentId: Value(parentId), createdAt: now, updatedAt: now),
        );
    await _saveFolders([id]);
    await _search.indexFolder(id, clean);
    return id;
  }

  Future<void> renameFolder(String id, String name) async {
    final clean = _cleanTitle(name, fallback: 'New Folder');
    await (_db.update(
      _db.folders,
    )..where((f) => f.id.equals(id))).write(FoldersCompanion(name: Value(clean), updatedAt: Value(_now())));
    await _saveFolders([id]);
    await _search.indexFolder(id, clean);
  }

  /// Moves a folder under [parentId] (null = top level). Refuses cycles.
  Future<void> moveFolder(String id, String? parentId) async {
    if (parentId != null) {
      final all = await _db.select(_db.folders).get();
      final parents = {for (final f in all) f.id: f.parentId};
      String? cursor = parentId;
      while (cursor != null) {
        if (cursor == id) throw const InvalidOperationException('A folder cannot be moved into itself.');
        cursor = parents[cursor];
      }
    }
    await (_db.update(
      _db.folders,
    )..where((f) => f.id.equals(id))).write(FoldersCompanion(parentId: Value(parentId), updatedAt: Value(_now())));
    await _saveFolders([id]);
  }

  /// Deletes a folder and its subfolders. Documents inside are moved to the
  /// trash (recoverable) rather than deleted.
  Future<int> deleteFolder(String id) async {
    final all = await _db.select(_db.folders).get();
    final ids = <String>{id};
    var grew = true;
    while (grew) {
      final next = all.where((f) => f.parentId != null && ids.contains(f.parentId)).map((f) => f.id);
      grew = ids.length != (ids..addAll(next)).length;
    }
    final docs = [for (final r in await (_db.select(_db.documents)..where((d) => d.folderId.isIn(ids))).get()) r.id];
    final moved = await _db.transaction(() async {
      final moved = await (_db.update(_db.documents)..where((d) => d.folderId.isIn(ids))).write(
        DocumentsCompanion(folderId: const Value(null), trashedAt: Value(_now())),
      );
      await (_db.delete(_db.folders)..where((f) => f.id.isIn(ids))).go();
      for (final fid in ids) {
        await _search.remove(fid);
      }
      return moved;
    });
    await _saveMeta(docs);
    for (final fid in ids) {
      await _guardFiles(() => files.deleteFolder(fid));
    }
    return moved;
  }

  // ------------------------------------------------------- library files

  /// Writes the folder/favourite/trash state of [ids] to their meta files.
  Future<void> _saveMeta(Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    for (final r in await (_db.select(_db.documents)..where((d) => d.id.isIn(list))).get()) {
      await _guardFiles(() => files.writeMeta(r.id, metaOf(r)));
    }
  }

  Future<void> _saveFolders(Iterable<String> ids) async {
    final list = ids.toList();
    for (final r in await (_db.select(_db.folders)..where((f) => f.id.isIn(list))).get()) {
      await _guardFiles(() => files.writeFolder(_folder(r)));
    }
  }

  /// The database stays the working copy if a file cannot be written (a
  /// full or offline drive); the next write or scan catches up.
  Future<void> _guardFiles(Future<void> Function() write) async {
    try {
      await write();
    } catch (e, st) {
      _log.warning('Could not write library file', e, st);
    }
  }

  static DocumentMeta metaOfDocument(LibraryDocument d) =>
      DocumentMeta(folderId: d.folderId, favorite: d.isFavorite, trashedAt: d.trashedAt);

  static DocumentMeta metaOf(DocumentRow r) => DocumentMeta(
    folderId: r.folderId,
    favorite: r.isFavorite,
    trashedAt: r.trashedAt == null ? null : DateTime.fromMillisecondsSinceEpoch(r.trashedAt!),
  );

  /// Writes every folder and document placement from the database: once,
  /// when a library made before these files existed is first opened.
  Future<void> writeAllLibraryFiles() async {
    for (final r in await _db.select(_db.folders).get()) {
      await _guardFiles(() => files.writeFolder(_folder(r)));
    }
    for (final r in await _db.select(_db.documents).get()) {
      await _guardFiles(() => files.writeMeta(r.id, metaOf(r)));
    }
  }

  // ---------------------------------------------------------------- restore

  /// Inserts or replaces rows from a backup manifest.
  Future<void> upsertFolder(Folder folder, {bool writeFile = true}) async {
    await _db
        .into(_db.folders)
        .insertOnConflictUpdate(
          FoldersCompanion.insert(
            id: folder.id,
            name: folder.name,
            parentId: Value(folder.parentId),
            createdAt: folder.createdAt.millisecondsSinceEpoch,
            updatedAt: folder.updatedAt.millisecondsSinceEpoch,
          ),
        );
    if (writeFile) await _guardFiles(() => files.writeFolder(folder));
  }

  Future<void> upsertDocument(LibraryDocument doc, {bool writeFile = true}) async {
    await _db
        .into(_db.documents)
        .insertOnConflictUpdate(
          DocumentsCompanion.insert(
            id: doc.id,
            title: doc.title,
            kind: doc.kind,
            folderId: Value(doc.folderId),
            isFavorite: Value(doc.isFavorite),
            pageCount: Value(doc.pageCount),
            excerpt: Value(doc.excerpt),
            createdAt: doc.createdAt.millisecondsSinceEpoch,
            updatedAt: doc.updatedAt.millisecondsSinceEpoch,
            openedAt: Value(doc.openedAt?.millisecondsSinceEpoch),
            trashedAt: Value(doc.trashedAt?.millisecondsSinceEpoch),
          ),
        );
    if (writeFile) {
      await _guardFiles(
        () => files.writeMeta(
          doc.id,
          DocumentMeta(folderId: doc.folderId, favorite: doc.isFavorite, trashedAt: doc.trashedAt),
        ),
      );
    }
  }

  /// Removes a folder's row (its file is already gone).
  Future<void> forgetFolder(String id) async {
    await (_db.delete(_db.folders)..where((f) => f.id.equals(id))).go();
    await _search.remove(id);
  }

  /// Removes a document's row and search entries (its files are already gone).
  Future<void> forgetDocument(String id) async {
    await (_db.delete(_db.documents)..where((d) => d.id.equals(id))).go();
    await _search.remove(id);
  }

  Future<List<Folder>> allFolders() async => (await _db.select(_db.folders).get()).map(_folder).toList();

  Future<List<LibraryDocument>> allDocuments() async => (await _db.select(_db.documents).get()).map(_document).toList();

  // ---------------------------------------------------------------- mapping

  static String _cleanTitle(String title, {String fallback = 'Untitled'}) {
    final t = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.isEmpty) return fallback;
    return t.length > 200 ? t.substring(0, 200) : t;
  }

  static Folder _folder(FolderRow r) => Folder(
    id: r.id,
    name: r.name,
    parentId: r.parentId,
    createdAt: DateTime.fromMillisecondsSinceEpoch(r.createdAt),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r.updatedAt),
  );

  static LibraryDocument _document(DocumentRow r) => LibraryDocument(
    id: r.id,
    title: r.title,
    kind: r.kind,
    folderId: r.folderId,
    isFavorite: r.isFavorite,
    pageCount: r.pageCount,
    excerpt: r.excerpt,
    createdAt: DateTime.fromMillisecondsSinceEpoch(r.createdAt),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r.updatedAt),
    openedAt: r.openedAt == null ? null : DateTime.fromMillisecondsSinceEpoch(r.openedAt!),
    trashedAt: r.trashedAt == null ? null : DateTime.fromMillisecondsSinceEpoch(r.trashedAt!),
  );
}
