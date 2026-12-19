import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../drawing/tools/tool_settings.dart';

/// Tools drawn as objects on the toolbar.
enum ToolArt {
  pen,
  pencil,
  highlighter,
  eraser,
  lasso,
  laser,
  ruler;

  static ToolArt? of(ToolKind tool) => switch (tool) {
    ToolKind.pen => pen,
    ToolKind.pencil => pencil,
    ToolKind.highlighter => highlighter,
    ToolKind.eraser => eraser,
    ToolKind.lasso => lasso,
    ToolKind.laser => laser,
    _ => null,
  };
}

/// A tool standing on the toolbar's outer edge with its tip towards the
/// page. Changes of [lift] and [color] animate, wherever they come from.
class AnimatedToolArt extends ImplicitlyAnimatedWidget {
  const AnimatedToolArt({
    super.key,
    required this.art,
    required this.color,
    required this.lift,
    this.dock = ToolbarDock.bottom,
    required super.duration,
    super.curve = const Cubic(0.34, 1.45, 0.5, 1),
  });

  final ToolArt art;
  final Color color;

  /// How far the tool's tip is from the page side of the bar.
  final double lift;
  final ToolbarDock dock;

  @override
  AnimatedWidgetBaseState<AnimatedToolArt> createState() => _AnimatedToolArtState();
}

class _AnimatedToolArtState extends AnimatedWidgetBaseState<AnimatedToolArt> {
  Tween<double>? _lift;
  ColorTween? _color;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _lift = visitor(_lift, widget.lift, (v) => Tween<double>(begin: v as double)) as Tween<double>?;
    _color = visitor(_color, widget.color, (v) => ColorTween(begin: v as Color)) as ColorTween?;
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: ToolArtPainter(
      art: widget.art,
      color: _color!.evaluate(animation)!,
      lift: _lift!.evaluate(animation),
      dock: widget.dock,
    ),
    size: Size.infinite,
  );
}

class ToolArtPainter extends CustomPainter {
  ToolArtPainter({required this.art, required this.color, required this.lift, required this.dock});

  final ToolArt art;
  final Color color;
  final double lift;
  final ToolbarDock dock;

  static const width = 28.0;

  static const _barrel = [Color(0xFFC9C9CE), Color(0xFFFDFDFE), Color(0xFFF3F3F5), Color(0xFFB4B4BB)];
  static const _metal = [Color(0xFF8E8E96), Color(0xFFE4E4E8), Color(0xFFBDBDC4), Color(0xFF7C7C85)];
  static const _dark = [Color(0xFF26262B), Color(0xFF6A6A73), Color(0xFF3B3B42), Color(0xFF1B1B1F)];
  static const _sheen = [Color(0x3D000000), Color(0x57FFFFFF), Color(0x00FFFFFF), Color(0x47000000)];

  @override
  void paint(Canvas canvas, Size size) {
    final across = dock.isVertical ? size.width : size.height;
    final along = dock.isVertical ? size.height : size.width;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    // Tools are drawn upright, as on a bar at the bottom; these turn them so
    // that they stand on the edge of the window the bar is on.
    final m = switch (dock) {
      ToolbarDock.bottom => null,
      ToolbarDock.top => (1.0, 0.0, 0.0, -1.0, 0.0, across),
      ToolbarDock.left => (0.0, 1.0, -1.0, 0.0, across, 0.0),
      ToolbarDock.right => (0.0, 1.0, 1.0, 0.0, 0.0, 0.0),
    };
    if (m != null) {
      final (a, b, c, d, e, f) = m;
      canvas.transform(
        (Matrix4.identity()
              ..setEntry(0, 0, a)
              ..setEntry(1, 0, b)
              ..setEntry(0, 1, c)
              ..setEntry(1, 1, d)
              ..setEntry(0, 3, e)
              ..setEntry(1, 3, f))
            .storage,
      );
    }
    canvas.translate((along - width) / 2, lift);
    switch (art) {
      case ToolArt.pen:
        _fill(canvas, _body, _barrel);
        _tint(canvas, _box(3, 35, 25, 40), color);
        _fill(canvas, _cone, _barrel);
        _line(canvas, _cone);
        _tint(canvas, _nib, color);
        _line(canvas, _sides(29));
      case ToolArt.pencil:
        _tint(canvas, _box(3, 27, 25, 80), const Color(0xFFF5B83D));
        canvas.drawPath(
          Path()
            ..moveTo(9.5, 27)
            ..lineTo(9.5, 80)
            ..moveTo(18.5, 27)
            ..lineTo(18.5, 80),
          _pen(const Color(0x598A5A00), 0.7),
        );
        _tint(canvas, _pencilWood, const Color(0xFFF2D9B0));
        _tint(canvas, _pencilLead, color);
      case ToolArt.highlighter:
        _fill(canvas, _body, _barrel);
        _tint(canvas, _box(3, 35, 25, 44), color);
        _fill(canvas, _markerNeck, _dark);
        _tint(canvas, _markerTip, color);
        _line(canvas, _sides(29));
      case ToolArt.eraser:
        _fill(canvas, _body, _barrel);
        _tint(canvas, _rubber, const Color(0xFFF48FA9));
        _fill(canvas, _box(3, 24, 25, 35), _metal);
        canvas.drawPath(
          Path()
            ..moveTo(3, 27.5)
            ..lineTo(25, 27.5)
            ..moveTo(3, 31.5)
            ..lineTo(25, 31.5),
          _pen(const Color(0x2E000000), 0.8),
        );
        _line(canvas, _sides(35));
      case ToolArt.lasso:
        _fill(canvas, _body, _barrel);
        _fill(canvas, _lassoNeck, _metal);
        const loop = Rect.fromLTRB(4.5, 2, 23.5, 16);
        const dashes = 7;
        for (var i = 0; i < dashes; i++) {
          canvas.drawArc(
            loop,
            i * 2 * math.pi / dashes,
            math.pi / dashes,
            false,
            _pen(const Color(0xFF3B7DE0), 2.2)..strokeCap = StrokeCap.round,
          );
        }
        _line(canvas, _sides(29));
      case ToolArt.laser:
        _fill(canvas, _body, _dark);
        _fill(canvas, _laserNeck, _metal);
        canvas
          ..drawCircle(const Offset(14, 7.5), 7, Paint()..color = color.withValues(alpha: 0.22))
          ..drawCircle(const Offset(14, 7.5), 4, Paint()..color = color)
          ..drawCircle(const Offset(12.9, 6.3), 1.2, Paint()..color = const Color(0xD9FFFFFF))
          ..drawRRect(RRect.fromLTRBR(11, 36, 17, 45, const Radius.circular(3)), Paint()..color = color);
      case ToolArt.ruler:
        _fill(canvas, _ruler, _metal);
        canvas.drawPath(_ruler, Paint()..color = const Color(0x73FFFFFF));
        final marks = Path();
        for (var i = 0; i < 15; i++) {
          marks
            ..moveTo(3, 8.0 + i * 5)
            ..lineTo(i % 3 == 0 ? 12 : 8, 8.0 + i * 5);
        }
        canvas.drawPath(marks, _pen(const Color(0xFF3A3A40), 0.9));
        _line(canvas, _ruler);
    }
    canvas.restore();
  }

  static Paint _pen(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;

  /// Light falling on a round barrel from the left.
  static Paint _round(List<Color> colors) =>
      Paint()..shader = ui.Gradient.linear(const Offset(3, 0), const Offset(25, 0), colors, const [0, 0.25, 0.57, 1]);

  static final _barrelPaint = _round(_barrel), _metalPaint = _round(_metal), _darkPaint = _round(_dark);
  static final _sheenPaint = _round(_sheen);

  void _fill(Canvas canvas, Path path, List<Color> colors) => canvas.drawPath(
    path,
    identical(colors, _barrel) ? _barrelPaint : (identical(colors, _metal) ? _metalPaint : _darkPaint),
  );

  void _tint(Canvas canvas, Path path, Color color) => canvas
    ..drawPath(path, Paint()..color = color)
    ..drawPath(path, _sheenPaint);

  void _line(Canvas canvas, Path path) => canvas.drawPath(path, _pen(const Color(0x33000000), 0.6));

  static Path _box(double l, double t, double r, double b) => Path()..addRect(Rect.fromLTRB(l, t, r, b));

  static Path _sides(double top) => Path()
    ..moveTo(3, 80)
    ..lineTo(3, top)
    ..moveTo(25, 80)
    ..lineTo(25, top);

  static final _body = _box(3, 29, 25, 80);
  static final _cone = Path()
    ..moveTo(3, 29)
    ..cubicTo(3, 21, 10, 16, 11, 9)
    ..lineTo(17, 9)
    ..cubicTo(18, 16, 25, 21, 25, 29)
    ..close();
  static final _nib = Path()
    ..moveTo(11.4, 9)
    ..lineTo(13.1, 1.4)
    ..quadraticBezierTo(14, -0.2, 14.9, 1.4)
    ..lineTo(16.6, 9)
    ..close();
  static final _pencilWood = Path()
    ..moveTo(3, 29)
    ..lineTo(14, 1)
    ..lineTo(25, 29)
    ..quadraticBezierTo(22, 25.5, 18.5, 29)
    ..quadraticBezierTo(14, 25.5, 9.5, 29)
    ..quadraticBezierTo(6, 25.5, 3, 29)
    ..close();
  static final _pencilLead = Path()
    ..moveTo(11, 8.6)
    ..lineTo(14, 1)
    ..lineTo(17, 8.6)
    ..quadraticBezierTo(14, 10.2, 11, 8.6)
    ..close();
  static final _markerNeck = Path()
    ..moveTo(3, 29)
    ..lineTo(3, 25)
    ..quadraticBezierTo(3, 21, 8, 19)
    ..lineTo(8, 15)
    ..lineTo(20, 15)
    ..lineTo(20, 19)
    ..quadraticBezierTo(25, 21, 25, 25)
    ..lineTo(25, 29)
    ..close();
  static final _markerTip = Path()
    ..moveTo(9, 15)
    ..lineTo(9, 7)
    ..lineTo(19, 1)
    ..lineTo(19, 15)
    ..close();
  static final _rubber = Path()
    ..moveTo(3, 26)
    ..lineTo(3, 12)
    ..arcToPoint(const Offset(25, 12), radius: const Radius.circular(11))
    ..lineTo(25, 26)
    ..close();
  static final _lassoNeck = Path()
    ..moveTo(3, 29)
    ..cubicTo(3, 23, 10, 21, 11, 17)
    ..lineTo(17, 17)
    ..cubicTo(18, 21, 25, 23, 25, 29)
    ..close();
  static final _laserNeck = Path()
    ..moveTo(3, 29)
    ..cubicTo(3, 22, 8, 20, 9, 12)
    ..lineTo(19, 12)
    ..cubicTo(20, 20, 25, 22, 25, 29)
    ..close();
  static final _ruler = Path()
    ..addRRect(
      RRect.fromLTRBAndCorners(3, 1, 25, 80, topLeft: const Radius.circular(4), topRight: const Radius.circular(4)),
    );

  @override
  bool shouldRepaint(ToolArtPainter old) =>
      old.art != art || old.color != color || old.lift != lift || old.dock != dock;
}

/// A short wavy stroke [width] thick, for choosing a thickness.
class StrokeSamplePainter extends CustomPainter {
  const StrokeSamplePainter({required this.width, required this.color});
  final double width;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate(size.width / 2 - 17, size.height / 2 - 14)
      ..drawPath(
        Path()
          ..moveTo(7, 19)
          ..cubicTo(11, 5, 15, 8, 17, 14)
          ..cubicTo(19, 20, 24, 22, 27, 9),
        ToolArtPainter._pen(color, width)..strokeCap = StrokeCap.round,
      );
  }

  @override
  bool shouldRepaint(StrokeSamplePainter old) => old.width != width || old.color != color;
}
