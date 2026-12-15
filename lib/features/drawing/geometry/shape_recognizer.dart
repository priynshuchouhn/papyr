import 'dart:math' as math;
import 'dart:ui';

enum RecognizedKind { line, polyline, triangle, rectangle, polygon, ellipse, circle }

/// A freehand stroke recognised as a clean shape.
class RecognizedShape {
  const RecognizedShape(this.kind, this.points);
  final RecognizedKind kind;

  /// The clean outline (closed shapes repeat their first point at the end).
  final List<Offset> points;
}

/// Turns a hand-drawn stroke into a straight line, a polyline, a triangle,
/// a rectangle, another polygon, an ellipse or a circle, when it is close
/// enough to one. Used when the pen is held still at the end of a stroke.
abstract final class ShapeRecognizer {
  /// Maximum average distance from the stroke to the shape, as a fraction
  /// of the shape's size.
  static const tolerance = 0.045;

  static RecognizedShape? recognize(List<Offset> raw) {
    final pts = _dedupe(raw);
    if (pts.length < 3) {
      return pts.length == 2 && (pts.last - pts.first).distance > 4
          ? RecognizedShape(RecognizedKind.line, [pts.first, pts.last])
          : null;
    }
    final length = _length(pts);
    final bounds = _bounds(pts);
    final size = math.max(bounds.longestSide, 1.0);
    if (length < 8) return null;

    // Straight line: the stroke stays close to the segment between its ends.
    final a = pts.first, b = pts.last;
    if ((b - a).distance > 0.8 * length && _meanDistanceToPolyline(pts, [a, b]) < tolerance * (b - a).distance) {
      return RecognizedShape(RecognizedKind.line, [a, b]);
    }

    final closed = (b - a).distance < 0.22 * length;
    if (!closed) {
      final simple = _rdp(pts, 0.08 * size);
      // Handwriting wanders far more than the straightened version of it.
      if (simple.length <= 5 &&
          length < 1.25 * _length(simple) &&
          _meanDistanceToPolyline(pts, simple) < tolerance * size) {
        return RecognizedShape(RecognizedKind.polyline, simple);
      }
      return null;
    }

    // Closed: compare the best polygon with the best ellipse.
    final ring = [...pts, pts.first];
    final corners = _corners(ring, size);
    RecognizedShape? polygon;
    var polygonError = double.infinity;
    if (corners.length >= 3 && corners.length <= 6) {
      final outline = [...corners, corners.first];
      polygonError = _meanDistanceToPolyline(ring, outline) / size;
      polygon = switch (corners.length) {
        3 => RecognizedShape(RecognizedKind.triangle, outline),
        4 => _rectangleOrQuad(corners),
        _ => RecognizedShape(RecognizedKind.polygon, outline),
      };
    }
    final ellipse = _ellipseFit(pts);
    final ellipseError = ellipse.$2;
    // The stroke goes round about once (not loops upon loops).
    bool once(RecognizedShape shape) => length < 1.4 * _length(shape.points);
    if (polygon != null && polygonError <= ellipseError && polygonError < tolerance && once(polygon)) return polygon;
    if (ellipseError < tolerance && once(ellipse.$1)) return ellipse.$1;
    return null;
  }

  // ------------------------------------------------------------- ellipse

  static (RecognizedShape, double) _ellipseFit(List<Offset> pts) {
    final r = _bounds(pts);
    final c = r.center;
    var rx = r.width / 2, ry = r.height / 2;
    final circle = (rx - ry).abs() < 0.12 * math.max(rx, ry);
    if (circle) rx = ry = (rx + ry) / 2;
    if (rx < 1 || ry < 1) return (const RecognizedShape(RecognizedKind.ellipse, []), double.infinity);
    var error = 0.0;
    for (final p in pts) {
      final dx = (p.dx - c.dx) / rx, dy = (p.dy - c.dy) / ry;
      // Radial distance from the curve, in points.
      error += (math.sqrt(dx * dx + dy * dy) - 1).abs() * (rx + ry) / 2;
    }
    error /= pts.length * math.max(r.longestSide, 1);
    // Ellipses must actually go round: angles covered by the stroke.
    final covered = <int>{
      for (final p in pts) ((math.atan2(p.dy - c.dy, p.dx - c.dx) + math.pi) / (math.pi / 6)).floor(),
    };
    if (covered.length < 11) error = double.infinity;
    const segments = 72;
    final outline = [
      for (var i = 0; i <= segments; i++)
        Offset(c.dx + rx * math.cos(2 * math.pi * i / segments), c.dy + ry * math.sin(2 * math.pi * i / segments)),
    ];
    return (RecognizedShape(circle ? RecognizedKind.circle : RecognizedKind.ellipse, outline), error);
  }

  // ------------------------------------------------------------- polygons

  /// Corners of a closed stroke: simplify, then merge corners that are
  /// nearly straight or very close together.
  static List<Offset> _corners(List<Offset> ring, double size) {
    // Start the simplification at the point farthest from the start, so the
    // place where the stroke closes is not mistaken for a corner.
    var simple = _rdp(ring, 0.06 * size);
    if (simple.length > 1 && (simple.first - simple.last).distance < 0.15 * size) simple.removeLast();
    var changed = true;
    while (changed && simple.length > 3) {
      changed = false;
      for (var i = 0; i < simple.length; i++) {
        final prev = simple[(i - 1 + simple.length) % simple.length];
        final cur = simple[i];
        final next = simple[(i + 1) % simple.length];
        final turn = _turnAngle(prev, cur, next);
        if (turn < 0.35 || (cur - prev).distance < 0.12 * size) {
          simple = [...simple]..removeAt(i);
          changed = true;
          break;
        }
      }
    }
    return simple;
  }

  static double _turnAngle(Offset a, Offset b, Offset c) {
    final u = b - a, v = c - b;
    if (u.distance < 1e-6 || v.distance < 1e-6) return 0;
    final cos = ((u.dx * v.dx + u.dy * v.dy) / (u.distance * v.distance)).clamp(-1.0, 1.0);
    return math.acos(cos);
  }

  /// Four corners with near-right angles become a true rectangle, keeping
  /// the angle the user drew it at; otherwise a straightened quadrilateral.
  static RecognizedShape _rectangleOrQuad(List<Offset> c) {
    final square = [
      for (var i = 0; i < 4; i++) (_turnAngle(c[(i + 3) % 4], c[i], c[(i + 1) % 4]) - math.pi / 2).abs() < 0.3,
    ].every((ok) => ok);
    if (!square) return RecognizedShape(RecognizedKind.polygon, [...c, c.first]);
    var angle = math.atan2(c[1].dy - c[0].dy, c[1].dx - c[0].dx);
    // Within 6° of level counts as level.
    final level = (angle / (math.pi / 2)).roundToDouble() * (math.pi / 2);
    if ((angle - level).abs() < 0.1) angle = level;
    final ux = Offset(math.cos(angle), math.sin(angle)), uy = Offset(-ux.dy, ux.dx);
    final centre = c.reduce((x, y) => x + y) / 4;
    double dot(Offset p, Offset u) => (p - centre).dx * u.dx + (p - centre).dy * u.dy;
    final xs = c.map((p) => dot(p, ux)).toList(), ys = c.map((p) => dot(p, uy)).toList();
    final hw = (xs.map((v) => v.abs()).reduce((a, b) => a + b)) / 4;
    final hh = (ys.map((v) => v.abs()).reduce((a, b) => a + b)) / 4;
    Offset at(double x, double y) => centre + ux * x + uy * y;
    final rect = [at(-hw, -hh), at(hw, -hh), at(hw, hh), at(-hw, hh)];
    return RecognizedShape(RecognizedKind.rectangle, [...rect, rect.first]);
  }

  // -------------------------------------------------------------- helpers

  static List<Offset> _dedupe(List<Offset> pts) {
    final out = <Offset>[];
    for (final p in pts) {
      if (out.isEmpty || (out.last - p).distance > 0.5) out.add(p);
    }
    return out;
  }

  static double _length(List<Offset> pts) {
    var l = 0.0;
    for (var i = 1; i < pts.length; i++) {
      l += (pts[i] - pts[i - 1]).distance;
    }
    return l;
  }

  static Rect _bounds(List<Offset> pts) {
    var r = Rect.fromLTRB(pts.first.dx, pts.first.dy, pts.first.dx, pts.first.dy);
    for (final p in pts) {
      r = r.expandToInclude(Rect.fromLTWH(p.dx, p.dy, 0, 0));
    }
    return r;
  }

  /// Ramer–Douglas–Peucker simplification.
  static List<Offset> _rdp(List<Offset> pts, double epsilon) {
    if (pts.length < 3) return [...pts];
    var maxD = 0.0;
    var index = 0;
    for (var i = 1; i < pts.length - 1; i++) {
      final d = _distanceToSegment(pts[i], pts.first, pts.last);
      if (d > maxD) {
        maxD = d;
        index = i;
      }
    }
    if (maxD <= epsilon) return [pts.first, pts.last];
    final left = _rdp(pts.sublist(0, index + 1), epsilon);
    final right = _rdp(pts.sublist(index), epsilon);
    return [...left.sublist(0, left.length - 1), ...right];
  }

  static double _distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 == 0) return (p - a).distance;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  static double _meanDistanceToPolyline(List<Offset> pts, List<Offset> line) {
    var total = 0.0;
    for (final p in pts) {
      var best = double.infinity;
      for (var i = 1; i < line.length; i++) {
        best = math.min(best, _distanceToSegment(p, line[i - 1], line[i]));
      }
      total += best;
    }
    return total / pts.length;
  }
}
