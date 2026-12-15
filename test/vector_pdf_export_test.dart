import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/export/export_service.dart';
import 'package:papyr/features/export/pdf_overlay_merger.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/pdf_viewer/pdf_import_service.dart';
import 'package:papyr/features/search/search_repository.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as gen;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// Exports through real PDFium and checks the result with PDFium again.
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
    tmp = await Directory.systemTemp.createTemp('papyr_vector_export');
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

  /// Page 1: portrait A4. Page 2: the same page stored with /Rotate 90, so
  /// it is displayed landscape.
  Future<File> sourcePdf() async {
    final doc = pw.Document();
    for (final label in ['Alpha vector page', 'Beta rotated page']) {
      doc.addPage(
        pw.Page(
          pageFormat: gen.PdfPageFormat.a4,
          build: (_) => pw.Padding(
            padding: const pw.EdgeInsets.only(top: 400),
            child: pw.Text(label, style: const pw.TextStyle(fontSize: 18)),
          ),
        ),
      );
    }
    doc.document.pdfPageList.pages[1].rotate = gen.PdfPageRotation.rotate90;
    final file = File(p.join(tmp.path, 'source.pdf'));
    await file.writeAsBytes(await doc.save());
    return file;
  }

  /// A thick black stroke across the top-left of a page, in page coordinates
  /// (origin top-left, as the app draws).
  Stroke mark(String id) => Stroke(
    id: id,
    tool: StrokeTool.pen,
    color: 0xFF000000,
    width: 12,
    points: Float32List.fromList([40, 60, 0.5, 120, 60, 0.5, 200, 60, 0.5]),
  );

  /// Luminance at (x, y) in page coordinates of a render at 1 px per point.
  Future<double> luminanceAt(PdfPage page, double x, double y) async {
    final image = (await page.render(
      fullWidth: page.width,
      fullHeight: page.height,
      width: page.width.round(),
      height: page.height.round(),
      backgroundColor: 0xFFFFFFFF,
    ))!;
    try {
      final px = image.pixels;
      final i = (y.round() * image.width + x.round()) * 4;
      return (px[i] + px[i + 1] + px[i + 2]) / (3 * 255); // BGRA
    } finally {
      image.dispose();
    }
  }

  test('original pages stay vector, ink lands where it was drawn, paper pages kept', () async {
    final source = await sourcePdf();
    final sourceBytes = await source.readAsBytes();
    final id = await importer.importPdf(source);
    var manifest = await store.readManifest(id);
    expect(manifest.pages, hasLength(2));
    expect(manifest.pages[1].width, greaterThan(manifest.pages[1].height), reason: 'rotated page shows landscape');

    // Ink on both PDF pages, and a paper page in between.
    for (final page in manifest.pages) {
      await store.writePageJson(id, page.id, InkCodec.encode([mark('s-${page.id}')]));
    }
    const paper = PageSpec(
      id: 'paper-page',
      width: 595,
      height: 842,
      background: PageBackground(style: PaperStyle.grid),
    );
    manifest = manifest.copyWith(pages: [manifest.pages[0], paper, manifest.pages[1]]);
    await store.writeManifest(manifest);
    await store.writePageJson(id, paper.id, InkCodec.encode([mark('s-paper')]));

    final result = await export.exportPdf(id);
    expect(result.notice, isNull, reason: 'vector path should succeed');

    final out = await PdfDocument.openFile(result.file.path);
    try {
      expect(out.pages, hasLength(3));
      // Text is still real text: it came from the original page, not an image.
      expect((await out.pages[0].loadText())!.fullText, contains('Alpha vector page'));
      expect((await out.pages[2].loadText())!.fullText, contains('Beta rotated page'));
      expect((await out.pages[1].loadText())?.fullText ?? '', isEmpty);

      for (final i in [0, 1, 2]) {
        final page = out.pages[i];
        final spec = manifest.pages[i];
        expect(page.width, closeTo(spec.width, 1));
        expect(page.height, closeTo(spec.height, 1));
        expect(await luminanceAt(page, 120, 60), lessThan(0.3), reason: 'ink on page ${i + 1}');
        expect(await luminanceAt(page, 120, 120), greaterThan(0.8), reason: 'no ink below the stroke on page ${i + 1}');
      }
    } finally {
      await out.dispose();
    }

    // The imported source file is never touched.
    expect(await store.sourcePdf(id).readAsBytes(), sourceBytes);
  });

  test('a page index outside the source is reported, not written', () async {
    final source = await sourcePdf();
    final overlayDoc = pw.Document()..addPage(pw.Page(build: (_) => pw.SizedBox()));
    final outPath = p.join(tmp.path, 'out.pdf');
    await expectLater(
      PdfOverlayMerger.merge(
        sourcePath: source.path,
        overlay: await overlayDoc.save(),
        sourcePages: [7],
        outputPath: outPath,
      ),
      throwsA(isA<Exception>()),
    );
  });

  group('overlayMatrix', () {
    // Visible box 0,0 – 600x800 (portrait in user space).
    List<double> m(int rotation, double ow, double oh) => PdfOverlayMerger.overlayMatrix(
      left: 0,
      bottom: 0,
      right: 600,
      top: 800,
      rotation: rotation,
      overlayWidth: ow,
      overlayHeight: oh,
    );
    (double, double) apply(List<double> m, double u, double v) =>
        (m[0] * u + m[2] * v + m[4], m[1] * u + m[3] * v + m[5]);

    test('no rotation is identity at matching size', () {
      expect(apply(m(0, 600, 800), 10, 20), (10, 20));
    });

    test('quarter turn: displayed top-left is user bottom-left', () {
      // Displayed 800 wide x 600 high; overlay origin is displayed bottom-left.
      final matrix = m(1, 800, 600);
      expect(apply(matrix, 0, 600), (0, 0)); // displayed top-left
      expect(apply(matrix, 800, 600), (0, 800)); // displayed top-right
      expect(apply(matrix, 0, 0), (600, 0)); // displayed bottom-left
    });

    test('half turn and three quarters', () {
      expect(apply(m(2, 600, 800), 0, 0), (600, 800));
      final matrix = m(3, 800, 600);
      expect(apply(matrix, 0, 600), (600, 800)); // displayed top-left
      expect(apply(matrix, 0, 0), (0, 800));
    });

    test('scales an overlay of a slightly different size', () {
      expect(apply(m(0, 300, 400), 300, 400), (600, 800));
    });
  });
}
