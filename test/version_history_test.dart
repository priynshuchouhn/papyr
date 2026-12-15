import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/filesystem/version_store.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/save_coordinator.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/drawing/model/page_item.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/application/notebook_session.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/notes/note_session.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:papyr/features/versions/version_history_dialog.dart';
import 'package:papyr/features/versions/version_service.dart';

void main() {
  late Directory tmp;
  late AppPaths paths;
  late AppDatabase db;
  late DocumentStore store;
  late SearchRepository search;
  late LibraryRepository repo;
  late VersionStore versions;
  late VersionService service;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_versions_test');
    paths = AppPaths(tmp);
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    store = DocumentStore(paths);
    search = SearchRepository(db);
    repo = LibraryRepository(db, store, search);
    versions = VersionStore(paths, store);
    service = VersionService(store: store, versions: versions, library: repo, search: search);
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<NotebookSession> open(String id) async {
    final s = NotebookSession(
      documentId: id,
      store: store,
      library: repo,
      saves: SaveCoordinator(),
      tools: ToolSettings(),
      renderThumbnails: false,
      versions: versions,
      autosaveDelay: const Duration(milliseconds: 10),
      autosaveMaxDelay: const Duration(milliseconds: 50),
    );
    await s.open();
    return s;
  }

  Future<String> notebook() => repo.createNotebook(
    title: 'Physics',
    width: 600,
    height: 800,
    background: const PageBackground(style: PaperStyle.blank),
  );

  TextItem box(String id, String text) => TextItem(id: id, origin: const Offset(40, 40), width: 300, text: text);

  Uint8List png() {
    final image = img.Image(width: 8, height: 8)..clear(img.ColorRgb8(20, 90, 200));
    return Uint8List.fromList(img.encodePng(image));
  }

  test('a visit keeps the opening state and the closing state; unchanged visits add nothing', () async {
    final id = await notebook();
    var s = await open(id);
    final page = s.pages.first.id;
    await s.loadInk(page);
    s.drawing.commit(InkEdit(pageId: page, addedItems: [box('a', 'Newton')]));
    await s.flush();
    s.drawing.commit(InkEdit(pageId: page, addedItems: [box('b', 'Kepler')]));
    await s.close();
    final list = await versions.list(id);
    expect(list, hasLength(2), reason: 'as opened (empty) and as closed');
    expect(list.every((v) => v.isAutomatic), isTrue);

    s = await open(id);
    await s.close();
    expect(await versions.list(id), hasLength(2), reason: 'nothing saved, no version');

    s = await open(id);
    await s.saveVersion('Final draft');
    await s.saveVersion('Final draft again');
    await s.close();
    final named = await versions.list(id);
    expect([for (final v in named.take(2)) v.label], ['Final draft again', 'Final draft']);
  });

  test('restore brings content back, keeps the title, and can itself be undone', () async {
    final id = await notebook();
    var s = await open(id);
    final page = s.pages.first.id;
    await s.loadInk(page);
    final pic = (await s.insertImages([png()], pageIndex: 0)).single;
    s.drawing.commit(InkEdit(pageId: page, addedItems: [box('a', 'thermodynamics')]));
    await s.saveVersion('Lecture 1');
    // Later: page added, image and text removed, renamed.
    s.insertPage(afterIndex: 0);
    s.drawing.commit(
      InkEdit(
        pageId: page,
        removedItems: [for (final i in s.inkFor(page)!.items) RemovedItem(s.inkFor(page)!.indexOfItem(i.id), i)]
            .reversed
            .toList(),
      ),
    );
    await s.rename('Physics 101');
    await s.close();
    expect(await store.assetFile(id, pic.asset).exists(), isFalse, reason: 'unused image cleaned up on close');
    expect(await search.watch('thermodynamics').first, isEmpty);

    final lecture = (await versions.list(id)).firstWhere((v) => v.label == 'Lecture 1');
    await service.restore(id, lecture.id);

    s = await open(id);
    expect(s.title, 'Physics 101');
    expect(s.pages, hasLength(1));
    await s.loadInk(s.pages.first.id);
    final items = s.inkFor(s.pages.first.id)!.items;
    expect(items.whereType<TextItem>().single.text, 'thermodynamics');
    expect(await store.assetFile(id, pic.asset).exists(), isTrue, reason: 'the image came back');
    expect([for (final h in await search.watch('thermodynamics').first) h.entityId], [id]);
    await s.close();

    final before = (await versions.list(id)).firstWhere((v) => v.label == VersionService.beforeRestoreLabel);
    expect(before.pageCount, 2, reason: 'what was there before the restore is kept');
  });

  test('restore as a copy makes a new document and leaves the original alone', () async {
    final id = await notebook();
    final s = await open(id);
    final page = s.pages.first.id;
    await s.loadInk(page);
    s.drawing.commit(InkEdit(pageId: page, addedItems: [box('a', 'optics')]));
    await s.saveVersion('v1');
    s.drawing.commit(InkEdit(pageId: page, removedItems: [RemovedItem(0, s.inkFor(page)!.items.single)]));
    await s.close();

    final v1 = (await versions.list(id)).firstWhere((v) => v.label == 'v1');
    final copyId = await service.restoreAsCopy(id, v1.id, versionDate: DateTime(2026, 12, 1, 9, 5));
    final copy = (await repo.getDocument(copyId))!;
    expect(copy.title, 'Physics (2026-12-01 09.05)');
    expect([for (final h in await search.watch('optics').first) h.entityId], [copyId]);
    final again = await open(id);
    await again.loadInk(again.pages.first.id);
    expect(again.inkFor(again.pages.first.id)!.items, isEmpty);
    await again.close();
  });

  test('notes are versioned and restored too', () async {
    final id = await repo.createNote(title: 'Ideas');
    NoteSession note() => NoteSession(
      documentId: id,
      store: store,
      library: repo,
      search: search,
      saves: SaveCoordinator(),
      versions: versions,
    );
    var n = note();
    await n.open();
    n.updateText('# Plan\nfirst idea');
    await n.close();
    n = note();
    await n.open();
    n.updateText('# Plan\nsecond idea');
    await n.close();
    final first = (await versions.list(id)).last;
    await service.restore(id, first.id);
    expect(await store.readNote(id), isEmpty, reason: 'the oldest version is the note as created');
    final withFirst = (await versions.list(id)).firstWhere((v) => v.isAutomatic && v.id != first.id);
    await service.restore(id, withFirst.id);
    expect(await store.readNote(id), contains('idea'));
  });

  test('old automatic versions are thinned out; named ones stay; deleting the document deletes them', () async {
    final id = await notebook();
    var now = DateTime(2026, 12, 15, 12);
    final timed = VersionStore(paths, store, clock: () => now);
    final page = (await store.readManifest(id)).pages.first.id;
    var n = 0;
    Future<void> version(DateTime at, {String? label}) async {
      now = at;
      // A change on disk, so each automatic version differs from the last.
      await store.writePageJson(id, page, {'schema': 1, 'strokes': <Object>[], 'n': n++});
      await timed.snapshot(id, label: label);
    }

    await version(DateTime(2026, 10, 1, 9), label: 'Term start'); // named: kept forever
    await version(DateTime(2026, 10, 2, 9)); // over 30 days old: dropped
    await version(DateTime(2026, 12, 10, 9)); // same day as the next: only the later one stays
    await version(DateTime(2026, 12, 10, 17));
    await version(DateTime(2026, 12, 15, 10)); // within a day: all kept
    await version(DateTime(2026, 12, 15, 11));
    await version(DateTime(2026, 12, 15, 12));
    final kept = [for (final v in await timed.list(id)) (v.createdAt, v.label)];
    expect(kept, [
      (DateTime(2026, 12, 15, 12), null),
      (DateTime(2026, 12, 15, 11), null),
      (DateTime(2026, 12, 15, 10), null),
      (DateTime(2026, 12, 10, 17), null),
      (DateTime(2026, 10, 1, 9), 'Term start'),
    ]);

    await store.deleteDocument(id);
    expect(await Directory('${paths.versionsDir.path}/$id').exists(), isFalse);
  });

  test('times read naturally', () {
    final now = DateTime(2026, 12, 15, 18);
    expect(describeTime(DateTime(2026, 12, 15, 9, 5), now: now), 'Today, 09:05');
    expect(describeTime(DateTime(2026, 12, 14, 23, 59), now: now), 'Yesterday, 23:59');
    expect(describeTime(DateTime(2026, 3, 2, 7, 30), now: now), '2 Mar 2026, 07:30');
  });
}
