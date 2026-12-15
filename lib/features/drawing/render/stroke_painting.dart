import 'dart:ui';

import '../geometry/stroke_outliner.dart';
import '../model/stroke.dart';

/// Paints strokes onto a canvas in page coordinates.
abstract final class StrokePainting {
  static final _fill = Paint()
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  static final _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  static void paint(Canvas canvas, Stroke stroke, {Offset offset = Offset.zero, double opacityFactor = 1}) {
    final style = ToolStyle.of(stroke);
    final path = StrokeOutliner.pathFor(stroke);
    final color = Color(stroke.color).withValues(alpha: style.opacity * opacityFactor);
    final shifted = offset == Offset.zero ? path : path.shift(offset);
    if (style.mode == StrokeRenderMode.outline) {
      canvas.drawPath(shifted, _fill..color = color);
    } else {
      canvas.drawPath(
        shifted,
        _line
          ..color = color
          ..strokeWidth = stroke.width
          ..strokeCap = style.cap,
      );
    }
  }

  /// Paints highlighters first so pen ink stays legible on top of them.
  static void paintAll(Canvas canvas, Iterable<Stroke> strokes) {
    for (final s in strokes) {
      if (s.tool == StrokeTool.highlighter) paint(canvas, s);
    }
    for (final s in strokes) {
      if (s.tool != StrokeTool.highlighter) paint(canvas, s);
    }
  }
}
