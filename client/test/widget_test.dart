import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/state/app_controller.dart';
import 'package:minihomemusic_client/widgets/player_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  String description = 'condition',
  int maxFrames = 200,
}) async {
  for (var frame = 0; frame < maxFrames; frame++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 8)),
    );
    if (predicate()) {
      await tester.pump();
      return;
    }
  }
  fail('Timed out waiting for $description');
}

void _setWindowSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets(
    'desktop flow: library -> search -> cached local playback -> cache settings',
    (WidgetTester tester) async {
      final harness = (await tester.runAsync(() => TestHarness.create()))!;
      addTearDown(harness.disposeSync);
      _setWindowSize(tester, const Size(1280, 800));

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pump();

      expect(find.text('晚风'), findsOneWidget);
      expect(find.text('星河'), findsOneWidget);
      expect(find.text('MiniHomeMusic'), findsOneWidget);
      expect(find.text('全部歌曲'), findsWidgets);

      await tester.tap(find.text('在线搜歌').first);
      await tester.pump();
      expect(find.text('全部来源'), findsOneWidget);
      expect(find.text('找到想听的歌，先缓存再播放'), findsNothing);

      await tester.enterText(find.byType(TextField).first, '夜色');
      await tester.tap(find.text('搜索'));
      await _pumpUntil(
        tester,
        () =>
            !harness.controller.searching &&
            harness.controller.searchResults.isNotEmpty,
        description: 'search results',
      );
      await tester.pump();
      expect(find.text('夜色'), findsWidgets);

      final onlineTrack = harness.controller.searchResults.single;
      await tester.tap(find.text('夜色').last);
      await _pumpUntil(
        tester,
        () =>
            harness.controller.player.playing &&
            harness.controller.isTrackCached(onlineTrack) &&
            !harness.controller.isPreparingCurrent &&
            harness.engine.resumeCalls >= 1,
        description: 'online track cached and playing',
      );
      expect(harness.server.streamRequests.length, 1);
      expect(File(harness.engine.sourcePaths.single).existsSync(), isTrue);
      await tester.pump();

      await tester.tap(find.text('本地设置').first);
      await tester.pump();
      expect(find.text('本机音频缓存'), findsOneWidget);
      expect(find.textContaining('1 首已缓存'), findsOneWidget);
      expect(find.textContaining('在线歌手 · 最近使用'), findsOneWidget);
      expect(find.text('夜色'), findsWidgets);

      await tester.ensureVisible(find.text('清理全部缓存'));
      await tester.pump();
      await tester.tap(find.text('清理全部缓存'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('清理缓存'));
      await _pumpUntil(
        tester,
        () =>
            harness.controller.cacheEntries.isEmpty &&
            !harness.controller.cacheClearing,
        description: 'cache cleared through settings',
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.textContaining('暂无缓存'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'mobile layout shows playlist chips, mini player and now playing sheet',
    (WidgetTester tester) async {
      final harness = (await tester.runAsync(() => TestHarness.create()))!;
      addTearDown(harness.disposeSync);
      _setWindowSize(tester, const Size(420, 860));

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pump();

      expect(find.text('全部歌曲'), findsWidgets);
      expect(find.text('测试歌单'), findsNothing);

      await tester.tap(find.byTooltip('选择歌单'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('测试歌单'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('测试歌单'), findsNothing);

      await tester.tap(find.text('星河').first);
      await _pumpUntil(
        tester,
        () =>
            harness.controller.player.playing &&
            harness.controller.isTrackCached(harness.controller.tracks[1]) &&
            !harness.controller.isPreparingCurrent &&
            harness.engine.resumeCalls >= 1,
        description: 'mobile playback started',
      );
      await tester.pump();
      expect(find.byType(MiniPlayer), findsOneWidget);

      await tester.tap(find.text('队列').last);
      await tester.pump();
      expect(find.byType(MiniPlayer), findsOneWidget);

      await tester.tap(find.byType(MiniPlayer));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('正在播放'), findsOneWidget);
      expect(find.text('输出设备'), findsOneWidget);
      expect(find.textContaining('已缓存到本机'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets('first-run connect, setup and entry into the library', (
    WidgetTester tester,
  ) async {
    final server = FakeServer();
    server.configured = false;
    server.authenticated = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final cacheDir = Directory.systemTemp.createTempSync('mhm_widget_setup_');
    final engine = FakeAudioEngine();
    final controller = AppController(
      apiClientFactory: server.client,
      sseClientFactory: server.sseClient,
      cacheClient: server.client(),
      audioEngineFactory: () async => engine,
      cacheDirectoryProvider: () async => cacheDir,
    );
    addTearDown(() {
      controller.dispose();
      engine.dispose();
      server.closeSseSync();
      try {
        if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    await tester.runAsync(() => controller.initialize());
    expect(controller.stage, AppStage.needServer);

    _setWindowSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      MiniHomeMusicApp(controller: controller, autoInitialize: false),
    );
    await tester.pump();

    expect(find.text('连接你的 MiniHomeMusic'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField).first,
      'http://music.test:8090',
    );
    await tester.tap(find.text('连接服务器'));
    await _pumpUntil(
      tester,
      () => controller.stage == AppStage.needAuth,
      description: 'auth screen',
    );
    await tester.pump();

    expect(find.text('创建管理员账号'), findsOneWidget);
    final fields = find.byType(TextField).evaluate().toList();
    expect(fields.length, 3);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(0)).controller?.text,
      'admin',
    );

    await tester.enterText(find.byType(TextField).at(1), 'short');
    await tester.enterText(find.byType(TextField).at(2), 'short');
    await tester.tap(find.text('创建管理员并进入'));
    await tester.pump();
    expect(find.text('密码至少需要 8 个字符'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(1), 'password123');
    await tester.enterText(find.byType(TextField).at(2), 'password123');
    await tester.tap(find.text('创建管理员并进入'));
    await _pumpUntil(
      tester,
      () => controller.stage == AppStage.ready,
      description: 'ready after setup',
    );
    await _pumpUntil(
      tester,
      () => !controller.tracksLoading && controller.tracks.isNotEmpty,
      description: 'tracks after setup',
    );
    await tester.pump();

    expect(find.text('MiniHomeMusic'), findsOneWidget);
    expect(find.text('全部歌曲'), findsWidgets);
    expect(find.text('晚风'), findsOneWidget);
    final setupRequest = server.requestsTo('POST', '/api/auth/setup').single;
    expect(setupRequest.json, <String, dynamic>{
      'username': 'admin',
      'password': 'password123',
    });
    expect(server.authenticated, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    server.closeSseSync();
    try {
      if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
    } catch (_) {}
  });
}
