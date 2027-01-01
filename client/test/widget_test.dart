import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/screens/now_playing_page.dart';
import 'package:minihomemusic_client/state/app_controller.dart';
import 'package:minihomemusic_client/theme.dart';
import 'package:minihomemusic_client/widgets/player_widgets.dart';
import 'package:minihomemusic_client/widgets/theme_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/page_transition.dart';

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
      expect(find.byTooltip('本地设置'), findsOneWidget);
      expect(find.byTooltip('后台管理'), findsOneWidget);
      expect(find.text('本地设置'), findsNothing);
      expect(find.text('后台管理'), findsNothing);
      expect(find.textContaining('服务端 v'), findsNothing);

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

      await tester.tap(find.byTooltip('本地设置'));
      await tester.pump();
      expect(find.text('本机缓存'), findsOneWidget);
      expect(find.textContaining('1 首已缓存'), findsOneWidget);
      expect(find.textContaining('在线歌手 · 最近使用'), findsNothing);
      expect(find.text('音频'), findsOneWidget);
      expect(find.text('封面'), findsOneWidget);
      expect(find.text('歌词'), findsOneWidget);
      expect(find.text('歌单与收藏'), findsOneWidget);
      expect(find.text('夜色'), findsNothing);

      await tester.ensureVisible(find.text('清理全部缓存'));
      await tester.pump();
      await tester.tap(find.text('清理全部缓存'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('清理缓存'));
      await _pumpUntil(
        tester,
        () =>
            harness.controller.cacheEntries.isEmpty &&
            !harness.controller.hasLocalCache &&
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
    'mobile layout shows playlist chips, mini player and now playing page',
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
      expect(find.text('队列'), findsNothing);
      final navBar = tester.widget<NavigationBar>(
        find.byType(NavigationBar),
      );
      expect(
        navBar.destinations
            .map((destination) => (destination as NavigationDestination).label)
            .toList(),
        <String>['音乐库', '正在播放', '搜歌'],
      );
      expect(find.byTooltip('菜单'), findsOneWidget);
      await tester.tap(find.byTooltip('菜单'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('本地设置'), findsOneWidget);
      expect(find.text('后台管理'), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pump(const Duration(milliseconds: 350));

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

      await tester.tap(find.byType(MiniPlayer));
      await pumpPageTransition(tester, find.byType(NowPlayingPage));
      expect(find.text('正在播放'), findsOneWidget);
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(find.text('输出设备'), findsNothing);
      expect(find.textContaining('已缓存到本机'), findsNothing);
      expect(find.textContaining('本地缓存播放'), findsNothing);
      expect(find.textContaining('播放队列 ('), findsNothing);

      await tester.tap(
        find.descendant(
          of: find.byType(NowPlayingPage),
          matching: find.text('歌词'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(
        find.descendant(
          of: find.byType(NowPlayingPage),
          matching: find.text('特效'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byTooltip('播放列表'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('播放列表'), findsOneWidget);
      expect(find.text('星河'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'portrait now-playing tab opens the page and hides the bottom tab bar',
    (WidgetTester tester) async {
      final harness = (await tester.runAsync(() => TestHarness.create()))!;
      addTearDown(harness.disposeSync);
      _setWindowSize(tester, const Size(420, 860));

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pump();

      await tester.tap(find.text('正在播放'));
      await pumpPageTransition(tester, find.byType(NowPlayingPage));
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);

      await tester.tap(find.byTooltip('收起'));
      await pumpPageTransition(
        tester,
        find.byType(NowPlayingPage),
        popping: true,
      );
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);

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
      autoLoadWeather: false,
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

  testWidgets('theme switcher applies presets and persists the choice', (
    WidgetTester tester,
  ) async {
    final harness = (await tester.runAsync(() => TestHarness.create()))!;
    addTearDown(harness.disposeSync);
    _setWindowSize(tester, const Size(1280, 900));

    await tester.pumpWidget(
      MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('本地设置'));
    await tester.pumpAndSettle();

    expect(find.text('外观主题'), findsOneWidget);
    expect(find.text('极光'), findsOneWidget);
    expect(find.text('液态玻璃'), findsWidgets);
    expect(find.text('暖阳'), findsOneWidget);
    expect(find.text('柔风'), findsOneWidget);
    expect(find.text('暗色'), findsOneWidget);
    expect(find.text('亮色'), findsOneWidget);
    expect(find.text('色调'), findsOneWidget);
    expect(find.text('跟随主题'), findsOneWidget);
    expect(find.text('蓝色'), findsOneWidget);
    expect(find.text('粉色'), findsOneWidget);
    expect(harness.controller.themeId, AppThemeId.liquidGlass);

    await tester.ensureVisible(find.text('极光'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('极光'));
    await tester.pumpAndSettle();
    expect(harness.controller.themeId, AppThemeId.aurora);

    final glassCard = find.descendant(
      of: find.byType(ThemePickerGrid),
      matching: find.text('液态玻璃'),
    );
    await tester.ensureVisible(glassCard);
    await tester.pumpAndSettle();
    await tester.tap(glassCard);
    await tester.pumpAndSettle();

    expect(harness.controller.themeId, AppThemeId.liquidGlass);
    final settingsContext = tester.element(find.text('外观主题'));
    expect(
      Theme.of(settingsContext).extension<AppPalette>()?.id,
      AppThemeId.liquidGlass,
    );
    expect(Theme.of(settingsContext).brightness, Brightness.light);
    expect(
      Theme.of(settingsContext).textTheme.bodyMedium?.letterSpacing,
      AppThemes.liquidGlass.palette.bodyLetterSpacing,
    );
    expect(
      Theme.of(settingsContext).textTheme.titleLarge?.fontWeight,
      AppThemes.liquidGlass.palette.headingWeight,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('mhm_ui_theme'), 'liquid-glass');

    await tester.ensureVisible(find.text('蓝色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('蓝色'));
    await tester.pumpAndSettle();

    expect(harness.controller.hueId, AppHueId.blue);
    expect(prefs.getString('mhm_ui_hue'), 'blue');
    final huePalette = Theme.of(
      tester.element(find.text('外观主题')),
    ).extension<AppPalette>()!;
    expect(
      huePalette.amber,
      AppThemes.of(AppThemeId.liquidGlass, hue: AppHueId.blue).palette.amber,
    );
    expect(huePalette.amber, isNot(AppThemes.liquidGlass.palette.amber));

    expect(find.byTooltip('切换主题'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    harness.disposeSync();
  });

  testWidgets(
    'cache limit supports custom MB values, unlimited and about card stays minimal',
    (WidgetTester tester) async {
      final harness = (await tester.runAsync(() => TestHarness.create()))!;
      addTearDown(harness.disposeSync);
      _setWindowSize(tester, const Size(1280, 800));
      final controller = harness.controller;

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: controller, autoInitialize: false),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('本地设置'));
      await tester.pump();

      await tester.ensureVisible(find.text('自定义上限'));
      await tester.pump();
      await tester.tap(find.text('自定义上限'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('自定义缓存上限'), findsOneWidget);
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '99');
      await tester.tap(find.widgetWithText(FilledButton, '应用'));
      await tester.pump();
      expect(find.text('缓存上限不能小于 100 MB'), findsOneWidget);

      await tester.enterText(field, '150');
      await tester.tap(find.widgetWithText(FilledButton, '应用'));
      await _pumpUntil(
        tester,
        () => controller.cacheLimitBytes == 150 * AppController.mib,
        description: 'custom cache limit applied',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('自定义缓存上限'), findsNothing);
      expect(find.text('150 MB'), findsWidgets);

      await tester.ensureVisible(find.text('无限制'));
      await tester.pump();
      await tester.tap(find.text('无限制'));
      await _pumpUntil(
        tester,
        () => controller.cacheLimitUnlimited,
        description: 'unlimited cache limit applied',
      );
      await tester.pump();
      expect(controller.cacheLimitBytes, AppController.unlimitedCacheLimitBytes);
      expect(find.textContaining('/ 无限制'), findsOneWidget);

      await tester.ensureVisible(find.text('关于客户端'));
      await tester.pump();
      expect(find.text('客户端版本'), findsOneWidget);
      expect(find.text('服务端版本'), findsOneWidget);
      expect(find.text('音乐目录'), findsNothing);
      expect(find.text('在线来源'), findsNothing);
      expect(find.text('MusicFree 插件'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );
}
