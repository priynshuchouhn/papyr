import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../../core/models/page_spec.dart';
import 'paper_geometry.dart';

/// Paper colours. Pages stay light in dark mode, like real paper; the app
/// chrome around them goes dark.
abstract final class PaperColors {
  static const paper = Color(0xFFFFFEFB);
  static const line = Color(0xFFD9DEE8);
  static const faint = Color(0xFFE9ECF2);
  static const strong = Color(0xFFAEB6C6);
  static const margin = Color(0xFFF0C9C9);
  static const dot = Color(0xFFBFC6D4);
  static const label = Color(0xFF98A1B3);

  static Color of(PaperInk ink) => switch (ink) {
    PaperInk.line => line,
    PaperInk.faint => faint,
    PaperInk.strong => strong,
    PaperInk.margin => margin,
  };
}

/// Draws paper patterns and templates in page coordinates.
class PaperPainter extends CustomPainter {
  const PaperPainter({required this.background, required this.zoom, this.paintPaper = true, this.preview = false});

  final PageBackground background;
  final double zoom;
  final bool paintPaper;

  /// Small previews (pickers, thumbnails): keep lines at least a pixel wide
  /// so a whole page stays legible when shrunk.
  final bool preview;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(zoom);
    paintPattern(
      canvas,
      Size(size.width / zoom, size.height / zoom),
      background,
      paintPaper: paintPaper,
      zoom: zoom,
      preview: preview,
    );
    canvas.restore();
  }

  /// Shared with thumbnail rendering. [size] is the page size in points.
  static void paintPattern(
    Canvas canvas,
    Size size,
    PageBackground background, {
    bool paintPaper = true,
    double zoom = 1,
    bool preview = false,
  }) {
    if (paintPaper) canvas.drawRect(Offset.zero & size, Paint()..color = PaperColors.paper);
    final geo = PaperGeometry.of(size, background);
    if (geo.isEmpty) return;
    // Hairlines that stay ~1px on screen at any zoom, never thicker than
    // 0.75pt on a page (previews may go thicker so they stay visible).
    final hair = preview ? 1 / zoom : (1 / zoom).clamp(0.2, 0.75);
    final paints = {
      for (final ink in PaperInk.values)
        ink: Paint()
          ..color = PaperColors.of(ink)
          ..strokeWidth = ink == PaperInk.strong ? hair * 1.4 : hair,
    };
    for (final l in geo.lines) {
      canvas.drawLine(l.a, l.b, paints[l.ink]!);
    }
    if (geo.dots.isNotEmpty) {
      final pts = Float32List(geo.dots.length * 2);
      for (var i = 0; i < geo.dots.length; i++) {
        pts[i * 2] = geo.dots[i].dx;
        pts[i * 2 + 1] = geo.dots[i].dy;
      }
      canvas.drawRawPoints(
        ui.PointMode.points,
        pts,
        Paint()
          ..color = PaperColors.dot
          ..strokeWidth = preview ? 1.6 / zoom : (2.2 / zoom).clamp(1.2, 2.2)
          ..strokeCap = StrokeCap.round,
      );
    }
    for (final label in geo.labels) {
      final painter = TextPainter(
        text: TextSpan(
          text: label.text,
          style: TextStyle(fontSize: label.size, color: PaperColors.label, height: 1),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, label.at);
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(PaperPainter old) =>
      old.background != background || old.zoom != zoom || old.paintPaper != paintPaper || old.preview != preview;
}
