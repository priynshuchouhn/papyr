import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/errors/app_exception.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/document_kind.dart';
import 'package:papyr/core/models/library_models.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/search/search_repository.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late DocumentStore store;
  late SearchRepository search;
  late LibraryRepository repo;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_test');
    final paths = AppPaths(tmp);
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    store = DocumentStore(paths);
    search = SearchRepository(db);
    repo = LibraryRepository(db, store, search);
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<String> notebook(String title, {String? folderId}) => repo.createNotebook(
    title: title,
    folderId: folderId,
    width: 595,
    height: 842,
    background: const PageBackground(style: PaperStyle.ruled),
  );

  test('creating a notebook writes a manifest and a row', () async {
    final id = await notebook('  Physics   lecture ');
    final doc = await repo.getDocument(id);
    expect(doc!.title, 'Physics lecture');
    expect(doc.kind, DocumentKind.notebook);
    expect(doc.pageCount, 1);
    final manifest = await store.readManifest(id);
    expect(manifest.pages.single.background.style, PaperStyle.ruled);
  });

  test('rename updates row, manifest and search index', () async {
    final id = await notebook('Draft');
    await repo.renameDocument(id, 'Thermodynamics');
    expect((await store.readManifest(id)).title, 'Thermodynamics');
    final hits = await search.watch('thermo').first;
    expect(hits.map((h) => h.entityId), [id]);
  });

  test('Recents lists opened documents by last open, independent of saves', () async {
    final a = await notebook('A');
    final b = await repo.createNote(title: 'B');
    await notebook('Unopened');
    final recent = repo.watchDocuments(const SectionScope(LibrarySection.recents), sort: DocumentSort.title);
    expect(await recent.first, isEmpty);
    await repo.markOpened(a);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repo.markOpened(b);
    await repo.recordSave(a);
    expect((await recent.first).map((d) => d.id), [b, a]);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repo.markOpened(a);
    expect((await recent.first).map((d) => d.id), [a, b]);
  });

  test('scopes: favorites, folders, trash, kind filter', () async {
    final folder = await repo.createFolder('School');
    final a = await notebook('A', folderId: folder);
    final b = await notebook('B');
    final c = await repo.createNote(title: 'C');
    await repo.setFavorite(b, true);
    await repo.trashDocuments([c]);

    List<String> ids(List<LibraryDocument> docs) => docs.map((d) => d.id).toList();
    expect(ids(await repo.watchDocuments(FolderScope(folder)).first), [a]);
    expect(ids(await repo.watchDocuments(const SectionScope(LibrarySection.favorites)).first), [b]);
    expect(ids(await repo.watchDocuments(const SectionScope(LibrarySection.trash)).first), [c]);
    expect(
      (await repo.watchDocuments(const SectionScope(LibrarySection.all), sort: DocumentSort.title).first).map(
        (d) => d.title,
      ),
      ['A', 'B'],
    );
    expect(await repo.watchDocuments(const SectionScope(LibrarySection.all), filter: KindFilter.notes).first, isEmpty);

    await repo.restoreDocuments([c]);
    expect(ids(await repo.watchDocuments(const SectionScope(LibrarySection.all), filter: KindFilter.notes).first), [c]);
  });

  test('deleting a folder trashes its documents recursively', () async {
    final parent = await repo.createFolder('Parent');
    final child = await repo.createFolder('Child', parentId: parent);
    final doc = await notebook('Inside', folderId: child);
    final moved = await repo.deleteFolder(parent);
    expect(moved, 1);
    expect(await repo.allFolders(), isEmpty);
    final trashed = await repo.getDocument(doc);
    expect(trashed!.isTrashed, isTrue);
    expect(trashed.folderId, isNull);
  });

  test('folder cycles are rejected', () async {
    final a = await repo.createFolder('A');
    final b = await repo.createFolder('B', parentId: a);
    expect(() => repo.moveFolder(a, b), throwsA(isA<InvalidOperationException>()));
  });

  test('permanent delete removes files and index entries', () async {
    final id = await notebook('Gone');
    await repo.trashDocuments([id]);
    expect(await repo.emptyTrash(), 1);
    expect(await store.exists(id), isFalse);
    expect(await search.watch('gone').first, isEmpty);
  });

  test('search covers note bodies and folders and excludes trash', () async {
    final note = await repo.createNote(title: 'Groceries');
    await search.indexDocument(note, title: 'Groceries', body: 'Buy café au lait and bread');
    await repo.createFolder('Café projects');
    final hits = await search.watch('cafe').first;
    expect(hits.map((h) => h.type).toSet(), {SearchEntityType.document, SearchEntityType.folder});
    await repo.trashDocuments([note]);
    expect((await search.watch('bread').first), isEmpty);
  });

  test('match query builder escapes FTS syntax', () {
    expect(SearchRepository.buildMatchQuery('  '), isNull);
    expect(SearchRepository.buildMatchQuery('a "b" OR c*'), '"a"* "b"* "OR"* "c"*');
  });
}
