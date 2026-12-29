import 'package:flutter/material.dart';

import '../theme.dart';

class BrandMark extends StatelessWidget {
  const BrandMark({
    super.key,
    this.size = 44,
    this.background,
    this.rounded = true,
  });

  final double size;
  final Color? background;
  final bool rounded;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final bg = background ?? colors.pine900;
    return Container(
      width: size,
      height: size,
      decoration: rounded
          ? BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(size * 0.28),
            )
          : BoxDecoration(color: bg, shape: BoxShape.circle),
      child: CustomPaint(
        painter: _BrandPainter(
          accent: colors.amber,
          background: bg,
          spoke: colors.onDeep,
        ),
      ),
    );
  }
}

class _BrandPainter extends CustomPainter {
  const _BrandPainter({
    required this.accent,
    required this.background,
    required this.spoke,
  });

  final Color accent;
  final Color background;
  final Color spoke;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final unit = size.shortestSide / 64.0;
    final amber = Paint()
      ..color = accent
      ..style = PaintingStyle.fill;
    final ring = Paint()
      ..color = accent.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 * unit;
    final spokePaint = Paint()
      ..color = spoke.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6 * unit
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, 19 * unit, ring);
    canvas.drawCircle(center, 12.5 * unit, amber);
    canvas.drawCircle(center, 3.2 * unit, Paint()..color = background);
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
        spokePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BrandPainter oldDelegate) {
    return oldDelegate.accent != accent ||
        oldDelegate.background != background ||
        oldDelegate.spoke != spoke;
  }
}
