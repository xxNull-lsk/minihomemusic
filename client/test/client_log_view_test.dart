import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/screens/client_log_view.dart';
import 'package:minihomemusic_client/services/client_log.dart';
import 'package:minihomemusic_client/state/app_controller.dart';
import 'package:minihomemusic_client/theme.dart';

import 'support/fakes.dart';
import 'support/page_transition.dart';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  String description = 'condition',
  int maxFrames = 300,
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

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  testWidgets(
    'settings client log card opens viewer, filters, exports TXT/JSON and clears',
    (WidgetTester tester) async {
      final harness = (await tester.runAsync(() => TestHarness.create()))!;
      addTearDown(harness.disposeSync);
      _setWindowSize(tester, const Size(1280, 900));
      final log = harness.log;

      String? savedName;
      String? savedContent;
      String? savedMime;
      log.setSaveHandler(({
        required String suggestedName,
        required String content,
        required String mimeType,
      }) async {
        savedName = suggestedName;
        savedContent = content;
        savedMime = mimeType;
        return '/tmp/$suggestedName';
      });

      log.info(
        ClientLogCategory.playback,
        '播放测试歌曲',
        fields: <String, Object?>{'title': '晚风'},
      );
      log.warn(ClientLogCategory.network, '网络抖动测试');
      log.error(
        ClientLogCategory.cache,
        '缓存失败测试',
        fields: <String, Object?>{'password': 'secret-value', 'reason': '磁盘已满'},
      );

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pump();

      await _tapVisible(tester, find.byTooltip('本地设置'));
      await _pumpUntil(
        tester,
        () => find.text('客户端日志').evaluate().isNotEmpty,
        description: 'settings client log card',
      );
      await tester.ensureVisible(find.text('客户端日志'));
      await tester.pump();
      expect(find.text('客户端日志'), findsOneWidget);
      expect(find.text('查看全部日志'), findsOneWidget);

      // Export from the settings card.
      await _tapVisible(tester, find.text('导出日志'));
      await _pumpUntil(
        tester,
        () => savedContent != null,
        description: 'settings export saved file',
      );
      expect(savedName, endsWith('.txt'));
      expect(savedMime, 'text/plain');
      expect(savedContent, contains('播放测试歌曲'));
      expect(savedContent, contains('网络抖动测试'));
      expect(savedContent, isNot(contains('secret-value')));
      expect(
        find.textContaining('已导出客户端日志：/tmp/minihomemusic-client-logs'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));

      // Open the full log viewer from the card.
      await _tapVisible(tester, find.text('查看全部日志'));
      await pumpPageTransition(tester, find.byType(ClientLogView));
      expect(find.byType(ClientLogView), findsOneWidget);

      // Keyword filter: the matching entry is shown and others are hidden.
      await tester.enterText(find.byType(TextField), '播放测试');
      await tester.pump();
      expect(find.text('播放测试歌曲'), findsOneWidget);
      expect(find.text('网络抖动测试'), findsNothing);
      expect(find.text('缓存失败测试'), findsNothing);

      // Reset filters and filter by level chip.
      await _tapVisible(tester, find.text('重置'));
      await tester.pump();
      await _tapVisible(tester, find.widgetWithText(ChoiceChip, '错误'));
      await tester.pump();
      expect(find.text('缓存失败测试'), findsOneWidget);
      expect(find.text('网络抖动测试'), findsNothing);
      expect(find.text('播放测试歌曲'), findsNothing);

      // Expand fields: the sensitive value is redacted in the UI.
      await _tapVisible(tester, find.text('查看字段 JSON'));
      await tester.pump();
      expect(find.textContaining('secret-value'), findsNothing);
      expect(find.textContaining('[REDACTED]'), findsOneWidget);
      expect(find.textContaining('磁盘已满'), findsOneWidget);

      // Export the filtered (error only) results as TXT.
      savedContent = null;
      savedName = null;
      await _tapVisible(tester, find.text('导出 TXT'));
      await _pumpUntil(
        tester,
        () => savedContent != null,
        description: 'viewer TXT export saved',
      );
      expect(savedName, endsWith('.txt'));
      expect(savedContent, contains('缓存失败测试'));
      expect(savedContent, contains('级别=错误'));
      expect(savedContent, isNot(contains('网络抖动测试')));
      expect(savedContent, isNot(contains('secret-value')));
      await tester.pump(const Duration(seconds: 5));

      // Reset and export all logs as JSON.
      await _tapVisible(tester, find.text('重置'));
      await tester.pump();
      savedContent = null;
      savedName = null;
      await _tapVisible(tester, find.text('导出 JSON'));
      await _pumpUntil(
        tester,
        () => savedContent != null,
        description: 'viewer JSON export saved',
      );
      expect(savedName, endsWith('.json'));
      expect(savedMime, 'application/json');
      final decoded = jsonDecode(savedContent!) as Map<String, dynamic>;
      expect(decoded['count'], greaterThanOrEqualTo(3));
      expect(
        (decoded['entries'] as List).any(
          (entry) => (entry as Map)['message'] == '网络抖动测试',
        ),
        isTrue,
      );
      await tester.pump(const Duration(seconds: 5));

      // Clear logs after confirmation.
      await _tapVisible(tester, find.text('清空日志'));
      await _pumpUntil(
        tester,
        () => find.byType(AlertDialog).evaluate().isNotEmpty,
        description: 'clear dialog shown',
      );
      final confirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, '清空日志'),
      );
      await tester.tap(confirm);
      await tester.pump();
      await _pumpUntil(
        tester,
        () =>
            log.count == 0 &&
            find.text('暂无客户端日志').evaluate().isNotEmpty,
        description: 'logs cleared and empty state shown',
      );
      expect(log.count, 0);
      expect(find.text('暂无客户端日志'), findsOneWidget);

      // Returning to settings shows the cleared card state.
      await tester.pageBack();
      await pumpPageTransition(
        tester,
        find.byType(ClientLogView),
        popping: true,
      );
      expect(find.byType(ClientLogView), findsNothing);
      expect(find.text('客户端日志'), findsOneWidget);
      expect(find.textContaining('暂无客户端日志'), findsOneWidget);
    },
  );

  testWidgets('client logs are reachable from the connect screen before login', (
    WidgetTester tester,
  ) async {
    final harness = (await tester.runAsync(() => TestHarness.create()))!;
    addTearDown(harness.disposeSync);
    _setWindowSize(tester, const Size(1280, 800));
    await tester.runAsync(() => harness.controller.disconnectServer());
    expect(harness.controller.stage, AppStage.needServer);

    await tester.pumpWidget(
      MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
    );
    await tester.pump();
    expect(find.text('查看客户端日志'), findsOneWidget);

    await _tapVisible(tester, find.text('查看客户端日志'));
    await pumpPageTransition(tester, find.byType(ClientLogView));
    expect(find.byType(ClientLogView), findsOneWidget);

    final search = find.descendant(
      of: find.byType(ClientLogView),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, '已断开服务器连接');
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(SliverList),
        matching: find.text('已断开服务器连接'),
      ),
      findsOneWidget,
    );
    expect(
      harness.log.entries.any((entry) => entry.message == '已断开服务器连接'),
      isTrue,
    );
  });

  testWidgets('client log viewer fits a narrow mobile layout', (WidgetTester tester) async {
    _setWindowSize(tester, const Size(420, 860));
    final log = ClientLogService();
    log.info(
      ClientLogCategory.playback,
      '播放中的横向较长的客户端日志消息用于检查窄屏换行布局是否正常',
      fields: <String, Object?>{'title': '一首歌名很长的歌曲', 'index': 12},
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(AppThemes.of(AppThemes.defaultTheme.id)),
        home: ClientLogView(log: log),
      ),
    );
    await tester.pump();
    expect(find.text('客户端日志'), findsOneWidget);
    expect(find.textContaining('播放中的横向较长'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('导出 TXT'));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text('查看字段 JSON'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.text('查看字段 JSON'));
    await tester.pump();
    expect(find.textContaining('一首歌名很长的歌曲'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
