import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/handwriting_recognizer.dart';
import 'package:papyr/core/services/save_coordinator.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/application/notebook_session.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/search/handwriting_index.dart';
import 'package:papyr/features/search/search_repository.dart';

/// Answers with the next queued text, and records how much ink it was shown.
class _FakeRecognizer implements HandwritingRecognizer {
  final answers = <String>[];
  var calls = 0;
  var lastInkPixels = 0;

  @override
  bool get isAvailable => true;

  @override
  Future<List<RecognizedLine>> recognize(Uint8List png) async {
    calls++;
    final image = img.decodePng(png)!;
    lastInkPixels = 0;
    for (final p in image) {
      if (p.r < 128) lastInkPixels++;
    }
    final text = answers.isEmpty ? '' : answers.removeAt(0);
    return [if (text.isNotEmpty) RecognizedLine(text, const Rect.fromLTWH(0.1, 0.2, 0.5, 0.05), 0.9)];
  }
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late DocumentStore store;
  late SearchRepository search;
  late LibraryRepository repo;
  late _FakeRecognizer recognizer;
  late HandwritingIndexer indexer;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_ocr_test');
    final paths = AppPaths(tmp);
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    store = DocumentStore(paths);
    search = SearchRepository(db);
    repo = LibraryRepository(db, store, search);
    recognizer = _FakeRecognizer();
    indexer = HandwritingIndexer(
      store: store,
      library: repo,
      recognizer: recognizer,
      settleDelay: Duration.zero,
      pageGap: Duration.zero,
    );
  });

  tearDown(() async {
    indexer.dispose();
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
      handwriting: indexer,
      autosaveDelay: const Duration(milliseconds: 20),
      autosaveMaxDelay: const Duration(milliseconds: 100),
    );
    await s.open();
    return s;
  }

  Future<void> write(NotebookSession s, String pageId, double y) async {
    s.drawing.pointerDown(pageId, Offset(60, y), kind: PointerDeviceKind.mouse, time: Duration.zero);
    for (var i = 1; i <= 30; i++) {
      s.drawing.pointerMove(pageId, Offset(60 + i * 8.0, y + (i.isEven ? 6 : -6)), time: Duration(milliseconds: i * 8));
    }
    await s.drawing.pointerUp(pageId, Offset(300, y));
  }

  Future<List<String>> find(String q) async => [for (final h in await search.watch(q).first) h.entityId];

  test('handwriting becomes searchable, is cached, and follows edits', () async {
    final id = await repo.createNotebook(
      title: 'Lecture',
      width: 595,
      height: 842,
      background: const PageBackground(style: PaperStyle.ruled),
    );
    final s = await open(id);
    final page = s.pages.first.id;
    await s.loadInk(page);
    recognizer.answers.add('photosynthesis needs light');
    await write(s, page, 200);
    await s.flush();
    await indexer.idle();

    expect(recognizer.calls, 1);
    expect(recognizer.lastInkPixels, greaterThan(200), reason: 'the recogniser was shown the ink');
    expect(await find('photosynthesis'), [id]);
    final ocr = (await store.readOcr(id, page, PageOcr.fromJson))!;
    expect(ocr.lines.single.rect.left, closeTo(59.5, 0.1), reason: 'boxes are kept in page points');

    // Nothing changed: the page is not read again.
    indexer.schedule(id);
    await indexer.idle();
    expect(recognizer.calls, 1);

    // More writing: read again, search follows.
    recognizer.answers.add('chlorophyll absorbs red light');
    await write(s, page, 400);
    await s.flush();
    await indexer.idle();
    expect(recognizer.calls, 2);
    expect(await find('chlorophyll'), [id]);
    expect(await find('photosynthesis'), isEmpty, reason: 'old text of the page is replaced');

    // Turned off: handwriting leaves search, but text boxes would stay.
    indexer.enabled = false;
    await indexer.idle();
    expect(await find('chlorophyll'), isEmpty);
    indexer.enabled = true;
    await indexer.idle();
    expect(await find('chlorophyll'), [id], reason: 'cached text comes back without re-reading');
    expect(recognizer.calls, 2);
    await s.close();
  });

  test('deleting a page removes its handwriting from search', () async {
    final id = await repo.createNotebook(
      title: 'Two pages',
      width: 595,
      height: 842,
      background: const PageBackground(style: PaperStyle.blank),
    );
    final s = await open(id);
    s.insertPage(afterIndex: 0);
    final second = s.pages[1].id;
    await s.loadInk(second);
    recognizer.answers.add('quarterly budget draft');
    await write(s, second, 300);
    await s.flush();
    await indexer.idle();
    expect(await find('budget'), [id]);

    s.deletePage(1);
    await s.flush();
    await indexer.idle();
    expect(await find('budget'), isEmpty);
    expect(await store.ocrFile(id, second).exists(), isFalse);
    await s.close();
  });

  test('a notebook closed before indexing is caught up by the startup scan', () async {
    final id = await repo.createNotebook(
      title: 'Offline',
      width: 595,
      height: 842,
      background: const PageBackground(style: PaperStyle.blank),
    );
    final s = NotebookSession(
      documentId: id,
      store: store,
      library: repo,
      saves: SaveCoordinator(),
      tools: ToolSettings(),
      renderThumbnails: false,
    );
    await s.open();
    final page = s.pages.first.id;
    await s.loadInk(page);
    await write(s, page, 250);
    await s.close();
    expect(await find('invoice'), isEmpty);

    recognizer.answers.add('invoice number 4471');
    await indexer.scheduleAll();
    await indexer.idle();
    expect(await find('invoice'), [id]);
  });

  test('pages with only highlighter or no ink are not sent to the recogniser', () async {
    final id = await repo.createNotebook(
      title: 'Empty',
      width: 595,
      height: 842,
      background: const PageBackground(style: PaperStyle.blank),
    );
    indexer.schedule(id);
    await indexer.idle();
    expect(recognizer.calls, 0);
    expect(PageOcr.fromJson({'schema': 99, 'stamp': 'x'}), isNull);
  });
}
