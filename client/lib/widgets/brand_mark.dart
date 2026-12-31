import 'package:flutter/material.dart';

import '../theme.dart';

/// The MiniHomeMusic app mark: a rounded squircle with a luminous record and
/// sound-ripple emblem. Liquid glass uses a bright blue gradient tile with a
/// pure white glyph so the mark stays crisp on the blue sidebar and backdrop.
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
    final glass = colors.isLiquidGlass;
    final bg = background ?? colors.pine900;
    final radius = BorderRadius.circular(size * 0.30);
    final border = Border.all(
      color: Colors.white.withValues(alpha: 0.42),
      width: (size * 0.045).clamp(0.8, 1.8),
    );
    final decoration = glass && background == null
        ? BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[
                Color(0xFF64B5F6),
                Color(0xFF1976D2),
                Color(0xFF0D47A1),
              ],
              stops: <double>[0.0, 0.52, 1.0],
            ),
            borderRadius: rounded ? radius : null,
            shape: rounded ? BoxShape.rectangle : BoxShape.circle,
            border: border,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: const Color(0xFF0D47A1).withValues(alpha: 0.30),
                blurRadius: size * 0.36,
                offset: Offset(0, size * 0.16),
              ),
            ],
          )
        : BoxDecoration(
            color: bg,
            borderRadius: rounded ? radius : null,
            shape: rounded ? BoxShape.rectangle : BoxShape.circle,
            border: glass ? border : null,
          );
    return Container(
      width: size,
      height: size,
      decoration: decoration,
      child: ClipRRect(
        borderRadius: rounded ? radius : BorderRadius.circular(size),
        child: CustomPaint(
          painter: _BrandPainter(
            primary: glass ? Colors.white : colors.onDeep,
            secondary: glass ? colors.glowB : colors.amber,
            hole: glass ? colors.pine900 : bg,
            gloss: glass,
          ),
        ),
      ),
    );
  }
}

class _BrandPainter extends CustomPainter {
  const _BrandPainter({
    required this.primary,
    required this.secondary,
    required this.hole,
    required this.gloss,
  });

  final Color primary;
  final Color secondary;
  final Color hole;
  final bool gloss;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final unit = size.shortestSide / 64.0;

    if (gloss) {
      // Soft diagonal sheen across the upper-left of the glass tile.
      final sheenRect = Offset.zero & size;
      canvas.drawRect(
        sheenRect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.center,
            colors: <Color>[Color(0x4DFFFFFF), Color(0x00FFFFFF)],
          ).createShader(sheenRect),
      );
    }

    // Outer rim.
    canvas.drawCircle(
      center,
      18.6 * unit,
      Paint()
        ..color = primary.withValues(alpha: 0.96)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1 * unit,
    );

    // Fine concentric groove.
    canvas.drawCircle(
      center,
      14.0 * unit,
      Paint()
        ..color = secondary.withValues(alpha: 0.80)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * unit,
    );

    // Centre disc with a spindle hole.
    canvas.drawCircle(center, 6.3 * unit, Paint()..color = primary);
    canvas.drawCircle(center, 2.2 * unit, Paint()..color = hole);

    // Four cardinal ticks and four diagonal dots read as a sound ripple.
    final tickPaint = Paint()
      ..color = primary.withValues(alpha: 0.96)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.1 * unit;
    final dotPaint = Paint()..color = secondary.withValues(alpha: 0.95);
    for (final direction in <Offset>[
      Offset(0, -1),
      Offset(1, 0),
      Offset(0, 1),
      Offset(-1, 0),
    ]) {
      canvas.drawLine(
        center + direction * (21.2 * unit),
        center + direction * (23.8 * unit),
        tickPaint,
      );
    }
    const diagonal = 0.70710678;
    for (final direction in <Offset>[
      Offset(-diagonal, -diagonal),
      Offset(diagonal, -diagonal),
      Offset(diagonal, diagonal),
      Offset(-diagonal, diagonal),
    ]) {
      canvas.drawCircle(
        center + direction * (20.4 * unit),
        1.15 * unit,
        dotPaint,
      );
    }

    // Subtle top-left highlight arc on the rim.
    if (gloss) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: 16.3 * unit),
        -2.55,
        1.15,
        false,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1.35 * unit,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BrandPainter oldDelegate) {
    return oldDelegate.primary != primary ||
        oldDelegate.secondary != secondary ||
        oldDelegate.hole != hole ||
        oldDelegate.gloss != gloss;
  }
}
