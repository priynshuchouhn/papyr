import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/filesystem/version_store.dart';
import 'package:papyr/core/models/document_kind.dart';
import 'package:papyr/core/models/document_manifest.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/save_coordinator.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/application/notebook_session.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/library/data/library_scanner.dart';
import 'package:papyr/features/notes/note_session.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:path/path.dart' as p;

Stroke _line(String id, double x) => Stroke(
  id: id,
  tool: StrokeTool.pen,
  color: 0xff000000,
  width: 2,
  points: Float32List.fromList([x, 0, .5, x + 10, 10, .5]),
);

/// File times have whole-second resolution on some file systems.
Future<void> _tick() => Future<void>.delayed(const Duration(milliseconds: 1100));

void main() {
  late Directory tmp;
  late AppDatabase db;
  late AppPaths paths;
  late DocumentStore store;
  late SearchRepository search;
  late LibraryRepository repo;
  late LibraryScanner scanner;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_conflicts_test');
    paths = AppPaths(tmp);
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    store = DocumentStore(paths);
    search = SearchRepository(db);
    repo = LibraryRepository(db, store, search);
    scanner = LibraryScanner(
      store: store,
      library: repo,
      search: search,
      stampsFile: File(p.join(tmp.path, 'stamps.json')),
      pdfText: (_) async => '',
    );
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<String> notebook(String title) => repo.createNotebook(
    title: title,
    width: 600,
    height: 800,
    background: const PageBackground(style: PaperStyle.ruled),
  );

  NotebookSession session(String id, {VersionStore? versions}) => NotebookSession(
    documentId: id,
    store: store,
    library: repo,
    saves: SaveCoordinator(),
    tools: ToolSettings(),
    renderThumbnails: false,
    versions: versions,
    autosaveDelay: const Duration(seconds: 30),
    autosaveMaxDelay: const Duration(seconds: 60),
  );

  group('conflicted copies from sync services', () {
    test('a conflicting page becomes a separate "(conflicted copy)" document', () async {
      final id = await notebook('Physics');
      final page = (await store.readManifest(id)).pages.single.id;
      // What iCloud Drive leaves when both computers saved the page.
      await store.writePage(id, page, InkCodec.toData([_line('theirs', 50)]), InkCodec.encodeData);
      final theirs = File(p.join(store.dir(id).path, 'pages', '$page 2.json'));
      await File(p.join(store.dir(id).path, 'pages', '$page.json')).copy(theirs.path);
      await store.writePage(id, page, InkCodec.toData([_line('ours', 0)]), InkCodec.encodeData);

      final result = await scanner.scan();
      expect(result.added, hasLength(1), reason: 'the conflicted copy');
      expect(await theirs.exists(), isFalse);
      final copy = result.added.single;
      final doc = (await repo.getDocument(copy))!;
      expect(doc.title, 'Physics (conflicted copy)');
      final copyPage = (await store.readManifest(copy)).pages.single.id;
      expect(copyPage, page);
      expect((await store.readPage(copy, page, InkCodec.decode))!.single.id, 'theirs');
      expect((await store.readPage(id, page, InkCodec.decode))!.single.id, 'ours');
      expect((await scanner.scan()).isEmpty, isTrue);
    });

    test('Dropbox, OneDrive and Google Drive names; minor files are just dropped', () async {
      final id = await repo.createNote(title: 'Ideas');
      await store.writeNote(id, 'ours');
      final dir = store.dir(id).path;
      await File(p.join(dir, "note (Ann's conflicted copy 2026-12-01).md")).writeAsString('from Ann');
      await File(p.join(dir, 'note-LAPTOP.md')).writeAsString('from laptop');
      await File(p.join(dir, 'meta 2.json')).writeAsString('{}');
      await File(p.join(dir, 'notes about.md')).writeAsString('not a conflict');

      final result = await scanner.scan();
      final copies = [for (final d in result.added.where((d) => d != id)) await store.readNote(d)];
      expect(copies, unorderedEquals(['from Ann', 'from laptop']));
      expect(await File(p.join(dir, 'meta 2.json')).exists(), isFalse);
      expect(await File(p.join(dir, 'notes about.md')).exists(), isTrue);
      expect(await store.readNote(id), 'ours');
    });
  });

  group('a document open here and changed on another device', () {
    test('with nothing unsaved here, it shows their changes', () async {
      final id = await notebook('Shared');
      final s = session(id);
      await s.open();
      final page = s.pages.single.id;
      await s.loadInk(page);
      expect(await s.reloadFromDisk(), isFalse, reason: 'nothing changed');

      await _tick();
      await store.writePage(id, page, InkCodec.toData([_line('theirs', 0)]), InkCodec.encodeData);
      final m = await store.readManifest(id);
      await store.writeManifest(m.copyWith(title: 'Shared (renamed there)'));

      expect(await s.reloadFromDisk(), isTrue);
      expect(s.title, 'Shared (renamed there)');
      expect(s.inkFor(page), isNull, reason: 'read again when shown');
      await s.loadInk(page);
      expect(s.inkFor(page)!.strokes.single.id, 'theirs');
      await s.close();
    });

    test('saving over their changes keeps both: new pages merge, theirs goes to Version History', () async {
      final id = await notebook('Shared');
      final versions = VersionStore(paths, store);
      final s = session(id, versions: versions);
      await s.open();
      final page = s.pages.single.id;
      await s.loadInk(page);

      // Here: a stroke, not yet saved.
      s.inkFor(page)!.apply(InkEdit(pageId: page, added: [_line('ours', 0)]));
      s.inkChanged(page);

      // There: the same page changed, a page added, the title changed.
      await _tick();
      await store.writePage(id, page, InkCodec.toData([_line('theirs', 0)]), InkCodec.encodeData);
      final m = await store.readManifest(id);
      const added = PageSpec(
        id: 'added-there',
        width: 600,
        height: 800,
        background: PageBackground(style: PaperStyle.grid),
      );
      await store.writeManifest(m.copyWith(title: 'Renamed there', pages: [...m.pages, added]));

      await s.flush();
      expect(s.mergedFromElsewhere.value, 1);
      final saved = await store.readManifest(id);
      expect(saved.pages.map((p) => p.id), [page, 'added-there']);
      expect(saved.title, 'Renamed there');
      expect((await store.readPage(id, page, InkCodec.decode))!.single.id, 'ours');
      final kept = await versions.list(id);
      expect(kept.map((v) => v.label), contains('Changes from another device'));

      // Our own save is not mistaken for theirs.
      expect(await s.changedElsewhere(), isFalse);
      await s.close();
    });

    test('merge keeps pages deleted on either side and both sides\' recordings', () {
      PageSpec page(String id) => PageSpec(
        id: id,
        width: 1,
        height: 1,
        background: const PageBackground(style: PaperStyle.blank),
      );
      DocumentManifest m(List<String> ids, {String title = 'T'}) => DocumentManifest(
        id: 'd',
        kind: DocumentKind.notebook,
        title: title,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pages: [for (final i in ids) page(i)],
      );
      final merged = NotebookSession.mergeManifests(
        base: m(['a', 'b', 'c']),
        ours: m(['a', 'c', 'x'], title: 'Ours'), // deleted b, added x
        theirs: m(['y', 'a', 'b', 'z', 'c'], title: 'Theirs'), // added y and z
      );
      expect(merged.pages.map((p) => p.id), ['y', 'a', 'z', 'c', 'x']);
      expect(merged.title, 'Ours', reason: 'renamed on both: ours');
    });

    test('a note: reload when clean; when edited on both, ours is saved and theirs kept', () async {
      final id = await repo.createNote(title: 'Ideas');
      await store.writeNote(id, 'first');
      final versions = VersionStore(paths, store);
      final s = NoteSession(
        documentId: id,
        store: store,
        library: repo,
        search: search,
        saves: SaveCoordinator(),
        versions: versions,
        autosaveDelay: const Duration(seconds: 30),
      );
      await s.open();
      await _tick();
      await store.writeNote(id, 'from the laptop');
      expect(await s.reloadFromDisk(), isTrue);
      expect(s.markdown, 'from the laptop');

      s.updateText('edited here');
      await _tick();
      await store.writeNote(id, 'edited there too');
      expect(await s.reloadFromDisk(), isFalse, reason: 'unsaved changes here are never replaced');
      await s.flush();
      expect(s.mergedFromElsewhere.value, 1);
      expect(await store.readNote(id), 'edited here');
      expect((await versions.list(id)).map((v) => v.label), contains('Changes from another device'));
      await s.close();
    });
  });
}
