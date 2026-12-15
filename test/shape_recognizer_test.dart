import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/features/drawing/geometry/shape_recognizer.dart';

/// A hand-drawn version of [outline]: sampled every 2 pt with wobble.
List<Offset> sketch(List<Offset> outline, {double wobble = 2.5, int seed = 1, double overshoot = 0}) {
  final rnd = math.Random(seed);
  final out = <Offset>[];
  for (var i = 1; i < outline.length; i++) {
    final a = outline[i - 1], b = outline[i];
    final n = math.max(1, ((b - a).distance / 2).round());
    for (var k = 0; k < n; k++) {
      final p = Offset.lerp(a, b, k / n)!;
      final drift = math.sin((out.length) / 9) * wobble;
      out.add(p + Offset(drift + rnd.nextDouble() - 0.5, -drift * 0.6 + rnd.nextDouble() - 0.5));
    }
  }
  out.add(outline.last + Offset(overshoot, overshoot / 2));
  return out;
}

List<Offset> ellipse(Offset c, double rx, double ry, {double turns = 1.0, double start = 0}) => [
  for (var i = 0; i <= 90 * turns; i++)
    c + Offset(rx * math.cos(start + 2 * math.pi * i / 90), ry * math.sin(start + 2 * math.pi * i / 90)),
];

void main() {
  RecognizedKind? kind(List<Offset> pts) => ShapeRecognizer.recognize(pts)?.kind;

  test('lines, even shaky ones, become straight lines between the ends', () {
    final shape = ShapeRecognizer.recognize(sketch([const Offset(20, 30), const Offset(320, 110)]))!;
    expect(shape.kind, RecognizedKind.line);
    expect((shape.points.first - const Offset(20, 30)).distance, lessThan(4));
  });

  test('rectangles become true rectangles; level ones stay level', () {
    const r = [Offset(50, 50), Offset(250, 52), Offset(248, 170), Offset(52, 168), Offset(50, 50)];
    final shape = ShapeRecognizer.recognize(sketch(r, overshoot: 6))!;
    expect(shape.kind, RecognizedKind.rectangle);
    expect(shape.points[0].dy, closeTo(shape.points[1].dy, 0.01), reason: 'top edge exactly level');
    expect(shape.points[1].dx, closeTo(shape.points[2].dx, 0.01));
  });

  test('a tilted square stays tilted', () {
    final c = const Offset(200, 200);
    final pts = [for (var i = 0; i <= 4; i++) c + Offset.fromDirection(math.pi / 4 + i * math.pi / 2 + 0.5, 100)];
    final shape = ShapeRecognizer.recognize(sketch(pts, seed: 3))!;
    expect(shape.kind, RecognizedKind.rectangle);
    final edge = shape.points[1] - shape.points[0];
    final angle = math.atan2(edge.dy, edge.dx) % (math.pi / 2);
    expect(angle, isNot(closeTo(0, 0.1)));
  });

  test('triangles, circles and ellipses', () {
    expect(
      kind(sketch(const [Offset(100, 20), Offset(180, 160), Offset(20, 160), Offset(100, 20)])),
      RecognizedKind.triangle,
    );
    expect(kind(sketch(ellipse(const Offset(150, 150), 80, 78), wobble: 2)), RecognizedKind.circle);
    expect(kind(sketch(ellipse(const Offset(150, 150), 120, 60, start: 1), wobble: 2)), RecognizedKind.ellipse);
  });

  test('open zigzags straighten; scribbles and handwriting are left alone', () {
    expect(kind(sketch(const [Offset(20, 100), Offset(80, 20), Offset(140, 100)])), RecognizedKind.polyline);
    final rnd = math.Random(7);
    final scribble = [for (var i = 0; i < 200; i++) Offset(rnd.nextDouble() * 200, rnd.nextDouble() * 200)];
    expect(kind(scribble), isNull);
    // Cursive-like loops: a wave of small circles along a line.
    final cursive = [for (var i = 0; i < 300; i++) Offset(i * 1.0 + 12 * math.cos(i / 8), 100 + 12 * math.sin(i / 8))];
    expect(kind(cursive), isNull);
  });
}
