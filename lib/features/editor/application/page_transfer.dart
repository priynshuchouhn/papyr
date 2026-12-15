import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/filesystem/document_store.dart';
import '../../../core/filesystem/version_store.dart';
import '../../../core/models/document_kind.dart';
import '../../../core/models/document_manifest.dart';
import '../../../core/models/page_spec.dart';
import '../../../core/utils/ids.dart';
import '../../drawing/model/page_item.dart';
import '../../drawing/model/stroke.dart';
import '../../export/pdf_page_appender.dart';
import '../../library/data/library_repository.dart';
import '../../pdf_viewer/pdf_page_renderer.dart';
import '../../search/handwriting_index.dart';
import 'thumbnail_renderer.dart';

final _log = Logger('PageTransfer');

/// Copies pages between documents: their ink, text boxes, images,
/// recognised handwriting and, for imported PDF pages, the PDF page itself
/// (appended to the target's own PDF). The source is never changed.
class PageTransfer {
  PageTransfer(this._store, this._library, {this.versions, this.handwriting});

  final DocumentStore _store;
  final LibraryRepository _library;

  /// Keeps a version of a target document before pages are added to it.
  final VersionStore? versions;

  /// Recognises handwriting on copied pages that have none recorded yet.
  final HandwritingIndexer? handwriting;

  /// Copies the files of [pages] (of [fromDocId]) into [toDocId] under new
  /// page ids and returns their specs, which are not yet in the target's
  /// page list. PDF pages are added to the end of the target's PDF.
  Future<List<PageSpec>> copyFiles(String fromDocId, List<PageSpec> pages, String toDocId) async {
    if (fromDocId == toDocId) throw const InvalidOperationException('Pages are already in this document.');
    final pdfPages = [
      for (final p in pages)
        if (p.isPdf) p,
    ];
    final pdfIndex = <String, int>{};
    if (pdfPages.isNotEmpty) {
      final source = _store.sourcePdf(fromDocId);
      if (!await source.exists()) throw const StorageException('The original PDF of these pages is missing.');
      final first = await appendPdfPages(toDocId, [
        for (final p in pdfPages) (path: source.path, index: p.background.pdfPageIndex ?? 0),
      ]);
      for (var i = 0; i < pdfPages.length; i++) {
        pdfIndex[pdfPages[i].id] = first + i;
      }
    }
    final assetNames = <String, String>{};
    final out = <PageSpec>[];
    for (final page in pages) {
      final id = newId();
      final index = pdfIndex[page.id];
      final spec = PageSpec(
        id: id,
        width: page.width,
        height: page.height,
        background: index == null ? page.background : PageBackground.pdf(index),
        bookmark: page.bookmark,
      );
      final ink = await _store.readPageJson(fromDocId, page.id);
      if (ink != null) await _store.writePageJson(toDocId, id, ink);
      final items = await _store.readItems(fromDocId, page.id, (json) => json);
      if (items != null) {
        final list = [
          for (final raw in (items['items'] as List?) ?? const [])
            if (raw is Map<String, Object?>) await _withCopiedAsset(raw, fromDocId, toDocId, assetNames),
        ];
        await _store.writeItems(toDocId, id, {...items, 'items': list}, (j) => j, isEmpty: list.isEmpty);
      }
      final ocr = _store.ocrFile(fromDocId, page.id);
      if (await ocr.exists()) await ocr.copy(_store.ocrFile(toDocId, id).path);
      out.add(spec);
    }
    return out;
  }

  /// Adds [pages] to the end of [docId]'s PDF (creating it if the document
  /// has none). Returns the index of the first added page.
  Future<int> appendPdfPages(String docId, List<PdfPageRef> pages) async {
    final target = _store.sourcePdf(docId);
    await target.parent.create(recursive: true);
    final part = File('${target.path}.part');
    try {
      final first = await PdfPageAppender.append(
        basePath: await target.exists() ? target.path : null,
        pages: pages,
        outputPath: part.path,
      );
      // Replacing the file keeps any open copy readable: open handles keep
      // the old file, whose pages all still exist at the same indexes.
      await part.rename(target.path);
      return first;
    } finally {
      if (await part.exists()) await part.delete();
    }
  }

  Future<Map<String, Object?>> _withCopiedAsset(
    Map<String, Object?> item,
    String fromDocId,
    String toDocId,
    Map<String, String> names,
  ) async {
    final asset = item['asset'];
    if (item['type'] != 'image' || asset is! String) return item;
    var name = names[asset];
    if (name == null) {
      final file = _store.assetFile(fromDocId, asset);
      if (!await file.exists()) {
        _log.warning('Image $asset missing from $fromDocId; copied as missing');
        return item;
      }
      name = await _store.addAsset(toDocId, await file.readAsBytes(), asset.split('.').last);
      names[asset] = name;
    }
    return {...item, 'asset': name};
  }

  /// Copies [pages] to the end of [toDocId], which must not be open.
  /// Keeps a version of the target from before, when versions are on.
  Future<void> appendToDocument(String fromDocId, List<PageSpec> pages, String toDocId) async {
    await versions?.snapshot(toDocId, label: 'Before adding pages');
    final specs = await copyFiles(fromDocId, pages, toDocId);
    final manifest = await _store.readManifest(toDocId);
    final updated = manifest.copyWith(pages: [...manifest.pages, ...specs], updatedAt: DateTime.now());
    await _store.writeManifest(updated);
    await _library.recordSave(toDocId, pageCount: updated.pages.length);
    await _reindex(toDocId);
  }

  /// A new notebook holding copies of [pages]. Returns its id.
  Future<String> extractToNewNotebook(
    String fromDocId,
    List<PageSpec> pages, {
    required String title,
    String? folderId,
  }) async {
    if (pages.isEmpty) throw const InvalidOperationException('Choose at least one page.');
    final id = newId();
    try {
      final specs = await copyFiles(fromDocId, pages, id);
      final now = DateTime.now();
      final manifest = DocumentManifest(
        id: id,
        kind: DocumentKind.notebook,
        title: title,
        createdAt: now,
        updatedAt: now,
        pages: specs,
      );
      await _library.registerDocument(manifest, folderId: folderId);
      await _library.recordSave(id, pageCount: specs.length);
    } catch (_) {
      await _store.deleteDocument(id);
      rethrow;
    }
    await _writeThumbnail(id);
    await _reindex(id);
    return id;
  }

  Future<void> _reindex(String docId) async {
    try {
      await DocumentText.refresh(_store, _library, docId, handwriting: handwriting?.enabled ?? false);
      handwriting?.schedule(docId);
    } catch (e, st) {
      _log.warning('Search update failed for $docId', e, st);
    }
  }

  Future<void> _writeThumbnail(String docId) async {
    PdfPageRenderer? pdf;
    try {
      final manifest = await _store.readManifest(docId);
      final spec = manifest.pages.first;
      if (spec.isPdf) pdf = await PdfPageRenderer.open(_store.sourcePdf(docId));
      final strokes = await _store.readPage(docId, spec.id, InkCodec.decode) ?? const <Stroke>[];
      final items = await _store.readItems(docId, spec.id, ItemCodec.decode) ?? const <PageItem>[];
      final png = await ThumbnailRenderer.renderPng(
        spec,
        strokes,
        pdf: pdf,
        items: items,
        assetFile: (a) => _store.assetFile(docId, a),
      );
      if (png != null) await _store.writeThumbnail(docId, Uint8List.fromList(png));
    } catch (e, st) {
      _log.warning('Thumbnail failed for $docId', e, st);
    } finally {
      await pdf?.dispose();
    }
  }
}
