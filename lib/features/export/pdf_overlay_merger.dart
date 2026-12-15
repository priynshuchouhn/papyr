import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium_api;
import 'package:pdfrx/pdfrx.dart' show Pdfrx, PdfrxEntryFunctions;

import '../../core/errors/app_exception.dart';

/// Writes an annotated PDF that keeps imported pages as the original vector
/// content (text stays selectable and searchable, links and annotations stay)
/// and places the ink on top of each page as a form XObject.
///
/// Inputs:
/// - [sourcePath]: the imported PDF, opened read-only, never modified.
/// - [overlay]: a PDF with one page per output page, in output order. For a
///   page with a PDF background it holds only the ink on a transparent page;
///   for a paper page it is the whole page (paper and ink).
/// - [sourcePages]: for each output page, the index of the source PDF page
///   underneath it, or null for a paper page.
///
/// PDFium is not thread-safe, and pdfrx installs callbacks (font lookup)
/// that belong to its worker isolate. So the merge runs on that same worker
/// through [PdfrxEntryFunctions.compute], queued with pdfrx's own work;
/// calling PDFium from any other isolate crashes once a page needs a font.
abstract final class PdfOverlayMerger {
  static Future<void> merge({
    required String sourcePath,
    required Uint8List overlay,
    required List<int?> sourcePages,
    required String outputPath,
  }) async {
    await PdfrxEntryFunctions.instance.init();
    final modulePath = Pdfrx.pdfiumModulePath;
    final error = await PdfrxEntryFunctions.instance.compute(_mergeOnWorker, (
      modulePath: modulePath,
      sourcePath: sourcePath,
      overlay: overlay,
      sourcePages: sourcePages,
      outputPath: outputPath,
    ));
    if (error != null) throw ExportException(error);
  }

  static String? _mergeOnWorker(
    ({String? modulePath, String sourcePath, Uint8List overlay, List<int?> sourcePages, String outputPath}) m,
  ) => _mergeSync(m.modulePath, m.sourcePath, m.overlay, m.sourcePages, m.outputPath);

  /// Returns null on success or a message. Plain values only, so the result
  /// crosses the isolate boundary cleanly.
  static String? _mergeSync(
    String? modulePath,
    String sourcePath,
    Uint8List overlay,
    List<int?> sourcePages,
    String outputPath,
  ) {
    final pdfium = pdfium_api.getPdfium(modulePath: modulePath);
    return using((arena) {
      final src = pdfium.FPDF_LoadDocument(sourcePath.toNativeUtf8(allocator: arena).cast(), nullptr);
      if (src == nullptr) return 'The original PDF could not be opened (PDFium error ${pdfium.FPDF_GetLastError()}).';
      // PDFium reads the overlay lazily, so its buffer must outlive the document.
      final overlayBuffer = arena<Uint8>(overlay.length)..asTypedList(overlay.length).setAll(0, overlay);
      final ink = pdfium.FPDF_LoadMemDocument64(overlayBuffer.cast(), overlay.length, nullptr);
      final out = pdfium.FPDF_CreateNewDocument();
      try {
        if (ink == nullptr || out == nullptr) return 'The annotations could not be prepared.';
        final sourceCount = pdfium.FPDF_GetPageCount(src);
        final index = arena<Int>();
        final box = arena<pdfium_api.FS_RECTF>();
        final size = arena<pdfium_api.FS_SIZEF>();

        for (var i = 0; i < sourcePages.length; i++) {
          final sourcePage = sourcePages[i];
          if (sourcePage != null && (sourcePage < 0 || sourcePage >= sourceCount)) {
            return 'Page ${i + 1} refers to a page the original PDF does not have.';
          }
          // Paper pages come straight from the overlay; PDF pages are copied
          // whole from the source, then the ink is stamped on top.
          index.value = sourcePage ?? i;
          if (pdfium.FPDF_ImportPagesByIndex(out, sourcePage == null ? ink : src, index, 1, i) == 0) {
            return 'Page ${i + 1} could not be copied.';
          }
          if (sourcePage == null) continue;

          final page = pdfium.FPDF_LoadPage(out, i);
          if (page == nullptr) return 'Page ${i + 1} could not be opened.';
          try {
            if (pdfium.FPDF_GetPageBoundingBox(page, box) == 0 || pdfium.FPDF_GetPageSizeByIndexF(ink, i, size) == 0) {
              return 'Page ${i + 1} has no usable size.';
            }
            final m = overlayMatrix(
              left: box.ref.left,
              bottom: box.ref.bottom,
              right: box.ref.right,
              top: box.ref.top,
              rotation: pdfium.FPDFPage_GetRotation(page),
              overlayWidth: size.ref.width,
              overlayHeight: size.ref.height,
            );
            final xobject = pdfium.FPDF_NewXObjectFromPage(out, ink, i);
            if (xobject == nullptr) return 'The ink on page ${i + 1} could not be placed.';
            final form = pdfium.FPDF_NewFormObjectFromXObject(xobject);
            pdfium.FPDF_CloseXObject(xobject);
            if (form == nullptr) return 'The ink on page ${i + 1} could not be placed.';
            pdfium.FPDFPageObj_Transform(form, m[0], m[1], m[2], m[3], m[4], m[5]);
            pdfium.FPDFPage_InsertObject(page, form); // the page owns the form now
            if (pdfium.FPDFPage_GenerateContent(page) == 0) return 'Page ${i + 1} could not be written.';
          } finally {
            pdfium.FPDF_ClosePage(page);
          }
        }
        return save(pdfium, out, outputPath, arena);
      } finally {
        if (out != nullptr) pdfium.FPDF_CloseDocument(out);
        if (ink != nullptr) pdfium.FPDF_CloseDocument(ink);
        pdfium.FPDF_CloseDocument(src);
      }
    });
  }

  /// Writes [doc] to [path] (whole, not incremental). Returns an error message
  /// or null.
  static String? save(pdfium_api.PDFium pdfium, pdfium_api.FPDF_DOCUMENT doc, String path, Arena arena) {
    final file = File(path).openSync(mode: FileMode.writeOnly);
    var failed = false;
    int write(Pointer<pdfium_api.FPDF_FILEWRITE> self, Pointer<Void> data, int length) {
      try {
        file.writeFromSync(data.cast<Uint8>().asTypedList(length));
        return 1;
      } catch (_) {
        failed = true;
        return 0;
      }
    }

    final callback =
        NativeCallable<Int Function(Pointer<pdfium_api.FPDF_FILEWRITE>, Pointer<Void>, UnsignedLong)>.isolateLocal(
          write,
          exceptionalReturn: 0,
        );
    try {
      final writer = arena<pdfium_api.FPDF_FILEWRITE>();
      writer.ref.version = 1;
      writer.ref.WriteBlock = callback.nativeFunction;
      const noIncremental = 2; // FPDF_NO_INCREMENTAL
      final ok = pdfium.FPDF_SaveAsCopy(doc, writer, noIncremental) != 0;
      return ok && !failed ? null : 'The PDF could not be written to disk.';
    } finally {
      callback.close();
      file.closeSync();
    }
  }

  /// Maps the overlay page (origin bottom-left as displayed, [overlayWidth] x
  /// [overlayHeight]) onto the page's unrotated user space, given its visible
  /// box and /Rotate value (0-3, quarter turns clockwise). Returns the PDF
  /// matrix `[a, b, c, d, e, f]`: x = a·u + c·v + e, y = b·u + d·v + f.
  static List<double> overlayMatrix({
    required double left,
    required double bottom,
    required double right,
    required double top,
    required int rotation,
    required double overlayWidth,
    required double overlayHeight,
  }) {
    final w = right - left, h = top - bottom;
    final quarter = rotation % 4;
    final displayW = quarter.isOdd ? h : w;
    final displayH = quarter.isOdd ? w : h;
    // The overlay was drawn at the page size the app showed; stretch it to the
    // page's real visible size in case the two differ slightly.
    final sx = displayW / overlayWidth, sy = displayH / overlayHeight;
    final (a, b, c, d, e, f) = switch (quarter) {
      0 => (1.0, 0.0, 0.0, 1.0, left, bottom),
      1 => (0.0, 1.0, -1.0, 0.0, right, bottom),
      2 => (-1.0, 0.0, 0.0, -1.0, right, top),
      _ => (0.0, -1.0, 1.0, 0.0, left, top),
    };
    return [a * sx, b * sx, c * sy, d * sy, e, f];
  }
}
