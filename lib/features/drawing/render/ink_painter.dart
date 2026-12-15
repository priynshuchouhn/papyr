import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../model/page_ink.dart';
import '../model/stroke.dart';
import 'ink_tile_cache.dart';
import 'stroke_painting.dart';

/// Caches a page's committed ink as a [ui.Picture].
///
/// Appending strokes extends the existing picture (O(new strokes)); any other
/// change rebuilds it. The picture holds vector commands, so it stays crisp
/// at every zoom level.
class InkPictureCache {
  ui.Picture? _picture;
  int _version = -1;

  ui.Picture pictureFor(PageInk ink) {
    final current = _picture;
    if (current != null && _version == ink.version) return current;
    final appended = ink.lastAppended;
    final canAppend =
        current != null &&
        _version == ink.version - 1 &&
        appended != null &&
        appended.every((s) => s.tool != StrokeTool.highlighter);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (canAppend) {
      canvas.drawPicture(current);
      for (final s in appended) {
        StrokePainting.paint(canvas, s);
      }
    } else {
      StrokePainting.paintAll(canvas, ink.strokes);
    }
    final next = recorder.endRecording();
    current?.dispose();
    _picture = next;
    _version = ink.version;
    return next;
  }

  void dispose() {
    _picture?.dispose();
    _picture = null;
  }
}

/// Paints a page's committed ink. Light pages draw a cached vector picture;
/// pages with at least [tileThreshold] strokes draw raster tiles, because
/// vector ink is redrawn in full on every frame (see [InkTileCache]).
class InkPainter extends CustomPainter {
  InkPainter({
    required this.ink,
    required this.picture,
    required this.tiles,
    required this.zoom,
    required this.devicePixelRatio,
    required this.visibleArea,
    required Listenable repaint,
  }) : super(repaint: repaint);

  /// Below this many strokes vector drawing costs under ~1.5 ms a frame on
  /// an M1, cheaper than holding tiles in memory.
  static const tileThreshold = 150;

  final PageInk ink;
  final InkPictureCache picture;
  final InkTileCache tiles;
  final double zoom;
  final double devicePixelRatio;

  /// Visible part of the page in page points.
  final Rect Function() visibleArea;

  @override
  void paint(Canvas canvas, Size size) {
    if (ink.isEmpty) return;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    if (ink.length >= tileThreshold) {
      picture.dispose();
      tiles.paint(canvas, zoom: zoom, devicePixelRatio: devicePixelRatio, visible: visibleArea());
    } else {
      canvas
        ..scale(zoom)
        ..drawPicture(picture.pictureFor(ink));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(InkPainter old) => old.ink != ink || old.zoom != zoom || old.devicePixelRatio != devicePixelRatio;
}
