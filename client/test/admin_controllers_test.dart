import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/models/admin_models.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/state/admin_binding_controller.dart';
import 'package:minihomemusic_client/state/admin_common.dart';
import 'package:minihomemusic_client/state/admin_logs_controller.dart';
import 'package:minihomemusic_client/state/admin_maintenance_controller.dart';
import 'package:minihomemusic_client/state/admin_plugins_controller.dart';
import 'package:minihomemusic_client/state/admin_voice_controller.dart';
import 'package:minihomemusic_client/state/app_controller.dart';

import 'support/fakes.dart';

VoicePluginInfo _sampleVoiceUserPlugin() => const VoicePluginInfo(
  id: 'vp-1',
  name: '示例语音插件',
  version: '1.0.0',
  author: '测试',
  description: '用于测试的语音插件',
  fileName: 'demo.js',
  enabled: true,
  commands: <VoicePluginCommandInfo>[
    VoicePluginCommandInfo(
      id: 'greet',
      description: '打个招呼',
      match: '打个招呼',
      examples: <String>['打个招呼'],
    ),
  ],
  variables: <PluginVariable>[
    PluginVariable(key: 'token', name: 'Token', hint: '访问令牌', type: 'password'),
  ],
  configActions: <String>['list_devices'],
  script: 'module.exports = { name: "示例语音插件" };',
  updateCheckUrl: 'https://example.com/voice-update.json',
  installedAt: '2026-12-28T09:00:00+08:00',
  updatedAt: '2026-12-28T09:00:00+08:00',
);

VoicePluginInfo _sampleVoiceBuiltin() => const VoicePluginInfo(
  id: 'builtin-home-assistant',
  name: 'Home Assistant',
  version: '1.0.0',
  description: '内置 Home Assistant 插件',
  fileName: 'home-assistant.js',
  enabled: false,
  builtin: true,
  builtinVersion: '1.0.0',
  latestVersion: '1.1.0',
  updateAvailable: true,
  script: 'module.exports = { name: "Home Assistant" };',
);

void main() {
  test(
    'binding controller: QR, password/cookie binding, settings, devices and TTS',
    () async {
      final server = FakeServer();
      server.bound = false;
      server.settings = server.settings.copyWith(
        account: '',
        passwordSet: false,
        cookieSet: false,
        deviceDid: '',
      );
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final binding = AdminBindingController(harness.controller);
      addTearDown(binding.dispose);
      final pushesBefore = server.settingsPutCalls;

      // Validation errors do not touch the network.
      await binding.bindWithPassword(account: '', password: '');
      expect(binding.bindingError, '请填写小米账号');
      await binding.bindWithPassword(account: '123456', password: '');
      expect(binding.bindingError, '请填写小米账号密码');
      expect(server.settingsPutCalls, pushesBefore);

      // Password binding saves credentials then refreshes devices.
      final refreshesBefore = server.deviceRefreshCalls;
      await binding.bindWithPassword(account: '123456', password: 'secret');
      expect(binding.bindingError, isNull);
      expect(server.bound, isTrue);
      expect(server.settings.account, '123456');
      expect(server.settings.passwordSet, isTrue);
      expect(server.deviceRefreshCalls, refreshesBefore + 1);
      expect(binding.isBusy('bindPassword'), isFalse);
      final put = server.requestsTo('PUT', '/api/settings').last.json;
      expect(put['account'], '123456');
      expect(put['password'], 'secret');

      // Cookie binding.
      server.bound = false;
      await binding.bindWithCookie(cookie: 'userId=1; passToken=abc');
      expect(binding.bindingError, isNull);
      expect(server.settings.cookieSet, isTrue);
      expect(server.bound, isTrue);
      expect(server.deviceRefreshCalls, refreshesBefore + 2);

      // Settings: hostname, voice, device selection.
      expect(await binding.saveHostname('ftp://bad'), isFalse);
      expect(binding.settingsError, contains('http://'));
      expect(await binding.saveHostname('http://192.168.1.50:8090'), isTrue);
      expect(harness.controller.settings.hostname, 'http://192.168.1.50:8090');
      expect(await binding.saveVoiceEnabled(false), isTrue);
      expect(harness.controller.settings.voiceEnabled, isFalse);
      expect(await binding.saveDeviceDid(''), isTrue);
      expect(harness.controller.settings.deviceDid, isEmpty);

      await binding.sendTts();
      expect(server.ttsCalls, 1);
      expect(server.lastTtsDid, 'did-1');
      expect(binding.devicesError, isNull);

      // Device refresh failure is surfaced inline.
      server.deviceRefreshError = '上游设备接口失败';
      await binding.refreshDevices();
      expect(binding.devicesError, contains('上游设备接口失败'));
      server.deviceRefreshError = null;
      await binding.refreshDevices();
      expect(binding.devicesError, isNull);
      expect(server.deviceRefreshCalls, refreshesBefore + 4);

      await binding.dismissBindingPrompt();
      expect(
        server.requestsTo('POST', '/api/onboarding/dismiss'),
        hasLength(1),
      );

      // QR login: start, poll after 900 ms, authenticate and refresh devices.
      server.qrPendingPolls = 0;
      final qrRefreshes = server.deviceRefreshCalls;
      await binding.startQr();
      expect(binding.qr, isNotNull);
      expect(binding.qr!.qrUrl, contains('https://example.com/qr-'));
      expect(binding.qrStarting, isFalse);
      await waitFor(
        () =>
            binding.qrAuthenticated &&
            !binding.qrBusy &&
            server.deviceRefreshCalls > qrRefreshes,
        timeout: const Duration(seconds: 4),
        description: 'QR authenticated and devices refreshed',
      );
      expect(binding.qrError, isNull);
      expect(binding.qrMessage, contains('小爱音箱'));
      expect(server.qrStartCalls, 1);
      expect(server.qrStatusCalls, 1);

      // Expired QR code ends polling with a friendly message.
      server.qrOutcome = 'expired';
      await binding.startQr();
      await waitFor(
        () => binding.qrStatus?.isExpired == true,
        timeout: const Duration(seconds: 4),
        description: 'QR expired',
      );
      expect(binding.qrMessage, contains('过期'));
      expect(binding.qrError, isNull);
    },
  );

  test(
    'plugins controller: store, install, upload, update, variables, reorder and remove',
    () async {
      final harness = await TestHarness.create();
      addTearDown(harness.dispose);
      final admin = AdminPluginsController(harness.controller);
      addTearDown(admin.dispose);
      await admin.init();
      expect(admin.loaded, isTrue);
      expect(admin.plugins, isEmpty);

      // Invalid URL is rejected locally.
      await expectLater(
        admin.installByUrl('ftp://example.com/a.js'),
        throwsA(isA<FormatException>()),
      );
      expect(harness.server.pluginInstallCalls, 0);

      // Save list URL + load store.
      await admin.saveListUrl('https://example.com/plugins.json');
      expect(
        harness.controller.settings.pluginListUrl,
        'https://example.com/plugins.json',
      );
      expect(admin.listUrl, 'https://example.com/plugins.json');
      expect(admin.storeLoaded, isTrue);
      expect(admin.storeItems, hasLength(1));

      // Install from URL; store item becomes installed and app search sources sync.
      final plugin = await admin.installByUrl(
        'https://example.com/demo-plugin.js',
      );
      expect(admin.plugins, hasLength(1));
      expect(admin.plugins.single.id, plugin.id);
      expect(admin.storeItems.single.installed, isTrue);
      expect(harness.controller.plugins, hasLength(1));
      expect(harness.server.pluginInstallCalls, 1);
      expect(plugin.variables.single.key, 'token');

      // Toggle and variables.
      await admin.togglePlugin(plugin.id, false);
      expect(admin.plugins.single.enabled, isFalse);
      expect(harness.controller.plugins.single.enabled, isFalse);
      await admin.saveVariables(plugin.id, <String, String>{'token': 'secret'});
      expect(admin.plugins.single.variableValues['token'], 'secret');
      expect(harness.server.lastPluginVariables, <String, String>{
        'token': 'secret',
      });

      // Update from source URL.
      final updated = await admin.updatePlugin(plugin.id);
      expect(updated.version, '1.1.0');

      // Upload local plugin.
      final uploaded = await admin.uploadPlugin(
        PickedFileData(
          name: 'local-plugin.js',
          bytes: utf8.encode('module.exports = { search: () => [] };'),
        ),
      );
      expect(admin.plugins, hasLength(2));
      expect(uploaded.uploadName, 'local-plugin.js');
      expect(harness.server.pluginUploadCalls, 1);

      // Reorder moves the uploaded plugin ahead of the URL plugin.
      await admin.movePlugin(1, -1);
      expect(admin.plugins.first.id, uploaded.id);
      expect(admin.plugins.last.id, plugin.id);
      expect(harness.server.lastPluginReorderIds, <String>[
        uploaded.id,
        plugin.id,
      ]);
      expect(harness.server.pluginReorderCalls, 1);

      // Store install marks the store item installed.
      await admin.installStoreItem(admin.storeItems.single);
      expect(harness.server.pluginInstallCalls, 2);

      // Remove.
      await admin.removePlugin(plugin.id);
      expect(admin.plugins.map((e) => e.id), isNot(contains(plugin.id)));
      expect(
        harness.controller.plugins.map((e) => e.id),
        isNot(contains(plugin.id)),
      );

      // Invalid list URL.
      await expectLater(
        admin.saveListUrl('not-a-url'),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'voice plugin controller: list, updates, CRUD, variables, devices, shared config and test',
    () async {
      final server = FakeServer();
      server.voicePlugins = <VoicePluginInfo>[
        _sampleVoiceUserPlugin(),
        _sampleVoiceBuiltin(),
      ];
      server.missingVoiceBuiltins = const <VoicePluginMissingBuiltin>[
        VoicePluginMissingBuiltin(
          id: 'builtin-mijia',
          name: '米家',
          version: '1.0.0',
          description: '内置米家插件',
          fileName: 'mijia.js',
        ),
      ];
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final admin = AdminVoiceController(harness.controller);
      addTearDown(admin.dispose);
      await admin.init();
      expect(admin.loaded, isTrue);
      expect(admin.plugins, hasLength(2));
      expect(admin.missingBuiltins, hasLength(1));
      // Automatic update check for user plugins with updateCheckUrl.
      await waitFor(
        () => admin.checks['vp-1']?.updateAvailable == true,
        description: 'auto voice update check',
      );
      expect(admin.checks['vp-1']!.latestVersion, '1.2.0');

      await admin.toggleVoicePlugin('vp-1', false);
      expect(admin.pluginById('vp-1')!.enabled, isFalse);
      await admin.toggleVoicePlugin('vp-1', true);

      final check = await admin.checkUpdate('vp-1');
      expect(check.updateAvailable, isTrue);
      final upgraded = await admin.upgrade('vp-1');
      expect(upgraded.version, '1.2.0');
      expect(admin.checks.containsKey('vp-1'), isFalse);
      expect(admin.pluginById('vp-1')!.updateAvailable, isFalse);

      // Restore a missing builtin.
      await admin.restoreBuiltin(id: 'builtin-mijia');
      expect(admin.missingBuiltins, isEmpty);
      expect(admin.plugins.any((p) => p.id == 'builtin-mijia'), isTrue);
      expect(admin.pluginById('builtin-mijia')!.enabled, isFalse);

      // Save variables and load devices.
      await admin.saveVariables('vp-1', <String, String>{
        'token': 'secret',
        'aliases': '{"light.living_room":"客厅灯"}',
      });
      expect(admin.pluginById('vp-1')!.variableValues['token'], 'secret');
      expect(harness.server.lastVoiceVariables!['aliases'], contains('客厅灯'));
      final devices = await admin.loadDevices('vp-1');
      expect(devices, hasLength(2));
      expect(admin.devicesFor('vp-1').first.name, '客厅灯');
      expect(admin.deviceErrorFor('vp-1'), isNull);

      // Create and edit plugin.
      final created = await admin.savePlugin(
        fileName: 'my-voice.js',
        script: 'module.exports = { name: "我的语音插件", commands: [] };',
      );
      expect(created.id, startsWith('vp-test-'));
      expect(admin.plugins.any((p) => p.id == created.id), isTrue);
      final edited = await admin.savePlugin(
        id: created.id,
        script: 'module.exports = { name: "编辑后的插件", commands: [] };',
        enabled: false,
      );
      expect(edited.id, created.id);
      expect(edited.enabled, isFalse);
      await expectLater(
        admin.savePlugin(script: '   '),
        throwsA(isA<FormatException>()),
      );

      // Upload.
      await admin.uploadPlugin(
        PickedFileData(
          name: 'uploaded.js',
          bytes: utf8.encode(
            'module.exports = { name: "上传插件", commands: [] };',
          ),
        ),
      );
      expect(harness.server.voiceUploadCalls, 1);
      expect(admin.plugins.any((p) => p.fileName == 'uploaded.js'), isTrue);

      // Shared config: load, invalid JSON, save, and collect shared devices.
      await admin.loadShared();
      expect(admin.sharedLoaded, isTrue);
      expect(admin.sharedConfig!.groups, isEmpty);
      await expectLater(
        admin.saveSharedJson('{not json'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        admin.saveSharedJson('{"groups": "bad"}'),
        throwsA(isA<FormatException>()),
      );
      final savedShared = await admin.saveSharedJson(
        jsonEncode(<String, dynamic>{
          'groups': <dynamic>[
            <String, dynamic>{
              'name': '客厅设备',
              'devices': <dynamic>[
                <String, dynamic>{
                  'plugin_id': 'vp-1',
                  'entity_id': 'light.living_room',
                  'name': '客厅灯',
                  'target': '客厅灯',
                },
              ],
            },
          ],
          'scenes': <dynamic>[
            <String, dynamic>{
              'name': '观影模式',
              'aliases': <String>['看电影'],
              'steps': <dynamic>[
                <String, dynamic>{'command': '关闭客厅灯'},
              ],
            },
          ],
        }),
      );
      expect(savedShared.groups, hasLength(1));
      expect(savedShared.scenes.single.name, '观影模式');
      expect(harness.server.voiceSharedSaveCalls, 1);
      await admin.loadSharedDevices();
      expect(admin.sharedDevices, hasLength(2));
      expect(
        admin.sharedDevices
            .where((d) => d.entityId == 'light.living_room')
            .single
            .target,
        '客厅灯',
      );

      // Voice test: matched, unmatched, scope, empty query.
      final matched = await admin.test('打个招呼');
      expect(matched?.matched, isTrue);
      expect(harness.server.lastVoiceTestQuery, '打个招呼');
      expect(harness.server.lastVoiceTestId, isEmpty);
      await admin.test('打个招呼', pluginId: 'vp-1');
      expect(harness.server.lastVoiceTestId, 'vp-1');
      final unmatched = await admin.test('未匹配');
      expect(unmatched?.matched, isFalse);
      expect(unmatched?.hint, contains('没有匹配'));
      await admin.test('   ');
      expect(admin.testError, contains('请输入'));
      expect(admin.testing, isFalse);

      await admin.saveAutoUpgrade(false);
      expect(harness.controller.settings.voicePluginAutoUpgrade, isFalse);

      // Remove builtin -> appears as missing builtin.
      await admin.remove('builtin-home-assistant');
      expect(
        admin.plugins.any((p) => p.id == 'builtin-home-assistant'),
        isFalse,
      );
      expect(
        admin.missingBuiltins.any((p) => p.id == 'builtin-home-assistant'),
        isTrue,
      );
    },
  );

  test(
    'logs controller: filters, pagination, exports, raw logs, archives and settings',
    () async {
      final harness = await TestHarness.create();
      addTearDown(harness.dispose);
      final admin = AdminLogsController(harness.controller);
      addTearDown(admin.dispose);
      final server = harness.server;
      await admin.init();
      expect(admin.entries, hasLength(3));
      expect(admin.total, 3);
      expect(admin.archives, isEmpty);

      // Filters.
      admin.setType('voice');
      await waitFor(
        () => admin.entries.length == 1 && !admin.loading,
        description: 'type filter',
      );
      expect(admin.entries.single.message, contains('未匹配'));
      admin.setType('');
      await waitFor(
        () => admin.entries.length == 3 && !admin.loading,
        description: 'type reset',
      );
      admin.setStatus('success');
      await waitFor(
        () => admin.entries.length == 2 && !admin.loading,
        description: 'status filter',
      );
      admin.setStatus('');
      admin.setKeyword('不存在');
      await waitFor(
        () => admin.entries.isEmpty && !admin.loading,
        description: 'keyword filter',
      );
      admin.resetFilters();
      await waitFor(
        () => admin.entries.length == 3 && !admin.loading,
        description: 'reset filters',
      );

      // Pagination with 55 entries.
      server.auditEntries = List<AuditLogEntry>.generate(
        55,
        (index) => AuditLogEntry(
          id: 'bulk-$index',
          time: '2026-12-28T10:00:00+08:00',
          type: 'system',
          action: 'bulk',
          status: 'info',
          message: '批量日志 $index',
        ),
      );
      await admin.refreshAudit();
      expect(admin.entries, hasLength(50));
      expect(admin.total, 55);
      expect(admin.hasNextPage, isTrue);
      admin.nextPage();
      await waitFor(
        () =>
            admin.entries.length == 5 &&
            admin.query.offset == 50 &&
            !admin.loading,
        description: 'next page',
      );
      expect(admin.hasPreviousPage, isTrue);
      admin.previousPage();
      await waitFor(
        () =>
            admin.entries.length == 50 &&
            admin.query.offset == 0 &&
            !admin.loading,
        description: 'previous page',
      );

      // Exports and raw log links.
      server.auditEntries = server.auditEntries.take(3).toList(growable: false);
      admin.resetFilters();
      await waitFor(
        () => admin.entries.length == 3 && !admin.loading,
        description: 'restore audit entries',
      );
      final csv = await admin.exportAudit('csv');
      expect(csv, isNot(startsWith('\uFEFF')));
      expect(csv, contains('时间,类型,动作'));
      expect(csv, contains('批量日志 0'));
      final json = await admin.exportAudit('json');
      expect(jsonDecode(json), isA<List<dynamic>>());
      expect(server.auditExportCalls, 2);

      final raw = await admin.fetchRawLog(action: 'view');
      expect(raw.text, contains('服务运行正常'));
      expect(raw.link.url, contains('token='));
      expect(server.rawLogCalls, 1);
      expect(server.rawLogLinkCalls, 1);
      final downloadLink = await admin.createRawLogLink('download');
      expect(downloadLink.url, contains('download=1'));
      expect(
        admin.absoluteUrlFor(downloadLink),
        startsWith('http://music.test:8090/api/logs?token='),
      );

      // Archives: create, list, query, download.
      final created = await admin.createArchive();
      expect(created.archived, 3);
      expect(server.auditEntries, isEmpty);
      expect(admin.archives, hasLength(1));
      expect(admin.entries, isEmpty);
      expect(admin.total, 0);
      expect(server.archiveCreateCalls, 1);
      final archiveId = created.archive.id;
      admin.selectArchive(archiveId);
      await waitFor(
        () =>
            admin.archiveQueryActive &&
            admin.archiveEntries.length == 3 &&
            !admin.archiveLoading,
        description: 'archive query loaded',
      );
      expect(admin.archiveTotal, 3);
      admin.setArchiveKeyword('批量日志 1');
      await waitFor(
        () => admin.archiveEntries.length == 1 && !admin.archiveLoading,
        description: 'archive keyword filter',
      );
      expect(admin.archiveEntries.single.message, '批量日志 1');
      admin.resetArchiveFilters();
      await waitFor(
        () => admin.archiveEntries.length == 3 && !admin.archiveLoading,
        description: 'archive filter reset',
      );
      final jsonl = await admin.downloadArchive(archiveId, format: 'jsonl');
      expect(jsonl, contains('批量日志 0'));
      final archiveCsv = await admin.downloadArchive(archiveId, format: 'csv');
      expect(archiveCsv, isNot(startsWith('\uFEFF')));
      expect(archiveCsv, contains('批量日志 2'));
      final archiveJson = await admin.downloadArchive(
        archiveId,
        format: 'json',
      );
      expect(jsonDecode(archiveJson), isA<List<dynamic>>());
      expect(server.archiveDownloadCalls, 3);
      admin.selectArchive(''); // all archives
      await waitFor(
        () => admin.archiveEntries.length == 3 && !admin.archiveLoading,
        description: 'all archives query',
      );
      admin.selectArchive(null);
      expect(admin.archiveQueryActive, isFalse);
      expect(admin.archiveEntries, isEmpty);

      // Auto archive settings.
      await admin.saveArchiveSettings(enabled: false, intervalDays: 14);
      expect(harness.controller.settings.logArchiveEnabled, isFalse);
      expect(harness.controller.settings.logArchiveIntervalDays, 14);
      expect(server.settings.logArchiveEnabled, isFalse);
      final puts = server.settingsPutCalls;
      await expectLater(
        admin.saveArchiveSettings(enabled: true, intervalDays: 0),
        throwsA(isA<FormatException>()),
      );
      expect(server.settingsPutCalls, puts);

      // Creating an archive with no entries fails and keeps UI error-free.
      await expectLater(admin.createArchive(), throwsA(isA<ApiError>()));
    },
  );

  test(
    'maintenance controller: sessions, account, updates, changelog and logout all',
    () async {
      final harness = await TestHarness.create();
      addTearDown(harness.dispose);
      final admin = AdminMaintenanceController(harness.controller);
      addTearDown(admin.dispose);
      final server = harness.server;
      await admin.init();
      expect(admin.sessions, hasLength(2));
      expect(admin.updateStatus?.state, 'idle');

      await admin.revokeSession('session-other');
      expect(admin.sessions, hasLength(1));
      expect(server.sessionsRevokeCalls, 1);

      // Wrong current password fails inline.
      expect(
        await admin.updateAccount(currentPassword: 'wrong', username: 'owner'),
        isFalse,
      );
      expect(admin.accountError, contains('当前密码'));
      // Successful update rotates CSRF and reloads sessions/auth status.
      expect(
        await admin.updateAccount(
          currentPassword: 'password123',
          username: 'owner',
          newPassword: 'newpassword123',
        ),
        isTrue,
      );
      expect(admin.accountError, isNull);
      expect(server.username, 'owner');
      expect(server.lastAccountUpdateUsername, 'owner');
      expect(harness.controller.authStatus?.username, 'owner');
      expect(server.accountUpdateCalls, 2);
      // Old password now fails, new password succeeds on fake.
      expect(
        await admin.updateAccount(
          currentPassword: 'newpassword123',
          username: 'owner2',
        ),
        isTrue,
      );
      expect(server.username, 'owner2');

      // Update URL validation & save.
      expect(await admin.saveUpgradeUrl('not-a-url'), isFalse);
      expect(admin.settingsError, contains('http://'));
      expect(await admin.saveUpgradeUrl('https://updates.example.com'), isTrue);
      expect(
        harness.controller.settings.upgradeUrl,
        'https://updates.example.com',
      );

      // Check update.
      await admin.checkUpdate();
      expect(admin.updateCheck, isNotNull);
      expect(admin.updateCheck!.updateAvailable, isTrue);
      expect(admin.updateCheckError, isNull);
      expect(server.updateCheckCalls, 1);

      // Apply update: downloading -> done.
      server.updateStatusSequence = <Map<String, dynamic>>[
        <String, dynamic>{
          'state': 'downloading',
          'current_version': '1.0.36-test',
          'percent': 42,
          'message': '正在下载新版本…',
        },
        <String, dynamic>{
          'state': 'done',
          'current_version': '1.0.37',
          'latest_version': '1.0.40',
          'message': '升级完成',
        },
      ];
      await admin.applyUpdate();
      expect(admin.applyingUpdate, isTrue);
      await waitFor(
        () => admin.updateDone && !admin.applyingUpdate,
        timeout: const Duration(seconds: 3),
        description: 'update done',
      );
      expect(admin.updateDoneMessage, contains('升级完成'));
      expect(admin.updateError, isNull);
      expect(server.updateApplyCalls, 1);

      // Apply update with restart + health version change.
      server.healthVersion = '1.0.36-test';
      server.updateStatusSequence = <Map<String, dynamic>>[
        <String, dynamic>{
          'state': 'restarting',
          'current_version': '1.0.36-test',
          '_health_version': '1.0.37',
        },
      ];
      await admin.applyUpdate();
      await waitFor(
        () => admin.updateDone && !admin.applyingUpdate,
        timeout: const Duration(seconds: 3),
        description: 'restart health update done',
      );
      expect(admin.updateDoneMessage, contains('1.0.37'));
      expect(server.updateApplyCalls, 2);

      // Error state surfaces error and stops polling.
      server.updateStatusSequence = <Map<String, dynamic>>[
        <String, dynamic>{'state': 'error', 'error': '下载失败：网络错误'},
      ];
      await admin.applyUpdate();
      await waitFor(
        () => admin.updateError != null && !admin.applyingUpdate,
        timeout: const Duration(seconds: 3),
        description: 'update error state',
      );
      expect(admin.updateError, contains('下载失败'));
      expect(admin.updateDone, isFalse);

      // Upload update sends asset metadata when file matches the checked asset.
      server.updateStatusSequence = <Map<String, dynamic>>[
        <String, dynamic>{'state': 'done', 'current_version': '1.0.40'},
      ];
      await admin.uploadUpdate(
        PickedFileData(
          name: 'minihomemusic-v1.0.40-linux-amd64',
          bytes: Uint8List.fromList(List<int>.filled(16, 1)),
        ),
        check: admin.updateCheck,
      );
      expect(server.updateUploadCalls, 1);
      expect(server.lastUploadFilename, 'minihomemusic-v1.0.40-linux-amd64');
      expect(
        server.lastUploadFields['asset_name'],
        'minihomemusic-v1.0.40-linux-amd64',
      );
      expect(server.lastUploadFields['version'], '1.0.40');
      expect(server.lastUploadFields['sha256'], 'abc123');
      expect(server.lastUploadFields['size'], '1024');
      await waitFor(
        () =>
            admin.updateDone && !admin.applyingUpdate && !admin.uploadingUpdate,
        timeout: const Duration(seconds: 3),
        description: 'uploaded update done',
      );

      // Changelog loading.
      await admin.loadChangelog();
      expect(admin.changelog?.found, isTrue);
      expect(admin.changelog?.content, contains('支持后台系统管理'));
      await admin.loadChangelog(force: true);
      expect(server.changelogCalls, 2);

      // Logout all returns the app to login and clears state.
      await admin.logoutAll();
      expect(server.logoutAllCalls, 1);
      expect(harness.controller.stage, AppStage.needAuth);
      expect(harness.controller.authStatus?.authenticated, isFalse);
    },
  );
}
