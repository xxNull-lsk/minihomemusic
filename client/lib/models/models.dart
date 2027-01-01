import 'dart:convert';

Map<String, dynamic> asJsonMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return <String, dynamic>{};
}

List<dynamic> asJsonList(dynamic value) {
  if (value is List) return value;
  return const <dynamic>[];
}

String asString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  if (value is String) return value;
  return value.toString();
}

double asDouble(dynamic value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

int asInt(dynamic value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

bool asBool(dynamic value, [bool fallback = false]) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final normalized = value.toLowerCase();
    if (normalized == 'true' || normalized == '1') return true;
    if (normalized == 'false' || normalized == '0') return false;
  }
  return fallback;
}

DateTime? asDateTime(dynamic value) {
  final text = asString(value);
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}

class ApiError implements Exception {
  ApiError(this.message, this.status, {this.code, this.retryAfter});

  final String message;
  final int status;
  final String? code;
  final Duration? retryAfter;

  bool get isUnauthorized => status == 401;
  bool get isLanOnly =>
      code == 'lan_only' || status == 403 && message.contains('局域网');

  @override
  String toString() => message;
}

class AuthStatus {
  const AuthStatus({
    required this.configured,
    required this.authenticated,
    this.username = '',
    this.lan = true,
    this.csrfToken = '',
    this.expiresAt,
  });

  final bool configured;
  final bool authenticated;
  final String username;
  final bool lan;
  final String csrfToken;
  final DateTime? expiresAt;

  factory AuthStatus.fromJson(Map<String, dynamic> json) {
    return AuthStatus(
      configured: asBool(json['configured']),
      authenticated: asBool(json['authenticated']),
      username: asString(json['username']),
      lan: asBool(json['lan'], true),
      csrfToken: asString(json['csrf_token']),
      expiresAt: asDateTime(json['expires_at']),
    );
  }

  AuthStatus copyWith({
    bool? configured,
    bool? authenticated,
    String? username,
    bool? lan,
    String? csrfToken,
    DateTime? expiresAt,
    bool clearSession = false,
  }) {
    return AuthStatus(
      configured: configured ?? this.configured,
      authenticated: authenticated ?? this.authenticated,
      username: clearSession ? '' : (username ?? this.username),
      lan: lan ?? this.lan,
      csrfToken: clearSession ? '' : (csrfToken ?? this.csrfToken),
      expiresAt: clearSession ? null : (expiresAt ?? this.expiresAt),
    );
  }
}

class Track {
  Track({
    required this.id,
    required this.type,
    required this.title,
    this.source,
    this.remoteId,
    this.pluginId,
    this.provider,
    this.artist = '',
    this.album = '',
    this.duration = 0,
    this.cover = '',
    this.streamUrl = '',
    this.playlistId = '',
    this.playlistName = '',
    this.filename = '',
    Map<String, dynamic>? raw,
  }) : raw = raw ?? <String, dynamic>{};

  final String id;
  final String type;
  final String? source;
  final String? remoteId;
  final String? pluginId;
  final String? provider;
  final String title;
  final String artist;
  final String album;
  final double duration;
  final String cover;
  final String streamUrl;
  final String playlistId;
  final String playlistName;
  final String filename;

  /// Original server JSON. Preserved so online/plugin fields such as
  /// `plugin_item` round-trip untouched when a track is sent back to the server.
  final Map<String, dynamic> raw;

  factory Track.fromJson(Map<String, dynamic> json) {
    return Track(
      id: asString(json['id']),
      type: asString(json['type'], 'local'),
      source: _optionalString(json['source']),
      remoteId: _optionalString(json['remote_id']),
      pluginId: _optionalString(json['plugin_id']),
      provider: _optionalString(json['provider']),
      title: asString(json['title'], '未知歌曲'),
      artist: asString(json['artist']),
      album: asString(json['album']),
      duration: asDouble(json['duration']),
      cover: asString(json['cover']),
      streamUrl: asString(json['stream_url']),
      playlistId: asString(json['playlist_id']),
      playlistName: asString(json['playlist_name']),
      filename: asString(json['filename']),
      raw: Map<String, dynamic>.from(json),
    );
  }

  static String? _optionalString(dynamic value) {
    if (value == null) return null;
    final text = value.toString();
    return text.isEmpty ? null : text;
  }

  String get artistLabel {
    final trimmed = artist.trim();
    return trimmed.isEmpty ? '未知歌手' : trimmed;
  }

  String get albumLabel {
    final trimmed = album.trim();
    return trimmed.isEmpty ? '—' : trimmed;
  }

  String get providerLabel {
    final explicit = provider?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final normalized = (source ?? '').trim();
    if (normalized == 'netease') return '网易云';
    if (normalized.startsWith('plugin:')) return 'MusicFree 插件';
    if (normalized.isNotEmpty) return normalized;
    return type == 'local' ? '本地曲库' : '在线';
  }

  bool get isLocal => type == 'local';
  bool get isPlugin =>
      (pluginId ?? '').isNotEmpty || (source ?? '').startsWith('plugin:');

  Map<String, dynamic> toJson() {
    final json = Map<String, dynamic>.from(raw);
    json['id'] = id;
    json['type'] = type;
    json['title'] = title;
    json['duration'] = duration;
    json['stream_url'] = streamUrl;
    if (source != null) json['source'] = source;
    if (remoteId != null) json['remote_id'] = remoteId;
    if (pluginId != null) json['plugin_id'] = pluginId;
    if (provider != null) json['provider'] = provider;
    if (artist.isNotEmpty) json['artist'] = artist;
    if (album.isNotEmpty) json['album'] = album;
    if (cover.isNotEmpty) json['cover'] = cover;
    if (playlistId.isNotEmpty) json['playlist_id'] = playlistId;
    if (playlistName.isNotEmpty) json['playlist_name'] = playlistName;
    if (filename.isNotEmpty) json['filename'] = filename;
    return json;
  }

  @override
  String toString() => 'Track($id, $title)';
}

class AutoMetadataResult {
  const AutoMetadataResult({
    this.ok = false,
    this.trackId = '',
    this.cover = '',
    this.coverUpdated = false,
    this.lyrics = '',
    this.lyricsUpdated = false,
    this.errors = const <String>[],
  });

  final bool ok;
  final String trackId;
  final String cover;
  final bool coverUpdated;
  final String lyrics;
  final bool lyricsUpdated;
  final List<String> errors;

  factory AutoMetadataResult.fromJson(Map<String, dynamic> json) {
    return AutoMetadataResult(
      ok: asBool(json['ok']),
      trackId: asString(json['track_id']),
      cover: asString(json['cover']),
      coverUpdated: asBool(json['cover_updated']),
      lyrics: asString(json['lyrics']),
      lyricsUpdated: asBool(json['lyrics_updated']),
      errors: asJsonList(json['errors'])
          .map((item) => item.toString())
          .where((item) => item.trim().isNotEmpty)
          .toList(growable: false),
    );
  }
}

class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.kind,
    required this.count,
  });

  final String id;
  final String name;
  final String kind;
  final int count;

  factory Playlist.fromJson(Map<String, dynamic> json) {
    return Playlist(
      id: asString(json['id']),
      name: asString(json['name'], '未命名歌单'),
      kind: asString(json['kind'], 'system'),
      count: asInt(json['count']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'kind': kind,
    'count': count,
  };

  bool get isFolder => kind == 'folder';
  String get kindLabel {
    switch (kind) {
      case 'system':
        return '系统歌单';
      case 'favorites':
        return '收藏歌单';
      case 'folder':
        return '文件夹歌单';
      default:
        return '歌单';
    }
  }
}

class LibraryStatus {
  const LibraryStatus({
    this.scanning = false,
    this.tracks = 0,
    this.lastScan = '',
    this.error,
  });

  final bool scanning;
  final int tracks;
  final String lastScan;
  final String? error;

  factory LibraryStatus.fromJson(Map<String, dynamic> json) {
    return LibraryStatus(
      scanning: asBool(json['scanning']),
      tracks: asInt(json['tracks']),
      lastScan: asString(json['last_scan']),
      error: Track._optionalString(json['error']),
    );
  }
}

class LibraryEvent {
  const LibraryEvent({
    this.status = const LibraryStatus(),
    this.playlists = const <Playlist>[],
  });

  final LibraryStatus status;
  final List<Playlist> playlists;

  factory LibraryEvent.fromJson(Map<String, dynamic> json) {
    return LibraryEvent(
      status: LibraryStatus.fromJson(asJsonMap(json['status'])),
      playlists: asJsonList(json['playlists'])
          .map((item) => Playlist.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }
}

class Device {
  const Device({
    required this.did,
    required this.deviceId,
    required this.name,
    required this.online,
    this.hardware,
  });

  final String did;
  final String deviceId;
  final String name;
  final bool online;
  final String? hardware;

  factory Device.fromJson(Map<String, dynamic> json) {
    return Device(
      did: asString(json['did']),
      deviceId: asString(json['device_id']),
      name: asString(json['name'], '小爱音箱'),
      online: asBool(json['online']),
      hardware: Track._optionalString(json['hardware']),
    );
  }
}

class DevicesPayload {
  const DevicesPayload({
    this.devices = const <Device>[],
    this.selectedDid = '',
    this.error,
  });

  final List<Device> devices;
  final String selectedDid;
  final String? error;

  factory DevicesPayload.fromJson(Map<String, dynamic> json) {
    return DevicesPayload(
      devices: asJsonList(
        json['devices'],
      ).map((item) => Device.fromJson(asJsonMap(item))).toList(growable: false),
      selectedDid: asString(json['selected_did']),
      error: Track._optionalString(json['error']),
    );
  }

  DevicesPayload copyWith({
    List<Device>? devices,
    String? selectedDid,
    String? error,
  }) {
    return DevicesPayload(
      devices: devices ?? this.devices,
      selectedDid: selectedDid ?? this.selectedDid,
      error: error ?? this.error,
    );
  }
}

class LocalFolderInfo {
  const LocalFolderInfo({
    required this.id,
    required this.name,
    this.trackCount = 0,
    this.totalSize = 0,
    this.totalDuration = 0,
    this.createdAt = '',
  });

  final String id;
  final String name;
  final int trackCount;
  final int totalSize;
  final double totalDuration;
  final String createdAt;

  factory LocalFolderInfo.fromJson(Map<String, dynamic> json) {
    return LocalFolderInfo(
      id: asString(json['id']),
      name: asString(json['name']),
      trackCount: asInt(json['track_count']),
      totalSize: asInt(json['total_size']),
      totalDuration: asDouble(json['total_duration']),
      createdAt: asString(json['created_at']),
    );
  }
}

class AIRecommendTheme {
  const AIRecommendTheme({
    required this.id,
    required this.name,
    this.keywords = '',
    this.directory = '',
    this.scheduleTime = '08:00',
    this.scheduleMode = 'daily',
    this.scheduleWeekdays = const <int>[],
    this.scheduleIntervalDays = 2,
    this.scheduleStartDate = '',
    this.voiceCommand = '',
    this.count = 8,
    this.maxSongs = 50,
    this.scheduleEnabled = false,
    this.createdAt = '',
    this.lastRefreshedAt = '',
  });

  final String id;
  final String name;
  final String keywords;
  final String directory;
  final String scheduleTime;
  final String scheduleMode;
  final List<int> scheduleWeekdays;
  final int scheduleIntervalDays;
  final String scheduleStartDate;
  final String voiceCommand;
  final int count;
  final int maxSongs;
  final bool scheduleEnabled;
  final String createdAt;
  final String lastRefreshedAt;

  factory AIRecommendTheme.fromJson(Map<String, dynamic> json) {
    final maxSongs = asInt(json['max_songs'], 50);
    return AIRecommendTheme(
      id: asString(json['id']),
      name: asString(json['name']),
      keywords: asString(json['keywords']),
      directory: asString(json['directory']),
      scheduleTime: asString(json['schedule_time'], '08:00'),
      scheduleMode: asString(json['schedule_mode'], 'daily'),
      scheduleWeekdays: asJsonList(
        json['schedule_weekdays'],
      ).map((item) => asInt(item)).toList(growable: false),
      scheduleIntervalDays: asInt(json['schedule_interval_days'], 2),
      scheduleStartDate: asString(json['schedule_start_date']),
      voiceCommand: asString(json['voice_command']),
      count: asInt(json['count'], 8),
      maxSongs: maxSongs > 0 ? maxSongs : 50,
      scheduleEnabled: asBool(json['schedule_enabled']),
      createdAt: asString(json['created_at']),
      lastRefreshedAt: asString(json['last_refreshed_at']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'keywords': keywords,
    'directory': directory,
    'schedule_time': scheduleTime,
    'schedule_mode': scheduleMode,
    'schedule_weekdays': scheduleWeekdays,
    'schedule_interval_days': scheduleIntervalDays,
    'schedule_start_date': scheduleStartDate,
    'voice_command': voiceCommand,
    'count': count,
    'max_songs': maxSongs,
    'schedule_enabled': scheduleEnabled,
    if (createdAt.isNotEmpty) 'created_at': createdAt,
    if (lastRefreshedAt.isNotEmpty) 'last_refreshed_at': lastRefreshedAt,
  };

  AIRecommendTheme copyWith({
    String? id,
    String? name,
    String? keywords,
    String? directory,
    String? scheduleTime,
    String? scheduleMode,
    List<int>? scheduleWeekdays,
    int? scheduleIntervalDays,
    String? scheduleStartDate,
    String? voiceCommand,
    int? count,
    int? maxSongs,
    bool? scheduleEnabled,
    String? createdAt,
    String? lastRefreshedAt,
  }) {
    return AIRecommendTheme(
      id: id ?? this.id,
      name: name ?? this.name,
      keywords: keywords ?? this.keywords,
      directory: directory ?? this.directory,
      scheduleTime: scheduleTime ?? this.scheduleTime,
      scheduleMode: scheduleMode ?? this.scheduleMode,
      scheduleWeekdays: scheduleWeekdays ?? this.scheduleWeekdays,
      scheduleIntervalDays: scheduleIntervalDays ?? this.scheduleIntervalDays,
      scheduleStartDate: scheduleStartDate ?? this.scheduleStartDate,
      voiceCommand: voiceCommand ?? this.voiceCommand,
      count: count ?? this.count,
      maxSongs: maxSongs ?? this.maxSongs,
      scheduleEnabled: scheduleEnabled ?? this.scheduleEnabled,
      createdAt: createdAt ?? this.createdAt,
      lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
    );
  }
}

class SmartRecommendResult {
  const SmartRecommendResult({
    this.directory = '',
    this.themeId = '',
    this.themeName = '',
    this.total = 0,
    this.added = 0,
    this.skipped = 0,
    this.failed = 0,
    this.tracks = const <Track>[],
    this.errors = const <String>[],
    this.message = '',
    this.themes = const <SmartRecommendResult>[],
  });

  final String directory;
  final String themeId;
  final String themeName;
  final int total;
  final int added;
  final int skipped;
  final int failed;
  final List<Track> tracks;
  final List<String> errors;
  final String message;
  final List<SmartRecommendResult> themes;

  factory SmartRecommendResult.fromJson(Map<String, dynamic> json) {
    return SmartRecommendResult(
      directory: asString(json['directory']),
      themeId: asString(json['theme_id']),
      themeName: asString(json['theme_name']),
      total: asInt(json['total']),
      added: asInt(json['added']),
      skipped: asInt(json['skipped']),
      failed: asInt(json['failed']),
      tracks: asJsonList(
        json['tracks'],
      ).map((item) => Track.fromJson(asJsonMap(item))).toList(growable: false),
      errors: asJsonList(
        json['errors'],
      ).map((item) => item.toString()).toList(growable: false),
      message: asString(json['message']),
      themes: asJsonList(json['themes'])
          .map((item) => SmartRecommendResult.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }
}

class AITestResponse {
  const AITestResponse({
    required this.ok,
    this.message = '',
    this.model = '',
    this.reply = '',
    this.latencyMs = 0,
  });

  final bool ok;
  final String message;
  final String model;
  final String reply;
  final int latencyMs;

  factory AITestResponse.fromJson(Map<String, dynamic> json) {
    return AITestResponse(
      ok: asBool(json['ok']),
      message: asString(json['message']),
      model: asString(json['model']),
      reply: asString(json['reply']),
      latencyMs: asInt(json['latency_ms']),
    );
  }
}

class Settings {
  const Settings({
    this.account = '',
    this.passwordSet = false,
    this.cookieSet = false,
    this.hostname = '',
    this.port = 0,
    this.musicPath = '',
    this.deviceDid = '',
    this.proxy = '',
    this.excludeDirs = const <String>[],
    this.onlineSource = 'netease',
    this.pluginListUrl = '',
    this.upgradeUrl = '',
    this.voiceEnabled = true,
    this.voicePluginAutoUpgrade = true,
    this.playlistStartMode = 'random',
    this.playlistPlayMode = 'shuffle',
    this.fadeEnabled = true,
    this.aiSelectEnabled = false,
    this.aiApiUrl = '',
    this.aiApiKeySet = false,
    this.aiModel = '',
    this.aiRecommendThemes = const <AIRecommendTheme>[],
    this.logArchiveEnabled = true,
    this.logArchiveIntervalDays = 7,
    this.logArchiveLastRun = '',
  });

  final String account;
  final bool passwordSet;
  final bool cookieSet;
  final String hostname;
  final int port;
  final String musicPath;
  final String deviceDid;
  final String proxy;
  final List<String> excludeDirs;
  final String onlineSource;
  final String pluginListUrl;
  final String upgradeUrl;
  final bool voiceEnabled;
  final bool voicePluginAutoUpgrade;
  final String playlistStartMode;
  final String playlistPlayMode;
  final bool fadeEnabled;
  final bool aiSelectEnabled;
  final String aiApiUrl;
  final bool aiApiKeySet;
  final String aiModel;
  final List<AIRecommendTheme> aiRecommendThemes;
  final bool logArchiveEnabled;
  final int logArchiveIntervalDays;
  final String logArchiveLastRun;

  factory Settings.fromJson(Map<String, dynamic> json) {
    return Settings(
      account: asString(json['account']),
      passwordSet: asBool(json['password_set']),
      cookieSet: asBool(json['cookie_set']),
      hostname: asString(json['hostname']),
      port: asInt(json['port']),
      musicPath: asString(json['music_path']),
      deviceDid: asString(json['device_did']),
      proxy: asString(json['proxy']),
      excludeDirs: asJsonList(
        json['exclude_dirs'],
      ).map((item) => item.toString()).toList(growable: false),
      onlineSource: asString(json['online_source'], 'netease'),
      pluginListUrl: asString(json['plugin_list_url']),
      upgradeUrl: asString(json['upgrade_url']),
      voiceEnabled: asBool(json['voice_enabled'], true),
      voicePluginAutoUpgrade: asBool(json['voice_plugin_auto_upgrade'], true),
      playlistStartMode: asString(json['playlist_start_mode'], 'random'),
      playlistPlayMode: asString(json['playlist_play_mode'], 'shuffle'),
      fadeEnabled: asBool(json['fade_enabled'], true),
      aiSelectEnabled: asBool(json['ai_select_enabled']),
      aiApiUrl: asString(json['ai_api_url']),
      aiApiKeySet: asBool(json['ai_api_key_set']),
      aiModel: asString(json['ai_model']),
      aiRecommendThemes: asJsonList(json['ai_recommend_themes'])
          .map((item) => AIRecommendTheme.fromJson(asJsonMap(item)))
          .toList(growable: false),
      logArchiveEnabled: asBool(json['log_archive_enabled'], true),
      logArchiveIntervalDays: asInt(json['log_archive_interval_days'], 7),
      logArchiveLastRun: asString(json['log_archive_last_run']),
    );
  }

  Settings copyWith({
    String? account,
    bool? passwordSet,
    bool? cookieSet,
    String? hostname,
    int? port,
    String? musicPath,
    String? deviceDid,
    String? proxy,
    List<String>? excludeDirs,
    String? onlineSource,
    String? pluginListUrl,
    String? upgradeUrl,
    bool? voiceEnabled,
    bool? voicePluginAutoUpgrade,
    String? playlistStartMode,
    String? playlistPlayMode,
    bool? fadeEnabled,
    bool? aiSelectEnabled,
    String? aiApiUrl,
    bool? aiApiKeySet,
    String? aiModel,
    List<AIRecommendTheme>? aiRecommendThemes,
    bool? logArchiveEnabled,
    int? logArchiveIntervalDays,
    String? logArchiveLastRun,
  }) {
    return Settings(
      account: account ?? this.account,
      passwordSet: passwordSet ?? this.passwordSet,
      cookieSet: cookieSet ?? this.cookieSet,
      hostname: hostname ?? this.hostname,
      port: port ?? this.port,
      musicPath: musicPath ?? this.musicPath,
      deviceDid: deviceDid ?? this.deviceDid,
      proxy: proxy ?? this.proxy,
      excludeDirs: excludeDirs ?? this.excludeDirs,
      onlineSource: onlineSource ?? this.onlineSource,
      pluginListUrl: pluginListUrl ?? this.pluginListUrl,
      upgradeUrl: upgradeUrl ?? this.upgradeUrl,
      voiceEnabled: voiceEnabled ?? this.voiceEnabled,
      voicePluginAutoUpgrade:
          voicePluginAutoUpgrade ?? this.voicePluginAutoUpgrade,
      playlistStartMode: playlistStartMode ?? this.playlistStartMode,
      playlistPlayMode: playlistPlayMode ?? this.playlistPlayMode,
      fadeEnabled: fadeEnabled ?? this.fadeEnabled,
      aiSelectEnabled: aiSelectEnabled ?? this.aiSelectEnabled,
      aiApiUrl: aiApiUrl ?? this.aiApiUrl,
      aiApiKeySet: aiApiKeySet ?? this.aiApiKeySet,
      aiModel: aiModel ?? this.aiModel,
      aiRecommendThemes: aiRecommendThemes ?? this.aiRecommendThemes,
      logArchiveEnabled: logArchiveEnabled ?? this.logArchiveEnabled,
      logArchiveIntervalDays:
          logArchiveIntervalDays ?? this.logArchiveIntervalDays,
      logArchiveLastRun: logArchiveLastRun ?? this.logArchiveLastRun,
    );
  }
}

class SystemInfo {
  const SystemInfo({
    this.version = '',
    this.port = 0,
    this.bind = '',
    this.configPath = '',
    this.musicPath = '',
    this.lanUrls = const <String>[],
    this.startedAt = '',
    this.uptimeSeconds = 0,
    this.localMode = false,
    this.updateSupported = true,
  });

  final String version;
  final int port;
  final String bind;
  final String configPath;
  final String musicPath;
  final List<String> lanUrls;
  final String startedAt;
  final int uptimeSeconds;
  final bool localMode;
  final bool updateSupported;

  factory SystemInfo.fromJson(Map<String, dynamic> json) {
    return SystemInfo(
      version: asString(json['version']),
      port: asInt(json['port']),
      bind: asString(json['bind']),
      configPath: asString(json['config_path']),
      musicPath: asString(json['music_path']),
      lanUrls: asJsonList(
        json['lan_urls'],
      ).map((item) => item.toString()).toList(growable: false),
      startedAt: asString(json['started_at']),
      uptimeSeconds: asInt(json['uptime_seconds']),
      localMode: asBool(json['local_mode']),
      updateSupported: asBool(json['update_supported'], true),
    );
  }
}

class PluginVariable {
  const PluginVariable({
    required this.key,
    this.name,
    this.hint,
    this.type,
    this.group,
  });

  final String key;
  final String? name;
  final String? hint;
  final String? type;
  final String? group;

  factory PluginVariable.fromJson(Map<String, dynamic> json) {
    return PluginVariable(
      key: asString(json['key']),
      name: Track._optionalString(json['name']),
      hint: Track._optionalString(json['hint']),
      type: Track._optionalString(json['type']),
      group: Track._optionalString(json['group']),
    );
  }
}

class PluginInfo {
  const PluginInfo({
    required this.id,
    required this.name,
    this.enabled = true,
    this.platform = '',
    this.version = '',
    this.author = '',
    this.description = '',
    this.url = '',
    this.uploadName = '',
    this.methods = const <String>[],
    this.supportedSearchTypes = const <String>[],
    this.variables = const <PluginVariable>[],
    this.variableValues = const <String, String>{},
    this.error = '',
    this.installedAt = '',
    this.updatedAt = '',
  });

  final String id;
  final String name;
  final bool enabled;
  final String platform;
  final String version;
  final String author;
  final String description;
  final String url;
  final String uploadName;
  final List<String> methods;
  final List<String> supportedSearchTypes;
  final List<PluginVariable> variables;
  final Map<String, String> variableValues;
  final String error;
  final String installedAt;
  final String updatedAt;

  bool get supportsMediaSource => methods.contains('getMediaSource');

  factory PluginInfo.fromJson(Map<String, dynamic> json) {
    final rawValues = asJsonMap(json['variable_values']);
    return PluginInfo(
      id: asString(json['id']),
      name: asString(json['name'], 'MusicFree 插件'),
      enabled: asBool(json['enabled'], true),
      platform: asString(json['platform']),
      version: asString(json['version']),
      author: asString(json['author']),
      description: asString(json['description']),
      url: asString(json['url']),
      uploadName: asString(json['upload_name']),
      methods: asJsonList(
        json['methods'],
      ).map((item) => item.toString()).toList(growable: false),
      supportedSearchTypes: asJsonList(
        json['supported_search_types'],
      ).map((item) => item.toString()).toList(growable: false),
      variables: asJsonList(json['variables'])
          .map((item) => PluginVariable.fromJson(asJsonMap(item)))
          .toList(growable: false),
      variableValues: <String, String>{
        for (final entry in rawValues.entries)
          entry.key: entry.value?.toString() ?? '',
      },
      error: asString(json['error']),
      installedAt: asString(json['installed_at']),
      updatedAt: asString(json['updated_at']),
    );
  }
}

class Bootstrap {
  const Bootstrap({
    required this.version,
    required this.bound,
    required this.library,
    required this.favorites,
    required this.player,
    required this.devices,
    required this.settings,
    required this.system,
    this.bindingPromptSeen = false,
    this.lan = true,
    this.onlineSources = const <String>[],
    this.localMode = false,
    this.serverUpdateSupported = true,
  });

  final String version;
  final bool bound;
  final bool bindingPromptSeen;
  final bool lan;
  final LibraryEvent library;
  final List<Track> favorites;
  final PlayerState player;
  final DevicesPayload devices;
  final Settings settings;
  final SystemInfo system;
  final List<String> onlineSources;
  final bool localMode;
  final bool serverUpdateSupported;

  factory Bootstrap.fromJson(Map<String, dynamic> json) {
    final access = asJsonMap(json['access']);
    final capabilities = asJsonMap(json['capabilities']);
    final system = SystemInfo.fromJson(asJsonMap(json['system']));
    return Bootstrap(
      version: asString(json['version'], system.version),
      bound: asBool(json['bound']),
      bindingPromptSeen: asBool(json['binding_prompt_seen']),
      lan: asBool(access['lan'], true),
      library: LibraryEvent.fromJson(asJsonMap(json['library'])),
      favorites: asJsonList(
        json['favorites'],
      ).map((item) => Track.fromJson(asJsonMap(item))).toList(growable: false),
      player: PlayerState.fromJson(asJsonMap(json['player'])),
      devices: DevicesPayload.fromJson(asJsonMap(json['devices'])),
      settings: Settings.fromJson(asJsonMap(json['settings'])),
      system: system,
      onlineSources: asJsonList(
        capabilities['online_sources'],
      ).map((item) => item.toString()).toList(growable: false),
      localMode:
          asBool(json['local_mode']) ||
          asBool(capabilities['local_mode']) ||
          system.localMode,
      serverUpdateSupported: capabilities.containsKey('server_update')
          ? asBool(capabilities['server_update'], true)
          : system.updateSupported,
    );
  }
}

class TracksResponse {
  const TracksResponse({
    required this.playlist,
    required this.total,
    required this.tracks,
  });

  final String playlist;
  final int total;
  final List<Track> tracks;

  factory TracksResponse.fromJson(Map<String, dynamic> json) {
    return TracksResponse(
      playlist: asString(json['playlist']),
      total: asInt(json['total']),
      tracks: asJsonList(
        json['tracks'],
      ).map((item) => Track.fromJson(asJsonMap(item))).toList(growable: false),
    );
  }
}

class SearchResponse {
  const SearchResponse({
    required this.query,
    required this.source,
    required this.total,
    required this.results,
    this.page = 1,
    this.limit = 24,
    this.hasMore = false,
    this.warnings = const <String>[],
  });

  final String query;
  final String source;
  final int total;
  final List<Track> results;
  final int page;
  final int limit;
  final bool hasMore;
  final List<String> warnings;

  factory SearchResponse.fromJson(Map<String, dynamic> json) {
    return SearchResponse(
      query: asString(json['query']),
      source: asString(json['source']),
      total: asInt(json['total']),
      results: asJsonList(
        json['results'],
      ).map((item) => Track.fromJson(asJsonMap(item))).toList(growable: false),
      page: asInt(json['page'], 1),
      limit: asInt(json['limit'], 24),
      hasMore: asBool(json['has_more']),
      warnings: asJsonList(
        json['warnings'],
      ).map((item) => item.toString()).toList(growable: false),
    );
  }
}

class DownloadDirsResponse {
  const DownloadDirsResponse({required this.dirs, required this.defaultDir});

  final List<String> dirs;
  final String defaultDir;

  factory DownloadDirsResponse.fromJson(Map<String, dynamic> json) {
    return DownloadDirsResponse(
      dirs: asJsonList(
        json['dirs'],
      ).map((item) => item.toString()).toList(growable: false),
      defaultDir: asString(json['default_dir']),
    );
  }
}

class DownloadResponse {
  const DownloadResponse({
    required this.ok,
    required this.directory,
    required this.filename,
    required this.relativePath,
  });

  final bool ok;
  final String directory;
  final String filename;
  final String relativePath;

  factory DownloadResponse.fromJson(Map<String, dynamic> json) {
    return DownloadResponse(
      ok: asBool(json['ok'], true),
      directory: asString(json['directory']),
      filename: asString(json['filename']),
      relativePath: asString(json['relative_path']),
    );
  }
}

enum PlayMode { sequence, repeatAll, repeatOne, shuffle }

extension PlayModeX on PlayMode {
  String get wireName {
    switch (this) {
      case PlayMode.sequence:
        return 'sequence';
      case PlayMode.repeatAll:
        return 'repeat_all';
      case PlayMode.repeatOne:
        return 'repeat_one';
      case PlayMode.shuffle:
        return 'shuffle';
    }
  }

  String get label {
    switch (this) {
      case PlayMode.sequence:
        return '顺序播放';
      case PlayMode.repeatAll:
        return '列表循环';
      case PlayMode.repeatOne:
        return '单曲循环';
      case PlayMode.shuffle:
        return '随机播放';
    }
  }

  PlayMode get next {
    switch (this) {
      case PlayMode.sequence:
        return PlayMode.repeatAll;
      case PlayMode.repeatAll:
        return PlayMode.repeatOne;
      case PlayMode.repeatOne:
        return PlayMode.shuffle;
      case PlayMode.shuffle:
        return PlayMode.sequence;
    }
  }

  static PlayMode parse(dynamic value) {
    switch (asString(value)) {
      case 'repeat_all':
        return PlayMode.repeatAll;
      case 'repeat_one':
        return PlayMode.repeatOne;
      case 'shuffle':
        return PlayMode.shuffle;
      case 'sequence':
      default:
        return PlayMode.sequence;
    }
  }
}

enum OutputTarget { local, speaker }

extension OutputTargetX on OutputTarget {
  /// The Go API kept the web name `browser` for client-side playback.
  String get wireName => this == OutputTarget.speaker ? 'speaker' : 'browser';

  String get label => this == OutputTarget.speaker ? '小爱音箱' : '本机播放';

  static OutputTarget parse(dynamic value) {
    return asString(value) == 'speaker'
        ? OutputTarget.speaker
        : OutputTarget.local;
  }
}

class PlayerState {
  const PlayerState({
    required this.target,
    required this.playing,
    required this.track,
    required this.queue,
    required this.index,
    required this.mode,
    required this.volume,
    required this.position,
    required this.duration,
    required this.playToken,
    required this.updatedAt,
    this.deviceDid,
    this.queueProvided = true,
  });

  final OutputTarget target;
  final String? deviceDid;
  final bool playing;
  final Track? track;
  final List<Track> queue;
  final int index;
  final PlayMode mode;
  final int volume;
  final double position;
  final double duration;
  final int playToken;
  final String updatedAt;

  /// False when the server returned a compact player state without the queue
  /// field; callers should keep their existing queue in that case.
  final bool queueProvided;

  static const PlayerState empty = PlayerState(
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

  factory PlayerState.fromJson(Map<String, dynamic> json) {
    final queueProvided = json.containsKey('queue') && json['queue'] != null;
    final queue = queueProvided
        ? asJsonList(json['queue'])
              .map((item) => Track.fromJson(asJsonMap(item)))
              .toList(growable: false)
        : const <Track>[];
    final rawTrack = json['track'];
    return PlayerState(
      target: OutputTargetX.parse(json['target']),
      deviceDid: Track._optionalString(json['device_did']),
      playing: asBool(json['playing']),
      track: rawTrack == null ? null : Track.fromJson(asJsonMap(rawTrack)),
      queue: queue,
      index: asInt(json['index']),
      mode: PlayModeX.parse(json['mode']),
      volume: asInt(json['volume'], 70).clamp(0, 100),
      position: asDouble(json['position']),
      duration: asDouble(json['duration']),
      playToken: asInt(json['play_token']),
      updatedAt: asString(json['updated_at']),
      queueProvided: queueProvided,
    );
  }

  PlayerState copyWith({
    OutputTarget? target,
    String? deviceDid,
    bool? playing,
    Track? track,
    List<Track>? queue,
    int? index,
    PlayMode? mode,
    int? volume,
    double? position,
    double? duration,
    int? playToken,
    String? updatedAt,
    bool? queueProvided,
    bool clearTrack = false,
  }) {
    return PlayerState(
      target: target ?? this.target,
      deviceDid: deviceDid ?? this.deviceDid,
      playing: playing ?? this.playing,
      track: clearTrack ? null : (track ?? this.track),
      queue: queue ?? this.queue,
      index: index ?? this.index,
      mode: mode ?? this.mode,
      volume: volume ?? this.volume,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      playToken: playToken ?? this.playToken,
      updatedAt: updatedAt ?? this.updatedAt,
      queueProvided: queueProvided ?? this.queueProvided,
    );
  }

  double get effectiveDuration {
    if (duration > 0) return duration;
    final trackDuration = track?.duration ?? 0;
    return trackDuration > 0 ? trackDuration : 0;
  }
}

class SseEvent {
  const SseEvent(this.event, this.data);

  final String event;
  final String data;
}

Map<String, dynamic> decodeJsonMap(String text) {
  final decoded = jsonDecode(text);
  if (decoded is Map<String, dynamic>) return decoded;
  if (decoded is Map) return Map<String, dynamic>.from(decoded);
  return <String, dynamic>{};
}
