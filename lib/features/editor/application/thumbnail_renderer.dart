import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../../core/filesystem/document_store.dart';
import '../../../core/models/page_spec.dart';
import '../../drawing/model/page_item.dart';
import '../../drawing/model/stroke.dart';
import '../../drawing/render/paper_painter.dart';
import '../../drawing/render/stroke_painting.dart';
import '../../pdf_viewer/pdf_page_renderer.dart';

/// Renders a page (paper or PDF + ink) into PNG bytes for library previews.
abstract final class ThumbnailRenderer {
  static const width = 360;

  static Future<List<int>?> renderPng(
    PageSpec spec,
    List<Stroke> strokes, {
    PdfPageRenderer? pdf,
    List<PageItem> items = const [],
    File Function(String asset)? assetFile,
  }) async {
    final image = await PageRasterizer.render(
      spec,
      strokes,
      pixelWidth: width,
      pdf: pdf,
      items: items,
      assetFile: assetFile,
      preview: true,
    );
    if (image == null) return null;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// Draws the first page of a saved document and stores it as the
  /// document's preview. Returns false when there is nothing to draw.
  static Future<bool> writeFor(DocumentStore store, String docId) async {
    PdfPageRenderer? pdf;
    try {
      final manifest = await store.readManifest(docId);
      if (manifest.pages.isEmpty) return false;
      final spec = manifest.pages.first;
      if (spec.isPdf) pdf = await PdfPageRenderer.open(store.sourcePdf(docId));
      final strokes = await store.readPage(docId, spec.id, InkCodec.decode) ?? const <Stroke>[];
      final items = await store.readItems(docId, spec.id, ItemCodec.decode) ?? const <PageItem>[];
      final png = await renderPng(spec, strokes, pdf: pdf, items: items, assetFile: (a) => store.assetFile(docId, a));
      if (png == null) return false;
      await store.writeThumbnail(docId, Uint8List.fromList(png));
      await FileImage(store.thumbnailFile(docId)).evict();
      return true;
    } finally {
      await pdf?.dispose();
    }
  }
}

/// Draws a whole page — paper or PDF page, images, text and ink — into an
/// image [pixelWidth] wide.
abstract final class PageRasterizer {
  static Future<ui.Image?> render(
    PageSpec spec,
    List<Stroke> strokes, {
    required int pixelWidth,
    PdfPageRenderer? pdf,
    List<PageItem> items = const [],
    File Function(String asset)? assetFile,
    bool preview = false,
  }) async {
    final scale = pixelWidth / spec.width;
    final height = (spec.height * scale).round().clamp(1, 16384);
    ui.Image? pdfImage;
    if (spec.isPdf && pdf != null) {
      final px = preview
          ? PdfPageRenderer.bucketWidth(pixelWidth.toDouble())
          : pixelWidth.clamp(64, PdfPageRenderer.maxPixels);
      pdfImage = await pdf.render(spec.background.pdfPageIndex ?? 0, px);
    }
    final images = assetFile == null
        ? <String, ui.Image>{}
        : await ItemPainting.decode(items, assetFile, scale, maxWidth: preview ? 1024 : 4096);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    final pageRect = Rect.fromLTWH(0, 0, spec.width, spec.height);
    if (pdfImage != null) {
      canvas
        ..drawRect(pageRect, Paint()..color = const Color(0xFFFFFFFF))
        ..drawImageRect(
          pdfImage,
          Rect.fromLTWH(0, 0, pdfImage.width.toDouble(), pdfImage.height.toDouble()),
          pageRect,
          Paint()..filterQuality = FilterQuality.medium,
        );
    } else {
      PaperPainter.paintPattern(canvas, pageRect.size, spec.background, zoom: scale, preview: preview);
    }
    ItemPainting.paint(canvas, items, images);
    StrokePainting.paintAll(canvas, strokes);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(pixelWidth, height);
    } finally {
      picture.dispose();
      pdfImage?.dispose();
      ItemPainting.dispose(images);
    }
  }
}

/// A selection (ink, images, text) as a PNG with a transparent background,
/// for putting on the system clipboard.
abstract final class SelectionImage {
  /// Pixels per page point, capped so the picture stays reasonable.
  static const scale = 2.0;
  static const maxPixels = 4096;

  static Future<Uint8List?> render(
    List<Stroke> strokes,
    List<PageItem> items,
    Rect bounds,
    File Function(String asset) assetFile,
  ) async {
    final area = bounds.inflate(6);
    final s = math.min(scale, maxPixels / math.max(area.width, area.height));
    final w = math.max(1, (area.width * s).ceil()), h = math.max(1, (area.height * s).ceil());
    final images = await ItemPainting.decode(items, assetFile, s);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(s)
      ..translate(-area.left, -area.top);
    ItemPainting.paint(canvas, items, images);
    StrokePainting.paintAll(canvas, strokes);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(w, h);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data?.buffer.asUint8List();
    } finally {
      picture.dispose();
      ItemPainting.dispose(images);
    }
  }
}

/// Draws images and text boxes onto a canvas in page points (for
/// thumbnails and clipboard pictures; the editor uses widgets).
abstract final class ItemPainting {
  /// Decodes the images used by [items], each at the size it is drawn at
  /// [scale] (twice that for sharpness, at most 1024 px wide).
  static Future<Map<String, ui.Image>> decode(
    List<PageItem> items,
    File Function(String asset) assetFile,
    double scale, {
    int maxWidth = 1024,
  }) async {
    final images = <String, ui.Image>{};
    for (final item in items.whereType<ImageItem>()) {
      if (images.containsKey(item.asset)) continue;
      // The whole picture is decoded; it is drawn larger when cropped.
      final shown = item.unturnedSize.width / item.crop.width;
      final image = await _decode(assetFile(item.asset), (shown * scale * 2).ceil(), maxWidth);
      if (image != null) images[item.asset] = image;
    }
    return images;
  }

  static void paint(Canvas canvas, List<PageItem> items, Map<String, ui.Image> images) {
    for (final item in items) {
      switch (item) {
        case ImageItem(:final asset):
          final image = images[asset];
          if (image == null) continue;
          item.paintImage(canvas, image, Paint()..filterQuality = FilterQuality.medium);
        case TextItem():
          final painter = TextPainter(text: item.span(), textDirection: TextDirection.ltr)
            ..layout(maxWidth: item.width);
          painter
            ..paint(canvas, item.origin)
            ..dispose();
      }
    }
  }

  static void dispose(Map<String, ui.Image> images) {
    for (final i in images.values) {
      i.dispose();
    }
  }

  static Future<ui.Image?> _decode(File file, int width, int maxWidth) async {
    try {
      final codec = await ui.instantiateImageCodec(
        await file.readAsBytes(),
        targetWidth: math.max(1, math.min(width, maxWidth)),
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (_) {
      return null; // a missing image leaves a gap in the picture
    }
  }
}
