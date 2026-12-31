import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/screens/now_playing_page.dart';
import 'package:minihomemusic_client/widgets/cover_art.dart';
import 'package:minihomemusic_client/widgets/player_widgets.dart';

import 'support/fakes.dart';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  String description = 'condition',
  int maxFrames = 240,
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

Future<TestHarness> _pumpApp(
  WidgetTester tester, {
  FakeServer? server,
  Size size = const Size(420, 860),
}) async {
  final harness = (await tester.runAsync(
    () => TestHarness.create(server: server),
  ))!;
  addTearDown(harness.disposeSync);
  _setWindowSize(tester, size);
  await tester.pumpWidget(
    MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
  );
  await tester.pump();
  return harness;
}

Future<void> _playAndOpenNowPlaying(
  WidgetTester tester,
  TestHarness harness,
) async {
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
  await _pumpUntil(
    tester,
    () => find.text('正在播放').evaluate().isNotEmpty,
    description: 'now playing page opened',
  );
  await tester.pump(const Duration(milliseconds: 450));
}

bool _hasEffectsChooser() {
  for (final tip in <String>['环形音波', '柱状音谱', '波浪音谱']) {
    if (find.byTooltip(tip).evaluate().isNotEmpty) return true;
  }
  return find.byIcon(Icons.waves_rounded).evaluate().isNotEmpty ||
      find.byIcon(Icons.equalizer_rounded).evaluate().isNotEmpty ||
      find.byIcon(Icons.album_rounded).evaluate().isNotEmpty;
}

void main() {
  testWidgets(
    'mobile mini player opens now playing as a full page without output, volume, cache line or queue button',
    (WidgetTester tester) async {
      final harness = await _pumpApp(tester);
      await _playAndOpenNowPlaying(tester, harness);

      // Full route page, not a bottom sheet.
      expect(find.text('正在播放'), findsWidgets);
      expect(find.byType(BottomSheet), findsNothing);
      final route = ModalRoute.of(tester.element(find.text('正在播放').first));
      expect(route, isNotNull, reason: '正在播放应为独立路由页面');
      expect(route!.opaque, isTrue, reason: '正在播放应为完整的不透明页面路由');

      // No output device selection.
      expect(find.text('输出设备'), findsNothing);
      expect(find.text('本机播放'), findsNothing);
      expect(find.byTooltip('选择输出设备'), findsNothing);

      // No volume slider or mute control.
      expect(find.byTooltip('静音'), findsNothing);
      expect(find.byTooltip('恢复音量'), findsNothing);
      expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
      expect(find.byIcon(Icons.volume_down_rounded), findsNothing);
      expect(find.byIcon(Icons.volume_off_rounded), findsNothing);
      final sliders = tester.widgetList<Slider>(find.byType(Slider));
      expect(
        sliders.where((slider) => slider.max == 100),
        isEmpty,
        reason: '正在播放页面不应包含 0-100 的音量滑块',
      );

      // No cache status line.
      expect(find.textContaining('本地缓存播放'), findsNothing);
      expect(find.textContaining('已缓存到本机'), findsNothing);

      // No bottom "播放队列 (N)" button.
      expect(find.textContaining('播放队列 ('), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'now playing cover area switches to lyrics and effects views',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.lyricsText =
          '[00:00.00]测试歌词第一行\n[00:05.00]测试歌词第二行';
      final harness = await _pumpApp(tester, server: server);
      await _playAndOpenNowPlaying(tester, harness);

      expect(find.text('封面'), findsWidgets);
      expect(find.text('歌词'), findsWidgets);
      expect(
        find.text('播放特效').evaluate().isNotEmpty ||
            find.text('特效').evaluate().isNotEmpty,
        isTrue,
        reason: '正在播放页面应提供“特效/播放特效”切换入口',
      );

      // Switch to lyrics.
      await tester.tap(find.text('歌词').first);
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.textContaining('测试歌词第一行').evaluate().isNotEmpty,
        description: 'lyrics view visible',
      );

      // Switch to effects.
      final effectsLabel = find.text('播放特效').evaluate().isNotEmpty
          ? '播放特效'
          : '特效';
      await tester.tap(find.text(effectsLabel).first);
      await tester.pump();
      await _pumpUntil(
        tester,
        _hasEffectsChooser,
        description: 'effects view visible',
        maxFrames: 80,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'now playing visual switches with mouse wheel and horizontal drag',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.lyricsText =
          '[00:00.00]鼠标滚动歌词第一行\n[00:05.00]鼠标滚动歌词第二行';
      final harness = await _pumpApp(tester, server: server);
      await _playAndOpenNowPlaying(tester, harness);

      final page = find.byType(NowPlayingPage);
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      pointer.hover(tester.getCenter(page));

      // Scroll down: cover -> lyrics.
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 100)));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.textContaining('鼠标滚动歌词第一行').evaluate().isNotEmpty,
        description: 'mouse wheel switched to lyrics',
      );

      // Scroll down again: lyrics -> effects.
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 100)));
      await tester.pump();
      await _pumpUntil(
        tester,
        _hasEffectsChooser,
        description: 'mouse wheel switched to effects',
        maxFrames: 80,
      );

      // Drag left: effects -> cover.
      await tester.drag(page, const Offset(-160, 0));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find
            .descendant(of: page, matching: find.byType(CoverArt))
            .evaluate()
            .isNotEmpty,
        description: 'horizontal drag switched back to cover',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'now playing playlist button sits at top left and opens playlist drawer',
    (WidgetTester tester) async {
      final harness = await _pumpApp(tester);
      await _playAndOpenNowPlaying(tester, harness);

      final playlistButton = find.byTooltip('播放列表');
      expect(playlistButton, findsOneWidget);
      final center = tester.getCenter(playlistButton);
      expect(
        center.dx,
        lessThan(420 / 2),
        reason: '播放列表按钮应位于页面左上角',
      );
      expect(
        center.dy,
        lessThan(140),
        reason: '播放列表按钮应位于顶部栏',
      );

      await tester.tap(playlistButton);
      await tester.pump();
      await _pumpUntil(
        tester,
        () =>
            find.text('播放列表').evaluate().isNotEmpty &&
            find.text('晚风').evaluate().isNotEmpty,
        description: 'playlist drawer opened with queue tracks',
        maxFrames: 80,
      );
      expect(find.text('播放列表'), findsWidgets);
      expect(find.text('晚风'), findsWidgets);
      expect(find.text('星河'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'home top bar has no theme switcher while settings keeps appearance theme',
    (WidgetTester tester) async {
      final harness = await _pumpApp(tester);

      expect(find.byTooltip('切换主题'), findsNothing);

      await tester.tap(find.byTooltip('菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本地设置'));
      await tester.pumpAndSettle();
      expect(find.text('外观主题'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'public network hides output target in top bar and playback/output card in settings',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.lan = false;
      server.bound = false;
      final harness = await _pumpApp(tester, server: server);

      expect(find.text('本机播放'), findsNothing);
      expect(find.byTooltip('选择输出设备'), findsNothing);
      expect(find.byTooltip('公网访问仅支持本机播放'), findsNothing);

      await tester.tap(find.byTooltip('菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本地设置'));
      await tester.pumpAndSettle();
      expect(find.text('外观主题'), findsOneWidget);
      expect(find.text('播放与输出'), findsNothing);
      expect(find.text('本机播放'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );
}
