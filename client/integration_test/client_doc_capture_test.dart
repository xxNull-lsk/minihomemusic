import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/admin_models.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/screens/search_view.dart';
import 'package:minihomemusic_client/services/client_log.dart';
import 'package:minihomemusic_client/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../test/support/fakes.dart';

String _clientRoot() {
  final cwd = Directory.current.absolute.path;
  return cwd.endsWith('/client') ? cwd : '$cwd/client';
}

String _rawDir() => '${_clientRoot()}/build/doc_shots';

Future<void> _until(
  WidgetTester tester,
  bool Function() predicate, {
  required String description,
  int maxFrames = 400,
}) async {
  for (var i = 0; i < maxFrames; i++) {
    await tester.pump(const Duration(milliseconds: 40));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    if (predicate()) {
      await tester.pump();
      return;
    }
  }
  fail('Timed out waiting for $description');
}

Future<void> _settle(WidgetTester tester, {int iterations = 10}) async {
  for (var i = 0; i < iterations; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
  }
  await tester.pump();
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey key,
  String name,
  double pixelRatio,
) async {
  await tester.pump();
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  if (data == null) fail('capture $name returned no bytes');
  final bytes = data.buffer.asUint8List();
  await File('${_rawDir()}/$name.png').writeAsBytes(bytes, flush: true);
  // ignore: avoid_print
  print('CAPTURED $name ${image.width}x${image.height} ${bytes.length} bytes');
  image.dispose();
}

Future<void> _setWindow(WidgetTester tester, Size size) async {
  await tester.runAsync(() async {
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(360, 560));
    await windowManager.setSize(size);
    await Future<void>.delayed(const Duration(milliseconds: 500));
  });
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  double alignment = 0.0,
}) async {
  final element = tester.element(finder);
  await Scrollable.ensureVisible(
    element,
    alignment: alignment,
    duration: Duration.zero,
  );
  await tester.pump(const Duration(milliseconds: 150));
}

Future<void> _dismissDialog(WidgetTester tester) async {
  final cancel = find.descendant(
    of: find.byType(Dialog),
    matching: find.widgetWithText(OutlinedButton, '取消'),
  );
  if (cancel.evaluate().isNotEmpty) {
    final button = tester.widget<OutlinedButton>(cancel.first);
    button.onPressed?.call();
  } else {
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  }
  await _until(
    tester,
    () => find.byType(Dialog).evaluate().isEmpty,
    description: 'dialog closed',
  );
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 100));
}

Track _demoLocal(
  String id,
  String title,
  String artist,
  String album,
  double duration,
  String folderId,
  String folderName,
) {
  return Track(
    id: id,
    type: 'local',
    title: title,
    artist: artist,
    album: album,
    duration: duration,
    streamUrl: '/api/stream/local?id=$id',
    playlistId: folderId,
    playlistName: folderName,
    cover: '/api/library/cover?id=${Uri.encodeQueryComponent(id)}',
    filename: '$title.mp3',
  );
}

Track _demoOnline(
  String remoteId,
  String title,
  String artist,
  String album,
  double duration,
) {
  return Track(
    id: 'online:netease:$remoteId',
    type: 'online',
    source: 'netease',
    remoteId: remoteId,
    provider: '网易云',
    title: title,
    artist: artist,
    album: album,
    duration: duration,
    cover:
        '/api/library/cover?id=${Uri.encodeQueryComponent('online:netease:$remoteId')}',
    streamUrl: '/api/stream/online?source=netease&id=$remoteId',
  );
}

List<Track> _demoLocalTracks() {
  return <Track>[
    _demoLocal('local:a', '晚风', '林深', '夏夜来信', 222, 'folder:night', '夜晚漫步'),
    _demoLocal('local:b', '星河入梦', '苏禾', '夜航', 248, 'folder:night', '夜晚漫步'),
    _demoLocal('local:c', '晴天漫步', '陈屿', '晴日手记', 198, 'folder:light', '轻音乐'),
    _demoLocal('local:d', '海边来信', '许知', '潮汐', 266, 'folder:night', '夜晚漫步'),
    _demoLocal('local:e', '城市微光', '白昼乐队', '霓虹之前', 235, 'folder:light', '轻音乐'),
    _demoLocal('local:f', '雨停之后', '顾南', '蓝色窗台', 252, 'folder:night', '夜晚漫步'),
    _demoLocal('local:g', '云上漫步', '林深', '云端散步', 214, 'folder:light', '轻音乐'),
    _demoLocal('local:h', '月光奏鸣', '苏禾', '静夜钢琴', 276, 'folder:morning', '晨间唤醒'),
    _demoLocal('local:i', '微风与海', '许知', '海岸线', 203, 'folder:light', '轻音乐'),
    _demoLocal('local:j', '静谧山谷', '白昼乐队', '自然之声', 241, 'folder:light', '轻音乐'),
    _demoLocal('local:k', '晨雾微光', '陈屿', '清晨序曲', 189, 'folder:morning', '晨间唤醒'),
    _demoLocal('local:l', '咖啡时光', '顾南', '午后书房', 228, 'folder:light', '轻音乐'),
  ];
}

List<Track> _demoSearchResults() {
  return <Track>[
    _demoOnline('2001', '晚风 (Live)', '林深', '夏夜现场', 238),
    _demoOnline('2002', '晚风', '林深', '夏夜来信', 222),
    _demoOnline('2003', '夏夜晚风', '苏禾', '夜航', 205),
    _demoOnline('2004', '晚风吹过', '陈屿', '晴日手记', 231),
    _demoOnline('2005', '晚风钢琴版', '白昼乐队', '霓虹之前', 186),
    _demoOnline('2006', '晚风与你', '许知', '潮汐', 244),
    _demoOnline('2007', '晚风轻轻', '顾南', '蓝色窗台', 217),
  ];
}

FakeServer _richServer() {
  final coversDir = '${_clientRoot()}/build/promo_covers';
  final localTracks = _demoLocalTracks();
  final searchResults = _demoSearchResults();

  final server = FakeServer(
    tracks: localTracks,
    favorites: <Track>[
      localTracks[0],
      localTracks[2],
      localTracks[8],
    ],
    searchResults: searchResults,
  );
  server.lyricsText =
      '[00:00.00]晚风轻拂过耳边\n'
      '[00:08.00]星光落在旧窗前\n'
      '[00:16.00]把今天的疲惫交给夜色\n'
      '[00:24.00]让旋律慢慢带走时间\n'
      '[00:32.00]晚风轻拂过耳边\n'
      '[00:40.00]星河在远处眨眼\n';

  server.devices = const <Device>[
    Device(
      did: 'did-1',
      deviceId: 'dev-1',
      name: '客厅小爱音箱',
      online: true,
      hardware: 'Xiaomi AI Speaker Art',
    ),
    Device(
      did: 'did-2',
      deviceId: 'dev-2',
      name: '主卧小爱音箱',
      online: false,
    ),
  ];

  server.playlistOverrides = const <Playlist>[
    Playlist(id: 'all', name: '全部歌曲', kind: 'system', count: 12),
    Playlist(id: 'favorites', name: '我的收藏', kind: 'favorites', count: 3),
    Playlist(id: 'folder:light', name: '轻音乐', kind: 'folder', count: 6),
    Playlist(id: 'folder:morning', name: '晨间唤醒', kind: 'folder', count: 2),
    Playlist(id: 'folder:night', name: '夜晚漫步', kind: 'folder', count: 4),
  ];
  server.folderOverrides = const <LocalFolderInfo>[
    LocalFolderInfo(
      id: 'folder:light',
      name: '轻音乐',
      trackCount: 6,
      totalSize: 42 * 1024 * 1024,
      totalDuration: 1319,
      createdAt: '2026-12-20T09:00:00+08:00',
    ),
    LocalFolderInfo(
      id: 'folder:morning',
      name: '晨间唤醒',
      trackCount: 2,
      totalSize: 16 * 1024 * 1024,
      totalDuration: 465,
      createdAt: '2026-12-22T09:00:00+08:00',
    ),
    LocalFolderInfo(
      id: 'folder:night',
      name: '夜晚漫步',
      trackCount: 4,
      totalSize: 31 * 1024 * 1024,
      totalDuration: 988,
      createdAt: '2026-12-18T09:00:00+08:00',
    ),
  ];
  for (final track in localTracks) {
    final folder = track.playlistId;
    if (folder.isNotEmpty) server.trackFolderAssignments[track.id] = folder;
  }

  final coverFiles = <String, String>{
    'local:a': 'local_a.png',
    'local:b': 'local_b.png',
    'local:c': 'local_c.png',
    'local:d': 'local_d.png',
    'local:e': 'local_e.png',
    'local:f': 'local_f.png',
    'local:g': 'online_2001.png',
    'local:h': 'online_2002.png',
    'local:i': 'online_2003.png',
    'local:j': 'online_2004.png',
    'local:k': 'online_2005.png',
    'local:l': 'online_2006.png',
    'online:netease:2001': 'online_2001.png',
    'online:netease:2002': 'online_2002.png',
    'online:netease:2003': 'online_2003.png',
    'online:netease:2004': 'online_2004.png',
    'online:netease:2005': 'online_2005.png',
    'online:netease:2006': 'online_2006.png',
    'online:netease:2007': 'online_2007.png',
  };
  for (final entry in coverFiles.entries) {
    final file = File('$coversDir/${entry.value}');
    if (file.existsSync()) {
      server.coverOverrides[entry.key] = file.readAsBytesSync();
    }
  }

  server.settings = server.settings.copyWith(
    account: 'allan@example.com',
    passwordSet: true,
    cookieSet: true,
    hostname: 'http://192.168.1.10:8090',
    musicPath: '/music/Audio',
    deviceDid: 'did-1',
    excludeDirs: const <String>['tmp', 'cache'],
    pluginListUrl:
        'https://raw.gitcode.com/maotoumao/MusicFreePlugins/raw/master/plugins.json',
    upgradeUrl: 'https://github.com/xxNull-lsk/minihomemusic/releases',
    voiceEnabled: true,
    voicePluginAutoUpgrade: true,
    fadeEnabled: true,
    playlistStartMode: 'first',
    playlistPlayMode: 'repeat_all',
    aiSelectEnabled: true,
    aiApiUrl: 'https://api.openai.com/v1',
    aiApiKeySet: true,
    aiModel: 'gpt-4o-mini',
    aiRecommendThemes: const <AIRecommendTheme>[
      AIRecommendTheme(
        id: 'theme-light',
        name: '轻音乐',
        keywords: '舒缓钢琴、自然白噪音、久石让、午后放松',
        directory: '轻音乐',
        scheduleTime: '07:30',
        scheduleMode: 'daily',
        voiceCommand: '刷新轻音乐',
        count: 8,
        maxSongs: 60,
        scheduleEnabled: true,
        createdAt: '2026-12-21T09:00:00+08:00',
        lastRefreshedAt: '2026-12-28T07:30:00+08:00',
      ),
      AIRecommendTheme(
        id: 'theme-morning',
        name: '晨间唤醒',
        keywords: '轻快吉他、清晨元气、独立民谣',
        directory: '晨间唤醒',
        scheduleTime: '08:00',
        scheduleMode: 'weekdays',
        scheduleWeekdays: <int>[1, 3, 5],
        voiceCommand: '刷新晨间唤醒',
        count: 6,
        maxSongs: 40,
        scheduleEnabled: true,
        createdAt: '2026-12-23T09:00:00+08:00',
        lastRefreshedAt: '2026-12-28T08:00:00+08:00',
      ),
    ],
    logArchiveEnabled: true,
    logArchiveIntervalDays: 7,
    logArchiveLastRun: '2026-12-28T03:00:00+08:00',
  );

  server.plugins = const <PluginInfo>[
    PluginInfo(
      id: 'mf-netease',
      name: '网易云音乐',
      enabled: true,
      platform: '网易云音乐',
      version: '1.2.3',
      author: 'MusicFree',
      description: '支持歌曲搜索、歌单解析与高品质音源获取。',
      url: 'https://example.com/musicfree/netease.js',
      methods: <String>['search', 'getMediaSource'],
      supportedSearchTypes: <String>['music', 'playlist'],
      variables: <PluginVariable>[
        PluginVariable(
          key: 'cookie',
          name: '登录 Cookie',
          hint: '可选，填写后支持无损音源',
          type: 'password',
        ),
      ],
      variableValues: <String, String>{'cookie': 'MUSIC_U=8f2c0a'},
      installedAt: '2026-12-20T09:00:00+08:00',
      updatedAt: '2026-12-26T09:00:00+08:00',
    ),
    PluginInfo(
      id: 'mf-qq',
      name: 'QQ 音乐',
      enabled: true,
      platform: 'QQ音乐',
      version: '1.0.8',
      author: 'MusicFree',
      description: 'QQ 音乐搜索与播放地址解析。',
      url: 'https://example.com/musicfree/qq.js',
      methods: <String>['search', 'getMediaSource'],
      supportedSearchTypes: <String>['music'],
      variableValues: <String, String>{},
      installedAt: '2026-12-21T09:00:00+08:00',
      updatedAt: '2026-12-25T09:00:00+08:00',
    ),
    PluginInfo(
      id: 'mf-kugou',
      name: '酷狗音乐',
      enabled: false,
      platform: '酷狗音乐',
      version: '0.9.4',
      author: '社区',
      description: '酷狗音乐搜索插件（当前已停用）。',
      url: 'https://example.com/musicfree/kugou.js',
      methods: <String>['search'],
      installedAt: '2026-12-22T09:00:00+08:00',
      updatedAt: '2026-12-24T09:00:00+08:00',
    ),
  ];
  server.pluginStoreItems = const <PluginStoreItem>[
    PluginStoreItem(
      name: '网易云音乐',
      url: 'https://example.com/musicfree/netease.js',
      version: '1.2.3',
    ),
    PluginStoreItem(
      name: 'QQ 音乐',
      url: 'https://example.com/musicfree/qq.js',
      version: '1.0.8',
    ),
    PluginStoreItem(
      name: '咪咕音乐',
      url: 'https://example.com/musicfree/migu.js',
      version: '1.0.2',
    ),
  ];

  server.voicePlugins = const <VoicePluginInfo>[
    VoicePluginInfo(
      id: 'builtin-home-assistant',
      name: 'Home Assistant',
      version: '1.2.0',
      author: 'MiniHomeMusic',
      description: '通过 Home Assistant 控制家中的灯光、空调与情景。',
      help: VoicePluginHelp(
        intro: '支持查询与开关实体，也可以按别名控制设备。',
        sections: <VoicePluginHelpSection>[
          VoicePluginHelpSection(
            title: '示例口令',
            items: <String>['打开客厅灯', '关闭主卧空调', '查看客厅温度'],
          ),
        ],
      ),
      fileName: 'home-assistant.js',
      enabled: true,
      commands: <VoicePluginCommandInfo>[
        VoicePluginCommandInfo(
          id: 'turn_on',
          description: '打开指定设备',
          match: '打开{device}',
          examples: <String>['打开客厅灯'],
        ),
        VoicePluginCommandInfo(
          id: 'turn_off',
          description: '关闭指定设备',
          match: '关闭{device}',
          examples: <String>['关闭主卧空调'],
        ),
      ],
      variables: <PluginVariable>[
        PluginVariable(
          key: 'base_url',
          name: '服务地址',
          hint: 'Home Assistant 的访问地址',
          type: 'text',
          group: '连接',
        ),
        PluginVariable(
          key: 'token',
          name: '长期访问令牌',
          hint: '在 Home Assistant 个人资料中创建',
          type: 'password',
          group: '连接',
        ),
      ],
      variableValues: <String, String>{
        'base_url': 'http://192.168.1.8:8123',
        'token': 'eyJhbGciOiJIUzI1NiJ9.demo',
      },
      configActions: <String>['list_devices'],
      script: 'module.exports = { name: "Home Assistant" };',
      installedAt: '2026-12-18T09:00:00+08:00',
      updatedAt: '2026-12-27T09:00:00+08:00',
      builtin: true,
      builtinVersion: '1.2.0',
      latestVersion: '1.3.0',
      updateAvailable: true,
    ),
    VoicePluginInfo(
      id: 'vp-scene',
      name: '智能家居场景',
      version: '1.0.4',
      author: '社区',
      description: '一句口令执行多个设备动作，支持灯光与空调组合场景。',
      fileName: 'scene-plugin.js',
      enabled: true,
      commands: <VoicePluginCommandInfo>[
        VoicePluginCommandInfo(
          id: 'movie_mode',
          description: '进入观影模式',
          match: '观影模式',
          examples: <String>['打开观影模式'],
        ),
        VoicePluginCommandInfo(
          id: 'sleep_mode',
          description: '进入睡眠模式',
          match: '晚安',
          examples: <String>['晚安'],
        ),
      ],
      variables: <PluginVariable>[
        PluginVariable(
          key: 'scene_map',
          name: '场景映射',
          hint: 'JSON，键为口令场景名',
          type: 'text',
        ),
      ],
      variableValues: <String, String>{
        'scene_map': '{"观影模式":"关闭客厅灯"}',
      },
      configActions: <String>['list_devices'],
      script: 'module.exports = { name: "智能家居场景" };',
      installedAt: '2026-12-23T09:00:00+08:00',
      updatedAt: '2026-12-23T09:00:00+08:00',
    ),
  ];

  return server;
}

Map<String, Object> _richPreferences() {
  final now = DateTime.now().millisecondsSinceEpoch;
  final weatherCache = jsonEncode(<String, Object?>{
    'kind': 'partlyCloudy',
    'is_day': true,
    'location': '南京',
    'temperature': 22.0,
    'updated_at': now,
  });
  return <String, Object>{
    'mhm_ui_theme': 'liquid-glass',
    'mhm_weather_background': true,
    'mhm_weather_cache': weatherCache,
  };
}

Future<TestHarness> _createHarness(WidgetTester tester) async {
  final server = _richServer();
  final harness = (await tester.runAsync(
    () => TestHarness.create(
      server: server,
      extraPreferences: _richPreferences(),
    ),
  ))!;
  addTearDown(harness.disposeSync);
  final controller = harness.controller;
  await tester.runAsync(() async {
    for (final track in <Track>[
      ..._demoLocalTracks(),
      ..._demoSearchResults(),
    ]) {
      await controller.ensureCoverCached(track.cover);
    }
  });
  return harness;
}

Future<GlobalKey> _pumpDesktopApp(
  WidgetTester tester,
  TestHarness harness,
) async {
  await _setWindow(tester, const Size(1280, 800));
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MiniHomeMusicApp(
        controller: harness.controller,
        autoInitialize: false,
      ),
    ),
  );
  await _until(
    tester,
    () =>
        harness.controller.tracks.length == 12 &&
        !harness.controller.tracksLoading,
    description: 'rich demo tracks loaded',
  );
  await _settle(tester);
  return key;
}

Future<GlobalKey> _pumpMobileApp(
  WidgetTester tester,
  TestHarness harness,
) async {
  await _setWindow(tester, const Size(420, 840));
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MiniHomeMusicApp(
        controller: harness.controller,
        autoInitialize: false,
      ),
    ),
  );
  await _until(
    tester,
    () =>
        harness.controller.tracks.length == 12 &&
        !harness.controller.tracksLoading,
    description: 'rich demo tracks loaded (mobile)',
  );
  await _settle(tester);
  return key;
}

Future<void> _openAdminDesktop(WidgetTester tester) async {
  await tester.tap(find.byTooltip('后台管理'));
  await _until(
    tester,
    () =>
        find.text('智能音箱').evaluate().isNotEmpty &&
        find.text('已绑定小米账号').evaluate().isNotEmpty,
    description: 'admin binding tab shown',
  );
  await _settle(tester, iterations: 4);
}

Future<void> _selectAdminCategory(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).first);
  await tester.pump(const Duration(milliseconds: 150));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    final dir = Directory(_rawDir());
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
  });

  testWidgets('capture connect login and setup screens', (tester) async {
    final server = FakeServer();
    server.configured = true;
    server.authenticated = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final cacheDir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('mhm_doc_connect_'),
    ))!;
    final controller = AppController(
      apiClientFactory: server.client,
      sseClientFactory: server.sseClient,
      cacheClient: server.client(),
      audioEngineFactory: () async => FakeAudioEngine(),
      cacheDirectoryProvider: () async => cacheDir,
      logger: ClientLogService(),
      autoLoadWeather: false,
    );
    addTearDown(() {
      controller.dispose();
      server.closeSseSync();
      try {
        if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    await tester.runAsync(() async {
      await windowManager.ensureInitialized();
      await windowManager.setMinimumSize(const Size(360, 560));
      await windowManager.setSize(const Size(1280, 800));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await controller.initialize();
    });
    expect(controller.stage, AppStage.needServer);

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MiniHomeMusicApp(
          controller: controller,
          autoInitialize: false,
        ),
      ),
    );
    await _until(
      tester,
      () => find.text('连接服务器').evaluate().isNotEmpty,
      description: 'connect server form',
    );
    await _settle(tester, iterations: 4);

    await tester.enterText(find.byType(TextField).first, 'http://192.168.1.10:8090');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('连接服务器'));
    await _until(
      tester,
      () =>
          controller.stage == AppStage.needAuth &&
          find.text('登录 MiniHomeMusic').evaluate().isNotEmpty,
      description: 'login form shown',
    );
    await _settle(tester, iterations: 4);
    await _capture(tester, key, 'connect-login', 1.5);

    await tester.tap(find.text('更换服务器'));
    await _until(
      tester,
      () =>
          controller.stage == AppStage.needServer &&
          find.text('连接服务器').evaluate().isNotEmpty,
      description: 'back to server form',
    );
    server.configured = false;
    await tester.pump(const Duration(milliseconds: 150));
    await tester.enterText(find.byType(TextField).first, 'http://192.168.1.10:8090');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('连接服务器'));
    await _until(
      tester,
      () =>
          controller.stage == AppStage.needAuth &&
          find.text('创建管理员账号').evaluate().isNotEmpty,
      description: 'setup form shown',
    );
    await _settle(tester, iterations: 4);
    await _capture(tester, key, 'connect-setup', 1.5);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop library with AI theme playlists', (
    tester,
  ) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);
    final controller = harness.controller;

    await tester.tap(find.text('轻音乐').first);
    await _until(
      tester,
      () =>
          controller.selectedPlaylistId == 'folder:light' &&
          !controller.tracksLoading &&
          controller.tracks.length == 6,
      description: 'AI playlist 轻音乐 loaded',
    );
    await _settle(tester);
    await _capture(tester, key, 'desktop-library-ai', 1.5);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop new playlist dialog', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);
    final controller = harness.controller;

    await tester.tap(find.text('夜晚漫步').first);
    await _until(
      tester,
      () =>
          controller.selectedPlaylistId == 'folder:night' &&
          !controller.tracksLoading &&
          controller.tracks.length == 4,
      description: 'folder playlist 夜晚漫步 loaded',
    );
    await _settle(tester, iterations: 4);

    await tester.tap(find.byTooltip('更多操作'));
    await _until(
      tester,
      () => find.text('新建歌单').evaluate().isNotEmpty,
      description: 'library more menu opened',
    );
    await tester.tap(find.text('新建歌单'));
    await _until(
      tester,
      () =>
          find.byType(Dialog).evaluate().isNotEmpty &&
          find.text('新建文件夹歌单').evaluate().isNotEmpty,
      description: 'new playlist dialog opened',
    );
    await _settle(tester, iterations: 6);
    await _capture(tester, key, 'desktop-dialog-new-playlist', 1.5);

    await _dismissDialog(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop upload tracks dialog', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);
    final controller = harness.controller;

    await tester.tap(find.text('夜晚漫步').first);
    await _until(
      tester,
      () =>
          controller.selectedPlaylistId == 'folder:night' &&
          !controller.tracksLoading &&
          controller.tracks.length == 4,
      description: 'folder playlist 夜晚漫步 loaded',
    );
    await _settle(tester, iterations: 4);

    await tester.tap(find.byTooltip('更多操作'));
    await _until(
      tester,
      () => find.text('上传歌曲').evaluate().isNotEmpty,
      description: 'library more menu opened',
    );
    await tester.tap(find.text('上传歌曲'));
    await _until(
      tester,
      () =>
          find.byType(Dialog).evaluate().isNotEmpty &&
          find.text('目标歌单').evaluate().isNotEmpty &&
          find.text('选择歌曲文件').evaluate().isNotEmpty,
      description: 'upload dialog opened',
    );
    await _settle(tester, iterations: 6);
    await _capture(tester, key, 'desktop-dialog-upload', 1.5);

    await _dismissDialog(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop local settings cache panel', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);
    final controller = harness.controller;

    await tester.tap(find.text('夜晚漫步').first);
    await _until(
      tester,
      () =>
          controller.selectedPlaylistId == 'folder:night' &&
          !controller.tracksLoading &&
          controller.tracks.length == 4,
      description: 'folder playlist 夜晚漫步 loaded',
    );
    await _settle(tester, iterations: 4);

    await tester.tap(find.text('晚风').first);
    await _until(
      tester,
      () =>
          controller.player.playing &&
          controller.player.track?.title == '晚风' &&
          controller.isTrackCached(controller.player.track!) &&
          !controller.isPreparingCurrent,
      description: 'first track cached',
    );
    await tester.tap(find.text('星河入梦').first);
    await _until(
      tester,
      () =>
          controller.player.playing &&
          controller.player.track?.title == '星河入梦' &&
          controller.isTrackCached(controller.player.track!) &&
          !controller.isPreparingCurrent,
      description: 'second track cached',
    );
    await _settle(tester, iterations: 4);

    await tester.tap(find.byTooltip('本地设置'));
    await _until(
      tester,
      () =>
          find.text('本机缓存').evaluate().isNotEmpty &&
          find.textContaining('首已缓存').evaluate().isNotEmpty,
      description: 'local settings cache card shown',
    );
    await _scrollTo(tester, find.text('本机缓存'));
    await _settle(tester, iterations: 5);
    await _capture(tester, key, 'desktop-local-settings-cache', 1.5);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop admin binding tab', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);

    await _openAdminDesktop(tester);
    expect(find.text('账号绑定'), findsOneWidget);
    await _settle(tester, iterations: 5);
    await _capture(tester, key, 'desktop-admin-binding', 1.5);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop admin library tab', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);

    await _openAdminDesktop(tester);
    await _selectAdminCategory(tester, '本地曲库');
    await _until(
      tester,
      () =>
          find.text('保存曲库设置').evaluate().isNotEmpty &&
          find.text('夜晚漫步').evaluate().isNotEmpty &&
          find.textContaining('另有 2 个 AI 推荐主题歌单').evaluate().isNotEmpty,
      description: 'admin library tab loaded',
    );
    await _settle(tester, iterations: 4);
    await _capture(tester, key, 'desktop-admin-library', 1.5);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop admin plugins tab', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);

    await _openAdminDesktop(tester);
    await _selectAdminCategory(tester, '下载插件');
    await _until(
      tester,
      () =>
          find.text('MusicFree 下载插件').evaluate().isNotEmpty &&
          find.text('网易云音乐').evaluate().isNotEmpty &&
          find.text('QQ 音乐').evaluate().isNotEmpty,
      description: 'admin plugins tab loaded',
    );
    await _settle(tester, iterations: 4);
    await _scrollTo(tester, find.text('网易云音乐').first, alignment: 0.3);
    await _settle(tester, iterations: 4);
    await _capture(tester, key, 'desktop-admin-plugins', 1.5);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop admin voice tab', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);

    await _openAdminDesktop(tester);
    await _selectAdminCategory(tester, '语音插件');
    await _until(
      tester,
      () =>
          find.text('已安装语音插件').evaluate().isNotEmpty &&
          find.text('Home Assistant').evaluate().isNotEmpty &&
          find.text('智能家居场景').evaluate().isNotEmpty,
      description: 'admin voice tab loaded',
    );
    await _settle(tester, iterations: 4);
    await _scrollTo(tester, find.text('Home Assistant'), alignment: 0.3);
    await _settle(tester, iterations: 4);
    await _capture(tester, key, 'desktop-admin-voice', 1.5);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop admin AI tab and theme dialog', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);

    await _openAdminDesktop(tester);
    await _selectAdminCategory(tester, 'AI 推荐');
    await _until(
      tester,
      () =>
          find.text('AI 推荐主题').evaluate().isNotEmpty &&
          find.text('#1 轻音乐').evaluate().isNotEmpty &&
          find.text('新增主题').evaluate().isNotEmpty,
      description: 'admin AI tab loaded with theme cards',
    );
    await _settle(tester, iterations: 4);
    await _scrollTo(tester, find.text('#1 轻音乐'), alignment: 0.22);
    await _settle(tester, iterations: 4);
    await _capture(tester, key, 'desktop-admin-ai', 1.5);

    await _tapVisible(tester, find.text('新增主题'));
    await _until(
      tester,
      () =>
          find.byType(Dialog).evaluate().isNotEmpty &&
          find.text('新增 AI 推荐主题').evaluate().isNotEmpty,
      description: 'AI theme dialog opened',
    );
    await _settle(tester, iterations: 6);
    await _capture(tester, key, 'desktop-admin-ai-theme-dialog', 1.5);

    await _dismissDialog(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop admin logs tab', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);

    await _openAdminDesktop(tester);
    await _selectAdminCategory(tester, '系统日志');
    await _until(
      tester,
      () =>
          find.text('审计日志列表').evaluate().isNotEmpty &&
          find.text('登录成功：admin').evaluate().isNotEmpty,
      description: 'admin logs loaded',
    );
    await _settle(tester, iterations: 4);
    await _scrollTo(tester, find.text('登录成功：admin'), alignment: 0.35);
    await _settle(tester, iterations: 4);
    await _capture(tester, key, 'desktop-admin-logs', 1.5);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture desktop admin maintenance tab', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpDesktopApp(tester, harness);

    await _openAdminDesktop(tester);
    await _selectAdminCategory(tester, '访问与维护');
    await _until(
      tester,
      () =>
          find.text('访问账号与安全').evaluate().isNotEmpty &&
          find.text('192.168.1.20').evaluate().isNotEmpty,
      description: 'admin maintenance sessions loaded',
    );
    await _settle(tester, iterations: 4);
    await _tapVisible(tester, find.text('检查更新'));
    await _until(
      tester,
      () => find.textContaining('发现新版本 v1.0.40').evaluate().isNotEmpty,
      description: 'update check result shown',
    );
    await _settle(tester, iterations: 4);
    await _scrollTo(
      tester,
      find.textContaining('发现新版本 v1.0.40'),
      alignment: 0.4,
    );
    await _settle(tester, iterations: 4);
    await _capture(tester, key, 'desktop-admin-maintenance', 1.5);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture mobile search results', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpMobileApp(tester, harness);
    final controller = harness.controller;

    await tester.tap(find.text('搜歌').first);
    await _until(
      tester,
      () => find.text('全部来源').evaluate().isNotEmpty,
      description: 'mobile search tab shown',
    );
    await _settle(tester, iterations: 4);
    final searchField = find
        .descendant(
          of: find.byType(SearchView),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(searchField, '晚风');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.widgetWithText(FilledButton, '搜索'));
    await _until(
      tester,
      () =>
          !controller.searching &&
          controller.searchResults.isNotEmpty &&
          find.text('晚风 (Live)').evaluate().isNotEmpty,
      description: 'mobile search results loaded',
    );
    await _settle(tester);
    await _capture(tester, key, 'mobile-search-results', 2.0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture mobile playlist drawer', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpMobileApp(tester, harness);

    await tester.tap(find.byTooltip('选择歌单'));
    await _until(
      tester,
      () =>
          find.text('选择歌单').evaluate().isNotEmpty &&
          find.text('轻音乐').evaluate().isNotEmpty &&
          find.text('本地文件夹歌单').evaluate().isNotEmpty,
      description: 'mobile playlist drawer opened',
    );
    await _settle(tester, iterations: 5);
    await _capture(tester, key, 'mobile-playlist-drawer', 2.0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture mobile admin page', (tester) async {
    final harness = await _createHarness(tester);
    final key = await _pumpMobileApp(tester, harness);

    await tester.tap(find.byTooltip('菜单'));
    await _until(
      tester,
      () => find.text('后台管理').evaluate().isNotEmpty,
      description: 'mobile overflow menu opened',
    );
    await tester.pump(const Duration(milliseconds: 450));
    await _settle(tester, iterations: 2);
    await tester.tap(find.text('后台管理').last);
    await tester.pump(const Duration(milliseconds: 200));
    await _until(
      tester,
      () =>
          find.text('账号绑定').evaluate().isNotEmpty &&
          find.text('智能音箱').evaluate().isNotEmpty,
      description: 'mobile admin page shown',
    );
    await _settle(tester, iterations: 5);
    await _capture(tester, key, 'mobile-admin', 2.0);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
