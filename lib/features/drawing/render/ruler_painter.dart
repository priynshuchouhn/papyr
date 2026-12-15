import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../controller/drawing_controller.dart';
import '../model/ruler.dart';

/// Draws the ruler on its page: a translucent straight edge with
/// millimetre ticks, its angle, and turn handles at both ends.
class RulerPainter extends CustomPainter {
  RulerPainter({required this.controller, required this.pageId, required this.zoom, required this.accent})
    : super(repaint: controller);

  final DrawingController controller;
  final String pageId;
  final double zoom;
  final Color accent;

  static const _mm = 72 / 25.4;

  @override
  void paint(Canvas canvas, Size size) {
    final r = controller.ruler;
    if (r == null || r.pageId != pageId) return;
    const l = Ruler.length, t = Ruler.thickness;
    canvas
      ..save()
      ..scale(zoom)
      ..translate(r.center.dx, r.center.dy)
      ..rotate(r.angle);
    final body = RRect.fromRectAndRadius(const Rect.fromLTWH(-l / 2, -t / 2, l, t), const Radius.circular(6));
    canvas
      ..drawRRect(body.shift(const Offset(0, 2)), Paint()..color = const Color(0x22000000))
      ..drawRRect(body, Paint()..color = const Color(0xD9F4F1EA))
      ..drawRRect(
        body,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / zoom
          ..color = const Color(0x55000000),
      );

    // Ticks along both long edges, from the left end.
    final tick = Paint()
      ..color = const Color(0xAA2B2B2B)
      ..strokeWidth = 0.6;
    final count = (l / _mm).floor();
    for (var i = 0; i <= count; i++) {
      final x = -l / 2 + i * _mm;
      final h = i % 10 == 0 ? 11.0 : (i % 5 == 0 ? 7.0 : 4.0);
      canvas
        ..drawLine(Offset(x, -t / 2), Offset(x, -t / 2 + h), tick)
        ..drawLine(Offset(x, t / 2), Offset(x, t / 2 - h), tick);
      if (i % 10 == 0 && i > 0 && i < count) _label(canvas, '${i ~/ 10}', Offset(x, -t / 2 + 17), 7);
    }

    // Angle in the middle, turn handles at the ends.
    _label(canvas, '${r.degrees}°', const Offset(0, 6), 11, color: accent, bold: true);
    for (final side in [-1.0, 1.0]) {
      final c = Offset(side * (l / 2 - Ruler.rotateZone / 2), 6);
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x99404040);
      canvas.drawArc(Rect.fromCircle(center: c, radius: 7), -math.pi * 0.9, math.pi * 1.5, false, arc);
      final tip = c + Offset(7 * math.cos(math.pi * 0.6), 7 * math.sin(math.pi * 0.6));
      canvas.drawPath(
        Path()
          ..moveTo(tip.dx - 3, tip.dy - 1)
          ..lineTo(tip.dx, tip.dy + 2.5)
          ..lineTo(tip.dx + 2.5, tip.dy - 2),
        arc,
      );
    }
    canvas.restore();
  }

  void _label(Canvas canvas, String text, Offset at, double size, {Color? color, bool bold = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: size,
          color: color ?? const Color(0xCC2B2B2B),
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp
      ..paint(canvas, at - Offset(tp.width / 2, tp.height / 2))
      ..dispose();
  }

  @override
  bool shouldRepaint(RulerPainter old) => old.zoom != zoom || old.pageId != pageId || old.accent != accent;
}
