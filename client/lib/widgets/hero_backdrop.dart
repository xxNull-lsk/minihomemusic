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
