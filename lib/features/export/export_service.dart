import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:image/image.dart' as img;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import '../../core/errors/app_exception.dart';
import '../../core/filesystem/app_paths.dart';
import '../../core/filesystem/atomic_file.dart';
import '../../core/filesystem/document_store.dart';
import '../../core/models/document_kind.dart';
import '../../core/models/document_manifest.dart';
import '../../core/models/page_spec.dart';
import '../../core/utils/formatting.dart';
import '../../core/utils/ids.dart';
import '../drawing/model/page_item.dart';
import '../drawing/model/stroke.dart';
import '../editor/application/thumbnail_renderer.dart';
import '../notes/markdown_syntax.dart';
import '../pdf_viewer/pdf_page_renderer.dart';
import 'pdf_document_builder.dart';
import 'pdf_overlay_merger.dart';

final _log = Logger('Export');

/// A file produced in the temp directory, ready to be saved by the user.
class ExportResult {
  const ExportResult(this.file, this.suggestedName, this.mimeType, {this.notice});
  final File file;
  final String suggestedName;
  final String mimeType;

  /// Something the user should know about how the file was made.
  final String? notice;
}

enum ExportFormat {
  pdf('PDF', 'pdf', 'application/pdf'),
  png('PNG Images', 'png', 'image/png'),
  jpeg('JPEG Images', 'jpg', 'image/jpeg');

  const ExportFormat(this.label, this.extension, this.mimeType);
  final String label;
  final String extension;
  final String mimeType;
}

/// What to export and how.
@immutable
class ExportOptions {
  const ExportOptions({
    this.format = ExportFormat.pdf,
    this.pages,
    this.flatten = false,
    this.annotations = true,
    this.imageScale = 2,
  });

  final ExportFormat format;

  /// 0-based page indexes in document order; null for every page.
  final List<int>? pages;

  /// PDF: each page becomes one picture, so nothing on it can be edited,
  /// selected or separated from the page.
  final bool flatten;

  /// Ink, text boxes and images; without them only the paper or the
  /// original PDF pages are exported.
  final bool annotations;

  /// Pixels per page point for images and flattened pages (2 = 144 dpi).
  final double imageScale;

  static const all = ExportOptions();
}

/// Produces export files. Never modifies the document or its source PDF.
class ExportService {
  ExportService(this._store, this._paths);

  final DocumentStore _store;
  final AppPaths _paths;

  /// Resolution used to rasterise PDF pages (2 = 144 dpi).
  static const pdfRasterScale = 2.0;

  Future<File> _tempFile(String ext) async {
    await _paths.tempDir.create(recursive: true);
    return File(p.join(_paths.tempDir.path, 'export-${newId()}.$ext'));
  }

  /// Exports in [options]' format.
  Future<ExportResult> export(String docId, ExportOptions options, {void Function(int done, int total)? onProgress}) =>
      switch (options.format) {
        ExportFormat.pdf => exportPdf(docId, options: options, onProgress: onProgress),
        ExportFormat.png || ExportFormat.jpeg => exportImages(docId, options, onProgress: onProgress),
      };

  /// [manifest] limited to the chosen pages; throws if none are left.
  static DocumentManifest _subset(DocumentManifest manifest, List<int>? pages) {
    if (pages == null) return manifest;
    final chosen = [
      for (final i in pages.toSet().toList()..sort())
        if (i >= 0 && i < manifest.pages.length) manifest.pages[i],
    ];
    if (chosen.isEmpty) throw const ExportException('Choose at least one page to export.');
    return manifest.copyWith(pages: chosen);
  }

  Future<ExportResult> exportPdf(
    String docId, {
    ExportOptions options = ExportOptions.all,
    void Function(int done, int total)? onProgress,
  }) async {
    var manifest = await _store.readManifest(docId);
    final name = '${sanitizeFileName(manifest.title)}.pdf';
    final out = await _tempFile('pdf');
    if (manifest.kind != DocumentKind.note) {
      manifest = _subset(manifest, options.pages);
      if (options.flatten) {
        await AtomicFile.writeBytes(out, await _flatPdf(manifest, options, onProgress));
        return ExportResult(out, name, 'application/pdf');
      }
    }
    final annotations = options.annotations;
    if (manifest.kind == DocumentKind.note) {
      final markdown = await _store.readNote(docId);
      final fonts = await _ExportFonts.load();
      final bytes = await Isolate.run(() => _NotePdf.build(manifest.title, markdown, fonts));
      await AtomicFile.writeBytes(out, bytes);
      return ExportResult(out, name, 'application/pdf');
    }
    if (!manifest.pages.any((pg) => pg.isPdf)) {
      final bytes = await _overlayPdf(
        manifest,
        inkOnlyOnPdfPages: false,
        annotations: annotations,
        onProgress: onProgress,
      );
      await AtomicFile.writeBytes(out, bytes);
      return ExportResult(out, name, 'application/pdf');
    }

    final source = _store.sourcePdf(manifest.id);
    if (!await source.exists()) throw const ExportException('The original PDF file is missing.');
    try {
      await _vectorPdf(manifest, source, out, onProgress, annotations: annotations);
      return ExportResult(out, name, 'application/pdf');
    } catch (e, st) {
      // Rare: PDFium could not rewrite this file. Images of the pages are
      // still a faithful copy of what the user sees.
      _log.warning('Vector PDF export failed for ${manifest.id}; using page images', e, st);
      final bytes = await _rasterPdf(manifest, source, onProgress, annotations: annotations);
      await AtomicFile.writeBytes(out, bytes);
      return ExportResult(
        out,
        name,
        'application/pdf',
        notice: 'The original PDF pages were exported as images because they could not be copied directly.',
      );
    }
  }

  /// Renders the chosen pages with everything on them.
  Future<void> _renderPages(
    DocumentManifest manifest,
    ExportOptions options,
    Future<void> Function(int index, ui.Image image) use, {
    void Function(int, int)? onProgress,
  }) async {
    final source = _store.sourcePdf(manifest.id);
    final renderer = manifest.pages.any((pg) => pg.isPdf) && await source.exists()
        ? await PdfPageRenderer.open(source)
        : null;
    try {
      for (var i = 0; i < manifest.pages.length; i++) {
        onProgress?.call(i, manifest.pages.length);
        final spec = manifest.pages[i];
        final strokes = options.annotations
            ? InkCodec.decode(await _store.readPageJson(manifest.id, spec.id))
            : const <Stroke>[];
        final items = options.annotations
            ? await _store.readItems(manifest.id, spec.id, ItemCodec.decode) ?? const <PageItem>[]
            : const <PageItem>[];
        final px = (spec.width * options.imageScale).round().clamp(64, 8192);
        final image = await PageRasterizer.render(
          spec,
          strokes,
          pixelWidth: px,
          pdf: renderer,
          items: items,
          assetFile: (a) => _store.assetFile(manifest.id, a),
        );
        if (image == null) throw ExportException('Page ${i + 1} could not be drawn.');
        try {
          await use(i, image);
        } finally {
          image.dispose();
        }
      }
      onProgress?.call(manifest.pages.length, manifest.pages.length);
    } finally {
      await renderer?.dispose();
    }
  }

  /// Every page as one JPEG picture at its page size.
  Future<Uint8List> _flatPdf(
    DocumentManifest manifest,
    ExportOptions options,
    void Function(int, int)? onProgress,
  ) async {
    final pictures = <(double, double, Uint8List)>[];
    await _renderPages(manifest, options, (i, image) async {
      final spec = manifest.pages[i];
      pictures.add((spec.width, spec.height, await _jpeg(image, 90)));
    }, onProgress: onProgress);
    final title = manifest.title;
    return Isolate.run(() async {
      final doc = pw.Document(title: title, producer: 'Papyr');
      for (final (w, h, jpeg) in pictures) {
        doc.addPage(
          pw.Page(
            pageFormat: pdf.PdfPageFormat(w, h),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Image(pw.MemoryImage(jpeg), fit: pw.BoxFit.fill, width: w, height: h),
          ),
        );
      }
      return doc.save();
    });
  }

  /// Pages as PNG or JPEG pictures: one file, or a .zip of several.
  Future<ExportResult> exportImages(
    String docId,
    ExportOptions options, {
    void Function(int done, int total)? onProgress,
  }) async {
    final full = await _store.readManifest(docId);
    if (full.kind == DocumentKind.note) throw const ExportException('Typed notes export as PDF or Markdown.');
    final manifest = _subset(full, options.pages);
    final base = sanitizeFileName(manifest.title);
    final ext = options.format.extension;
    final digits = '${full.pages.length}'.length;
    final files = <(String, File)>[];
    try {
      await _renderPages(manifest, options, (i, image) async {
        final bytes = options.format == ExportFormat.png ? await _png(image) : await _jpeg(image, 92);
        final f = await _tempFile(ext);
        await f.writeAsBytes(bytes, flush: true);
        final number = full.pages.indexOf(manifest.pages[i]) + 1;
        files.add(('$base – page ${number.toString().padLeft(digits, '0')}.$ext', f));
      }, onProgress: onProgress);
      if (files.length == 1) {
        final (name, file) = files.single;
        return ExportResult(file, name, options.format.mimeType);
      }
      final out = await _tempFile('zip');
      final zip = ZipFileEncoder()..create(out.path);
      for (final (name, file) in files) {
        await zip.addFile(file, name);
      }
      await zip.close();
      for (final (_, file) in files) {
        await file.delete();
      }
      return ExportResult(out, '$base – ${options.format.extension.toUpperCase()} pages.zip', 'application/zip');
    } catch (_) {
      for (final (_, file) in files) {
        if (await file.exists()) await file.delete();
      }
      rethrow;
    }
  }

  static Future<Uint8List> _png(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const ExportException('The page picture could not be encoded.');
    return data.buffer.asUint8List();
  }

  /// JPEG on a background isolate (the engine only encodes PNG).
  static Future<Uint8List> _jpeg(ui.Image image, int quality) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) throw const ExportException('The page picture could not be encoded.');
    final w = image.width, h = image.height;
    final rgba = TransferableTypedData.fromList([data.buffer.asUint8List()]);
    return Isolate.run(() {
      final bytes = rgba.materialize().asUint8List();
      final picture = img.Image.fromBytes(width: w, height: h, bytes: bytes.buffer, numChannels: 4);
      return img.encodeJpg(picture, quality: quality);
    });
  }

  /// Original PDF pages as vector content with the ink placed on top.
  Future<void> _vectorPdf(
    DocumentManifest manifest,
    File source,
    File out,
    void Function(int, int)? onProgress, {
    bool annotations = true,
  }) async {
    final overlay = await _overlayPdf(
      manifest,
      inkOnlyOnPdfPages: true,
      annotations: annotations,
      onProgress: onProgress,
    );
    final tmp = File('${out.path}.part');
    try {
      await PdfOverlayMerger.merge(
        sourcePath: source.path,
        overlay: overlay,
        sourcePages: [for (final pg in manifest.pages) pg.isPdf ? pg.background.pdfPageIndex ?? 0 : null],
        outputPath: tmp.path,
      );
      await tmp.rename(out.path);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  /// Vector paper and ink for every page. With [inkOnlyOnPdfPages], pages
  /// with a PDF background carry only their ink.
  Future<Uint8List> _overlayPdf(
    DocumentManifest manifest, {
    required bool inkOnlyOnPdfPages,
    bool annotations = true,
    void Function(int, int)? onProgress,
  }) async {
    final pages = <ExportPage>[];
    final content = _ItemContent(_store, manifest.id, annotations: annotations);
    for (var i = 0; i < manifest.pages.length; i++) {
      onProgress?.call(i, manifest.pages.length);
      final spec = manifest.pages[i];
      pages.add(await content.page(spec, inkOnly: inkOnlyOnPdfPages && spec.isPdf));
    }
    onProgress?.call(manifest.pages.length, manifest.pages.length);
    return _build(pages, manifest.title, content);
  }

  static Future<Uint8List> _build(List<ExportPage> pages, String title, _ItemContent content) async {
    final assets = content.assets;
    final fonts = content.hasText ? await _ExportFonts.load() : null;
    final font = fonts?.regular;
    final styled = fonts == null
        ? const <String, Uint8List>{}
        : {'b': ?fonts.bold, 'i': ?fonts.italic, 'bi': ?fonts.boldItalic};
    return Isolate.run(
      () => PdfDocumentBuilder.build(pages, title: title, assets: assets, font: font, styledFonts: styled),
    );
  }

  /// Fallback: PDF pages rasterised at [pdfRasterScale] under vector ink.
  Future<Uint8List> _rasterPdf(
    DocumentManifest manifest,
    File source,
    void Function(int, int)? onProgress, {
    bool annotations = true,
  }) async {
    final renderer = await PdfPageRenderer.open(source);
    try {
      final pages = <ExportPage>[];
      final content = _ItemContent(_store, manifest.id, annotations: annotations);
      for (var i = 0; i < manifest.pages.length; i++) {
        onProgress?.call(i, manifest.pages.length);
        final spec = manifest.pages[i];
        Uint8List? jpeg;
        if (spec.isPdf) {
          jpeg = await _rasterise(renderer, spec.background.pdfPageIndex ?? 0, spec.width * pdfRasterScale);
        }
        pages.add(await content.page(spec, jpegBackground: jpeg));
      }
      onProgress?.call(manifest.pages.length, manifest.pages.length);
      return await _build(pages, manifest.title, content);
    } finally {
      await renderer.dispose();
    }
  }

  /// Renders a PDF page and encodes it as JPEG off the UI thread.
  Future<Uint8List?> _rasterise(PdfPageRenderer renderer, int index, double width) async {
    final image = await renderer.render(index, width.round().clamp(64, PdfPageRenderer.maxPixels));
    if (image == null) return null;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      final w = image.width, h = image.height;
      final rgba = TransferableTypedData.fromList([data.buffer.asUint8List()]);
      return await Isolate.run(() {
        final bytes = rgba.materialize().asUint8List();
        final picture = img.Image.fromBytes(width: w, height: h, bytes: bytes.buffer, numChannels: 4);
        return img.encodeJpg(picture, quality: 88);
      });
    } finally {
      image.dispose();
    }
  }

  /// Self-describing JSON with the manifest, every page's ink and note text.
  Future<ExportResult> exportJson(String docId) async {
    final manifest = await _store.readManifest(docId);
    final pages = <String, Object?>{};
    final items = <String, Object?>{};
    for (final spec in manifest.pages) {
      pages[spec.id] = await _store.readPageJson(docId, spec.id) ?? InkCodec.encode(const []);
      final pageItems = await _store.readItems(docId, spec.id, (json) => json);
      if (pageItems != null) items[spec.id] = pageItems;
    }
    final json = {
      'format': 'papyr-document',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'document': manifest.toJson(),
      'pages': pages,
      // Text boxes and image placements; image files are not embedded.
      if (items.isNotEmpty) 'items': items,
      if (manifest.kind == DocumentKind.note) 'note': await _store.readNote(docId),
      if (manifest.kind == DocumentKind.pdf) 'sourcePdf': {'note': 'The source PDF is not embedded in JSON exports.'},
    };
    final out = await _tempFile('json');
    await AtomicFile.writeString(out, const JsonEncoder.withIndent(' ').convert(json));
    return ExportResult(out, '${sanitizeFileName(manifest.title)}.json', 'application/json');
  }

  Future<ExportResult> exportMarkdown(String docId) async {
    final manifest = await _store.readManifest(docId);
    if (manifest.kind != DocumentKind.note) throw const ExportException('Only typed notes export as Markdown.');
    final out = await _tempFile('md');
    await AtomicFile.writeString(out, '# ${manifest.title}\n\n${await _store.readNote(docId)}');
    return ExportResult(out, '${sanitizeFileName(manifest.title)}.md', 'text/markdown');
  }
}

/// Reads each page's ink and items for PDF export, and gathers the image
/// files they use.
class _ItemContent {
  _ItemContent(this._store, this._docId, {this.annotations = true});
  final DocumentStore _store;
  final String _docId;
  final bool annotations;
  final assets = <String, Uint8List>{};
  bool hasText = false;

  Future<ExportPage> page(PageSpec spec, {bool inkOnly = false, Uint8List? jpegBackground}) async {
    final strokes = annotations ? InkCodec.decode(await _store.readPageJson(_docId, spec.id)) : const <Stroke>[];
    final items = annotations
        ? await _store.readItems(_docId, spec.id, ItemCodec.decode) ?? const <PageItem>[]
        : const <PageItem>[];
    final images = <ExportImage>[];
    final texts = <ExportText>[];
    for (final item in items) {
      switch (item) {
        case ImageItem(:final asset):
          if (!assets.containsKey(asset)) {
            final file = _store.assetFile(_docId, asset);
            if (!await file.exists()) {
              _log.warning('Image $asset missing from $_docId; left out of the export');
              continue;
            }
            assets[asset] = await file.readAsBytes();
          }
          images.add(ExportImage(asset, item.rect, crop: item.crop, quarterTurns: item.quarterTurns));
        case TextItem():
          if (item.text.trim().isEmpty) continue;
          hasText = true;
          texts.add(
            ExportText(
              origin: item.origin,
              lines: item.layoutLines(),
              fontSize: item.fontSize,
              color: item.color,
              width: item.width,
              link: item.link,
            ),
          );
      }
    }
    return ExportPage(
      spec: spec,
      strokes: strokes,
      images: images,
      texts: texts,
      inkOnly: inkOnly,
      jpegBackground: jpegBackground,
    );
  }
}

/// System fonts with broad Latin/Greek/Cyrillic coverage, for note PDFs.
/// Falls back to the PDF standard fonts if none are found.
class _ExportFonts {
  const _ExportFonts(this.regular, this.bold, this.italic, this.mono, this.boldItalic);
  final Uint8List? regular;
  final Uint8List? bold;
  final Uint8List? italic;
  final Uint8List? mono;
  final Uint8List? boldItalic;

  static Future<_ExportFonts> load() async {
    Future<Uint8List?> first(List<String> candidates) async {
      for (final path in candidates) {
        final f = File(path);
        if (await f.exists()) {
          try {
            return await f.readAsBytes();
          } catch (e) {
            _log.fine('Font $path unreadable: $e');
          }
        }
      }
      return null;
    }

    const mac = '/System/Library/Fonts/Supplemental';
    const win = r'C:\Windows\Fonts';
    return _ExportFonts(
      await first(['$mac/Arial.ttf', '$win\\arial.ttf']),
      await first(['$mac/Arial Bold.ttf', '$win\\arialbd.ttf']),
      await first(['$mac/Arial Italic.ttf', '$win\\ariali.ttf']),
      await first(['$mac/Courier New.ttf', '$win\\cour.ttf']),
      await first(['$mac/Arial Bold Italic.ttf', '$win\\arialbi.ttf']),
    );
  }
}

/// Typesets a markdown note into a paginated PDF.
abstract final class _NotePdf {
  static Future<Uint8List> build(String title, String markdown, _ExportFonts fonts) async {
    pw.Font? font(Uint8List? bytes) => bytes == null ? null : pw.Font.ttf(ByteData.sublistView(bytes));
    final regular = font(fonts.regular) ?? pw.Font.helvetica();
    final bold = font(fonts.bold) ?? pw.Font.helveticaBold();
    final italic = font(fonts.italic) ?? pw.Font.helveticaOblique();
    final mono = font(fonts.mono) ?? pw.Font.courier();
    const ink = pdf.PdfColor.fromInt(0xFF1D1C1A);
    const muted = pdf.PdfColor.fromInt(0xFF66625B);
    const accent = pdf.PdfColor.fromInt(0xFF4F57C9);
    final base = pw.TextStyle(
      font: regular,
      fontBold: bold,
      fontItalic: italic,
      fontSize: 11,
      lineSpacing: 3,
      color: ink,
    );

    List<pw.InlineSpan> spans(String text, pw.TextStyle style) {
      final out = <pw.InlineSpan>[];
      var pos = 0;
      for (final t in MarkdownSyntax.inline(text)) {
        if (t.start > pos) out.add(pw.TextSpan(text: text.substring(pos, t.start), style: style));
        final content = text.substring(t.contentStart, t.contentEnd);
        out.add(switch (t.kind) {
          InlineKind.bold => pw.TextSpan(
            text: content,
            style: style.copyWith(font: bold),
          ),
          InlineKind.italic => pw.TextSpan(
            text: content,
            style: style.copyWith(font: italic),
          ),
          InlineKind.code => pw.TextSpan(
            text: content,
            style: style.copyWith(font: mono, fontSize: 10),
          ),
          InlineKind.link => pw.TextSpan(
            text: content,
            style: style.copyWith(color: accent, decoration: pw.TextDecoration.underline),
            annotation: pw.AnnotationUrl(t.url ?? ''),
          ),
        });
        pos = t.end;
      }
      if (pos < text.length) out.add(pw.TextSpan(text: text.substring(pos), style: style));
      return out;
    }

    final lines = markdown.split('\n');
    final info = MarkdownSyntax.classify(lines);
    final widgets = <pw.Widget>[
      pw.Text(title, style: base.copyWith(font: bold, fontSize: 22)),
      pw.SizedBox(height: 14),
    ];
    final code = <String>[];
    void flushCode() {
      if (code.isEmpty) return;
      widgets.add(
        pw.Container(
          width: double.infinity,
          margin: const pw.EdgeInsets.symmetric(vertical: 4),
          padding: const pw.EdgeInsets.all(8),
          decoration: const pw.BoxDecoration(
            color: pdf.PdfColor.fromInt(0xFFF3F1ED),
            borderRadius: pw.BorderRadius.all(pw.Radius.circular(4)),
          ),
          child: pw.Text(code.join('\n'), style: base.copyWith(font: mono, fontSize: 9.5)),
        ),
      );
      code.clear();
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final li = info[i];
      if (li.kind == LineKind.code) {
        code.add(line);
        continue;
      }
      if (li.kind == LineKind.fence) {
        flushCode();
        continue;
      }
      final text = line.substring(li.prefixLength);
      switch (li.kind) {
        case LineKind.heading1 || LineKind.heading2 || LineKind.heading3:
          final size = {LineKind.heading1: 18.0, LineKind.heading2: 15.0, LineKind.heading3: 13.0}[li.kind]!;
          widgets.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 10, bottom: 4),
              child: pw.RichText(
                text: pw.TextSpan(
                  children: spans(text, base.copyWith(font: bold, fontSize: size)),
                ),
              ),
            ),
          );
        case LineKind.bullet || LineKind.numbered:
          widgets.add(
            pw.Padding(
              padding: pw.EdgeInsets.only(left: 12.0 + li.indent * 6, bottom: 2),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.SizedBox(
                    width: 16,
                    child: pw.Text(
                      li.kind == LineKind.bullet ? '•' : '${li.number}.',
                      style: base.copyWith(color: muted),
                    ),
                  ),
                  pw.Expanded(
                    child: pw.RichText(text: pw.TextSpan(children: spans(text, base))),
                  ),
                ],
              ),
            ),
          );
        default:
          widgets.add(
            text.trim().isEmpty
                ? pw.SizedBox(height: 8)
                : pw.Padding(
                    padding: const pw.EdgeInsets.only(bottom: 4),
                    child: pw.RichText(text: pw.TextSpan(children: spans(text, base))),
                  ),
          );
      }
    }
    flushCode();

    final doc = pw.Document(title: title, creator: 'Papyr');
    doc.addPage(
      pw.MultiPage(
        pageFormat: pdf.PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(horizontal: 56, vertical: 60),
        build: (_) => widgets,
      ),
    );
    return doc.save();
  }
}
