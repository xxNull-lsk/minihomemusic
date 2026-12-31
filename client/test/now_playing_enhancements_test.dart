import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/screens/now_playing_page.dart';
import 'package:minihomemusic_client/screens/queue_view.dart';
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

Future<void> _pumpFrames(WidgetTester tester, {int frames = 20}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
}

Future<TestHarness> _pumpAndOpenNowPlaying(
  WidgetTester tester, {
  FakeServer? server,
  Size size = const Size(420, 900),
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
  await tester.tap(find.text('星河').first);
  await _pumpUntil(
    tester,
    () =>
        harness.controller.player.playing &&
        harness.controller.isTrackCached(harness.controller.tracks[1]) &&
        !harness.controller.isPreparingCurrent &&
        harness.engine.resumeCalls >= 1,
    description: 'playback started',
  );
  await tester.pump();
  await tester.tap(find.byType(MiniPlayer));
  await _pumpUntil(
    tester,
    () => find.text('正在播放').evaluate().isNotEmpty,
    description: 'now playing page opened',
  );
  await tester.pump(const Duration(milliseconds: 400));
  return harness;
}

Track _pluginLyricsCandidate() {
  return Track.fromJson(<String, dynamic>{
    'id': 'online:plugin:test:3001',
    'type': 'online',
    'source': 'plugin:test',
    'remote_id': '3001',
    'plugin_id': 'test',
    'provider': '测试插件',
    'title': '星河 插件版（完整名称）',
    'artist': '插件歌手',
    'album': '插件专辑',
    'duration': 180,
    'stream_url': '/api/stream/plugin?id=3001',
  });
}

void main() {
  testWidgets(
    'now playing visual tabs follow drag continuously and settle like queue tabs',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.lyricsText = '[00:00.00]滑动测试歌词';
      final harness = await _pumpAndOpenNowPlaying(
        tester,
        server: server,
      );
      final page = find.byType(NowPlayingPage);

      expect(
        find.descendant(of: page, matching: find.byType(TabBar)),
        findsOneWidget,
      );
      final tabViewFinder = find.descendant(
        of: page,
        matching: find.byType(TabBarView),
      );
      expect(tabViewFinder, findsOneWidget);
      final controller = tester
          .widget<TabBarView>(tabViewFinder)
          .controller!;
      expect(controller.index, 0);

      final coverFinder = find.descendant(
        of: page,
        matching: find.byType(CoverArt),
      );
      final coverBefore = tester.getCenter(coverFinder).dx;
      final gesture = await tester.startGesture(
        tester.getCenter(tabViewFinder),
      );
      await gesture.moveBy(const Offset(-90, 0));
      await tester.pump();

      // 滑动过程中页面与 tab 指示器就应跟随手指连续变化，而不是等到松手。
      expect(controller.animation!.value, greaterThan(0.0));
      expect(controller.animation!.value, lessThan(1.0));
      expect(tester.getCenter(coverFinder).dx, lessThan(coverBefore));

      await gesture.moveBy(const Offset(-180, 0));
      await tester.pump();
      expect(controller.animation!.value, greaterThan(0.4));
      await gesture.up();
      await _pumpFrames(tester, frames: 24);
      expect(controller.index, 1);
      expect(find.text('搜索歌词').hitTestable(), findsOneWidget);

      await tester.tap(
        find.descendant(of: page, matching: find.text('特效')).first,
      );
      await _pumpFrames(tester, frames: 20);
      expect(controller.index, 2);
      expect(find.byType(QueueEffectsView).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'now playing detail button opens reused song info dialog and cover search',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.searchResults = <Track>[
        makeOnlineTrack(
          'online:netease:9001',
          '星河候选封面',
          cover: 'https://example.com/cover.jpg',
        ),
      ];
      final harness = await _pumpAndOpenNowPlaying(tester, server: server);

      final favoriteButton = find.byTooltip('加入收藏').hitTestable();
      final infoButton = find.byTooltip('查看歌曲详情').hitTestable();
      expect(favoriteButton, findsOneWidget);
      expect(infoButton, findsOneWidget);
      final favoriteCenter = tester.getCenter(favoriteButton);
      final infoCenter = tester.getCenter(infoButton);
      expect(
        (favoriteCenter.dx - infoCenter.dx).abs(),
        lessThan(90),
        reason: '歌曲详情按钮应紧邻收藏按钮',
      );

      await tester.tap(infoButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('歌曲信息'), findsOneWidget);
      expect(find.text('歌名'), findsOneWidget);
      expect(find.text('歌手'), findsOneWidget);
      expect(find.text('专辑'), findsOneWidget);
      expect(find.text('更换封面'), findsOneWidget);
      expect(find.text('关闭'), findsOneWidget);

      await tester.tap(find.text('更换封面'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.byType(CoverSearchPage).evaluate().isNotEmpty,
        description: 'mobile cover search page opened',
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(CoverSearchPage), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await _pumpUntil(
        tester,
        () => find.text('星河候选封面').evaluate().isNotEmpty,
        description: 'cover candidates loaded',
      );
      expect(find.text('为《星河》更换封面'), findsOneWidget);
      expect(find.textContaining('来源：网易云'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '使用'));
      await _pumpUntil(
        tester,
        () => server.coverUpdateCalls == 1,
        description: 'cover update requested',
      );
      await _pumpUntil(
        tester,
        () =>
            harness.controller.player.track?.cover.contains(
              '/api/library/cover?id=local:b',
            ) ??
            false,
        description: 'local cover applied to player track',
      );
      await _pumpUntil(
        tester,
        () => find.byType(CoverSearchPage).evaluate().isEmpty,
        description: 'cover search page closed after applying',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CoverSearchPage), findsNothing);
      expect(find.text('搜索并更换封面'), findsNothing);
      expect(find.text('歌曲信息'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'wide screen cover search stays in a dialog',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.searchResults = <Track>[
        makeOnlineTrack(
          'online:netease:9002',
          '宽屏封面候选',
          cover: 'https://example.com/wide-cover.jpg',
        ),
      ];
      final harness = await _pumpAndOpenNowPlaying(tester, server: server);
      tester.view.physicalSize = const Size(1200, 800);
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byTooltip('查看歌曲详情').hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('更换封面'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.text('搜索并更换封面').evaluate().isNotEmpty,
        description: 'wide cover search dialog opened',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CoverSearchPage), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
      await _pumpUntil(
        tester,
        () => find.text('宽屏封面候选').evaluate().isNotEmpty,
        description: 'wide cover candidates loaded',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'mobile lyrics search opens a full page with full names, sources and preview',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.searchResults = <Track>[
        makeOnlineTrack('online:netease:2001', '星河 完整原唱版'),
        _pluginLyricsCandidate(),
      ];
      server.previewLyrics['netease:2001'] =
          '[00:00.00]第一首预览歌词\n[00:05.00]完全匹配星河';
      server.previewLyrics['plugin:test:3001'] =
          '[00:00.00]插件预览歌词\n[00:04.00]可用于判断是否匹配';
      final harness = await _pumpAndOpenNowPlaying(tester, server: server);
      final controller = harness.controller;

      await tester.tap(find.text('歌词').first);
      await _pumpFrames(tester, frames: 20);
      await _pumpUntil(
        tester,
        () => find.text('搜索歌词').hitTestable().evaluate().isNotEmpty,
        description: 'lyrics view and search button visible',
      );

      await tester.tap(find.text('搜索歌词').hitTestable());
      await _pumpUntil(
        tester,
        () => find.byType(LyricsSearchPage).evaluate().isNotEmpty,
        description: 'mobile lyrics search page opened',
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(LyricsSearchPage), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);

      await _pumpUntil(
        tester,
        () =>
            find.text('星河 完整原唱版').evaluate().isNotEmpty &&
            find.textContaining('正在检查可下载歌词').evaluate().isEmpty,
        description: 'lyrics candidates loaded and checked',
      );
      expect(find.text('星河 插件版（完整名称）'), findsOneWidget);
      expect(find.text('来源：网易云'), findsOneWidget);
      expect(find.text('来源：测试插件（plugin:test）'), findsOneWidget);
      expect(server.previewLyricsCalls, 2);
      expect(
        server.previewLyricsRequests.any(
          (request) =>
              request['remote_id'] == '2001' &&
              request['source'] == 'netease',
        ),
        isTrue,
      );
      expect(
        server.previewLyricsRequests.any(
          (request) =>
              request['remote_id'] == '3001' &&
              request['source'] == 'plugin:test',
        ),
        isTrue,
      );
      expect(server.lyricsDownloadCalls, 0);

      // Preview uses the lyrics already fetched during automatic checking.
      await tester.tap(find.text('预览歌词').first);
      await _pumpUntil(
        tester,
        () =>
            server.previewLyricsCalls == 2 &&
            find.textContaining('第一首预览歌词').evaluate().isNotEmpty,
        description: 'first lyrics preview shown',
      );
      expect(find.text('收起预览'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Switch preview to the plugin candidate.
      await tester.tap(find.text('预览歌词'));
      await _pumpUntil(
        tester,
        () =>
            server.previewLyricsCalls == 2 &&
            find.textContaining('插件预览歌词').evaluate().isNotEmpty,
        description: 'plugin lyrics preview shown',
      );
      expect(
        server.previewLyricsRequests.any(
          (request) =>
              request['remote_id'] == '3001' &&
              request['source'] == 'plugin:test',
        ),
        isTrue,
      );
      expect(find.textContaining('第一首预览歌词'), findsNothing);
      expect(tester.takeException(), isNull);

      // Download the plugin candidate's lyrics and return to now playing.
      await tester.tap(find.text('使用此歌词').last);
      await _pumpUntil(
        tester,
        () => server.lyricsDownloadCalls == 1,
        description: 'lyrics download requested',
      );
      expect(server.lyricsDownloadRequests.single, <String, String>{
        'track_id': controller.player.track!.id,
        'remote_id': '3001',
        'source': 'plugin:test',
      });
      await _pumpUntil(
        tester,
        () => find.byType(LyricsSearchPage).evaluate().isEmpty,
        description: 'lyrics page closed after download',
      );
      await tester.pump(const Duration(milliseconds: 350));
      await _pumpUntil(
        tester,
        () => find.text('插件预览歌词').evaluate().isNotEmpty,
        description: 'downloaded lyrics shown in lyrics view',
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'lyrics search auto-checks downloadability and hides unavailable sources',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.searchResults = <Track>[
        makeOnlineTrack('online:netease:4001', '可下载歌词候选'),
        makeOnlineTrack('online:netease:4002', '暂无歌词错误候选'),
        makeOnlineTrack('online:netease:4003', '空歌词候选'),
        _pluginLyricsCandidate(),
      ];
      server.previewLyrics['netease:4001'] = '[00:00.00]可下载歌词内容';
      server.previewLyricsErrors['netease:4002'] = '该歌曲暂无歌词';
      server.previewLyrics['netease:4003'] = '';
      server.previewLyrics['plugin:test:3001'] = '[00:00.00]插件可下载歌词';
      final harness = await _pumpAndOpenNowPlaying(tester, server: server);

      await tester.tap(find.text('歌词').first);
      await _pumpFrames(tester, frames: 20);
      await _pumpUntil(
        tester,
        () => find.text('搜索歌词').hitTestable().evaluate().isNotEmpty,
        description: 'lyrics view and search button visible',
      );
      await tester.tap(find.text('搜索歌词').hitTestable());
      await _pumpUntil(
        tester,
        () => find.byType(LyricsSearchPage).evaluate().isNotEmpty,
        description: 'mobile lyrics search page opened',
      );
      await _pumpUntil(
        tester,
        () =>
            server.previewLyricsCalls == 4 &&
            find.textContaining('正在检查可下载歌词').evaluate().isEmpty &&
            find.text('可下载歌词候选').evaluate().isNotEmpty,
        description: 'lyrics availability checked',
      );

      expect(find.text('可下载歌词候选'), findsOneWidget);
      expect(find.text('星河 插件版（完整名称）'), findsOneWidget);
      expect(find.text('暂无歌词错误候选'), findsNothing);
      expect(find.text('空歌词候选'), findsNothing);
      expect(server.previewLyricsCalls, 4);
      expect(server.lyricsDownloadCalls, 0);
      expect(find.text('使用此歌词'), findsNWidgets(2));

      server.searchResults = <Track>[
        makeOnlineTrack('online:netease:4004', '全部不可下载候选'),
      ];
      server.previewLyricsErrors['netease:4004'] = '该歌曲暂无歌词';
      final queryField = find.descendant(
        of: find.byType(LyricsSearchPage),
        matching: find.byType(TextField),
      );
      await tester.enterText(queryField, '无歌词');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpUntil(
        tester,
        () =>
            server.previewLyricsCalls == 5 &&
            find
                .text('没有找到可下载的歌词来源，换个关键词试试。')
                .evaluate()
                .isNotEmpty,
        description: 'all unavailable sources hidden',
      );
      expect(find.text('全部不可下载候选'), findsNothing);
      expect(find.text('使用此歌词'), findsNothing);
      expect(server.lyricsDownloadCalls, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );
}
