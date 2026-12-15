import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';

/// The Papyr mark: a sheet with a folded corner and a single ink stroke.
class PapyrLogo extends StatelessWidget {
  const PapyrLogo({super.key, this.size = 22});

  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _LogoPainter(context.colors.accent, context.colors.surface));
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.accent, this.paper);
  final Color accent;
  final Color paper;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final fold = s * 0.28;
    final sheet = Path()
      ..moveTo(s * 0.12, s * 0.06)
      ..lineTo(s * 0.88 - fold, s * 0.06)
      ..lineTo(s * 0.88, s * 0.06 + fold)
      ..lineTo(s * 0.88, s * 0.94)
      ..lineTo(s * 0.12, s * 0.94)
      ..close();
    canvas.drawPath(sheet, Paint()..color = accent);
    final corner = Path()
      ..moveTo(s * 0.88 - fold, s * 0.06)
      ..lineTo(s * 0.88 - fold, s * 0.06 + fold)
      ..lineTo(s * 0.88, s * 0.06 + fold)
      ..close();
    canvas.drawPath(corner, Paint()..color = paper.withValues(alpha: 0.55));
    final stroke = Path()
      ..moveTo(s * 0.26, s * 0.66)
      ..cubicTo(s * 0.36, s * 0.46, s * 0.44, s * 0.80, s * 0.54, s * 0.60)
      ..cubicTo(s * 0.60, s * 0.50, s * 0.66, s * 0.62, s * 0.74, s * 0.52);
    canvas.drawPath(
      stroke,
      Paint()
        ..color = paper
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.075
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_LogoPainter old) => old.accent != accent || old.paper != paper;
}
