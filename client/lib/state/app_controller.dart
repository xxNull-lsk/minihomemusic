import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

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
import '../services/local_core.dart';
import '../services/offline_cache.dart';
import '../services/weather_background.dart';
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
    WeatherBackgroundService? weatherService,
    LocalCoreLauncher? localCore,
    LocalCorePathProvider? localCorePathsProvider,
    bool autoLoadWeather = true,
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
           createBackgroundPlaybackService(logger: logger),
       _weatherService =
           weatherService ?? WeatherBackgroundService(logger: logger),
       _localCore = localCore,
       _localCorePathsProvider =
           localCorePathsProvider ?? LocalCoreService.defaultPaths,
       _autoLoadWeather = autoLoadWeather {
    _backgroundPlayback.setActionHandler(_handleBackgroundPlaybackAction);
  }

  static const _kServerUrl = 'mhm_server_url';
  static const _kRunMode = 'mhm_run_mode';
  static const _kLocalUsername = 'mhm_local_username';
  static const _kLocalPassword = 'mhm_local_password';
  static const _kLocalLan = 'mhm_local_lan';
  static const _kLocalRequireLogin = 'mhm_local_require_login';
  static const int _kLocalPreferredPort = 18090;
  static const _kCookie = 'mhm_session_cookie';
  static const _kCsrf = 'mhm_csrf_token';
  static const _kUsername = 'mhm_last_username';
  static const _kCacheLimit = 'mhm_cache_limit_bytes';
  static const _kTheme = 'mhm_ui_theme';
  static const _kHue = 'mhm_ui_hue';
  static const _kWeatherBackground = 'mhm_weather_background';
  static const _kSelectedPlaylist = 'mhm_selected_playlist';
  static const int mib = 1024 * 1024;
  static const int minCacheLimitBytes = 100 * mib;
  static const int unlimitedCacheLimitBytes = -1;
  static const List<int> cacheLimitChoicesBytes = <int>[
    100 * mib,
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
  final WeatherBackgroundService _weatherService;
  final LocalCorePathProvider _localCorePathsProvider;
  LocalCoreLauncher? _localCore;
  final bool _autoLoadWeather;

  ClientLogService get clientLogs => _log;

  SharedPreferences? _prefs;
  ApiClient? _api;
  AudioCache? _cache;
  OfflineMetadataCache? _metaCache;
  final Map<String, Future<String?>> _coverFetches =
      <String, Future<String?>>{};
  final Set<String> _autoMetadataFetches = <String>{};
  Timer? _cacheStatsNotifyTimer;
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
  Timer? _weatherRefreshTimer;

  final StreamController<ToastEvent> _toastController =
      StreamController<ToastEvent>.broadcast();
  final ValueNotifier<double> progressNotifier = ValueNotifier<double>(0);
  final ValueNotifier<AudioSpectrum> spectrumNotifier =
      ValueNotifier<AudioSpectrum>(const AudioSpectrum.empty());

  AppStage _stage = AppStage.booting;
  String? _bootError;
  String _savedServerUrl = '';
  String _localBaseUrl = '';
  String _savedCookie = '';
  String _savedCsrf = '';
  String _lastUsername = '';
  int _cacheLimitBytes = 512 * mib;
  AppThemeId _themeId = AppThemes.defaultTheme.id;
  AppHueId _hueId = AppHueId.theme;
  bool _weatherBackgroundEnabled = true;
  WeatherState? _weather;
  bool _weatherLoading = false;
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
  int _searchPage = 1;
  int _searchTotal = 0;
  bool _searchHasMore = false;
  bool _searchPageLoading = false;

  bool _realtimeConnected = false;
  bool _realtimeEverConnected = false;
  int _eventsGeneration = 0;
  int _reconnectAttempt = 0;
  bool _offlineMode = false;
  bool _offlineResyncPending = false;

  // Embedded local-core state.
  bool _localMode = false;
  bool _localCoreRunning = false;
  bool _localStarting = false;
  bool _localAutoLoginFailed = false;
  bool _localRequireLogin = false;
  int? _localPort;
  String? _localCoreError;
  String _localListenHost = '127.0.0.1';
  LocalCorePaths? _localPaths;
  String _localUsernameValue = '';
  String _localPasswordValue = '';
  bool _cacheNamespaceLocal = false;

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
  DateTime? _lastServerStateAt;
  bool _enginePlaying = false;
  double _localPosition = 0;
  double _localDuration = 0;
  bool _autoNextPending = false;
  int? _volumeOverride;
  int _volumeSeq = 0;
  int _lastNonZeroVolume = 70;
  bool _handlingUnauthorized = false;
  bool _localReauthInProgress = false;
  bool _cacheClearing = false;
  bool _disposed = false;
  bool _backgroundPlaybackActive = false;
  bool _backgroundPlaybackStopped = false;
  bool _notificationPermissionWarned = false;
  DateTime? _lastBackgroundPlaybackUpdate;

  // --- Read-only state exposed to the UI -----------------------------------

  AppStage get stage => _stage;
  String? get bootError => _bootError;
  String get savedServerUrl => _localMode ? _localBaseUrl : _savedServerUrl;
  String get lastUsername => _lastUsername;
  bool get isLocalMode => _localMode;
  bool get localCoreRunning => _localCoreRunning;
  bool get localStarting => _localStarting;
  bool get localAutoLoginFailed => _localAutoLoginFailed;
  String? get localCoreError => _localCoreError;
  String get localListenHost => _localListenHost;
  LocalCorePaths? get localPaths => _localPaths;
  String get localAccountUsername =>
      _localUsernameValue.isEmpty ? 'admin' : _localUsernameValue;
  String get localAccountPassword => _localPasswordValue;
  bool get serverUpdateSupported =>
      !_localMode &&
      (_bootstrap?.serverUpdateSupported ?? _system.updateSupported);
  AppThemeId get themeId => _themeId;
  AppHueId get hueId => _hueId;
  bool get weatherBackgroundEnabled => _weatherBackgroundEnabled;
  WeatherState? get weather => _weather;
  AuthStatus? get authStatus => _authStatus;
  ApiClient? get api => _api;
  bool get isLan => _authStatus?.lan ?? _bootstrapLan;
  Bootstrap? get bootstrap => _bootstrap;
  bool get bound => _bound && _bootstrapLan;
  bool get localLanEnabled => !_localMode || _localListenHost == '0.0.0.0';
  bool get canUseSpeaker => isLan && bound && localLanEnabled;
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
  int get searchPage => _searchPage;
  int get searchTotal => _searchTotal;
  bool get searchHasMore => _searchHasMore;
  bool get searchPageLoading => _searchPageLoading;
  Stream<ToastEvent> get toasts => _toastController.stream;
  int get cacheLimitBytes => _cacheLimitBytes;
  bool get cacheLimitUnlimited => _cacheLimitBytes < 0;
  String? get cacheError => _cacheError;
  bool get cacheClearing => _cacheClearing;
  String get cacheDirectoryPath => _cache?.directory.path ?? '';
  bool get offlineMode => _offlineMode;
  int get cachedCoverCount => _metaCache?.coverCount ?? 0;
  int get cachedCoverBytes => _metaCache?.coverBytes ?? 0;
  int get cachedLyricCount => _metaCache?.lyricCount ?? 0;
  int get cachedLyricBytes => _metaCache?.lyricsBytes ?? 0;
  int get cachedPlaylistCount => _metaCache?.playlistCount ?? 0;
  int get cachedPlaylistBytes => _metaCache?.playlistsBytes ?? 0;
  bool get hasLocalCache =>
      cacheEntries.isNotEmpty ||
      cachedCoverCount > 0 ||
      cachedLyricCount > 0 ||
      cachedPlaylistCount > 0 ||
      (_metaCache?.playlistTrackListCount ?? 0) > 0;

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
    if (_tracks.isNotEmpty) {
      unawaited(_persistPlaylistTracks(_selectedPlaylistId, _tracks));
    }
    if (_favorites.isNotEmpty) {
      unawaited(_persistFavorites());
    }
    notifyListeners();
  }

  String _coverCacheKey(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('/')) {
      return _api?.absoluteUri(trimmed)?.toString() ?? trimmed;
    }
    return trimmed;
  }

  String? cachedCoverPath(String coverUrl) =>
      _metaCache?.coverPathFor(_coverCacheKey(coverUrl));

  Future<String?> ensureCoverCached(String coverUrl) {
    final meta = _metaCache;
    final rawUrl = coverUrl.trim();
    if (meta == null || rawUrl.isEmpty) {
      return Future<String?>.value(null);
    }
    final key = _coverCacheKey(rawUrl);
    final existing = meta.coverPathFor(key);
    if (existing != null) return Future<String?>.value(existing);
    final running = _coverFetches[key];
    if (running != null) return running;
    final future = _fetchAndCacheCover(rawUrl, key, meta);
    _coverFetches[key] = future;
    future.whenComplete(() {
      if (identical(_coverFetches[key], future)) {
        _coverFetches.remove(key);
      }
    });
    return future;
  }

  Future<String?> _fetchAndCacheCover(
    String rawUrl,
    String cacheKey,
    OfflineMetadataCache meta,
  ) async {
    Uri? uri;
    var headers = const <String, String>{};
    if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      uri = Uri.tryParse(rawUrl);
    } else if (rawUrl.startsWith('/')) {
      final api = _api;
      if (api != null) {
        uri = api.absoluteUri(rawUrl);
        headers = api.authHeaders;
      }
    }
    if (uri == null) return null;
    try {
      final client = _cacheClient ??= http.Client();
      final request = http.Request('GET', uri);
      request.headers.addAll(headers);
      request.headers['Accept'] = 'image/*,*/*;q=0.8';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.drain<void>().catchError((_) {});
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 20),
      )) {
        builder.add(chunk);
        if (builder.length > 8 * 1024 * 1024) {
          return null;
        }
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty || looksLikeTextResponse(bytes)) return null;
      final path = await meta.cacheCover(
        cacheKey,
        bytes,
        contentType: response.headers['content-type'],
      );
      if (path != null) {
        _log.debug(
          ClientLogCategory.cache,
          '封面已缓存',
          fields: <String, Object?>{
            'size': bytes.length,
            'cover': rawUrl.startsWith('/') ? rawUrl : 'remote',
          },
        );
        _notifyCacheStatsSoon();
      }
      return path;
    } catch (e) {
      _log.debug(
        ClientLogCategory.cache,
        '缓存封面失败: $e',
        fields: <String, Object?>{
          'cover': rawUrl.startsWith('/') ? rawUrl : 'remote',
        },
      );
      return null;
    }
  }

  String? cachedLyrics(String trackId) => _metaCache?.lyricsFor(trackId);

  Future<String> fetchLibraryLyrics(String trackId) async {
    final meta = _metaCache;
    final cached = meta?.lyricsFor(trackId);
    final api = _api;
    if (api == null || (_offlineMode && cached != null)) {
      if (cached != null) return cached;
      throw ApiError('当前离线，无法加载歌词', 0);
    }
    try {
      final text = (await api.libraryLyrics(trackId)).trim();
      if (text.isNotEmpty) {
        await meta?.saveLyrics(trackId, text);
        _notifyCacheStatsSoon();
        return text;
      }
      return cached ?? '';
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
      }
      if (cached != null && cached.isNotEmpty) {
        _log.debug(
          ClientLogCategory.library,
          '获取歌词失败，使用本地缓存歌词: $e',
          fields: <String, Object?>{'track_id': trackId},
        );
        return cached;
      }
      rethrow;
    }
  }

  Future<void> cacheLibraryLyrics(String trackId, String lyrics) async {
    final meta = _metaCache;
    if (meta == null || trackId.trim().isEmpty) return;
    await meta.saveLyrics(trackId, lyrics.trim());
    _notifyCacheStatsSoon();
  }

  void _prefetchTrackMetadata(Track track) {
    if (track.cover.trim().isNotEmpty) {
      unawaited(ensureCoverCached(track.cover));
    }
    if (track.isLocal) {
      unawaited(_autoFetchTrackMetadata(track));
    }
  }

  Future<void> _autoFetchTrackMetadata(Track track) async {
    final id = track.id.trim();
    if (id.isEmpty) return;
    final hasCover = track.cover.trim().isNotEmpty;
    final hasLyrics = (cachedLyrics(id) ?? '').trim().isNotEmpty;
    if (hasCover && hasLyrics) return;
    if (_autoMetadataFetches.contains(id)) return;
    _autoMetadataFetches.add(id);
    try {
      final api = _api;
      if (api == null || _offlineMode) return;
      final result = await api.autoDownloadLibraryMetadata(id);
      if (_disposed) return;
      final cover = result.cover.trim();
      if (cover.isNotEmpty && cover != track.cover.trim()) {
        applyLocalCover(id, cover);
        unawaited(ensureCoverCached(cover));
      }
      final lyrics = result.lyrics.trim();
      if (lyrics.isNotEmpty) {
        final cached = (cachedLyrics(id) ?? '').trim();
        if (cached != lyrics) {
          await cacheLibraryLyrics(id, lyrics);
          markMediaMetaChanged();
        }
      }
      if (result.errors.isNotEmpty) {
        final message = result.errors.join('；');
        _log.warn(
          ClientLogCategory.playback,
          '自动下载歌曲封面或歌词失败: $message',
          fields: <String, Object?>{'track_id': id, 'title': track.title},
        );
        _emitToast('自动下载封面或歌词失败：$message', error: true);
      }
    } catch (e) {
      if (_disposed) return;
      final message = _errorMessage(e, '请求失败');
      _log.warn(
        ClientLogCategory.playback,
        '自动下载歌曲封面或歌词失败: $message',
        fields: <String, Object?>{'track_id': id, 'title': track.title},
      );
      _emitToast('自动下载封面或歌词失败：$message', error: true);
    } finally {
      _autoMetadataFetches.remove(id);
    }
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

  static int normalizeCacheLimitBytes(int bytes) {
    if (bytes < 0) return unlimitedCacheLimitBytes;
    if (bytes < minCacheLimitBytes) return minCacheLimitBytes;
    return bytes;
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
      _localListenHost = (_prefs?.getBool(_kLocalLan) ?? false)
          ? '0.0.0.0'
          : '127.0.0.1';
      _localRequireLogin = _prefs?.getBool(_kLocalRequireLogin) ?? false;
      _savedServerUrl = _prefs?.getString(_kServerUrl) ?? '';
      _savedCookie = _prefs?.getString(_kCookie) ?? '';
      _savedCsrf = _prefs?.getString(_kCsrf) ?? '';
      _lastUsername = _prefs?.getString(_kUsername) ?? '';
      _cacheLimitBytes =
          _prefs?.getInt(_kCacheLimit) ?? defaultCacheLimitBytes();
      _cacheLimitBytes = normalizeCacheLimitBytes(_cacheLimitBytes);
      final storedPlaylist = _prefs?.getString(_kSelectedPlaylist) ?? '';
      if (storedPlaylist.trim().isNotEmpty) {
        _selectedPlaylistId = storedPlaylist.trim();
      }
      final storedTheme = AppThemeId.fromStorage(_prefs?.getString(_kTheme));
      final storedHue = AppHueId.fromStorage(_prefs?.getString(_kHue));
      _weatherBackgroundEnabled = _prefs?.getBool(_kWeatherBackground) ?? true;
      _weather = _weatherService.cached(_prefs);
      if (storedTheme != _themeId || storedHue != _hueId) {
        _themeId = storedTheme;
        _hueId = storedHue;
        notifyListeners();
      }
      if (_weatherBackgroundEnabled && _autoLoadWeather) {
        unawaited(refreshWeather());
        _weatherRefreshTimer ??= Timer.periodic(const Duration(minutes: 30), (
          _,
        ) {
          if (!_disposed && _weatherBackgroundEnabled) {
            unawaited(refreshWeather(force: true));
          }
        });
      }
      _log.debug(
        ClientLogCategory.app,
        '已读取本地配置',
        fields: <String, Object?>{
          'server': _savedServerUrl.isEmpty ? '' : _savedServerUrl,
          'run_mode': _prefs?.getString(_kRunMode) ?? '',
          'has_session': _savedCookie.isNotEmpty,
          'cache_limit_bytes': _cacheLimitBytes,
          'theme': _themeId.storageValue,
          'hue': _hueId.storageValue,
        },
      );

      final storedMode = _prefs?.getString(_kRunMode) ?? '';
      if (storedMode == 'local') {
        _localMode = true;
      }

      await _initializeAudioServices();
      _cacheNamespaceLocal = _localMode;
      _applyLocalSnapshot();

      if (storedMode == 'local') {
        _log.info(ClientLogCategory.lifecycle, '启动本机独立模式');
        try {
          await _startLocalCore();
          await _openLocalConnection(autoLogin: true);
        } catch (e, stackTrace) {
          _log.error(
            ClientLogCategory.app,
            '本机独立模式启动失败: $e',
            fields: <String, Object?>{'stack': stackTrace.toString()},
          );
          _logLocalCoreLogs();
          _localCoreError = _errorMessage(e, '启动本机服务失败');
          _bootError = _localCoreError;
          _stage = AppStage.needServer;
          notifyListeners();
        }
        return;
      }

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

  Future<Directory> _resolveCacheDirectory() async {
    final base = await _cacheDirectoryProvider();
    if (!_localMode) return base;
    return Directory(p.join(base.path, 'local'));
  }

  Future<void> _reinitializeCacheForMode() async {
    final oldCache = _cache;
    final oldMeta = _metaCache;
    _cache = null;
    _metaCache = null;
    _coverFetches.clear();
    _autoMetadataFetches.clear();
    _prefetchingKey = null;
    await oldCache?.close();
    try {
      await oldMeta?.flush();
    } catch (_) {}
    await _initializeAudioServices();
    _cacheNamespaceLocal = _localMode;
  }

  Future<void> _initializeAudioServices() async {
    if (_cache == null) {
      try {
        final dir = await _resolveCacheDirectory();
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
    if (_metaCache == null) {
      try {
        final dir = await _resolveCacheDirectory();
        _metaCache = await OfflineMetadataCache.open(
          directoryPath: p.join(dir.path, 'metadata'),
          logger: _log,
        );
      } catch (e, stackTrace) {
        _log.warn(
          ClientLogCategory.cache,
          '本地元数据缓存初始化失败: $e',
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
    if (_localMode) return;
    _savedCookie = cookie;
    _savedCsrf = csrf;
    final prefs = _prefs;
    if (prefs == null) return;
    unawaited(prefs.setString(_kCookie, cookie));
    unawaited(prefs.setString(_kCsrf, csrf));
  }

  static String _generateLocalPassword() {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final random = Random.secure();
    return List<String>.generate(
      32,
      (_) => chars[random.nextInt(chars.length)],
    ).join();
  }

  Future<(String, String)> _ensureLocalCredentials() async {
    if (_localPasswordValue.isNotEmpty) {
      return (
        _localUsernameValue.isEmpty ? 'admin' : _localUsernameValue,
        _localPasswordValue,
      );
    }
    final prefs = _prefs;
    var username = (prefs?.getString(_kLocalUsername) ?? '').trim();
    if (username.isEmpty) username = 'admin';
    var password = prefs?.getString(_kLocalPassword) ?? '';
    if (password.isEmpty) {
      password = _generateLocalPassword();
      await prefs?.setString(_kLocalUsername, username);
      await prefs?.setString(_kLocalPassword, password);
    }
    _localUsernameValue = username;
    _localPasswordValue = password;
    return (username, password);
  }

  /// Updates the remembered local web/admin credentials after a successful
  /// password or username change so the next launch can auto-login.
  Future<void> updateLocalCredentials({
    String? username,
    String? password,
  }) async {
    if (!_localMode) return;
    if (username != null && username.trim().isNotEmpty) {
      _localUsernameValue = username.trim();
      await _prefs?.setString(_kLocalUsername, _localUsernameValue);
    }
    if (password != null && password.isNotEmpty) {
      _localPasswordValue = password;
      await _prefs?.setString(_kLocalPassword, _localPasswordValue);
    }
  }

  void _logLocalCoreLogs() {
    try {
      final text = _localCore?.logs() ?? '';
      if (text.trim().isEmpty) return;
      final tail = text.length > 4000
          ? text.substring(text.length - 4000)
          : text;
      _log.error(ClientLogCategory.app, '内嵌服务日志末尾: $tail');
    } catch (_) {}
  }

  Future<void> _startLocalCore() async {
    if (_localCoreRunning && _localPort != null) return;
    _localStarting = true;
    _localCoreError = null;
    if (!_disposed) notifyListeners();
    try {
      final paths = await _localCorePathsProvider();
      _localPaths = paths;
      final creds = await _ensureLocalCredentials();
      final core = _localCore ??= LocalCoreService(logger: _log);
      LocalCoreOptions optionsFor(int port) => LocalCoreOptions(
        configPath: paths.configPath,
        dataDir: paths.dataDir,
        version: kClientVersion,
        localUsername: creds.$1,
        localPassword: creds.$2,
        listenHost: _localListenHost,
        listenPort: port,
      );
      int port;
      try {
        port = await core.start(optionsFor(_kLocalPreferredPort));
      } catch (e) {
        _log.warn(
          ClientLogCategory.app,
          '内嵌服务首选端口 $_kLocalPreferredPort 不可用，改用随机端口: $e',
        );
        port = await core.start(optionsFor(0));
      }
      _localPort = port;
      _localCoreRunning = true;
      _localCoreError = null;
    } catch (e) {
      _localCoreRunning = false;
      _localPort = null;
      _localCoreError = _errorMessage(e, '内嵌服务启动失败');
      rethrow;
    } finally {
      _localStarting = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _openLocalConnection({required bool autoLogin}) async {
    final port = _localPort;
    if (port == null) {
      throw LocalCoreException('内嵌服务尚未启动');
    }
    final base = 'http://127.0.0.1:$port';
    _localBaseUrl = base;
    _api?.close();
    final api = ApiClient(
      baseUrl: base,
      client: _apiClientFactory(),
      sseClientFactory: _sseClientFactory,
      logger: _log,
      onUnauthorized: _handleUnauthorized,
      onSessionChanged: _handleSessionChanged,
    );
    _api = api;
    var status = await api.authStatus();
    _authStatus = status;
    _localAutoLoginFailed = false;
    if (!status.authenticated && autoLogin && !_localRequireLogin) {
      final creds = await _ensureLocalCredentials();
      try {
        status = await api.login(creds.$1, creds.$2);
        _authStatus = status;
        _lastUsername = creds.$1;
      } on ApiError catch (e) {
        if (e.status == 401 || e.status == 429) {
          _localAutoLoginFailed = true;
        } else {
          rethrow;
        }
      }
    }
    _log.info(
      ClientLogCategory.auth,
      '本机内嵌服务连接完成',
      fields: <String, Object?>{
        'port': port,
        'authenticated': _authStatus?.authenticated ?? false,
        'auto_login_failed': _localAutoLoginFailed,
      },
    );
    if (_authStatus?.authenticated == true) {
      await _enterApp();
    } else {
      _stage = AppStage.needAuth;
      _bootError = _localAutoLoginFailed
          ? '本机账号密码可能已在后台修改，请重新输入本机管理员密码登录'
          : null;
      notifyListeners();
    }
  }

  Future<void> connectLocal() async {
    if (_localStarting) return;
    _lastServerStateAt = null;
    _log.info(ClientLogCategory.auth, '选择本机独立模式');
    _bootError = null;
    _localCoreError = null;
    final wasLocalNamespace = _cacheNamespaceLocal;
    _localMode = true;
    await _prefs?.setString(_kRunMode, 'local');
    _cancelEvents();
    _stopLocalPlayback(resetState: true);
    _api?.close();
    _api = null;
    if (!wasLocalNamespace) {
      _resetBootData();
      await _reinitializeCacheForMode();
      _applyLocalSnapshot();
    }
    notifyListeners();
    try {
      await _startLocalCore();
      await _openLocalConnection(autoLogin: true);
    } catch (e, stackTrace) {
      _log.error(
        ClientLogCategory.app,
        '启动本机独立模式失败: ${_errorMessage(e, '启动本机服务失败')}',
        fields: <String, Object?>{'stack': stackTrace.toString()},
      );
      _logLocalCoreLogs();
      _localCoreError = _errorMessage(e, '启动本机服务失败');
      _bootError = _localCoreError;
      _stage = AppStage.needServer;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> _stopLocalCoreAndClear() async {
    _cancelEvents();
    final api = _api;
    if (api != null) {
      try {
        await api.logout();
      } catch (e) {
        _log.debug(ClientLogCategory.auth, '本机退出登录失败，继续停止内嵌服务: $e');
      }
      api.close();
    }
    _api = null;
    final core = _localCore;
    if (core != null) {
      try {
        await core.stop();
      } catch (e) {
        _log.warn(ClientLogCategory.app, '停止内嵌服务异常: $e');
      }
    }
    _localCoreRunning = false;
    _localPort = null;
    _localBaseUrl = '';
    _localAutoLoginFailed = false;
  }

  /// Switches the embedded core listen host (127.0.0.1 for local playback,
  /// 0.0.0.0 when LAN web access or Xiaomi speakers are needed).
  Future<void> setLocalListenHost(String host) async {
    final normalized = host.trim().isEmpty ? '127.0.0.1' : host.trim();
    if (_localListenHost == normalized) return;
    final previous = _localListenHost;
    _localListenHost = normalized;
    if (!_localMode) return;
    try {
      await _restartLocalCore();
      await _prefs?.setBool(_kLocalLan, normalized == '0.0.0.0');
    } catch (e) {
      _localListenHost = previous;
      try {
        await _restartLocalCore();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _restartLocalCore() async {
    _stopLocalPlayback(resetState: true);
    await _stopLocalCoreAndClear();
    _lastServerStateAt = null;
    _stage = AppStage.booting;
    notifyListeners();
    await _startLocalCore();
    await _openLocalConnection(autoLogin: true);
  }

  Future<AuthStatus> connectToServer(String rawUrl) async {
    final normalized = ApiClient.normalizeBaseUrl(rawUrl);
    final needsRemoteCache = _localMode || _cacheNamespaceLocal;
    if (_localMode) {
      _log.info(ClientLogCategory.auth, '退出本机独立模式，切换到远程服务器');
      _stopLocalPlayback(resetState: true);
      await _stopLocalCoreAndClear();
      _localMode = false;
      _localAutoLoginFailed = false;
      await _prefs?.setString(_kRunMode, 'remote');
    }
    if (needsRemoteCache) {
      _resetBootData();
      await _reinitializeCacheForMode();
    }
    _log.info(
      ClientLogCategory.auth,
      '开始连接服务器',
      fields: <String, Object?>{'server': normalized},
    );
    _bootError = null;
    final sameServer = normalized == _savedServerUrl;
    _lastServerStateAt = null;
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
      if (_localMode) {
        _localUsernameValue = username.trim();
        _localPasswordValue = password;
        _localAutoLoginFailed = false;
        _localRequireLogin = false;
        await _prefs?.remove(_kLocalRequireLogin);
        await _prefs?.setString(_kLocalUsername, _localUsernameValue);
        await _prefs?.setString(_kLocalPassword, _localPasswordValue);
      }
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
      if (_localMode) {
        _localUsernameValue = username.trim();
        _localPasswordValue = password;
        await _prefs?.setString(_kLocalUsername, _localUsernameValue);
        await _prefs?.setString(_kLocalPassword, _localPasswordValue);
      }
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
    final previousStage = _stage;
    _applyLocalSnapshot();
    _stage = AppStage.ready;
    _bootError = null;
    notifyListeners();

    Bootstrap boot;
    try {
      boot = await api.bootstrap();
    } catch (e) {
      if (!_disposed && _isNetworkError(e) && _hasLocalSnapshot) {
        _log.warn(
          ClientLogCategory.network,
          '启动时无法连接服务器，使用本地缓存进入离线模式: ${_errorMessage(e, '网络不可用')}',
        );
        _enterOfflineMode('无法连接服务器，已使用本地缓存进入离线模式');
        _startEvents();
        unawaited(_loadTracks(_selectedPlaylistId, silent: true));
        return;
      }
      if (!_disposed) {
        _stage = previousStage;
        notifyListeners();
      }
      rethrow;
    }
    if (_disposed) return;
    final keptLocalPlayback = _player.track != null || _offlineMode;
    _applyBootstrapData(boot);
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

    if (!keptLocalPlayback) {
      var initialPlayer = boot.player;
      if (initialPlayer.target == OutputTarget.speaker &&
          !initialPlayer.playing &&
          isLan &&
          bound) {
        initialPlayer = initialPlayer.copyWith(
          target: OutputTarget.local,
          deviceDid: '',
        );
      }
      _applyPlayerState(initialPlayer, notify: false);
    }
    notifyListeners();

    unawaited(_loadTracks(_selectedPlaylistId, silent: _tracks.isNotEmpty));
    unawaited(loadPlugins());
    unawaited(_requestNotificationPermission());
    _startEvents();
  }

  bool get _hasLocalSnapshot =>
      _playlists.isNotEmpty ||
      _favorites.isNotEmpty ||
      _tracks.isNotEmpty ||
      (_metaCache?.playlistTrackListCount ?? 0) > 0 ||
      cachedCoverCount > 0 ||
      cachedLyricCount > 0;

  List<Track>? _localTracksForPlaylist(String playlistId) {
    final meta = _metaCache;
    if (meta == null) return null;
    if (meta.hasPlaylistTracks(playlistId)) {
      return meta.tracksForPlaylist(playlistId);
    }
    if (playlistId == 'favorites' && meta.favorites.isNotEmpty) {
      return meta.favorites;
    }
    return null;
  }

  void _applyLocalSnapshot() {
    final meta = _metaCache;
    if (meta == null) return;
    if (meta.playlists.isNotEmpty) {
      _playlists = List<Playlist>.unmodifiable(meta.playlists);
    }
    if (meta.favorites.isNotEmpty) {
      _favorites = List<Track>.unmodifiable(meta.favorites);
    }
    if (_playlists.isNotEmpty &&
        !_playlists.any((playlist) => playlist.id == _selectedPlaylistId)) {
      _selectedPlaylistId = _playlists.any((playlist) => playlist.id == 'all')
          ? 'all'
          : _playlists.first.id;
    }
    final cachedTracks = _localTracksForPlaylist(_selectedPlaylistId);
    if (cachedTracks != null) {
      _tracks = cachedTracks;
      _tracksTotal = cachedTracks.length;
      _tracksLoading = false;
      _tracksError = null;
    }
  }

  Future<void> _persistPlaylists() async {
    final meta = _metaCache;
    if (meta == null) return;
    try {
      await meta.savePlaylists(_playlists);
      _notifyCacheStatsSoon();
    } catch (e) {
      _log.debug(ClientLogCategory.cache, '保存本地歌单缓存失败: $e');
    }
  }

  Future<void> _persistFavorites() async {
    final meta = _metaCache;
    if (meta == null) return;
    try {
      await meta.saveFavorites(_favorites);
      _notifyCacheStatsSoon();
    } catch (e) {
      _log.debug(ClientLogCategory.cache, '保存本地收藏缓存失败: $e');
    }
  }

  Future<void> _persistPlaylistTracks(
    String playlistId,
    List<Track> tracks,
  ) async {
    final meta = _metaCache;
    if (meta == null) return;
    try {
      await meta.savePlaylistTracks(playlistId, tracks);
      _notifyCacheStatsSoon();
    } catch (e) {
      _log.debug(ClientLogCategory.cache, '保存歌单曲目缓存失败: $e');
    }
  }

  void _notifyCacheStatsSoon() {
    if (_disposed) return;
    _cacheStatsNotifyTimer?.cancel();
    _cacheStatsNotifyTimer = Timer(const Duration(milliseconds: 120), () {
      _cacheStatsNotifyTimer = null;
      if (!_disposed) notifyListeners();
    });
  }

  Future<void> flushLocalCache() async {
    await _metaCache?.flush();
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
    _playlists = List<Playlist>.unmodifiable(boot.library.playlists);
    _favorites = List<Track>.unmodifiable(boot.favorites);
    _devices = boot.devices;
    if (_playlists.isNotEmpty &&
        !_playlists.any((playlist) => playlist.id == _selectedPlaylistId)) {
      _selectedPlaylistId = _playlists.any((playlist) => playlist.id == 'all')
          ? 'all'
          : _playlists.first.id;
    }
    unawaited(_persistPlaylists());
    unawaited(_persistFavorites());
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
    if (_localMode) {
      await disconnectServer();
      _emitToast('已退出本机独立模式');
      return;
    }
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
    if (_localMode) {
      _localRequireLogin = true;
      _cancelEvents();
      await _prefs?.setBool(_kLocalRequireLogin, true);
    }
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
    if (_localMode) {
      _stopLocalPlayback(resetState: true);
      await _stopLocalCoreAndClear();
      _localMode = false;
      _resetBootData();
      _authStatus = null;
      _stage = AppStage.needServer;
      _bootError = null;
      await _prefs?.setString(_kRunMode, '');
      _log.info(ClientLogCategory.auth, '已退出本机独立模式');
      notifyListeners();
      return;
    }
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
    await _prefs?.setString(_kRunMode, '');
    _log.info(ClientLogCategory.auth, '已断开服务器连接');
    notifyListeners();
  }

  void _resetBootData() {
    _lastServerStateAt = null;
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
    _searchPage = 1;
    _searchTotal = 0;
    _searchHasMore = false;
    _searchPageLoading = false;
    _realtimeConnected = false;
    _realtimeEverConnected = false;
    _offlineMode = false;
    _offlineResyncPending = false;
    _volumeOverride = null;
    _failedKey = null;
    _resetFailureTracking();
  }

  void _handleUnauthorized() {
    if (_handlingUnauthorized || _disposed) return;
    if (_localMode && _localReauthInProgress) return;
    _handlingUnauthorized = true;
    try {
      _cancelEvents();
      _stopLocalPlayback(resetState: true);
      _resetBootData();
      _authStatus =
          (_authStatus ??
                  const AuthStatus(configured: true, authenticated: false))
              .copyWith(authenticated: false, clearSession: true);
      if (_localMode && !_localAutoLoginFailed && !_localRequireLogin) {
        _log.warn(ClientLogCategory.auth, '本机登录状态已失效，尝试自动重新登录');
        unawaited(_reattemptLocalAutoLogin());
        return;
      }
      _stage = AppStage.needAuth;
      _bootError = _localMode ? '本机账号密码可能已在后台修改，请重新输入本机管理员密码登录' : null;
      _log.warn(ClientLogCategory.auth, '登录状态已失效，已清除本地会话');
      _emitToast('登录状态已失效，请重新登录', error: true);
      notifyListeners();
    } finally {
      _handlingUnauthorized = false;
    }
  }

  Future<void> _reattemptLocalAutoLogin() async {
    if (!_localMode || _localReauthInProgress) return;
    final api = _api;
    if (api == null) return;
    _localReauthInProgress = true;
    try {
      final creds = await _ensureLocalCredentials();
      final status = await api.login(creds.$1, creds.$2);
      if (_disposed || _api != api || _localRequireLogin) return;
      _authStatus = status;
      _lastUsername = creds.$1;
      _localAutoLoginFailed = false;
      _bootError = null;
      await _enterApp();
      _log.info(ClientLogCategory.auth, '本机会话已自动重新登录');
    } catch (e) {
      if (_disposed || _api != api || _localRequireLogin) return;
      _localAutoLoginFailed = true;
      _stage = AppStage.needAuth;
      _bootError = '本机账号密码可能已在后台修改，请重新输入本机管理员密码登录';
      _log.warn(ClientLogCategory.auth, '本机自动重新登录失败: $e');
      notifyListeners();
    } finally {
      _localReauthInProgress = false;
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
      if (_offlineMode) {
        _offlineMode = false;
        _offlineResyncPending = true;
        _log.info(ClientLogCategory.network, '网络连接已恢复');
        _emitToast('网络已恢复');
        unawaited(_resyncPlayerToServer());
      }
      notifyListeners();
    }
  }

  void _scheduleReconnect(int generation) {
    if (generation != _eventsGeneration || _stage != AppStage.ready) return;
    if (_realtimeConnected) {
      _realtimeConnected = false;
      notifyListeners();
    }
    if (!_offlineMode && !_disposed) {
      _offlineMode = true;
      _log.warn(ClientLogCategory.network, '实时连接已断开，切换到离线播放模式（仅可播放已完整缓存的歌曲）');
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
    if (event.event == 'player' && _offlineResyncPending) {
      return;
    }
    switch (event.event) {
      case 'player':
        // Local playback is owned by this device and does not take part in
        // server-side multi-device player sync. Only speaker output follows
        // server player events.
        if (_player.target == OutputTarget.local) break;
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
        _playlists = List<Playlist>.unmodifiable(library.playlists);
        unawaited(_persistPlaylists());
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
      if (_tracks.isNotEmpty) {
        unawaited(_persistPlaylistTracks(_selectedPlaylistId, _tracks));
      }
      if (_favorites.isNotEmpty) {
        unawaited(_persistFavorites());
      }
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
      _favorites = List<Track>.unmodifiable(favs);
      unawaited(_persistFavorites());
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
    final cached = _localTracksForPlaylist(playlistId);
    final cachedHas = cached != null;
    if (cachedHas) {
      _tracks = cached;
      _tracksTotal = cached.length;
      _tracksLoading = false;
      _tracksError = null;
    } else {
      _tracks = const <Track>[];
      _tracksTotal = 0;
      _tracksError = null;
      _tracksLoading = !_offlineMode;
    }
    unawaited(_prefs?.setString(_kSelectedPlaylist, playlistId));
    if (_offlineMode) {
      if (!cachedHas) {
        _tracksError = '当前离线，这个歌单还没有本地缓存';
      }
      notifyListeners();
      return;
    }
    notifyListeners();
    unawaited(_loadTracks(playlistId, silent: cachedHas));
  }

  void setLibraryFilter(String value) {
    if (_libraryFilter == value) return;
    _libraryFilter = value;
    notifyListeners();
  }

  Future<void> _loadTracks(String playlistId, {bool silent = false}) async {
    final api = _api;
    if (api == null) return;
    if (_offlineMode) {
      if (!silent) {
        final cached = _localTracksForPlaylist(playlistId);
        if (cached != null) {
          _tracks = cached;
          _tracksTotal = cached.length;
          _tracksError = null;
          _tracksLoading = false;
          notifyListeners();
        }
      }
      return;
    }
    final seq = ++_tracksRequestSeq;
    if (!silent) {
      _tracksLoading = true;
      _tracksError = null;
      notifyListeners();
    }
    try {
      final response = await api.libraryTracks(playlistId);
      if (seq != _tracksRequestSeq || _disposed) return;
      _tracks = List<Track>.unmodifiable(response.tracks);
      _tracksTotal = response.total > 0
          ? response.total
          : response.tracks.length;
      _tracksError = null;
      _syncTrackMediaMetadata();
      unawaited(_persistPlaylistTracks(playlistId, _tracks));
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
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        final cached = _localTracksForPlaylist(playlistId);
        _log.warn(
          ClientLogCategory.library,
          '网络不可用，加载曲库歌曲失败',
          fields: <String, Object?>{
            'playlist_id': playlistId,
            'has_local_cache': cached != null,
          },
        );
        if (!silent) {
          if (cached != null) {
            _tracks = cached;
            _tracksTotal = cached.length;
            _tracksError = null;
          } else {
            _tracks = const <Track>[];
            _tracksTotal = 0;
            _tracksError = '当前离线，且这个歌单没有本地缓存';
          }
        }
        return;
      }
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
    unawaited(_persistPlaylists());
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
    unawaited(_metaCache?.removePlaylistTracks(id));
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
      _favorites = List<Track>.unmodifiable(list);
      unawaited(_persistFavorites());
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

  static const int searchPageSize = 24;

  Future<void> search(String query, {String? source}) async {
    final text = query.trim();
    if (source != null) _searchSource = source;
    _searchQuery = text;
    _searchPage = 1;
    _searchTotal = 0;
    _searchHasMore = false;
    _searchPageLoading = false;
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
      final response = await api.searchOnline(
        text,
        source: _searchSource,
        page: 1,
        limit: searchPageSize,
      );
      if (seq != _searchRequestSeq) return;
      _searchQuery = response.query.isEmpty ? text : response.query;
      _searchResults = response.results;
      _searchPage = response.page > 0 ? response.page : 1;
      _searchTotal = response.total;
      _searchHasMore = response.hasMore;
      _log.info(
        ClientLogCategory.search,
        '在线搜索完成',
        fields: <String, Object?>{
          'query': text,
          'source': _searchSource,
          'page': _searchPage,
          'results': response.results.length,
          'total': response.total,
          'has_more': response.hasMore,
          'warnings': response.warnings.length,
        },
      );
      if (response.warnings.isNotEmpty) {
        _log.warn(
          ClientLogCategory.search,
          '在线搜索部分来源失败: ${response.warnings.join('；')}',
          fields: <String, Object?>{'query': text, 'source': _searchSource},
        );
        _emitToast('部分来源搜索失败：${response.warnings.join('；')}', error: true);
      }
    } catch (e) {
      if (seq != _searchRequestSeq) return;
      _log.warn(
        ClientLogCategory.search,
        '在线搜索失败: ${_errorMessage(e, '在线搜索失败')}',
        fields: <String, Object?>{'query': text, 'source': _searchSource},
      );
      _searchResults = const <Track>[];
      _searchPage = 1;
      _searchTotal = 0;
      _searchHasMore = false;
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

  Future<void> goToSearchPage(int page) async {
    final targetPage = page < 1 ? 1 : page;
    if (_searching || _searchPageLoading) return;
    if (targetPage == _searchPage) return;
    final text = _searchQuery.trim();
    if (text.isEmpty) return;
    final api = _api;
    if (api == null) return;
    final seq = ++_searchRequestSeq;
    _searchPageLoading = true;
    notifyListeners();
    try {
      final response = await api.searchOnline(
        text,
        source: _searchSource,
        page: targetPage,
        limit: searchPageSize,
      );
      if (seq != _searchRequestSeq) return;
      _searchQuery = response.query.isEmpty ? text : response.query;
      _searchResults = response.results;
      _searchPage = response.page > 0 ? response.page : targetPage;
      _searchTotal = response.total;
      _searchHasMore = response.hasMore;
      _log.info(
        ClientLogCategory.search,
        '在线搜索翻页完成',
        fields: <String, Object?>{
          'query': text,
          'source': _searchSource,
          'page': _searchPage,
          'results': response.results.length,
          'total': response.total,
          'has_more': response.hasMore,
        },
      );
    } catch (e) {
      if (seq != _searchRequestSeq) return;
      _log.warn(
        ClientLogCategory.search,
        '在线搜索翻页失败: ${_errorMessage(e, '加载搜索结果失败')}',
        fields: <String, Object?>{
          'query': text,
          'source': _searchSource,
          'page': targetPage,
        },
      );
      _emitToast(_errorMessage(e, '加载搜索结果失败'), error: true);
    } finally {
      if (seq == _searchRequestSeq) {
        _searchPageLoading = false;
        notifyListeners();
      }
    }
  }

  void clearSearch() {
    _searchRequestSeq += 1;
    _searchQuery = '';
    _searching = false;
    _searchResults = const <Track>[];
    _searchPage = 1;
    _searchTotal = 0;
    _searchHasMore = false;
    _searchPageLoading = false;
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
    final updatedAt = next.updatedAt.trim();
    final isServerTimestamp =
        updatedAt.endsWith('Z') ||
        RegExp(r'[+-]\d{2}:\d{2}$').hasMatch(updatedAt);
    if (isServerTimestamp) {
      final incomingAt = DateTime.tryParse(updatedAt);
      if (incomingAt != null) {
        final last = _lastServerStateAt;
        if (last != null && incomingAt.isBefore(last)) {
          return;
        }
        if (last == null || incomingAt.isAfter(last)) {
          _lastServerStateAt = incomingAt;
        }
      }
    }
    if (!next.queueProvided) {
      next = next.copyWith(queue: previous.queue, queueProvided: true);
    }
    final previousQueueKey = previous.queue
        .map((track) => track.id)
        .join('\u0000');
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
      } else if (key != _loadedKey &&
          key != _preparingKey &&
          key != _failedKey) {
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
    if (cache == null || api == null || _offlineMode || !state.playing) return;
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
    if (cache.isCached(nextTrack) || _prefetchingKey != null) return;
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
      if (_offlineMode && !cache.isCached(track)) {
        throw CacheDownloadException('当前网络不可用，只能播放已完整缓存的歌曲', network: true);
      }
      var streamStarted = false;

      Future<bool> startStream(List<int> firstChunk, String contentType) async {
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
          streamStarted = true;
          _failedTrackIds.clear();
          _prefetchTrackMetadata(track);
          final latest = _player;
          if (latest.target == OutputTarget.local &&
              _playbackKey(latest) == key &&
              latest.playing) {
            _enginePlaying = true;
            await engine.resume();
            if (!_player.playing) {
              _enginePlaying = false;
              await engine.pause();
            }
          }
          // Streaming playback has started; stop showing the preparation
          // spinner while the cache download continues in the background.
          _preparingKey = null;
          _preparingTrack = null;
          _preparingReceived = 0;
          _preparingTotal = null;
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
          if (generation != _prepareGeneration ||
              (!streamStarted && _preparingKey != key)) {
            throw CacheDownloadException('播放准备已取消', aborted: true);
          }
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

      if (generation != _prepareGeneration) return;
      if (!streamStarted && _preparingKey != key) return;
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
        if (_offlineMode) rethrow;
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
      _prefetchTrackMetadata(track);
      _preparingKey = null;
      _preparingTrack = null;
      _preparingReceived = 0;
      _preparingTotal = null;
      _enginePlaying = false;
      _localPosition = 0;
      _localDuration = 0;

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
      if (_isNetworkError(e)) {
        _enterOfflineMode();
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
    final hasOtherTracks = queueIds.any((id) => !_failedTrackIds.contains(id));
    final canSkip = _player.target == OutputTarget.local || api != null;
    if (canSkip && track != null && hasOtherTracks) {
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
    if (api == null && _player.target != OutputTarget.local) return;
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
      _log.error(ClientLogCategory.playback, '播放失败后自动切换下一首失败: $e');
      _emitToast(_errorMessage(e, '自动切换下一首失败'), error: true);
      await _pauseServerAfterFailure();
    } finally {
      _failureSkipPending = false;
      _lastAppliedSkipTrackId = null;
    }
  }

  Future<_FailureSkipOutcome> _advanceToNextPlayable(
    ApiClient? api,
    int intent,
  ) async {
    if (_failedTrackIds.isEmpty) return _FailureSkipOutcome.invalidated;
    if (_offlineMode || _player.target == OutputTarget.local) {
      return _advanceLocalAfterFailure(intent, requireCached: _offlineMode);
    }
    if (api == null) return _FailureSkipOutcome.invalidated;
    final uniqueQueueIds = _player.queue.map((entry) => entry.id).toSet();
    final attempts = max(3, uniqueQueueIds.length * 2 + 1);
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (_disposed ||
          intent != _playbackIntent ||
          _stage != AppStage.ready ||
          !identical(_api, api)) {
        return _FailureSkipOutcome.invalidated;
      }
      PlayerState state;
      try {
        state = await api.next(auto: false);
      } catch (e) {
        if (_isNetworkError(e)) {
          _enterOfflineMode();
          return _advanceLocalAfterFailure(intent, requireCached: true);
        }
        rethrow;
      }
      if (_disposed ||
          intent != _playbackIntent ||
          _stage != AppStage.ready ||
          !identical(_api, api)) {
        return _FailureSkipOutcome.invalidated;
      }
      final nextTrack = state.track;
      if (nextTrack == null || !state.playing) {
        _log.info(ClientLogCategory.playback, '播放队列已到末尾，停止自动跳过');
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
    _log.warn(ClientLogCategory.playback, '跳过失败歌曲后仍未找到可播放的下一首');
    await _pauseServerAfterFailure();
    return _FailureSkipOutcome.stopped;
  }

  _FailureSkipOutcome _advanceLocalAfterFailure(
    int intent, {
    required bool requireCached,
  }) {
    if (_disposed || intent != _playbackIntent) {
      return _FailureSkipOutcome.invalidated;
    }
    final queue = _player.queue;
    if (queue.isEmpty) {
      _applyPlayerState(
        _player.copyWith(playing: false, position: 0, updatedAt: _nowIso()),
      );
      return _FailureSkipOutcome.stopped;
    }
    final allowWrap = _player.mode != PlayMode.sequence;
    final length = queue.length;
    final start = _player.index.clamp(0, length - 1);
    for (var step = 1; step <= length; step++) {
      var index = start + step;
      if (allowWrap) {
        index = index % length;
      } else if (index >= length) {
        break;
      }
      final candidate = queue[index];
      if (_failedTrackIds.contains(candidate.id)) continue;
      if (requireCached && !isTrackCached(candidate)) continue;
      _applyLocalPlayingTrack(candidate, queue, index);
      _lastAppliedSkipTrackId = candidate.id;
      _log.info(
        ClientLogCategory.playback,
        requireCached ? '离线模式下跳过失败歌曲，继续播放已缓存歌曲' : '本机播放跳过失败歌曲，继续播放下一首',
        fields: <String, Object?>{
          'track_id': candidate.id,
          'title': candidate.title,
        },
      );
      return _FailureSkipOutcome.applied;
    }
    _log.info(
      ClientLogCategory.playback,
      requireCached ? '离线模式下没有其他已完整缓存的歌曲，停止播放' : '本机播放队列没有其他可播放歌曲，停止播放',
    );
    _applyPlayerState(
      _player.copyWith(playing: false, position: 0, updatedAt: _nowIso()),
    );
    return _FailureSkipOutcome.stopped;
  }

  Future<void> _pauseServerAfterFailure() async {
    if (_offlineMode || _player.target == OutputTarget.local) {
      _applyPlayerState(_player.copyWith(playing: false, updatedAt: _nowIso()));
      return;
    }
    try {
      final state = await _api?.pause();
      if (state != null && !_disposed) _applyPlayerState(state);
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        _applyPlayerState(
          _player.copyWith(playing: false, updatedAt: _nowIso()),
        );
        return;
      }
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

  bool _isNetworkError(Object error) {
    if (error is ApiError) return error.status == 0;
    if (error is CacheDownloadException) return error.network;
    if (error is SocketException ||
        error is TimeoutException ||
        error is http.ClientException) {
      return true;
    }
    return false;
  }

  String _nowIso() => DateTime.now().toIso8601String();

  void _enterOfflineMode([String? message]) {
    if (_offlineMode || _disposed) return;
    _offlineMode = true;
    _lastServerStateAt = null;
    _log.warn(
      ClientLogCategory.network,
      message ?? '网络不可用，切换到离线播放模式（仅可播放已完整缓存的歌曲）',
    );
    _emitToast(message ?? '网络不可用，仅可播放已完整缓存的歌曲');
    notifyListeners();
  }

  void _applyLocalPlayingTrack(
    Track track,
    List<Track> queue,
    int index, {
    bool playing = true,
    double? position,
  }) {
    final current = _player;
    _applyPlayerState(
      PlayerState(
        target: OutputTarget.local,
        deviceDid: current.deviceDid,
        playing: playing,
        track: track,
        queue: queue,
        index: index,
        mode: current.mode,
        volume: displayVolume,
        position: position ?? 0,
        duration: track.duration,
        playToken: current.playToken + 1,
        updatedAt: _nowIso(),
      ),
    );
  }

  int? _nextLocalPlayableIndex({
    required int fromIndex,
    required int direction,
    required bool allowWrap,
    bool allowCurrentWhenOnly = true,
    bool requireCached = true,
  }) {
    final queue = _player.queue;
    final length = queue.length;
    if (length == 0) return null;
    final start = fromIndex.clamp(0, length - 1);
    for (var step = 1; step <= length; step++) {
      var index = start + direction * step;
      if (allowWrap) {
        index = ((index % length) + length) % length;
      } else if (index < 0 || index >= length) {
        return null;
      }
      if (index == start) {
        if (step < length) continue;
        if (!allowCurrentWhenOnly) return null;
      }
      final candidate = queue[index];
      if (_failedTrackIds.contains(candidate.id)) continue;
      if (requireCached && !isTrackCached(candidate)) continue;
      return index;
    }
    return null;
  }

  int? _selectLocalAutoNextIndex({required bool requireCached}) {
    final queue = _player.queue;
    if (queue.isEmpty) return null;
    final current = _player.track;
    if (_player.mode == PlayMode.repeatOne) {
      if (current == null ||
          _failedTrackIds.contains(current.id) ||
          (requireCached && !isTrackCached(current))) {
        return null;
      }
      return _player.index.clamp(0, queue.length - 1);
    }
    if (_player.mode == PlayMode.shuffle) {
      final candidates = <int>[];
      for (var i = 0; i < queue.length; i++) {
        final track = queue[i];
        if (track.id == current?.id) continue;
        if (_failedTrackIds.contains(track.id)) continue;
        if (requireCached && !isTrackCached(track)) continue;
        candidates.add(i);
      }
      if (candidates.isEmpty) return null;
      return candidates[Random().nextInt(candidates.length)];
    }
    return _nextLocalPlayableIndex(
      fromIndex: _player.index,
      direction: 1,
      allowWrap: _player.mode == PlayMode.repeatAll,
      allowCurrentWhenOnly: _player.mode == PlayMode.repeatAll,
      requireCached: requireCached,
    );
  }

  bool _playOfflineIndex(
    int index, {
    bool notifyError = true,
    bool requireCached = true,
  }) {
    final queue = _player.queue;
    if (index < 0 || index >= queue.length) return false;
    final track = queue[index];
    if (_failedTrackIds.contains(track.id) ||
        (requireCached && !isTrackCached(track))) {
      if (notifyError) {
        _emitToast('当前网络不可用，只能播放已完整缓存的歌曲', error: true);
      }
      return false;
    }
    _applyLocalPlayingTrack(track, queue, index);
    return true;
  }

  void _playTrackOffline(
    Track track,
    List<Track> queue,
    int index,
    OutputTarget requestedTarget,
  ) {
    if (requestedTarget == OutputTarget.speaker) {
      _log.warn(ClientLogCategory.playback, '离线模式下无法控制小爱音箱，已切换为本机播放');
    }
    if (!isTrackCached(track)) {
      _emitToast('当前网络不可用，只能播放已完整缓存的歌曲', error: true);
      return;
    }
    _applyLocalPlayingTrack(track, queue, index);
  }

  bool _localAutoNext({required bool requireCached}) {
    final index = _selectLocalAutoNextIndex(requireCached: requireCached);
    if (index != null) {
      _log.info(
        ClientLogCategory.playback,
        requireCached ? '离线模式自动切换到下一首已缓存歌曲' : '本机播放自动切换到下一首歌曲',
        fields: <String, Object?>{
          'track_id': _player.queue[index].id,
          'title': _player.queue[index].title,
        },
      );
      _playOfflineIndex(
        index,
        notifyError: false,
        requireCached: requireCached,
      );
      return true;
    }
    _log.info(
      ClientLogCategory.playback,
      requireCached ? '离线模式下没有可继续播放的已缓存歌曲，停止播放' : '本机播放队列已到末尾，停止播放',
    );
    _applyPlayerState(
      _player.copyWith(playing: false, position: 0, updatedAt: _nowIso()),
    );
    return false;
  }

  void _playTrackLocal(Track track, List<Track> queue, int index) {
    _applyLocalPlayingTrack(track, queue, index);
  }

  Future<void> _resumeLocalOffline() async {
    final track = _player.track;
    if (track == null || !isTrackCached(track)) {
      _emitToast('当前网络不可用，只能播放已完整缓存的歌曲', error: true);
      return;
    }
    _backgroundPlaybackStopped = false;
    _failedKey = null;
    final duration = displayDuration;
    var position = _loadedKey != null ? _localPosition : _player.position;
    if (duration > 0 && position >= duration - 0.5) {
      position = 0;
      _localPosition = 0;
      if (_loadedKey != null) {
        await _seekEngine(Duration.zero);
      }
    }
    _applyPlayerState(
      _player.copyWith(
        target: OutputTarget.local,
        playing: true,
        position: position,
        updatedAt: _nowIso(),
      ),
    );
  }

  void _pauseLocalOffline() {
    final track = _player.track;
    if (track == null ||
        _player.target != OutputTarget.local ||
        (_loadedKey == null && !isTrackCached(track))) {
      _emitToast('当前网络不可用，只能播放已完整缓存的歌曲', error: true);
      return;
    }
    _applyPlayerState(_player.copyWith(playing: false, updatedAt: _nowIso()));
  }

  void _stopLocalOffline() {
    _applyPlayerState(
      _player.copyWith(playing: false, position: 0, updatedAt: _nowIso()),
    );
  }

  Future<void> _resyncPlayerToServer() async {
    // Local playback stays independent from server player state. Only smart
    // speaker playback participates in server-side multi-device sync.
    _offlineResyncPending = false;
    if (!_disposed) notifyListeners();
  }

  Future<void> _handleAutoNext() async {
    if (_autoNextPending) return;
    _autoNextPending = true;
    notifyListeners();
    try {
      if (_offlineMode || _player.target == OutputTarget.local) {
        _localAutoNext(requireCached: _offlineMode);
        return;
      }
      final api = _api;
      if (api == null) {
        _enterOfflineMode();
        _localAutoNext(requireCached: true);
        return;
      }
      try {
        final state = await api.next(auto: true);
        if (!_disposed) {
          _applyPlayerState(state);
          _log.debug(ClientLogCategory.playback, '自动切歌成功');
        }
      } catch (e) {
        if (_isNetworkError(e)) {
          _enterOfflineMode();
          _localAutoNext(requireCached: true);
          return;
        }
        rethrow;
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
    if (_offlineMode) {
      _playTrackOffline(requestedTrack, queue, safeIndex, target);
      return;
    }
    if (target == OutputTarget.local) {
      _playTrackLocal(requestedTrack, queue, safeIndex);
      return;
    }
    final api = _api;
    if (api == null) {
      _enterOfflineMode();
      _playTrackOffline(requestedTrack, queue, safeIndex, target);
      return;
    }
    try {
      var state = await api.play(
        track: requestedTrack,
        queue: queue,
        index: safeIndex,
        target: target,
        deviceDid: deviceDid,
      );
      if (!state.queueProvided) {
        state = state.copyWith(queue: queue, queueProvided: true);
      }
      _applyPlayerState(state);
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        _log.warn(
          ClientLogCategory.playback,
          '播放请求网络不可用，尝试离线播放已缓存歌曲',
          fields: <String, Object?>{
            'track_id': requestedTrack.id,
            'title': requestedTrack.title,
          },
        );
        _playTrackOffline(requestedTrack, queue, safeIndex, target);
        return;
      }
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
    _resetFailureTracking();
    final desiredMode = shuffle
        ? PlayMode.shuffle
        : (_settings.playlistPlayMode == 'repeat_all'
              ? PlayMode.repeatAll
              : PlayMode.shuffle);
    final randomStart = shuffle || _settings.playlistStartMode != 'first';
    final startIndex = randomStart ? Random().nextInt(list.length) : 0;
    final target = effectiveSelectionTarget;
    if (_offlineMode || target == OutputTarget.local) {
      if (_player.mode != desiredMode) {
        _applyPlayerState(
          _player.copyWith(mode: desiredMode, updatedAt: _nowIso()),
        );
      }
      await playTrack(list, startIndex);
      return;
    }
    final api = _api;
    if (api == null) {
      _enterOfflineMode();
      if (_player.mode != desiredMode) {
        _applyPlayerState(
          _player.copyWith(mode: desiredMode, updatedAt: _nowIso()),
        );
      }
      await playTrack(list, startIndex);
      return;
    }
    try {
      if (_player.mode != desiredMode) {
        final state = await api.setMode(desiredMode);
        _applyPlayerState(state);
      }
      await playTrack(list, startIndex);
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        if (_player.mode != desiredMode) {
          _applyPlayerState(
            _player.copyWith(mode: desiredMode, updatedAt: _nowIso()),
          );
        }
        await playTrack(list, startIndex);
        return;
      }
      _log.error(ClientLogCategory.playback, '播放列表失败: $e');
      _emitToast(_errorMessage(e, '播放失败'), error: true);
    }
  }

  Future<void> playPause() async {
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
    _resetFailureTracking();
    if (_offlineMode) {
      _pauseLocalOffline();
      return;
    }
    if (_player.target == OutputTarget.local) {
      if (_player.track == null) return;
      final position = _loadedKey != null ? _localPosition : _player.position;
      _applyPlayerState(
        _player.copyWith(
          playing: false,
          position: position,
          updatedAt: _nowIso(),
        ),
      );
      return;
    }
    final api = _api;
    if (api == null) return;
    try {
      _applyPlayerState(await api.pause());
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        _pauseLocalOffline();
        return;
      }
      _log.warn(ClientLogCategory.playback, '暂停播放失败: $e');
      _emitToast(_errorMessage(e, '播放控制失败'), error: true);
    }
  }

  Future<void> _resumePlayback() async {
    _resetFailureTracking();
    if (_offlineMode) {
      await _resumeLocalOffline();
      return;
    }
    if (_player.target == OutputTarget.local) {
      if (_player.track == null) return;
      _backgroundPlaybackStopped = false;
      _failedKey = null;
      final duration = displayDuration;
      var position = _loadedKey != null ? _localPosition : _player.position;
      if (duration > 0 && position >= duration - 0.5) {
        _localPosition = 0;
        position = 0;
        if (_loadedKey != null) {
          unawaited(_seekEngine(Duration.zero));
        }
      }
      _applyPlayerState(
        _player.copyWith(
          playing: true,
          position: position,
          updatedAt: _nowIso(),
        ),
      );
      return;
    }
    final api = _api;
    if (api == null) return;
    try {
      _backgroundPlaybackStopped = false;
      _failedKey = null;
      _applyPlayerState(await api.resume());
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        await _resumeLocalOffline();
        return;
      }
      _log.warn(ClientLogCategory.playback, '恢复播放失败: $e');
      _emitToast(_errorMessage(e, '播放控制失败'), error: true);
    }
  }

  Future<void> next() async {
    _resetFailureTracking();
    if (_offlineMode || _player.target == OutputTarget.local) {
      final requireCached = _offlineMode;
      final index = _nextLocalPlayableIndex(
        fromIndex: _player.index,
        direction: 1,
        allowWrap: _player.mode != PlayMode.sequence,
        allowCurrentWhenOnly: _player.mode == PlayMode.repeatAll,
        requireCached: requireCached,
      );
      if (index == null) {
        if (requireCached) {
          _emitToast('当前没有更多已完整缓存的歌曲', error: true);
        } else {
          _applyPlayerState(
            _player.copyWith(
              playing: false,
              position: _player.duration,
              updatedAt: _nowIso(),
            ),
          );
        }
        return;
      }
      _playOfflineIndex(index, requireCached: requireCached);
      return;
    }
    final api = _api;
    if (api == null) return;
    try {
      _applyPlayerState(await api.next(auto: false));
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        final index = _nextLocalPlayableIndex(
          fromIndex: _player.index,
          direction: 1,
          allowWrap: _player.mode != PlayMode.sequence,
          allowCurrentWhenOnly: _player.mode == PlayMode.repeatAll,
          requireCached: true,
        );
        if (index != null) {
          _playOfflineIndex(index);
        } else {
          _emitToast('当前没有更多已完整缓存的歌曲', error: true);
        }
        return;
      }
      _log.warn(ClientLogCategory.playback, '切到下一首失败: $e');
      _emitToast(_errorMessage(e, '切歌失败'), error: true);
    }
  }

  Future<void> previous() async {
    _resetFailureTracking();
    if (_offlineMode || _player.target == OutputTarget.local) {
      _localPrevious(requireCached: _offlineMode);
      return;
    }
    final api = _api;
    if (api == null) return;
    try {
      _applyPlayerState(await api.prev());
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        _localPrevious(requireCached: true);
        return;
      }
      _log.warn(ClientLogCategory.playback, '切到上一首失败: $e');
      _emitToast(_errorMessage(e, '切歌失败'), error: true);
    }
  }

  void _localPrevious({required bool requireCached}) {
    final current = _player.track;
    if (current != null &&
        _localPosition > 3 &&
        (!requireCached || isTrackCached(current))) {
      _applyLocalPlayingTrack(
        current,
        _player.queue,
        _player.index.clamp(0, max(0, _player.queue.length - 1)),
      );
      return;
    }
    final index = _nextLocalPlayableIndex(
      fromIndex: _player.index,
      direction: -1,
      allowWrap: _player.mode != PlayMode.sequence,
      allowCurrentWhenOnly: false,
      requireCached: requireCached,
    );
    if (index == null) {
      if (current != null && (!requireCached || isTrackCached(current))) {
        _applyLocalPlayingTrack(
          current,
          _player.queue,
          _player.index.clamp(0, max(0, _player.queue.length - 1)),
        );
      } else {
        _emitToast('当前没有可播放的已完整缓存歌曲', error: true);
      }
      return;
    }
    _playOfflineIndex(index, requireCached: requireCached);
  }

  Future<void> stop() async {
    _resetFailureTracking();
    _backgroundPlaybackStopped = true;
    if (_offlineMode || _player.target == OutputTarget.local) {
      _stopLocalOffline();
      return;
    }
    final api = _api;
    if (api == null) return;
    try {
      _applyPlayerState(await api.stop());
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        _stopLocalOffline();
        return;
      }
      _log.warn(ClientLogCategory.playback, '停止播放失败: $e');
      _backgroundPlaybackStopped = false;
      _syncBackgroundPlayback(force: true);
      _emitToast(_errorMessage(e, '停止播放失败'), error: true);
    }
  }

  Future<void> cycleMode() async {
    final nextMode = _player.mode.next;
    if (_offlineMode || _player.target == OutputTarget.local) {
      _applyPlayerState(_player.copyWith(mode: nextMode, updatedAt: _nowIso()));
      return;
    }
    final api = _api;
    if (api == null) return;
    try {
      _applyPlayerState(await api.setMode(nextMode));
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        _applyPlayerState(
          _player.copyWith(mode: nextMode, updatedAt: _nowIso()),
        );
        return;
      }
      _log.warn(ClientLogCategory.playback, '切换播放模式失败: $e');
      _emitToast(_errorMessage(e, '切换播放模式失败'), error: true);
    }
  }

  Future<void> seek(double seconds) async {
    if (_player.track == null) return;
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
    _applyPlayerState(
      _player.copyWith(position: clamped, updatedAt: _nowIso()),
    );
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
      if (_offlineMode || _player.target == OutputTarget.local) {
        _volumeOverride = null;
        _applyPlayerState(
          _player.copyWith(volume: pending, updatedAt: _nowIso()),
        );
        return;
      }
      try {
        final state = await _api?.setVolume(pending);
        if (seq != _volumeSeq || state == null) return;
        _volumeOverride = null;
        _applyPlayerState(state);
      } catch (e) {
        if (seq != _volumeSeq) return;
        _volumeOverride = null;
        if (_isNetworkError(e)) {
          _enterOfflineMode();
          _applyPlayerState(
            _player.copyWith(volume: pending, updatedAt: _nowIso()),
          );
          return;
        }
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
    if (_offlineMode) {
      if (target == OutputTarget.speaker) {
        _emitToast('离线模式下无法控制小爱音箱', error: true);
        return;
      }
      _applyPlayerState(
        _player.copyWith(target: OutputTarget.local, updatedAt: _nowIso()),
      );
      return;
    }
    final api = _api;
    if (api == null) {
      if (target == OutputTarget.local) {
        _enterOfflineMode();
        _applyPlayerState(
          _player.copyWith(target: OutputTarget.local, updatedAt: _nowIso()),
        );
      }
      return;
    }
    try {
      final localTrack = _player.track;
      final handoffToSpeaker =
          target == OutputTarget.speaker &&
          _player.target == OutputTarget.local &&
          localTrack != null;
      var state = handoffToSpeaker
          ? await api.play(
              track: localTrack,
              queue: _player.queue.isEmpty
                  ? <Track>[localTrack]
                  : _player.queue,
              index: _player.index.clamp(
                0,
                (_player.queue.isEmpty ? 1 : _player.queue.length) - 1,
              ),
              target: OutputTarget.speaker,
              deviceDid: did,
            )
          : await api.setTarget(
              target,
              deviceDid: target == OutputTarget.speaker ? did : '',
            );
      if (handoffToSpeaker && !_player.playing) {
        state = await api.pause();
      }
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
      if (_isNetworkError(e) && target == OutputTarget.local) {
        _enterOfflineMode();
        _applyPlayerState(
          _player.copyWith(target: OutputTarget.local, updatedAt: _nowIso()),
        );
        return;
      }
      _log.warn(ClientLogCategory.playback, '切换输出设备失败: $e');
      _emitToast(_errorMessage(e, '切换输出设备失败'), error: true);
    }
  }

  Future<void> removeFromQueue(int index) async {
    _resetFailureTracking();
    if (_offlineMode || _player.target == OutputTarget.local) {
      _removeFromQueueOffline(index);
      return;
    }
    try {
      final state = await _api?.removeFromQueue(index);
      if (state != null) _applyPlayerState(state);
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        _removeFromQueueOffline(index);
        return;
      }
      _log.warn(ClientLogCategory.playback, '移除队列歌曲失败: $e');
      _emitToast(_errorMessage(e, '移除队列歌曲失败'), error: true);
    }
  }

  void _removeFromQueueOffline(int index) {
    final current = _player;
    if (index < 0 || index >= current.queue.length) {
      _applyPlayerState(
        current.copyWith(
          queue: const <Track>[],
          index: 0,
          updatedAt: _nowIso(),
        ),
      );
      return;
    }
    final queue = List<Track>.from(current.queue)..removeAt(index);
    if (queue.isEmpty) {
      _applyPlayerState(
        PlayerState(
          target: OutputTarget.local,
          deviceDid: current.deviceDid,
          playing: false,
          track: null,
          queue: const <Track>[],
          index: 0,
          mode: current.mode,
          volume: displayVolume,
          position: 0,
          duration: 0,
          playToken: current.playToken + 1,
          updatedAt: _nowIso(),
        ),
      );
      return;
    }
    if (index == current.index) {
      final nextIndex = index.clamp(0, queue.length - 1);
      final nextTrack = queue[nextIndex];
      if (nextTrack.id == current.track?.id) {
        _applyPlayerState(
          current.copyWith(
            queue: queue,
            index: nextIndex,
            updatedAt: _nowIso(),
          ),
        );
      } else if (!_offlineMode || isTrackCached(nextTrack)) {
        _applyLocalPlayingTrack(
          nextTrack,
          queue,
          nextIndex,
          playing: current.playing,
        );
      } else {
        _applyPlayerState(
          current.copyWith(
            queue: queue,
            index: nextIndex,
            track: nextTrack,
            playing: false,
            position: 0,
            duration: nextTrack.duration,
            playToken: current.playToken + 1,
            updatedAt: _nowIso(),
          ),
        );
      }
      return;
    }
    _applyPlayerState(
      current.copyWith(
        queue: queue,
        index: index < current.index ? current.index - 1 : current.index,
        updatedAt: _nowIso(),
      ),
    );
  }

  Future<void> clearQueue() async {
    _resetFailureTracking();
    if (_offlineMode || _player.target == OutputTarget.local) {
      _clearQueueOffline();
      return;
    }
    try {
      final state = await _api?.clearQueue();
      if (state != null) _applyPlayerState(state);
    } catch (e) {
      if (_isNetworkError(e)) {
        _enterOfflineMode();
        _clearQueueOffline();
        return;
      }
      _log.warn(ClientLogCategory.playback, '清空队列失败: $e');
      _emitToast(_errorMessage(e, '清空队列失败'), error: true);
    }
  }

  void _clearQueueOffline() {
    final current = _player;
    _applyPlayerState(
      PlayerState(
        target: OutputTarget.local,
        deviceDid: current.deviceDid,
        playing: false,
        track: null,
        queue: const <Track>[],
        index: 0,
        mode: current.mode,
        volume: displayVolume,
        position: 0,
        duration: 0,
        playToken: current.playToken + 1,
        updatedAt: _nowIso(),
      ),
    );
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
      _log.warn(ClientLogCategory.background, '未开启通知权限，通知栏和锁屏播放控制可能无法显示');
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
    final meta = _metaCache;
    if ((cache == null && meta == null) || _cacheClearing) return;
    _cacheClearing = true;
    _cacheStatsNotifyTimer?.cancel();
    _cacheStatsNotifyTimer = null;
    notifyListeners();
    _log.info(
      ClientLogCategory.cache,
      '用户清理本机缓存',
      fields: <String, Object?>{
        'entries': cache?.count ?? 0,
        'covers': meta?.coverCount ?? 0,
        'lyrics': meta?.lyricCount ?? 0,
        'playlists': meta?.playlistCount ?? 0,
      },
    );
    try {
      await cache?.clear();
      await meta?.clearAll();
      _loadedFromCache = false;
      _emitToast('本机缓存已清理');
    } catch (e, stackTrace) {
      _log.error(
        ClientLogCategory.cache,
        '清理本机缓存失败: $e',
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

  Future<void> setHue(AppHueId id) async {
    if (_hueId == id) return;
    _hueId = id;
    _log.info(
      ClientLogCategory.ui,
      '切换界面色调',
      fields: <String, Object?>{'hue': id.storageValue},
    );
    notifyListeners();
    await _prefs?.setString(_kHue, id.storageValue);
  }

  Future<void> setWeatherBackgroundEnabled(bool enabled) async {
    if (_weatherBackgroundEnabled == enabled) return;
    _weatherBackgroundEnabled = enabled;
    _log.info(
      ClientLogCategory.ui,
      '切换天气动画背景',
      fields: <String, Object?>{'enabled': enabled},
    );
    notifyListeners();
    await _prefs?.setBool(_kWeatherBackground, enabled);
    if (enabled) {
      unawaited(refreshWeather(force: true));
      if (_autoLoadWeather) {
        _weatherRefreshTimer ??= Timer.periodic(const Duration(minutes: 30), (
          _,
        ) {
          if (!_disposed && _weatherBackgroundEnabled) {
            unawaited(refreshWeather(force: true));
          }
        });
      }
    }
  }

  Future<void> refreshWeather({bool force = false}) async {
    if (_weatherLoading) return;
    _weatherLoading = true;
    try {
      final state = await _weatherService.load(prefs: _prefs, force: force);
      if (!_disposed && state != null) {
        _weather = state;
        notifyListeners();
      }
    } finally {
      _weatherLoading = false;
    }
  }

  Future<void> setCacheLimit(int bytes) async {
    final normalized = normalizeCacheLimitBytes(bytes);
    _cacheLimitBytes = normalized;
    _log.info(
      ClientLogCategory.cache,
      '修改缓存空间上限',
      fields: <String, Object?>{
        'limit_bytes': normalized,
        'unlimited': normalized < 0,
      },
    );
    await _prefs?.setInt(_kCacheLimit, normalized);
    await _cache?.setMaxBytes(normalized);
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

  Future<void>? _exitCleanup;

  Future<void> prepareForExit() => _exitCleanup ??= _prepareForExit();

  Future<void> _prepareForExit() async {
    if (_disposed) return;
    _log.info(ClientLogCategory.lifecycle, '应用准备退出');
    _backgroundPlayback.setActionHandler(null);
    _cancelEvents();
    _invalidatePreparation();
    _progressTicker?.cancel();
    _progressTicker = null;
    _libraryReloadTimer?.cancel();
    _volumeDebounce?.cancel();
    _weatherRefreshTimer?.cancel();
    _weatherRefreshTimer = null;
    _cacheStatsNotifyTimer?.cancel();
    _cacheStatsNotifyTimer = null;
    final engine = _engine;
    _engine = null;
    if (engine is SoLoudAudioEngine) {
      engine.shutdownForExitSync();
    }
    await Future.wait<void>([
      _backgroundPlayback.stop(),
      ?_enginePositionSub?.cancel(),
      ?_engineDurationSub?.cancel(),
      ?_engineCompleteSub?.cancel(),
      ?_engineSpectrumSub?.cancel(),
      if (engine != null && engine is! SoLoudAudioEngine) engine.dispose(),
      ?_cache?.close(),
      ?_metaCache?.flush(),
      ?_localCore?.stop(),
    ]);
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
    _progressTicker = null;
    _libraryReloadTimer?.cancel();
    _volumeDebounce?.cancel();
    _weatherRefreshTimer?.cancel();
    _weatherRefreshTimer = null;
    _cacheStatsNotifyTimer?.cancel();
    _cacheStatsNotifyTimer = null;
    _eventsSub?.cancel();
    _enginePositionSub?.cancel();
    _engineDurationSub?.cancel();
    _engineCompleteSub?.cancel();
    _engineSpectrumSub?.cancel();
    _api?.close();
    unawaited(_localCore?.stop());
    unawaited(_cache?.close());
    _cacheClient?.close();
    unawaited(_metaCache?.flush());
    unawaited(_engine?.dispose());
    progressNotifier.dispose();
    spectrumNotifier.dispose();
    unawaited(_toastController.close());
    super.dispose();
  }
}
