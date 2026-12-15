import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:pdfrx/pdfrx.dart';

import '../drawing/controller/drawing_controller.dart' show HighlightBand;

final _log = Logger('PdfRenderer');

/// One open source PDF for an editing session: renders pages at requested
/// resolutions (LRU cached) and provides text geometry for highlighting.
class PdfPageRenderer {
  PdfPageRenderer._(this._doc);

  final PdfDocument _doc;
  final _cache = <String, ui.Image>{};
  final _pending = <String, Future<ui.Image?>>{};
  final _text = <int, Future<List<Rect>>>{};
  bool _disposed = false;

  /// Maximum cached page images; each is at most [maxPixels] on its long side.
  static const cacheSize = 14;
  static const maxPixels = 4096;

  static Future<PdfPageRenderer> open(File file) async => PdfPageRenderer._(await PdfDocument.openFile(file.path));

  int get pageCount => _doc.pages.length;

  /// Rounds a pixel width up to a bucket so small zoom steps reuse renders.
  static int bucketWidth(double pixels) {
    final w = pixels.clamp(64.0, maxPixels.toDouble());
    final step = w < 1024 ? 128 : 256;
    return math.min(maxPixels, ((w / step).ceil() * step));
  }

  /// Returns a *clone* of the cached image; the caller must dispose it.
  Future<ui.Image?> render(int pageIndex, int pixelWidth) {
    if (_disposed || pageIndex < 0 || pageIndex >= pageCount) return Future.value(null);
    final key = '$pageIndex@$pixelWidth';
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit; // move to most-recent
      return Future.value(hit.clone());
    }
    final future = _pending[key] ??= _renderUncached(pageIndex, pixelWidth, key);
    return future.then((img) => img?.clone());
  }

  Future<ui.Image?> _renderUncached(int pageIndex, int pixelWidth, String key) async {
    try {
      final page = _doc.pages[pageIndex];
      final scale = pixelWidth / page.width;
      final height = math.min(maxPixels.toDouble(), page.height * scale);
      final width = page.width * (height / page.height);
      final rendered = await page.render(fullWidth: width, fullHeight: height, backgroundColor: 0xFFFFFFFF);
      if (rendered == null) return null;
      final image = await rendered.createImage();
      rendered.dispose();
      if (_disposed) {
        image.dispose();
        return null;
      }
      _cache[key] = image;
      while (_cache.length > cacheSize) {
        _cache.remove(_cache.keys.first)!.dispose();
      }
      return image;
    } catch (e, st) {
      _log.warning('Render failed for page $pageIndex', e, st);
      return null;
    } finally {
      _pending.remove(key)?.ignore();
    }
  }

  /// Character boxes of a page in page points (top-left origin).
  Future<List<Rect>> charRects(int pageIndex) => _text[pageIndex] ??= () async {
    final page = _doc.pages[pageIndex];
    final text = await page.loadStructuredText(ensureLoaded: true);
    final rects = <Rect>[];
    for (var i = 0; i < text.charRects.length && i < text.fullText.length; i++) {
      if (text.fullText.codeUnitAt(i) <= 32) continue; // skip whitespace/control
      final r = text.charRects[i].toRect(page: page);
      if (r.width > 0 && r.height > 0) rects.add(r);
    }
    return rects;
  }();

  /// Snaps a freehand highlight to the text lines it covers. Returns null when
  /// the stroke does not cover enough text (it then stays freehand).
  Future<List<HighlightBand>?> snapHighlight(int pageIndex, List<Offset> stroke) async {
    if (stroke.length < 2) return null;
    final rects = await charRects(pageIndex);
    return computeHighlightBands(rects, stroke);
  }

  /// Pure function, exposed for tests.
  static List<HighlightBand>? computeHighlightBands(List<Rect> chars, List<Offset> stroke) {
    if (chars.isEmpty) return null;
    var minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    for (final p in stroke) {
      minX = math.min(minX, p.dx);
      maxX = math.max(maxX, p.dx);
      minY = math.min(minY, p.dy);
      maxY = math.max(maxY, p.dy);
    }
    final area = Rect.fromLTRB(minX, minY, maxX, maxY).inflate(24);
    final hit = <Rect>[];
    for (final r in chars) {
      if (!area.overlaps(r)) continue;
      final tolerance = math.max(3.0, r.height * 0.45);
      if (_distanceToPolyline(r.center, stroke) <= tolerance) hit.add(r);
    }
    if (hit.length < 2) return null;
    hit.sort((a, b) => a.center.dy.compareTo(b.center.dy));
    final lines = <List<Rect>>[];
    for (final r in hit) {
      if (lines.isNotEmpty) {
        final line = lines.last;
        final ref = line.first;
        if ((r.center.dy - ref.center.dy).abs() < ref.height * 0.5) {
          line.add(r);
          continue;
        }
      }
      lines.add([r]);
    }
    return [
      for (final line in lines)
        () {
          final left = line.map((r) => r.left).reduce(math.min);
          final right = line.map((r) => r.right).reduce(math.max);
          final top = line.map((r) => r.top).reduce(math.min);
          final bottom = line.map((r) => r.bottom).reduce(math.max);
          final cy = (top + bottom) / 2;
          return (start: Offset(left - 1, cy), end: Offset(right + 1, cy), height: (bottom - top) * 1.15);
        }(),
    ];
  }

  static double _distanceToPolyline(Offset p, List<Offset> line) {
    var best = double.infinity;
    for (var i = 1; i < line.length; i++) {
      final a = line[i - 1], b = line[i];
      final d = b - a;
      final lenSq = d.dx * d.dx + d.dy * d.dy;
      final t = lenSq == 0 ? 0.0 : (((p - a).dx * d.dx + (p - a).dy * d.dy) / lenSq).clamp(0.0, 1.0);
      best = math.min(best, (a + d * t - p).distance);
    }
    return best;
  }

  /// The PDF's table of contents, or empty when it has none.
  Future<List<PdfOutlineNode>> outline() async {
    if (_disposed) return const [];
    try {
      return await _doc.loadOutline();
    } catch (_) {
      return const [];
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final img in _cache.values) {
      img.dispose();
    }
    _cache.clear();
    await _doc.dispose();
  }
}
