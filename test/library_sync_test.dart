import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/library/data/library_scanner.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:path/path.dart' as p;

/// One device: its own database, the shared library folder.
class _Device {
  _Device(AppPaths paths, Directory local) : db = AppDatabase.inMemory() {
    store = DocumentStore(paths);
    search = SearchRepository(db);
    library = LibraryRepository(db, store, search);
    scanner = LibraryScanner(
      store: store,
      library: library,
      search: search,
      stampsFile: File(p.join(local.path, 'stamps.json')),
      pdfText: (_) async => '',
    );
  }

  final AppDatabase db;
  late final DocumentStore store;
  late final SearchRepository search;
  late final LibraryRepository library;
  late final LibraryScanner scanner;

  Future<String?> title(String id) async => (await library.getDocument(id))?.title;
}

void main() {
  late Directory tmp;
  late AppPaths shared;
  late _Device a, b;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_sync_test');
    shared = AppPaths(Directory(p.join(tmp.path, 'library')));
    await shared.ensureCreated();
    a = _Device(shared, await Directory(p.join(tmp.path, 'a')).create());
    b = _Device(shared, await Directory(p.join(tmp.path, 'b')).create());
  });

  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await tmp.delete(recursive: true);
  });

  Future<String> notebook(_Device d, String title, {String? folderId}) => d.library.createNotebook(
    title: title,
    folderId: folderId,
    width: 600,
    height: 800,
    background: const PageBackground(style: PaperStyle.ruled),
  );

  test('folders, documents, favourites and placement reach the other device', () async {
    final parent = await a.library.createFolder('School');
    final child = await a.library.createFolder('Physics', parentId: parent);
    final id = await notebook(a, 'Optics', folderId: child);
    await a.library.setFavorite(id, true);

    final result = await b.scanner.scan();
    expect(result.added, {id});
    final folders = {for (final f in await b.library.allFolders()) f.id: f};
    expect(folders[child]!.parentId, parent);
    expect(folders[parent]!.name, 'School');
    final doc = (await b.library.getDocument(id))!;
    expect((doc.title, doc.folderId, doc.isFavorite), ('Optics', child, true));
    expect(await b.search.bodyOf(id), isEmpty);

    expect((await b.scanner.scan()).isEmpty, isTrue, reason: 'nothing new the second time');
  });

  test('renames, trash, moves and deletions follow', () async {
    final id = await notebook(a, 'Draft');
    final folder = await a.library.createFolder('Archive');
    await b.scanner.scan();

    await a.library.renameDocument(id, 'Final');
    await a.library.moveDocuments([id], folder);
    await a.library.trashDocuments([id]);
    expect((await b.scanner.scan()).changed, {id});
    final doc = (await b.library.getDocument(id))!;
    expect((doc.title, doc.folderId, doc.trashedAt != null), ('Final', folder, true));

    await a.library.deleteFolder(folder);
    await a.library.deletePermanently([id]);
    final result = await b.scanner.scan();
    expect(result.removed, {id});
    expect(await b.library.allFolders(), isEmpty);
    expect(await b.library.allDocuments(), isEmpty);
  });

  test('a note edited elsewhere is searched and previewed with its new text', () async {
    final id = await a.library.createNote(title: 'Ideas');
    await a.store.writeNote(id, 'first thought');
    await b.scanner.scan();
    expect(await b.search.bodyOf(id), contains('first'));

    // A later write on the other device (file times have whole-second
    // resolution on some systems).
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await a.store.writeNote(id, 'a **brilliant** second thought');
    expect((await b.scanner.scan()).changed, {id});
    expect(await b.search.bodyOf(id), contains('brilliant'));
    expect((await b.library.getDocument(id))!.excerpt, contains('brilliant'));
  });

  test('a library from before sync keeps its folders and favourites', () async {
    final folder = await a.library.createFolder('Work');
    final id = await notebook(a, 'Plans', folderId: folder);
    await a.library.setFavorite(id, true);
    // As an older version left it: no folder or placement files.
    await shared.foldersDir.delete(recursive: true);
    await a.library.files.metaFile(id).delete();

    await a.library.writeAllLibraryFiles();
    await a.scanner.scan();
    final doc = (await a.library.getDocument(id))!;
    expect((doc.folderId, doc.isFavorite), (folder, true));
    expect((await a.library.allFolders()).single.name, 'Work');
  });

  test('conflict copies are ignored; a folder whose parent has not arrived waits at the top', () async {
    await shared.foldersDir.create(recursive: true);
    await File(p.join(shared.foldersDir.path, 'f1 (conflicted copy).json')).writeAsString(jsonEncode({'name': 'Dup'}));
    await File(p.join(shared.foldersDir.path, 'f2.json'))
        .writeAsString(jsonEncode({'name': 'Orphan', 'parent': 'not-here-yet', 'createdAt': 0, 'updatedAt': 0}));
    await Directory(p.join(shared.documentsDir.path, 'half-synced')).create();
    final result = await b.scanner.scan();
    expect(result.isEmpty, isTrue, reason: 'a document folder without a manifest is still arriving');
    final folders = await b.library.allFolders();
    expect(folders.map((f) => (f.name, f.parentId)), [('Orphan', null)]);
  });
}
