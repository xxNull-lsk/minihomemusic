import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;

/// Lazily decoded weather artwork shared by the animated backdrop and the glass
/// overlay. The six cloud sheets are translucent cumulus paintings; the sun and
/// bokeh sheets supply the warm light and lens flare for clear skies.
class WeatherArt {
  const WeatherArt._();

  static ui.Image? sun;
  static final List<ui.Image> clouds = <ui.Image>[];
  static final List<ui.Image> bokeh = <ui.Image>[];
  static bool _loaded = false;
  static Future<void>? _loading;

  static Future<void> load() => _loading ??= _load();

  static Future<void> _load() async {
    if (_loaded) return;
    try {
      sun = await _decode('assets/weather/sun.webp');
      for (var i = 1; i <= 6; i++) {
        final image = await _decode('assets/weather/cloud-$i.webp');
        if (image != null) clouds.add(image);
      }
      for (var i = 1; i <= 12; i++) {
        final image = await _decode('assets/weather/bokeh-$i.webp');
        if (image != null) bokeh.add(image);
      }
      _loaded = true;
    } catch (_) {
      // Art is optional: scenes fall back to procedural shapes when missing.
    }
  }

  static Future<ui.Image?> _decode(String key) async {
    try {
      final data = await rootBundle.load(key);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (_) {
      return null;
    }
  }
}
