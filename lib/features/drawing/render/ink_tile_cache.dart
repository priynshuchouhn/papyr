import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../model/page_ink.dart';
import 'stroke_painting.dart';

/// Committed ink of one page as raster tiles at the current zoom.
///
/// Why: Flutter's Impeller renderer does not cache layers as pixels, so a
/// vector picture of thousands of strokes is drawn from scratch on every
/// frame, including every frame of a new stroke. Measured on an M1: about
/// 30 ms per frame with 3000 strokes. Tiles turn that into a few image draws.
///
/// - Only tiles that intersect the visible part of the page exist; others are
///   dropped, so memory is bounded by the screen area, not the page count.
/// - An edit re-renders only the tiles under its bounds.
/// - During a zoom gesture the existing tiles are drawn scaled; they are
///   re-rendered at the new resolution once the zoom has been still for
///   [settle].
/// - Each tile is rendered with a 1 px bleed on every side so linear
///   sampling never shows seams between tiles.
class InkTileCache {
  InkTileCache({required this.onInvalidated, this.settle = const Duration(milliseconds: 150)});

  /// Called when tiles were dropped and the layer must repaint.
  final VoidCallback onInvalidated;
  final Duration settle;

  static const tilePx = 512;
  static const _bleed = 1;
  static const _imagePx = tilePx + 2 * _bleed;

  PageInk? _ink;
  double _scale = 0; // device pixels per page point of the current tiles
  double _pendingScale = 0;
  Timer? _rescale;
  final _tiles = <int, ui.Image?>{}; // null: rendered, no ink in this tile
  final _src = Rect.fromLTWH(_bleed.toDouble(), _bleed.toDouble(), tilePx.toDouble(), tilePx.toDouble());
  final _paint = Paint()..filterQuality = FilterQuality.low;

  int get tileCount => _tiles.length;

  /// Approximate GPU memory held by tiles, for diagnostics.
  int get bytes => _tiles.values.whereType<ui.Image>().length * _imagePx * _imagePx * 4;

  void attach(PageInk ink) {
    if (identical(ink, _ink)) return;
    _ink?.removeListener(_onInkChanged);
    _ink = ink..addListener(_onInkChanged);
    _clear();
  }

  void _onInkChanged() {
    final area = _ink?.lastChangeBounds;
    if (area == null) {
      _clear();
    } else if (_scale > 0 && !area.isEmpty) {
      final tilePt = tilePx / _scale;
      // Stroke bounds already include thickness; one extra point covers
      // anti-aliasing at the edge.
      final dirty = area.inflate(1);
      _tiles.removeWhere((key, image) {
        final hit = _rectOf(key, tilePt).overlaps(dirty);
        if (hit) image?.dispose();
        return hit;
      });
    }
  }

  /// Paints the visible tiles of [ink] onto [canvas], which is in logical
  /// pixels with the page's top-left at the origin (zoom not applied).
  void paint(Canvas canvas, {required double zoom, required double devicePixelRatio, required Rect visible}) {
    final ink = _ink;
    if (ink == null || ink.isEmpty || visible.isEmpty) return;
    final target = zoom * devicePixelRatio;
    if (_scale == 0) {
      _scale = target;
    } else if ((target - _scale).abs() > 1e-6) {
      _scheduleRescale(target);
    }

    final tilePt = tilePx / _scale;
    final firstCol = math.max(0, (visible.left / tilePt).floor());
    final lastCol = ((visible.right - 1e-6) / tilePt).floor();
    final firstRow = math.max(0, (visible.top / tilePt).floor());
    final lastRow = ((visible.bottom - 1e-6) / tilePt).floor();
    final wanted = <int>{};

    canvas
      ..save()
      ..scale(zoom); // page points from here on
    for (var row = firstRow; row <= lastRow; row++) {
      for (var col = firstCol; col <= lastCol; col++) {
        final key = _key(col, row);
        wanted.add(key);
        final image = _tiles.containsKey(key) ? _tiles[key] : (_tiles[key] = _render(ink, col, row, tilePt));
        if (image != null) canvas.drawImageRect(image, _src, _rectOf(key, tilePt), _paint);
      }
    }
    canvas.restore();

    // Keep a one-tile ring for small scrolls; drop the rest.
    _tiles.removeWhere((key, image) {
      final col = key & 0xFFFF, row = key >> 16;
      final keep = col >= firstCol - 1 && col <= lastCol + 1 && row >= firstRow - 1 && row <= lastRow + 1;
      if (!keep && !wanted.contains(key)) image?.dispose();
      return !keep && !wanted.contains(key);
    });
  }

  ui.Image? _render(PageInk ink, int col, int row, double tilePt) {
    final rect = _rectOf(_key(col, row), tilePt);
    final bleedPt = _bleed / _scale;
    final strokes = ink.strokesIn(rect.inflate(bleedPt + 1)).toList();
    if (strokes.isEmpty) return null;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(_scale)
      ..translate(-rect.left + bleedPt, -rect.top + bleedPt);
    StrokePainting.paintAll(canvas, strokes);
    final picture = recorder.endRecording();
    // Rasterised on the raster thread the first time it is drawn.
    final image = picture.toImageSync(_imagePx, _imagePx);
    picture.dispose();
    return image;
  }

  /// Whether every tile needed to show [visible] (page points) is ready.
  /// Used after layout changes that move the page without scrolling (window
  /// resize, side panels), which do not repaint the layer by themselves.
  bool covers(Rect visible) {
    final ink = _ink;
    if (ink == null || ink.isEmpty || visible.isEmpty) return true;
    if (_scale == 0) return false;
    final tilePt = tilePx / _scale;
    for (
      var row = math.max(0, (visible.top / tilePt).floor());
      row <= ((visible.bottom - 1e-6) / tilePt).floor();
      row++
    ) {
      for (
        var col = math.max(0, (visible.left / tilePt).floor());
        col <= ((visible.right - 1e-6) / tilePt).floor();
        col++
      ) {
        if (!_tiles.containsKey(_key(col, row))) return false;
      }
    }
    return true;
  }

  void _scheduleRescale(double target) {
    if (target == _pendingScale && (_rescale?.isActive ?? false)) return;
    _pendingScale = target;
    _rescale?.cancel();
    _rescale = Timer(settle, () {
      _clear();
      _scale = _pendingScale;
      onInvalidated();
    });
  }

  static int _key(int col, int row) => (row << 16) | col;

  static Rect _rectOf(int key, double tilePt) {
    final col = key & 0xFFFF, row = key >> 16;
    return Rect.fromLTWH(col * tilePt, row * tilePt, tilePt, tilePt);
  }

  void _clear() {
    for (final image in _tiles.values) {
      image?.dispose();
    }
    _tiles.clear();
  }

  void dispose() {
    _rescale?.cancel();
    _ink?.removeListener(_onInkChanged);
    _ink = null;
    _clear();
  }
}
