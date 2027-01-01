import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show timeDilation;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/admin_models.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/screens/now_playing_page.dart';
import 'package:minihomemusic_client/services/audio_engine.dart';
import 'package:minihomemusic_client/services/weather_background.dart';
import 'package:minihomemusic_client/widgets/player_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../test/support/fakes.dart';

const _frameStep = Duration(milliseconds: 33); // 30 fps

/// Test double that lets the promo capture cycle through real client weather
/// scenes without any network lookup.
class _PromoWeatherService extends WeatherBackgroundService {
  _PromoWeatherService(this.state);

  WeatherState state;

  @override
  WeatherState? cached(SharedPreferences? prefs) => state;

  @override
  Future<WeatherState?> load({
    SharedPreferences? prefs,
    bool force = false,
  }) async => state;
}

Track _demoLocal(
  String id,
  String title,
  String artist,
  String album,
  double duration,
) {
  return Track(
    id: id,
    type: 'local',
    title: title,
    artist: artist,
    album: album,
    duration: duration,
    streamUrl: '/api/stream/local?id=$id',
    playlistId: 'all',
    playlistName: '全部歌曲',
    cover: '/api/library/cover?id=${Uri.encodeQueryComponent(id)}',
    filename: '$title.mp3',
  );
}

Future<void> _until(
  WidgetTester tester,
  bool Function() predicate, {
  required String description,
  int maxFrames = 240,
}) async {
  for (var i = 0; i < maxFrames; i++) {
    await tester.pump(const Duration(milliseconds: 40));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    if (predicate()) {
      await tester.pump();
      return;
    }
  }
  fail('Timed out waiting for $description');
}

class _Recorder {
  _Recorder(this.key, this.dir, {this.pixelRatio = 1.0});

  final GlobalKey key;
  final Directory dir;
  final double pixelRatio;
  int index = 0;
  final Map<String, int> marks = <String, int>{};
  int? _width;
  int? _height;

  void mark(String name) {
    marks[name] = index;
    // ignore: avoid_print
    print('MARK ${dir.path} $name $index');
  }

  Future<void> frame(WidgetTester tester) async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (index == 0) {
      _width = image.width;
      _height = image.height;
      // ignore: avoid_print
      print('CAPTURE ${dir.path} ${image.width}x${image.height}');
    }
    await File(
      '${dir.path}/${index.toString().padLeft(5, '0')}.rgba',
    ).writeAsBytes(data!.buffer.asUint8List(), flush: false);
    index += 1;
    image.dispose();
  }

  void finish() {
    File('${dir.path}/meta.json').writeAsStringSync(
      jsonEncode(<String, Object?>{
        'width': _width ?? 0,
        'height': _height ?? 0,
        'pixelRatio': pixelRatio,
        'fps': 30,
        'frames': index,
        'marks': marks,
      }),
    );
  }

  Future<void> sequence(
    WidgetTester tester,
    int count, {
    void Function(int index)? onTick,
  }) async {
    // Each unit is 66ms of demo time (two 30fps frames), keeping the pacing
    // identical to the original sequence counts while recording smoother video.
    final frames = count * 2;
    for (var i = 0; i < frames; i++) {
      if (i.isEven) onTick?.call(i ~/ 2);
      await tester.pump(_frameStep);
      await frame(tester);
    }
  }
}

void _emitSpectrum(FakeAudioEngine engine, int tick) {
  final fft = Float32List(128);
  final wave = Float32List(128);
  for (var i = 0; i < 128; i++) {
    final bass = (1 - i / 128).clamp(0.0, 1.0);
    fft[i] = (0.18 +
            0.55 * bass * (0.55 + 0.45 * ((tick * 0.35 + i * 0.11) % 1.0)))
        .clamp(0.0, 1.0);
    wave[i] =
        0.55 *
        (((tick + i) % 24) / 12 - 1) *
        (0.4 + 0.6 * ((tick * 0.1) % 1.0));
  }
  engine.emitSpectrum(AudioSpectrum(fft: fft, wave: wave));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('record promo demo', (tester) async {
    final cwd = Directory.current.absolute.path;
    final clientRoot = cwd.endsWith('/client') ? cwd : '$cwd/client';
    final rawRoot = '$clientRoot/build/promo_raw';
    final landDir = Directory('$rawRoot/landscape');
    final portDir = Directory('$rawRoot/portrait');
    for (final dir in <Directory>[landDir, portDir]) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);
    }

    final demoTracks = <Track>[
      _demoLocal('local:a', '晚风', '林深', '夏夜来信', 222),
      _demoLocal('local:b', '星河入梦', '苏禾', '夜航', 248),
      _demoLocal('local:c', '晴天漫步', '陈屿', '晴日手记', 198),
      _demoLocal('local:d', '海边来信', '许知', '潮汐', 266),
      _demoLocal('local:e', '城市微光', '白昼乐队', '霓虹之前', 235),
      _demoLocal('local:f', '雨停之后', '顾南', '蓝色窗台', 252),
    ];
    Track onlineDemo(
      String remoteId,
      String title,
      String artist,
      String album,
      double duration,
    ) {
      return Track(
        id: 'online:netease:$remoteId',
        type: 'online',
        source: 'netease',
        remoteId: remoteId,
        provider: '网易云',
        title: title,
        artist: artist,
        album: album,
        duration: duration,
        cover:
            '/api/library/cover?id=${Uri.encodeQueryComponent('online:netease:$remoteId')}',
        streamUrl: '/api/stream/online?source=netease&id=$remoteId',
      );
    }

    final searchResults = <Track>[
      onlineDemo('2001', '晚风 (Live)', '林深', '夏夜现场', 238),
      onlineDemo('2002', '晚风', '林深', '夏夜来信', 222),
      onlineDemo('2003', '夏夜晚风', '苏禾', '夜航', 205),
      onlineDemo('2004', '晚风吹过', '陈屿', '晴日手记', 231),
      onlineDemo('2005', '晚风钢琴版', '白昼乐队', '霓虹之前', 186),
      onlineDemo('2006', '晚风与你', '许知', '潮汐', 244),
      onlineDemo('2007', '晚风轻轻', '顾南', '蓝色窗台', 217),
    ];

    final server = FakeServer(
      tracks: demoTracks,
      favorites: <Track>[demoTracks[1], demoTracks[3]],
      searchResults: searchResults,
    );
    server.settings = server.settings.copyWith(
      aiSelectEnabled: true,
      aiApiUrl: 'https://api.example.com/v1',
      aiApiKeySet: true,
      aiModel: 'gpt-4o-mini',
      aiRecommendThemes: const <AIRecommendTheme>[
        AIRecommendTheme(
          id: 'ai-night',
          name: '晚风夜行',
          keywords: '夜晚、晚风、城市民谣、放松',
          directory: '晚风夜行',
          scheduleTime: '20:00',
          scheduleMode: 'daily',
          voiceCommand: '播放晚风夜行',
          count: 6,
          maxSongs: 30,
          scheduleEnabled: true,
          createdAt: '2027-01-01T10:00:00+08:00',
          lastRefreshedAt: '2027-01-01T20:00:00+08:00',
        ),
        AIRecommendTheme(
          id: 'ai-focus',
          name: '专注时刻',
          keywords: '轻音乐、钢琴、专注、工作',
          directory: '专注时刻',
          scheduleTime: '09:00',
          scheduleMode: 'weekdays',
          scheduleWeekdays: <int>[1, 2, 3, 4, 5],
          voiceCommand: '播放专注时刻',
          count: 8,
          maxSongs: 40,
          scheduleEnabled: true,
          createdAt: '2027-01-01T10:05:00+08:00',
          lastRefreshedAt: '2027-01-01T09:00:00+08:00',
        ),
        AIRecommendTheme(
          id: 'ai-coffee',
          name: '周末咖啡',
          keywords: '爵士、Bossa Nova、慵懒、周末',
          directory: '周末咖啡',
          scheduleTime: '10:30',
          scheduleMode: 'weekdays',
          scheduleWeekdays: <int>[6, 7],
          voiceCommand: '播放周末咖啡',
          count: 6,
          maxSongs: 30,
          scheduleEnabled: true,
          createdAt: '2027-01-01T10:10:00+08:00',
          lastRefreshedAt: '2027-01-01T10:30:00+08:00',
        ),
      ],
    );
    server.voicePlugins = const <VoicePluginInfo>[
      VoicePluginInfo(
        id: 'vp-ha',
        name: 'Home Assistant',
        version: '2.4.0',
        author: '内置',
        description: '把 Home Assistant 的灯光、空调、窗帘与场景接入小爱音箱。',
        enabled: true,
        builtin: true,
        builtinVersion: '2.4.0',
        configActions: <String>['list_devices'],
        commands: <VoicePluginCommandInfo>[
          VoicePluginCommandInfo(
            id: 'light_on',
            description: '打开客厅灯',
            match: '打开{device}',
            examples: <String>['打开客厅灯', '把客厅灯打开'],
          ),
          VoicePluginCommandInfo(
            id: 'climate_set',
            description: '调节主卧空调',
            examples: <String>['主卧空调调到 26 度'],
          ),
          VoicePluginCommandInfo(
            id: 'scene_movie',
            description: '启动观影模式',
            examples: <String>['打开观影模式'],
          ),
        ],
      ),
      VoicePluginInfo(
        id: 'vp-mijia',
        name: '米家',
        version: '2.1.0',
        author: '内置',
        description: '通过米家开放接口控制灯具、空调、插座与回家、离家场景。',
        enabled: true,
        builtin: true,
        builtinVersion: '2.1.0',
        commands: <VoicePluginCommandInfo>[
          VoicePluginCommandInfo(id: 'turn_on', description: '打开卧室灯', examples: <String>['打开卧室灯']),
          VoicePluginCommandInfo(id: 'ac', description: '打开卧室空调', examples: <String>['打开卧室空调']),
          VoicePluginCommandInfo(id: 'scene_home', description: '触发回家场景', examples: <String>['我回家了']),
        ],
      ),
      VoicePluginInfo(
        id: 'vp-nexhome',
        name: 'NEXHOME',
        version: '1.3.0',
        author: '内置',
        description: '将 NEXHOME 的灯光、窗帘和空调设备接入语音控制。',
        enabled: true,
        builtin: true,
        builtinVersion: '1.3.0',
        commands: <VoicePluginCommandInfo>[
          VoicePluginCommandInfo(id: 'curtain', description: '打开客厅窗帘', examples: <String>['打开客厅窗帘']),
          VoicePluginCommandInfo(id: 'light', description: '关闭餐厅灯', examples: <String>['关闭餐厅灯']),
        ],
      ),
    ];
    server.voiceTestResult = const VoicePluginTestResponse(
      matched: true,
      pluginId: 'vp-ha',
      pluginName: 'Home Assistant',
      commandId: 'light_on',
      result: '已打开客厅灯 · light.living_room → on',
    );
    server.lyricsText =
        '[00:00.00]晚风轻拂过耳边\n'
        '[00:08.00]星光落在旧窗前\n'
        '[00:16.00]把今天的疲惫交给夜色\n'
        '[00:24.00]让旋律慢慢带走时间\n'
        '[00:32.00]晚风轻拂过耳边\n'
        '[00:40.00]星河在远处眨眼\n';
    server.playlistOverrides = <Playlist>[
      const Playlist(id: 'all', name: '全部歌曲', kind: 'system', count: 6),
      const Playlist(id: 'favorites', name: '我的收藏', kind: 'favorites', count: 2),
      const Playlist(id: 'folder:test', name: '夜晚漫步', kind: 'folder', count: 2),
      const Playlist(id: 'folder:ai-night', name: '晚风夜行', kind: 'folder', count: 4),
      const Playlist(id: 'folder:ai-focus', name: '专注时刻', kind: 'folder', count: 3),
      const Playlist(id: 'folder:ai-coffee', name: '周末咖啡', kind: 'folder', count: 3),
    ];
    // AI playlists: 4 tracks in 晚风夜行; the two remaining tracks stay in the
    // regular folder playlist so counts stay coherent.
    server.trackFolderAssignments.addAll(<String, String>{
      'local:a': 'folder:ai-night',
      'local:d': 'folder:ai-night',
      'local:e': 'folder:ai-night',
      'local:f': 'folder:ai-night',
      'local:b': 'folder:test',
      'local:c': 'folder:test',
    });
    final coverDir = '$clientRoot/build/promo_covers';
    for (final entry in <String, String>{
      'local:a': 'local_a.png',
      'local:b': 'local_b.png',
      'local:c': 'local_c.png',
      'local:d': 'local_d.png',
      'local:e': 'local_e.png',
      'local:f': 'local_f.png',
      'online:netease:2001': 'online_2001.png',
      'online:netease:2002': 'online_2002.png',
      'online:netease:2003': 'online_2003.png',
      'online:netease:2004': 'online_2004.png',
      'online:netease:2005': 'online_2005.png',
      'online:netease:2006': 'online_2006.png',
      'online:netease:2007': 'online_2007.png',
    }.entries) {
      server.coverOverrides[entry.key] =
          File('$coverDir/${entry.value}').readAsBytesSync();
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final weatherCache = jsonEncode(<String, Object?>{
      'kind': 'partlyCloudy',
      'is_day': true,
      'location': '南京',
      'temperature': 22.0,
      'updated_at': now,
    });
    final promoWeather = _PromoWeatherService(
      WeatherState(
        kind: WeatherKind.partlyCloudy,
        isDay: true,
        location: '南京',
        temperatureC: 22.0,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(now),
      ),
    );

    final harness = (await tester.runAsync(
      () => TestHarness.create(
        server: server,
        weatherService: promoWeather,
        extraPreferences: <String, Object>{
          'mhm_ui_theme': 'liquid-glass',
          'mhm_weather_background': true,
          'mhm_weather_cache': weatherCache,
        },
      ),
    ))!;
    addTearDown(harness.disposeSync);
    final controller = harness.controller;
    final engine = harness.engine;

    // Pre-cache every demo cover so the first captured frame already shows the
    // album art instead of the fallback gradient.
    await tester.runAsync(() async {
      for (final track in <Track>[...demoTracks, ...searchResults]) {
        await controller.ensureCoverCached(track.cover);
      }
    });

    // Landscape window.
    await tester.runAsync(() async {
      await windowManager.ensureInitialized();
      await windowManager.setMinimumSize(const Size(720, 540));
      await windowManager.setSize(const Size(1280, 800));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });

    // Frame capture takes ~125 ms on this software-rendered desktop, so slow
    // Flutter's animation clock to match 30 fps video time. The Timer-driven
    // weather clock also divides by timeDilation, keeping it at real speed.
    timeDilation = 3.7;
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MiniHomeMusicApp(
          controller: controller,
          autoInitialize: false,
        ),
      ),
    );
    await _until(
      tester,
      () => controller.tracks.length == 6 && !controller.tracksLoading,
      description: 'demo tracks loaded',
    );
    await tester.pump(const Duration(milliseconds: 300));

    // --- Landscape segment ---------------------------------------------------
    final land = _Recorder(key, landDir, pixelRatio: 1.5);

    // 1. Home library.
    land.mark('home');
    await land.sequence(tester, 16, onTick: (i) => engine.emitPosition(2.0));

    // 2. Play first track.
    await tester.tap(find.text('晚风').first);
    await _until(
      tester,
      () =>
          controller.player.playing &&
          controller.player.track?.title == '晚风' &&
          !controller.isPreparingCurrent,
      description: 'first track playing',
    );
    land.mark('playing');
    await land.sequence(
      tester,
      24,
      onTick: (i) {
        engine.emitPosition(6 + i * 1.4);
        _emitSpectrum(engine, i);
      },
    );

    // 3. Queue view.
    await tester.tap(find.text('播放队列').first);
    await tester.pump();
    land.mark('queue');
    await land.sequence(tester, 10, onTick: (i) => engine.emitPosition(40.0 + i));

    // 4. Cover tab.
    await tester.tap(find.text('封面').first);
    await tester.pump();
    land.mark('cover');
    await land.sequence(tester, 12, onTick: (i) => engine.emitPosition(52.0 + i));

    // 5. Lyrics tab.
    await tester.tap(find.text('歌词').first);
    await tester.pump();
    land.mark('lyrics');
    await land.sequence(
      tester,
      18,
      onTick: (i) => engine.emitPosition(12 + i * 1.2),
    );

    // 6. Effects: vinyl record only, recorded at real-time speed (3 s).
    await tester.tap(find.text('特效').first);
    await tester.pump();
    land.mark('effects');
    await land.sequence(
      tester,
      45,
      onTick: (i) {
        _emitSpectrum(engine, i + 20);
        engine.emitPosition(60 + i * 0.35);
      },
    );

    // 7. Back to library, then online search.
    await tester.tap(find.text('音乐库').first);
    await tester.pump();
    land.mark('library_return');
    await land.sequence(tester, 10);
    await tester.tap(find.text('在线搜歌').first);
    await tester.pump();
    land.mark('search');
    await land.sequence(tester, 12);
    await tester.enterText(find.byType(TextField).first, '晚风');
    await tester.pump();
    land.mark('search_typed');
    await land.sequence(tester, 10);
    await tester.tap(find.text('搜索'));
    await _until(
      tester,
      () => !controller.searching && controller.searchResults.isNotEmpty,
      description: 'online search results',
    );
    land.mark('search_results');
    await land.sequence(tester, 24);
    await tester.tap(find.text('晚风 (Live)').first);
    await _until(
      tester,
      () =>
          controller.player.playing &&
          controller.player.track?.title == '晚风 (Live)' &&
          !controller.isPreparingCurrent,
      description: 'online track playing',
    );
    land.mark('search_playing');
    await land.sequence(
      tester,
      28,
      onTick: (i) {
        engine.emitPosition(5 + i * 1.1);
        _emitSpectrum(engine, i + 80);
      },
    );

    // 8. Back to library and appearance settings.
    await tester.tap(find.text('音乐库').first);
    await tester.pump();
    land.mark('library_after_search');
    await land.sequence(tester, 10);
    await tester.tap(find.byTooltip('本地设置').first);
    await tester.pump();
    land.mark('settings');
    await land.sequence(tester, 14);
    await tester.ensureVisible(find.text('天气动画背景'));
    await tester.pump();
    land.mark('settings_weather');
    await land.sequence(tester, 14);
    await tester.tap(find.text('音乐库').first);
    await tester.pump();
    land.mark('home_outro');
    await land.sequence(tester, 10);

    // --- Weather time-lapse: six real client weather states -----------------
    final weatherStates = <(String, WeatherState)>[
      (
        'weather_clear_day',
        WeatherState(
          kind: WeatherKind.clear,
          isDay: true,
          location: '南京',
          temperatureC: 24.0,
          updatedAt: DateTime.now(),
        ),
      ),
      (
        'weather_cloudy_day',
        WeatherState(
          kind: WeatherKind.cloudy,
          isDay: true,
          location: '南京',
          temperatureC: 22.0,
          updatedAt: DateTime.now(),
        ),
      ),
      (
        'weather_rain_day',
        WeatherState(
          kind: WeatherKind.rain,
          isDay: true,
          location: '南京',
          temperatureC: 19.0,
          updatedAt: DateTime.now(),
        ),
      ),
      (
        'weather_thunder_day',
        WeatherState(
          kind: WeatherKind.thunder,
          isDay: true,
          location: '南京',
          temperatureC: 18.0,
          updatedAt: DateTime.now(),
        ),
      ),
      (
        'weather_snow_day',
        WeatherState(
          kind: WeatherKind.snow,
          isDay: true,
          location: '南京',
          temperatureC: -2.0,
          updatedAt: DateTime.now(),
        ),
      ),
      (
        'weather_clear_night',
        WeatherState(
          kind: WeatherKind.clear,
          isDay: false,
          location: '南京',
          temperatureC: 12.0,
          updatedAt: DateTime.now(),
        ),
      ),
    ];
    for (final entry in weatherStates) {
      promoWeather.state = entry.$2;
      await tester.runAsync(() => controller.refreshWeather(force: true));
      await tester.pump();
      await _until(
        tester,
        () =>
            controller.weather?.kind == entry.$2.kind &&
            controller.weather?.isDay == entry.$2.isDay &&
            controller.weather?.temperatureC == entry.$2.temperatureC,
        description: entry.$1,
      );
      land.mark(entry.$1);
      await land.sequence(
        tester,
        30,
        onTick: (i) => engine.emitPosition(20.0 + i * 0.3),
      );
    }
    // Restore partly cloudy for the feature chapters that follow.
    promoWeather.state = WeatherState(
      kind: WeatherKind.partlyCloudy,
      isDay: true,
      location: '南京',
      temperatureC: 22.0,
      updatedAt: DateTime.now(),
    );
    await tester.runAsync(() => controller.refreshWeather(force: true));
    await tester.pump();
    await _until(
      tester,
      () => controller.weather?.kind == WeatherKind.partlyCloudy,
      description: 'weather restored',
    );

    // --- AI recommendation playlists ----------------------------------------
    land.mark('ai_home');
    await land.sequence(tester, 8, onTick: (i) => engine.emitPosition(20.0 + i * 0.4));
    await tester.tap(find.text('晚风夜行').first);
    await _until(
      tester,
      () =>
          controller.selectedPlaylistId == 'folder:ai-night' &&
          controller.tracks.length == 4 &&
          !controller.tracksLoading,
      description: 'AI playlist loaded',
    );
    land.mark('ai_playlist');
    await land.sequence(
      tester,
      36,
      onTick: (i) {
        engine.emitPosition(20.0 + i * 0.4);
        _emitSpectrum(engine, i);
      },
    );
    await tester.tap(find.byTooltip('更多操作').first);
    await _until(
      tester,
      () => find.text('刷新歌单').evaluate().isNotEmpty,
      description: 'AI playlist more menu',
    );
    land.mark('ai_menu');
    await land.sequence(tester, 16, onTick: (i) => engine.emitPosition(34.0 + i * 0.3));
    // Dismiss the popup via the modal barrier without activating anything.
    await tester.tapAt(const Offset(100, 760));
    await tester.pump();

    // --- Multiple output targets --------------------------------------------
    await tester.tap(find.byTooltip('选择输出设备').first);
    await tester.pump();
    await _until(
      tester,
      () => find.byType(PopupMenuItem<String>).evaluate().length >= 2,
      description: 'output target menu',
    );
    await tester.pump(const Duration(milliseconds: 350));
    land.mark('output_menu');
    await land.sequence(tester, 12);
    await tester.tap(
      find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.text('客厅音箱'),
      ).last,
    );
    await _until(
      tester,
      () => controller.activeTarget == OutputTarget.speaker,
      description: 'speaker target selected',
    );
    land.mark('output_speaker');
    await land.sequence(tester, 14, onTick: (i) => engine.emitPosition(36.0 + i * 0.2));

    await tester.tap(find.byTooltip('本地设置').first);
    await tester.pump();
    await _until(
      tester,
      () => find.text('播放与输出').evaluate().isNotEmpty,
      description: 'playback settings card',
    );
    await tester.ensureVisible(find.text('播放与输出'));
    await tester.pump(const Duration(milliseconds: 250));
    land.mark('output_settings');
    await land.sequence(tester, 18);

    await tester.tap(find.text('音乐库').first);
    await tester.pump();
    await land.sequence(tester, 8);
    await tester.tap(find.byTooltip('选择输出设备').first);
    await tester.pump();
    await _until(
      tester,
      () => find.byType(PopupMenuItem<String>).evaluate().isNotEmpty,
      description: 'output target menu again',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(
      find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.text('本机播放'),
      ).last,
    );
    await _until(
      tester,
      () => controller.activeTarget == OutputTarget.local,
      description: 'local target restored',
    );
    land.mark('output_local');
    await land.sequence(tester, 10);

    // --- Voice plugins control smart-home devices ---------------------------
    await tester.tap(find.byTooltip('后台管理').first);
    await tester.pump();
    await _until(
      tester,
      () => find.text('语音插件').evaluate().isNotEmpty,
      description: 'admin navigation',
    );
    await tester.tap(find.text('语音插件').first);
    await tester.pump();
    await _until(
      tester,
      () =>
          find.text('Home Assistant').evaluate().isNotEmpty &&
          find.text('米家').evaluate().isNotEmpty,
      description: 'voice plugins loaded',
    );
    land.mark('voice_plugins');
    await land.sequence(tester, 26);

    await tester.tap(find.text('测试语音指令').first);
    await tester.pump();
    await _until(
      tester,
      () => find.byType(TextField).evaluate().isNotEmpty,
      description: 'voice test panel',
    );
    await tester.enterText(find.byType(TextField).first, '打开客厅灯');
    await tester.pump();
    land.mark('voice_test_ready');
    await land.sequence(tester, 8);
    await tester.tap(find.widgetWithText(FilledButton, '测试语音指令'));
    await _until(
      tester,
      () =>
          find.text('匹配成功').evaluate().isNotEmpty &&
          find.textContaining('已打开客厅灯').evaluate().isNotEmpty,
      description: 'voice test result',
    );
    land.mark('voice_result');
    await land.sequence(tester, 26);

    // Back to all songs with local output before the portrait segment.
    await tester.tap(find.text('音乐库').first);
    await tester.pump();
    await _until(
      tester,
      () => find.text('全部歌曲').evaluate().isNotEmpty,
      description: 'sidebar visible after admin',
    );
    await tester.tap(find.text('全部歌曲').first);
    await _until(
      tester,
      () =>
          controller.selectedPlaylistId == 'all' &&
          controller.tracks.length == 6 &&
          !controller.tracksLoading &&
          controller.activeTarget == OutputTarget.local,
      description: 'restored all songs and local output',
    );
    land.mark('home_after_features');
    await land.sequence(tester, 8, onTick: (i) => engine.emitPosition(42.0 + i * 0.5));
    land.finish();

    // --- Portrait segment ----------------------------------------------------
    await tester.runAsync(() async {
      await windowManager.setMinimumSize(const Size(360, 620));
      await windowManager.setSize(const Size(420, 840));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 200));
    final port = _Recorder(key, portDir, pixelRatio: 2.0);

    // 1. Mobile home.
    port.mark('home');
    await port.sequence(
      tester,
      14,
      onTick: (i) {
        engine.emitPosition(30 + i * 0.5);
        _emitSpectrum(engine, i);
      },
    );

    // 2. Play another track.
    await tester.tap(find.text('星河入梦').first);
    await _until(
      tester,
      () =>
          controller.player.playing &&
          controller.player.track?.title == '星河入梦' &&
          !controller.isPreparingCurrent,
      description: 'portrait track playing',
    );
    port.mark('playing');
    await port.sequence(
      tester,
      18,
      onTick: (i) {
        engine.emitPosition(5 + i * 1.2);
        _emitSpectrum(engine, i + 10);
      },
    );

    // 3. Open now playing.
    expect(find.byType(MiniPlayer), findsOneWidget);
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    port.mark('now_playing');
    await port.sequence(
      tester,
      26,
      onTick: (i) => engine.emitPosition(26 + i * 0.5),
    );
    expect(find.byType(NowPlayingPage), findsOneWidget);

    // 4. Lyrics tab.
    await tester.tap(
      find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.text('歌词'),
      ),
    );
    await tester.pump();
    port.mark('lyrics');
    await port.sequence(
      tester,
      20,
      onTick: (i) => engine.emitPosition(12 + i * 1.0),
    );

    // 5. Effects tab: vinyl record only, real-time speed.
    await tester.tap(
      find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.text('特效'),
      ),
    );
    await tester.pump();
    port.mark('effects');
    await port.sequence(
      tester,
      26,
      onTick: (i) {
        _emitSpectrum(engine, i + 30);
        engine.emitPosition(40 + i * 0.35);
      },
    );

    // 6. Return to the cover tab, then open the queue drawer.
    await tester.tap(
      find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.text('封面'),
      ),
    );
    await tester.pump();
    port.mark('cover_again');
    await port.sequence(
      tester,
      8,
      onTick: (i) => engine.emitPosition(48 + i * 0.35),
    );
    await tester.tap(find.byTooltip('播放列表'));
    await tester.pump();
    port.mark('queue_drawer');
    await port.sequence(tester, 22);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    port.mark('now_playing_after_queue');
    await port.sequence(tester, 12);

    // 7. Collapse now playing back to home.
    await tester.tap(find.byTooltip('收起'));
    await tester.pump();
    port.mark('home_collapsed');
    await port.sequence(
      tester,
      22,
      onTick: (i) {
        engine.emitPosition(52 + i * 0.5);
        _emitSpectrum(engine, i + 60);
      },
    );

    // 8. Mobile settings quick look (via the top-bar overflow menu).
    await tester.tap(find.byTooltip('菜单'));
    await _until(
      tester,
      () => find.text('本地设置').evaluate().isNotEmpty,
      description: 'mobile settings menu',
    );
    port.mark('menu');
    await port.sequence(tester, 6);
    await tester.tap(find.text('本地设置').last);
    await tester.pump();
    port.mark('settings');
    await port.sequence(tester, 18);
    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    port.mark('home_outro');
    await port.sequence(tester, 14);
    port.finish();

    timeDilation = 1.0;
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
