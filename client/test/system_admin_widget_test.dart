import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/admin_models.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/screens/admin/admin_plugins_tab.dart';
import 'package:minihomemusic_client/screens/admin/admin_voice_tab.dart';
import 'package:minihomemusic_client/screens/admin/admin_voice_shared_panel.dart';
import 'package:minihomemusic_client/screens/admin/voice_config_panels.dart';

import 'support/fakes.dart';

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
    'system admin sub-feature: binding, plugins, voice, logs and maintenance',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.bound = false;
      server.settings = server.settings.copyWith(
        account: '',
        passwordSet: false,
        cookieSet: false,
        deviceDid: '',
        pluginListUrl: '',
        voicePluginAutoUpgrade: true,
      );
      server.plugins = const <PluginInfo>[
        PluginInfo(
          id: 'mf-1',
          name: '测试音源',
          enabled: true,
          platform: '测试平台',
          version: '1.0.0',
          author: '测试',
          description: '用于测试的 MusicFree 插件',
          url: 'https://example.com/test-plugin.js',
          methods: <String>['search', 'getMediaSource'],
          variables: <PluginVariable>[
            PluginVariable(
              key: 'token',
              name: 'Token',
              hint: 'API Token',
              type: 'password',
            ),
          ],
        ),
      ];
      server.pluginStoreItems = const <PluginStoreItem>[
        PluginStoreItem(
          name: '商店插件',
          url: 'https://example.com/store-plugin.js',
          version: '2.0.0',
        ),
      ];
      server.voicePlugins = const <VoicePluginInfo>[
        VoicePluginInfo(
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
            PluginVariable(
              key: 'token',
              name: 'Token',
              hint: '访问令牌',
              type: 'password',
            ),
          ],
          configActions: <String>['list_devices'],
          script: 'module.exports = { name: "示例语音插件" };',
          installedAt: '2026-12-28T09:00:00+08:00',
          updatedAt: '2026-12-28T09:00:00+08:00',
        ),
        VoicePluginInfo(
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
          configActions: <String>['list_devices'],
          script: 'module.exports = { name: "Home Assistant" };',
          installedAt: '2026-12-28T09:00:00+08:00',
          updatedAt: '2026-12-28T09:00:00+08:00',
        ),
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

      final harness = (await tester.runAsync(
        () => TestHarness.create(server: server),
      ))!;
      addTearDown(harness.disposeSync);
      _setWindowSize(tester, const Size(1280, 840));

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pump();

      // Enter the standalone sub-feature from the main navigation.
      await _tapVisible(tester, find.byTooltip('后台管理'));
      await _pumpUntil(
        tester,
        () => find.text('智能音箱').evaluate().isNotEmpty,
        description: 'admin binding category shown',
      );
      expect(find.text('账号绑定'), findsOneWidget);
      expect(find.text('播放与访问'), findsOneWidget);

      // --- Binding: QR login (modal) polls and discovers devices ----------------
      await _tapVisible(tester, find.text('扫码登录'));
      await _pumpUntil(
        tester,
        () =>
            find.byType(Dialog).evaluate().isNotEmpty &&
            server.qrStartCalls == 1 &&
            find.text('已确认登录').evaluate().isNotEmpty &&
            server.deviceRefreshCalls >= 1,
        description: 'QR login authenticates and refreshes devices',
      );
      expect(server.bound, isTrue);
      expect(find.text('已绑定小米账号'), findsWidgets);
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(OutlinedButton, '关闭'),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.byType(Dialog).evaluate().isEmpty,
        description: 'QR dialog closed',
      );

      // --- Download plugins: install by URL, inline variables, toggle, store --
      await _tapVisible(tester, find.text('下载插件').first);
      await _pumpUntil(
        tester,
        () => find.text('测试音源').evaluate().isNotEmpty,
        description: 'plugins loaded',
      );
      expect(find.text('MusicFree 下载插件'), findsOneWidget);
      final pluginFields = find.descendant(
        of: find.byType(AdminPluginsTab),
        matching: find.byType(TextField),
      );
      expect(pluginFields.evaluate().length, greaterThanOrEqualTo(3));
      await tester.ensureVisible(pluginFields.at(1));
      await tester.pump();
      await tester.enterText(
        pluginFields.at(1),
        'https://example.com/new-plugin.js',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await _pumpUntil(
        tester,
        () =>
            server.pluginInstallCalls == 1 &&
            find.text('new-plugin').evaluate().isNotEmpty,
        description: 'plugin installed from URL',
      );
      expect(harness.controller.plugins.length, 2);

      // Plugin variables are edited inline in the card (no JSON dialog).
      final refreshedPluginFields = find.descendant(
        of: find.byType(AdminPluginsTab),
        matching: find.byType(TextField),
      );
      final tokenField = refreshedPluginFields.last;
      await tester.ensureVisible(tokenField);
      await tester.pump();
      await tester.enterText(tokenField, 'secret-token');
      final saveConfigButtons = find.text('保存插件配置');
      await _tapVisible(tester, saveConfigButtons.last);
      await _pumpUntil(
        tester,
        () => server.lastPluginVariables?['token'] == 'secret-token',
        description: 'plugin inline variables saved',
      );

      final checkboxes = find.descendant(
        of: find.byType(AdminPluginsTab),
        matching: find.byType(Checkbox),
      );
      await _tapVisible(tester, checkboxes.first);
      await _pumpUntil(
        tester,
        () => server.plugins.isNotEmpty && !server.plugins.first.enabled,
        description: 'plugin toggled off',
      );
      expect(find.text('已停用'), findsWidgets);

      await _tapVisible(tester, find.text('刷新插件列表'));
      await _pumpUntil(
        tester,
        () => find.text('商店插件').evaluate().isNotEmpty,
        description: 'plugin store loaded',
      );

      // --- Voice plugins: restore builtin, detail config, shared config, test --
      await _tapVisible(tester, find.text('语音插件').first);
      await _pumpUntil(
        tester,
        () => find.text('示例语音插件').evaluate().isNotEmpty,
        description: 'voice plugins loaded',
      );
      expect(find.text('可恢复的内置语音插件'), findsOneWidget);
      expect(find.text('米家'), findsOneWidget);
      expect(find.text('格式化 JSON'), findsNothing);
      expect(find.textContaining('高级配置'), findsNothing);

      final restoreButtons = find.widgetWithText(FilledButton, '恢复');
      await _tapVisible(tester, restoreButtons.first);
      await _pumpUntil(
        tester,
        () =>
            server.missingVoiceBuiltins.isEmpty &&
            find.text('可恢复的内置语音插件').evaluate().isEmpty,
        description: 'missing builtin restored',
      );

      // Open the inline detail page; the admin category navigation is hidden.
      final detailButtons = find.text('详情 / 配置');
      await _tapVisible(tester, detailButtons.first);
      await _pumpUntil(
        tester,
        () =>
            find.text('基本信息').evaluate().isNotEmpty &&
            find.text('插件配置').evaluate().isNotEmpty &&
            find.text('返回语音插件').evaluate().isNotEmpty,
        description: 'voice plugin detail page opened',
      );
      expect(find.text('账号绑定'), findsNothing);

      await _pumpUntil(
        tester,
        () => find.textContaining('设备与别名（2）').evaluate().isNotEmpty,
        description: 'voice detail auto-loads devices',
      );
      await _tapVisible(tester, find.textContaining('设备与别名（2）'));
      await _pumpUntil(
        tester,
        () =>
            find.text('客厅灯').evaluate().isNotEmpty &&
            find.byType(VoiceDeviceAliasesPanel).evaluate().isNotEmpty,
        description: 'device alias panel shown',
      );
      final aliasFields = find.descendant(
        of: find.byType(VoiceDeviceAliasesPanel),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(aliasFields.at(1));
      await tester.pump();
      await tester.enterText(aliasFields.at(1), '大灯');
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceDeviceAliasesPanel),
          matching: find.widgetWithText(FilledButton, '保存别名'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            (server.lastVoiceVariables?['aliases'] ?? '').contains('大灯') &&
            find.textContaining('已保存 1 个设备别名').evaluate().isNotEmpty,
        description: 'device aliases saved',
      );

      await _tapVisible(tester, find.text('设备组（0）'));
      await _pumpUntil(
        tester,
        () => find.byType(VoiceDeviceGroupsPanel).evaluate().isNotEmpty,
        description: 'plugin device groups panel shown',
      );
      final groupFields = find.descendant(
        of: find.byType(VoiceDeviceGroupsPanel),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(groupFields.first);
      await tester.pump();
      await tester.enterText(groupFields.first, '客厅组');
      final groupDeviceRow = find.descendant(
        of: find.byType(VoiceDeviceGroupsPanel),
        matching: find.text('客厅灯'),
      );
      await _tapVisible(tester, groupDeviceRow.first);
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceDeviceGroupsPanel),
          matching: find.widgetWithText(OutlinedButton, '添加设备组'),
        ),
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceDeviceGroupsPanel),
          matching: find.widgetWithText(FilledButton, '保存设备组'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            (server.lastVoiceVariables?['groups'] ?? '').contains('客厅组') &&
            find.textContaining('已保存 1 个设备组').evaluate().isNotEmpty,
        description: 'plugin device groups saved',
      );

      await _tapVisible(tester, find.text('情景模式（0）'));
      await _pumpUntil(
        tester,
        () => find.byType(VoiceScenesPanel).evaluate().isNotEmpty,
        description: 'plugin scenes panel shown',
      );
      final sceneFields = find.descendant(
        of: find.byType(VoiceScenesPanel),
        matching: find.byType(TextField),
      );
      await tester.enterText(sceneFields.at(0), '观影模式');
      await tester.enterText(sceneFields.at(1), '关闭客厅灯');
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceScenesPanel),
          matching: find.widgetWithText(OutlinedButton, '添加步骤'),
        ),
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceScenesPanel),
          matching: find.widgetWithText(OutlinedButton, '添加情景模式'),
        ),
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceScenesPanel),
          matching: find.widgetWithText(FilledButton, '保存情景模式'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            (server.lastVoiceVariables?['scenes'] ?? '').contains('观影模式') &&
            find.textContaining('已保存 1 个情景模式').evaluate().isNotEmpty,
        description: 'plugin scenes saved',
      );

      // Back to the list, then open the built-in plugin access control tab.
      await _tapVisible(tester, find.text('返回语音插件'));
      await _pumpUntil(
        tester,
        () => find.text('账号绑定').evaluate().isNotEmpty,
        description: 'returned to admin navigation',
      );
      final detailButtonsAgain = find.widgetWithText(OutlinedButton, '详情 / 配置');
      await _tapVisible(tester, detailButtonsAgain.last);
      await _pumpUntil(
        tester,
        () =>
            find.text('返回语音插件').evaluate().isNotEmpty &&
            find.text('访问控制').evaluate().isNotEmpty,
        description: 'built-in detail opened',
      );
      await _tapVisible(tester, find.text('访问控制'));
      await _pumpUntil(
        tester,
        () => find.byType(VoiceAccessControlPanel).evaluate().isNotEmpty,
        description: 'access control panel shown',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceAccessControlPanel),
          matching: find.text('白名单'),
        ),
      );
      await _pumpUntil(
        tester,
        () => find
            .descendant(
              of: find.byType(VoiceAccessControlPanel),
              matching: find.text('客厅灯'),
            )
            .evaluate()
            .isNotEmpty,
        description: 'access control devices listed',
      );
      await _tapVisible(
        tester,
        find
            .descendant(
              of: find.byType(VoiceAccessControlPanel),
              matching: find.text('客厅灯'),
            )
            .first,
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceAccessControlPanel),
          matching: find.widgetWithText(FilledButton, '保存访问控制'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.lastVoiceVariables?['deviceAccessMode'] == 'whitelist' &&
            (server.lastVoiceVariables?['deviceAccessList'] ?? '').contains(
              'light.living_room',
            ),
        description: 'access control saved',
      );
      await _tapVisible(tester, find.text('返回语音插件'));

      // Shared cross-plugin config: structured scene dialog + group picker.
      await _tapVisible(tester, find.textContaining('跨插件配置').first);
      await _pumpUntil(
        tester,
        () =>
            find.byType(VoiceSharedConfigPanel).evaluate().isNotEmpty &&
            find.textContaining('还没有跨插件情景模式').evaluate().isNotEmpty,
        description: 'shared config loaded',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceSharedConfigPanel),
          matching: find.text('添加情景模式'),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.byType(Dialog).evaluate().isNotEmpty,
        description: 'shared scene dialog opened',
      );
      final dialogFields = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(dialogFields.at(0), '回家模式');
      await tester.enterText(dialogFields.at(1), '回家吧');
      await tester.enterText(dialogFields.at(2), '打开客厅灯');
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(OutlinedButton, '添加别名'),
        ),
      );
      await _tapVisible(
        tester,
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.widgetWithText(OutlinedButton, '添加步骤'),
            )
            .first,
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '添加情景模式'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.voiceSharedSaveCalls == 1 &&
            find.byType(Dialog).evaluate().isEmpty &&
            find.textContaining('已添加跨插件情景模式「回家模式」').evaluate().isNotEmpty,
        description: 'shared scene saved',
      );
      final sharedScenes = server.sharedVoiceConfig['scenes'] as List<dynamic>;
      expect(sharedScenes, hasLength(1));
      expect((sharedScenes.first as Map<String, dynamic>)['aliases'], <String>[
        '回家吧',
      ]);

      final beforeSceneTests = server.voiceTestCalls;
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceSharedConfigPanel),
          matching: find.widgetWithText(OutlinedButton, '触发测试'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.voiceTestCalls == beforeSceneTests + 1 &&
            server.lastVoiceTestQuery == '回家模式' &&
            find.text('你好，语音插件已执行').evaluate().isNotEmpty,
        description: 'shared scene trigger test',
      );

      await _tapVisible(tester, find.text('设备组（0）'));
      await _pumpUntil(
        tester,
        () =>
            find.textContaining('跨插件设备组（0）').evaluate().isNotEmpty &&
            find.textContaining('客厅灯').evaluate().isNotEmpty,
        description: 'shared group devices loaded',
      );
      final sharedGroupFields = find.descendant(
        of: find.byType(VoiceSharedConfigPanel),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(sharedGroupFields.first);
      await tester.pump();
      await tester.enterText(sharedGroupFields.first, '全屋灯组');
      await _tapVisible(
        tester,
        find
            .descendant(
              of: find.byType(VoiceDeviceChecklist),
              matching: find.textContaining('客厅灯'),
            )
            .first,
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceSharedConfigPanel),
          matching: find.widgetWithText(OutlinedButton, '添加设备组'),
        ),
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(VoiceSharedConfigPanel),
          matching: find.widgetWithText(FilledButton, '保存设备组'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.voiceSharedSaveCalls == 2 &&
            find.textContaining('已保存 1 个跨插件设备组').evaluate().isNotEmpty,
        description: 'shared group saved',
      );
      final sharedGroups = server.sharedVoiceConfig['groups'] as List<dynamic>;
      expect(sharedGroups, hasLength(1));
      expect((sharedGroups.first as Map<String, dynamic>)['name'], '全屋灯组');

      // Voice test view.
      await _tapVisible(tester, find.text('测试语音指令').first);
      await _pumpUntil(
        tester,
        () => find.text('模拟语音口令').evaluate().isNotEmpty,
        description: 'voice test view shown',
      );
      final testFields = find.descendant(
        of: find.byType(AdminVoiceTab),
        matching: find.byType(TextField),
      );
      await tester.enterText(testFields.first, '打个招呼');
      await _tapVisible(tester, find.widgetWithText(FilledButton, '测试语音指令'));
      await _pumpUntil(
        tester,
        () =>
            find.text('匹配成功').evaluate().isNotEmpty &&
            find.text('你好，语音插件已执行').evaluate().isNotEmpty,
        description: 'voice test executed',
      );

      // --- System logs: audit details, archive ---------------------------------
      await _tapVisible(tester, find.text('系统日志').first);
      await _pumpUntil(
        tester,
        () => find.text('登录成功：admin').evaluate().isNotEmpty,
        description: 'audit logs loaded',
      );
      expect(find.text('审计日志列表'), findsOneWidget);
      await _tapVisible(tester, find.text('查看详情'));
      await tester.pump();
      expect(find.textContaining('user_agent'), findsOneWidget);

      await _tapVisible(tester, find.text('归档日志'));
      await _pumpUntil(
        tester,
        () => find.text('归档当前日志').evaluate().isNotEmpty,
        description: 'archive tab shown',
      );
      await _tapVisible(tester, find.text('归档当前日志'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, '归档当前日志'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.archiveCreateCalls == 1 &&
            find.textContaining('audit-test-1').evaluate().isNotEmpty,
        description: 'current logs archived',
      );

      // --- Maintenance: sessions, update check and changelog -------------------
      await _tapVisible(tester, find.text('访问与维护').first);
      await _pumpUntil(
        tester,
        () => find.text('192.168.1.20').evaluate().isNotEmpty,
        description: 'sessions loaded',
      );
      expect(find.text('访问账号与安全'), findsOneWidget);
      await _tapVisible(tester, find.text('检查更新'));
      await _pumpUntil(
        tester,
        () =>
            server.updateCheckCalls == 1 &&
            find.textContaining('发现新版本 v1.0.40').evaluate().isNotEmpty,
        description: 'update check shown',
      );
      await _tapVisible(tester, find.text('查看更新记录'));
      await _pumpUntil(
        tester,
        () =>
            server.changelogCalls == 1 &&
            find.text('更新记录').evaluate().isNotEmpty,
        description: 'changelog loaded',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'system admin sub-feature renders on mobile layout without overflow',
    (WidgetTester tester) async {
      final server = FakeServer();
      server.voicePlugins = const <VoicePluginInfo>[
        VoicePluginInfo(
          id: 'vp-mobile',
          name: '移动端语音插件',
          version: '1.0.0',
          description: '移动端布局测试',
          enabled: true,
          configActions: <String>['list_devices'],
          commands: <VoicePluginCommandInfo>[
            VoicePluginCommandInfo(id: 'greet', description: '打个招呼'),
          ],
          script: 'module.exports = { name: "移动端语音插件" };',
        ),
      ];
      final harness = (await tester.runAsync(
        () => TestHarness.create(server: server),
      ))!;
      addTearDown(harness.disposeSync);
      _setWindowSize(tester, const Size(420, 860));

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pump();
      await _tapVisible(tester, find.byTooltip('菜单'));
      await tester.pump(const Duration(milliseconds: 350));
      await _tapVisible(tester, find.text('后台管理'));
      await _pumpUntil(
        tester,
        () => find.text('智能音箱').hitTestable().evaluate().isNotEmpty,
        description: 'mobile admin binding category',
      );
      expect(find.text('账号绑定').hitTestable(), findsOneWidget);

      await _tapVisible(tester, find.text('下载插件').first);
      await _pumpUntil(
        tester,
        () => find.text('MusicFree 下载插件').evaluate().isNotEmpty,
        description: 'mobile plugins tab',
      );
      await _tapVisible(tester, find.text('语音插件').first);
      await _pumpUntil(
        tester,
        () => find.text('已安装语音插件').evaluate().isNotEmpty,
        description: 'mobile voice tab',
      );
      await _pumpUntil(
        tester,
        () => find.text('移动端语音插件').evaluate().isNotEmpty,
        description: 'mobile voice plugin loaded',
      );
      await _tapVisible(tester, find.widgetWithText(OutlinedButton, '详情 / 配置'));
      await _pumpUntil(
        tester,
        () => find.text('返回语音插件').evaluate().isNotEmpty,
        description: 'mobile voice detail opened',
      );
      await _pumpUntil(
        tester,
        () => find.textContaining('设备与别名（2）').evaluate().isNotEmpty,
        description: 'mobile detail devices loaded',
      );
      await _tapVisible(tester, find.textContaining('设备与别名（2）'));
      await _pumpUntil(
        tester,
        () => find.byType(VoiceDeviceAliasesPanel).evaluate().isNotEmpty,
        description: 'mobile aliases panel',
      );
      await _tapVisible(tester, find.text('返回语音插件'));
      await _pumpUntil(
        tester,
        () => find.textContaining('跨插件配置').evaluate().isNotEmpty,
        description: 'mobile voice list restored',
      );
      await _tapVisible(tester, find.textContaining('跨插件配置').first);
      await _pumpUntil(
        tester,
        () => find.byType(VoiceSharedConfigPanel).evaluate().isNotEmpty,
        description: 'mobile shared config panel',
      );
      await _tapVisible(tester, find.text('测试语音指令').first);

      await _tapVisible(tester, find.text('系统日志').first);
      await _pumpUntil(
        tester,
        () => find.text('审计日志列表').evaluate().isNotEmpty,
        description: 'mobile logs tab',
      );
      await _tapVisible(tester, find.text('访问与维护').first);
      await _pumpUntil(
        tester,
        () => find.text('访问账号与安全').evaluate().isNotEmpty,
        description: 'mobile maintenance tab',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );
}
