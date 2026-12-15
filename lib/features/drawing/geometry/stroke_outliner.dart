import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../model/stroke.dart';

/// How a stroke is turned into pixels.
enum StrokeRenderMode {
  /// Variable-width filled outline (pen, pencil).
  outline,

  /// Constant-width stroked centre line (highlighter, shapes).
  centerline,
}

/// Per-tool rendering parameters.
class ToolStyle {
  const ToolStyle({
    required this.mode,
    required this.thinning,
    required this.opacity,
    this.cap = StrokeCap.round,
    this.straight = false,
  });

  final StrokeRenderMode mode;

  /// Join the samples with straight segments (shapes keep their corners).
  final bool straight;

  /// 0 = constant width, 1 = width fully driven by pressure.
  final double thinning;
  final double opacity;
  final StrokeCap cap;

  static ToolStyle of(Stroke s) {
    if (s.isShape) {
      return s.tool == StrokeTool.highlighter
          ? const ToolStyle(
              mode: StrokeRenderMode.centerline,
              thinning: 0,
              opacity: 0.32,
              cap: StrokeCap.butt,
              straight: true,
            )
          : const ToolStyle(mode: StrokeRenderMode.centerline, thinning: 0, opacity: 1, straight: true);
    }
    return switch (s.tool) {
      StrokeTool.pen => const ToolStyle(mode: StrokeRenderMode.outline, thinning: 0.55, opacity: 1),
      StrokeTool.pencil => const ToolStyle(mode: StrokeRenderMode.outline, thinning: 0.3, opacity: 0.78),
      StrokeTool.highlighter => const ToolStyle(
        mode: StrokeRenderMode.centerline,
        thinning: 0,
        opacity: 0.32,
        cap: StrokeCap.butt,
      ),
    };
  }
}

/// Receives path geometry. Lets the same outline code feed a Flutter [Path]
/// for the screen and vector PDF output for export.
abstract interface class PathSink {
  void moveTo(double x, double y);
  void lineTo(double x, double y);
  void quadTo(double cx, double cy, double x, double y);

  /// Exact quarter circle from the current point to (x, y), whose tangent
  /// lines meet at the corner (cx, cy).
  void quarterArcTo(double cx, double cy, double x, double y);
  void addCircle(double cx, double cy, double r);
  void close();
}

/// [PathSink] that builds a Flutter [Path].
class FlutterPathSink implements PathSink {
  final Path path = Path();
  static const _w = math.sqrt1_2;

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);
  @override
  void lineTo(double x, double y) => path.lineTo(x, y);
  @override
  void quadTo(double cx, double cy, double x, double y) => path.quadraticBezierTo(cx, cy, x, y);
  @override
  void quarterArcTo(double cx, double cy, double x, double y) => path.conicTo(cx, cy, x, y, _w);
  @override
  void addCircle(double cx, double cy, double r) => path.addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
  @override
  void close() => path.close();
}

/// Converts point samples into renderable paths.
abstract final class StrokeOutliner {
  /// Returns (and caches on the stroke) the path for [stroke].
  static Path pathFor(Stroke stroke) =>
      stroke.cachedPath ??= build(stroke.points, width: stroke.width, style: ToolStyle.of(stroke));

  static Path build(Float32List pts, {required double width, required ToolStyle style}) {
    final sink = FlutterPathSink();
    emit(sink, pts, width: width, style: style);
    return sink.path;
  }

  /// Writes the geometry of a stroke into [sink].
  static void emit(PathSink sink, Float32List pts, {required double width, required ToolStyle style}) =>
      style.mode == StrokeRenderMode.centerline
      ? (style.straight ? polylineTo(sink, pts) : centerlineTo(sink, pts))
      : outlineTo(sink, pts, width: width, thinning: style.thinning);

  static Path centerline(Float32List pts, {bool straight = false}) {
    final sink = FlutterPathSink();
    straight ? polylineTo(sink, pts) : centerlineTo(sink, pts);
    return sink.path;
  }

  /// Straight segments through the samples, corners kept.
  static void polylineTo(PathSink path, Float32List pts) {
    final n = pts.length ~/ 3;
    path.moveTo(pts[0], pts[1]);
    if (n == 1) return path.lineTo(pts[0] + 0.01, pts[1]);
    for (var i = 1; i < n; i++) {
      path.lineTo(pts[i * 3], pts[i * 3 + 1]);
    }
  }

  /// Smooth open path through the samples (quadratic curves via midpoints).
  static void centerlineTo(PathSink path, Float32List pts) {
    final n = pts.length ~/ 3;
    path.moveTo(pts[0], pts[1]);
    if (n == 1) return path.lineTo(pts[0] + 0.01, pts[1]);
    if (n == 2) return path.lineTo(pts[3], pts[4]);
    for (var i = 1; i < n - 1; i++) {
      final cx = pts[i * 3], cy = pts[i * 3 + 1];
      final nx = pts[(i + 1) * 3], ny = pts[(i + 1) * 3 + 1];
      path.quadTo(cx, cy, (cx + nx) / 2, (cy + ny) / 2);
    }
    path.lineTo(pts[(n - 1) * 3], pts[(n - 1) * 3 + 1]);
  }

  /// Radius at a sample for a given pressure.
  static double radius(double width, double thinning, double pressure) =>
      math.max(0.2, width / 2 * (1 - thinning + 2 * thinning * pressure.clamp(0.0, 1.0)));

  /// Filled variable-width outline with round caps.
  static void outlineTo(PathSink path, Float32List pts, {required double width, required double thinning}) {
    final n = pts.length ~/ 3;
    if (n == 0) return;

    // Radii, lightly smoothed to avoid jitter from noisy pressure.
    final raw = List<double>.generate(n, (i) => radius(width, thinning, pts[i * 3 + 2]));
    final r = List<double>.generate(n, (i) {
      final a = raw[math.max(0, i - 1)], b = raw[i], c = raw[math.min(n - 1, i + 1)];
      return (a + 2 * b + c) / 4;
    });

    if (n == 1 || _length(pts) < 0.5) {
      path.addCircle(pts[0], pts[1], r[0]);
      return;
    }

    // Unit tangents (central differences, falling back to the previous one).
    final tx = Float64List(n), ty = Float64List(n);
    var lastX = 1.0, lastY = 0.0;
    var firstDefined = -1;
    for (var i = 0; i < n; i++) {
      final a = math.max(0, i - 1), b = math.min(n - 1, i + 1);
      var dx = pts[b * 3] - pts[a * 3], dy = pts[b * 3 + 1] - pts[a * 3 + 1];
      final len = math.sqrt(dx * dx + dy * dy);
      if (len < 1e-6) {
        dx = lastX;
        dy = lastY;
      } else {
        dx /= len;
        dy /= len;
        if (firstDefined < 0) firstDefined = i;
      }
      tx[i] = lastX = dx;
      ty[i] = lastY = dy;
    }
    // Leading samples without a direction take the first real one.
    for (var i = 0; i < firstDefined; i++) {
      tx[i] = tx[firstDefined];
      ty[i] = ty[firstDefined];
    }

    final left = List<Offset>.generate(n, (i) => Offset(pts[i * 3] - ty[i] * r[i], pts[i * 3 + 1] + tx[i] * r[i]));
    final right = List<Offset>.generate(n, (i) => Offset(pts[i * 3] + ty[i] * r[i], pts[i * 3 + 1] - tx[i] * r[i]));

    path.moveTo(left[0].dx, left[0].dy);
    _smoothThrough(path, left, forward: true);
    // End cap: left[n-1] -> tip -> right[n-1].
    _cap(
      path,
      Offset(pts[(n - 1) * 3], pts[(n - 1) * 3 + 1]),
      tx[n - 1],
      ty[n - 1],
      r[n - 1],
      left[n - 1],
      right[n - 1],
    );
    _smoothThrough(path, right, forward: false);
    // Start cap: right[0] -> tail -> left[0].
    _cap(path, Offset(pts[0], pts[1]), -tx[0], -ty[0], r[0], right[0], left[0]);
    path.close();
  }

  static void _smoothThrough(PathSink path, List<Offset> side, {required bool forward}) {
    final n = side.length;
    Offset at(int i) => forward ? side[i] : side[n - 1 - i];
    for (var i = 1; i < n - 1; i++) {
      final c = at(i), next = at(i + 1);
      path.quadTo(c.dx, c.dy, (c.dx + next.dx) / 2, (c.dy + next.dy) / 2);
    }
    final last = at(n - 1);
    path.lineTo(last.dx, last.dy);
  }

  /// Semicircular cap from [from] around the point extended in direction
  /// (dx, dy) to [to], as two exact quarter circles.
  static void _cap(PathSink path, Offset center, double dx, double dy, double r, Offset from, Offset to) {
    final tip = Offset(center.dx + dx * r, center.dy + dy * r);
    path
      ..quarterArcTo(from.dx + dx * r, from.dy + dy * r, tip.dx, tip.dy)
      ..quarterArcTo(to.dx + dx * r, to.dy + dy * r, to.dx, to.dy);
  }

  static double _length(Float32List pts) {
    var total = 0.0;
    for (var i = 3; i < pts.length; i += 3) {
      final dx = pts[i] - pts[i - 3], dy = pts[i + 1] - pts[i - 2];
      total += math.sqrt(dx * dx + dy * dy);
      if (total > 1) return total;
    }
    return total;
  }
}
