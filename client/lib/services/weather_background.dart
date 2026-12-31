import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'client_log.dart';

/// Coarse weather categories the animated background can render.
enum WeatherKind { clear, partlyCloudy, cloudy, rain, thunder, snow, fog }

/// Snapshot of the device's current weather, including the day/night flag.
class WeatherState {
  const WeatherState({
    required this.kind,
    required this.isDay,
    this.location = '',
    this.temperatureC,
    this.updatedAt,
  });

  final WeatherKind kind;
  final bool isDay;
  final String location;
  final double? temperatureC;
  final DateTime? updatedAt;

  String get label {
    switch (kind) {
      case WeatherKind.clear:
        return '晴';
      case WeatherKind.partlyCloudy:
        return '多云';
      case WeatherKind.cloudy:
        return '阴';
      case WeatherKind.rain:
        return '雨';
      case WeatherKind.thunder:
        return '雷雨';
      case WeatherKind.snow:
        return '雪';
      case WeatherKind.fog:
        return '雾';
    }
  }

  /// Local-clock fallback used when the network lookup is unavailable, so the
  /// animated background still works offline.
  static WeatherState fallback({DateTime? now}) {
    final hour = (now ?? DateTime.now()).hour;
    return WeatherState(
      kind: WeatherKind.partlyCloudy,
      isDay: hour >= 6 && hour < 19,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'is_day': isDay,
    'location': location,
    'temperature': temperatureC,
    'updated_at': updatedAt?.millisecondsSinceEpoch,
  };

  static WeatherState? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kindName = raw['kind'];
    final kind = WeatherKind.values.firstWhere(
      (item) => item.name == kindName,
      orElse: () => WeatherKind.partlyCloudy,
    );
    final stamp = raw['updated_at'];
    return WeatherState(
      kind: kind,
      isDay: raw['is_day'] != false,
      location: (raw['location'] as String? ?? '').trim(),
      temperatureC: raw['temperature'] is num
          ? (raw['temperature'] as num).toDouble()
          : null,
      updatedAt: stamp is num
          ? DateTime.fromMillisecondsSinceEpoch(stamp.toInt())
          : null,
    );
  }
}

class _GeoPoint {
  const _GeoPoint({
    required this.latitude,
    required this.longitude,
    required this.location,
  });

  final double latitude;
  final double longitude;
  final String location;
}

/// Resolves the device's public IP location (keyless services, with fallbacks)
/// and the current weather via Open-Meteo. Results are cached in preferences
/// for 30 minutes; stale cached data is used when a refresh fails.
class WeatherBackgroundService {
  WeatherBackgroundService({
    http.Client Function()? clientFactory,
    ClientLogService? logger,
    this.timeout = const Duration(seconds: 5),
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _logger = logger;

  static const String cacheKey = 'mhm_weather_cache';
  static const Duration cacheTtl = Duration(minutes: 30);

  final http.Client Function() _clientFactory;
  final ClientLogService? _logger;
  final Duration timeout;

  WeatherState? cached(SharedPreferences? prefs) {
    final raw = prefs?.getString(cacheKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return WeatherState.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  Future<WeatherState?> load({
    SharedPreferences? prefs,
    bool force = false,
  }) async {
    final cachedState = cached(prefs);
    final stamp = cachedState?.updatedAt;
    final fresh =
        stamp != null && DateTime.now().difference(stamp) < cacheTtl;
    if (!force && cachedState != null && fresh) return cachedState;

    final fetched = await _fetch();
    if (fetched != null) {
      try {
        await prefs?.setString(cacheKey, jsonEncode(fetched.toJson()));
      } catch (_) {
        // Cache persistence is best-effort.
      }
      return fetched;
    }
    return cachedState;
  }

  Future<WeatherState?> _fetch() async {
    final client = _clientFactory();
    try {
      final point = await _fetchGeo(client);
      if (point == null) return null;
      return await _fetchWeather(client, point);
    } catch (e) {
      _logger?.debug(
        ClientLogCategory.network,
        '获取天气背景失败，使用离线天气',
        fields: <String, Object?>{'error': e.toString()},
      );
      return null;
    } finally {
      client.close();
    }
  }

  Future<_GeoPoint?> _fetchGeo(http.Client client) async {
    final candidates = <String>[
      'https://ipwho.is/',
      'https://ipapi.co/json/',
      'https://get.geojs.io/v1/ip/geo.json',
    ];
    for (final endpoint in candidates) {
      try {
        final response = await client
            .get(
              Uri.parse(endpoint),
              headers: const <String, String>{
                'Accept': 'application/json',
                'User-Agent': 'MiniHomeMusic-Client/1.0',
              },
            )
            .timeout(timeout);
        if (response.statusCode != 200) continue;
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is! Map) continue;
        if (decoded['success'] == false || decoded['error'] == true) continue;
        final lat = _toDouble(decoded['latitude']);
        final lon = _toDouble(decoded['longitude']);
        if (lat == null || lon == null) continue;
        final city = _toText(decoded['city']);
        final region = _toText(decoded['region']);
        final country = _toText(decoded['country']);
        final location = city.isNotEmpty
            ? city
            : (region.isNotEmpty ? region : country);
        return _GeoPoint(latitude: lat, longitude: lon, location: location);
      } catch (_) {
        // Try the next provider.
      }
    }
    return null;
  }

  Future<WeatherState?> _fetchWeather(
    http.Client client,
    _GeoPoint point,
  ) async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': point.latitude.toStringAsFixed(4),
      'longitude': point.longitude.toStringAsFixed(4),
      'current': 'weather_code,is_day,temperature_2m',
      'timezone': 'auto',
    });
    try {
      final response = await client
          .get(
            uri,
            headers: const <String, String>{
              'Accept': 'application/json',
              'User-Agent': 'MiniHomeMusic-Client/1.0',
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) return null;
      final current = decoded['current'];
      if (current is! Map) return null;
      final code = _toInt(current['weather_code']) ?? 0;
      final isDayValue = _toInt(current['is_day']);
      final now = DateTime.now();
      final isDay = isDayValue != null
          ? isDayValue == 1
          : (now.hour >= 6 && now.hour < 19);
      return WeatherState(
        kind: kindForCode(code),
        isDay: isDay,
        location: point.location,
        temperatureC: _toDouble(current['temperature_2m']),
        updatedAt: now,
      );
    } catch (_) {
      return null;
    }
  }

  /// Maps WMO weather interpretation codes to animation categories.
  static WeatherKind kindForCode(int code) {
    if (code == 0) return WeatherKind.clear;
    if (code == 1 || code == 2) return WeatherKind.partlyCloudy;
    if (code == 3) return WeatherKind.cloudy;
    if (code == 45 || code == 48) return WeatherKind.fog;
    if (code == 71 ||
        code == 73 ||
        code == 75 ||
        code == 77 ||
        code == 85 ||
        code == 86) {
      return WeatherKind.snow;
    }
    if (code == 95 || code == 96 || code == 99) return WeatherKind.thunder;
    if (code >= 51 && code <= 67 || code >= 80 && code <= 82) {
      return WeatherKind.rain;
    }
    return WeatherKind.partlyCloudy;
  }

  static double? _toDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static int? _toInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static String _toText(Object? value) {
    if (value is String) return value.trim();
    return '';
  }
}
