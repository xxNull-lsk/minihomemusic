import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show timeDilation;

import '../services/weather_background.dart';
import '../theme.dart';
import 'weather_art.dart';

/// Animated weather drawn on the top layer of the interface.
///
/// Following the ACE composer-weather treatment, the scene is a transparent
/// overlay rather than an opaque wallpaper: a soft sky wash, painted cumulus
/// sheets, a sun with bloom and lens-flare bokeh (or moon and stars), rain,
/// snow, fog and lightning — plus water beads, frost and glints sitting directly
/// on the glass. It never takes pointer events, so it blends into the whole UI
/// while leaving every control usable.
class WeatherScene extends StatefulWidget {
  const WeatherScene({
    super.key,
    required this.weather,
    required this.palette,
    this.topInset = 0,
    this.dark = false,
    this.heightFraction = 0.34,
  });

  final WeatherState weather;
  final AppPalette palette;

  /// Height of the window title bar on desktop, so edge effects such as rain
  /// ripples and glints start below the window chrome.
  final double topInset;

  /// Dark immersive surfaces (the now-playing page) use dimmer clouds and
  /// brighter water/frost so white text keeps its contrast.
  final bool dark;

  /// Weather occupies only the top slice of the window (about the upper third)
  /// and fades out below it, keeping the rest of the interface calm.
  final double heightFraction;

  @override
  State<WeatherScene> createState() => _WeatherSceneState();
}

class _WeatherSceneState extends State<WeatherScene> {
  static const Duration _loop = Duration(seconds: 24);
  static const Duration _slowFrame = Duration(milliseconds: 125);
  static const Duration _snowFrame = Duration(milliseconds: 80);
  static const Duration _rainFrame = Duration(milliseconds: 50);

  Timer? _timer;
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);
  final Stopwatch _clock = Stopwatch();

  static bool get _isTest => Platform.environment.containsKey('FLUTTER_TEST');

  static Duration _intervalFor(WeatherKind kind) => switch (kind) {
    WeatherKind.rain || WeatherKind.thunder => _rainFrame,
    WeatherKind.snow => _snowFrame,
    _ => _slowFrame,
  };

  @override
  void initState() {
    super.initState();
    if (!_isTest) {
      WeatherArt.load().then((_) {
        if (mounted) setState(() {});
      });
      _clock.start();
      _startTimer(_intervalFor(widget.weather.kind));
    }
  }

  void _startTimer(Duration interval) {
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) {
      // Keep the clock monotonic so drifting clouds never jump back when the
      // 24-second reference period rolls over; all periodic effects use sin()
      // or modulo against this value instead.
      _progress.value =
          _clock.elapsedMicroseconds / _loop.inMicroseconds / timeDilation;
    });
  }

  @override
  void didUpdateWidget(covariant WeatherScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isTest) return;
    final oldInterval = _intervalFor(oldWidget.weather.kind);
    final newInterval = _intervalFor(widget.weather.kind);
    if (oldInterval != newInterval) {
      _startTimer(newInterval);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxHeight;
        final bandHeight = (available * widget.heightFraction).clamp(
          1.0,
          available,
        );
        return IgnorePointer(
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: bandHeight,
              width: double.infinity,
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.white,
                    Colors.white,
                    Color(0x00FFFFFF),
                  ],
                  stops: <double>[0.0, 0.72, 1.0],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _WeatherScenePainter(
                      weather: widget.weather,
                      palette: widget.palette,
                      progressListenable: _progress,
                      topInset: widget.topInset,
                      dark: widget.dark,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WeatherScenePainter extends CustomPainter {
  _WeatherScenePainter({
    required this.weather,
    required this.palette,
    required this.progressListenable,
    required this.topInset,
    required this.dark,
  }) : super(repaint: progressListenable);

  final WeatherState weather;
  final AppPalette palette;
  final ValueListenable<double> progressListenable;
  final double topInset;
  final bool dark;

  double get progress => progressListenable.value;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final bounds = Offset.zero & size;
    final top = topInset.clamp(0.0, h * 0.2);
    final kind = weather.kind;
    final day = weather.isDay;

    _paintAtmosphere(canvas, bounds, kind, day);

    final showSun =
        day &&
        (kind == WeatherKind.clear || kind == WeatherKind.partlyCloudy);
    if (showSun) {
      _paintSun(canvas, w, h, top);
    }
    if (!day) {
      _paintStars(canvas, w, h);
      if (kind == WeatherKind.clear || kind == WeatherKind.partlyCloudy) {
        _paintMoon(canvas, w, h);
      }
    }

    switch (kind) {
      case WeatherKind.clear:
        _paintClouds(canvas, w, h, day, kind, _cloudsFor(kind));
        _paintSunGlints(canvas, w, h, top);
        break;
      case WeatherKind.partlyCloudy:
        _paintClouds(canvas, w, h, day, kind, _cloudsFor(kind));
        _paintSunGlints(canvas, w, h, top);
        break;
      case WeatherKind.cloudy:
        _paintClouds(canvas, w, h, day, kind, _cloudsFor(kind));
        _paintCloudShadows(canvas, w, h, top, fog: false);
        break;
      case WeatherKind.fog:
        _paintClouds(canvas, w, h, day, kind, _cloudsFor(WeatherKind.cloudy));
        _paintFog(canvas, w, h);
        _paintCloudShadows(canvas, w, h, top, fog: true);
        break;
      case WeatherKind.rain:
        _paintClouds(canvas, w, h, day, kind, _cloudsFor(kind));
        _paintRain(canvas, w, h, day);
        _paintRainDrops(canvas, w, h, top);
        break;
      case WeatherKind.thunder:
        _paintClouds(canvas, w, h, day, kind, _cloudsFor(kind));
        _paintRain(canvas, w, h, day);
        _paintLightning(canvas, w, h);
        _paintRainDrops(canvas, w, h, top);
        break;
      case WeatherKind.snow:
        _paintClouds(canvas, w, h, day, kind, _cloudsFor(kind));
        _paintSnow(canvas, w, h, day);
        _paintFrost(canvas, w, h, top);
        break;
    }
  }

  /// Soft sky wash behind the weather elements. Kept translucent so the glass
  /// interface underneath still defines the page; this is the weather layer
  /// that sits above the app content.
  void _paintAtmosphere(
    Canvas canvas,
    Rect bounds,
    WeatherKind kind,
    bool day,
  ) {
    final Color color;
    final double alpha;
    if (day) {
      switch (kind) {
        case WeatherKind.clear:
          color = const Color(0xFF2F86E0);
          alpha = 0.18;
          break;
        case WeatherKind.partlyCloudy:
          color = const Color(0xFF4C93DD);
          alpha = 0.16;
          break;
        case WeatherKind.cloudy:
          color = const Color(0xFF6E93C2);
          alpha = 0.20;
          break;
        case WeatherKind.rain:
          color = const Color(0xFF4E739E);
          alpha = 0.24;
          break;
        case WeatherKind.thunder:
          color = const Color(0xFF3E587C);
          alpha = 0.28;
          break;
        case WeatherKind.snow:
          color = const Color(0xFF6FA2D4);
          alpha = 0.20;
          break;
        case WeatherKind.fog:
          color = const Color(0xFF8FA4B8);
          alpha = 0.22;
          break;
      }
    } else {
      switch (kind) {
        case WeatherKind.clear:
          color = const Color(0xFF16305E);
          alpha = 0.34;
          break;
        case WeatherKind.partlyCloudy:
          color = const Color(0xFF1C3A6C);
          alpha = 0.32;
          break;
        case WeatherKind.cloudy:
          color = const Color(0xFF334A64);
          alpha = 0.30;
          break;
        case WeatherKind.rain:
          color = const Color(0xFF1F344C);
          alpha = 0.34;
          break;
        case WeatherKind.thunder:
          color = const Color(0xFF17273C);
          alpha = 0.38;
          break;
        case WeatherKind.snow:
          color = const Color(0xFF3D5B80);
          alpha = 0.30;
          break;
        case WeatherKind.fog:
          color = const Color(0xFF4A5D6E);
          alpha = 0.28;
          break;
      }
    }
    final adjusted = dark ? alpha.clamp(0.0, 1.0) * 0.8 : alpha;

    // Elliptical sky patch gathered toward the top, like ACE's sky wash.
    final radius = bounds.width * 0.86;
    canvas.save();
    canvas.translate(bounds.width * 0.56, bounds.top - bounds.height * 0.02);
    canvas.scale(1, 0.62);
    final rect = Rect.fromCircle(center: Offset.zero, radius: radius);
    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            color.withValues(alpha: adjusted),
            color.withValues(alpha: adjusted * 0.48),
            color.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.52, 1.0],
        ).createShader(rect),
    );
    canvas.restore();

    // Gentle fade down the page so the lower half stays airy.
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            color.withValues(alpha: adjusted * 0.42),
            color.withValues(alpha: adjusted * 0.10),
            color.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.42, 0.82],
        ).createShader(bounds),
    );
  }

  void _paintSun(Canvas canvas, double w, double h, double top) {
    final shortest = math.min(w, h);
    final center = Offset(w * 0.78, top + h * 0.16);
    final size = shortest * 0.66;

    canvas.drawCircle(
      center,
      size * 0.75,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            const Color(0xFFFFF7DD).withValues(alpha: dark ? 0.34 : 0.58),
            const Color(0xFFFFF1C8).withValues(alpha: dark ? 0.12 : 0.20),
            const Color(0xFFFFF1C8).withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.48, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: size * 0.75)),
    );

    canvas.drawCircle(
      center,
      size * 0.34,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = Colors.white.withValues(alpha: 0.32),
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: size * 0.39),
      progress * math.pi * 2,
      1.3,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.0
        ..color = Colors.white.withValues(alpha: 0.36),
    );

    final sunImage = WeatherArt.sun;
    if (sunImage != null) {
      _drawImage(
        canvas,
        sunImage,
        Rect.fromCenter(center: center, width: size, height: size),
        alpha: dark ? 0.72 : 1.0,
      );
    } else {
      canvas.drawCircle(
        center,
        size * 0.11,
        Paint()
          ..shader = RadialGradient(
            colors: const <Color>[Color(0xFFFFFDF4), Color(0xFFFFE08F)],
          ).createShader(
            Rect.fromCircle(center: center, radius: size * 0.11),
          ),
      );
    }

    final shortestUnit = shortest / 64;
    for (var i = 0; i < 10; i++) {
      final angle = _rand(i * 9 + 3) * math.pi * 2 + progress * 0.3;
      final reach = size * (0.18 + _rand(i * 9 + 4) * 0.62);
      final offset = Offset(
        center.dx + math.cos(angle) * reach,
        center.dy + math.sin(angle) * reach * 0.62,
      );
      final pulse =
          0.35 + 0.55 * (0.5 + 0.5 * math.sin(progress * math.pi * 4 + i * 1.9));
      canvas.drawCircle(
        offset,
        shortestUnit * (0.16 + _rand(i * 9 + 5) * 0.22),
        Paint()..color = Colors.white.withValues(alpha: pulse * 0.7),
      );
    }

    // Lens-flare ghosts strung from the sun toward the lower-left.
    final bokeh = WeatherArt.bokeh;
    final direction = Offset(-w * 0.54, h * 0.58);
    const spots = <(double, double, int)>[
      (0.10, 0.060, 0),
      (0.21, 0.034, 2),
      (0.34, 0.062, 5),
      (0.47, 0.042, 7),
      (0.62, 0.094, 0),
      (0.80, 0.052, 6),
    ];
    for (var i = 0; i < spots.length; i++) {
      final (at, sizeFactor, sheet) = spots[i];
      final p = Offset(
        center.dx + direction.dx * at,
        center.dy + direction.dy * at,
      );
      final ghostSize = shortest * sizeFactor;
      final twinkle =
          0.55 + 0.45 * math.sin(progress * math.pi * 2 + i * 1.4);
      final alpha =
          (0.17 + (i == 4 ? 0.10 : 0.0)) * twinkle * (dark ? 0.7 : 1.0);
      if (bokeh.isNotEmpty) {
        final image = bokeh[sheet % bokeh.length];
        _drawImage(
          canvas,
          image,
          Rect.fromCenter(
            center: p,
            width: ghostSize * 1.7,
            height: ghostSize,
          ),
          alpha: alpha,
        );
      } else {
        canvas.drawCircle(
          p,
          ghostSize * 0.5,
          Paint()
            ..shader = RadialGradient(
              colors: <Color>[
                Colors.white.withValues(alpha: alpha),
                Colors.white.withValues(alpha: 0.0),
              ],
            ).createShader(
              Rect.fromCircle(center: p, radius: ghostSize * 0.5),
            ),
        );
      }
    }
  }

  void _paintMoon(Canvas canvas, double w, double h) {
    final shortest = math.min(w, h);
    final center = Offset(w * 0.78, h * 0.16);
    final radius = shortest * 0.085;
    canvas.drawCircle(
      center,
      radius * 5.0,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            const Color(0xFFDCEBFF).withValues(alpha: 0.30),
            const Color(0xFFDCEBFF).withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius * 5.0)),
    );
    final full = Path()..addOval(Rect.fromCircle(center: center, radius: radius));
    final cut = Path()
      ..addOval(
        Rect.fromCircle(
          center: center + Offset(radius * 0.50, -radius * 0.18),
          radius: radius * 0.92,
        ),
      );
    canvas.drawPath(
      Path.combine(PathOperation.difference, full, cut),
      Paint()..color = const Color(0xFFF5FAFF).withValues(alpha: 0.95),
    );
  }

  void _paintStars(Canvas canvas, double w, double h) {
    final starCount =
        (weather.kind == WeatherKind.thunder ||
            weather.kind == WeatherKind.rain ||
            dark)
        ? 0
        : 64;
    for (var i = 0; i < starCount; i++) {
      final x = _rand(i * 3 + 1) * w;
      final y = _rand(i * 3 + 2) * h * 0.60;
      final radius = 0.8 + _rand(i * 3 + 3) * 1.6;
      final speed = 1.0 + (i % 4) * 0.35;
      final twinkle =
          0.30 +
          0.50 * (0.5 + 0.5 * math.sin(progress * math.pi * 2 * speed + i));
      canvas.drawCircle(
        Offset(x, y),
        radius,
        Paint()..color = Colors.white.withValues(alpha: twinkle),
      );
    }
  }

  void _paintClouds(
    Canvas canvas,
    double w,
    double h,
    bool day,
    WeatherKind kind,
    List<_Cloud> clouds,
  ) {
    final images = WeatherArt.clouds;
    if (images.isEmpty) {
      _paintFallbackClouds(canvas, w, h, day, clouds);
      return;
    }
    final Color tint;
    if (day) {
      switch (kind) {
        case WeatherKind.cloudy:
          tint = const Color(0xFFD6E3F2);
          break;
        case WeatherKind.rain:
        case WeatherKind.thunder:
          tint = const Color(0xFFA8BDD4);
          break;
        case WeatherKind.fog:
          tint = const Color(0xFFD2DFEB);
          break;
        case WeatherKind.clear:
        case WeatherKind.partlyCloudy:
        case WeatherKind.snow:
          tint = Colors.white;
          break;
      }
    } else {
      switch (kind) {
        case WeatherKind.rain:
        case WeatherKind.thunder:
          tint = const Color(0xFF8FA5BF);
          break;
        case WeatherKind.cloudy:
        case WeatherKind.fog:
          tint = const Color(0xFFB1C3D8);
          break;
        case WeatherKind.clear:
        case WeatherKind.partlyCloudy:
        case WeatherKind.snow:
          tint = const Color(0xFFD3DFEF);
          break;
      }
    }
    for (final cloud in clouds) {
      final image = images[cloud.sheet % images.length];
      final ratio = image.height / image.width;
      final width = h * 1.9 * cloud.scale;
      final height = width * ratio;
      // Travel from just off the left edge to just off the right edge, then
      // wrap completely outside the window so a cloud never pops mid-screen.
      final travel = (cloud.x + progress * cloud.speed) % 1.0;
      final cx = -width * 0.5 + travel * (w + width);
      final cy = cloud.y * h;

      // Soft shadow under the cloud gives it volume on a light glass page.
      final shadowRect = Rect.fromCenter(
        center: Offset(cx + width * 0.04, cy + height * 0.24),
        width: width * 0.94,
        height: height * 0.44,
      );
      canvas.drawOval(
        shadowRect,
        Paint()
          ..shader = RadialGradient(
            colors: <Color>[
              const Color(0xFF2C4C74).withValues(alpha: dark ? 0.10 : 0.06),
              const Color(0xFF2C4C74).withValues(alpha: 0.0),
            ],
          ).createShader(shadowRect),
      );

      final alpha = (dark ? cloud.alpha * 0.62 : cloud.alpha).clamp(0.0, 1.0);
      final paint = Paint()
        ..filterQuality = ui.FilterQuality.medium
        ..colorFilter = ui.ColorFilter.mode(
          tint.withValues(alpha: alpha),
          BlendMode.modulate,
        );
      canvas.save();
      if (cloud.flip) {
        canvas.translate(cx, 0);
        canvas.scale(-1, 1);
        canvas.translate(-cx, 0);
      }
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Rect.fromCenter(center: Offset(cx, cy), width: width, height: height),
        paint,
      );
      canvas.restore();
    }
  }

  void _paintFallbackClouds(
    Canvas canvas,
    double w,
    double h,
    bool day,
    List<_Cloud> clouds,
  ) {
    final base = day ? Colors.white : const Color(0xFFC3D2E8);
    for (final cloud in clouds) {
      final width = h * 1.9 * cloud.scale;
      final travel = (cloud.x + progress * cloud.speed) % 1.0;
      final cx = -width * 0.5 + travel * (w + width);
      final cy = cloud.y * h;
      final scale = width * 0.42;
      final alpha =
          (day ? cloud.alpha : cloud.alpha * 0.55) * 0.65 * (dark ? 0.7 : 1.0);
      for (var k = 0; k < 5; k++) {
        final centre = Offset(
          cx + (k - 2) * scale * 0.42,
          cy - (k == 1 || k == 2 ? scale * 0.20 : 0),
        );
        final radius = scale * (k == 2 ? 0.52 : 0.38);
        canvas.drawCircle(
          centre,
          radius,
          Paint()
            ..shader = RadialGradient(
              colors: <Color>[
                base.withValues(alpha: alpha),
                base.withValues(alpha: 0.0),
              ],
            ).createShader(Rect.fromCircle(center: centre, radius: radius)),
        );
      }
    }
  }

  List<_Cloud> _cloudsFor(WeatherKind kind) {
    switch (kind) {
      case WeatherKind.clear:
        return const <_Cloud>[
          _Cloud(x: 0.06, y: 0.52, scale: 0.30, speed: 0.180, alpha: 0.40, sheet: 0),
          _Cloud(x: 0.62, y: 0.70, scale: 0.22, speed: 0.150, alpha: 0.28, sheet: 3),
        ];
      case WeatherKind.partlyCloudy:
        return const <_Cloud>[
          _Cloud(x: 0.02, y: 0.16, scale: 0.36, speed: 0.220, alpha: 0.76, sheet: 0),
          _Cloud(x: 0.46, y: 0.34, scale: 0.28, speed: 0.190, alpha: 0.60, sheet: 2, flip: true),
          _Cloud(x: 0.76, y: 0.55, scale: 0.23, speed: 0.160, alpha: 0.44, sheet: 4),
        ];
      case WeatherKind.cloudy:
        return const <_Cloud>[
          _Cloud(x: 0.00, y: 0.07, scale: 0.46, speed: 0.240, alpha: 0.80, sheet: 0),
          _Cloud(x: 0.34, y: 0.24, scale: 0.40, speed: 0.205, alpha: 0.70, sheet: 1, flip: true),
          _Cloud(x: 0.68, y: 0.42, scale: 0.34, speed: 0.175, alpha: 0.58, sheet: 3),
          _Cloud(x: 0.16, y: 0.58, scale: 0.28, speed: 0.145, alpha: 0.42, sheet: 5, flip: true),
        ];
      case WeatherKind.rain:
      case WeatherKind.thunder:
        return const <_Cloud>[
          _Cloud(x: 0.00, y: 0.03, scale: 0.50, speed: 0.260, alpha: 0.86, sheet: 0),
          _Cloud(x: 0.30, y: 0.17, scale: 0.42, speed: 0.220, alpha: 0.76, sheet: 2, flip: true),
          _Cloud(x: 0.62, y: 0.31, scale: 0.36, speed: 0.190, alpha: 0.66, sheet: 4),
          _Cloud(x: 0.10, y: 0.45, scale: 0.30, speed: 0.160, alpha: 0.48, sheet: 1, flip: true),
        ];
      case WeatherKind.snow:
        return const <_Cloud>[
          _Cloud(x: 0.02, y: 0.11, scale: 0.38, speed: 0.200, alpha: 0.66, sheet: 0),
          _Cloud(x: 0.48, y: 0.31, scale: 0.32, speed: 0.170, alpha: 0.54, sheet: 2, flip: true),
          _Cloud(x: 0.78, y: 0.52, scale: 0.26, speed: 0.140, alpha: 0.40, sheet: 5),
        ];
      case WeatherKind.fog:
        return const <_Cloud>[
          _Cloud(x: 0.08, y: 0.19, scale: 0.34, speed: 0.160, alpha: 0.42, sheet: 0),
          _Cloud(x: 0.56, y: 0.40, scale: 0.28, speed: 0.130, alpha: 0.34, sheet: 4, flip: true),
        ];
    }
  }

  void _paintRain(Canvas canvas, double w, double h, bool day) {
    final shortest = math.min(w, h);
    final count = 84;
    final paint = Paint()
      ..strokeWidth = math.max(1.0, shortest * 0.0015)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < count; i++) {
      final baseX = _rand(i * 5 + 11) * w * 1.08 - w * 0.04;
      final speed = 0.70 + _rand(i * 5 + 12) * 0.90;
      final fall = (_rand(i * 5 + 13) + progress * speed * 7.0) % 1.0;
      final y = fall * (h * 1.12) - h * 0.06;
      final x = baseX + fall * w * 0.055;
      final length = shortest * (0.018 + _rand(i * 5 + 14) * 0.028);
      paint.color = (day ? const Color(0xFFEAF6FF) : const Color(0xFFD3E4F8))
          .withValues(alpha: (0.22 + _rand(i * 5 + 15) * 0.30) * (dark ? 0.8 : 1.0));
      canvas.drawLine(
        Offset(x, y),
        Offset(x - length * 0.16, y + length),
        paint,
      );
    }
  }

  void _paintSnow(Canvas canvas, double w, double h, bool day) {
    final count = 60;
    final shortest = math.min(w, h);
    for (var i = 0; i < count; i++) {
      final baseX = _rand(i * 7 + 21);
      final speed = 0.30 + _rand(i * 7 + 22) * 0.55;
      final fall = (_rand(i * 7 + 23) + progress * speed * 4.0) % 1.0;
      final sway =
          math.sin(progress * math.pi * 2 * (1.2 + speed) + i) * w * 0.014;
      final x = baseX * w + sway;
      final y = fall * (h * 1.05) - h * 0.03;
      final radius = shortest * (0.0016 + _rand(i * 7 + 24) * 0.0030);
      canvas.drawCircle(
        Offset(x, y),
        radius * 2.1,
        Paint()..color = Colors.white.withValues(alpha: day ? 0.28 : 0.20),
      );
      canvas.drawCircle(
        Offset(x, y),
        radius,
        Paint()..color = Colors.white.withValues(alpha: day ? 0.92 : 0.82),
      );
    }
  }

  void _paintFog(Canvas canvas, double w, double h) {
    final bands = 5;
    for (var i = 0; i < bands; i++) {
      final y = h * (0.32 + i * 0.11);
      final width = w * 0.92;
      final height = h * 0.11;
      final drift = math.sin(progress * math.pi * 2 + i * 1.25);
      final left = (-0.24 + drift * 0.09) * w;
      final rect = Rect.fromLTWH(left, y, width, height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(height * 0.5)),
        Paint()
          ..shader = LinearGradient(
            colors: <Color>[
              Colors.white.withValues(alpha: 0.0),
              Colors.white.withValues(alpha: dark ? 0.12 : 0.30),
              Colors.white.withValues(alpha: 0.0),
            ],
            stops: const <double>[0.0, 0.5, 1.0],
          ).createShader(rect),
      );
    }
  }

  void _paintLightning(Canvas canvas, double w, double h) {
    final phase = (progress * 3.0 + 0.12) % 1.0;
    if (phase > 0.075) return;
    final flash = math.sin((phase / 0.075) * math.pi).clamp(0.0, 1.0);
    canvas.drawRect(
      Offset.zero & Size(w, h),
      Paint()..color = Colors.white.withValues(alpha: 0.14 * flash),
    );
    final start = Offset(w * 0.60, h * 0.05);
    final bolt = Path()
      ..moveTo(start.dx, start.dy)
      ..lineTo(start.dx - w * 0.028, start.dy + h * 0.075)
      ..lineTo(start.dx + w * 0.012, start.dy + h * 0.082)
      ..lineTo(start.dx - w * 0.030, start.dy + h * 0.19);
    canvas.drawPath(
      bolt,
      Paint()
        ..color = const Color(0xFFFFF9D9).withValues(alpha: 0.25 * flash)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(6.0, math.min(w, h) * 0.009)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      bolt,
      Paint()
        ..color = const Color(0xFFFFFBEA).withValues(alpha: 0.92 * flash)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(2.0, math.min(w, h) * 0.0032)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _paintRainDrops(Canvas canvas, double w, double h, double top) {
    final shortest = math.min(w, h);
    final baseR = (shortest * 0.0026).clamp(1.4, 2.8);
    const count = 18;
    for (var i = 0; i < count; i++) {
      final r = baseR * (0.7 + _rand(i * 13 + 1) * 1.5);
      final running = i % 4 == 0;
      final edge = i % 3 == 0;
      // Keep the middle of the interface clear: beads gather near the top or
      // along the glass edges, and running drops glide down the sides.
      final x = running
          ? ((i ~/ 4).isEven ? 0.045 : 0.955) * w +
                (_rand(i * 13 + 2) - 0.5) * 0.018 * w
          : edge
          ? (_rand(i * 13 + 2) < 0.5 ? 0.035 : 0.965) * w +
                (_rand(i * 13 + 2) - 0.5) * 0.02 * w
          : (_rand(i * 13 + 2) * 0.94 + 0.03) * w;
      double y;
      if (running) {
        final speed = 0.35 + _rand(i * 13 + 3) * 0.35;
        final phase = _rand(i * 13 + 4);
        final travel = (phase + progress * speed) % 1.0;
        y = top + 12 + travel * (h - top - 36);
        final tailLength = 16 + r * 9;
        final tailRect = Rect.fromLTWH(
          x - r * 0.45,
          y - tailLength,
          r * 0.9,
          tailLength,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(tailRect, Radius.circular(r * 0.45)),
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Colors.white.withValues(alpha: 0.0),
                Colors.white.withValues(alpha: dark ? 0.16 : 0.22),
                Colors.white.withValues(alpha: dark ? 0.34 : 0.42),
              ],
            ).createShader(tailRect),
        );
      } else {
        y =
            top +
            (edge
                ? h * (0.10 + _rand(i * 13 + 5) * 0.66)
                : h * (0.08 + _rand(i * 13 + 5) * 0.28));
      }
      _drawDrop(canvas, Offset(x, y), r, running: running);
    }
    for (var i = 0; i < 3; i++) {
      final p = (progress * 2.0 + i * 0.37) % 1.0;
      final x = (_rand(i * 17 + 9) * 0.8 + 0.1) * w;
      canvas.drawCircle(
        Offset(x, top + 2),
        4 + p * 16,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = Colors.white.withValues(alpha: (1 - p) * 0.26),
      );
    }
  }

  void _drawDrop(
    Canvas canvas,
    Offset c,
    double r, {
    bool running = false,
  }) {
    final shadowRect = Rect.fromCircle(
      center: c + Offset(r * 0.25, r * 0.5),
      radius: r * 1.3,
    );
    canvas.drawCircle(
      c + Offset(r * 0.25, r * 0.5),
      r * 1.3,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Colors.black.withValues(alpha: dark ? 0.24 : 0.12),
            Colors.transparent,
          ],
        ).createShader(shadowRect),
    );

    // Slightly pointed water bead (more tear-shaped while running): dark rim
    // towards the light, light gathered inside.
    final topY = c.dy - r * (running ? 1.55 : 1.10);
    final path = Path()
      ..moveTo(c.dx, topY)
      ..cubicTo(
        c.dx + r * 0.92,
        c.dy - r * 0.52,
        c.dx + r * 1.04,
        c.dy + r * 0.46,
        c.dx,
        c.dy + r,
      )
      ..cubicTo(
        c.dx - r * 1.04,
        c.dy + r * 0.46,
        c.dx - r * 0.92,
        c.dy - r * 0.52,
        c.dx,
        topY,
      )
      ..close();
    final bounds = path.getBounds();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const <Color>[Color(0x885B7FAE), Color(0xDDEEF8FF)]
              : const <Color>[Color(0x995D8CC2), Color(0xE6F4FBFF)],
        ).createShader(bounds),
    );
    canvas.save();
    canvas.clipPath(path);
    canvas.drawOval(
      Rect.fromCenter(
        center: c + Offset(-r * 0.30, -r * 0.30),
        width: r * 0.78,
        height: r * 0.52,
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.86),
    );
    canvas.drawCircle(
      c + Offset(r * 0.34, r * 0.42),
      math.max(0.6, r * 0.20),
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Colors.white.withValues(alpha: dark ? 0.42 : 0.55),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(
            center: c + Offset(r * 0.34, r * 0.42),
            radius: r * 0.20,
          ),
        ),
    );
    canvas.restore();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.6, r * 0.16)
        ..color = Colors.white.withValues(alpha: dark ? 0.36 : 0.48),
    );
    canvas.drawCircle(
      c + Offset(r * 0.38, r * 0.40),
      math.max(0.6, r * 0.11),
      Paint()..color = Colors.white.withValues(alpha: dark ? 0.65 : 0.80),
    );
  }

  void _paintFrost(Canvas canvas, double w, double h, double top) {
    final ink = dark ? const Color(0xFFE6F4FF) : const Color(0xFF4F86BB);
    _frostCorner(canvas, Offset(w, top), w, h, ink, seed: 17, bottomLeft: false);
    _frostCorner(canvas, Offset(0, h), w, h, ink, seed: 29, bottomLeft: true);
  }

  void _frostCorner(
    Canvas canvas,
    Offset corner,
    double w,
    double h,
    Color ink, {
    required int seed,
    required bool bottomLeft,
  }) {
    final reach = math.min(w, h) * 0.34;
    final rect = Rect.fromCircle(center: corner, radius: reach);
    canvas.drawCircle(
      corner,
      reach,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            ink.withValues(alpha: dark ? 0.20 : 0.18),
            ink.withValues(alpha: 0.05),
            ink.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.46, 1.0],
        ).createShader(rect),
    );
    final baseAngle = bottomLeft ? -math.pi / 2 : math.pi / 2;
    for (var i = 0; i < 18; i++) {
      final angle = baseAngle + _rand(seed + i * 7) * math.pi / 2;
      final length = reach * (0.22 + _rand(seed + i * 7 + 1) * 0.76);
      final direction = Offset(math.cos(angle), math.sin(angle));
      final start = corner + direction * (reach * 0.06);
      final end = corner + direction * length;
      final alpha = (0.08 + 0.34 * (1 - length / reach)).clamp(0.0, 0.40);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.1
        ..color = ink.withValues(alpha: alpha);
      canvas.drawLine(start, end, paint);
      if (length > reach * 0.32) {
        final barbAngle =
            angle + (_rand(seed + i * 7 + 2) < 0.5 ? -0.6 : 0.6);
        final mid = start + (end - start) * 0.62;
        canvas.drawLine(
          mid,
          mid +
              Offset(math.cos(barbAngle), math.sin(barbAngle)) * length * 0.24,
          paint,
        );
      }
    }
    for (var i = 0; i < 70; i++) {
      final angle = baseAngle + _rand(seed + 200 + i * 3) * math.pi / 2;
      final distance = reach * math.pow(_rand(seed + 200 + i * 3 + 1), 1.35);
      final p = corner + Offset(math.cos(angle), math.sin(angle)) * distance;
      final grain = 0.7 + _rand(seed + 200 + i * 3 + 2) * 0.9;
      final alpha =
          (0.10 + 0.36 * _rand(seed + 200 + i * 3 + 2)) *
          (1 - distance / reach);
      canvas.drawCircle(
        p,
        grain,
        Paint()..color = ink.withValues(alpha: alpha),
      );
    }
  }

  void _paintSunGlints(Canvas canvas, double w, double h, double top) {
    final shortest = math.min(w, h);
    final gx = ((progress * 2.0 + 0.12) % 1.25) - 0.12;
    final glintRect = Rect.fromLTWH((gx - 0.09) * w, top + 1, 0.18 * w, 2.2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(glintRect, const Radius.circular(2)),
      Paint()
        ..shader = LinearGradient(
          colors: <Color>[
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: dark ? 0.35 : 0.55),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(glintRect),
    );

    final origin = Offset(w * 0.80, top + h * 0.03);
    final bokeh = WeatherArt.bokeh;
    const spots = <(double, double, int)>[
      (0.04, 0.030, 1),
      (0.15, 0.020, 4),
      (0.29, 0.036, 8),
      (0.46, 0.018, 10),
      (0.68, 0.052, 2),
    ];
    for (var i = 0; i < spots.length; i++) {
      final (at, factor, sheet) = spots[i];
      final p = Offset(
        origin.dx - w * 0.50 * at,
        origin.dy + h * 0.40 * at,
      );
      final size = shortest * factor * 1.6;
      final twinkle = 0.5 + 0.5 * math.sin(progress * math.pi * 2 + i * 1.6);
      final alpha =
          (i == 4 ? 0.20 : 0.13) * (0.6 + 0.4 * twinkle) * (dark ? 0.7 : 1.0);
      if (bokeh.isNotEmpty) {
        final image = bokeh[sheet % bokeh.length];
        canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          Rect.fromCenter(center: p, width: size * 1.7, height: size),
          Paint()
            ..filterQuality = ui.FilterQuality.medium
            ..colorFilter = ui.ColorFilter.mode(
              Colors.white.withValues(alpha: alpha),
              BlendMode.modulate,
            ),
        );
      } else {
        canvas.drawCircle(
          p,
          size * 0.5,
          Paint()
            ..shader = RadialGradient(
              colors: <Color>[
                Colors.white.withValues(alpha: alpha),
                Colors.white.withValues(alpha: 0.0),
              ],
            ).createShader(Rect.fromCircle(center: p, radius: size * 0.5)),
        );
      }
    }
  }

  void _paintCloudShadows(
    Canvas canvas,
    double w,
    double h,
    double top, {
    required bool fog,
  }) {
    final base = fog
        ? Colors.white
        : (dark ? const Color(0xFF93B4D8) : const Color(0xFF3B5C84));
    for (var i = 0; i < 3; i++) {
      final rx = w * (0.30 + _rand(i * 31 + 2) * 0.22);
      final travel = (_rand(i * 31 + 1) + progress * (0.08 + i * 0.03)) % 1.0;
      final cx = -rx + travel * (w + rx * 2);
      final cy = top + h * (0.20 + i * 0.22);
      final rect = Rect.fromCenter(
        center: Offset(cx, cy),
        width: rx * 2,
        height: rx * 0.72,
      );
      canvas.drawOval(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: <Color>[
              base.withValues(alpha: fog ? 0.10 : (dark ? 0.06 : 0.05)),
              base.withValues(alpha: 0.0),
            ],
          ).createShader(rect),
      );
    }
  }

  void _drawImage(
    Canvas canvas,
    ui.Image image,
    Rect dst, {
    required double alpha,
  }) {
    if (alpha <= 0.01) return;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      dst,
      Paint()
        ..filterQuality = ui.FilterQuality.medium
        ..colorFilter = ui.ColorFilter.mode(
          Colors.white.withValues(alpha: alpha.clamp(0.0, 1.0)),
          BlendMode.modulate,
        ),
    );
  }

  @override
  bool shouldRepaint(covariant _WeatherScenePainter oldDelegate) {
    return oldDelegate.weather.kind != weather.kind ||
        oldDelegate.weather.isDay != weather.isDay ||
        oldDelegate.palette != palette ||
        oldDelegate.topInset != topInset ||
        oldDelegate.dark != dark ||
        oldDelegate.progressListenable != progressListenable;
  }
}

class _Cloud {
  const _Cloud({
    required this.x,
    required this.y,
    required this.scale,
    required this.speed,
    required this.alpha,
    required this.sheet,
    this.flip = false,
  });

  final double x;
  final double y;
  final double scale;
  final double speed;
  final double alpha;
  final int sheet;
  final bool flip;
}

double _frac(double value) => value - value.floorToDouble();

double _rand(int seed) => _frac(math.sin(seed * 12.9898 + 4.1414) * 43758.5453);
