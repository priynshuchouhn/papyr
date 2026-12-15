import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../model/stroke.dart';

/// Geometric queries over strokes: erasing, lasso and rectangle selection.
abstract final class InkHitTest {
  /// Squared distance from [p] to segment [a]-[b].
  static double distSqToSegment(double px, double py, double ax, double ay, double bx, double by) {
    final dx = bx - ax, dy = by - ay;
    final lenSq = dx * dx + dy * dy;
    var t = lenSq == 0 ? 0.0 : ((px - ax) * dx + (py - ay) * dy) / lenSq;
    t = t.clamp(0.0, 1.0);
    final cx = ax + t * dx - px, cy = ay + t * dy - py;
    return cx * cx + cy * cy;
  }

  /// Effective half thickness used for hit testing.
  static double halfWidth(Stroke s) => s.tool == StrokeTool.highlighter ? s.width / 2 : s.width * 0.5;

  /// Whether a circle of [radius] at [center] touches the stroke's ink.
  static bool hitsCircle(Stroke s, Offset center, double radius) {
    if (!s.bounds.inflate(radius).contains(center)) return false;
    final reach = radius + halfWidth(s);
    final reachSq = reach * reach;
    final p = s.points;
    if (s.length == 1) {
      final dx = p[0] - center.dx, dy = p[1] - center.dy;
      return dx * dx + dy * dy <= reachSq;
    }
    for (var i = 3; i < p.length; i += 3) {
      if (distSqToSegment(center.dx, center.dy, p[i - 3], p[i - 2], p[i], p[i + 1]) <= reachSq) return true;
    }
    return false;
  }

  /// Precise erasing: removes the parts of [s] under the eraser circle.
  ///
  /// Returns null when the stroke is untouched; otherwise the surviving
  /// pieces (possibly empty). Long segments are subdivided first so a fast
  /// stroke with sparse samples is still cut exactly where the eraser passed.
  static List<Float32List>? eraseSplit(Stroke s, Offset center, double radius) {
    if (!hitsCircle(s, center, radius)) return null;
    final dense = densify(s.points, math.max(0.5, radius * 0.4));
    final reach = radius + halfWidth(s) * 0.6;
    final reachSq = reach * reach;
    final n = dense.length ~/ 3;
    final pieces = <Float32List>[];
    var runStart = -1;
    var erasedAny = false;
    void closeRun(int end) {
      if (runStart >= 0 && end - runStart >= 2) {
        pieces.add(Float32List.sublistView(dense, runStart * 3, end * 3));
      }
      runStart = -1;
    }

    for (var i = 0; i < n; i++) {
      final dx = dense[i * 3] - center.dx, dy = dense[i * 3 + 1] - center.dy;
      final erased = dx * dx + dy * dy <= reachSq;
      if (erased) {
        erasedAny = true;
        closeRun(i);
      } else if (runStart < 0) {
        runStart = i;
      }
    }
    closeRun(n);
    if (!erasedAny) return null;
    return [for (final p in pieces) Float32List.fromList(p)];
  }

  /// Inserts interpolated samples so no segment is longer than [maxStep].
  static Float32List densify(Float32List pts, double maxStep) {
    final out = <double>[];
    final n = pts.length ~/ 3;
    for (var i = 0; i < n; i++) {
      if (i > 0) {
        final ax = pts[(i - 1) * 3], ay = pts[(i - 1) * 3 + 1], ap = pts[(i - 1) * 3 + 2];
        final bx = pts[i * 3], by = pts[i * 3 + 1], bp = pts[i * 3 + 2];
        final len = math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay));
        final steps = (len / maxStep).floor();
        for (var k = 1; k < steps; k++) {
          final t = k / steps;
          out
            ..add(ax + (bx - ax) * t)
            ..add(ay + (by - ay) * t)
            ..add(ap + (bp - ap) * t);
        }
      }
      out
        ..add(pts[i * 3])
        ..add(pts[i * 3 + 1])
        ..add(pts[i * 3 + 2]);
    }
    return Float32List.fromList(out);
  }

  /// Even-odd point-in-polygon test.
  static bool polygonContains(List<Offset> poly, double x, double y) {
    var inside = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final a = poly[i], b = poly[j];
      if ((a.dy > y) != (b.dy > y) && x < (b.dx - a.dx) * (y - a.dy) / (b.dy - a.dy) + a.dx) {
        inside = !inside;
      }
    }
    return inside;
  }

  /// A stroke is lassoed when at least half of its samples are enclosed.
  static bool lassoSelects(Stroke s, List<Offset> poly, Rect polyBounds) {
    if (poly.length < 3 || !polyBounds.overlaps(s.bounds)) return false;
    final n = s.length;
    final step = math.max(1, n ~/ 64);
    var inside = 0, total = 0;
    for (var i = 0; i < n; i += step) {
      total++;
      if (polygonContains(poly, s.x(i), s.y(i))) inside++;
    }
    return inside * 2 >= total;
  }

  /// A stroke is marquee-selected when any of its samples is inside [rect].
  static bool rectSelects(Stroke s, Rect rect) {
    if (!rect.overlaps(s.bounds)) return false;
    for (var i = 0; i < s.length; i++) {
      if (rect.contains(s.offset(i))) return true;
    }
    return false;
  }

  static Rect boundsOfPoints(List<Offset> pts) {
    var minX = double.infinity, minY = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (final p in pts) {
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
      maxX = math.max(maxX, p.dx);
      maxY = math.max(maxY, p.dy);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
}
