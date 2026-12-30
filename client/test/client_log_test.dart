import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/app_info.dart';
import 'package:minihomemusic_client/services/client_log.dart';
import 'package:minihomemusic_client/state/app_controller.dart';
import 'package:path/path.dart' as p;

import 'support/fakes.dart';

ClientLogService _newLogger(
  Directory directory, {
  int maxEntries = 2000,
  int maxFileBytes = 2 * 1024 * 1024,
  int maxRotatedFiles = 2,
  ClientLogSaveHandler? saveHandler,
}) {
  var tick = 0;
  return ClientLogService(
    directory: directory,
    clock: () => DateTime(2026, 12, 30, 10, 0, 0, tick++),
    maxEntries: maxEntries,
    maxFileBytes: maxFileBytes,
    maxRotatedFiles: maxRotatedFiles,
    saveHandler: saveHandler,
  );
}

void main() {
  group('ClientLogService persistence', () {
    test('writes JSONL entries and reloads them across sessions', () async {
      final dir = await Directory.systemTemp.createTemp('mhm_log_test_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final log = _newLogger(dir);
      await log.initialize();
      expect(log.initialized, isTrue);
      expect(log.directoryPath, dir.path);

      log.info(
        ClientLogCategory.app,
        '客户端启动',
        fields: <String, Object?>{'version': '1.0.37', 'count': 3, 'ok': true},
      );
      log.error(
        ClientLogCategory.cache,
        '缓存写入失败',
        fields: <String, Object?>{'reason': 'disk full'},
      );
      await log.flush();

      final file = File(p.join(dir.path, ClientLogService.logFileName));
      expect(await file.exists(), isTrue);
      final lines = await file.readAsLines();
      expect(lines, hasLength(2));
      final firstLine = jsonDecode(lines.first) as Map<String, dynamic>;
      expect(firstLine['level'], 'info');
      expect(firstLine['category'], 'app');
      expect(firstLine['message'], '客户端启动');
      expect((firstLine['fields'] as Map)['version'], '1.0.37');

      final reloaded = _newLogger(dir);
      await reloaded.initialize();
      expect(reloaded.count, 2);
      expect(reloaded.entries[0].message, '客户端启动');
      expect(reloaded.entries[0].level, ClientLogLevel.info);
      expect(reloaded.entries[0].category, ClientLogCategory.app);
      expect(reloaded.entries[0].fields?['count'], 3);
      expect(reloaded.entries[1].message, '缓存写入失败');
      expect(reloaded.entries[1].level, ClientLogLevel.error);
      expect(reloaded.entries[1].category, ClientLogCategory.cache);
      expect(reloaded.entries[1].fields?['reason'], 'disk full');
    });

    test('logs written before initialization are persisted afterwards', () async {
      final dir = await Directory.systemTemp.createTemp('mhm_log_early_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final log = _newLogger(dir);
      log.info(ClientLogCategory.lifecycle, '初始化前的早期日志');
      final existing = File(p.join(dir.path, ClientLogService.logFileName));
      await existing.create(recursive: true);
      await existing.writeAsString(
        '${jsonEncode(<String, Object?>{
          'ts': DateTime(2026, 12, 29, 9).toIso8601String(),
          'level': 'info',
          'category': 'lifecycle',
          'message': '上次会话日志',
        })}\n',
      );

      await log.initialize();
      await log.flush();
      expect(log.count, 2);
      expect(log.entries[0].message, '上次会话日志');
      expect(log.entries[1].message, '初始化前的早期日志');
      final lines = await existing.readAsLines();
      expect(lines, hasLength(2));
    });

    test('ignores malformed historical lines and keeps valid entries', () async {
      final dir = await Directory.systemTemp.createTemp('mhm_log_bad_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final file = File(p.join(dir.path, ClientLogService.logFileName));
      await file.create(recursive: true);
      await file.writeAsString(
        'not json\n'
        '{"broken": true}\n'
        '${jsonEncode(<String, Object?>{
          'ts': DateTime(2026, 12, 30, 8).toIso8601String(),
          'level': 'warn',
          'category': 'network',
          'message': '有效日志',
        })}\n',
      );

      final log = _newLogger(dir);
      await log.initialize();
      expect(log.count, 1);
      expect(log.entries.single.message, '有效日志');
      expect(log.entries.single.level, ClientLogLevel.warn);
      expect(log.entries.single.category, ClientLogCategory.network);
    });

    test('rotates log files and keeps only the configured backups', () async {
      final dir = await Directory.systemTemp.createTemp('mhm_log_rotate_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final log = _newLogger(
        dir,
        maxFileBytes: 450,
        maxRotatedFiles: 2,
        maxEntries: 1000,
      );
      await log.initialize();
      for (var i = 0; i < 16; i++) {
        log.info(
          ClientLogCategory.app,
          '第 $i 条日志，用于验证日志轮转',
          fields: <String, Object?>{'index': i},
        );
      }
      await log.flush();

      final main = File(p.join(dir.path, ClientLogService.logFileName));
      final backup1 = File(p.join(dir.path, '${ClientLogService.logFileName}.1'));
      final backup2 = File(p.join(dir.path, '${ClientLogService.logFileName}.2'));
      final backup3 = File(p.join(dir.path, '${ClientLogService.logFileName}.3'));
      expect(await main.exists(), isTrue);
      expect(await backup1.exists(), isTrue);
      expect(await backup2.exists(), isTrue);
      expect(await backup3.exists(), isFalse);
      expect(await main.length(), lessThanOrEqualTo(450));
      expect(await backup1.length(), lessThanOrEqualTo(450));
      expect(await backup2.length(), lessThanOrEqualTo(450));

      final reloaded = _newLogger(
        dir,
        maxEntries: 1000,
        maxFileBytes: 450,
        maxRotatedFiles: 2,
      );
      await reloaded.initialize();
      expect(reloaded.count, greaterThanOrEqualTo(6));
      expect(reloaded.count, lessThanOrEqualTo(16));
      expect(reloaded.entries.last.message, contains('第 15 条'));
    });

    test('clear removes entries and log files, then logging starts fresh', () async {
      final dir = await Directory.systemTemp.createTemp('mhm_log_clear_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final log = _newLogger(dir, maxFileBytes: 300, maxRotatedFiles: 2);
      await log.initialize();
      for (var i = 0; i < 8; i++) {
        log.info(ClientLogCategory.app, '待清理日志 $i');
      }
      await log.flush();
      final main = File(p.join(dir.path, ClientLogService.logFileName));
      expect(await main.exists(), isTrue);

      await log.clear();
      expect(log.count, 0);
      expect(await main.exists(), isFalse);
      expect(
        await File(p.join(dir.path, '${ClientLogService.logFileName}.1')).exists(),
        isFalse,
      );

      log.info(ClientLogCategory.app, '清理后的新日志');
      await log.flush();
      expect(await main.exists(), isTrue);
      final lines = await main.readAsLines();
      expect(lines, hasLength(1));
      expect(lines.single, contains('清理后的新日志'));
    });

    test('bounded memory keeps only the newest entries', () {
      final log = ClientLogService(maxEntries: 3);
      log.debug(ClientLogCategory.network, 'GET /api/health');
      log.info(
        ClientLogCategory.playback,
        '开始播放',
        fields: <String, Object?>{'title': '晚风'},
      );
      log.warn(ClientLogCategory.playback, '缓存较慢');
      log.error(ClientLogCategory.cache, '缓存失败');

      expect(log.count, 3);
      expect(log.entries.first.message, '开始播放');
      expect(log.entries.last.message, '缓存失败');
      expect(log.errorCount, 1);
      expect(log.warningCount, 1);
    });
  });

  group('redaction', () {
    test('redacts secrets in messages and fields without over-redacting flags', () {
      final log = ClientLogService();
      log.info(
        ClientLogCategory.auth,
        '登录请求 mhm_session=secret-cookie password: hunter2 token=abc',
        fields: <String, Object?>{
          'password': 'p@ss-value',
          'csrf': 'csrf-secret',
          'authorization': 'Bearer very-secret',
          'play_token': 'pt-999',
          'api_key': 'key-123',
          'nested': <String, Object?>{
            'apiKey': 'k-123',
            'session': 'sess-value',
            'safe': 'visible',
          },
          'has_session': true,
        },
      );

      final entry = log.lastEntry!;
      expect(entry.message, isNot(contains('secret-cookie')));
      expect(entry.message, isNot(contains('hunter2')));
      expect(entry.message, isNot(contains('token=abc')));
      expect(entry.message, contains('[REDACTED]'));

      final fields = entry.fields!;
      expect(fields['password'], '[REDACTED]');
      expect(fields['csrf'], '[REDACTED]');
      expect(fields['authorization'], '[REDACTED]');
      expect(fields['play_token'], '[REDACTED]');
      expect(fields['api_key'], '[REDACTED]');
      expect(fields['has_session'], isTrue);
      final nested = fields['nested'] as Map<String, Object?>;
      expect(nested['apiKey'], '[REDACTED]');
      expect(nested['session'], '[REDACTED]');
      expect(nested['safe'], 'visible');

      for (final format in ClientLogExportFormat.values) {
        final export = log.buildExportContent(format: format);
        expect(export, isNot(contains('secret-cookie')));
        expect(export, isNot(contains('hunter2')));
        expect(export, isNot(contains('p@ss-value')));
        expect(export, isNot(contains('very-secret')));
        expect(export, isNot(contains('pt-999')));
        expect(export, isNot(contains('sess-value')));
        expect(export, contains('[REDACTED]'));
      }
    });
  });

  group('filtering and export', () {
    test('filters by level, category and keyword including fields', () {
      final log = ClientLogService();
      log.debug(ClientLogCategory.network, 'GET /api/health');
      log.info(
        ClientLogCategory.playback,
        '开始播放《晚风》',
        fields: <String, Object?>{'title': '晚风', 'artist': '测试歌手'},
      );
      log.warn(ClientLogCategory.cache, '音频下载中断');
      log.error(ClientLogCategory.cache, '缓存失败', fields: <String, Object?>{'reason': '磁盘已满'});

      expect(
        log.filtered(const ClientLogFilter(level: ClientLogLevel.error)).single.message,
        '缓存失败',
      );
      expect(
        log.filtered(const ClientLogFilter(category: ClientLogCategory.cache)),
        hasLength(2),
      );
      expect(
        log.filtered(const ClientLogFilter(category: ClientLogCategory.cache, level: ClientLogLevel.warn))
            .single
            .message,
        '音频下载中断',
      );
      expect(
        log.filtered(const ClientLogFilter(keyword: '晚风')).single.message,
        '开始播放《晚风》',
      );
      expect(
        log.filtered(const ClientLogFilter(keyword: '磁盘已满')).single.message,
        '缓存失败',
      );
      expect(
        log.filtered(const ClientLogFilter(keyword: '不存在的内容')),
        isEmpty,
      );
    });

    test('builds text and JSON export content with metadata and filter summary', () {
      final log = ClientLogService();
      log.info(
        ClientLogCategory.app,
        '第一条日志',
        fields: <String, Object?>{'k': 'v'},
      );
      log.error(ClientLogCategory.cache, '第二条日志');

      final text = log.buildExportContent(format: ClientLogExportFormat.text);
      expect(text, contains('MiniHomeMusic 客户端日志'));
      expect(text, contains('客户端版本: $kClientVersion'));
      expect(text, contains('筛选条件: 级别=全部, 分类=全部'));
      expect(text, contains('日志条数: 2'));
      expect(text, contains('第一条日志'));
      expect(text, contains('[ERROR] [cache] 第二条日志'));

      final jsonText = log.buildExportContent(
        format: ClientLogExportFormat.json,
      );
      final decoded = jsonDecode(jsonText) as Map<String, dynamic>;
      expect(decoded['client_version'], kClientVersion);
      expect(decoded['count'], 2);
      expect((decoded['entries'] as List), hasLength(2));
      expect((decoded['entries'] as List).first['message'], '第一条日志');

      final filtered = log.buildExportContent(
        format: ClientLogExportFormat.text,
        filter: const ClientLogFilter(
          level: ClientLogLevel.error,
          category: ClientLogCategory.cache,
          keyword: '第二条',
        ),
      );
      expect(filtered, contains('级别=错误, 分类=音频缓存, 关键词=第二条'));
      expect(filtered, contains('日志条数: 1'));
      expect(filtered, contains('第二条日志'));
      expect(filtered, isNot(contains('第一条日志')));
    });

    test('exportToFile uses the save handler, reports cancellation and failure', () async {
      String? capturedName;
      String? capturedContent;
      String? capturedMime;
      final log = ClientLogService(
        saveHandler: ({
          required String suggestedName,
          required String content,
          required String mimeType,
        }) async {
          capturedName = suggestedName;
          capturedContent = content;
          capturedMime = mimeType;
          return '/tmp/$suggestedName';
        },
      );
      log.info(ClientLogCategory.app, '需要导出的日志');
      log.error(ClientLogCategory.cache, '导出的错误日志');

      final result = await log.exportToFile(
        format: ClientLogExportFormat.json,
        filter: const ClientLogFilter(category: ClientLogCategory.cache),
      );
      expect(result.succeeded, isTrue);
      expect(result.error, isNull);
      expect(result.savedPath, '/tmp/${result.suggestedName}');
      expect(result.suggestedName, startsWith('minihomemusic-client-logs-'));
      expect(result.suggestedName, endsWith('.json'));
      expect(capturedName, result.suggestedName);
      expect(capturedMime, 'application/json');
      expect(capturedContent, result.content);
      final decoded = jsonDecode(capturedContent!) as Map<String, dynamic>;
      expect(decoded['count'], 1);
      expect(
        (decoded['entries'] as List).single['message'],
        '导出的错误日志',
      );

      final second = await log.exportToFile(
        format: ClientLogExportFormat.text,
      );
      expect(second.suggestedName, isNot(result.suggestedName));
      expect(second.suggestedName, endsWith('.txt'));
      expect(capturedMime, 'text/plain');

      final cancelledLog = ClientLogService(
        saveHandler: ({
          required String suggestedName,
          required String content,
          required String mimeType,
        }) async => null,
      );
      cancelledLog.info(ClientLogCategory.app, '取消导出测试');
      final cancelled = await cancelledLog.exportToFile();
      expect(cancelled.cancelled, isTrue);
      expect(cancelled.succeeded, isFalse);
      expect(cancelled.error, isNull);
      expect(cancelled.content, contains('取消导出测试'));

      final failingLog = ClientLogService(
        saveHandler: ({
          required String suggestedName,
          required String content,
          required String mimeType,
        }) async => throw StateError('boom'),
      );
      failingLog.info(ClientLogCategory.app, '失败导出测试');
      final failed = await failingLog.exportToFile();
      expect(failed.cancelled, isFalse);
      expect(failed.succeeded, isFalse);
      expect(failed.error, contains('boom'));
      expect(failed.content, contains('失败导出测试'));
      expect(
        failingLog.entries.any(
          (entry) => entry.message.contains('导出客户端日志失败'),
        ),
        isTrue,
      );
    });
  });

  group('AppController integration', () {
    test(
      'records lifecycle, network, SSE, playback and cache logs without leaking secrets',
      () async {
        final harness = await TestHarness.create();
        addTearDown(harness.dispose);
        final controller = harness.controller;
        final log = harness.log;

        expect(controller.stage, AppStage.ready);
        expect(
          log.entries.any((entry) => entry.message == '客户端启动'),
          isTrue,
        );
        expect(
          log.entries.any((entry) => entry.message == '进入主界面'),
          isTrue,
        );
        expect(
          log.entries.any((entry) => entry.message.contains('/api/bootstrap')),
          isTrue,
        );
        expect(
          log.entries.any((entry) => entry.message == '实时同步已连接'),
          isTrue,
        );

        final track = controller.tracks.first;
        await controller.playTrack(controller.tracks, 0);
        await waitFor(
          () =>
              controller.player.track?.id == track.id &&
              controller.player.playing &&
              !controller.isPreparingCurrent &&
              controller.isTrackCached(track) &&
              harness.engine.resumeCalls >= 1,
          description: 'track cached and playing',
        );

        final messages = log.entries.map((entry) => entry.message).toList();
        expect(messages, contains('请求播放歌曲'));
        expect(messages, contains('开始准备本机播放'));
        expect(messages, contains('开始下载音频'));
        expect(messages, contains('音频下载完成'));
        expect(messages, contains('音频资源已就绪'));

        for (final format in ClientLogExportFormat.values) {
          final export = log.buildExportContent(format: format);
          expect(export, isNot(contains(FakeServer.cookieValue)));
          expect(export, isNot(contains(FakeServer.csrfValue)));
        }
      },
    );
  });
}
