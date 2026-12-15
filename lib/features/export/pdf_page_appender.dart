import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium_api;
import 'package:pdfrx/pdfrx.dart' show Pdfrx, PdfrxEntryFunctions;

import '../../core/errors/app_exception.dart';
import 'pdf_overlay_merger.dart';

/// One page of a PDF file.
typedef PdfPageRef = ({String path, int index});

/// Builds a PDF from the pages of [basePath] (if given) followed by
/// [pages], copied whole (content, fonts, annotations) by PDFium. Used to
/// add PDF pages to a document that may already have a source PDF.
abstract final class PdfPageAppender {
  /// Writes the result to [outputPath] and returns the index of the first
  /// added page in it (the page count of [basePath]).
  static Future<int> append({String? basePath, required List<PdfPageRef> pages, required String outputPath}) async {
    await PdfrxEntryFunctions.instance.init();
    final result = await PdfrxEntryFunctions.instance.compute(_onWorker, (
      modulePath: Pdfrx.pdfiumModulePath,
      basePath: basePath,
      pages: [for (final p in pages) (p.path, p.index)],
      outputPath: outputPath,
    ));
    if (result.$2 != null) throw StorageException(result.$2!);
    return result.$1;
  }

  static (int, String?) _onWorker(
    ({String? modulePath, String? basePath, List<(String, int)> pages, String outputPath}) m,
  ) {
    final pdfium = pdfium_api.getPdfium(modulePath: m.modulePath);
    return using((arena) {
      final out = m.basePath == null
          ? pdfium.FPDF_CreateNewDocument()
          : pdfium.FPDF_LoadDocument(m.basePath!.toNativeUtf8(allocator: arena).cast(), nullptr);
      if (out == nullptr) return (0, 'The document\'s PDF could not be opened.');
      final opened = <String, pdfium_api.FPDF_DOCUMENT>{};
      try {
        final first = pdfium.FPDF_GetPageCount(out);
        final index = arena<Int>();
        for (final (path, page) in m.pages) {
          final src = opened.putIfAbsent(
            path,
            () => pdfium.FPDF_LoadDocument(path.toNativeUtf8(allocator: arena).cast(), nullptr),
          );
          if (src == nullptr) return (0, 'A PDF page could not be read (${File(path).uri.pathSegments.last}).');
          if (page < 0 || page >= pdfium.FPDF_GetPageCount(src)) return (0, 'A PDF page is missing from its file.');
          index.value = page;
          if (pdfium.FPDF_ImportPagesByIndex(out, src, index, 1, pdfium.FPDF_GetPageCount(out)) == 0) {
            return (0, 'A PDF page could not be copied.');
          }
        }
        final error = PdfOverlayMerger.save(pdfium, out, m.outputPath, arena);
        return (first, error);
      } finally {
        for (final d in opened.values) {
          if (d != nullptr) pdfium.FPDF_CloseDocument(d);
        }
        pdfium.FPDF_CloseDocument(out);
      }
    });
  }
}
