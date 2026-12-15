import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

enum ShapeKind {
  line('Line'),
  arrow('Arrow'),
  rectangle('Rectangle'),
  ellipse('Ellipse');

  const ShapeKind(this.label);
  final String label;
}

/// Generates sample points for geometric shapes so they become ordinary
/// strokes (erasable, selectable, exportable).
abstract final class ShapeBuilder {
  /// [constrain] (Shift) snaps lines to 45° and makes rectangles/ellipses square.
  static Float32List build(ShapeKind kind, Offset start, Offset end, {bool constrain = false, double width = 2}) {
    var b = end;
    if (constrain) b = _constrain(kind, start, end);
    final pts = switch (kind) {
      ShapeKind.line => [start, b],
      ShapeKind.arrow => _arrow(start, b, width),
      ShapeKind.rectangle => [start, Offset(b.dx, start.dy), b, Offset(start.dx, b.dy), start],
      ShapeKind.ellipse => _ellipse(Rect.fromPoints(start, b)),
    };
    final out = Float32List(pts.length * 3);
    for (var i = 0; i < pts.length; i++) {
      out[i * 3] = pts[i].dx;
      out[i * 3 + 1] = pts[i].dy;
      out[i * 3 + 2] = 0.5;
    }
    return out;
  }

  static Offset _constrain(ShapeKind kind, Offset a, Offset b) {
    final d = b - a;
    if (kind == ShapeKind.line || kind == ShapeKind.arrow) {
      final angle = (math.atan2(d.dy, d.dx) / (math.pi / 4)).round() * (math.pi / 4);
      return a + Offset(math.cos(angle), math.sin(angle)) * d.distance;
    }
    final side = math.max(d.dx.abs(), d.dy.abs());
    return a + Offset(side * d.dx.sign, side * d.dy.sign);
  }

  static List<Offset> _arrow(Offset a, Offset b, double width) {
    final d = b - a;
    final len = d.distance;
    if (len < 1) return [a, b];
    final head = math.min(len * 0.35, 10 + width * 3);
    final angle = math.atan2(d.dy, d.dx);
    Offset wing(double delta) => b - Offset(math.cos(angle + delta), math.sin(angle + delta)) * head;
    return [a, b, wing(0.45), b, wing(-0.45)];
  }

  static List<Offset> _ellipse(Rect r) {
    const segments = 72;
    return [
      for (var i = 0; i <= segments; i++)
        Offset(
          r.center.dx + r.width / 2 * math.cos(2 * math.pi * i / segments),
          r.center.dy + r.height / 2 * math.sin(2 * math.pi * i / segments),
        ),
    ];
  }
}
