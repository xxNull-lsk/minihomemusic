import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/utils/format.dart';
import 'package:minihomemusic_client/widgets/track_row.dart';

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

Track _longResult({
  required String id,
  required String title,
  required String artist,
  required String album,
  String source = 'netease',
  String provider = '网易云',
  String? pluginId,
  double duration = 353,
}) {
  return Track(
    id: id,
    type: 'online',
    source: source,
    remoteId: id.split(':').last,
    pluginId: pluginId,
    provider: provider,
    title: title,
    artist: artist,
    album: album,
    duration: duration,
    streamUrl: '/api/stream/online?source=netease&id=${id.split(':').last}',
  );
}

Future<TestHarness> _pumpAtSize(
  WidgetTester tester,
  Size size,
  FakeServer server,
) async {
  final harness = (await tester.runAsync(
    () => TestHarness.create(server: server),
  ))!;
  addTearDown(harness.disposeSync);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
  );
  await tester.pump();
  return harness;
}

void main() {
  testWidgets(
    'mobile search page keeps input and result details fully visible without clipped table columns',
    (WidgetTester tester) async {
      final longTitleA =
          '这是一首名字非常非常长的在线歌曲用于检查搜索结果能否完整显示';
      final longArtistA = '一位名字同样非常长的在线歌手用于检查换行显示';
      final longAlbumA = '一张专辑名称也非常非常长用来验证专辑信息不要被截断';
      final longTitleB = '插件来源歌曲的长标题同样应当完整显示给用户';
      final longArtistB = '插件歌手完整名称不应省略';
      final longAlbumB = '插件专辑完整名称不应省略';
      final trackA = _longResult(
        id: 'online:netease:2001',
        title: longTitleA,
        artist: longArtistA,
        album: longAlbumA,
        duration: 353,
      );
      final trackB = _longResult(
        id: 'online:plugin:long:2002',
        title: longTitleB,
        artist: longArtistB,
        album: longAlbumB,
        source: 'plugin:long',
        provider: '一个来源名称很长的插件',
        pluginId: 'long',
        duration: 185,
      );
      final server = FakeServer(searchResults: <Track>[trackA, trackB]);
      await _pumpAtSize(tester, const Size(420, 900), server);

      await tester.tap(find.text('搜歌').first);
      await tester.pump();

      final searchField = find.byType(TextField).first;
      expect(
        tester.getSize(searchField).width,
        greaterThan(300),
        reason: '移动端搜索输入框应占满整行，避免内容显示不全',
      );
      const query = '这是一段较长的歌曲搜索关键词用来确认输入框宽度';
      await tester.enterText(searchField, query);
      await tester.pump();
      expect(find.text(query), findsOneWidget);

      await tester.tap(find.text('搜索'));
      await _pumpUntil(
        tester,
        () => find.text(longTitleA).evaluate().isNotEmpty,
        description: 'mobile search results loaded',
      );

      expect(find.byType(TrackListHeader), findsNothing);
      expect(find.text('#'), findsNothing);
      expect(find.textContaining('搜索结果 · 2 首'), findsOneWidget);

      final titleText = tester.widget<Text>(find.text(longTitleA));
      expect(titleText.maxLines, isNull);
      expect(titleText.overflow, isNull);
      expect(find.text(longArtistA), findsOneWidget);
      expect(find.text('专辑：$longAlbumA'), findsOneWidget);
      expect(find.text('时长 ${formatDurationLabel(353)}'), findsOneWidget);
      expect(find.text('网易云'), findsOneWidget);
      expect(find.text('一个来源名称很长的插件'), findsOneWidget);
      expect(find.text(longTitleB), findsOneWidget);
      expect(find.byTooltip('查看歌曲详情'), findsNWidgets(2));
      expect(find.byTooltip('下载到服务端曲库'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop search header columns align with result rows',
    (WidgetTester tester) async {
      final server = FakeServer();
      await _pumpAtSize(tester, const Size(1280, 900), server);

      await tester.tap(find.text('在线搜歌').first);
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '夜色');
      await tester.tap(find.text('搜索'));
      await _pumpUntil(
        tester,
        () => find.byType(TrackRow).evaluate().isNotEmpty,
        description: 'desktop search result row loaded',
      );

      expect(find.byType(TrackListHeader), findsOneWidget);
      final headerTitle = find.descendant(
        of: find.byType(TrackListHeader),
        matching: find.text('歌曲'),
      );
      final rowTitle = find.descendant(
        of: find.byType(TrackRow),
        matching: find.text('夜色'),
      );
      expect(
        tester.getTopLeft(rowTitle).dx,
        closeTo(tester.getTopLeft(headerTitle).dx, 1),
      );

      final headerDuration = find.descendant(
        of: find.byType(TrackListHeader),
        matching: find.text('时长'),
      );
      final rowDuration = find.descendant(
        of: find.byType(TrackRow),
        matching: find.text(formatDurationLabel(180)),
      );
      expect(
        tester.getTopRight(rowDuration).dx,
        closeTo(tester.getTopRight(headerDuration).dx, 1),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
