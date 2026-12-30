import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_info.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import '../services/audio_cache.dart';
import '../services/audio_diagnostics.dart';
import '../services/audio_engine.dart';
import '../services/background_playback.dart';
import '../services/client_log.dart';
import '../theme.dart';
import '../utils/format.dart';

enum AppStage { booting, needServer, needAuth, ready }

enum AppSection { library, search, queue, settings, admin }

enum _FailureSkipOutcome { applied, stopped, invalidated }

class ToastEvent {
  const ToastEvent(this.message, {this.error = false});
  final String message;
  final bool error;
}

typedef CacheDirectoryProvider = Future<Directory> Function();
typedef AudioEngineFactory = Future<AudioEngine> Function();

class AppController extends ChangeNotifier {
  AppController({
    Future<SharedPreferences> Function()? preferencesLoader,
    http.Client Function()? apiClientFactory,
    http.Client Function()? sseClientFactory,
    http.Client? cacheClient,
    AudioEngineFactory? audioEngineFactory,
    CacheDirectoryProvider? cacheDirectoryProvider,
    BackgroundPlaybackService? backgroundPlayback,
    ClientLogService? logger,
  }) : _log = logger ?? ClientLogService.instance,
       _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
       _apiClientFactory = apiClientFactory ?? http.Client.new,
       _sseClientFactory = sseClientFactory ?? http.Client.new,
       _cacheClient = cacheClient,
       _audioEngineFactory =
           audioEngineFactory ??
           (() => SoLoudAudioEngine.create(logger: logger)),
       _cacheDirectoryProvider =
           cacheDirectoryProvider ?? _defaultCacheDirectory,
       _backgroundPlayback =
           backgroundPlayback ??
           createBackgroundPlaybackService(logger: logger) {
    _backgroundPlayback.setActionHandler(_handleBackgroundPlaybackAction);
  }

  static const _kServerUrl = 'mhm_server_url';
  static const _kCookie = 'mhm_session_cookie';
  static const _kCsrf = 'mhm_csrf_token';
  static const _kUsername = 'mhm_last_username';
  static const _kCacheLimit = 'mhm_cache_limit_bytes';
  static const _kTheme = 'mhm_ui_theme';
  static const int mib = 1024 * 1024;
  static const List<int> cacheLimitChoicesBytes = <int>[
    256 * mib,
    512 * mib,
    1024 * mib,
    2048 * mib,
    4096 * mib,
  ];

  final ClientLogService _log;
  final Future<SharedPreferences> Function() _preferencesLoader;
  final http.Client Function() _apiClientFactory;
  final http.Client Function() _sseClientFactory;
  http.Client? _cacheClient;
  final AudioEngineFactory _audioEngineFactory;
  final CacheDirectoryProvider _cacheDirectoryProvider;
  final BackgroundPlaybackService _backgroundPlayback;

  ClientLogService get clientLogs => _log;

  SharedPreferences? _prefs;
  ApiClient? _api;
  AudioCache? _cache;
  AudioEngine? _engine;
  StreamSubscription<Duration>? _enginePositionSub;
  StreamSubscription<Duration>? _engineDurationSub;
  StreamSubscription<void>? _engineCompleteSub;
  StreamSubscription<AudioSpectrum>? _engineSpectrumSub;
  StreamSubscription<SseEvent>? _eventsSub;
  Timer? _reconnectTimer;
  Timer? _progressTicker;
  Timer? _libraryReloadTimer;
  Timer? _volumeDebounce;

  final StreamController<ToastEvent> _toastController =
      StreamController<ToastEvent>.broadcast();
  final ValueNotifier<double> progressNotifier = ValueNotifier<double>(0);
  final ValueNotifier<AudioSpectrum> spectrumNotifier =
      ValueNotifier<AudioSpectrum>(const AudioSpectrum.empty());

  AppStage _stage = AppStage.booting;
  String? _bootError;
  String _savedServerUrl = '';
  String _savedCookie = '';
  String _savedCsrf = '';
  String _lastUsername = '';
  int _cacheLimitBytes = 512 * mib;
  AppThemeId _themeId = AppThemes.defaultTheme.id;
  String? _cacheError;

  AuthStatus? _authStatus;
  Bootstrap? _bootstrap;
  String _version = '';
  SystemInfo _system = const SystemInfo();
  Settings _settings = const Settings();
  bool _bound = false;
  bool _bootstrapLan = true;
  List<String> _onlineSources = const <String>['netease'];

  PlayerState _player = PlayerState.empty;
  DateTime _playerReceivedAt = DateTime.now();
  List<Playlist> _playlists = const <Playlist>[];
  LibraryStatus _libraryStatus = const LibraryStatus();
  List<Track> _favorites = const <Track>[];
  DevicesPayload _devices = const DevicesPayload();

  String _selectedPlaylistId = 'all';
  int _mediaMetaRevision = 0;
  List<Track> _tracks = const <Track>[];
  int _tracksTotal = 0;
  bool _tracksLoading = false;
  String? _tracksError;
  String _libraryFilter = '';
  int _tracksRequestSeq = 0;

  List<PluginInfo> _plugins = const <PluginInfo>[];
  String _searchQuery = '';
  String _searchSource = 'all';
  List<Track> _searchResults = const <Track>[];
  bool _searching = false;
  int _searchRequestSeq = 0;

  bool _realtimeConnected = false;
  bool _realtimeEverConnected = false;
  int _eventsGeneration = 0;
  int _reconnectAttempt = 0;

  // Local playback / cache state.
  String? _loadedKey;
  String? _loadedPath;
  String? _loadedMime;
  bool _loadedFromCache = false;
  String? _preparingKey;
  Track? _preparingTrack;
  int _preparingReceived = 0;
  int? _preparingTotal;
  DateTime _lastCacheNotify = DateTime.fromMillisecondsSinceEpoch(0);
  int _prepareGeneration = 0;
  String? _prefetchingKey;
  String? _failedKey;
  final Set<String> _failedTrackIds = <String>{};
  bool _failureSkipPending = false;
  String? _lastAppliedSkipTrackId;
  int _playbackIntent = 0;
  bool _enginePlaying = false;
  double _localPosition = 0;
  double _localDuration = 0;
  DateTime _lastSyncAt = DateTime.now();
  bool _autoNextPending = false;
  int? _volumeOverride;
  int _volumeSeq = 0;
  int _lastNonZeroVolume = 70;
  bool _handlingUnauthorized = false;
  bool _cacheClearing = false;
  bool _disposed = false;
  bool _backgroundPlaybackActive = false;
  bool _backgroundPlaybackStopped = false;
  bool _notificationPermissionWarned = false;
  DateTime? _lastBackgroundPlaybackUpdate;

  // --- Read-only state exposed to the UI -----------------------------------

  AppStage get stage => _stage;
  String? get bootError => _bootError;
  String get savedServerUrl => _savedServerUrl;
  String get lastUsername => _lastUsername;
  AppThemeId get themeId => _themeId;
  AuthStatus? get authStatus => _authStatus;
  ApiClient? get api => _api;
  bool get isLan => _authStatus?.lan ?? _bootstrapLan;
  Bootstrap? get bootstrap => _bootstrap;
  bool get bound => _bound && _bootstrapLan;
  bool get canUseSpeaker => isLan && bound;
  bool get realtimeConnected => _realtimeConnected;
  bool get realtimeEverConnected => _realtimeEverConnected;
  String get version => _version;
  SystemInfo get system => _system;
  Settings get settings => _settings;
  List<String> get onlineSources => _onlineSources;
  List<Playlist> get playlists => _playlists;
  LibraryStatus get libraryStatus => _libraryStatus;
  List<Track> get favorites => _favorites;
  Set<String> get favoriteIds => _favorites.map((track) => track.id).toSet();
  DevicesPayload get devices => _devices;
  PlayerState get player => _player;
  List<Track> get tracks => _tracks;
  int get tracksTotal => _tracksTotal;
  bool get tracksLoading => _tracksLoading;
  String? get tracksError => _tracksError;
  String get selectedPlaylistId => _selectedPlaylistId;
  int get mediaMetaRevision => _mediaMetaRevision;
  String get libraryFilter => _libraryFilter;
  List<PluginInfo> get plugins => _plugins;
  String get searchQuery => _searchQuery;
  String get searchSource => _searchSource;
  List<Track> get searchResults => _searchResults;
  bool get searching => _searching;
  Stream<ToastEvent> get toasts => _toastController.stream;
  int get cacheLimitBytes => _cacheLimitBytes;
  String? get cacheError => _cacheError;
  bool get cacheClearing => _cacheClearing;
  String get cacheDirectoryPath => _cache?.directory.path ?? '';

  OutputTarget get activeTarget => _player.target;

  /// The target a new play command will use. Remote clients are always local.
  OutputTarget get effectiveSelectionTarget {
    if (!canUseSpeaker) return OutputTarget.local;
    return _player.target;
  }

  bool get canUseSpeakerSelection =>
      canUseSpeaker && _devices.devices.isNotEmpty;

  Playlist? get selectedPlaylist {
    for (final playlist in _playlists) {
      if (playlist.id == _selectedPlaylistId) return playlist;
    }
    return null;
  }

  List<Track> get filteredTracks {
    final query = _libraryFilter.trim().toLowerCase();
    if (query.isEmpty) return _tracks;
    final tokens = query
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList();
    return _tracks
        .where((track) {
          final haystack = [
            track.title,
            track.artist,
            track.album,
            track.filename,
            track.playlistName,
          ].join('\n').toLowerCase();
          return tokens.every(haystack.contains);
        })
        .toList(growable: false);
  }

  void markMediaMetaChanged() {
    _mediaMetaRevision += 1;
    notifyListeners();
  }

  void applyLocalCover(String trackId, String coverUrl) {
    Track updated(Track track) {
      if (track.id != trackId) return track;
      final json = track.toJson();
      json['cover'] = coverUrl;
      return Track.fromJson(json);
    }

    _tracks = _tracks.map(updated).toList(growable: false);
    _favorites = _favorites.map(updated).toList(growable: false);
    final player = _player;
    _player = player.copyWith(
      track: player.track == null ? null : updated(player.track!),
      queue: player.queue.map(updated).toList(growable: false),
    );
    notifyListeners();
  }

  bool isFavorite(Track track) => _favorites.any((item) => item.id == track.id);
  bool isTrackCached(Track track) => _cache?.isCached(track) ?? false;

  List<CacheEntry> get cacheEntries =>
      _cache?.snapshot().entries ?? const <CacheEntry>[];
  int get cacheTotalBytes => _cache?.totalBytes ?? 0;

  bool get isPreparingCurrent =>
      _preparingKey != null &&
      _player.target == OutputTarget.local &&
      _player.track != null &&
      _playbackKey(_player) == _preparingKey;

  Track? get preparingTrack => isPreparingCurrent ? _preparingTrack : null;
  int get preparingReceivedBytes => isPreparingCurrent ? _preparingReceived : 0;
  int? get preparingTotalBytes => isPreparingCurrent ? _preparingTotal : null;
  double? get preparingProgress {
    if (!isPreparingCurrent) return null;
    final total = _preparingTotal;
    if (total == null || total <= 0) return null;
    return (_preparingReceived / total).clamp(0.0, 1.0);
  }

  bool get loadedFromCache =>
      _loadedKey != null &&
      _loadedFromCache &&
      _player.target == OutputTarget.local;
  String? get loadedPath => _loadedPath;
  String? get loadedMime => _loadedMime;

  bool get autoNextPending => _autoNextPending;
  bool get hasActivePlayback => _player.track != null;
  int get displayVolume => (_volumeOverride ?? _player.volume).clamp(0, 100);
  double get displayDuration {
    if (_player.target == OutputTarget.local &&
        _loadedKey != null &&
        _localDuration > 0) {
      return _localDuration;
    }
    return _player.effectiveDuration;
  }

  // --- Lifecycle -----------------------------------------------------------

  static Future<Directory> _defaultCacheDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'audio_cache'));
  }

  static int defaultCacheLimitBytes() {
    if (defaultTargetPlatform == TargetPlatform.android) return 512 * mib;
    return 2048 * mib;
  }

  /// Called when the app returns to the foreground. Re-syncs notification
  /// state (retrying a foreground service start that may have been blocked
  /// while backgrounded), re-checks notification permission and restores SSE.
  void onAppResumed() {
    if (_disposed) return;
    if (_stage != AppStage.ready) return;
    _log.info(ClientLogCategory.lifecycle, '应用回到前台');
    unawaited(_requestNotificationPermission());
    _syncBackgroundPlayback(force: true);
    if (!_realtimeConnected) {
      _startEvents();
    }
  }

  Future<void> initialize() async {
    _log.info(
      ClientLogCategory.lifecycle,
      '客户端启动',
      fields: <String, Object?>{
        'version': kClientVersion,
        'platform': Platform.operatingSystem,
        'platform_version': Platform.operatingSystemVersion,
      },
    );
    try {
      _prefs = await _preferencesLoader();
      _savedServerUrl = _prefs?.getString(_kServerUrl) ?? '';
      _savedCookie = _prefs?.getString(_kCookie) ?? '';
      _savedCsrf = _prefs?.getString(_kCsrf) ?? '';
      _lastUsername = _prefs?.getString(_kUsername) ?? '';
      _cacheLimitBytes =
          _prefs?.getInt(_kCacheLimit) ?? defaultCacheLimitBytes();
      if (_cacheLimitBytes < 64 * mib) {
        _cacheLimitBytes = defaultCacheLimitBytes();
      }
      final storedTheme = AppThemeId.fromStorage(_prefs?.getString(_kTheme));
      if (storedTheme != _themeId) {
        _themeId = storedTheme;
        notifyListeners();
      }
      _log.debug(
        ClientLogCategory.app,
        '已读取本地配置',
        fields: <String, Object?>{
          'server': _savedServerUrl.isEmpty ? '' : _savedServerUrl,
          'has_session': _savedCookie.isNotEmpty,
          'cache_limit_bytes': _cacheLimitBytes,
          'theme': _themeId.storageValue,
        },
      );

      await _initializeAudioServices();

      if (_savedServerUrl.isEmpty) {
        _log.info(ClientLogCategory.lifecycle, '尚未配置服务器地址，等待用户连接');
        _stage = AppStage.needServer;
        notifyListeners();
        return;
      }

      final api = ApiClient(
        baseUrl: _savedServerUrl,
        client: _apiClientFactory(),
        sseClientFactory: _sseClientFactory,
        logger: _log,
        onUnauthorized: _handleUnauthorized,
        onSessionChanged: _handleSessionChanged,
      );
      api.setSession(cookie: _savedCookie, csrf: _savedCsrf);
      _api = api;

      final status = await api.authStatus();
      _authStatus = status;
      _log.info(
        ClientLogCategory.auth,
        '启动时恢复会话状态',
        fields: <String, Object?>{
          'server': _savedServerUrl,
          'authenticated': status.authenticated,
          'configured': status.configured,
          'lan': status.lan,
        },
      );
      if (status.authenticated) {
        await _enterApp();
      } else {
        _stage = AppStage.needAuth;
        notifyListeners();
      }
    } catch (e, stackTrace) {
      _log.error(
        ClientLogCategory.app,
        '客户端初始化失败: $e',
        fields: <String, Object?>{
          'server': _savedServerUrl,
          'stack': stackTrace.toString(),
        },
      );
      _stage = AppStage.needServer;
      _bootError = _errorMessage(e, '连接服务器失败');
      notifyListeners();
    }
  }

  Future<void> _initializeAudioServices() async {
    if (_cache == null) {
      try {
        final dir = await _cacheDirectoryProvider();
        _cacheClient ??= http.Client();
        _cache = await AudioCache.open(
          directoryPath: dir.path,
          client: _cacheClient!,
          uriResolver: (raw) => _api?.absoluteUri(raw),
          headersProvider: () => _api?.authHeaders ?? const <String, String>{},
          maxBytes: _cacheLimitBytes,
          logger: _log,
        );
        _cacheError = null;
        _log.info(
          ClientLogCategory.cache,
          '音频缓存已就绪',
          fields: <String, Object?>{
            'directory': dir.path,
            'max_bytes': _cache!.maxBytes,
            'entries': _cache!.count,
            'total_bytes': _cache!.totalBytes,
          },
        );
      } catch (e, stackTrace) {
        _cacheError = '本地缓存不可用：${_errorMessage(e, '初始化失败')}';
        _log.error(
          ClientLogCategory.cache,
          '音频缓存初始化失败: $_cacheError',
          fields: <String, Object?>{'stack': stackTrace.toString()},
        );
      }
    }
    if (_engine == null) {
      try {
        final engine = await _audioEngineFactory();
        _engine = engine;
        _enginePositionSub = engine.onPosition.listen(_onEnginePosition);
        _engineDurationSub = engine.onDuration.listen(_onEngineDuration);
        _engineCompleteSub = engine.onComplete.listen(
          (_) => _onEngineComplete(),
        );
        _engineSpectrumSub = engine.onSpectrum.listen((spectrum) {
          if (!_disposed) spectrumNotifier.value = spectrum;
        });
      } catch (e, stackTrace) {
        // Browsing remains available even when no audio output exists.
        _log.warn(
          ClientLogCategory.audio,
          '音频引擎初始化失败，本机播放不可用: $e',
          fields: <String, Object?>{'stack': stackTrace.toString()},
        );
      }
    }
  }

  void _handleSessionChanged(String cookie, String csrf) {
    _savedCookie = cookie;
    _savedCsrf = csrf;
    final prefs = _prefs;
    if (prefs == null) return;
    unawaited(prefs.setString(_kCookie, cookie));
    unawaited(prefs.setString(_kCsrf, csrf));
  }

  Future<AuthStatus> connectToServer(String rawUrl) async {
    final normalized = ApiClient.normalizeBaseUrl(rawUrl);
    _log.info(
      ClientLogCategory.auth,
      '开始连接服务器',
      fields: <String, Object?>{'server': normalized},
    );
    _bootError = null;
    final sameServer = normalized == _savedServerUrl;
    _cancelEvents();
    _stopLocalPlayback(resetState: true);
    _api?.close();

    final api = ApiClient(
      baseUrl: normalized,
      client: _apiClientFactory(),
      sseClientFactory: _sseClientFactory,
      logger: _log,
      onUnauthorized: _handleUnauthorized,
      onSessionChanged: _handleSessionChanged,
    );
    if (sameServer) {
      api.setSession(cookie: _savedCookie, csrf: _savedCsrf);
    }
    _api = api;

    try {
      Map<String, dynamic> health;
      try {
        health = await api.health();
      } catch (e) {
        if (e is ApiError) {
          throw ApiError('无法连接服务器：${e.message}', e.status);
        }
        rethrow;
      }
      if (asString(health['status']) != 'ok') {
        throw ApiError('该地址不是 MiniHomeMusic 服务', 0);
      }
      _log.debug(
        ClientLogCategory.network,
        '服务器健康检查通过',
        fields: <String, Object?>{'server': normalized},
      );

      final status = await api.authStatus();
      _savedServerUrl = normalized;
      _authStatus = status;
      await _prefs?.setString(_kServerUrl, normalized);
      _bootError = null;
      _log.info(
        ClientLogCategory.auth,
        '已连接服务器',
        fields: <String, Object?>{
          'server': normalized,
          'authenticated': status.authenticated,
          'configured': status.configured,
          'lan': status.lan,
        },
      );

      if (status.authenticated) {
        await _enterApp();
      } else {
        _stage = AppStage.needAuth;
        notifyListeners();
      }
      return status;
    } catch (e, stackTrace) {
      _log.error(
        ClientLogCategory.auth,
        '连接服务器失败: ${_errorMessage(e, '连接服务器失败')}',
        fields: <String, Object?>{
          'server': normalized,
          'stack': stackTrace.toString(),
        },
      );
      _stage = AppStage.needServer;
      _bootError = _errorMessage(e, '连接服务器失败');
      notifyListeners();
      rethrow;
    }
  }

  Future<void> login(String username, String password) async {
    final api = _api;
    if (api == null) throw ApiError('请先连接服务器', 0);
    _log.info(
      ClientLogCategory.auth,
      '尝试登录',
      fields: <String, Object?>{'username': username.trim()},
    );
    try {
      final status = await api.login(username.trim(), password);
      _authStatus = status;
      _lastUsername = username.trim();
      await _prefs?.setString(_kUsername, _lastUsername);
      _log.info(
        ClientLogCategory.auth,
        '登录成功',
        fields: <String, Object?>{'username': _lastUsername},
      );
      await _enterApp();
    } catch (e) {
      _log.warn(
        ClientLogCategory.auth,
        '登录失败: ${_errorMessage(e, '登录失败')}',
        fields: <String, Object?>{'username': username.trim()},
      );
      rethrow;
    }
  }

  Future<void> setup(String username, String password) async {
    final api = _api;
    if (api == null) throw ApiError('请先连接服务器', 0);
    _log.info(
      ClientLogCategory.auth,
      '初始化管理员账号',
      fields: <String, Object?>{'username': username.trim()},
    );
    try {
      final status = await api.setup(username.trim(), password);
      _authStatus = status;
      _lastUsername = username.trim();
      await _prefs?.setString(_kUsername, _lastUsername);
      _log.info(
        ClientLogCategory.auth,
        '管理员账号创建成功',
        fields: <String, Object?>{'username': _lastUsername},
      );
      await _enterApp();
    } catch (e) {
      _log.warn(
        ClientLogCategory.auth,
        '初始化管理员账号失败: ${_errorMessage(e, '初始化失败')}',
      );
      rethrow;
    }
  }

  Future<void> _enterApp() async {
    final api = _api;
    if (api == null) return;
    final boot = await api.bootstrap();
    _applyBootstrapData(boot);
    _stage = AppStage.ready;
    _bootError = null;
    _log.info(
      ClientLogCategory.lifecycle,
      '进入主界面',
      fields: <String, Object?>{
        'server_version': boot.version,
        'lan': boot.lan,
        'bound': boot.bound,
        'playlists': boot.library.playlists.length,
        'favorites': boot.favorites.length,
        'devices': boot.devices.devices.length,
      },
    );

    _applyPlayerState(boot.player, notify: false);
    if (boot.player.target == OutputTarget.speaker &&
        !boot.player.playing &&
        isLan &&
        bound) {
      try {
        final state = await api.setTarget(OutputTarget.local);
        _applyPlayerState(state, notify: false);
      } catch (e) {
        // Keep the server state when the reset cannot be performed.
        _log.debug(
          ClientLogCategory.playback,
          '启动时将输出目标重置为本机播放失败: $e',
        );
      }
    }
    notifyListeners();

    unawaited(_loadTracks(_selectedPlaylistId));
    unawaited(loadPlugins());
    unawaited(_requestNotificationPermission());
    _startEvents();
  }

  void _applyBootstrapData(Bootstrap boot) {
    _bootstrap = boot;
    _version = boot.version;
    _system = boot.system;
    _settings = boot.settings;
    _bound = boot.bound;
    _bootstrapLan = boot.lan;
    _onlineSources = boot.onlineSources.isEmpty
        ? const <String>['netease']
        : boot.onlineSources;
    _libraryStatus = boot.library.status;
    _playlists = boot.library.playlists;
    _favorites = boot.favorites;
    _devices = boot.devices;
    if (_playlists.isNotEmpty &&
        !_playlists.any((playlist) => playlist.id == _selectedPlaylistId)) {
      _selectedPlaylistId = _playlists.any((playlist) => playlist.id == 'all')
          ? 'all'
          : _playlists.first.id;
    }
  }

  Future<AuthStatus?> refreshAuthStatus() async {
    final api = _api;
    if (api == null) return null;
    try {
      final status = await api.authStatus();
      _authStatus = status;
      notifyListeners();
      return status;
    } catch (e) {
      _log.warn(ClientLogCategory.auth, '刷新账号状态失败: $e');
      _emitToast(_errorMessage(e, '刷新账号状态失败'), error: true);
      return null;
    }
  }

  void applySettingsUpdate(
    Settings settings, {
    SystemInfo? system,
    bool? bound,
  }) {
    _settings = settings;
    if (system != null) _system = system;
    if (bound != null) _bound = bound;
    notifyListeners();
  }

  Future<void> refreshBootstrap() async {
    final api = _api;
    if (api == null) return;
    try {
      final boot = await api.bootstrap();
      if (_disposed) return;
      _applyBootstrapData(boot);
      _applyPlayerState(boot.player);
      unawaited(_loadTracks(_selectedPlaylistId, silent: true));
      unawaited(loadPlugins());
      _emitToast('已刷新服务端状态');
      notifyListeners();
    } catch (e) {
      _log.warn(ClientLogCategory.network, '刷新服务端状态失败: $e');
      _emitToast(_errorMessage(e, '刷新状态失败'), error: true);
    }
  }

  Future<void> refreshDevices() async {
    final api = _api;
    if (api == null) return;
    try {
      _devices = await api.refreshDevices();
      if (_devices.selectedDid.isNotEmpty) {
        _settings = _settings.copyWith(deviceDid: _devices.selectedDid);
      }
      _log.info(
        ClientLogCategory.library,
        '设备列表已刷新',
        fields: <String, Object?>{'devices': _devices.devices.length},
      );
      _emitToast(_devices.devices.isEmpty ? '暂未发现小爱音箱' : '已刷新设备列表');
      notifyListeners();
    } catch (e) {
      _log.warn(ClientLogCategory.library, '刷新设备失败: $e');
      _emitToast(_errorMessage(e, '刷新设备失败'), error: true);
    }
  }

  Future<void> logout() async {
    final api = _api;
    if (api != null) {
      try {
        await api.logout();
      } catch (e) {
        _log.debug(ClientLogCategory.auth, '服务端退出登录失败，继续清理本地会话: $e');
        api.clearSession();
      }
    }
    _cancelEvents();
    _stopLocalPlayback(resetState: true);
    _resetBootData();
    _authStatus =
        (_authStatus ??
                const AuthStatus(configured: true, authenticated: false))
            .copyWith(authenticated: false, clearSession: true);
    _stage = AppStage.needAuth;
    _bootError = null;
    _log.info(ClientLogCategory.auth, '已退出登录');
    _emitToast('已退出登录');
    notifyListeners();
  }

  Future<void> logoutAllSessions() async {
    final api = _api;
    if (api != null) {
      try {
        await api.logoutAll();
      } catch (e) {
        _log.debug(ClientLogCategory.auth, '服务端退出全部设备失败，继续清理本地会话: $e');
        api.clearSession();
      }
    }
    _cancelEvents();
    _stopLocalPlayback(resetState: true);
    _resetBootData();
    _authStatus =
        (_authStatus ??
                const AuthStatus(configured: true, authenticated: false))
            .copyWith(authenticated: false, clearSession: true);
    _stage = AppStage.needAuth;
    _bootError = null;
    _log.info(ClientLogCategory.auth, '已退出全部设备');
    _emitToast('已退出全部设备');
    notifyListeners();
  }

  Future<void> disconnectServer() async {
    final api = _api;
    if (api != null) {
      try {
        await api.logout();
      } catch (e) {
        _log.debug(ClientLogCategory.auth, '退出登录失败，继续断开服务器: $e');
        api.clearSession();
      }
      api.close();
    }
    _api = null;
    _cancelEvents();
    _stopLocalPlayback(resetState: true);
    _resetBootData();
    _savedServerUrl = '';
    _savedCookie = '';
    _savedCsrf = '';
    _authStatus = null;
    _stage = AppStage.needServer;
    _bootError = null;
    await _prefs?.setString(_kServerUrl, '');
    await _prefs?.setString(_kCookie, '');
    await _prefs?.setString(_kCsrf, '');
    _log.info(ClientLogCategory.auth, '已断开服务器连接');
    notifyListeners();
  }

  void _resetBootData() {
    _bootstrap = null;
    _version = '';
    _system = const SystemInfo();
    _settings = const Settings();
    _bound = false;
    _bootstrapLan = true;
    _libraryStatus = const LibraryStatus();
    _playlists = const <Playlist>[];
    _favorites = const <Track>[];
    _devices = const DevicesPayload();
    _tracks = const <Track>[];
    _tracksTotal = 0;
    _tracksLoading = false;
    _tracksError = null;
    _libraryFilter = '';
    _selectedPlaylistId = 'all';
    _plugins = const <PluginInfo>[];
    _searchQuery = '';
    _searchSource = 'all';
    _searchResults = const <Track>[];
    _searching = false;
    _realtimeConnected = false;
    _realtimeEverConnected = false;
    _volumeOverride = null;
    _failedKey = null;
    _resetFailureTracking();
  }

  void _handleUnauthorized() {
    if (_handlingUnauthorized || _disposed) return;
    _handlingUnauthorized = true;
    try {
      _cancelEvents();
      _stopLocalPlayback(resetState: true);
      _resetBootData();
      _authStatus =
          (_authStatus ??
                  const AuthStatus(configured: true, authenticated: false))
              .copyWith(authenticated: false, clearSession: true);
      _stage = AppStage.needAuth;
      _bootError = null;
      _log.warn(ClientLogCategory.auth, '登录状态已失效，已清除本地会话');
      _emitToast('登录状态已失效，请重新登录', error: true);
      notifyListeners();
    } finally {
      _handlingUnauthorized = false;
    }
  }

  // --- SSE -----------------------------------------------------------------

  void _startEvents() {
    _cancelEvents();
    _realtimeConnected = false;
    _reconnectAttempt = 0;
    final generation = _eventsGeneration;
    _log.info(ClientLogCategory.sse, '开始连接实时事件流');
    _connectEvents(generation);
  }

  void _cancelEvents() {
    _eventsGeneration += 1;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _eventsSub?.cancel();
    _eventsSub = null;
    _api?.closeEvents();
    _realtimeConnected = false;
  }

  void _connectEvents(int generation) {
    if (generation != _eventsGeneration || _stage != AppStage.ready) return;
    final api = _api;
    if (api == null) return;
    try {
      final stream = api.connectEvents();
      _eventsSub = stream.listen(
        (event) {
          if (generation != _eventsGeneration) return;
          _onSseEvent(event);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (generation != _eventsGeneration) return;
          if (error is ApiError && error.isUnauthorized) {
            _log.warn(ClientLogCategory.sse, '实时事件流鉴权失败，需要重新登录');
            _handleUnauthorized();
            return;
          }
          final message = error is ApiError ? error.message : '$error';
          _log.warn(
            ClientLogCategory.sse,
            '实时事件流异常: $message',
            fields: <String, Object?>{
              if (error is ApiError && error.status > 0) 'status': error.status,
            },
          );
          _scheduleReconnect(generation);
        },
        onDone: () {
          if (generation != _eventsGeneration) return;
          _log.debug(ClientLogCategory.sse, '实时事件流连接关闭');
          _scheduleReconnect(generation);
        },
        cancelOnError: true,
      );
    } catch (e) {
      _log.warn(ClientLogCategory.sse, '创建实时事件流失败: $e');
      _scheduleReconnect(generation);
    }
  }

  void _markRealtimeConnected() {
    _reconnectAttempt = 0;
    if (!_realtimeConnected) {
      _realtimeConnected = true;
      _realtimeEverConnected = true;
      _log.info(ClientLogCategory.sse, '实时同步已连接');
      notifyListeners();
    }
  }

  void _scheduleReconnect(int generation) {
    if (generation != _eventsGeneration || _stage != AppStage.ready) return;
    if (_realtimeConnected) {
      _realtimeConnected = false;
      notifyListeners();
    }
    if (_reconnectTimer != null) return;
    final seconds = min(15, 2 << min(_reconnectAttempt, 3));
    _reconnectAttempt = min(_reconnectAttempt + 1, 4);
    _log.info(
      ClientLogCategory.sse,
      '实时同步断开，$seconds 秒后重连',
      fields: <String, Object?>{'attempt': _reconnectAttempt},
    );
    _reconnectTimer = Timer(Duration(seconds: seconds), () {
      _reconnectTimer = null;
      if (generation != _eventsGeneration || _stage != AppStage.ready) return;
      _connectEvents(generation);
    });
  }

  void _onSseEvent(SseEvent event) {
    _markRealtimeConnected();
    Map<String, dynamic> json;
    try {
      json = decodeJsonMap(event.data);
    } catch (e) {
      _log.debug(
        ClientLogCategory.sse,
        '解析实时事件数据失败',
        fields: <String, Object?>{'event': event.event, 'error': '$e'},
      );
      return;
    }
    switch (event.event) {
      case 'player':
        _applyPlayerState(PlayerState.fromJson(json));
        break;
      case 'devices':
        _devices = DevicesPayload.fromJson(json);
        if (_devices.selectedDid.isNotEmpty) {
          _settings = _settings.copyWith(deviceDid: _devices.selectedDid);
        }
        notifyListeners();
        break;
      case 'library':
        final library = LibraryEvent.fromJson(json);
        _libraryStatus = library.status;
        _playlists = library.playlists;
        if (_playlists.isNotEmpty &&
            !_playlists.any((playlist) => playlist.id == _selectedPlaylistId)) {
          _selectedPlaylistId =
              _playlists.any((playlist) => playlist.id == 'all')
              ? 'all'
              : _playlists.first.id;
          _tracks = const <Track>[];
          unawaited(_loadTracks(_selectedPlaylistId));
        } else if (!library.status.scanning) {
          _scheduleLibraryReload();
        }
        notifyListeners();
        break;
      default:
        _log.debug(
          ClientLogCategory.sse,
          '收到未知类型的实时事件',
          fields: <String, Object?>{'event': event.event},
        );
        break;
    }
  }

  void _scheduleLibraryReload() {
    _libraryReloadTimer?.cancel();
    _libraryReloadTimer = Timer(const Duration(milliseconds: 180), () {
      if (_stage != AppStage.ready) return;
      unawaited(_reloadLibraryData());
    });
  }

  void _syncTrackMediaMetadata() {
    final covers = <String, String>{};
    for (final track in _favorites) {
      if (track.cover.isNotEmpty) covers[track.id] = track.cover;
    }
    for (final track in _tracks) {
      if (track.cover.isNotEmpty) covers[track.id] = track.cover;
    }
    if (covers.isEmpty) return;
    var changed = false;
    Track update(Track track) {
      final cover = covers[track.id];
      if (cover == null || cover == track.cover) return track;
      changed = true;
      final json = track.toJson();
      json['cover'] = cover;
      return Track.fromJson(json);
    }

    final nextTracks = _tracks.map(update).toList(growable: false);
    final nextFavorites = _favorites.map(update).toList(growable: false);
    if (changed) {
      _tracks = nextTracks;
      _favorites = nextFavorites;
    }
    final player = _player;
    if (player.track != null) {
      final nextTrack = update(player.track!);
      final nextQueue = player.queue.map(update).toList(growable: false);
      if (changed) {
        _player = player.copyWith(track: nextTrack, queue: nextQueue);
      }
    }
  }

  Future<void> _reloadLibraryData() async {
    final api = _api;
    if (api == null) return;
    try {
      final favs = await api.favorites();
      _favorites = favs;
    } catch (e) {
      // Keep the previous favorites if the refresh fails.
      _log.debug(ClientLogCategory.library, '刷新收藏列表失败，保留原数据: $e');
    }
    _mediaMetaRevision += 1;
    if (!_tracksLoading) {
      await _loadTracks(_selectedPlaylistId, silent: true);
    } else {
      notifyListeners();
    }
  }

  // --- Library -------------------------------------------------------------

  void selectPlaylist(String playlistId) {
    if (playlistId == _selectedPlaylistId && _tracks.isNotEmpty) return;
    _selectedPlaylistId = playlistId;
    _libraryFilter = '';
    _tracks = const <Track>[];
    _tracksError = null;
    _tracksLoading = true;
    notifyListeners();
    unawaited(_loadTracks(playlistId));
  }

  void setLibraryFilter(String value) {
    if (_libraryFilter == value) return;
    _libraryFilter = value;
    notifyListeners();
  }

  Future<void> _loadTracks(String playlistId, {bool silent = false}) async {
    final api = _api;
    if (api == null) return;
    final seq = ++_tracksRequestSeq;
    if (!silent) {
      _tracksLoading = true;
      _tracksError = null;
      notifyListeners();
    }
    try {
      final response = await api.libraryTracks(playlistId);
      if (seq != _tracksRequestSeq || _disposed) return;
      _tracks = response.tracks;
      _tracksTotal = response.total > 0
          ? response.total
          : response.tracks.length;
      _tracksError = null;
      _syncTrackMediaMetadata();
      _log.debug(
        ClientLogCategory.library,
        '曲库歌曲列表已加载',
        fields: <String, Object?>{
          'playlist_id': playlistId,
          'count': _tracks.length,
          'total': _tracksTotal,
        },
      );
    } catch (e) {
      if (seq != _tracksRequestSeq || _disposed) return;
      if (silent) {
        _log.debug(
          ClientLogCategory.library,
          '后台刷新曲库歌曲失败: $e',
          fields: <String, Object?>{'playlist_id': playlistId},
        );
        return;
      }
      _log.warn(
        ClientLogCategory.library,
        '加载曲库歌曲失败: ${_errorMessage(e, '加载歌曲失败')}',
        fields: <String, Object?>{'playlist_id': playlistId},
      );
      _tracks = const <Track>[];
      _tracksTotal = 0;
      _tracksError = _errorMessage(e, '加载歌曲失败');
    } finally {
      if (seq == _tracksRequestSeq && !_disposed) {
        _tracksLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> retryLoadTracks() async {
    _tracksError = null;
    await _loadTracks(_selectedPlaylistId);
  }

  Future<void> refreshLibrary() async {
    if (_libraryStatus.scanning) return;
    _libraryStatus = LibraryStatus(
      scanning: true,
      tracks: _libraryStatus.tracks,
      lastScan: _libraryStatus.lastScan,
    );
    notifyListeners();
    try {
      await _api?.refreshLibrary();
      _log.info(ClientLogCategory.library, '已请求服务端重新扫描曲库');
    } catch (e) {
      _log.warn(
        ClientLogCategory.library,
        '刷新曲库失败: ${_errorMessage(e, '刷新曲库失败')}',
      );
      _libraryStatus = LibraryStatus(
        scanning: false,
        tracks: _libraryStatus.tracks,
        lastScan: _libraryStatus.lastScan,
        error: _errorMessage(e, '刷新曲库失败'),
      );
      notifyListeners();
      _emitToast(_errorMessage(e, '刷新曲库失败'), error: true);
    }
  }

  /// Applies the server playlist list and falls back to "all" when the
  /// currently selected playlist no longer exists.
  void _replacePlaylists(List<Playlist> next, {bool notify = true}) {
    _playlists = List<Playlist>.unmodifiable(next);
    if (_playlists.isNotEmpty &&
        !_playlists.any((playlist) => playlist.id == _selectedPlaylistId)) {
      _selectedPlaylistId = _playlists.any((playlist) => playlist.id == 'all')
          ? 'all'
          : _playlists.first.id;
      _libraryFilter = '';
      _tracks = const <Track>[];
      _tracksTotal = 0;
      unawaited(_loadTracks(_selectedPlaylistId));
    }
    if (notify) notifyListeners();
  }

  Future<Settings> patchSettings(Map<String, dynamic> patch) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final envelope = await api.updateSettingsPatch(patch);
    if (!_disposed) {
      applySettingsUpdate(
        envelope.settings,
        system: envelope.system,
        bound: envelope.bound,
      );
    }
    return envelope.settings;
  }

  Future<void> reloadSettings() async {
    final api = _api;
    if (api == null) return;
    final envelope = await api.settingsEnvelope();
    if (_disposed) return;
    applySettingsUpdate(
      envelope.settings,
      system: envelope.system,
      bound: envelope.bound,
    );
  }

  Future<List<LocalFolderInfo>> loadLibraryFolders() async {
    final api = _api;
    if (api == null) return const <LocalFolderInfo>[];
    return api.libraryFolders();
  }

  Future<void> reloadPlaylists() async {
    final api = _api;
    if (api == null) return;
    final playlists = await api.libraryPlaylists();
    if (_disposed) return;
    _replacePlaylists(playlists);
  }

  Future<Playlist> createFolderPlaylist(String name) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final result = await api.createFolderPlaylist(name);
    if (_disposed) return result.playlist;
    _selectedPlaylistId = result.playlist.id;
    _libraryFilter = '';
    _tracks = const <Track>[];
    _tracksError = null;
    _replacePlaylists(result.playlists, notify: false);
    notifyListeners();
    await _loadTracks(result.playlist.id);
    return result.playlist;
  }

  Future<void> renameFolderPlaylist(String id, String name) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final result = await api.renameFolderPlaylist(id, name);
    if (_disposed) return;
    _replacePlaylists(result.playlists, notify: false);
    notifyListeners();
    if (_selectedPlaylistId == result.playlist.id) {
      await _loadTracks(result.playlist.id, silent: true);
    }
  }

  Future<void> deleteFolderPlaylist(String id) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final playlists = await api.deleteFolderPlaylist(id);
    if (_disposed) return;
    final removedSelected = _selectedPlaylistId == id;
    if (removedSelected) {
      _selectedPlaylistId = playlists.any((playlist) => playlist.id == 'all')
          ? 'all'
          : (playlists.isNotEmpty ? playlists.first.id : 'all');
      _libraryFilter = '';
      _tracks = const <Track>[];
      _tracksTotal = 0;
    }
    _replacePlaylists(playlists);
    if (removedSelected) {
      await _loadTracks(_selectedPlaylistId);
    }
  }

  Future<void> moveLibraryTrack(String trackId, String targetPlaylistId) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final result = await api.moveLibraryTrack(trackId, targetPlaylistId);
    if (_disposed) return;
    _replacePlaylists(result.playlists, notify: false);
    notifyListeners();
    await _loadTracks(_selectedPlaylistId, silent: true);
  }

  Future<void> copyLibraryTrack(String trackId, String targetPlaylistId) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final result = await api.copyLibraryTrack(trackId, targetPlaylistId);
    if (_disposed) return;
    _replacePlaylists(result.playlists, notify: false);
    notifyListeners();
    await _loadTracks(_selectedPlaylistId, silent: true);
  }

  Future<void> deleteLibraryTrack(String trackId) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final playlists = await api.deleteLibraryTrack(trackId);
    if (_disposed) return;
    _replacePlaylists(playlists, notify: false);
    notifyListeners();
    await _loadTracks(_selectedPlaylistId, silent: true);
  }

  Future<Track> uploadLibraryTrack({
    required String filename,
    required List<int> bytes,
    required String targetPlaylistId,
  }) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final result = await api.uploadLibraryTrack(
      filename: filename,
      bytes: bytes,
      targetPlaylistId: targetPlaylistId,
    );
    if (_disposed) return result.track;
    _replacePlaylists(result.playlists, notify: false);
    notifyListeners();
    final target = targetPlaylistId.trim();
    if (_selectedPlaylistId == 'all' ||
        _selectedPlaylistId == target ||
        (_selectedPlaylistId == 'uncategorized' &&
            (target.isEmpty || target == 'uncategorized'))) {
      await _loadTracks(_selectedPlaylistId, silent: true);
    }
    return result.track;
  }

  Future<SmartRecommendResult> refreshSmartRecommendations({
    String? themeId,
  }) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final result = await api.refreshSmartRecommendations(themeId: themeId);
    try {
      final envelope = await api.settingsEnvelope();
      if (!_disposed) {
        applySettingsUpdate(
          envelope.settings,
          system: envelope.system,
          bound: envelope.bound,
        );
      }
    } catch (_) {
      // Keep the current settings snapshot if the refresh failed.
    }
    try {
      final playlists = await api.libraryPlaylists();
      if (!_disposed) _replacePlaylists(playlists, notify: false);
    } catch (_) {
      // The SSE library event will also refresh playlists.
    }
    if (!_disposed) {
      await _loadTracks(_selectedPlaylistId, silent: true);
    }
    return result;
  }

  Future<void> toggleFavorite(Track track) async {
    final api = _api;
    if (api == null) return;
    final adding = !isFavorite(track);
    try {
      final list = await api.toggleFavorite(track, adding);
      _favorites = list;
      if (_selectedPlaylistId == 'favorites') {
        unawaited(_loadTracks('favorites', silent: true));
      }
      _emitToast(adding ? '已加入收藏' : '已取消收藏');
      notifyListeners();
    } catch (e) {
      _log.warn(ClientLogCategory.library, '收藏操作失败: $e');
      _emitToast(_errorMessage(e, '收藏操作失败'), error: true);
    }
  }

  void applyPlugins(List<PluginInfo> plugins) {
    _plugins = plugins;
    notifyListeners();
  }

  Future<void> loadPlugins() async {
    final api = _api;
    if (api == null) return;
    try {
      _plugins = await api.listPlugins();
      notifyListeners();
    } catch (e) {
      // Plugin loading is optional for the main UI.
      _log.debug(ClientLogCategory.library, '加载 MusicFree 插件列表失败: $e');
    }
  }

  // --- Search / downloads --------------------------------------------------

  Future<void> search(String query, {String? source}) async {
    final text = query.trim();
    if (source != null) _searchSource = source;
    _searchQuery = text;
    if (text.isEmpty) {
      _searchRequestSeq += 1;
      _searching = false;
      _searchResults = const <Track>[];
      notifyListeners();
      return;
    }
    final api = _api;
    if (api == null) return;
    final seq = ++_searchRequestSeq;
    _searching = true;
    notifyListeners();
    try {
      final response = await api.searchOnline(text, source: _searchSource);
      if (seq != _searchRequestSeq) return;
      _searchQuery = response.query.isEmpty ? text : response.query;
      _searchResults = response.results;
      _log.info(
        ClientLogCategory.search,
        '在线搜索完成',
        fields: <String, Object?>{
          'query': text,
          'source': _searchSource,
          'results': response.results.length,
          'warnings': response.warnings.length,
        },
      );
      if (response.warnings.isNotEmpty) {
        _log.warn(
          ClientLogCategory.search,
          '在线搜索部分来源失败: ${response.warnings.join('；')}',
          fields: <String, Object?>{'query': text, 'source': _searchSource},
        );
        _emitToast(
          '部分来源搜索失败：${response.warnings.join('；')}',
          error: true,
        );
      }
    } catch (e) {
      if (seq != _searchRequestSeq) return;
      _log.warn(
        ClientLogCategory.search,
        '在线搜索失败: ${_errorMessage(e, '在线搜索失败')}',
        fields: <String, Object?>{'query': text, 'source': _searchSource},
      );
      _searchResults = const <Track>[];
      _emitToast(_errorMessage(e, '在线搜索失败'), error: true);
    } finally {
      if (seq == _searchRequestSeq) {
        _searching = false;
        notifyListeners();
      }
    }
  }

  void setSearchSource(String source) {
    if (_searchSource == source) return;
    _searchSource = source;
    notifyListeners();
    if (_searchQuery.trim().isNotEmpty) {
      unawaited(search(_searchQuery, source: source));
    }
  }

  void clearSearch() {
    _searchRequestSeq += 1;
    _searchQuery = '';
    _searching = false;
    _searchResults = const <Track>[];
    notifyListeners();
  }

  Future<DownloadResponse> downloadTrack(Track track, String dir) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    try {
      final response = await api.downloadTrack(track, dir);
      final location = response.relativePath.isNotEmpty
          ? response.relativePath
          : (response.directory.isNotEmpty ? response.directory : dir);
      _log.info(
        ClientLogCategory.search,
        '下载歌曲到服务端成功',
        fields: <String, Object?>{
          'track_id': track.id,
          'title': track.title,
          'directory': location,
        },
      );
      _emitToast('已下载到 ${hideMediaFileExtension(location)}');
      unawaited(_reloadLibraryData());
      return response;
    } catch (e) {
      _log.error(
        ClientLogCategory.search,
        '下载歌曲失败: ${_errorMessage(e, '下载失败')}',
        fields: <String, Object?>{'track_id': track.id, 'title': track.title},
      );
      rethrow;
    }
  }

  // --- Playback controls ---------------------------------------------------

  void _applyPlayerState(PlayerState next, {bool notify = true}) {
    final previous = _player;
    final previousQueueKey = previous.queue.map((track) => track.id).join('\u0000');
    final nextQueueKey = next.queue.map((track) => track.id).join('\u0000');
    _player = next;
    if (previousQueueKey != nextQueueKey) {
      _resetFailureTracking();
    }
    if (next.playing) _backgroundPlaybackStopped = false;
    if (next.track?.id != previous.track?.id ||
        next.playToken != previous.playToken ||
        next.track == null) {
      spectrumNotifier.value = const AudioSpectrum.empty();
    }
    _playerReceivedAt = DateTime.now();
    if (next.volume > 0) _lastNonZeroVolume = next.volume;
    _updateProgressTicker();

    final track = next.track;
    if (next.target != OutputTarget.local || track == null) {
      _invalidatePreparation();
      final shouldStop =
          _loadedKey != null || _enginePlaying || _preparingKey != null;
      _loadedKey = null;
      _loadedPath = null;
      _loadedMime = null;
      _loadedFromCache = false;
      _preparingKey = null;
      _preparingTrack = null;
      _preparingReceived = 0;
      _preparingTotal = null;
      _enginePlaying = false;
      _localPosition = 0;
      _localDuration = 0;
      if (shouldStop) {
        unawaited(_stopEngine());
      }
      _failedKey = null;
    } else {
      final key = _playbackKey(next);
      final knownFailed = _failedTrackIds.contains(track.id);
      if (knownFailed) {
        _failedKey = key;
        if (_loadedKey != null || _preparingKey != null || _enginePlaying) {
          _invalidatePreparation();
          _loadedKey = null;
          _loadedPath = null;
          _loadedMime = null;
          _loadedFromCache = false;
          _preparingKey = null;
          _preparingTrack = null;
          _preparingReceived = 0;
          _preparingTotal = null;
          _enginePlaying = false;
          _localPosition = 0;
          _localDuration = 0;
          unawaited(_stopEngine());
        }
      } else if (key != _loadedKey && key != _preparingKey && key != _failedKey) {
        _startPreparation(next, key);
      } else if (key == _loadedKey) {
        if (next.playing) {
          if (!_enginePlaying) {
            unawaited(_resumeLoaded(key));
          }
        } else {
          final reset = next.position <= 0.01 && _localPosition > 0.3;
          if (reset) _localPosition = 0;
          if (_enginePlaying || reset) {
            _enginePlaying = false;
            unawaited(_pauseEngine(resetToZero: reset));
          }
        }
        if (_volumeOverride == null) {
          unawaited(_setEngineVolume(next.volume / 100));
        }
      }
    }

    if (next.target == OutputTarget.local &&
        next.track != null &&
        next.playing &&
        !_failedTrackIds.contains(next.track!.id)) {
      _prefetchNextTrack(next);
    }
    _updateProgressNotifier();
    _syncBackgroundPlayback(force: true);
    if (notify) notifyListeners();
  }

  void _prefetchNextTrack(PlayerState state) {
    final cache = _cache;
    final api = _api;
    if (cache == null || api == null || !state.playing) return;
    final queue = state.queue;
    if (queue.isEmpty) return;
    var nextIndex = state.index + 1;
    if (nextIndex >= queue.length) {
      if (state.mode == PlayMode.repeatAll) {
        nextIndex = 0;
      } else {
        return;
      }
    }
    final nextTrack = queue[nextIndex];
    if (nextTrack.id == state.track?.id) return;
    if (_failedTrackIds.contains(nextTrack.id)) return;
    final key = cache.cacheKeyFor(nextTrack);
    if (cache.isCached(nextTrack) || _prefetchingKey == key) return;
    _prefetchingKey = key;
    unawaited(() async {
      try {
        await cache.ensureCached(nextTrack);
      } catch (e) {
        // Prefetch failures are intentionally silent.
        _log.debug(
          ClientLogCategory.cache,
          '预缓存下一首歌曲失败: $e',
          fields: <String, Object?>{
            'track_id': nextTrack.id,
            'title': nextTrack.title,
          },
        );
      } finally {
        if (_prefetchingKey == key) _prefetchingKey = null;
      }
    }());
  }

  String _playbackKey(PlayerState state) {
    final track = state.track;
    if (track == null) return '';
    return '${track.id}|${state.playToken}|${track.streamUrl}';
  }

  void _resetFailureTracking() {
    _failedTrackIds.clear();
    _lastAppliedSkipTrackId = null;
    _playbackIntent += 1;
  }

  void _invalidatePreparation() {
    _prepareGeneration += 1;
    _lastCacheNotify = DateTime.fromMillisecondsSinceEpoch(0);
  }

  void _startPreparation(PlayerState state, String key) {
    final track = state.track!;
    _prepareGeneration += 1;
    final generation = _prepareGeneration;
    if (_loadedKey != null && _loadedKey != key) {
      _loadedKey = null;
      _loadedPath = null;
      _loadedMime = null;
      _loadedFromCache = false;
      _enginePlaying = false;
      _localPosition = 0;
      _localDuration = 0;
      unawaited(_stopEngine());
    }
    _failedKey = null;
    _preparingKey = key;
    _preparingTrack = track;
    _preparingReceived = 0;
    _preparingTotal = null;
    _lastCacheNotify = DateTime.fromMillisecondsSinceEpoch(0);
    _log.info(
      ClientLogCategory.playback,
      '开始准备本机播放',
      fields: <String, Object?>{
        'track_id': track.id,
        'title': track.title,
        'position': state.position,
        'target': _player.target.wireName,
      },
    );
    _syncBackgroundPlayback(force: true);
    unawaited(_prepareTrack(track, key, generation));
  }

  Future<void> _prepareTrack(Track track, String key, int generation) async {
    try {
      final cache = _cache;
      if (cache == null) {
        throw CacheDownloadException(_cacheError ?? '本地缓存不可用，无法播放');
      }
      final engine = _engine;
      if (engine == null) {
        throw CacheDownloadException('当前设备不支持音频播放');
      }
      var streamStarted = false;

      Future<bool> startStream(
        List<int> firstChunk,
        String contentType,
      ) async {
        if (engine is! StreamingAudioEngine) return false;
        final normalized = contentType.toLowerCase();
        final streamable =
            normalized.contains('mpeg') ||
            normalized.contains('mp3') ||
            normalized.contains('ogg') ||
            normalized.contains('opus');
        if (!streamable) return false;
        final firstBytes = firstChunk is Uint8List
            ? firstChunk
            : Uint8List.fromList(firstChunk);
        if (looksLikeOggOpus(firstBytes)) return false;
        if (_player.target != OutputTarget.local ||
            _player.track == null ||
            _playbackKey(_player) != key) {
          return false;
        }
        final current = _player;
        if (current.position > 0.5) return false;
        try {
          await engine.stop();
          await engine.setVolume(displayVolume / 100);
          final durationMs = (track.duration * 1000).round();
          await engine.beginStream(
            duration: durationMs > 0
                ? Duration(milliseconds: durationMs)
                : null,
          );
          if (generation != _prepareGeneration ||
              _preparingKey != key ||
              _player.target != OutputTarget.local ||
              _player.track == null ||
              _playbackKey(_player) != key) {
            await engine.stop();
            return false;
          }
          engine.addStreamChunk(
            firstChunk is Uint8List
                ? firstChunk
                : Uint8List.fromList(firstChunk),
          );
          _loadedKey = key;
          _loadedPath = null;
          _loadedMime = contentType;
          _loadedFromCache = false;
          _enginePlaying = false;
          _localPosition = 0;
          _localDuration = track.duration;
          _lastSyncAt = DateTime.now();
          streamStarted = true;
          _failedTrackIds.clear();
          final latest = _player;
          if (latest.target == OutputTarget.local &&
              _playbackKey(latest) == key &&
              latest.playing) {
            _enginePlaying = true;
            await engine.resume();
            if (!_player.playing) {
              _enginePlaying = false;
              await engine.pause();
            } else {
              _lastSyncAt = DateTime.now();
            }
          }
          notifyListeners();
          return true;
        } catch (e) {
          streamStarted = false;
          _log.debug(
            ClientLogCategory.audio,
            '流式播放启动失败，回退到完整文件播放: $e',
            fields: <String, Object?>{'track_id': track.id},
          );
          return false;
        }
      }

      var result = await cache.ensureCached(
        track,
        onProgress: (received, total) {
          if (generation != _prepareGeneration || _preparingKey != key) return;
          final previousReceived = _preparingReceived;
          final previousTotal = _preparingTotal;
          final finished = total != null && total > 0 && received >= total;
          if (received == previousReceived &&
              total == previousTotal &&
              !finished) {
            return;
          }
          _preparingReceived = received;
          _preparingTotal = total;
          final now = DateTime.now();
          final elapsed = now.difference(_lastCacheNotify).inMilliseconds;
          final grewEnough = received - previousReceived >= 128 * 1024;
          if (finished ||
              previousTotal != total ||
              elapsed >= 90 ||
              grewEnough) {
            _lastCacheNotify = now;
            notifyListeners();
          }
        },
        onChunk: (chunk, contentType) async {
          if (generation != _prepareGeneration || _preparingKey != key) return;
          if (streamStarted) {
            if (engine is StreamingAudioEngine) {
              engine.addStreamChunk(
                chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
              );
            }
            return;
          }
          await startStream(chunk, contentType);
        },
      );

      if (generation != _prepareGeneration || _preparingKey != key) return;
      if (_player.target != OutputTarget.local ||
          _player.track == null ||
          _playbackKey(_player) != key) {
        return;
      }
      _log.info(
        ClientLogCategory.playback,
        '音频资源已就绪',
        fields: <String, Object?>{
          'track_id': track.id,
          'title': track.title,
          'cache_hit': result.cacheHit,
          'stream_started': streamStarted,
          'content_type': result.entry.contentType,
          'size': result.entry.size,
        },
      );

      if (streamStarted && engine is StreamingAudioEngine) {
        await engine.endStream();
        _loadedPath = result.path;
        final contentType = result.entry.contentType.isEmpty
            ? _loadedMime
            : result.entry.contentType;
        _loadedMime = contentType;
        _loadedFromCache = false;
        _preparingKey = null;
        _preparingTrack = null;
        _preparingReceived = 0;
        _preparingTotal = null;
        _lastSyncAt = DateTime.now();
        _updateProgressNotifier();
        notifyListeners();
        return;
      }

      Future<void> loadFileSource(CacheResult candidate) async {
        await engine.stop();
        await engine.setVolume(displayVolume / 100);
        await engine.setSource(
          candidate.path,
          mimeType: candidate.entry.contentType.isEmpty
              ? null
              : candidate.entry.contentType,
        );
      }

      try {
        await loadFileSource(result);
      } catch (e, stackTrace) {
        if (generation != _prepareGeneration || _preparingKey != key) return;
        final loadError = _errorMessage(e, '音频不可用');
        _log.warn(
          ClientLogCategory.playback,
          '音频文件无法加载: $loadError',
          fields: <String, Object?>{
            'track_id': track.id,
            'title': track.title,
            'cache_hit': result.cacheHit,
            'file': result.path.split(RegExp(r'[\\/]')).last,
            'content_type': result.entry.contentType,
            'size': result.entry.size,
            'stack': stackTrace.toString(),
          },
        );
        if (!result.cacheHit) {
          await cache.remove(result.entry.key);
          rethrow;
        }
        _log.info(
          ClientLogCategory.playback,
          '缓存音频无法加载，删除后重新下载',
          fields: <String, Object?>{
            'track_id': track.id,
            'title': track.title,
            'cache_key': result.entry.key,
            'error': loadError,
          },
        );
        await cache.remove(result.entry.key);
        if (generation != _prepareGeneration || _preparingKey != key) return;
        if (_player.target != OutputTarget.local ||
            _player.track == null ||
            _playbackKey(_player) != key) {
          return;
        }
        result = await cache.ensureCached(track);
        if (generation != _prepareGeneration || _preparingKey != key) return;
        if (_player.target != OutputTarget.local ||
            _player.track == null ||
            _playbackKey(_player) != key) {
          return;
        }
        try {
          await loadFileSource(result);
        } catch (retryError) {
          await cache.remove(result.entry.key);
          _log.error(
            ClientLogCategory.playback,
            '重新下载的音频仍无法加载: ${_errorMessage(retryError, '音频不可用')}',
            fields: <String, Object?>{
              'track_id': track.id,
              'title': track.title,
              'file': result.path.split(RegExp(r'[\\/]')).last,
              'content_type': result.entry.contentType,
              'size': result.entry.size,
            },
          );
          rethrow;
        }
      }

      if (generation != _prepareGeneration || _preparingKey != key) return;
      if (_player.target != OutputTarget.local ||
          _player.track == null ||
          _playbackKey(_player) != key) {
        return;
      }

      _loadedKey = key;
      _loadedPath = result.path;
      _loadedMime = result.entry.contentType.isEmpty
          ? null
          : result.entry.contentType;
      _loadedFromCache = result.cacheHit;
      _failedTrackIds.clear();
      _preparingKey = null;
      _preparingTrack = null;
      _preparingReceived = 0;
      _preparingTotal = null;
      _enginePlaying = false;
      _localPosition = 0;
      _localDuration = 0;
      _lastSyncAt = DateTime.now();

      final current = _player;
      final duration = current.effectiveDuration;
      final startAt = current.position;
      if (startAt > 0.5 && (duration <= 0 || startAt < duration - 0.5)) {
        await engine.seek(Duration(milliseconds: (startAt * 1000).round()));
        _localPosition = startAt;
      }
      if (generation != _prepareGeneration || _loadedKey != key) return;

      final latest = _player;
      if (latest.target == OutputTarget.local &&
          _playbackKey(latest) == key &&
          latest.playing) {
        _enginePlaying = true;
        await engine.resume();
        if (generation != _prepareGeneration || _loadedKey != key) return;
        if (!_player.playing) {
          _enginePlaying = false;
          await engine.pause();
        } else {
          _lastSyncAt = DateTime.now();
        }
      }
      _updateProgressNotifier();
      notifyListeners();
    } catch (e) {
      if (generation != _prepareGeneration) return;
      if (e is CacheDownloadException && e.aborted) {
        _log.debug(
          ClientLogCategory.playback,
          '播放准备已取消',
          fields: <String, Object?>{'track_id': track.id, 'title': track.title},
        );
        _clearPreparationState(key);
        _failedKey = key;
        notifyListeners();
        return;
      }
      if (e is CacheDownloadException && e.statusCode == 401) {
        _log.warn(
          ClientLogCategory.playback,
          '播放鉴权失效，需要重新登录',
          fields: <String, Object?>{'track_id': track.id, 'title': track.title},
        );
        _clearPreparationState(key);
        _api?.clearSession();
        _handleUnauthorized();
        return;
      }
      _handlePlaybackFailure(
        key,
        '无法播放《${track.title}》：${_errorMessage(e, '音频不可用')}',
      );
    } finally {
      _syncBackgroundPlayback(force: true);
    }
  }

  void _clearPreparationState(String key) {
    if (_preparingKey == key) {
      _preparingKey = null;
      _preparingTrack = null;
      _preparingReceived = 0;
      _preparingTotal = null;
    }
  }

  void _handlePlaybackFailure(String key, String message) {
    if (_disposed) return;
    final track = _player.track;
    _log.error(
      ClientLogCategory.playback,
      '播放失败: $message',
      fields: <String, Object?>{
        if (track != null) 'track_id': track.id,
        if (track != null) 'title': track.title,
        'target': _player.target.wireName,
      },
    );
    _invalidatePreparation();
    _clearPreparationState(key);
    _loadedKey = null;
    _loadedPath = null;
    _loadedMime = null;
    _loadedFromCache = false;
    _enginePlaying = false;
    _failedKey = key;
    if (track != null) {
      _failedTrackIds.add(track.id);
    }
    _emitToast(message, error: true);
    notifyListeners();

    final api = _api;
    final queueIds = _player.queue.map((entry) => entry.id).toSet();
    if (queueIds.isEmpty && track != null) {
      queueIds.add(track.id);
    }
    final hasOtherTracks = queueIds.any(
      (id) => !_failedTrackIds.contains(id),
    );
    if (api != null && track != null && hasOtherTracks) {
      _log.info(
        ClientLogCategory.playback,
        '当前歌曲播放失败，转为尝试下一首',
        fields: <String, Object?>{
          'failed_track_id': track.id,
          'title': track.title,
          'queue_length': _player.queue.length,
        },
      );
      _queueFailureSkip();
      return;
    }
    if (api != null && track != null && queueIds.isNotEmpty) {
      _log.warn(
        ClientLogCategory.playback,
        '队列中所有歌曲均无法播放，停止自动跳过',
        fields: <String, Object?>{
          'failed_count': _failedTrackIds.length,
          'queue_length': _player.queue.length,
        },
      );
    }
    _syncBackgroundPlayback(force: true);
    if (_player.target == OutputTarget.local &&
        track != null &&
        _playbackKey(_player) == key &&
        _player.playing) {
      unawaited(_pauseServerAfterFailure());
    }
  }

  void _queueFailureSkip() {
    if (_disposed || _failureSkipPending) return;
    unawaited(_processFailureSkip());
  }

  Future<void> _processFailureSkip() async {
    if (_failureSkipPending || _disposed) return;
    final api = _api;
    if (api == null) return;
    _failureSkipPending = true;
    final intent = _playbackIntent;
    try {
      while (!_disposed &&
          intent == _playbackIntent &&
          _stage == AppStage.ready) {
        _lastAppliedSkipTrackId = null;
        final outcome = await _advanceToNextPlayable(api, intent);
        if (outcome != _FailureSkipOutcome.applied) {
          return;
        }
        final appliedId = _lastAppliedSkipTrackId;
        if (appliedId == null || !_failedTrackIds.contains(appliedId)) {
          return;
        }
        _log.debug(
          ClientLogCategory.playback,
          '刚切换到的歌曲也播放失败，继续尝试后续歌曲',
          fields: <String, Object?>{'track_id': appliedId},
        );
      }
    } catch (e) {
      if (_disposed) return;
      _log.error(
        ClientLogCategory.playback,
        '播放失败后自动切换下一首失败: $e',
      );
      _emitToast(_errorMessage(e, '自动切换下一首失败'), error: true);
      await _pauseServerAfterFailure();
    } finally {
      _failureSkipPending = false;
      _lastAppliedSkipTrackId = null;
    }
  }

  Future<_FailureSkipOutcome> _advanceToNextPlayable(
    ApiClient api,
    int intent,
  ) async {
    if (_failedTrackIds.isEmpty) return _FailureSkipOutcome.invalidated;
    final uniqueQueueIds = _player.queue.map((entry) => entry.id).toSet();
    final attempts = max(3, uniqueQueueIds.length * 2 + 1);
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (_disposed ||
          intent != _playbackIntent ||
          _stage != AppStage.ready ||
          !identical(_api, api)) {
        return _FailureSkipOutcome.invalidated;
      }
      final state = await api.next(auto: false);
      if (_disposed ||
          intent != _playbackIntent ||
          _stage != AppStage.ready ||
          !identical(_api, api)) {
        return _FailureSkipOutcome.invalidated;
      }
      final nextTrack = state.track;
      if (nextTrack == null || !state.playing) {
        _log.info(
          ClientLogCategory.playback,
          '播放队列已到末尾，停止自动跳过',
        );
        _applyPlayerState(state);
        return _FailureSkipOutcome.stopped;
      }
      if (_failedTrackIds.contains(nextTrack.id)) {
        _log.debug(
          ClientLogCategory.playback,
          '跳过本次已失败的歌曲',
          fields: <String, Object?>{
            'track_id': nextTrack.id,
            'title': nextTrack.title,
            'attempt': attempt + 1,
          },
        );
        continue;
      }
      _applyPlayerState(state);
      _lastAppliedSkipTrackId = nextTrack.id;
      _log.info(
        ClientLogCategory.playback,
        '播放失败后已自动切换到下一首',
        fields: <String, Object?>{
          'track_id': nextTrack.id,
          'title': nextTrack.title,
        },
      );
      return _FailureSkipOutcome.applied;
    }
    _log.warn(
      ClientLogCategory.playback,
      '跳过失败歌曲后仍未找到可播放的下一首',
    );
    await _pauseServerAfterFailure();
    return _FailureSkipOutcome.stopped;
  }

  Future<void> _pauseServerAfterFailure() async {
    try {
      final state = await _api?.pause();
      if (state != null && !_disposed) _applyPlayerState(state);
    } catch (e) {
      // Ignore; the failure toast is already visible.
      _log.debug(ClientLogCategory.playback, '播放失败后暂停服务端状态失败: $e');
    }
  }

  void _stopLocalPlayback({bool resetState = false}) {
    _invalidatePreparation();
    _loadedKey = null;
    _loadedPath = null;
    _loadedMime = null;
    _loadedFromCache = false;
    _preparingKey = null;
    _preparingTrack = null;
    _preparingReceived = 0;
    _preparingTotal = null;
    _enginePlaying = false;
    _localPosition = 0;
    _localDuration = 0;
    _failedKey = null;
    _resetFailureTracking();
    unawaited(_stopEngine());
    if (resetState) {
      _player = PlayerState.empty;
      _playerReceivedAt = DateTime.now();
      _updateProgressTicker();
      progressNotifier.value = 0;
    }
    _syncBackgroundPlayback(force: true);
  }

  Future<void> _resumeLoaded(String key) async {
    final engine = _engine;
    final title = _player.track?.title ?? '当前歌曲';
    if (engine == null) {
      _handlePlaybackFailure(key, '无法播放《$title》：当前设备不支持音频播放');
      return;
    }
    _enginePlaying = true;
    try {
      await engine.resume();
      if (_loadedKey != key || _player.target != OutputTarget.local) {
        if (_loadedKey != key) _enginePlaying = false;
        return;
      }
      if (!_player.playing) {
        _enginePlaying = false;
        await engine.pause();
        return;
      }
      _lastSyncAt = DateTime.now();
    } catch (e) {
      if (_loadedKey != key) return;
      _enginePlaying = false;
      _handlePlaybackFailure(key, '无法播放《$title》：${_errorMessage(e, '音频播放失败')}');
    }
  }

  Future<void> _pauseEngine({bool resetToZero = false}) async {
    try {
      await _engine?.pause();
      if (resetToZero) await _engine?.seek(Duration.zero);
    } catch (e) {
      // Pausing errors are non-fatal; the next state change can retry.
      _log.debug(ClientLogCategory.audio, '暂停音频引擎失败: $e');
    }
  }

  Future<void> _stopEngine() async {
    try {
      await _engine?.stop();
    } catch (e) {
      _log.debug(ClientLogCategory.audio, '停止音频引擎失败: $e');
    }
  }

  Future<void> _seekEngine(Duration position) async {
    try {
      await _engine?.seek(position);
    } catch (e) {
      _log.debug(ClientLogCategory.audio, '调整音频进度失败: $e');
    }
  }

  Future<void> _setEngineVolume(double volume) async {
    try {
      await _engine?.setVolume(volume);
    } catch (e) {
      _log.debug(ClientLogCategory.audio, '设置音频引擎音量失败: $e');
    }
  }

  void _onEnginePosition(Duration position) {
    if (_loadedKey == null || _player.target != OutputTarget.local) return;
    _localPosition = position.inMilliseconds / 1000.0;
    _updateProgressNotifier();
  }

  void _onEngineDuration(Duration duration) {
    if (_loadedKey == null) return;
    _localDuration = duration.inMilliseconds / 1000.0;
    _updateProgressNotifier();
  }

  void _onEngineComplete() {
    if (_disposed) return;
    if (_loadedKey == null || _player.target != OutputTarget.local) return;
    if (!_player.playing) return;
    _enginePlaying = false;
    _log.debug(
      ClientLogCategory.playback,
      '本机音频播放完成，准备自动切歌',
      fields: <String, Object?>{
        if (_player.track != null) 'track_id': _player.track!.id,
        if (_player.track != null) 'title': _player.track!.title,
      },
    );
    unawaited(_handleAutoNext());
  }

  Future<void> _handleAutoNext() async {
    if (_autoNextPending) return;
    _autoNextPending = true;
    notifyListeners();
    try {
      final state = await _api?.next(auto: true);
      if (state != null && !_disposed) {
        _applyPlayerState(state);
        _log.debug(ClientLogCategory.playback, '自动切歌成功');
      }
    } catch (e) {
      if (!_disposed) {
        _log.error(ClientLogCategory.playback, '自动切歌失败: $e');
        _emitToast(_errorMessage(e, '自动切歌失败'), error: true);
        final key = _loadedKey;
        if (key != null) _failedKey = key;
        await _pauseServerAfterFailure();
      }
    } finally {
      _autoNextPending = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> playTrack(List<Track> queue, int index) async {
    if (queue.isEmpty) return;
    final api = _api;
    if (api == null) return;
    _resetFailureTracking();
    final safeIndex = index.clamp(0, queue.length - 1);
    var target = effectiveSelectionTarget;
    var deviceDid = _devices.selectedDid.isNotEmpty
        ? _devices.selectedDid
        : (_devices.devices.isNotEmpty ? _devices.devices.first.did : '');
    if (!isLan || !bound) {
      target = OutputTarget.local;
      deviceDid = '';
    } else if (target == OutputTarget.speaker && deviceDid.isEmpty) {
      target = OutputTarget.local;
      deviceDid = '';
      _emitToast('还没有连接小爱音箱，已切换到本机播放');
    }
    if (target == OutputTarget.local) {
      _primeBackgroundPlayback(queue[safeIndex]);
    }
    final requestedTrack = queue[safeIndex];
    _log.info(
      ClientLogCategory.playback,
      '请求播放歌曲',
      fields: <String, Object?>{
        'track_id': requestedTrack.id,
        'title': requestedTrack.title,
        'target': target.wireName,
        'queue_length': queue.length,
        'index': safeIndex,
      },
    );
    try {
      final state = await api.play(
        track: requestedTrack,
        queue: queue,
        index: safeIndex,
        target: target,
        deviceDid: deviceDid,
      );
      _applyPlayerState(state);
    } catch (e) {
      _log.error(
        ClientLogCategory.playback,
        '播放请求失败: ${_errorMessage(e, '播放失败')}',
        fields: <String, Object?>{
          'track_id': requestedTrack.id,
          'title': requestedTrack.title,
          'target': target.wireName,
        },
      );
      _syncBackgroundPlayback(force: true);
      _emitToast(_errorMessage(e, '播放失败'), error: true);
    }
  }

  Future<void> playAll(List<Track> list, {bool shuffle = false}) async {
    if (list.isEmpty) return;
    final api = _api;
    if (api == null) return;
    _resetFailureTracking();
    final desiredMode = shuffle
        ? PlayMode.shuffle
        : (_settings.playlistPlayMode == 'repeat_all'
              ? PlayMode.repeatAll
              : PlayMode.shuffle);
    try {
      if (_player.mode != desiredMode) {
        final state = await api.setMode(desiredMode);
        _applyPlayerState(state);
      }
      final randomStart = shuffle || _settings.playlistStartMode != 'first';
      final startIndex = randomStart ? Random().nextInt(list.length) : 0;
      await playTrack(list, startIndex);
    } catch (e) {
      _log.error(ClientLogCategory.playback, '播放列表失败: $e');
      _emitToast(_errorMessage(e, '播放失败'), error: true);
    }
  }

  Future<void> playPause() async {
    final api = _api;
    if (api == null) return;
    if (_player.track == null) {
      final list = filteredTracks.isNotEmpty ? filteredTracks : _tracks;
      if (list.isNotEmpty) {
        await playTrack(list, 0);
      } else {
        _emitToast('先从曲库或在线搜歌里选一首歌吧');
      }
      return;
    }
    if (_player.playing) {
      await _pausePlayback();
    } else {
      await _resumePlayback();
    }
  }

  Future<void> _pausePlayback() async {
    final api = _api;
    if (api == null) return;
    _resetFailureTracking();
    try {
      _applyPlayerState(await api.pause());
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '暂停播放失败: $e');
      _emitToast(_errorMessage(e, '播放控制失败'), error: true);
    }
  }

  Future<void> _resumePlayback() async {
    final api = _api;
    if (api == null) return;
    _resetFailureTracking();
    try {
      _backgroundPlaybackStopped = false;
      _failedKey = null;
      if (_player.target == OutputTarget.local) {
        final duration = displayDuration;
        final position = progressNotifier.value;
        if (duration > 0 && position >= duration - 0.5) {
          _localPosition = 0;
          if (_loadedKey != null) {
            await _seekEngine(Duration.zero);
          }
          try {
            final state = await api.seek(0);
            _applyPlayerState(state);
          } catch (e) {
            // Resume still works if seek is rejected.
            _log.debug(ClientLogCategory.playback, '恢复播放前重置进度失败: $e');
          }
        }
      }
      _applyPlayerState(await api.resume());
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '恢复播放失败: $e');
      _emitToast(_errorMessage(e, '播放控制失败'), error: true);
    }
  }

  Future<void> next() async {
    final api = _api;
    if (api == null) return;
    _resetFailureTracking();
    try {
      _applyPlayerState(await api.next(auto: false));
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '切到下一首失败: $e');
      _emitToast(_errorMessage(e, '切歌失败'), error: true);
    }
  }

  Future<void> previous() async {
    final api = _api;
    if (api == null) return;
    _resetFailureTracking();
    try {
      _applyPlayerState(await api.prev());
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '切到上一首失败: $e');
      _emitToast(_errorMessage(e, '切歌失败'), error: true);
    }
  }

  Future<void> stop() async {
    final api = _api;
    if (api == null) return;
    _resetFailureTracking();
    _backgroundPlaybackStopped = true;
    try {
      _applyPlayerState(await api.stop());
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '停止播放失败: $e');
      _backgroundPlaybackStopped = false;
      _syncBackgroundPlayback(force: true);
      _emitToast(_errorMessage(e, '停止播放失败'), error: true);
    }
  }

  Future<void> cycleMode() async {
    final api = _api;
    if (api == null) return;
    try {
      _applyPlayerState(await api.setMode(_player.mode.next));
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '切换播放模式失败: $e');
      _emitToast(_errorMessage(e, '切换播放模式失败'), error: true);
    }
  }

  Future<void> seek(double seconds) async {
    final api = _api;
    if (api == null || _player.track == null) return;
    if (_player.target == OutputTarget.speaker) {
      _emitToast('小爱音箱不支持拖动进度');
      return;
    }
    final duration = displayDuration;
    final clamped = duration > 0
        ? seconds.clamp(0.0, duration)
        : max(0.0, seconds);
    _resetFailureTracking();
    _localPosition = clamped;
    _failedKey = null;
    _updateProgressNotifier();
    if (_loadedKey != null) {
      await _seekEngine(Duration(milliseconds: (clamped * 1000).round()));
    }
    _lastSyncAt = DateTime.now();
    try {
      _applyPlayerState(await api.seek(clamped));
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '调整播放进度失败: $e');
      _emitToast(_errorMessage(e, '调整进度失败'), error: true);
    }
  }

  void changeVolume(double value) {
    final rounded = value.round().clamp(0, 100);
    if (rounded > 0) _lastNonZeroVolume = rounded;
    _volumeOverride = rounded;
    final seq = ++_volumeSeq;
    final engine = _engine;
    if (engine != null) unawaited(engine.setVolume(rounded / 100));
    notifyListeners();
    _volumeDebounce?.cancel();
    _volumeDebounce = Timer(const Duration(milliseconds: 240), () async {
      final pending = _volumeOverride;
      if (pending == null) return;
      try {
        final state = await _api?.setVolume(pending);
        if (seq != _volumeSeq || state == null) return;
        _volumeOverride = null;
        _applyPlayerState(state);
      } catch (e) {
        if (seq != _volumeSeq) return;
        _volumeOverride = null;
        notifyListeners();
        _log.warn(ClientLogCategory.playback, '设置音量失败: $e');
        _emitToast(_errorMessage(e, '设置音量失败'), error: true);
      }
    });
  }

  void toggleMute() {
    final current = displayVolume;
    changeVolume(
      current > 0
          ? 0.0
          : (_lastNonZeroVolume > 0 ? _lastNonZeroVolume : 70).toDouble(),
    );
  }

  Future<void> setTarget(OutputTarget target, {String? deviceDid}) async {
    final api = _api;
    if (api == null) return;
    if (target == OutputTarget.speaker) {
      if (!isLan) {
        _emitToast('小爱音箱仅支持局域网控制');
        return;
      }
      if (!bound) {
        _emitToast('请先在服务端绑定小米账号后再使用小爱音箱');
        return;
      }
    }
    final did =
        deviceDid ??
        (_devices.selectedDid.isNotEmpty
            ? _devices.selectedDid
            : (_devices.devices.isNotEmpty ? _devices.devices.first.did : ''));
    if (target == OutputTarget.speaker && did.isEmpty) {
      _emitToast('还没有可用的小爱音箱，请先在服务端刷新设备');
      return;
    }
    if (target == _player.target &&
        (target == OutputTarget.local || did == (_player.deviceDid ?? ''))) {
      return;
    }
    _resetFailureTracking();
    try {
      final state = await api.setTarget(
        target,
        deviceDid: target == OutputTarget.speaker ? did : '',
      );
      _applyPlayerState(state);
      _log.info(
        ClientLogCategory.playback,
        '切换输出目标成功',
        fields: <String, Object?>{
          'target': target.wireName,
          if (did.isNotEmpty) 'device_did': did,
        },
      );
      if (target == OutputTarget.speaker) {
        String name = '小爱音箱';
        for (final device in _devices.devices) {
          if (device.did == did) {
            name = '「${device.name}」';
            break;
          }
        }
        _emitToast('已切换到$name');
      } else {
        _emitToast('已切换为本机播放');
      }
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '切换输出设备失败: $e');
      _emitToast(_errorMessage(e, '切换输出设备失败'), error: true);
    }
  }

  Future<void> removeFromQueue(int index) async {
    _resetFailureTracking();
    try {
      final state = await _api?.removeFromQueue(index);
      if (state != null) _applyPlayerState(state);
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '移除队列歌曲失败: $e');
      _emitToast(_errorMessage(e, '移除队列歌曲失败'), error: true);
    }
  }

  Future<void> clearQueue() async {
    _resetFailureTracking();
    try {
      final state = await _api?.clearQueue();
      if (state != null) _applyPlayerState(state);
    } catch (e) {
      _log.warn(ClientLogCategory.playback, '清空队列失败: $e');
      _emitToast(_errorMessage(e, '清空队列失败'), error: true);
    }
  }

  // --- Progress / cache management -----------------------------------------

  void _updateProgressTicker() {
    final shouldRun =
        _stage == AppStage.ready && _player.playing && _player.track != null;
    if (shouldRun) {
      _progressTicker ??= Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _onProgressTick(),
      );
    } else {
      _progressTicker?.cancel();
      _progressTicker = null;
    }
  }

  void _onProgressTick() {
    if (_player.target == OutputTarget.local) {
      if (_loadedKey != null && _player.playing) {
        final now = DateTime.now();
        if (now.difference(_lastSyncAt) >= const Duration(seconds: 5) &&
            _localPosition > 0.2) {
          _lastSyncAt = now;
          final position = _localPosition;
          final api = _api;
          if (api != null) {
            unawaited(api.syncPosition(position).catchError((_) {}));
          }
        }
      }
    }
    _updateProgressNotifier();
  }

  double _computeDisplayPosition() {
    var position = _player.position;
    if (_player.target == OutputTarget.local) {
      if (_loadedKey != null) position = _localPosition;
    } else if (_player.playing) {
      final elapsed =
          DateTime.now().difference(_playerReceivedAt).inMilliseconds / 1000.0;
      position += elapsed;
    }
    final duration = displayDuration;
    if (duration > 0) position = position.clamp(0.0, duration);
    return position < 0 ? 0 : position;
  }

  void _updateProgressNotifier() {
    if (_disposed) return;
    progressNotifier.value = _computeDisplayPosition();
    _syncBackgroundPlayback();
  }

  void _primeBackgroundPlayback(Track track) {
    if (_disposed || _stage != AppStage.ready) return;
    _backgroundPlaybackStopped = false;
    unawaited(_requestNotificationPermission());
    _backgroundPlaybackActive = true;
    _lastBackgroundPlaybackUpdate = DateTime.now();
    unawaited(
      _backgroundPlayback.update(
        BackgroundPlaybackState(
          active: true,
          title: track.title,
          artist: track.artistLabel,
          album: track.album,
          playing: true,
          preparing: true,
          positionSeconds: 0,
          durationSeconds: track.duration,
          canPrevious: true,
          canNext: true,
        ),
      ),
    );
  }

  Future<void> _requestNotificationPermission() async {
    if (_disposed) return;
    BackgroundNotificationPermission status;
    try {
      status = await _backgroundPlayback.requestNotificationPermission();
    } catch (e) {
      _log.debug(ClientLogCategory.background, '请求通知权限失败: $e');
      return;
    }
    if (_disposed) return;
    if (status == BackgroundNotificationPermission.denied &&
        !_notificationPermissionWarned) {
      _notificationPermissionWarned = true;
      _log.warn(
        ClientLogCategory.background,
        '未开启通知权限，通知栏和锁屏播放控制可能无法显示',
      );
      _emitToast('未开启通知权限，通知栏和锁屏播放控制可能无法显示', error: true);
    }
  }

  void _syncBackgroundPlayback({bool force = false}) {
    if (_disposed) return;
    final track = _player.track;
    final active =
        _stage == AppStage.ready &&
        _player.target == OutputTarget.local &&
        track != null &&
        !_backgroundPlaybackStopped;
    if (!active) {
      if (_backgroundPlaybackActive) {
        _backgroundPlaybackActive = false;
        _lastBackgroundPlaybackUpdate = null;
        unawaited(_backgroundPlayback.stop());
      }
      return;
    }
    final now = DateTime.now();
    final last = _lastBackgroundPlaybackUpdate;
    if (!force &&
        last != null &&
        now.difference(last) < const Duration(milliseconds: 900)) {
      return;
    }
    _backgroundPlaybackActive = true;
    _lastBackgroundPlaybackUpdate = now;
    final queue = _player.queue;
    unawaited(
      _backgroundPlayback.update(
        BackgroundPlaybackState(
          active: true,
          title: track.title,
          artist: track.artistLabel,
          album: track.album,
          playing: _player.playing,
          preparing: isPreparingCurrent,
          positionSeconds: _computeDisplayPosition(),
          durationSeconds: displayDuration,
          canPrevious: queue.isNotEmpty,
          canNext: queue.isNotEmpty,
        ),
      ),
    );
  }

  Future<void> _handleBackgroundPlaybackAction(
    String action,
    double? positionSeconds,
  ) async {
    if (_disposed) return;
    switch (action) {
      case 'play':
        _backgroundPlaybackStopped = false;
        await _resumePlayback();
        break;
      case 'pause':
        await _pausePlayback();
        break;
      case 'toggle':
        await playPause();
        break;
      case 'next':
        await next();
        break;
      case 'previous':
        await previous();
        break;
      case 'seek':
        if (positionSeconds != null) await seek(positionSeconds);
        break;
      case 'stop':
        _backgroundPlaybackStopped = true;
        await stop();
        await _backgroundPlayback.stop();
        _backgroundPlaybackActive = false;
        _lastBackgroundPlaybackUpdate = null;
        break;
    }
  }

  Future<void> clearCache() async {
    final cache = _cache;
    if (cache == null || _cacheClearing) return;
    _cacheClearing = true;
    notifyListeners();
    _log.info(
      ClientLogCategory.cache,
      '用户清理本机音频缓存',
      fields: <String, Object?>{'entries': cache.count},
    );
    try {
      await cache.clear();
      _loadedFromCache = false;
      _emitToast('本机音频缓存已清理');
    } catch (e, stackTrace) {
      _log.error(
        ClientLogCategory.cache,
        '清理本机音频缓存失败: $e',
        fields: <String, Object?>{'stack': stackTrace.toString()},
      );
      rethrow;
    } finally {
      _cacheClearing = false;
      notifyListeners();
    }
  }

  Future<void> removeCachedEntry(String key) async {
    final cache = _cache;
    if (cache == null) return;
    if (_loadedKey == key) _loadedFromCache = false;
    try {
      await cache.remove(key);
    } catch (e) {
      _log.error(ClientLogCategory.cache, '删除缓存条目失败: $e');
      rethrow;
    }
    notifyListeners();
  }

  Future<void> setTheme(AppThemeId id) async {
    if (_themeId == id) return;
    _themeId = id;
    _log.info(
      ClientLogCategory.ui,
      '切换界面主题',
      fields: <String, Object?>{'theme': id.storageValue},
    );
    notifyListeners();
    await _prefs?.setString(_kTheme, id.storageValue);
  }

  Future<void> setCacheLimit(int bytes) async {
    _cacheLimitBytes = bytes;
    _log.info(
      ClientLogCategory.cache,
      '修改缓存空间上限',
      fields: <String, Object?>{'limit_bytes': bytes},
    );
    await _prefs?.setInt(_kCacheLimit, bytes);
    await _cache?.setMaxBytes(bytes);
    notifyListeners();
  }

  void dismissBootError() {
    _bootError = null;
    notifyListeners();
  }

  void showMessage(String message, {bool error = false}) {
    _emitToast(message, error: error);
  }

  void _emitToast(String message, {bool error = false}) {
    if (_disposed || _toastController.isClosed) return;
    if (error) {
      _log.warn(ClientLogCategory.ui, '用户错误提示：$message');
    }
    _toastController.add(ToastEvent(message, error: error));
  }

  String _errorMessage(Object error, String fallback) {
    if (error is ApiError) return error.message;
    if (error is CacheDownloadException) return error.message;
    if (error is FormatException) return error.message;
    if (error is SocketException) return '无法连接服务器，请检查网络';
    final text = error.toString();
    if (text.startsWith('Exception: ')) return text.substring(11);
    return text.isEmpty ? fallback : text;
  }

  void prepareForExit() {
    if (_disposed) return;
    _log.info(ClientLogCategory.lifecycle, '应用准备退出');
    _backgroundPlayback.setActionHandler(null);
    unawaited(_backgroundPlayback.stop());
    _reconnectTimer?.cancel();
    _progressTicker?.cancel();
    _progressTicker = null;
    _libraryReloadTimer?.cancel();
    _volumeDebounce?.cancel();
    _eventsSub?.cancel();
    _enginePositionSub?.cancel();
    _engineDurationSub?.cancel();
    _engineCompleteSub?.cancel();
    _engineSpectrumSub?.cancel();
    final engine = _engine;
    _engine = null;
    if (engine == null) return;
    if (engine is SoLoudAudioEngine) {
      engine.shutdownForExitSync();
    } else {
      unawaited(engine.dispose());
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _log.debug(ClientLogCategory.lifecycle, '释放 AppController');
    _backgroundPlayback.setActionHandler(null);
    unawaited(_backgroundPlayback.stop());
    _reconnectTimer?.cancel();
    _progressTicker?.cancel();
    _libraryReloadTimer?.cancel();
    _volumeDebounce?.cancel();
    _eventsSub?.cancel();
    _enginePositionSub?.cancel();
    _engineDurationSub?.cancel();
    _engineCompleteSub?.cancel();
    _engineSpectrumSub?.cancel();
    _api?.close();
    _cacheClient?.close();
    unawaited(_engine?.dispose());
    progressNotifier.dispose();
    spectrumNotifier.dispose();
    unawaited(_toastController.close());
    super.dispose();
  }
}
