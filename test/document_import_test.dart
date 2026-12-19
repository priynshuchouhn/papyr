import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/errors/app_exception.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/document_kind.dart';
import 'package:papyr/core/services/save_coordinator.dart';
import 'package:papyr/features/drawing/model/page_item.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/library/data/document_importer.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late AppDatabase db;
  late DocumentStore store;
  late LibraryRepository repo;
  late SearchRepository search;
  late DocumentImporter importer;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_import_test');
    final paths = AppPaths(Directory(p.join(tmp.path, 'data')));
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    store = DocumentStore(paths);
    search = SearchRepository(db);
    repo = LibraryRepository(db, store, search);
    importer = DocumentImporter(
      store: store,
      library: repo,
      search: search,
      saves: SaveCoordinator(),
      tools: ToolSettings(),
    );
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<File> file(String name, List<int> bytes) async {
    final f = File(p.join(tmp.path, name));
    await f.writeAsBytes(bytes);
    return f;
  }

  test('file kinds by extension', () {
    expect(DocumentImporter.kindOf('/a/b.PDF'), ImportKind.pdf);
    expect(DocumentImporter.kindOf('scan.jpeg'), ImportKind.image);
    expect(DocumentImporter.kindOf('notes.md'), ImportKind.text);
    expect(DocumentImporter.kindOf('list.txt'), ImportKind.text);
    expect(DocumentImporter.kindOf('song.mp3'), isNull);
  });

  test('a first-line heading becomes the title', () {
    expect(DocumentImporter.splitTitle('﻿# Trip plan\r\n\r\n- passport\r\n', fallback: 'x'), (
      'Trip plan',
      '- passport\n',
    ));
    expect(DocumentImporter.splitTitle('## Sub\nbody', fallback: 'file name'), ('file name', '## Sub\nbody'));
  });

  test('Markdown and text files become searchable notes', () async {
    final md = await file('ignored.md', '# Lab notes\n\nTitration of **acetic** acid\n'.codeUnits);
    final id = await importer.importText(md);
    final manifest = await store.readManifest(id);
    expect(manifest.kind, DocumentKind.note);
    expect(manifest.title, 'Lab notes');
    expect(await store.readNote(id), 'Titration of **acetic** acid\n');
    expect(await search.bodyOf(id), contains('acetic'));
    // The home screen shows the opening lines straight away.
    expect((await repo.getDocument(id))!.excerpt, contains('Titration of acetic acid'));

    final txt = await file('Shopping.txt', 'eggs\nmilk'.codeUnits);
    final t = await store.readManifest(await importer.importText(txt));
    expect(t.title, 'Shopping');
  });

  test('pictures become a notebook, one page each, shaped like the picture', () async {
    final wide = await file('wide.png', img.encodePng(img.Image(width: 400, height: 200)));
    final tall = await file('tall.jpg', img.encodeJpg(img.Image(width: 300, height: 600)));
    final id = await importer.importImages([wide, tall]);
    final manifest = await store.readManifest(id);
    expect(manifest.kind, DocumentKind.notebook);
    expect(manifest.title, 'Pictures');
    expect([for (final s in manifest.pages) (s.width, s.height)], [(842.0, 421.0), (421.0, 842.0)]);
    for (final spec in manifest.pages) {
      final items = await store.readItems(id, spec.id, ItemCodec.decode);
      final image = items!.single as ImageItem;
      expect(image.rect, Offset.zero & Size(spec.width, spec.height));
      expect(await store.assetFile(id, image.asset).exists(), isTrue);
    }
    expect(await store.thumbnailFile(id).exists(), isTrue);
  });

  test('a file that is not a picture leaves no notebook behind', () async {
    final bad = await file('fake.png', 'not an image'.codeUnits);
    await expectLater(importer.importImages([bad]), throwsA(isA<AppException>()));
    expect(await repo.allDocuments(), isEmpty);
  });
}
