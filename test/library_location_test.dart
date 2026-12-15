import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/folder_access.dart';
import 'package:papyr/features/library/data/library_location.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/library/data/library_scanner.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:papyr/features/settings/settings_repository.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late AppDatabase db;
  late AppPaths local;
  late LibraryRepository repo;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_location_test');
    local = AppPaths(Directory(p.join(tmp.path, 'support')));
    await local.ensureCreated();
    db = AppDatabase.inMemory();
    repo = LibraryRepository(db, DocumentStore(local), SearchRepository(db));
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<String> notebook(String title, {String? folderId}) => repo.createNotebook(
    title: title,
    folderId: folderId,
    width: 600,
    height: 800,
    background: const PageBackground(style: PaperStyle.ruled),
  );

  test('a picked folder gets a "Papyr Library" inside it, unless it already is a library', () async {
    final picked = await Directory(p.join(tmp.path, 'Dropbox')).create();
    final target = await LibraryLocation.inspect(picked.path);
    expect(p.basename(target.dir.path), LibraryLocation.folderName);
    expect(target.hasLibrary, isFalse);

    await LibraryLocation.copyLibrary(local, target.dir);
    final again = await LibraryLocation.inspect(target.dir.path);
    expect(again.dir.path, target.dir.path, reason: 'picking the library folder itself uses it');
    expect((await LibraryLocation.inspect(picked.path)).hasLibrary, isTrue);
  });

  test('moving copies every document and folder, then the old copies can go', () async {
    final folder = await repo.createFolder('Work');
    final a = await notebook('Plans', folderId: folder);
    final b = await repo.createNote(title: 'Ideas');
    await repo.setFavorite(b, true);
    final dest = Directory(p.join(tmp.path, 'iCloud', LibraryLocation.folderName));

    final progress = <int>[];
    final copied = await LibraryLocation.copyLibrary(local, dest, onProgress: (done, _) => progress.add(done));
    expect(copied, {a, b});
    expect(progress.last, 2);
    expect(await LibraryLocation.countDocuments(dest), 2);
    expect(dest.listSync().map((e) => p.basename(e.path)), contains(LibraryLocation.markerName));
    expect(dest.listSync(recursive: true).where((e) => e.path.contains('.part-')), isEmpty);

    await LibraryLocation.removeCopied(local, copied);
    expect(await LibraryLocation.countDocuments(local.libraryRoot), 0);

    // A fresh device opening the folder sees everything as it was.
    final other = AppDatabase.inMemory();
    addTearDown(other.close);
    final moved = local.withLibrary(dest);
    final otherRepo = LibraryRepository(other, DocumentStore(moved), SearchRepository(other));
    await LibraryScanner(
      store: DocumentStore(moved),
      library: otherRepo,
      search: SearchRepository(other),
      stampsFile: File(p.join(tmp.path, 'stamps.json')),
      pdfText: (_) async => '',
    ).scan();
    expect((await otherRepo.getDocument(a))!.folderId, folder);
    expect((await otherRepo.getDocument(b))!.isFavorite, isTrue);
  });

  test('a document the folder already has is kept; a later change of ours goes beside it', () async {
    final id = await notebook('Shared');
    final dest = Directory(p.join(tmp.path, 'lib'));
    await LibraryLocation.copyLibrary(local, dest);

    // Unchanged here: nothing new is added.
    expect(await LibraryLocation.copyLibrary(local, dest), {id});
    expect(await LibraryLocation.countDocuments(dest), 1);

    // Changed here later than there: both are kept.
    final manifest = File(p.join(local.documentDir(id).path, 'document.json'));
    final json = jsonDecode(await manifest.readAsString()) as Map<String, Object?>;
    json['updatedAt'] = DateTime.now().add(const Duration(hours: 1)).toUtc().toIso8601String();
    await manifest.writeAsString(jsonEncode(json));
    await LibraryLocation.copyLibrary(local, dest);
    expect(await LibraryLocation.countDocuments(dest), 2);
    final titles = [
      for (final d in Directory(p.join(dest.path, 'documents')).listSync())
        (jsonDecode(File(p.join(d.path, 'document.json')).readAsStringSync()) as Map)['title'],
    ];
    expect(titles, unorderedEquals(['Shared', 'Shared (this device)']));
  });

  test('the chosen folder is remembered, and reported missing when it is gone', () async {
    final location = LibraryLocation(SettingsRepository(db), const PlainFolderAccess());
    expect((await location.resolve()).dir, isNull);

    final dir = await Directory(p.join(tmp.path, 'Sync', LibraryLocation.folderName)).create(recursive: true);
    await location.choose(dir);
    expect((await location.resolve()).dir!.path, dir.path);

    await dir.delete();
    final gone = await location.resolve();
    expect((gone.dir, gone.missing), (null, true));
    expect(await location.displayPath(), dir.path);

    await location.useDefault();
    expect((await location.resolve()).missing, isFalse);
  });
}
