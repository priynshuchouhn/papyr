import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/errors/app_exception.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/save_coordinator.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/drawing/model/page_item.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/application/notebook_session.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/pdf_viewer/pdf_import_service.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:pdf/pdf.dart' as pdfw;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late DocumentStore store;
  late LibraryRepository repo;
  late SearchRepository search;
  final sessions = <NotebookSession>[];

  setUpAll(() async {
    await pdfrxInitialize(tmpPath: (await Directory.systemTemp.createTemp('pdfrx')).path);
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_transfer_test');
    final paths = AppPaths(tmp);
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    store = DocumentStore(paths);
    search = SearchRepository(db);
    repo = LibraryRepository(db, store, search);
  });

  tearDown(() async {
    for (final s in sessions) {
      await s.close();
    }
    sessions.clear();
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
      autosaveDelay: const Duration(milliseconds: 20),
      autosaveMaxDelay: const Duration(milliseconds: 100),
    );
    await s.open();
    sessions.add(s);
    return s;
  }

  Future<String> notebook(String title) => repo.createNotebook(
    title: title,
    width: 600,
    height: 800,
    background: const PageBackground(style: PaperStyle.ruled),
  );

  /// A two-page PDF: an A5 page then a wide one, each with a line of text.
  Future<File> pdfFile(String name) async {
    final doc = pw.Document()
      ..addPage(pw.Page(pageFormat: pdfw.PdfPageFormat.a5, build: (_) => pw.Text('Alpha page')))
      ..addPage(pw.Page(pageFormat: const pdfw.PdfPageFormat(700, 300), build: (_) => pw.Text('Beta page')));
    final f = File('${tmp.path}/$name.pdf');
    await f.writeAsBytes(await doc.save());
    return f;
  }

  Stroke line(String id) => Stroke(
    id: id,
    tool: StrokeTool.pen,
    color: 0xFF000000,
    width: 2,
    points: Float32List.fromList([10, 10, 0.5, 200, 200, 0.5]),
  );

  /// Notebook "Source": page 2 has ink, page 3 a text box and an image.
  Future<NotebookSession> source() async {
    final s = await open(await notebook('Source'));
    s.insertPage();
    s.insertPage();
    await s.loadInk(s.pages[1].id);
    s.drawing.commit(InkEdit(pageId: s.pages[1].id, added: [line('a')]));
    final png = img.encodePng(img.Image(width: 8, height: 8));
    await s.insertImages([png], pageIndex: 2);
    await s.insertText('Harbour ferry times', pageIndex: 2);
    s.setBookmark(2, 'Ferries');
    await s.flush();
    return s;
  }

  test('copy pages to a closed notebook: ink, text, images and bookmarks come along', () async {
    final s = await source();
    final target = await notebook('Target');
    await s.sendPages([1, 2], target, move: false);
    expect(s.pages, hasLength(3), reason: 'copying leaves the source alone');

    final t = await store.readManifest(target);
    expect(t.pages, hasLength(3));
    expect(t.pages.map((p) => p.id).toSet().intersection(s.pages.map((p) => p.id).toSet()), isEmpty);
    expect(t.pages[2].bookmark, 'Ferries');
    final copy = await open(target);
    await copy.loadInk(copy.pages[1].id);
    await copy.loadInk(copy.pages[2].id);
    expect(copy.inkFor(copy.pages[1].id)!.strokes, hasLength(1));
    final items = copy.inkFor(copy.pages[2].id)!.items;
    expect(items.whereType<TextItem>().single.text, 'Harbour ferry times');
    final image = items.whereType<ImageItem>().single;
    expect(await store.assetFile(target, image.asset).exists(), isTrue);
    expect((await repo.getDocument(target))!.pageCount, 3);
    final hits = await search.watch('ferry').first;
    expect(hits.map((h) => h.entityId).toSet(), {s.documentId, target});
  });

  test('moving takes the pages out; a document keeps at least one page', () async {
    final s = await source();
    final target = await notebook('Target');
    await s.sendPages([2], target, move: true);
    expect(s.pages, hasLength(2));
    expect((await store.readManifest(target)).pages, hasLength(2));
    await expectLater(s.sendPages([0, 1], target, move: true), throwsA(isA<InvalidOperationException>()));
    expect(s.pages, hasLength(2));
  });

  test('extract pages to a new notebook in the same folder, with a thumbnail', () async {
    final s = await source();
    final id = await s.extractPages([2, 1], title: 'Ferries', move: true);
    final doc = (await repo.getDocument(id))!;
    expect([doc.title, doc.pageCount], ['Ferries', 2]);
    expect(s.pages, hasLength(1));
    final m = await store.readManifest(id);
    expect(m.pages.first.bookmark, isNull, reason: 'kept in page order: page 2 first');
    expect(m.pages.last.bookmark, 'Ferries');
    expect(await store.thumbnailFile(id).exists(), isTrue);
  });

  test('PDF pages: into an open notebook, from a PDF file, and on to another notebook', () async {
    final imported = await PdfImportService(store, repo, search).importPdf(await pdfFile('trip'));
    final s = await open(await notebook('Plans'));
    expect(s.pdf, isNull);
    final at = await s.insertPagesFrom(imported, [1]);
    expect(at, 1);
    final wide = s.pages[1];
    expect([wide.isPdf, wide.background.pdfPageIndex, wide.width, wide.height], [true, 0, 700, 300]);
    expect(s.pdf?.pageCount, 1);

    await s.insertPdf(await pdfFile('more'), afterIndex: 0);
    expect(s.pages.map((p) => p.background.pdfPageIndex), [null, 1, 2, 0]);
    expect(s.pdf?.pageCount, 3);

    // The document's PDF now has the pages in that order, text and all.
    final merged = await PdfDocument.openFile(store.sourcePdf(s.documentId).path);
    try {
      final texts = [for (final p in merged.pages) (await p.loadText())?.fullText.trim()];
      expect(texts, ['Beta page', 'Alpha page', 'Beta page']);
    } finally {
      await merged.dispose();
    }

    final other = await notebook('Other');
    await s.sendPages([3], other, move: false);
    final o = await store.readManifest(other);
    expect(o.pages.last.background.pdfPageIndex, 0);
    expect(await store.sourcePdf(other).exists(), isTrue);

    // Reopening finds everything in place.
    await s.close();
    sessions.remove(s);
    final again = await open(s.documentId);
    expect(again.pages, hasLength(4));
    expect(again.pdf?.pageCount, 3);
  });

  test('an unreadable PDF is refused before anything changes', () async {
    final s = await open(await notebook('Plans'));
    final bad = File('${tmp.path}/bad.pdf')..writeAsStringSync('not a pdf');
    await expectLater(s.insertPdf(bad), throwsA(isA<ImportValidationException>()));
    expect(s.pages, hasLength(1));
    expect(await store.sourcePdf(s.documentId).exists(), isFalse);
  });
}
