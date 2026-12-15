import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/errors/app_exception.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/export/export_dialog.dart';
import 'package:papyr/features/export/export_service.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/pdf_viewer/pdf_import_service.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as gen;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late DocumentStore store;
  late LibraryRepository repo;
  late PdfImportService importer;
  late ExportService export;

  setUpAll(() async {
    await pdfrxInitialize(tmpPath: (await Directory.systemTemp.createTemp('pdfrx')).path);
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_export_options');
    final paths = AppPaths(Directory(p.join(tmp.path, 'data')));
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    store = DocumentStore(paths);
    final search = SearchRepository(db);
    repo = LibraryRepository(db, store, search);
    importer = PdfImportService(store, repo, search);
    export = ExportService(store, paths);
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Stroke mark(String id) => Stroke(
    id: id,
    tool: StrokeTool.pen,
    color: 0xFF000000,
    width: 14,
    points: Float32List.fromList([40, 60, 0.5, 120, 60, 0.5, 200, 60, 0.5]),
  );

  /// A three-page PDF ("Page one"…) imported, with ink on every page.
  Future<String> document() async {
    final doc = pw.Document();
    for (final label in ['Page one', 'Page two', 'Page three']) {
      doc.addPage(
        pw.Page(
          pageFormat: gen.PdfPageFormat.a5,
          build: (_) => pw.Padding(padding: const pw.EdgeInsets.only(top: 200), child: pw.Text(label)),
        ),
      );
    }
    final file = File(p.join(tmp.path, 'three.pdf'));
    await file.writeAsBytes(await doc.save());
    final id = await importer.importPdf(file);
    final manifest = await store.readManifest(id);
    for (final page in manifest.pages) {
      await store.writePageJson(id, page.id, InkCodec.encode([mark('s-${page.id}')]));
    }
    return id;
  }

  Future<List<String>> pageTexts(File pdf) async {
    final doc = await PdfDocument.openFile(pdf.path);
    try {
      return [for (final page in doc.pages) (await page.loadText())?.fullText.trim() ?? ''];
    } finally {
      await doc.dispose();
    }
  }

  test('page lists parse ranges and refuse pages that do not exist', () {
    expect(parsePageList('1-3, 5', 9), [0, 1, 2, 4]);
    expect(parsePageList('4–2', 9), isNull);
    expect(parsePageList('2,2 ; 7', 9), [1, 6]);
    expect(parsePageList('0', 9), isNull);
    expect(parsePageList('10', 9), isNull);
    expect(parsePageList('a', 9), isNull);
    expect(parsePageList('  ', 9), isNull);
  });

  test('some pages, as an editable PDF', () async {
    final id = await document();
    final r = await export.export(id, const ExportOptions(pages: [2, 0]));
    expect(await pageTexts(r.file), ['Page one', 'Page three']);
    await expectLater(export.export(id, const ExportOptions(pages: [7])), throwsA(isA<ExportException>()));
  });

  test('a flattened PDF has the pages as pictures only', () async {
    final id = await document();
    final r = await export.export(id, const ExportOptions(pages: [1], flatten: true, imageScale: 1));
    final doc = await PdfDocument.openFile(r.file.path);
    try {
      expect(doc.pages, hasLength(1));
      expect(doc.pages.single.width, closeTo(gen.PdfPageFormat.a5.width, 1));
      expect((await doc.pages.single.loadText())?.fullText.trim() ?? '', isEmpty, reason: 'no selectable text');
      final image = (await doc.pages.single.render(
        fullWidth: doc.pages.single.width,
        fullHeight: doc.pages.single.height,
        width: doc.pages.single.width.round(),
        height: doc.pages.single.height.round(),
        backgroundColor: 0xFFFFFFFF,
      ))!;
      final i = (60 * image.width + 120) * 4;
      expect(image.pixels[i], lessThan(80), reason: 'the ink is in the picture');
      image.dispose();
    } finally {
      await doc.dispose();
    }
  });

  test('one page as PNG; several as JPEGs in a zip; without annotations', () async {
    final id = await document();
    final png = await export.export(id, const ExportOptions(format: ExportFormat.png, pages: [0], imageScale: 2));
    expect(png.suggestedName, endsWith('page 1.png'));
    final picture = img.decodePng(await png.file.readAsBytes())!;
    expect(picture.width, (gen.PdfPageFormat.a5.width * 2).round());
    expect(picture.getPixel(240, 120).r, lessThan(80), reason: 'ink drawn at (120, 60) points');

    final bare = await export.export(
      id,
      const ExportOptions(format: ExportFormat.png, pages: [0], imageScale: 2, annotations: false),
    );
    expect(img.decodePng(await bare.file.readAsBytes())!.getPixel(240, 120).r, greaterThan(200));

    final zip = await export.export(id, const ExportOptions(format: ExportFormat.jpeg, imageScale: 1));
    expect(zip.mimeType, 'application/zip');
    final archive = ZipDecoder().decodeBytes(await zip.file.readAsBytes());
    expect(archive.files.map((f) => f.name), [
      for (final n in [1, 2, 3]) endsWith('page $n.jpg'),
    ]);
    expect(img.decodeJpg(archive.files.first.content)!.width, gen.PdfPageFormat.a5.width.round());
  });
}
