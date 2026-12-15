import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controller/laser_trail.dart';
import '../tools/tool_settings.dart';

/// Paints the laser trail and pointer dot for one page. Sizes are in screen
/// pixels, so the laser looks the same at every zoom.
class LaserPainter extends CustomPainter {
  LaserPainter({required this.laser, required this.settings, required this.pageId, required this.zoom})
    : super(repaint: Listenable.merge([laser, settings]));

  final LaserTrail laser;
  final ToolSettings settings;
  final String pageId;
  final double zoom;

  Color get color => Color(settings.laserColor);

  /// Trail width in screen pixels when fresh.
  static const width = 5.0;

  /// Segments are grouped into this many fade levels, one path each, so a
  /// long trail costs a handful of draw calls instead of one per segment.
  static const _levels = 8;

  @override
  void paint(Canvas canvas, Size size) {
    if (!laser.isVisible) return;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    Offset toScreen(Offset p) => p * zoom;

    for (final stroke in laser.strokes) {
      if (stroke.pageId != pageId || stroke.points.isEmpty) continue;
      final pts = stroke.points;
      final paths = List.generate(_levels, (_) => Path());
      final used = List.filled(_levels, false);
      for (var i = 1; i < pts.length; i++) {
        final s = laser.strength(stroke.times[i]);
        if (s <= 0) continue;
        final level = math.min(_levels - 1, (s * _levels).floor());
        used[level] = true;
        paths[level]
          ..moveTo(toScreen(pts[i - 1]).dx, toScreen(pts[i - 1]).dy)
          ..lineTo(toScreen(pts[i]).dx, toScreen(pts[i]).dy);
      }
      for (var level = 0; level < _levels; level++) {
        if (used[level]) _glow(canvas, paths[level], (level + 1) / _levels);
      }
      if (stroke.active) _dot(canvas, toScreen(pts.last), 1);
    }
    final hover = laser.hoverAt;
    if (hover != null && laser.hoverPage == pageId) _dot(canvas, toScreen(hover), 1);
    canvas.restore();
  }

  void _glow(Canvas canvas, Path path, double s) {
    final w = width * (0.35 + 0.65 * s);
    canvas
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = w * 2.6
          ..color = color.withValues(alpha: 0.35 * s)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      )
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = w
          ..color = color.withValues(alpha: s),
      )
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = w * 0.3
          ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.4 * s),
      );
  }

  void _dot(Canvas canvas, Offset at, double s) {
    canvas
      ..drawCircle(
        at,
        width * 2.2,
        Paint()
          ..color = color.withValues(alpha: 0.35 * s)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      )
      ..drawCircle(at, width * 0.9, Paint()..color = color.withValues(alpha: s))
      ..drawCircle(at, width * 0.4, Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.8 * s));
  }

  @override
  bool shouldRepaint(LaserPainter old) =>
      old.laser != laser || old.settings != settings || old.pageId != pageId || old.zoom != zoom;
}
