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
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/screens/now_playing_page.dart';
import 'package:minihomemusic_client/services/audio_engine.dart';
import 'package:minihomemusic_client/widgets/player_widgets.dart';
import 'package:window_manager/window_manager.dart';

import '../test/support/fakes.dart';

const _frameStep = Duration(milliseconds: 33); // 30 fps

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
  _Recorder(this.key, this.dir);

  final GlobalKey key;
  final Directory dir;
  int index = 0;

  Future<void> frame(WidgetTester tester) async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (index == 0) {
      // ignore: avoid_print
      print('CAPTURE ${dir.path} ${image.width}x${image.height}');
    }
    await File(
      '${dir.path}/${index.toString().padLeft(5, '0')}.rgba',
    ).writeAsBytes(data!.buffer.asUint8List(), flush: false);
    index += 1;
    image.dispose();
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
    final landDir = Directory(
      '/home/allan/work/minihomemusic/client/build/promo_raw/landscape',
    );
    final portDir = Directory(
      '/home/allan/work/minihomemusic/client/build/promo_raw/portrait',
    );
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
    final onlineDemo = Track(
      id: 'online:netease:2001',
      type: 'online',
      source: 'netease',
      remoteId: '2001',
      provider: '网易云',
      title: '晚风 (Live)',
      artist: '林深',
      album: '夏夜现场',
      duration: 238,
      cover:
          '/api/library/cover?id=${Uri.encodeQueryComponent('online:netease:2001')}',
      streamUrl: '/api/stream/online?source=netease&id=2001',
    );

    final server = FakeServer(
      tracks: demoTracks,
      favorites: <Track>[demoTracks[1], demoTracks[3]],
      searchResults: <Track>[onlineDemo],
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
      const Playlist(id: 'folder:test', name: '夜晚漫步', kind: 'folder', count: 4),
    ];
    const coverDir = '/home/allan/work/minihomemusic/client/build/promo_covers';
    for (final entry in <String, String>{
      'local:a': 'local_a.png',
      'local:b': 'local_b.png',
      'local:c': 'local_c.png',
      'local:d': 'local_d.png',
      'local:e': 'local_e.png',
      'local:f': 'local_f.png',
      'online:netease:2001': 'online_2001.png',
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

    final harness = (await tester.runAsync(
      () => TestHarness.create(
        server: server,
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
      for (final track in <Track>[...demoTracks, onlineDemo]) {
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
    final land = _Recorder(key, landDir);

    // 1. Home library.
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
    await land.sequence(tester, 10, onTick: (i) => engine.emitPosition(40.0 + i));

    // 4. Cover tab.
    await tester.tap(find.text('封面').first);
    await tester.pump();
    await land.sequence(tester, 12, onTick: (i) => engine.emitPosition(52.0 + i));

    // 5. Lyrics tab.
    await tester.tap(find.text('歌词').first);
    await tester.pump();
    await land.sequence(
      tester,
      18,
      onTick: (i) => engine.emitPosition(12 + i * 1.2),
    );

    // 6. Effects: vinyl record only (the slow-motion accent is added in the
    // video edit).
    await tester.tap(find.text('特效').first);
    await tester.pump();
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
    await land.sequence(tester, 10);
    await tester.tap(find.text('在线搜歌').first);
    await tester.pump();
    await land.sequence(tester, 10);
    await tester.enterText(find.byType(TextField).first, '晚风');
    await tester.pump();
    await land.sequence(tester, 6);
    await tester.tap(find.text('搜索'));
    await _until(
      tester,
      () => !controller.searching && controller.searchResults.isNotEmpty,
      description: 'online search results',
    );
    await land.sequence(tester, 14);
    await tester.tap(find.text('晚风 (Live)').first);
    await _until(
      tester,
      () =>
          controller.player.playing &&
          controller.player.track?.title == '晚风 (Live)' &&
          !controller.isPreparingCurrent,
      description: 'online track playing',
    );
    await land.sequence(
      tester,
      22,
      onTick: (i) {
        engine.emitPosition(5 + i * 1.1);
        _emitSpectrum(engine, i + 80);
      },
    );

    // 8. Back to library and appearance settings.
    await tester.tap(find.text('音乐库').first);
    await tester.pump();
    await land.sequence(tester, 10);
    await tester.tap(find.text('本地设置').first);
    await tester.pump();
    await land.sequence(tester, 14);
    await tester.ensureVisible(find.text('天气动画背景'));
    await tester.pump();
    await land.sequence(tester, 14);
    await tester.tap(find.text('音乐库').first);
    await tester.pump();
    await land.sequence(tester, 10);

    // --- Portrait segment ----------------------------------------------------
    await tester.runAsync(() async {
      await windowManager.setMinimumSize(const Size(360, 620));
      await windowManager.setSize(const Size(420, 840));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 200));
    final port = _Recorder(key, portDir);
    await land.sequence(tester, 0);

    // 1. Mobile home.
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
    await port.sequence(
      tester,
      20,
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
    await port.sequence(
      tester,
      16,
      onTick: (i) => engine.emitPosition(12 + i * 1.0),
    );

    // 5. Effects tab: vinyl record only.
    await tester.tap(
      find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.text('特效'),
      ),
    );
    await tester.pump();
    await port.sequence(
      tester,
      26,
      onTick: (i) {
        _emitSpectrum(engine, i + 30);
        engine.emitPosition(40 + i * 0.35);
      },
    );

    // 6. Queue drawer.
    await tester.tap(find.byTooltip('播放列表'));
    await tester.pump();
    await port.sequence(tester, 14);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await port.sequence(tester, 10);

    // 7. Collapse now playing back to home.
    await tester.tap(find.byTooltip('收起'));
    await tester.pump();
    await port.sequence(
      tester,
      18,
      onTick: (i) {
        engine.emitPosition(52 + i * 0.5);
        _emitSpectrum(engine, i + 60);
      },
    );

    // 8. Mobile settings quick look.
    await tester.tap(find.text('本地设置').last);
    await tester.pump();
    await port.sequence(tester, 14);
    await tester.tap(find.text('音乐库').last);
    await tester.pump();
    await port.sequence(tester, 12);

    timeDilation = 1.0;
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
