import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/save_coordinator.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/drawing/model/page_item.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/application/notebook_session.dart';
import 'package:papyr/features/export/pdf_document_builder.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late DocumentStore store;
  late LibraryRepository repo;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_nav_test');
    final paths = AppPaths(tmp);
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    store = DocumentStore(paths);
    repo = LibraryRepository(db, store, SearchRepository(db));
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
    );
    await s.open();
    return s;
  }

  Future<String> notebook() => repo.createNotebook(
    title: 'Course',
    width: 600,
    height: 800,
    background: const PageBackground(style: PaperStyle.ruled),
  );

  test('bookmarks are named, kept in page order, saved, and not copied with a page', () async {
    final id = await notebook();
    final s = await open(id);
    s
      ..insertPage(afterIndex: 0)
      ..insertPage(afterIndex: 1);
    s.setBookmark(2, '  Week 3 ');
    s.setBookmark(0, '');
    expect([for (final b in s.bookmarks) (b.index, b.page.bookmark)], [(0, 'Page 1'), (2, 'Week 3')]);
    s.movePage(2, 1);
    expect([for (final b in s.bookmarks) b.index], [0, 1], reason: 'bookmarks travel with their page');
    await s.duplicatePage(1);
    expect(s.pages[2].bookmark, isNull);
    s.setBookmark(0, null);
    await s.close();

    final again = await open(id);
    expect([for (final b in again.bookmarks) b.page.bookmark], ['Week 3']);
    await again.close();
  });

  test('a text box links to a page; the link is undoable, saved, and survives page moves', () async {
    final id = await notebook();
    final s = await open(id);
    s.insertPage(afterIndex: 0);
    final first = s.pages[0].id, second = s.pages[1].id;
    await s.loadInk(first);
    final box = TextItem(id: 'toc', origin: const Offset(40, 40), width: 200, text: 'Chapter 2');
    s.drawing.commit(InkEdit(pageId: first, addedItems: [box]));
    s.drawing.setLink(first, 'toc', second);
    expect((s.inkFor(first)!.itemById('toc')! as TextItem).link, second);
    s.drawing.undo();
    expect((s.inkFor(first)!.itemById('toc')! as TextItem).link, isNull);
    s.drawing.redo();
    s.movePage(1, 0);
    await s.close();

    final again = await open(id);
    await again.loadInk(first);
    final link = (again.inkFor(first)!.itemById('toc')! as TextItem).link!;
    expect(again.indexOfPage(link), 0, reason: 'links point at the page, not its number');
    await again.close();
  });

  test('exported PDFs carry bookmarks as their outline and page links as links', () async {
    await pdfrxInitialize(tmpPath: (await Directory.systemTemp.createTemp('pdfrx')).path);
    PageSpec page(String id, {String? bookmark}) => PageSpec(
      id: id,
      width: 600,
      height: 800,
      background: const PageBackground(style: PaperStyle.blank),
      bookmark: bookmark,
    );
    final link = TextItem(id: 't', origin: const Offset(50, 100), width: 200, text: 'See the summary', link: 'c');
    final bytes = await PdfDocumentBuilder.build([
      ExportPage(
        spec: page('a', bookmark: 'Contents'),
        strokes: const [],
        texts: [
          ExportText(
            origin: link.origin,
            lines: link.layoutLines(),
            fontSize: link.fontSize,
            color: link.color,
            width: link.width,
            link: link.link,
          ),
        ],
      ),
      ExportPage(spec: page('b'), strokes: const []),
      ExportPage(
        spec: page('c', bookmark: 'Summary'),
        strokes: const [],
      ),
    ], title: 'Nav');
    final doc = await PdfDocument.openData(bytes);
    try {
      final outline = await doc.loadOutline();
      expect([for (final o in outline) (o.title, o.dest?.pageNumber)], [('Contents', 1), ('Summary', 3)]);
      final links = await doc.pages.first.loadLinks(enableAutoLinkDetection: false);
      expect(links.single.dest?.pageNumber, 3);
      final r = links.single.rects.single;
      expect(r.left, closeTo(50, 1));
      expect(r.top, closeTo(700, 1), reason: 'PDF y runs upwards from the bottom');
    } finally {
      await doc.dispose();
    }
  });
}
