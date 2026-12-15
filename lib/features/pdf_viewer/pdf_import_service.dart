import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../../core/errors/app_exception.dart';
import '../../core/filesystem/document_store.dart';
import '../../core/models/document_kind.dart';
import '../../core/models/document_manifest.dart';
import '../../core/models/page_spec.dart';
import '../../core/utils/ids.dart';
import '../library/data/library_repository.dart';
import '../search/search_repository.dart';

final _log = Logger('PdfImport');

/// Validates and imports PDF files. The source is copied into the document
/// directory once and never modified afterwards.
class PdfImportService {
  PdfImportService(this._store, this._library, this._search);

  final DocumentStore _store;
  final LibraryRepository _library;
  final SearchRepository _search;

  static const maxBytes = 1024 * 1024 * 1024; // 1 GiB
  static const maxPages = 3000;
  static const maxIndexedPages = 400;

  /// Cheap checks that do not need PDFium.
  static Future<void> validateFile(File file) async {
    if (p.extension(file.path).toLowerCase() != '.pdf') {
      throw ImportValidationException('“${p.basename(file.path)}” is not a PDF file.');
    }
    if (!await file.exists()) throw ImportValidationException('“${p.basename(file.path)}” no longer exists.');
    final size = await file.length();
    if (size == 0) throw ImportValidationException('“${p.basename(file.path)}” is empty.');
    if (size > maxBytes) throw ImportValidationException('“${p.basename(file.path)}” is larger than 1 GB.');
    final raf = await file.open();
    try {
      final head = String.fromCharCodes(await raf.read(1024));
      if (!head.contains('%PDF-')) {
        throw ImportValidationException('“${p.basename(file.path)}” is not a valid PDF document.');
      }
    } finally {
      await raf.close();
    }
  }

  /// Imports one PDF and returns the new document id.
  /// The searchable text of a PDF's first [maxIndexedPages] pages.
  static Future<String> textOf(List<PdfPage> pages) async {
    final buffer = StringBuffer();
    for (final page in pages.take(maxIndexedPages)) {
      final text = await page.loadText();
      if (text != null) buffer.writeln(text.fullText);
      if (buffer.length > SearchRepository.maxBodyChars) break;
    }
    return buffer.toString();
  }

  /// The searchable text of the PDF at [file]; empty if it cannot be read.
  static Future<String> textOfFile(File file) async {
    try {
      final doc = await PdfDocument.openFile(file.path);
      try {
        return await textOf(doc.pages);
      } finally {
        await doc.dispose();
      }
    } on Object {
      return '';
    }
  }

  Future<String> importPdf(File file, {String? folderId}) async {
    await validateFile(file);
    final name = p.basenameWithoutExtension(file.path);
    final PdfDocument doc;
    try {
      doc = await PdfDocument.openFile(file.path);
    } on PdfPasswordException catch (e) {
      throw ImportValidationException('“$name” is password-protected. Remove the password and try again.', cause: e);
    } catch (e) {
      throw ImportValidationException('“$name” could not be opened. The file may be damaged.', cause: e);
    }
    final id = newId();
    try {
      final pdfPages = doc.pages;
      if (pdfPages.isEmpty) throw ImportValidationException('“$name” has no pages.');
      if (pdfPages.length > maxPages) throw ImportValidationException('“$name” has more than $maxPages pages.');
      final now = DateTime.now();
      final manifest = DocumentManifest(
        id: id,
        kind: DocumentKind.pdf,
        title: name,
        createdAt: now,
        updatedAt: now,
        pages: [
          for (var i = 0; i < pdfPages.length; i++)
            PageSpec(
              id: newId(),
              width: pdfPages[i].width,
              height: pdfPages[i].height,
              background: PageBackground.pdf(i),
            ),
        ],
      );
      await _store.importSourcePdf(id, file);
      await _library.registerImportedPdf(manifest, folderId: folderId);
      // Index the PDF's text so it is searchable; failures here are not fatal.
      try {
        await _search.indexDocument(id, title: name, body: await textOf(pdfPages));
      } catch (e, st) {
        _log.warning('Text indexing failed for $name', e, st);
      }
      _log.info('Imported $name (${pdfPages.length} pages) as $id');
      return id;
    } catch (e) {
      await _store.deleteDocument(id);
      rethrow;
    } finally {
      await doc.dispose();
    }
  }
}
