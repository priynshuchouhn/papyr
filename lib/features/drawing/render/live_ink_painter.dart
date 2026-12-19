import 'package:flutter/widgets.dart';

import '../controller/drawing_controller.dart';
import '../geometry/stroke_outliner.dart';
import '../model/stroke.dart';
import 'stroke_painting.dart';

/// Paints the in-progress gesture for one page: current stroke, shape
/// preview, eraser cursor, lasso, marquee, selection and dragged strokes.
/// It is the only layer that repaints on every pointer move.
class LiveInkPainter extends CustomPainter {
  LiveInkPainter({required this.controller, required this.pageId, required this.zoom, required this.accent})
    : super(repaint: Listenable.merge([controller.live, controller]));

  final DrawingController controller;
  final String pageId;
  final double zoom;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final live = controller.live;
    final selection = controller.selection;
    final onThisPage = live.pageId == pageId;
    if (!onThisPage && selection?.pageId != pageId) return;

    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(zoom);

    if (onThisPage) {
      final tool = live.strokeTool;
      if (tool != null && !live.buffer.isEmpty) {
        final style = ToolStyle.of(
          Stroke(id: '', tool: tool, color: live.color, width: 1, points: live.buffer.toFloat32List()),
        );
        final path = StrokeOutliner.build(live.buffer.toFloat32List(), width: live.width, style: style);
        final paint = Paint()
          ..color = Color(live.color).withValues(alpha: style.opacity)
          ..isAntiAlias = true;
        if (style.mode == StrokeRenderMode.outline) {
          canvas.drawPath(path, paint);
        } else {
          canvas.drawPath(
            path,
            paint
              ..style = PaintingStyle.stroke
              ..strokeWidth = live.width
              ..strokeCap = style.cap
              ..strokeJoin = StrokeJoin.round,
          );
        }
      }
      final shape = live.shapePoints;
      if (shape != null) {
        canvas.drawPath(
          StrokeOutliner.centerline(shape, straight: true),
          Paint()
            ..color = Color(live.color)
                .withValues(alpha: InkOpacity.of(live.color, live.strokeTool == StrokeTool.highlighter ? 0.45 : 1))
            ..style = PaintingStyle.stroke
            ..strokeWidth = live.width
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
      final moving = live.moving;
      if (moving != null) {
        for (final s in moving) {
          StrokePainting.paint(canvas, s, offset: live.moveDelta);
        }
      }
      final lasso = live.lasso;
      if (lasso != null && lasso.length > 1) {
        final path = Path()..addPolygon(lasso, true);
        canvas
          ..drawPath(path, Paint()..color = accent.withValues(alpha: 0.06))
          ..drawPath(_dashed(path, 5 / zoom, 4 / zoom), _outline(accent));
      }
      final marquee = live.marquee;
      if (marquee != null) {
        canvas
          ..drawRect(marquee, Paint()..color = accent.withValues(alpha: 0.06))
          ..drawPath(_dashed(Path()..addRect(marquee), 5 / zoom, 4 / zoom), _outline(accent));
      }
      final eraser = live.eraserAt;
      if (eraser != null) {
        canvas
          ..drawCircle(eraser, live.eraserRadius, Paint()..color = const Color(0x14000000))
          ..drawCircle(eraser, live.eraserRadius, _outline(const Color(0x99000000)));
      }
    }

    if (selection != null && selection.pageId == pageId && controller.cropping == null) {
      final bounds = live.resizeRect ?? selection.bounds.shift(live.moving != null ? live.moveDelta : Offset.zero);
      final rect = bounds.inflate(4 / zoom);
      canvas
        ..drawRect(rect, Paint()..color = accent.withValues(alpha: 0.05))
        ..drawPath(_dashed(Path()..addRect(rect), 6 / zoom, 4 / zoom), _outline(accent));
      final handle = Paint()..color = accent;
      for (final c in [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight]) {
        canvas.drawCircle(c, 3.5 / zoom, handle);
      }
      if (selection.isSingleItem) {
        // The corner that resizes an image or text box.
        canvas
          ..drawCircle(rect.bottomRight, 6 / zoom, Paint()..color = const Color(0xFFFFFFFF))
          ..drawCircle(rect.bottomRight, 6 / zoom, _outline(accent))
          ..drawCircle(rect.bottomRight, 3 / zoom, handle);
      }
    }
    canvas.restore();
  }

  Paint _outline(Color color) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2 / zoom;

  static Path _dashed(Path source, double dash, double gap) {
    final out = Path();
    for (final metric in source.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        out.addPath(metric.extractPath(d, d + dash), Offset.zero);
        d += dash + gap;
      }
    }
    return out;
  }

  @override
  bool shouldRepaint(LiveInkPainter old) => old.pageId != pageId || old.zoom != zoom || old.accent != accent;
}
