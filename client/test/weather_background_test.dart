import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/screens/now_playing_page.dart';
import 'package:minihomemusic_client/services/weather_background.dart';
import 'package:minihomemusic_client/theme.dart';
import 'package:minihomemusic_client/widgets/weather_background.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

void main() {
  test('weather codes map to animation categories', () {
    expect(WeatherBackgroundService.kindForCode(0), WeatherKind.clear);
    expect(WeatherBackgroundService.kindForCode(2), WeatherKind.partlyCloudy);
    expect(WeatherBackgroundService.kindForCode(3), WeatherKind.cloudy);
    expect(WeatherBackgroundService.kindForCode(45), WeatherKind.fog);
    expect(WeatherBackgroundService.kindForCode(61), WeatherKind.rain);
    expect(WeatherBackgroundService.kindForCode(71), WeatherKind.snow);
    expect(WeatherBackgroundService.kindForCode(95), WeatherKind.thunder);
  });

  test('service resolves device location and current weather', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'ipwho.is') {
        return http.Response(
          jsonEncode(<String, Object?>{
            'success': true,
            'latitude': 32.06,
            'longitude': 118.79,
            'city': '南京',
            'region': '江苏',
            'country': '中国',
          }),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      }
      if (request.url.host == 'api.open-meteo.com') {
        return http.Response(
          jsonEncode(<String, Object?>{
            'current': <String, Object?>{
              'weather_code': 61,
              'is_day': 1,
              'temperature_2m': 18.5,
            },
          }),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      }
      return http.Response('not found', 404);
    });
    final service = WeatherBackgroundService(clientFactory: () => client);
    final state = await service.load(force: true);
    expect(state, isNotNull);
    expect(state!.kind, WeatherKind.rain);
    expect(state.isDay, isTrue);
    expect(state.location, '南京');
    expect(state.temperatureC, 18.5);
  });

  test('sun moves left to right across the daytime', () {
    expect(sunProgressAt(DateTime(2026, 1, 1, 6)), 0.0);
    expect(sunProgressAt(DateTime(2026, 1, 1, 12)), closeTo(6 / 13, 1e-9));
    expect(sunProgressAt(DateTime(2026, 1, 1, 19)), 1.0);
    expect(sunProgressAt(DateTime(2026, 1, 1, 4)), 0.0);
    expect(sunProgressAt(DateTime(2026, 1, 1, 23)), 1.0);
    expect(
      sunProgressAt(DateTime(2026, 1, 1, 8)),
      lessThan(sunProgressAt(DateTime(2026, 1, 1, 15))),
    );
  });

  testWidgets('weather background paints every scene without errors', (
    tester,
  ) async {
    final palette = AppThemes.liquidGlass.palette;
    for (final kind in WeatherKind.values) {
      for (final isDay in <bool>[true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  WeatherScene(
                    weather: WeatherState(kind: kind, isDay: isDay),
                    palette: palette,
                  ),
                  WeatherScene(
                    weather: WeatherState(kind: kind, isDay: isDay),
                    palette: palette,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('clouds stay in top third while rain and snow fill window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final palette = AppThemes.liquidGlass.palette;
    for (final entry in <(WeatherKind, bool)>[
      (WeatherKind.clear, false),
      (WeatherKind.partlyCloudy, false),
      (WeatherKind.cloudy, false),
      (WeatherKind.rain, true),
      (WeatherKind.thunder, true),
      (WeatherKind.snow, true),
      (WeatherKind.fog, true),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WeatherScene(
              weather: WeatherState(kind: entry.$1, isDay: true),
              palette: palette,
            ),
          ),
        ),
      );
      await tester.pump();
      final band = find.byKey(const ValueKey<String>('weather-scene-band'));
      expect(
        tester.getSize(band).height,
        closeTo(entry.$2 ? 600 : 204, 0.5),
        reason: entry.$1.name,
      );
    }
  });

  testWidgets('weather artwork is bundled with the client', (tester) async {
    for (final asset in const <String>[
      'assets/weather/sun.webp',
      'assets/weather/cloud-1.webp',
      'assets/weather/bokeh-1.webp',
    ]) {
      final data = await rootBundle.load(asset);
      expect(data.lengthInBytes, greaterThan(0), reason: asset);
    }
  });

  test('weather background toggle persists in local preferences', () async {
    final harness = await TestHarness.create(
      extraPreferences: const <String, Object>{'mhm_weather_background': true},
    );
    addTearDown(harness.disposeSync);
    expect(harness.controller.weatherBackgroundEnabled, isTrue);
    await harness.controller.setWeatherBackgroundEnabled(false);
    expect(harness.controller.weatherBackgroundEnabled, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('mhm_weather_background'), isFalse);
  });

  testWidgets('home and now playing use the animated weather backdrop', (
    tester,
  ) async {
    final harness = (await tester.runAsync(
      () => TestHarness.create(
        extraPreferences: const <String, Object>{'mhm_weather_background': true},
      ),
    ))!;
    addTearDown(harness.disposeSync);
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
    );
    await tester.pump();
    expect(find.byType(WeatherScene), findsOneWidget);

    await tester.tap(find.text('正在播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(NowPlayingPage), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.byType(WeatherScene),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('settings exposes the weather background switch', (
    tester,
  ) async {
    final harness = (await tester.runAsync(
      () => TestHarness.create(
        extraPreferences: const <String, Object>{'mhm_weather_background': true},
      ),
    ))!;
    addTearDown(harness.disposeSync);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('本地设置'));
    await tester.pumpAndSettle();
    expect(find.text('天气动画背景'), findsOneWidget);
    await tester.ensureVisible(find.text('天气动画背景'));
    await tester.pumpAndSettle();
    final switchFinder = find.byType(Switch);
    expect(switchFinder, findsOneWidget);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    await tester.tap(switchFinder);
    await tester.pumpAndSettle();
    expect(harness.controller.weatherBackgroundEnabled, isFalse);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
