import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart' show MaterialApp, Scaffold, TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:papyr/app/theme/app_theme.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/errors/app_exception.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/save_coordinator.dart';
import 'package:papyr/features/drawing/controller/drawing_controller.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/drawing/model/page_ink.dart';
import 'package:papyr/features/drawing/model/page_item.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/application/notebook_session.dart';
import 'package:papyr/features/editor/presentation/page_items_layer.dart';
import 'package:papyr/features/export/pdf_document_builder.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:pdfrx/pdfrx.dart';

class _Store implements InkStore {
  final pages = {'p1': PageInk('p1')};
  @override
  PageInk? inkFor(String pageId) => pages[pageId];
  @override
  void inkChanged(String pageId) {}
}

TextItem text(String id, String value, {Offset at = const Offset(50, 50), double width = 200}) =>
    TextItem(id: id, origin: at, width: width, text: value);

ImageItem picture(String id, Rect rect) => ImageItem(id: id, asset: 'a1b2-10.png', rect: rect);

Uint8List png(int w, int h, {bool alpha = false}) {
  final image = img.Image(width: w, height: h, numChannels: alpha ? 4 : 3);
  img.fill(image, color: alpha ? img.ColorRgba8(30, 120, 200, 128) : img.ColorRgb8(30, 120, 200));
  return img.encodePng(image);
}

void main() {
  group('model', () {
    test('items round trip and bad entries are dropped', () {
      final items = <PageItem>[
        picture('i', const Rect.fromLTWH(10.123, 20, 300, 150)),
        TextItem(
          id: 't',
          origin: const Offset(5, 6),
          width: 120,
          text: 'Hello\nworld',
          fontSize: 24,
          color: 0xFFE03131,
        ),
      ];
      final back = ItemCodec.decode(ItemCodec.encode(items));
      expect(back, hasLength(2));
      expect((back[0] as ImageItem).rect.left, closeTo(10.12, 1e-9));
      final t = back[1] as TextItem;
      expect([t.text, t.fontSize, t.color, t.width], ['Hello\nworld', 24, 0xFFE03131, 120]);

      final decoded = ItemCodec.decode({
        'schema': 1,
        'items': [
          {
            'type': 'image',
            'id': 'x',
            'asset': '../../etc/passwd',
            'rect': [0, 0, 10, 10],
          },
          {'type': 'mystery', 'id': 'y'},
          ...ItemCodec.encode([text('ok', 'fine')])['items'] as List,
        ],
      });
      expect(decoded.map((i) => i.id), ['ok'], reason: 'path-like asset names and unknown types are refused');
      expect(() => ItemCodec.decode({'schema': 99, 'items': <Object>[]}), throwsFormatException);
      expect(ItemCodec.textOf(ItemCodec.encode(items)), 'Hello\nworld');
      expect(ItemCodec.assetsOf(ItemCodec.encode(items)), ['a1b2-10.png']);
    });

    test('edits apply and revert items in place, counted apart from strokes', () {
      final ink = PageInk('p', [], [text('a', 'one'), text('b', 'two'), text('c', 'three')]);
      final edit = InkEdit(pageId: 'p', removedItems: [RemovedItem(1, ink.items[1])], addedItems: [text('b2', 'TWO')]);
      ink.apply(edit);
      expect(ink.items.map((i) => i.id), ['a', 'c', 'b2']);
      expect([ink.itemsVersion, ink.strokesVersion], [1, 0]);
      ink.revert(edit);
      expect(ink.items.map((i) => i.id), ['a', 'b', 'c'], reason: 'z-order restored');
      expect(ink.lastAppended, isEmpty, reason: 'ink layer has nothing to repaint');
    });

    test('text boxes lay out lines the way the screen wraps them', () {
      final t = TextItem(id: 't', origin: Offset.zero, width: 80, text: 'one two three four\n\nlast');
      final lines = t.layoutLines();
      expect(lines.length, greaterThan(3));
      expect(lines.map((l) => l.text).join(' ').replaceAll(RegExp(' +'), ' '), 'one two three four last');
      expect(lines.last.text, 'last');
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].baseline, closeTo(lines[i - 1].baseline + 16 * TextItem.lineHeight, 0.5));
      }
      expect(t.height, closeTo(lines.length * 16 * TextItem.lineHeight, lines.length * 0.5));
    });
  });

  group('controller', () {
    late _Store store;
    late ToolSettings settings;
    late DrawingController d;
    var clock = Duration.zero;

    setUp(() {
      store = _Store();
      settings = ToolSettings();
      d = DrawingController(store: store, settings: settings);
      clock = Duration.zero;
    });

    void tap(Offset at) {
      clock += const Duration(seconds: 1);
      d.pointerDown('p1', at, kind: PointerDeviceKind.mouse, time: clock, pageSize: const Size(600, 800));
      d.pointerUp('p1', at);
    }

    void drag(Offset from, Offset to) {
      clock += const Duration(seconds: 1);
      d.pointerDown('p1', from, kind: PointerDeviceKind.mouse, time: clock, pageSize: const Size(600, 800));
      for (var i = 1; i <= 10; i++) {
        d.pointerMove('p1', Offset.lerp(from, to, i / 10)!, time: clock + Duration(milliseconds: i * 10));
      }
      d.pointerUp('p1', to);
    }

    PageInk ink() => store.pages['p1']!;

    testWidgets('drag and delete a new text box at double zoom, then undo', (tester) async {
      settings.tool = ToolKind.text;
      tap(const Offset(100, 100));
      final start = d.editing!.item.origin;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: TextBoxEditor(controller: d, pageId: 'p1', zoom: 2, canvasSize: const Size(800, 600)),
          ),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.drag(find.byTooltip('Drag to move text'), const Offset(40, 60));
      await tester.pump();
      expect(d.editing!.item.origin, start + const Offset(20, 30));
      await tester.tap(find.byTooltip('Delete text box'));
      await tester.pump();
      expect(d.editing, isNull);
      expect(ink().items, isEmpty);
      d.undo();
      final restored = ink().items.single as TextItem;
      expect(restored.text, 'Hello');
      expect(restored.origin, start + const Offset(20, 30));
    });

    test('text tool: type, commit, edit, empty deletes, undo brings it back', () {
      settings.tool = ToolKind.text;
      tap(const Offset(100, 100));
      expect(d.editing, isNotNull);
      expect(ink().items, isEmpty, reason: 'nothing is added until typing ends');
      d.updateEditingText('Meeting notes');
      tap(const Offset(400, 600)); // click elsewhere: commit, start another box
      expect(ink().items.single, isA<TextItem>().having((t) => t.text, 'text', 'Meeting notes'));
      d.finishTextEdit(); // the second, empty box is discarded
      expect(ink().items, hasLength(1));

      tap(ink().items.single.bounds.center); // text tool on a box edits it
      expect(d.editing!.isNew, isFalse);
      d
        ..updateEditingText('Meeting notes, revised')
        ..finishTextEdit();
      expect((ink().items.single as TextItem).text, 'Meeting notes, revised');

      tap(ink().items.single.bounds.center);
      d
        ..updateEditingText('   ')
        ..finishTextEdit();
      expect(ink().items, isEmpty);
      d.undo();
      expect((ink().items.single as TextItem).text, 'Meeting notes, revised');
      d.undo();
      expect((ink().items.single as TextItem).text, 'Meeting notes');
      d.undo();
      expect(ink().items, isEmpty);
    });

    test('text style applies to the box being edited and to new boxes', () {
      settings.tool = ToolKind.text;
      tap(const Offset(100, 100));
      d
        ..setTextStyle(fontSize: 36, color: 0xFFE03131)
        ..updateEditingText('Big')
        ..finishTextEdit();
      final t = ink().items.single as TextItem;
      expect([t.fontSize, t.color], [36, 0xFFE03131]);
      expect([settings.textFontSize, settings.textColor], [36, 0xFFE03131]);
    });

    test('select tool drags an item; one undo step puts it back', () {
      d.commit(InkEdit(pageId: 'p1', addedItems: [picture('img', const Rect.fromLTWH(100, 100, 200, 100))]));
      settings.tool = ToolKind.select;
      drag(const Offset(150, 150), const Offset(250, 200));
      expect((ink().items.single as ImageItem).rect, const Rect.fromLTWH(200, 150, 200, 100));
      expect(d.selection!.itemIds, {'img'});
      d.undo();
      expect((ink().items.single as ImageItem).rect, const Rect.fromLTWH(100, 100, 200, 100));
    });

    test('resize keeps image proportions and changes text width only', () {
      d.commit(
        InkEdit(
          pageId: 'p1',
          addedItems: [
            picture('img', const Rect.fromLTWH(100, 100, 200, 100)),
            text('t', 'hello', at: const Offset(50, 400)),
          ],
        ),
      );
      settings.tool = ToolKind.select;
      tap(const Offset(150, 150)); // select the image
      final corner = d.selection!.bounds.inflate(4).bottomRight;
      drag(corner, corner + const Offset(200, 10));
      expect((ink().items.firstWhere((i) => i.id == 'img') as ImageItem).rect, const Rect.fromLTWH(100, 100, 400, 200));

      tap(const Offset(60, 405)); // select the text box
      final t0 = ink().items.firstWhere((i) => i.id == 't') as TextItem;
      final textCorner = d.selection!.bounds.inflate(4).bottomRight;
      drag(textCorner, textCorner + const Offset(-100, 300));
      final t1 = ink().items.firstWhere((i) => i.id == 't') as TextItem;
      expect([t1.origin, t1.fontSize], [t0.origin, t0.fontSize]);
      expect(t1.width, closeTo(t0.width - 100, 0.01));
    });

    test('double-click on a text box with the select tool edits it', () {
      d.commit(InkEdit(pageId: 'p1', addedItems: [text('t', 'hello')]));
      settings.tool = ToolKind.select;
      final at = ink().items.single.bounds.center;
      d.pointerDown('p1', at, kind: PointerDeviceKind.mouse, time: const Duration(seconds: 5));
      d.pointerUp('p1', at);
      expect(d.editing, isNull);
      d.pointerDown('p1', at, kind: PointerDeviceKind.mouse, time: const Duration(seconds: 5, milliseconds: 200));
      expect(d.editing?.item.id, 't');
    });

    test('marquee selects items with ink; delete and duplicate cover both', () {
      d.commit(
        InkEdit(
          pageId: 'p1',
          addedItems: [
            picture('img', const Rect.fromLTWH(100, 100, 50, 50)),
            text('t', 'far', at: const Offset(400, 700)),
          ],
        ),
      );
      settings.tool = ToolKind.select;
      drag(const Offset(20, 20), const Offset(300, 300));
      expect(d.selection!.itemIds, {'img'});
      d.duplicateSelection();
      expect(ink().items, hasLength(3));
      expect(d.selection!.itemIds.single, isNot('img'));
      d.deleteSelection();
      expect(ink().items.map((i) => i.id), ['img', 't']);
      d.undo();
      d.undo();
      expect(ink().items.map((i) => i.id), ['img', 't']);
    });

    test('the eraser leaves items alone', () {
      d.commit(InkEdit(pageId: 'p1', addedItems: [text('t', 'keep me')]));
      settings.tool = ToolKind.eraser;
      drag(const Offset(40, 55), const Offset(300, 60));
      expect(ink().items, hasLength(1));
    });
  });

  group('session', () {
    late Directory tmp;
    late AppDatabase db;
    late DocumentStore store;
    late LibraryRepository repo;
    late SearchRepository search;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('papyr_items_test');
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
      return s;
    }

    Future<File> imageFile(String name, Uint8List bytes) async {
      final f = File('${tmp.path}/$name');
      await f.writeAsBytes(bytes);
      return f;
    }

    test('images and text survive reopen, are searchable, and unused images are cleaned up', () async {
      final id = await repo.createNotebook(
        title: 'Trip',
        width: 600,
        height: 800,
        background: const PageBackground(style: PaperStyle.blank),
      );
      var s = await open(id);
      final page = s.pages.first.id;
      final photo = await imageFile('photo.png', png(800, 400));
      final first = await s.insertImage(photo, pageIndex: 0);
      final again = await s.insertImage(photo, pageIndex: 0);
      expect(again.asset, first.asset, reason: 'the same picture is stored once');
      expect(first.rect.width, closeTo(360, 0.01), reason: 'fitted to 60% of the page width');
      expect(first.rect.center, const Offset(300, 400));
      expect(s.drawing.selection?.itemIds, {again.id});

      s.drawing.settings.tool = ToolKind.text;
      s.drawing.pointerDown(page, const Offset(50, 60), kind: PointerDeviceKind.mouse, time: Duration.zero);
      s.drawing
        ..updateEditingText('Lisbon tram tickets')
        ..finishTextEdit();
      await s.flush();

      final inkFile = store.pageFile(id, page);
      expect(await store.itemsFile(id, page).exists(), isTrue);
      final inkStamp = (await inkFile.exists()) ? await inkFile.lastModified() : null;

      final hits = await search.watch('tram').first;
      expect(hits.map((h) => h.entityId), [id]);
      expect(hits.single.title, 'Trip');

      // Changing only text does not rewrite the ink file.
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final t = s.inkFor(page)!.items.whereType<TextItem>().single;
      s.drawing.editTextItem(page, t.id);
      s.drawing
        ..updateEditingText('Lisbon tram tickets, day 2')
        ..finishTextEdit();
      await s.flush();
      expect((await inkFile.exists()) ? await inkFile.lastModified() : null, inkStamp);
      await s.close();

      s = await open(id);
      await s.loadInk(page);
      final items = s.inkFor(page)!.items;
      expect(items.whereType<ImageItem>(), hasLength(2));
      expect(items.whereType<TextItem>().single.text, 'Lisbon tram tickets, day 2');
      final asset = store.assetFile(id, first.asset);
      expect(await asset.exists(), isTrue);

      // Remove both images; once closed the picture file goes too.
      s.drawing.selectItems(page, items.whereType<ImageItem>().map((i) => i.id));
      s.drawing.deleteSelection();
      await s.close();
      expect(await asset.exists(), isFalse);
      expect((await search.watch('tickets').first).map((h) => h.entityId), [id]);
    });

    test('huge images are scaled down on import; transparency is kept', () async {
      final id = await repo.createNotebook(
        title: 'Big',
        width: 600,
        height: 800,
        background: const PageBackground(style: PaperStyle.blank),
      );
      final s = await open(id);
      final item = await s.insertImage(await imageFile('wide.png', png(6000, 300, alpha: true)), pageIndex: 0);
      final stored = img.decodeImage(await store.assetFile(id, item.asset).readAsBytes())!;
      expect([stored.width, stored.height], [NotebookSession.maxImagePixels, 205]);
      expect(item.asset, endsWith('.png'));
      expect(item.rect.width / item.rect.height, closeTo(6000 / 300, 0.5));
      await expectLater(
        s.insertImage(await imageFile('notes.txt', Uint8List.fromList('hi'.codeUnits)), pageIndex: 0),
        throwsA(anything),
      );
      await s.close();
    });

    test('pasted or dropped images: placed at a point, kept on the page, one undo step', () async {
      final id = await repo.createNotebook(
        title: 'Board',
        width: 600,
        height: 800,
        background: const PageBackground(style: PaperStyle.blank),
      );
      final s = await open(id);
      final page = s.pages.first.id;
      final tiff = Uint8List.fromList(img.encodeTiff(img.Image(width: 80, height: 40)));
      expect(NotebookSession.sniffImageType(tiff), 'tiff');
      expect(NotebookSession.sniffImageType(png(4, 4)), 'png');
      expect(NotebookSession.sniffImageType(Uint8List.fromList('hello'.codeUnits)), isNull);

      final items = await s.insertImages([png(200, 100), tiff], pageIndex: 0, at: const Offset(580, 790));
      expect(items, hasLength(2));
      for (final i in items) {
        expect(const Rect.fromLTWH(0, 0, 600, 800).contains(i.rect.topLeft), isTrue);
        expect(i.rect.right, lessThanOrEqualTo(600));
        expect(i.rect.bottom, lessThanOrEqualTo(800));
      }
      expect(items[0].rect.size, const Size(150, 75));
      expect(items[1].asset, endsWith('.jpg'), reason: 'an opaque TIFF is converted so PDF export can embed it');
      expect(s.drawing.selection!.itemIds, {for (final i in items) i.id});

      final centred = await s.insertImages([png(40, 40)], pageIndex: 0, at: const Offset(200, 300));
      expect(centred.single.rect.center, const Offset(200, 300));

      s.drawing.undo();
      s.drawing.undo();
      expect(s.inkFor(page)!.items, isEmpty, reason: 'each paste or drop is a single undo step');

      final t = await s.insertText('Pasted line\nand another', pageIndex: 0, at: const Offset(100, 120));
      expect(t.origin, const Offset(100, 120));
      expect(s.inkFor(page)!.items.single, isA<TextItem>());

      await expectLater(
        s.insertImages([Uint8List.fromList('not an image'.codeUnits)], pageIndex: 0),
        throwsA(isA<InvalidOperationException>()),
      );
      await s.close();
    });

    test('copy and paste: same page nudges, other page keeps place, other notebook brings images', () async {
      Future<String> notebook(String title) => repo.createNotebook(
        title: title,
        width: 600,
        height: 800,
        background: const PageBackground(style: PaperStyle.blank),
      );
      final a = await open(await notebook('Source'));
      a.insertPage(afterIndex: 0);
      final p1 = a.pages[0].id, p2 = a.pages[1].id;
      await a.loadInk(p1);
      final pic = (await a.insertImages([png(80, 40)], pageIndex: 0, at: const Offset(200, 200))).single;
      a.drawing.commit(
        InkEdit(
          pageId: p1,
          addedItems: [text('t', 'caption', at: const Offset(150, 240))],
        ),
      );
      a.drawing.selectItems(p1, [pic.id, 't']);
      final (clip, picture) = (await a.copySelection())!;
      expect(picture, isNotNull, reason: 'a picture for other apps');
      expect(img.decodePng(picture!)!.width, greaterThan(100));
      expect(clip.items, hasLength(2));
      expect(clip.assets.keys, [pic.asset]);

      await a.pasteClip(clip, pageIndex: 0);
      final onSame = a.inkFor(p1)!.items.skip(2).toList();
      expect(onSame.first.bounds.topLeft - pic.rect.topLeft, const Offset(16, 16));
      expect(a.drawing.selection!.itemIds, {for (final i in onSame) i.id});
      a.drawing.undo();
      expect(a.inkFor(p1)!.items, hasLength(2), reason: 'a paste is one undo step');

      await a.pasteClip(clip, pageIndex: 1);
      expect((a.inkFor(p2)!.items.first as ImageItem).rect, pic.rect, reason: 'same place on another page');

      await a.pasteClip(clip, pageIndex: 1, at: const Offset(590, 10));
      final atPointer = a.inkFor(p2)!.items.skip(2).map((i) => i.bounds).reduce((x, y) => x.expandToInclude(y));
      expect(atPointer.right, lessThanOrEqualTo(600));
      expect(atPointer.top, greaterThanOrEqualTo(0));
      await a.close();

      final otherId = await notebook('Target');
      final b = await open(otherId);
      await b.pasteClip(clip, pageIndex: 0);
      final pasted = b.inkFor(b.pages.first.id)!.items.whereType<ImageItem>().single;
      expect(await store.assetFile(otherId, pasted.asset).exists(), isTrue, reason: 'the image file came along');
      await b.close();
    });

    test('duplicating a page copies its items; deleting it removes the items file', () async {
      final id = await repo.createNotebook(
        title: 'Dup',
        width: 600,
        height: 800,
        background: const PageBackground(style: PaperStyle.blank),
      );
      final s = await open(id);
      final page = s.pages.first.id;
      await s.loadInk(page);
      s.drawing.commit(InkEdit(pageId: page, addedItems: [text('t', 'copy me')]));
      await s.duplicatePage(0);
      final copy = s.pages[1].id;
      final copied = s.inkFor(copy)!.items.single as TextItem;
      expect(copied.text, 'copy me');
      expect(copied.id, isNot('t'));
      await s.flush();
      expect(await store.itemsFile(id, copy).exists(), isTrue);
      s.deletePage(1);
      await s.flush();
      expect(await store.itemsFile(id, copy).exists(), isFalse);
      await s.close();
    });
  });

  test('PDF export embeds images and real text under the ink', () async {
    await pdfrxInitialize(tmpPath: (await Directory.systemTemp.createTemp('pdfrx')).path);
    final t = TextItem(id: 't', origin: const Offset(40, 60), width: 300, text: 'Quarterly review\nAction items');
    final bytes = await PdfDocumentBuilder.build(
      [
        ExportPage(
          spec: const PageSpec(
            id: 'p',
            width: 600,
            height: 800,
            background: PageBackground(style: PaperStyle.blank),
          ),
          strokes: const [],
          images: const [ExportImage('pic.png', Rect.fromLTWH(100, 300, 200, 100))],
          texts: [ExportText(origin: t.origin, lines: t.layoutLines(), fontSize: t.fontSize, color: t.color)],
        ),
      ],
      title: 'Items',
      assets: {'pic.png': png(40, 20)},
    );
    final doc = await PdfDocument.openData(bytes);
    try {
      final text = (await doc.pages.single.loadText())?.fullText ?? '';
      expect(text, contains('Quarterly review'));
      expect(text, contains('Action items'));
      // The image shows up as blue pixels where it was placed.
      final page = doc.pages.single;
      final image = await page.render(fullWidth: 600, fullHeight: 800);
      final px = image!.pixels;
      int at(int x, int y) => (y * image.width + x) * 4;
      final i = at(200, 350); // centre of the image rect
      final rgb = [px[i], px[i + 1], px[i + 2]]..sort();
      expect(rgb.last - rgb.first, greaterThan(60), reason: 'coloured, not white paper');
      image.dispose();
    } finally {
      await doc.dispose();
    }
  });
}
