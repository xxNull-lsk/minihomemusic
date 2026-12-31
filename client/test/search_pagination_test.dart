import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/state/app_controller.dart';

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

List<Track> _pagedTracks(int count) {
  return List<Track>.generate(
    count,
    (index) => makeOnlineTrack(
      'online:netease:${index + 1}',
      '分页歌曲 ${index + 1}',
    ),
  );
}

void main() {
  test('search pagination requests each page and updates controller state',
      () async {
    final server = FakeServer(searchResults: _pagedTracks(30));
    final harness = await TestHarness.create(server: server);
    addTearDown(harness.disposeSync);
    final controller = harness.controller;

    await controller.search('分页');
    expect(controller.searchPage, 1);
    expect(controller.searchResults.length, 24);
    expect(controller.searchResults.first.title, '分页歌曲 1');
    expect(controller.searchTotal, 30);
    expect(controller.searchHasMore, isTrue);

    var requests = server.requestsTo('GET', '/api/search');
    expect(requests.length, 1);
    expect(requests.single.uri.queryParameters['page'], '1');
    expect(requests.single.uri.queryParameters['limit'], '24');
    expect(requests.single.uri.queryParameters['source'], 'all');
    expect(requests.single.uri.queryParameters['q'], '分页');

    await controller.goToSearchPage(2);
    expect(controller.searchPage, 2);
    expect(controller.searchResults.length, 6);
    expect(controller.searchResults.first.title, '分页歌曲 25');
    expect(controller.searchTotal, 30);
    expect(controller.searchHasMore, isFalse);

    requests = server.requestsTo('GET', '/api/search');
    expect(requests.length, 2);
    expect(requests.last.uri.queryParameters['page'], '2');
    expect(requests.last.uri.queryParameters['limit'], '24');
    expect(requests.last.uri.queryParameters['source'], 'all');

    await controller.goToSearchPage(1);
    expect(controller.searchPage, 1);
    expect(controller.searchResults.length, 24);
    expect(controller.searchHasMore, isTrue);

    requests = server.requestsTo('GET', '/api/search');
    expect(requests.length, 3);
    expect(requests.last.uri.queryParameters['page'], '1');

    await controller.search('分页', source: 'netease');
    expect(controller.searchPage, 1);
    requests = server.requestsTo('GET', '/api/search');
    expect(requests.last.uri.queryParameters['page'], '1');
    expect(requests.last.uri.queryParameters['source'], 'netease');

    controller.clearSearch();
    expect(controller.searchPage, 1);
    expect(controller.searchTotal, 0);
    expect(controller.searchHasMore, isFalse);
  });

  test('failed page load keeps current results and emits a toast', () async {
    final server = FakeServer(searchResults: _pagedTracks(30));
    final harness = await TestHarness.create(server: server);
    addTearDown(harness.disposeSync);
    final controller = harness.controller;
    await controller.search('分页');

    final toasts = <ToastEvent>[];
    final sub = controller.toasts.listen(toasts.add);
    addTearDown(sub.cancel);

    server.offline = true;
    await controller.goToSearchPage(2);
    await Future<void>.delayed(Duration.zero);
    expect(controller.searchPage, 1);
    expect(controller.searchResults.length, 24);
    expect(controller.searchTotal, 30);
    expect(controller.searchHasMore, isTrue);
    expect(controller.searchPageLoading, isFalse);
    expect(toasts, isNotEmpty);
    expect(toasts.last.error, isTrue);
  });

  testWidgets('search view paginates with next/previous controls',
      (WidgetTester tester) async {
    final server = FakeServer(searchResults: _pagedTracks(30));
    final harness = (await tester.runAsync(
      () => TestHarness.create(server: server),
    ))!;
    addTearDown(harness.disposeSync);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
    );
    await tester.pump();

    await tester.tap(find.text('在线搜歌').first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '分页');
    await tester.tap(find.text('搜索'));
    await _pumpUntil(
      tester,
      () =>
          !harness.controller.searching &&
          harness.controller.searchResults.isNotEmpty,
      description: 'search page 1 loaded',
    );

    expect(find.textContaining('第 1 页 · 本页 24 首 · 共 30 首'), findsOneWidget);
    expect(find.text('分页歌曲 1'), findsOneWidget);

    OutlinedButton button(String label) {
      return tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(OutlinedButton),
        ),
      );
    }

    expect(button('上一页').onPressed, isNull);
    expect(button('下一页').onPressed, isNotNull);

    await tester.tap(find.text('下一页'));
    await _pumpUntil(
      tester,
      () =>
          harness.controller.searchPage == 2 &&
          !harness.controller.searchPageLoading &&
          harness.controller.searchResults.length == 6,
      description: 'search page 2 loaded',
    );
    expect(find.textContaining('第 2 页 · 本页 6 首 · 共 30 首'), findsOneWidget);
    expect(find.text('分页歌曲 25'), findsOneWidget);
    expect(button('上一页').onPressed, isNotNull);
    expect(button('下一页').onPressed, isNull);

    final requests = server.requestsTo('GET', '/api/search');
    expect(requests.length, 2);
    expect(requests.last.uri.queryParameters['page'], '2');
    expect(requests.last.uri.queryParameters['limit'], '24');
    expect(requests.last.uri.queryParameters['source'], 'all');
    expect(requests.last.uri.queryParameters['q'], '分页');

    await tester.tap(find.text('上一页'));
    await _pumpUntil(
      tester,
      () =>
          harness.controller.searchPage == 1 &&
          !harness.controller.searchPageLoading &&
          harness.controller.searchResults.length == 24,
      description: 'search page 1 restored',
    );
    expect(find.textContaining('第 1 页 · 本页 24 首 · 共 30 首'), findsOneWidget);
    expect(find.text('分页歌曲 1'), findsOneWidget);
    expect(button('上一页').onPressed, isNull);
    expect(button('下一页').onPressed, isNotNull);

    expect(
      server.requestsTo('GET', '/api/search').last.uri.queryParameters['page'],
      '1',
    );
    expect(tester.takeException(), isNull);
  });
}
