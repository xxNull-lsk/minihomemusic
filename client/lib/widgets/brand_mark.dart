import 'package:flutter/material.dart';

/// The MiniHomeMusic app mark: a flat liquid-glass squircle with a centred
/// vinyl record and a minimal tonearm stroke. The artwork mirrors
/// `assets/brand/app_icon.svg` so the in-app mark and the platform launcher
/// icons stay identical.
class BrandMark extends StatelessWidget {
  const BrandMark({
    super.key,
    this.size = 44,
    this.background,
    this.rounded = true,
  });

  final double size;

  /// Optional flat tile tint. The default keeps the calm blue glass tone.
  final Color? background;
  final bool rounded;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _BrandPainter(tint: background, rounded: rounded),
      ),
    );
  }
}

class _BrandPainter extends CustomPainter {
  const _BrandPainter({required this.tint, required this.rounded});

  final Color? tint;
  final bool rounded;

  static const Color _white = Color(0xFFFFFFFF);
  static const Color _deepInk = Color(0xFF12263F);
  static const Color _lightInk = Color(0xFFE8F7FF);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 1024.0;
    canvas.save();
    canvas.translate(
      (size.width - 1024.0 * scale) / 2,
      (size.height - 1024.0 * scale) / 2,
    );
    canvas.scale(scale);

    final tileRect = Rect.fromLTWH(52, 52, 920, 920);
    final tilePath = _tilePath(tileRect);

    // Flat liquid-glass tile.
    canvas.drawPath(
      tilePath,
      Paint()..color = tint ?? const Color(0xFF6BB9F1),
    );

    canvas.save();
    canvas.clipPath(tilePath);

    _paintGlassBackdrop(canvas);
    _paintRecord(canvas);
    _paintTonearm(canvas);
    _paintGlassEdge(canvas);

    canvas.restore();

    // Clean glass rim.
    canvas.drawPath(
      tilePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..color = _white.withValues(alpha: 0.74),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(tileRect.deflate(11), const Radius.circular(226)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = _white.withValues(alpha: 0.18),
    );

    canvas.restore();
  }

  Path _tilePath(Rect rect) {
    if (!rounded) {
      return Path()..addOval(rect);
    }
    return Path()
      ..addRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(236)),
      );
  }

  void _paintGlassBackdrop(Canvas canvas) {
    // Quiet translucent light shapes.
    canvas.drawCircle(
      const Offset(186, 170),
      150,
      Paint()..color = _white.withValues(alpha: 0.16),
    );
    canvas.drawCircle(
      const Offset(846, 762),
      178,
      Paint()..color = const Color(0xFFB9ECFF).withValues(alpha: 0.2),
    );
    canvas.drawCircle(
      const Offset(160, 742),
      68,
      Paint()..color = const Color(0xFFD6F4FF).withValues(alpha: 0.14),
    );

    final topBand = Path()
      ..moveTo(52, 158)
      ..cubicTo(252, 66, 458, 54, 646, 78)
      ..cubicTo(426, 112, 238, 194, 128, 344)
      ..cubicTo(86, 402, 56, 458, 52, 514)
      ..close();
    canvas.drawPath(
      topBand,
      Paint()..color = _white.withValues(alpha: 0.1),
    );

    final bottomBand = Path()
      ..moveTo(972, 610)
      ..cubicTo(908, 758, 782, 868, 612, 930)
      ..cubicTo(738, 858, 836, 754, 900, 630)
      ..cubicTo(924, 586, 946, 530, 954, 474)
      ..close();
    canvas.drawPath(
      bottomBand,
      Paint()..color = const Color(0xFFB9ECFF).withValues(alpha: 0.12),
    );

    // Faint halo around the centred record.
    canvas.drawCircle(
      const Offset(512, 512),
      342,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = _white.withValues(alpha: 0.22),
    );
  }

  void _paintRecord(Canvas canvas) {
    const center = Offset(512, 512);

    // Flat centred vinyl record.
    canvas.drawCircle(center, 300, Paint()..color = _deepInk);
    canvas.drawCircle(
      center,
      266,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = const Color(0xFF2E577F),
    );
    canvas.drawCircle(
      center,
      222,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = const Color(0xFF244868),
    );

    // Two simple light arcs across the record.
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 254),
      -2.63,
      1.38,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 14
        ..color = const Color(0xFF75CEFF).withValues(alpha: 0.72),
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 257),
      1.01,
      1.04,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 12
        ..color = const Color(0xFF4FA8E8).withValues(alpha: 0.5),
    );

    // Centred label and spindle.
    canvas.drawCircle(
      center,
      88,
      Paint()..color = _lightInk,
    );
    canvas.drawCircle(
      center,
      70,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = const Color(0xFFB7E1FF),
    );
    canvas.drawCircle(center, 18, Paint()..color = _deepInk);

    // Minimal stylus contact ripple.
    canvas.drawCircle(
      const Offset(714, 586),
      22,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = const Color(0xFFB8ECFF).withValues(alpha: 0.5),
    );
    canvas.drawCircle(
      const Offset(714, 586),
      36,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = const Color(0xFFB8ECFF).withValues(alpha: 0.24),
    );
  }

  void _paintTonearm(Canvas canvas) {
    // Simple tonearm pivot.
    canvas.drawCircle(
      const Offset(828, 196),
      34,
      Paint()..color = const Color(0xFFEAF8FF),
    );
    canvas.drawCircle(
      const Offset(828, 196),
      12,
      Paint()..color = const Color(0xFF2A78BE),
    );

    // Slender straight tonearm and needle.
    canvas.drawLine(
      const Offset(818, 224),
      const Offset(705, 535),
      Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 10
        ..color = const Color(0xFFF4FBFF),
    );
    canvas.drawLine(
      const Offset(705, 535),
      const Offset(714, 586),
      Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 5
        ..color = const Color(0xFFF4FBFF),
    );
    canvas.drawCircle(
      const Offset(714, 586),
      7,
      Paint()..color = const Color(0xFFFFE2A6),
    );
  }

  void _paintGlassEdge(Canvas canvas) {
    // Flat glass edge reflection.
    final edgeSheen = Path()
      ..moveTo(52, 52)
      ..lineTo(972, 52)
      ..lineTo(972, 264)
      ..cubicTo(772, 168, 508, 146, 264, 186)
      ..cubicTo(178, 202, 108, 228, 52, 262)
      ..close();
    canvas.drawPath(
      edgeSheen,
      Paint()..color = _white.withValues(alpha: 0.09),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(52, 52, 920, 920),
        const Radius.circular(236),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14
        ..color = _white.withValues(alpha: 0.22),
    );
  }

  @override
  bool shouldRepaint(covariant _BrandPainter oldDelegate) {
    return oldDelegate.tint != tint || oldDelegate.rounded != rounded;
  }
}
