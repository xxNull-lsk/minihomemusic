import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme.dart';

/// Deep, atmospheric surface used behind the sidebar, player dock sheet and
/// welcome panels. Each preset contributes its own gradient and two soft glow
/// fields, so the aurora preset feels luminous while light presets stay calm.
class HeroBackdrop extends StatelessWidget {
  const HeroBackdrop({
    super.key,
    required this.child,
    this.borderRadius,
    this.border,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    if (colors.isFlat) {
      return Container(
        decoration: BoxDecoration(
          color: colors.pine900,
          borderRadius: borderRadius,
          border: border,
        ),
        clipBehavior: borderRadius != null ? Clip.antiAlias : Clip.none,
        child: child,
      );
    }
    if (colors.isLiquidGlass) {
      final glass = Container(
        decoration: BoxDecoration(
          gradient: colors.pineGradient,
          borderRadius: borderRadius,
          border: border,
        ),
        child: Stack(
          fit: StackFit.passthrough,
          children: <Widget>[
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: borderRadius,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        Colors.white.withValues(alpha: 0.24),
                        Colors.white.withValues(alpha: 0.02),
                        Colors.white.withValues(alpha: 0.08),
                      ],
                      stops: const <double>[0.0, 0.45, 1.0],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: -110,
              right: -70,
              child: IgnorePointer(
                child: _Glow(
                  color: Colors.white,
                  size: 280,
                  opacity: 0.24 * colors.glowOpacity,
                ),
              ),
            ),
            Positioned(
              bottom: -130,
              left: -90,
              child: IgnorePointer(
                child: _Glow(
                  color: colors.glowA,
                  size: 300,
                  opacity: 0.18 * colors.glowOpacity,
                ),
              ),
            ),
            child,
          ],
        ),
      );
      final blurred = BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: colors.surfaceBlur,
          sigmaY: colors.surfaceBlur,
        ),
        child: glass,
      );
      return borderRadius != null
          ? ClipRRect(borderRadius: borderRadius!, child: blurred)
          : ClipRect(child: blurred);
    }
    return Container(
      decoration: BoxDecoration(
        gradient: colors.pineGradient,
        borderRadius: borderRadius,
        border: border,
      ),
      clipBehavior: borderRadius != null ? Clip.antiAlias : Clip.none,
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          Positioned(
            top: -120,
            right: -80,
            child: IgnorePointer(
              child: _Glow(
                color: colors.glowA,
                size: 290,
                opacity: 0.38 * colors.glowOpacity,
              ),
            ),
          ),
          Positioned(
            bottom: -140,
            left: -90,
            child: IgnorePointer(
              child: _Glow(
                color: colors.glowB,
                size: 320,
                opacity: 0.38 * colors.glowOpacity,
              ),
            ),
          ),
          Positioned(
            top: -90,
            left: -80,
            child: IgnorePointer(
              child: _Glow(
                color: colors.amber,
                size: 240,
                opacity: 0.15 * colors.glowOpacity,
              ),
            ),
          ),
          Positioned(
            bottom: -90,
            right: -70,
            child: IgnorePointer(
              child: _Glow(
                color: colors.pine700,
                size: 240,
                opacity: 0.15 * colors.glowOpacity,
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size, required this.opacity});

  final Color color;
  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: <Color>[
            color.withValues(alpha: opacity),
            color.withValues(alpha: 0.0),
          ],
        ),
      ),
    );
  }
}

/// Full-screen ambient layer used by presets with atmospheric light. It sits
/// behind translucent surfaces so blur and tint pick up the theme's glow.
class AmbientBackdrop extends StatelessWidget {
  const AmbientBackdrop({super.key, required this.palette});

  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    if (palette.isLiquidGlass) {
      return IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _LiquidGlassWallpaperPainter(palette: palette),
            child: const SizedBox.expand(),
          ),
        ),
      );
    }
    final strength = palette.glowOpacity.clamp(0.0, 1.0);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          ColoredBox(color: palette.fog),
          Positioned(
            top: -170,
            left: -130,
            child: _Glow(
              color: palette.glowA,
              size: 460,
              opacity: 0.24 * strength,
            ),
          ),
          Positioned(
            top: 140,
            right: -190,
            child: _Glow(
              color: palette.glowB,
              size: 500,
              opacity: 0.22 * strength,
            ),
          ),
          Positioned(
            bottom: -210,
            left: 70,
            child: _Glow(
              color: palette.amber,
              size: 440,
              opacity: 0.12 * strength,
            ),
          ),
        ],
      ),
    );
  }
}

/// Bright blue-silver glass wallpaper used by the liquid-glass theme.
///
/// The composition is painted procedurally so it scales cleanly at any window
/// size and follows the selected accent glows without needing bundled images.
class _LiquidGlassWallpaperPainter extends CustomPainter {
  const _LiquidGlassWallpaperPainter({required this.palette});

  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final bounds = Offset.zero & size;

    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFFF9FCFF),
            Color(0xFFEAF4FF),
            Color(0xFFD9EAFF),
            Color(0xFFF4F9FF),
          ],
          stops: <double>[0.0, 0.34, 0.68, 1.0],
        ).createShader(bounds),
    );

    // Broad luminous blue glass waves that give the wallpaper its depth.
    _blurredStroke(
      canvas,
      _wave(w, h, <Offset>[
        Offset(-0.06, 0.10),
        Offset(0.16, 0.01),
        Offset(0.28, 0.24),
        Offset(0.47, 0.36),
        Offset(0.67, 0.49),
        Offset(0.84, 0.57),
        Offset(1.06, 0.49),
      ]),
      color: const Color(0x997FAEE0),
      width: h * 0.27,
      blur: h * 0.060,
    );
    _blurredStroke(
      canvas,
      _wave(w, h, <Offset>[
        Offset(0.31, -0.08),
        Offset(0.55, 0.10),
        Offset(0.52, 0.32),
        Offset(0.75, 0.47),
        Offset(0.92, 0.58),
        Offset(1.00, 0.80),
        Offset(1.08, 0.98),
      ]),
      color: const Color(0x8A8CB9EA),
      width: h * 0.30,
      blur: h * 0.066,
    );
    _blurredStroke(
      canvas,
      _wave(w, h, <Offset>[
        Offset(-0.05, 0.74),
        Offset(0.17, 0.63),
        Offset(0.30, 0.79),
        Offset(0.49, 0.87),
        Offset(0.65, 0.94),
        Offset(0.80, 0.96),
        Offset(1.05, 1.05),
      ]),
      color: const Color(0x8C7AA9DD),
      width: h * 0.18,
      blur: h * 0.055,
    );

    // Large luminous ribbons crossing the canvas.
    _blurredStroke(
      canvas,
      _wave(w, h, <Offset>[
        Offset(-0.03, 0.79),
        Offset(0.16, 0.71),
        Offset(0.34, 0.62),
        Offset(0.50, 0.45),
        Offset(0.64, 0.29),
        Offset(0.79, 0.19),
        Offset(1.04, 0.12),
      ]),
      color: const Color(0xE6FFFFFF),
      width: h * 0.19,
      blur: h * 0.036,
    );
    _blurredStroke(
      canvas,
      _wave(w, h, <Offset>[
        Offset(0.16, 0.04),
        Offset(0.32, 0.21),
        Offset(0.42, 0.35),
        Offset(0.56, 0.52),
        Offset(0.69, 0.68),
        Offset(0.83, 0.79),
        Offset(1.05, 0.85),
      ]),
      color: const Color(0x9EFFFFFF),
      width: h * 0.14,
      blur: h * 0.048,
    );

    // Weighted color glows: bright sky blue in the corners, warm sunlight in
    // the top right and warm white light in the center.
    _glow(canvas, Offset(w * 0.04, h * 0.02), h * 0.67, palette.glowA, 0.22);
    _glow(canvas, Offset(w * 0.96, h * 0.91), h * 0.72, palette.glowB, 0.20);
    _glow(
      canvas,
      Offset(w * 0.80, h * 0.08),
      h * 0.52,
      const Color(0xFFFFE6AE),
      0.42,
    );
    _glow(
      canvas,
      Offset(w * 0.26, h * 0.56),
      h * 0.58,
      const Color(0xFFFFFDF7),
      0.62,
    );

    // Thin glossy streams and reflections.
    _blurredStroke(
      canvas,
      _wave(w, h, <Offset>[
        Offset(0.03, 0.88),
        Offset(0.25, 0.73),
        Offset(0.48, 0.62),
        Offset(0.64, 0.41),
        Offset(0.77, 0.24),
        Offset(0.90, 0.18),
        Offset(1.00, 0.16),
      ]),
      color: const Color(0xCCFFFFFF),
      width: h * 0.012,
      blur: h * 0.007,
    );
    _blurredStroke(
      canvas,
      _wave(w, h, <Offset>[
        Offset(0.28, 0.05),
        Offset(0.38, 0.20),
        Offset(0.45, 0.34),
        Offset(0.57, 0.48),
        Offset(0.70, 0.62),
      ]),
      color: const Color(0xA6FFFFFF),
      width: h * 0.022,
      blur: h * 0.011,
    );
    _blurredStroke(
      canvas,
      _wave(w, h, <Offset>[
        Offset(-0.03, 0.92),
        Offset(0.20, 0.86),
        Offset(0.41, 0.96),
        Offset(0.62, 0.88),
        Offset(0.81, 0.82),
        Offset(0.92, 0.86),
        Offset(1.03, 0.83),
      ]),
      color: const Color(0x70FFFFFF),
      width: h * 0.034,
      blur: h * 0.018,
    );
    _blurredStroke(
      canvas,
      _wave(w, h, <Offset>[
        Offset(0.06, 0.19),
        Offset(0.12, 0.14),
        Offset(0.20, 0.10),
        Offset(0.27, 0.11),
      ]),
      color: const Color(0x99FFFFFF),
      width: h * 0.016,
      blur: h * 0.010,
    );

    // Gentle edge shading keeps translucent panels legible over the light
    // wallpaper without dimming the center.
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[
            Color(0x101F5FA8),
            Colors.transparent,
            Color(0x0A1F5FA8),
          ],
          stops: <double>[0.0, 0.28, 1.0],
        ).createShader(bounds),
    );
  }

  void _blurredStroke(
    Canvas canvas,
    Path path, {
    required Color color,
    required double width,
    required double blur,
  }) {
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = width
        ..color = color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur),
    );
  }

  void _glow(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
    double opacity,
  ) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            color.withValues(alpha: opacity),
            color.withValues(alpha: opacity * 0.42),
            color.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.48, 1.0],
        ).createShader(rect),
    );
  }

  Path _wave(double w, double h, List<Offset> points) {
    final path = Path();
    final scaled = <Offset>[
      for (final point in points) Offset(point.dx * w, point.dy * h),
    ];
    path.moveTo(scaled.first.dx, scaled.first.dy);
    for (var i = 1; i + 2 < scaled.length; i += 3) {
      final c1 = scaled[i];
      final c2 = scaled[i + 1];
      final end = scaled[i + 2];
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);
    }
    return path;
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassWallpaperPainter oldDelegate) {
    return oldDelegate.palette != palette;
  }
}
