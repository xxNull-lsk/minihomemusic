import 'package:flutter/material.dart';

import '../theme.dart';

class BrandMark extends StatelessWidget {
  const BrandMark({
    super.key,
    this.size = 44,
    this.background = AppColors.pine900,
    this.rounded = true,
  });

  final double size;
  final Color background;
  final bool rounded;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: rounded
          ? BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(size * 0.28),
            )
          : BoxDecoration(color: background, shape: BoxShape.circle),
      child: CustomPaint(painter: _BrandPainter()),
    );
  }
}

class _BrandPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final unit = size.shortestSide / 64.0;
    final amber = Paint()
      ..color = AppColors.amber
      ..style = PaintingStyle.fill;
    final ring = Paint()
      ..color = AppColors.amber.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 * unit;
    final spoke = Paint()
      ..color = const Color(0xFFF4F6EF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6 * unit
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, 19 * unit, ring);
    canvas.drawCircle(center, 12.5 * unit, amber);
    canvas.drawCircle(center, 3.2 * unit, Paint()..color = AppColors.pine900);
    const gap = 13.0;
    const outer = 19.0;
    for (final direction in <Offset>[
      Offset(0, -1),
      Offset(0, 1),
      Offset(-1, 0),
      Offset(1, 0),
    ]) {
      canvas.drawLine(
        center + direction * (gap * unit),
        center + direction * (outer * unit),
        spoke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
