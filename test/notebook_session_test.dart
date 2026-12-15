import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/errors/app_exception.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/models/save_status.dart';
import 'package:papyr/core/services/save_coordinator.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/application/notebook_session.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/notes/note_session.dart';
import 'package:papyr/features/search/search_repository.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late DocumentStore store;
  late SearchRepository search;
  late LibraryRepository repo;
  late SaveCoordinator saves;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_session_test');
    final paths = AppPaths(tmp);
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    store = DocumentStore(paths);
    search = SearchRepository(db);
    repo = LibraryRepository(db, store, search);
    saves = SaveCoordinator();
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<String> notebook() => repo.createNotebook(
    title: 'Session',
    width: 600,
    height: 800,
    background: const PageBackground(style: PaperStyle.grid),
  );

  Future<NotebookSession> open(String id) async {
    final s = NotebookSession(
      documentId: id,
      store: store,
      library: repo,
      saves: saves,
      tools: ToolSettings(),
      renderThumbnails: false,
      autosaveDelay: const Duration(milliseconds: 20),
      autosaveMaxDelay: const Duration(milliseconds: 100),
    );
    await s.open();
    expect(s.loadError, isNull);
    return s;
  }

  Future<void> drawLine(NotebookSession s, String pageId, double y) async {
    s.drawing.pointerDown(pageId, Offset(10, y), kind: PointerDeviceKind.mouse, time: Duration.zero);
    for (var i = 1; i <= 20; i++) {
      s.drawing.pointerMove(pageId, Offset(10 + i * 10.0, y), time: Duration(milliseconds: i * 8));
    }
    await s.drawing.pointerUp(pageId, Offset(210, y));
  }

  test('ink survives close and reopen', () async {
    final id = await notebook();
    final s = await open(id);
    final page = s.pages.first.id;
    await s.loadInk(page);
    await drawLine(s, page, 100);
    await drawLine(s, page, 200);
    expect(s.hasUnsavedChanges, isTrue);
    await s.close();

    final again = await open(id);
    await again.loadInk(page);
    expect(again.inkFor(page)!.strokes, hasLength(2));
    expect((await repo.getDocument(id))!.pageCount, 1);
    await again.close();
  });

  test('autosave flushes without an explicit save', () async {
    final id = await notebook();
    final s = await open(id);
    final page = s.pages.first.id;
    await s.loadInk(page);
    await drawLine(s, page, 50);
    expect(s.saveStatus.value, SaveStatus.pending);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(s.saveStatus.value, SaveStatus.saved);
    expect(await store.pageFile(id, page).exists(), isTrue);
    await s.close();
  });

  test('page operations persist in order and remove deleted files', () async {
    final id = await notebook();
    final s = await open(id);
    final first = s.pages.first.id;
    await s.loadInk(first);
    await drawLine(s, first, 100);

    final second = s.insertPage();
    final copy = await s.duplicatePage(0); // inserted at index 1
    expect(s.pages.map((p) => p.id), [first, copy, second]);
    s.movePage(2, 0);
    expect(s.pages.map((p) => p.id), [second, first, copy]);
    s.setPaper(PaperStyle.dotted, index: 0);
    await s.flush();
    expect(await store.pageFile(id, copy).exists(), isTrue);

    s.deletePage(2);
    await s.close();
    expect(await store.pageFile(id, copy).exists(), isFalse);

    final again = await open(id);
    expect(again.pages.map((p) => p.id), [second, first]);
    expect(again.pages.first.background.style, PaperStyle.dotted);
    expect(again.pages.last.background.style, PaperStyle.grid);
    await again.loadInk(first);
    expect(again.inkFor(first)!.strokes, hasLength(1));
    expect((await repo.getDocument(id))!.pageCount, 2);
    await again.close();
  });

  test('duplicated ink gets fresh stroke ids', () async {
    final id = await notebook();
    final s = await open(id);
    final first = s.pages.first.id;
    await s.loadInk(first);
    await drawLine(s, first, 100);
    final copy = await s.duplicatePage(0);
    final a = s.inkFor(first)!.strokes.single.id;
    final b = s.inkFor(copy)!.strokes.single.id;
    expect(a, isNot(b));
    await s.close();
  });

  test('the last page cannot be deleted', () async {
    final s = await open(await notebook());
    expect(() => s.deletePage(0), throwsA(isA<InvalidOperationException>()));
    await s.close();
  });

  test('a corrupt page file loads as empty and is set aside', () async {
    final id = await notebook();
    final s = await open(id);
    final page = s.pages.first.id;
    await s.close();
    final file = store.pageFile(id, page);
    await file.parent.create(recursive: true);
    await file.writeAsString('{not json');

    final again = await open(id);
    await again.loadInk(page);
    expect(again.inkFor(page)!.strokes, isEmpty);
    final siblings = store.pageFile(id, page).parent.listSync().map((e) => e.path);
    expect(siblings.any((p) => p.contains('.corrupt-')), isTrue);
    await again.close();
  });

  test('rename updates the manifest and the library row', () async {
    final id = await notebook();
    final s = await open(id);
    await s.rename('  Organic Chemistry ');
    await s.close();
    expect((await store.readManifest(id)).title, 'Organic Chemistry');
    expect((await repo.getDocument(id))!.title, 'Organic Chemistry');
  });

  test('save coordinator flushes every open session', () async {
    final id = await notebook();
    final s = NotebookSession(
      documentId: id,
      store: store,
      library: repo,
      saves: saves,
      tools: ToolSettings(),
      renderThumbnails: false,
      autosaveDelay: const Duration(hours: 1),
      autosaveMaxDelay: const Duration(hours: 1),
    );
    await s.open();
    final page = s.pages.first.id;
    await s.loadInk(page);
    await drawLine(s, page, 100);
    expect(await store.pageFile(id, page).exists(), isFalse);
    await saves.flushAll();
    expect(await store.pageFile(id, page).exists(), isTrue);
    await s.close();
  });

  group('NoteSession', () {
    Future<NoteSession> openNote(String id) async {
      final n = NoteSession(
        documentId: id,
        store: store,
        library: repo,
        search: search,
        saves: saves,
        autosaveDelay: const Duration(milliseconds: 20),
      );
      await n.open();
      return n;
    }

    test('text is saved, indexed and excerpted', () async {
      final id = await repo.createNote(title: 'Recipes');
      final n = await openNote(id);
      n.updateText('# Bread\n\n- 500g **flour**\n- water');
      await n.close();

      expect(await store.readNote(id), contains('**flour**'));
      final hits = await search.watch('flour').first;
      expect(hits.map((h) => h.entityId), [id]);
      expect((await repo.getDocument(id))!.excerpt, contains('500g flour'));

      final again = await openNote(id);
      expect(again.markdown, startsWith('# Bread'));
      await again.close();
    });
  });
}
