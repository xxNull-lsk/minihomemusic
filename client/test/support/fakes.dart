import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:minihomemusic_client/models/admin_models.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/services/audio_engine.dart';
import 'package:minihomemusic_client/services/background_playback.dart';
import 'package:minihomemusic_client/services/client_log.dart';
import 'package:minihomemusic_client/services/weather_background.dart';
import 'package:minihomemusic_client/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'fake_admin.dart';

class RecordedRequest {
  RecordedRequest(this.method, this.uri, this.headers, this.body);

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String body;

  Map<String, dynamic> get json {
    if (body.isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(body);
    return decoded is Map ? asJsonMap(decoded) : <String, dynamic>{};
  }
}

Track makeLocalTrack(String id, String title, {double duration = 200}) {
  return Track(
    id: id,
    type: 'local',
    title: title,
    artist: '测试歌手',
    album: '测试专辑',
    duration: duration,
    streamUrl: '/api/stream/local?id=$id',
    playlistId: 'all',
    playlistName: '全部歌曲',
    filename: '$title.mp3',
  );
}

Track makeOnlineTrack(
  String id,
  String title, {
  String source = 'netease',
  String cover = '',
}) {
  return Track(
    id: id,
    type: 'online',
    source: source,
    remoteId: id.split(':').last,
    provider: '网易云',
    title: title,
    artist: '在线歌手',
    album: '在线专辑',
    duration: 180,
    cover: cover,
    streamUrl:
        '/api/stream/online?source=${source == 'netease' ? 'netease' : 'netease'}&id=${id.split(':').last}',
  );
}

List<AuditLogEntry> _defaultAuditEntries() {
  return const <AuditLogEntry>[
    AuditLogEntry(
      id: 'audit-1',
      time: '2026-12-28T10:00:00+08:00',
      type: 'auth',
      action: 'login',
      status: 'success',
      message: '登录成功：admin',
      actor: 'admin',
      ip: '192.168.1.10',
      meta: <String, dynamic>{'user_agent': 'test'},
    ),
    AuditLogEntry(
      id: 'audit-2',
      time: '2026-12-28T10:01:00+08:00',
      type: 'playback',
      action: 'play',
      status: 'success',
      message: '播放歌曲：晚风测试',
      actor: 'admin',
      ip: '192.168.1.10',
    ),
    AuditLogEntry(
      id: 'audit-3',
      time: '2026-12-28T10:02:00+08:00',
      type: 'voice',
      action: 'voice_command',
      status: 'unmatched',
      message: '未匹配语音指令：测试口令',
      actor: 'speaker',
      ip: '192.168.1.20',
    ),
  ];
}

PluginInfo _copyPlugin(
  PluginInfo p, {
  String? name,
  bool? enabled,
  String? version,
  String? description,
  String? author,
  String? url,
  String? uploadName,
  List<String>? methods,
  List<PluginVariable>? variables,
  Map<String, String>? variableValues,
  String? error,
}) {
  return PluginInfo(
    id: p.id,
    name: name ?? p.name,
    enabled: enabled ?? p.enabled,
    platform: p.platform,
    version: version ?? p.version,
    author: author ?? p.author,
    description: description ?? p.description,
    url: url ?? p.url,
    uploadName: uploadName ?? p.uploadName,
    methods: methods ?? p.methods,
    supportedSearchTypes: p.supportedSearchTypes,
    variables: variables ?? p.variables,
    variableValues: variableValues ?? p.variableValues,
    error: error ?? p.error,
    installedAt: p.installedAt,
    updatedAt: p.updatedAt,
  );
}

VoicePluginInfo _copyVoicePlugin(
  VoicePluginInfo p, {
  String? name,
  String? version,
  String? description,
  String? author,
  String? fileName,
  bool? enabled,
  List<VoicePluginCommandInfo>? commands,
  List<PluginVariable>? variables,
  Map<String, String>? variableValues,
  List<String>? configActions,
  String? script,
  String? error,
  bool? builtin,
  String? builtinVersion,
  String? latestVersion,
  bool? updateAvailable,
  String? updateCheckUrl,
}) {
  return VoicePluginInfo(
    id: p.id,
    name: name ?? p.name,
    version: version ?? p.version,
    author: author ?? p.author,
    description: description ?? p.description,
    help: p.help,
    fileName: fileName ?? p.fileName,
    enabled: enabled ?? p.enabled,
    commands: commands ?? p.commands,
    variables: variables ?? p.variables,
    variableValues: variableValues ?? p.variableValues,
    configActions: configActions ?? p.configActions,
    script: script ?? p.script,
    error: error ?? p.error,
    installedAt: p.installedAt,
    updatedAt: p.updatedAt,
    builtin: builtin ?? p.builtin,
    builtinVersion: builtinVersion ?? p.builtinVersion,
    latestVersion: latestVersion ?? p.latestVersion,
    updateAvailable: updateAvailable ?? p.updateAvailable,
    updateCheckUrl: updateCheckUrl ?? p.updateCheckUrl,
  );
}

class FakeServer {
  FakeServer({
    List<Track>? tracks,
    List<Track>? favorites,
    List<Track>? searchResults,
    List<Device>? devices,
  }) : tracks =
           tracks ??
           <Track>[
             makeLocalTrack('local:a', '晚风'),
             makeLocalTrack('local:b', '星河'),
           ],
       favorites = favorites ?? <Track>[],
       searchResults =
           searchResults ??
           <Track>[makeOnlineTrack('online:netease:1001', '夜色')],
       devices =
           devices ??
           <Device>[
             const Device(
               did: 'did-1',
               deviceId: 'dev-1',
               name: '客厅音箱',
               online: true,
             ),
           ];

  static const String cookieValue = 'test-session-cookie';
  static const String csrfValue = 'test-csrf-token';

  bool configured = true;
  bool authenticated = true;
  bool lan = true;
  bool bound = true;
  bool enforceCsrf = true;
  String csrf = csrfValue;
  bool streamUnauthorized = false;
  bool offline = false;
  bool localMode = false;
  bool serverUpdateSupported = true;
  Completer<void>? bootstrapGate;
  int coverFetches = 0;
  final Map<String, Uint8List> coverOverrides = <String, Uint8List>{};
  final Map<String, int> streamErrors = <String, int>{};
  static final Uint8List defaultCoverBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );

  List<Track> tracks;
  List<Track> favorites;
  List<Track> searchResults;
  List<Device> devices;
  List<PluginInfo> plugins = <PluginInfo>[];
  String searchWarnings = '';
  String lyricsText = '';
  final Map<String, String> savedLyrics = <String, String>{};
  final Map<String, String> previewLyrics = <String, String>{};
  final Map<String, String> previewLyricsErrors = <String, String>{};
  int previewLyricsCalls = 0;
  final List<Map<String, String>> previewLyricsRequests =
      <Map<String, String>>[];
  int lyricsDownloadCalls = 0;
  final List<Map<String, String>> lyricsDownloadRequests =
      <Map<String, String>>[];
  int coverUpdateCalls = 0;
  String? coverUpdateError;
  int autoMetadataCalls = 0;
  final Map<String, String> autoMetadataCover = <String, String>{};
  final Map<String, String> autoMetadataLyrics = <String, String>{};
  List<String> autoMetadataErrors = <String>[];
  String username = 'admin';
  String webPassword = 'password123';
  int loginCalls = 0;
  int autoNextCalls = 0;
  int totalNextCalls = 0;
  int totalPrevCalls = 0;

  // --- System admin state ---------------------------------------------------
  List<AuditLogEntry> auditEntries = _defaultAuditEntries();
  List<AuditArchiveInfo> auditArchives = <AuditArchiveInfo>[];
  List<AuditLogEntry> archivedEntries = <AuditLogEntry>[];
  int rawLogCalls = 0;
  int rawLogLinkCalls = 0;
  int auditExportCalls = 0;
  int archiveCreateCalls = 0;
  int archiveDownloadCalls = 0;

  List<PluginStoreItem> pluginStoreItems = <PluginStoreItem>[
    const PluginStoreItem(
      name: '示例插件',
      url: 'https://example.com/demo-plugin.js',
      version: '1.0.0',
    ),
  ];
  int pluginInstallCalls = 0;
  int pluginUploadCalls = 0;
  int pluginReorderCalls = 0;
  List<String>? lastPluginReorderIds;
  Map<String, String>? lastPluginVariables;

  // --- Library management / AI recommendations -----------------------------
  List<Playlist>? playlistOverrides;
  List<LocalFolderInfo>? folderOverrides;
  final Map<String, String> trackFolderAssignments = <String, String>{};
  int _customFolderSeq = 0;
  int _copyTrackSeq = 0;
  int folderCreateCalls = 0;
  int folderRenameCalls = 0;
  int folderDeleteCalls = 0;
  int trackMoveCalls = 0;
  int trackCopyCalls = 0;
  int trackDeleteCalls = 0;
  int trackUploadCalls = 0;
  String? lastTrackUploadFilename;
  Map<String, String>? lastTrackUploadFields;
  List<String> uploadedFilenames = <String>[];
  String? trackUploadError;
  int smartRecommendCalls = 0;
  String? lastSmartRecommendThemeId;
  Map<String, dynamic>? smartRecommendResult;
  int aiTestCalls = 0;
  Map<String, dynamic>? lastAiTestPayload;
  String? aiTestError;
  Map<String, dynamic>? lastSettingsPatch;

  List<VoicePluginInfo> voicePlugins = <VoicePluginInfo>[];
  List<VoicePluginMissingBuiltin> missingVoiceBuiltins =
      <VoicePluginMissingBuiltin>[];
  Map<String, dynamic> sharedVoiceConfig = <String, dynamic>{
    'groups': <dynamic>[],
    'scenes': <dynamic>[],
  };
  int voiceSaveCalls = 0;
  int voiceUploadCalls = 0;
  int voiceTestCalls = 0;
  int voiceSharedSaveCalls = 0;
  Map<String, String>? lastVoiceVariables;
  String? lastVoiceTestQuery;
  String? lastVoiceTestId;
  VoicePluginTestResponse voiceTestResult = const VoicePluginTestResponse(
    matched: true,
    pluginId: 'vp-test',
    pluginName: '示例语音插件',
    commandId: 'greet',
    result: '你好，语音插件已执行',
  );
  List<VoicePluginDevice> voiceDevices = const <VoicePluginDevice>[
    VoicePluginDevice(
      entityId: 'light.living_room',
      name: '客厅灯',
      domain: 'light',
      state: 'off',
    ),
    VoicePluginDevice(
      entityId: 'climate.bedroom',
      name: '主卧空调',
      domain: 'climate',
      state: 'cool',
    ),
  ];

  List<Map<String, dynamic>> updateStatusSequence = <Map<String, dynamic>>[];
  int updateStatusIndex = 0;
  int updateCheckCalls = 0;
  int updateApplyCalls = 0;
  int updateUploadCalls = 0;
  int changelogCalls = 0;
  String lastUploadFilename = '';
  Map<String, String> lastUploadFields = <String, String>{};
  List<String> updateUploadFiles = <String>[];
  UpdateCheckResponse updateCheckResponse = const UpdateCheckResponse(
    currentVersion: '1.0.36-test',
    latestVersion: '1.0.40',
    updateAvailable: true,
    platform: 'linux-amd64',
    release: UpdateRelease(
      version: '1.0.40',
      tagName: 'v1.0.40',
      name: 'MiniHomeMusic v1.0.40',
      notes: '## 更新内容\n- 新增系统管理客户端\n- 修复若干问题',
      pageUrl: 'https://example.com/releases/v1.0.40',
      publishedAt: '2026-12-27T10:00:00Z',
      assets: <UpdateAsset>[
        UpdateAsset(
          name: 'minihomemusic-v1.0.40-linux-amd64',
          url: 'https://example.com/download/linux-amd64',
          size: 1024,
          sha256: 'abc123',
        ),
      ],
    ),
    asset: UpdateAsset(
      name: 'minihomemusic-v1.0.40-linux-amd64',
      url: 'https://example.com/download/linux-amd64',
      size: 1024,
      sha256: 'abc123',
    ),
  );
  ChangelogResponse changelogResponse = const ChangelogResponse(
    found: true,
    content: '# 更新记录\n## v1.0.36-test\n- 支持后台系统管理\n- 完善本地缓存',
    path: '/app/update.md',
    updatedAt: '2026-12-28T09:00:00+08:00',
  );

  int deviceRefreshCalls = 0;
  int qrStartCalls = 0;
  int qrStatusCalls = 0;
  int qrPollCount = 0;
  int qrPendingPolls = 0;
  String qrOutcome = 'authenticated';
  int ttsCalls = 0;
  String? lastTtsDid;
  String? deviceRefreshError;
  bool settingsFail = false;
  String? settingsError;
  int settingsPutCalls = 0;
  int sessionsRevokeCalls = 0;
  int accountUpdateCalls = 0;
  String? lastAccountUpdateUsername;
  int logoutAllCalls = 0;

  List<Map<String, dynamic>> authSessions = <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 'session-current',
      'current': true,
      'created_at': '2026-12-28T09:00:00+08:00',
      'last_seen_at': '2026-12-28T10:00:00+08:00',
      'expires_at': '2027-01-04T09:00:00+08:00',
      'ip': '127.0.0.1',
      'user_agent': 'MiniHomeMusicClient/1.0 (Linux)',
    },
    <String, dynamic>{
      'id': 'session-other',
      'current': false,
      'created_at': '2026-12-27T09:00:00+08:00',
      'last_seen_at': '2026-12-27T10:00:00+08:00',
      'expires_at': '2027-01-03T09:00:00+08:00',
      'ip': '192.168.1.20',
      'user_agent': 'Mozilla/5.0 Firefox',
    },
  ];
  String healthVersion = '1.0.36-test';

  PlayerState player = const PlayerState(
    target: OutputTarget.local,
    playing: false,
    track: null,
    queue: <Track>[],
    index: 0,
    mode: PlayMode.sequence,
    volume: 70,
    position: 0,
    duration: 0,
    playToken: 0,
    updatedAt: '',
  );

  Settings settings = const Settings(
    hostname: 'http://192.168.1.10:8090',
    musicPath: '/music',
    deviceDid: 'did-1',
    playlistStartMode: 'first',
    playlistPlayMode: 'repeat_all',
  );

  final Uint8List defaultAudio = Uint8List.fromList(
    List<int>.generate(4096, (index) => index % 251),
  );
  final Map<String, Uint8List> audioOverrides = <String, Uint8List>{};

  final List<RecordedRequest> requests = <RecordedRequest>[];
  final List<String> streamRequests = <String>[];
  final Map<String, int> streamHits = <String, int>{};
  final List<StreamController<List<int>>> _sseControllers =
      <StreamController<List<int>>>[];
  int sseConnections = 0;

  List<Playlist> get playlists => playlistOverrides ?? _basePlaylists();

  List<Playlist> _basePlaylists() => <Playlist>[
    Playlist(id: 'all', name: '全部歌曲', kind: 'system', count: tracks.length),
    Playlist(
      id: 'favorites',
      name: '我的收藏',
      kind: 'favorites',
      count: favorites.length,
    ),
    Playlist(
      id: 'folder:test',
      name: '测试歌单',
      kind: 'folder',
      count: tracks.where((track) => track.id != 'local:b').length,
    ),
  ];

  List<LocalFolderInfo> get libraryFolderInfos =>
      folderOverrides ??
      <LocalFolderInfo>[
        LocalFolderInfo(
          id: 'folder:test',
          name: '测试歌单',
          trackCount: tracks.where((track) => track.id != 'local:b').length,
          totalSize: 4096,
          totalDuration: 400,
          createdAt: '2026-12-28T09:00:00+08:00',
        ),
      ];

  void ensurePlaylistState() {
    playlistOverrides ??= List<Playlist>.from(_basePlaylists());
    folderOverrides ??= List<LocalFolderInfo>.from(libraryFolderInfos);
  }

  int folderTrackCount(String playlistId) {
    return tracks.where((track) {
      final assigned = trackFolderAssignments[track.id];
      if (assigned != null) return assigned == playlistId;
      if (playlistId == 'folder:test') return track.id != 'local:b';
      return false;
    }).length;
  }

  void refreshPlaylistCounts() {
    if (playlistOverrides == null) return;
    playlistOverrides = playlistOverrides!
        .map(
          (playlist) => playlist.kind == 'folder'
              ? Playlist(
                  id: playlist.id,
                  name: playlist.name,
                  kind: playlist.kind,
                  count: folderTrackCount(playlist.id),
                )
              : playlist,
        )
        .toList(growable: false);
  }

  List<RecordedRequest> requestsTo(String method, String path) {
    return requests
        .where(
          (request) => request.method == method && request.uri.path == path,
        )
        .toList(growable: false);
  }

  Map<String, dynamic> _statusJson() => <String, dynamic>{
    'configured': configured,
    'authenticated': authenticated,
    'username': authenticated ? username : '',
    'lan': lan,
    'csrf_token': authenticated ? csrf : '',
    if (authenticated)
      'expires_at': DateTime.now()
          .add(const Duration(days: 7))
          .toIso8601String(),
  };

  Map<String, dynamic> authStatusJson() => _statusJson();

  List<Map<String, dynamic>> _devicesListJson() {
    if (!lan) return <Map<String, dynamic>>[];
    return devices
        .map(
          (device) => <String, dynamic>{
            'did': device.did,
            'device_id': device.deviceId,
            'name': device.name,
            'online': device.online,
            if (device.hardware != null) 'hardware': device.hardware,
          },
        )
        .toList(growable: false);
  }

  Map<String, dynamic> devicesJson() => <String, dynamic>{
    'devices': _devicesListJson(),
    'selected_did': lan && devices.isNotEmpty ? devices.first.did : '',
  };

  Map<String, dynamic> libraryJson() => <String, dynamic>{
    'status': <String, dynamic>{
      'scanning': false,
      'tracks': tracks.length,
      'last_scan': DateTime.now().toIso8601String(),
    },
    'playlists': playlists
        .map(
          (playlist) => <String, dynamic>{
            'id': playlist.id,
            'name': playlist.name,
            'kind': playlist.kind,
            'count': playlist.count,
          },
        )
        .toList(growable: false),
  };

  Map<String, dynamic> playerJson() => <String, dynamic>{
    'target': player.target.wireName,
    if (player.deviceDid != null) 'device_did': player.deviceDid,
    'playing': player.playing,
    'track': player.track?.toJson(),
    'queue': player.queue
        .map((track) => track.toJson())
        .toList(growable: false),
    'index': player.index,
    'mode': player.mode.wireName,
    'volume': player.volume,
    'position': player.position,
    'duration': player.duration,
    'play_token': player.playToken,
    'updated_at': DateTime.now().toIso8601String(),
  };

  Map<String, dynamic> settingsJson() => <String, dynamic>{
    'account': settings.account,
    'password_set': settings.passwordSet,
    'cookie_set': settings.cookieSet,
    'hostname': settings.hostname,
    'port': 8090,
    'music_path': settings.musicPath,
    'device_did': settings.deviceDid,
    'proxy': settings.proxy,
    'exclude_dirs': settings.excludeDirs,
    'online_source': settings.onlineSource,
    'plugin_list_url': settings.pluginListUrl,
    'upgrade_url': settings.upgradeUrl,
    'voice_enabled': settings.voiceEnabled,
    'voice_plugin_auto_upgrade': settings.voicePluginAutoUpgrade,
    'fade_enabled': settings.fadeEnabled,
    'playlist_start_mode': settings.playlistStartMode,
    'playlist_play_mode': settings.playlistPlayMode,
    'ai_select_enabled': settings.aiSelectEnabled,
    'ai_api_url': settings.aiApiUrl,
    'ai_api_key_set': settings.aiApiKeySet,
    'ai_model': settings.aiModel,
    'ai_recommend_themes': settings.aiRecommendThemes
        .map((theme) => theme.toJson())
        .toList(growable: false),
    'log_archive_enabled': settings.logArchiveEnabled,
    'log_archive_interval_days': settings.logArchiveIntervalDays,
    'log_archive_last_run': settings.logArchiveLastRun,
  };

  Map<String, dynamic> systemJson() => <String, dynamic>{
    'version': '1.0.36-test',
    'port': 8090,
    'bind': '0.0.0.0',
    'config_path': '/conf/setting.json',
    'music_path': settings.musicPath,
    'lan_urls': <String>['http://192.168.1.10:8090'],
    'started_at': DateTime.now().toIso8601String(),
    'uptime_seconds': 12,
    'local_mode': localMode,
    'update_supported': serverUpdateSupported,
  };

  Map<String, dynamic> settingsEnvelopeJson() => <String, dynamic>{
    'settings': settingsJson(),
    'system': systemJson(),
    'bound': bound,
  };

  Map<String, dynamic> bootstrapJson() => <String, dynamic>{
    'version': healthVersion,
    'bound': bound,
    'binding_prompt_seen': true,
    'access': <String, dynamic>{'lan': lan},
    'settings': settingsJson(),
    'system': systemJson(),
    'devices': devicesJson(),
    'library': libraryJson(),
    'favorites': favorites
        .map((track) => track.toJson())
        .toList(growable: false),
    'player': playerJson(),
    'local_mode': localMode,
    'capabilities': <String, dynamic>{
      'online_sources': <String>['netease'],
      'local_mode': localMode,
      'server_update': serverUpdateSupported,
    },
  };

  Map<String, dynamic> pluginJson(PluginInfo plugin) => <String, dynamic>{
    'id': plugin.id,
    'name': plugin.name,
    'platform': plugin.platform,
    'version': plugin.version,
    'author': plugin.author,
    'description': plugin.description,
    'url': plugin.url,
    'upload_name': plugin.uploadName,
    'enabled': plugin.enabled,
    'methods': plugin.methods,
    'supported_search_types': plugin.supportedSearchTypes,
    'variables': plugin.variables
        .map(
          (variable) => <String, dynamic>{
            'key': variable.key,
            if (variable.name != null) 'name': variable.name,
            if (variable.hint != null) 'hint': variable.hint,
            if (variable.type != null) 'type': variable.type,
          },
        )
        .toList(growable: false),
    'variable_values': plugin.variableValues,
    'error': plugin.error,
    'installed_at': plugin.installedAt,
    'updated_at': plugin.updatedAt,
  };

  Map<String, dynamic> voicePluginJson(VoicePluginInfo plugin) =>
      <String, dynamic>{
        'id': plugin.id,
        'name': plugin.name,
        'version': plugin.version,
        'author': plugin.author,
        'description': plugin.description,
        if (plugin.help != null)
          'help': <String, dynamic>{
            'intro': plugin.help!.intro,
            'sections': plugin.help!.sections
                .map(
                  (section) => <String, dynamic>{
                    'title': section.title,
                    'items': section.items,
                  },
                )
                .toList(growable: false),
          },
        'file_name': plugin.fileName,
        'enabled': plugin.enabled,
        'commands': plugin.commands
            .map(
              (command) => <String, dynamic>{
                'id': command.id,
                'description': command.description,
                'match': command.match,
                'examples': command.examples,
              },
            )
            .toList(growable: false),
        'variables': plugin.variables
            .map(
              (variable) => <String, dynamic>{
                'key': variable.key,
                if (variable.name != null) 'name': variable.name,
                if (variable.hint != null) 'hint': variable.hint,
                if (variable.type != null) 'type': variable.type,
                if (variable.group != null) 'group': variable.group,
              },
            )
            .toList(growable: false),
        'variable_values': plugin.variableValues,
        'config_actions': plugin.configActions,
        'script': plugin.script,
        'error': plugin.error,
        'installed_at': plugin.installedAt,
        'updated_at': plugin.updatedAt,
        'builtin': plugin.builtin,
        'builtin_version': plugin.builtinVersion,
        'latest_version': plugin.latestVersion,
        'update_available': plugin.updateAvailable,
        'update_check_url': plugin.updateCheckUrl,
      };

  Map<String, dynamic> auditEntryJson(AuditLogEntry entry) => <String, dynamic>{
    'id': entry.id,
    'time': entry.time,
    'type': entry.type,
    'action': entry.action,
    'status': entry.status,
    'message': entry.message,
    'actor': entry.actor,
    'ip': entry.ip,
    if (entry.archiveId.isNotEmpty) 'archive_id': entry.archiveId,
    if (entry.meta != null) 'meta': entry.meta,
  };

  Map<String, dynamic> archiveJson(AuditArchiveInfo archive) =>
      <String, dynamic>{
        'id': archive.id,
        'file_name': archive.fileName,
        'created_at': archive.createdAt,
        'entry_count': archive.entryCount,
        'first_entry_at': archive.firstEntryAt,
        'last_entry_at': archive.lastEntryAt,
        'size_bytes': archive.sizeBytes,
        'trigger': archive.trigger,
      };

  Map<String, dynamic> updateCheckJson() {
    final c = updateCheckResponse;
    Map<String, dynamic> releaseJson(UpdateRelease release) =>
        <String, dynamic>{
          'version': release.version,
          'tag_name': release.tagName,
          'name': release.name,
          'notes': release.notes,
          'page_url': release.pageUrl,
          'published_at': release.publishedAt,
          'assets': release.assets
              .map(
                (asset) => <String, dynamic>{
                  'name': asset.name,
                  'url': asset.url,
                  'size': asset.size,
                  'sha256': asset.sha256,
                },
              )
              .toList(growable: false),
        };
    return <String, dynamic>{
      'current_version': c.currentVersion,
      'latest_version': c.latestVersion,
      'update_available': c.updateAvailable,
      'release': releaseJson(c.release),
      if (c.currentRelease != null)
        'current_release': releaseJson(c.currentRelease!),
      if (c.currentNotes.isNotEmpty) 'current_notes': c.currentNotes,
      if (c.platform.isNotEmpty) 'platform': c.platform,
      if (c.asset != null)
        'asset': <String, dynamic>{
          'name': c.asset!.name,
          'url': c.asset!.url,
          'size': c.asset!.size,
          'sha256': c.asset!.sha256,
        },
    };
  }

  Map<String, dynamic> updateStatusJson(
    UpdateStatusResponse status,
  ) => <String, dynamic>{
    'state': status.state,
    'current_version': status.currentVersion,
    if (status.latestVersion.isNotEmpty) 'latest_version': status.latestVersion,
    if (status.updateAvailable != null)
      'update_available': status.updateAvailable,
    if (status.release != null)
      'release': <String, dynamic>{
        'version': status.release!.version,
        'tag_name': status.release!.tagName,
        'name': status.release!.name,
        'notes': status.release!.notes,
        'page_url': status.release!.pageUrl,
        'published_at': status.release!.publishedAt,
        'assets': <dynamic>[],
      },
    if (status.downloaded > 0) 'downloaded': status.downloaded,
    if (status.total > 0) 'total': status.total,
    if (status.percent > 0) 'percent': status.percent,
    if (status.message.isNotEmpty) 'message': status.message,
    if (status.error.isNotEmpty) 'error': status.error,
    if (status.updatedAt.isNotEmpty) 'updated_at': status.updatedAt,
  };

  String _sseFrame(String event, Map<String, dynamic> payload) {
    return 'event: $event\ndata: ${jsonEncode(payload)}\n\n';
  }

  void broadcastSse(String event, Map<String, dynamic> payload) {
    final frame = utf8.encode(_sseFrame(event, payload));
    for (final controller in List<StreamController<List<int>>>.from(
      _sseControllers,
    )) {
      if (!controller.isClosed) controller.add(frame);
    }
  }

  void closeSseSync() {
    for (final controller in List<StreamController<List<int>>>.from(
      _sseControllers,
    )) {
      if (!controller.isClosed) {
        controller.close();
      }
    }
    _sseControllers.clear();
  }

  Future<void> closeSse() async {
    final controllers = List<StreamController<List<int>>>.from(_sseControllers);
    _sseControllers.clear();
    for (final controller in controllers) {
      if (!controller.isClosed) {
        try {
          await controller.close();
        } catch (_) {}
      }
    }
  }

  MockClient client() => MockClient(_handle);

  MockClient sseClient() => MockClient.streaming((request, bodyStream) async {
    requests.add(
      RecordedRequest(
        request.method,
        request.url,
        _normalizedHeaders(request.headers),
        '',
      ),
    );
    if (!authenticated) {
      return http.StreamedResponse(
        Stream<List<int>>.value(
          utf8.encode('{"error":"未登录","code":"unauthorized"}'),
        ),
        401,
        headers: <String, String>{'content-type': 'application/json'},
      );
    }
    sseConnections += 1;
    late StreamController<List<int>> controller;
    controller = StreamController<List<int>>(
      onListen: () {
        scheduleMicrotask(() {
          if (controller.isClosed) return;
          controller.add(utf8.encode(_sseFrame('player', playerJson())));
          controller.add(utf8.encode(_sseFrame('library', libraryJson())));
          if (lan) {
            controller.add(utf8.encode(_sseFrame('devices', devicesJson())));
          }
        });
      },
      onCancel: () async {
        _sseControllers.remove(controller);
        if (!controller.isClosed) await controller.close();
      },
    );
    _sseControllers.add(controller);
    return http.StreamedResponse(
      controller.stream,
      200,
      headers: <String, String>{
        'content-type': 'text/event-stream; charset=utf-8',
      },
    );
  });

  Map<String, String> _normalizedHeaders(Map<String, String> headers) {
    return <String, String>{
      for (final entry in headers.entries) entry.key.toLowerCase(): entry.value,
    };
  }

  Future<http.Response> _handle(http.Request request) async {
    if (offline) {
      throw const SocketException('模拟网络不可用');
    }
    final bodyText = request.body;
    requests.add(
      RecordedRequest(
        request.method,
        request.url,
        _normalizedHeaders(request.headers),
        bodyText,
      ),
    );
    final path = request.url.path;
    final method = request.method;

    if (path == '/api/health') {
      return _json(<String, dynamic>{'status': 'ok', 'version': healthVersion});
    }
    if (path == '/api/auth/status') {
      return _json(_statusJson());
    }
    if (path == '/api/auth/setup') {
      if (!lan) {
        return _json(<String, dynamic>{
          'error': '首次初始化账号仅支持局域网访问',
          'code': 'lan_only',
        }, status: 403);
      }
      final body = asJsonMap(jsonDecode(bodyText));
      if (!configured) {
        configured = true;
        authenticated = true;
        username = asString(body['username'], 'admin');
      } else {
        return _json(<String, dynamic>{
          'error': '账号已初始化',
          'code': 'already_configured',
        }, status: 409);
      }
      return _json(_statusJson(), headers: _cookieHeader());
    }
    if (path == '/api/auth/login') {
      loginCalls += 1;
      final body = asJsonMap(jsonDecode(bodyText));
      if (!configured) {
        return _json(<String, dynamic>{
          'error': '尚未初始化账号',
          'code': 'setup_required',
        }, status: 409);
      }
      if (asString(body['password']) != webPassword) {
        return _json(<String, dynamic>{
          'error': '用户名或密码错误',
          'code': 'invalid_credentials',
        }, status: 401);
      }
      authenticated = true;
      username = asString(body['username'], 'admin');
      return _json(_statusJson(), headers: _cookieHeader());
    }

    final public = <String>{
      '/api/health',
      '/api/auth/status',
      '/api/auth/login',
      '/api/auth/setup',
    };
    if (!public.contains(path)) {
      final cookie = request.headers['cookie'] ?? '';
      if (!authenticated ||
          (cookie.isNotEmpty && cookie != 'mhm_session=$cookieValue')) {
        return _json(<String, dynamic>{
          'error': '请先登录',
          'code': 'unauthorized',
        }, status: 401);
      }
      if (!public.contains(path) &&
          method != 'GET' &&
          method != 'HEAD' &&
          method != 'OPTIONS') {
        final token = request.headers['x-csrf-token'] ?? '';
        if (enforceCsrf && token != csrf) {
          return _json(<String, dynamic>{
            'error': '安全校验失败，请刷新页面后重试',
            'code': 'csrf_failed',
          }, status: 403);
        }
      }
    }

    if (!lan &&
        (path.startsWith('/api/xiaomi') || path.startsWith('/api/devices'))) {
      return _json(<String, dynamic>{
        'error': '该操作仅支持局域网访问',
        'code': 'lan_only',
      }, status: 403);
    }

    if (path.startsWith('/api/stream/')) {
      if (streamUnauthorized) {
        return _json(<String, dynamic>{
          'error': '请先登录',
          'code': 'unauthorized',
        }, status: 401);
      }
      final key = request.url.queryParameters['id'] ?? request.url.path;
      streamRequests.add(request.url.toString());
      final errorStatus = streamErrors[key];
      if (errorStatus != null) {
        return _json(<String, dynamic>{
          'error': '音频文件不可用',
          'code': 'stream_unavailable',
        }, status: errorStatus);
      }
      streamHits[key] = (streamHits[key] ?? 0) + 1;
      final bytes = audioOverrides[key] ?? defaultAudio;
      return http.Response.bytes(
        bytes,
        200,
        headers: <String, String>{
          'content-type': 'audio/mpeg',
          'content-length': '${bytes.length}',
        },
      );
    }

    if (path == '/api/auth/logout' && method == 'POST') {
      authenticated = false;
      return _json(
        <String, dynamic>{'ok': true},
        headers: <String, String>{
          'set-cookie': 'mhm_session=; Path=/; Max-Age=0; HttpOnly',
        },
      );
    }

    final adminResponse = await handleFakeAdmin(this, request, bodyText);
    if (adminResponse != null) return adminResponse;

    if (path == '/api/bootstrap' && method == 'GET') {
      final gate = bootstrapGate;
      if (gate != null) await gate.future;
      return _json(bootstrapJson());
    }
    if (path == '/api/library/tracks' && method == 'GET') {
      final id = request.url.queryParameters['id'] ?? 'all';
      List<Track> list;
      if (id == 'favorites') {
        list = favorites;
      } else if (id == 'all') {
        list = tracks;
      } else {
        final isFolder =
            id == 'folder:test' ||
            (playlistOverrides?.any(
                  (playlist) => playlist.id == id && playlist.kind == 'folder',
                ) ??
                false);
        list = isFolder
            ? tracks
                  .where((track) {
                    final assigned = trackFolderAssignments[track.id];
                    if (assigned != null) return assigned == id;
                    return id == 'folder:test' && track.id != 'local:b';
                  })
                  .toList(growable: false)
            : tracks;
      }
      return _json(<String, dynamic>{
        'playlist': id,
        'query': '',
        'total': list.length,
        'tracks': list.map((track) => track.toJson()).toList(growable: false),
      });
    }
    if (path == '/api/favorites' && method == 'GET') {
      return _json(<String, dynamic>{
        'favorites': favorites
            .map((track) => track.toJson())
            .toList(growable: false),
      });
    }
    if (path == '/api/favorites' && method == 'POST') {
      final body = asJsonMap(jsonDecode(bodyText));
      final track = Track.fromJson(asJsonMap(body['track']));
      final favorite = asBool(body['favorite']);
      favorites = favorites.where((item) => item.id != track.id).toList();
      if (favorite) favorites = <Track>[...favorites, track];
      final payload = libraryJson();
      broadcastSse('library', payload);
      return _json(<String, dynamic>{
        'favorites': favorites
            .map((item) => item.toJson())
            .toList(growable: false),
      });
    }
    if (path == '/api/library/tracks/auto-metadata' && method == 'POST') {
      final body = asJsonMap(jsonDecode(bodyText));
      final trackId = asString(body['track_id']).trim();
      autoMetadataCalls += 1;
      if (trackId.isEmpty) {
        return _json(<String, dynamic>{'error': '缺少歌曲 ID'}, status: 400);
      }
      final cover = autoMetadataCover[trackId] ?? '';
      final lyrics = autoMetadataLyrics[trackId] ?? savedLyrics[trackId] ?? '';
      final errors = List<String>.from(autoMetadataErrors);
      if (cover.isNotEmpty) {
        final index = tracks.indexWhere((track) => track.id == trackId);
        if (index >= 0) {
          final json = tracks[index].toJson();
          json['cover'] = cover;
          tracks = List<Track>.from(tracks)..[index] = Track.fromJson(json);
        }
      }
      if (lyrics.isNotEmpty) {
        savedLyrics[trackId] = lyrics;
      }
      return _json(<String, dynamic>{
        'ok': errors.isEmpty,
        'track_id': trackId,
        'cover': cover,
        'cover_updated': cover.isNotEmpty,
        'lyrics': lyrics,
        'lyrics_updated': lyrics.isNotEmpty,
        'errors': errors,
      });
    }
    if (path == '/api/library/lyrics' && method == 'GET') {
      final id = request.url.queryParameters['id'] ?? '';
      if (id.isEmpty) {
        return _json(<String, dynamic>{'error': '歌曲不存在'}, status: 404);
      }
      return _json(<String, dynamic>{'lyrics': savedLyrics[id] ?? lyricsText});
    }
    if (path == '/api/library/lyrics/preview' && method == 'POST') {
      final body = asJsonMap(jsonDecode(bodyText));
      final remoteId = asString(body['remote_id']).trim();
      final rawSource = asString(body['source']).trim();
      final source = rawSource.isEmpty ? 'netease' : rawSource;
      previewLyricsCalls += 1;
      previewLyricsRequests.add(<String, String>{
        'remote_id': remoteId,
        'source': source,
      });
      if (remoteId.isEmpty) {
        return _json(<String, dynamic>{'error': '缺少歌词来源歌曲 ID'}, status: 400);
      }
      final key = '$source:$remoteId';
      final error = previewLyricsErrors[key];
      if (error != null) {
        return _json(<String, dynamic>{'error': error}, status: 502);
      }
      return _json(<String, dynamic>{
        'ok': true,
        'lyrics': previewLyrics[key] ?? '预览歌词：$key',
      });
    }
    if (path == '/api/library/lyrics' && method == 'POST') {
      final body = asJsonMap(jsonDecode(bodyText));
      final trackId = asString(body['track_id']).trim();
      final remoteId = asString(body['remote_id']).trim();
      final rawSource = asString(body['source']).trim();
      final source = rawSource.isEmpty ? 'netease' : rawSource;
      lyricsDownloadCalls += 1;
      lyricsDownloadRequests.add(<String, String>{
        'track_id': trackId,
        'remote_id': remoteId,
        'source': source,
      });
      if (trackId.isEmpty) {
        return _json(<String, dynamic>{'error': '缺少歌曲 ID'}, status: 400);
      }
      if (remoteId.isEmpty) {
        return _json(<String, dynamic>{'error': '缺少歌词来源歌曲 ID'}, status: 400);
      }
      final key = '$source:$remoteId';
      final error = previewLyricsErrors[key];
      if (error != null) {
        return _json(<String, dynamic>{'error': error}, status: 502);
      }
      final lyrics = previewLyrics[key] ?? lyricsText;
      savedLyrics[trackId] = lyrics;
      return _json(<String, dynamic>{'ok': true, 'lyrics': lyrics});
    }
    if (path == '/api/library/cover' && method == 'GET') {
      coverFetches += 1;
      final bytes =
          coverOverrides[request.url.queryParameters['id'] ?? ''] ??
          defaultCoverBytes;
      return http.Response.bytes(
        bytes,
        200,
        headers: <String, String>{
          'content-type': 'image/png',
          'content-length': '${bytes.length}',
        },
      );
    }
    if (path == '/api/library/cover' && method == 'POST') {
      final body = asJsonMap(jsonDecode(bodyText));
      final trackId = asString(body['track_id']).trim();
      final url = asString(body['url']).trim();
      coverUpdateCalls += 1;
      if (trackId.isEmpty) {
        return _json(<String, dynamic>{'error': '缺少歌曲 ID'}, status: 400);
      }
      if (url.isEmpty) {
        return _json(<String, dynamic>{'error': '缺少封面地址'}, status: 400);
      }
      final error = coverUpdateError;
      if (error != null) {
        return _json(<String, dynamic>{'error': error}, status: 400);
      }
      final index = tracks.indexWhere((track) => track.id == trackId);
      if (index < 0) {
        return _json(<String, dynamic>{'error': '歌曲不存在'}, status: 404);
      }
      if (!tracks[index].isLocal) {
        return _json(<String, dynamic>{'error': '仅支持本地歌曲修改封面'}, status: 400);
      }
      final cover = '/api/library/cover?id=$trackId&v=$coverUpdateCalls';
      final updated = Map<String, dynamic>.from(tracks[index].toJson())
        ..['cover'] = cover;
      tracks[index] = Track.fromJson(updated);
      return _json(<String, dynamic>{'ok': true, 'cover': cover});
    }
    if (path == '/api/library/refresh' && method == 'POST') {
      return _json(<String, dynamic>{'started': true}, status: 202);
    }
    if (path == '/api/search' && method == 'GET') {
      final query = request.url.queryParameters['q'] ?? '';
      final source = request.url.queryParameters['source'] ?? 'all';
      final rawPage = int.tryParse(request.url.queryParameters['page'] ?? '');
      final page = rawPage == null || rawPage < 1 ? 1 : rawPage;
      final rawLimit = int.tryParse(request.url.queryParameters['limit'] ?? '');
      final limit = (rawLimit ?? 24).clamp(1, 50).toInt();
      final all = query.trim().isEmpty ? <Track>[] : searchResults;
      final total = all.length;
      final start = (page - 1) * limit;
      final results = start >= total
          ? <Track>[]
          : all.sublist(start, (start + limit).clamp(0, total));
      return _json(<String, dynamic>{
        'query': query,
        'source': source,
        'page': page,
        'limit': limit,
        'total': total,
        'has_more': start + results.length < total,
        'results': results
            .map((track) => track.toJson())
            .toList(growable: false),
        if (searchWarnings.isNotEmpty) 'warnings': <String>[searchWarnings],
      });
    }
    if (path == '/api/plugins' && method == 'GET') {
      return _json(<String, dynamic>{
        'plugins': plugins
            .map(
              (plugin) => <String, dynamic>{
                'id': plugin.id,
                'name': plugin.name,
                'enabled': plugin.enabled,
                'platform': plugin.platform,
                'version': plugin.version,
                'url': '',
                'methods': <String>[],
                'installed_at': '',
                'updated_at': '',
              },
            )
            .toList(growable: false),
        'list_url': '',
      });
    }
    if (path == '/api/download/dirs' && method == 'GET') {
      return _json(<String, dynamic>{
        'dirs': <String>['在线搜歌', '测试歌单'],
        'default_dir': '在线搜歌',
      });
    }
    if (path == '/api/download' && method == 'POST') {
      final body = asJsonMap(jsonDecode(bodyText));
      return _json(<String, dynamic>{
        'ok': true,
        'directory': asString(body['dir'], '在线搜歌'),
        'filename': 'downloaded.mp3',
        'relative_path': '${asString(body['dir'], '在线搜歌')}/downloaded.mp3',
      });
    }
    if (path == '/api/devices/refresh' && method == 'POST') {
      final payload = devicesJson();
      broadcastSse('devices', payload);
      return _json(payload);
    }

    if (path.startsWith('/api/player/')) {
      return _handlePlayer(request, bodyText);
    }

    return _json(<String, dynamic>{'error': '接口不存在'}, status: 404);
  }

  http.Response _handlePlayer(http.Request request, String bodyText) {
    final response = _handlePlayerInner(request, bodyText);
    if (request.url.queryParameters['omit_queue'] != '1' ||
        response.statusCode != 200) {
      return response;
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic> && decoded.containsKey('queue')) {
      decoded.remove('queue');
      return _json(decoded);
    }
    return response;
  }

  http.Response _handlePlayerInner(http.Request request, String bodyText) {
    final path = request.url.path;
    final body = bodyText.isEmpty
        ? <String, dynamic>{}
        : asJsonMap(jsonDecode(bodyText));
    switch (path) {
      case '/api/player/play':
        final queue = asJsonList(body['queue'])
            .map((item) => Track.fromJson(asJsonMap(item)))
            .toList(growable: false);
        final hasTrack = body['track'] != null;
        final queueTrack = queue.isNotEmpty
            ? queue[(asInt(body['index'], 0)).clamp(0, queue.length - 1)]
            : null;
        final Track chosen;
        if (hasTrack) {
          chosen = Track.fromJson(asJsonMap(body['track']));
        } else if (queueTrack != null) {
          chosen = queueTrack;
        } else {
          return _json(<String, dynamic>{'error': '缺少要播放的歌曲'}, status: 400);
        }
        final finalQueue = queue.isEmpty ? <Track>[chosen] : queue;
        var finalIndex = asInt(
          body['index'],
          0,
        ).clamp(0, finalQueue.length - 1);
        final indexOfChosen = finalQueue.indexWhere(
          (track) => track.id == chosen.id,
        );
        if (hasTrack && queueTrack?.id != chosen.id && indexOfChosen >= 0) {
          finalIndex = indexOfChosen;
        }
        final target = body.containsKey('target')
            ? OutputTargetX.parse(body['target'])
            : player.target;
        final deviceDid = asString(body['device_did']);
        player = PlayerState(
          target: target,
          deviceDid: deviceDid.isEmpty ? player.deviceDid : deviceDid,
          playing: true,
          track: chosen,
          queue: finalQueue,
          index: finalIndex,
          mode: player.mode,
          volume: player.volume,
          position: 0,
          duration: chosen.duration,
          playToken: player.playToken + 1,
          updatedAt: DateTime.now().toIso8601String(),
        );
        return _json(playerJson());
      case '/api/player/pause':
        if (player.track == null) {
          return _json(<String, dynamic>{'error': '当前没有歌曲'}, status: 400);
        }
        player = player.copyWith(playing: false);
        return _json(playerJson());
      case '/api/player/resume':
        if (player.track == null) {
          return _json(<String, dynamic>{'error': '当前没有歌曲'}, status: 400);
        }
        player = player.copyWith(playing: true);
        return _json(playerJson());
      case '/api/player/stop':
        player = player.copyWith(playing: false, position: 0);
        return _json(playerJson());
      case '/api/player/next':
        totalNextCalls += 1;
        final auto = asBool(body['auto']);
        if (auto) autoNextCalls += 1;
        return _json(_advance(auto));
      case '/api/player/prev':
        totalPrevCalls += 1;
        if (player.queue.isEmpty) return _json(playerJson());
        if (player.position > 3) {
          player = player.copyWith(
            position: 0,
            playing: true,
            playToken: player.playToken + 1,
          );
          return _json(playerJson());
        }
        var index = player.index;
        if (player.mode == PlayMode.shuffle) {
          index = index == 0 ? player.queue.length - 1 : index - 1;
        }
        if (player.mode == PlayMode.repeatAll && index == 0) {
          index = player.queue.length - 1;
        }
        if (player.mode == PlayMode.sequence && index > 0) index -= 1;
        final track = player.queue[index];
        player = player.copyWith(
          index: index,
          track: track,
          playing: true,
          position: 0,
          duration: track.duration,
          playToken: player.playToken + 1,
        );
        return _json(playerJson());
      case '/api/player/mode':
        player = player.copyWith(mode: PlayModeX.parse(body['mode']));
        return _json(playerJson());
      case '/api/player/volume':
        player = player.copyWith(
          volume: asInt(body['volume'], 70).clamp(0, 100),
        );
        return _json(playerJson());
      case '/api/player/target':
        if (!lan && asString(body['target']) == 'speaker') {
          return _json(<String, dynamic>{
            'error': '小爱音箱仅支持局域网访问',
            'code': 'lan_only',
          }, status: 403);
        }
        final target = OutputTargetX.parse(body['target']);
        final did = asString(body['device_did']);
        final switchingToLocal =
            target == OutputTarget.local &&
            player.target == OutputTarget.speaker;
        player = PlayerState(
          target: target,
          deviceDid: did.isEmpty ? player.deviceDid : did,
          playing: player.playing,
          track: player.track,
          queue: player.queue,
          index: player.index,
          mode: player.mode,
          volume: player.volume,
          position: switchingToLocal ? 0 : player.position,
          duration: player.duration,
          playToken: switchingToLocal ? player.playToken + 1 : player.playToken,
          updatedAt: DateTime.now().toIso8601String(),
        );
        return _json(playerJson());
      case '/api/player/seek':
        player = player.copyWith(position: asDouble(body['position']));
        return _json(playerJson());
      case '/api/player/sync':
        return _json(<String, dynamic>{'ok': true});
      case '/api/player/queue/remove':
        final index = asInt(body['index'], -1);
        if (index < 0 || index >= player.queue.length) {
          return _json(<String, dynamic>{'error': '队列索引无效'}, status: 400);
        }
        final queue = List<Track>.from(player.queue)..removeAt(index);
        if (queue.isEmpty) {
          player = player.copyWith(
            queue: <Track>[],
            track: null,
            clearTrack: true,
            playing: false,
            position: 0,
            duration: 0,
            index: 0,
            playToken: player.playToken + 1,
          );
        } else if (index == player.index) {
          final nextIndex = index.clamp(0, queue.length - 1);
          final track = queue[nextIndex];
          player = player.copyWith(
            queue: queue,
            index: nextIndex,
            track: track,
            duration: track.duration,
            position: 0,
            playing: player.playing,
            playToken: player.playToken + 1,
          );
        } else {
          player = player.copyWith(
            queue: queue,
            index: index < player.index ? player.index - 1 : player.index,
          );
        }
        return _json(playerJson());
      case '/api/player/queue/clear':
        player = PlayerState(
          target: player.target,
          deviceDid: player.deviceDid,
          playing: false,
          track: null,
          queue: const <Track>[],
          index: 0,
          mode: player.mode,
          volume: player.volume,
          position: 0,
          duration: 0,
          playToken: player.playToken + 1,
          updatedAt: DateTime.now().toIso8601String(),
        );
        return _json(playerJson());
      default:
        return _json(<String, dynamic>{'error': '接口不存在'}, status: 404);
    }
  }

  Map<String, dynamic> _advance(bool auto) {
    if (player.queue.isEmpty || player.track == null) return playerJson();
    final queue = player.queue;
    var index = player.index;
    final mode = player.mode;
    if (mode == PlayMode.repeatOne && auto) {
      final next = player.copyWith(
        playing: true,
        position: 0,
        playToken: player.playToken + 1,
      );
      player = next;
      return playerJson();
    }
    if (mode == PlayMode.sequence && index >= queue.length - 1) {
      player = player.copyWith(playing: false, position: player.duration);
      return playerJson();
    }
    if (mode == PlayMode.shuffle) {
      index = queue.length > 1 ? (index + 1) % queue.length : 0;
    } else {
      index = (index + 1) % queue.length;
    }
    final track = queue[index];
    player = player.copyWith(
      index: index,
      track: track,
      playing: true,
      position: 0,
      duration: track.duration,
      playToken: player.playToken + 1,
    );
    return playerJson();
  }

  Map<String, String> _cookieHeader() => <String, String>{
    'set-cookie':
        'mhm_session=$cookieValue; Path=/; HttpOnly; SameSite=Lax; Max-Age=604800',
  };

  http.Response _json(
    Map<String, dynamic> body, {
    int status = 200,
    Map<String, String>? headers,
  }) {
    return http.Response(
      jsonEncode(body),
      status,
      headers: <String, String>{
        'content-type': 'application/json; charset=utf-8',
        ...?headers,
      },
    );
  }
}

class FakeAudioEngine implements AudioEngine {
  final StreamController<Duration> _position =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _duration =
      StreamController<Duration>.broadcast();
  final StreamController<void> _complete = StreamController<void>.broadcast();
  final StreamController<AudioSpectrum> _spectrum =
      StreamController<AudioSpectrum>.broadcast();

  final List<String> sourcePaths = <String>[];
  final List<String?> mimeTypes = <String?>[];
  final List<Duration> seekCalls = <Duration>[];
  final List<double> volumes = <double>[];
  int resumeCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  int resumeFailuresRemaining = 0;
  int setSourceFailuresRemaining = 0;
  bool disposed = false;

  @override
  Stream<Duration> get onPosition => _position.stream;

  @override
  Stream<Duration> get onDuration => _duration.stream;

  @override
  Stream<void> get onComplete => _complete.stream;

  @override
  Stream<AudioSpectrum> get onSpectrum => _spectrum.stream;

  @override
  Future<void> setSource(String path, {String? mimeType}) async {
    sourcePaths.add(path);
    mimeTypes.add(mimeType);
    if (setSourceFailuresRemaining > 0) {
      setSourceFailuresRemaining -= 1;
      throw StateError('模拟音频文件加载失败');
    }
  }

  @override
  Future<void> resume() async {
    resumeCalls += 1;
    if (resumeFailuresRemaining > 0) {
      resumeFailuresRemaining -= 1;
      throw StateError('模拟音频播放失败');
    }
  }

  @override
  Future<void> pause() async {
    pauseCalls += 1;
  }

  @override
  Future<void> stop() async {
    stopCalls += 1;
  }

  @override
  Future<void> seek(Duration position) async {
    seekCalls.add(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _position.close();
    await _duration.close();
    await _complete.close();
    await _spectrum.close();
  }

  void emitSpectrum(AudioSpectrum spectrum) {
    if (!_spectrum.isClosed) _spectrum.add(spectrum);
  }

  void emitPosition(double seconds) {
    if (!_position.isClosed) {
      _position.add(Duration(milliseconds: (seconds * 1000).round()));
    }
  }

  void emitDuration(double seconds) {
    if (!_duration.isClosed) {
      _duration.add(Duration(milliseconds: (seconds * 1000).round()));
    }
  }

  void emitComplete() {
    if (!_complete.isClosed) _complete.add(null);
  }
}

Future<void> waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 4),
  String description = 'condition',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('waitFor timed out: $description');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  await Future<void>.delayed(Duration.zero);
}

class TestHarness {
  TestHarness({
    required this.server,
    required this.engine,
    required this.cacheDir,
    required this.controller,
    required this.log,
    this.ownsCacheDir = true,
  });

  final FakeServer server;
  final FakeAudioEngine engine;
  final Directory cacheDir;
  final AppController controller;
  final ClientLogService log;
  final bool ownsCacheDir;

  static Future<TestHarness> create({
    FakeServer? server,
    BackgroundPlaybackService? backgroundPlayback,
    Duration waitAfterReady = const Duration(milliseconds: 20),
    Map<String, Object> extraPreferences = const <String, Object>{},
    ClientLogService? logger,
    Directory? cacheDir,
    WeatherBackgroundService? weatherService,
  }) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final fake = server ?? FakeServer();
    final log = logger ?? ClientLogService();
    SharedPreferences.setMockInitialValues(<String, Object>{
      'mhm_server_url': 'http://music.test:8090',
      'mhm_session_cookie': FakeServer.cookieValue,
      'mhm_csrf_token': FakeServer.csrfValue,
      'mhm_cache_limit_bytes': 8 * 1024 * 1024,
      'mhm_weather_background': false,
      ...extraPreferences,
    });
    final ownsCacheDir = cacheDir == null;
    final resolvedCacheDir =
        cacheDir ?? await Directory.systemTemp.createTemp('mhm_client_test_');
    final engine = FakeAudioEngine();
    final controller = AppController(
      apiClientFactory: fake.client,
      sseClientFactory: fake.sseClient,
      cacheClient: fake.client(),
      audioEngineFactory: () async => engine,
      cacheDirectoryProvider: () async => resolvedCacheDir,
      backgroundPlayback: backgroundPlayback,
      logger: log,
      autoLoadWeather: false,
      weatherService: weatherService,
    );
    await controller.initialize();
    await waitFor(
      () => controller.stage == AppStage.ready,
      description: 'app ready',
    );
    await waitFor(
      () =>
          !controller.tracksLoading && controller.tracks.isNotEmpty ||
          controller.tracksError != null,
      description: 'initial tracks loaded',
    );
    if (waitAfterReady > Duration.zero) {
      await Future<void>.delayed(waitAfterReady);
    }
    return TestHarness(
      server: fake,
      engine: engine,
      cacheDir: resolvedCacheDir,
      controller: controller,
      log: log,
      ownsCacheDir: ownsCacheDir,
    );
  }

  void disposeSync() {
    controller.dispose();
    server.closeSseSync();
    if (ownsCacheDir) {
      try {
        if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
      } catch (_) {
        // Best-effort temp cleanup.
      }
    }
  }

  Future<void> dispose() async {
    controller.dispose();
    await server.closeSse();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (ownsCacheDir) {
      try {
        if (await cacheDir.exists()) await cacheDir.delete(recursive: true);
      } catch (_) {
        // Best-effort temp cleanup.
      }
    }
  }
}
