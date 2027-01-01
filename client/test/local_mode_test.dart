import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/services/client_log.dart';
import 'package:minihomemusic_client/services/local_core.dart';
import 'package:minihomemusic_client/state/admin_maintenance_controller.dart';
import 'package:minihomemusic_client/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

class _ClockServer extends FakeServer {
  DateTime now = DateTime.utc(2027);

  @override
  Map<String, dynamic> playerJson() => {
    ...super.playerJson(),
    'updated_at': now.toIso8601String(),
    'volume': now.minute + 10,
  };
}

class _FakeLocalCore implements LocalCoreLauncher {
  int starts = 0;
  int stops = 0;
  int port = 43210;
  LocalCoreOptions? lastOptions;

  @override
  Future<int> start(LocalCoreOptions options) async {
    starts += 1;
    lastOptions = options;
    return port;
  }

  @override
  Future<void> stop() async {
    stops += 1;
  }

  @override
  String logs() => '';
}

void main() {
  test(
    'local standalone mode boots embedded core, auto logs in and keeps remote profile',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues(<String, Object>{
        'mhm_run_mode': 'local',
        'mhm_local_username': 'admin',
        'mhm_local_password': 'password12345',
        'mhm_server_url': 'http://remote.test:8090',
        'mhm_session_cookie': 'remote-cookie',
        'mhm_csrf_token': 'remote-csrf',
      });
      final server = _ClockServer()
        ..authenticated = false
        ..configured = true
        ..webPassword = 'password12345';
      final tempDir = await Directory.systemTemp.createTemp('mhm-local-test-');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final log = ClientLogService();
      final engine = FakeAudioEngine();
      final core = _FakeLocalCore();
      final controller = AppController(
        apiClientFactory: server.client,
        sseClientFactory: server.sseClient,
        cacheClient: server.client(),
        audioEngineFactory: () async => engine,
        cacheDirectoryProvider: () async => tempDir,
        localCore: core,
        localCorePathsProvider: () async => LocalCorePaths(
          dataDir: tempDir.path,
          configPath: '${tempDir.path}/conf/setting.json',
        ),
        logger: log,
        autoLoadWeather: false,
      );
      addTearDown(() async {
        controller.dispose();
        await engine.dispose();
        await server.closeSse();
      });

      await controller.initialize();
      await waitFor(
        () => controller.stage == AppStage.ready,
        description: 'local mode ready',
      );

      expect(controller.isLocalMode, isTrue);
      expect(core.starts, 1);
      expect(core.lastOptions?.localPassword, 'password12345');
      expect(core.lastOptions?.listenHost, '127.0.0.1');
      expect(controller.savedServerUrl, 'http://127.0.0.1:43210');
      expect(controller.serverUpdateSupported, isFalse);
      expect(server.loginCalls, 1);

      // Remote profile stays intact while local mode is active.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('mhm_server_url'), 'http://remote.test:8090');

      // Changing listen host restarts the embedded core on the requested host.
      await controller.setLocalListenHost('0.0.0.0');
      await waitFor(
        () => controller.stage == AppStage.ready && core.starts == 2,
        description: 'restarted on 0.0.0.0',
      );
      expect(core.lastOptions?.listenHost, '0.0.0.0');
      expect(core.stops, greaterThanOrEqualTo(1));
      expect(prefs.getBool('mhm_local_lan'), isTrue);

      await controller.logoutAllSessions();
      final loginCount = server.loginCalls;
      expect(controller.stage, AppStage.needAuth);
      expect(controller.authStatus?.authenticated, isFalse);
      expect(prefs.getBool('mhm_local_require_login'), isTrue);
      await controller.disconnectServer();
      await controller.connectLocal();
      expect(controller.stage, AppStage.needAuth);
      expect(server.loginCalls, loginCount);
      await controller.login('admin', 'password12345');
      expect(controller.stage, AppStage.ready);
      expect(prefs.containsKey('mhm_local_require_login'), isFalse);

      // Switching to a remote server stops the local core and persists remote mode.
      server.serverUpdateSupported = false;
      server.localMode = true;
      await controller.connectToServer('http://remote.test:8090');
      expect(controller.isLocalMode, isFalse);
      expect(core.stops, greaterThanOrEqualTo(2));
      expect(prefs.getString('mhm_run_mode'), 'remote');
      server.now = DateTime.utc(2027, 1, 1, 0, 5);
      await controller.login('admin', 'password12345');
      expect(controller.player.volume, 15);
      expect(controller.serverUpdateSupported, isFalse);
      final maintenance = AdminMaintenanceController(controller);
      addTearDown(maintenance.dispose);
      await maintenance.init();
      expect(maintenance.updateStatus, isNull);
      server.now = DateTime.utc(2027);
      await controller.connectLocal();
      expect(controller.player.volume, 10);
    },
  );

  test(
    'connectLocal from mode selection starts embedded core and logs in',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues(<String, Object>{
        'mhm_local_lan': true,
        'mhm_local_username': 'admin',
        'mhm_local_password': 'password12345',
      });
      final server = FakeServer()
        ..authenticated = false
        ..configured = true
        ..webPassword = 'password12345';
      final tempDir = await Directory.systemTemp.createTemp(
        'mhm-local-connect-',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final engine = FakeAudioEngine();
      final core = _FakeLocalCore();
      final controller = AppController(
        apiClientFactory: server.client,
        sseClientFactory: server.sseClient,
        cacheClient: server.client(),
        audioEngineFactory: () async => engine,
        cacheDirectoryProvider: () async => tempDir,
        localCore: core,
        localCorePathsProvider: () async => LocalCorePaths(
          dataDir: tempDir.path,
          configPath: '${tempDir.path}/conf/setting.json',
        ),
        logger: ClientLogService(),
        autoLoadWeather: false,
      );
      addTearDown(() async {
        controller.dispose();
        await engine.dispose();
        await server.closeSse();
      });

      await controller.initialize();
      expect(controller.stage, AppStage.needServer);
      await controller.connectLocal();
      await waitFor(
        () => controller.stage == AppStage.ready,
        description: 'local mode ready after mode selection',
      );
      expect(controller.isLocalMode, isTrue);
      expect(core.starts, 1);
      expect(core.lastOptions?.listenHost, '0.0.0.0');
      expect(controller.savedServerUrl, 'http://127.0.0.1:43210');
    },
  );

  testWidgets('connect screen offers local standalone mode', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'mhm_local_username': 'admin',
      'mhm_local_password': 'password12345',
    });
    final server = FakeServer()
      ..authenticated = false
      ..configured = true
      ..webPassword = 'password12345';
    final tempDir = Directory.systemTemp.createTempSync('mhm-local-widget-');
    final engine = FakeAudioEngine();
    final core = _FakeLocalCore();
    final controller = AppController(
      apiClientFactory: server.client,
      sseClientFactory: server.sseClient,
      cacheClient: server.client(),
      audioEngineFactory: () async => engine,
      cacheDirectoryProvider: () async => tempDir,
      localCore: core,
      localCorePathsProvider: () async => LocalCorePaths(
        dataDir: tempDir.path,
        configPath: '${tempDir.path}/conf/setting.json',
      ),
      logger: ClientLogService(),
      autoLoadWeather: false,
    );
    addTearDown(() {
      controller.dispose();
      engine.dispose();
      server.closeSseSync();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    await tester.runAsync(() => controller.initialize());
    expect(controller.stage, AppStage.needServer);
    await tester.pumpWidget(
      MiniHomeMusicApp(controller: controller, autoInitialize: false),
    );
    await tester.pump();
    expect(find.text('使用本机独立模式'), findsOneWidget);
    expect(find.text('连接你的 MiniHomeMusic'), findsOneWidget);
    expect(find.text('连接服务器'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
