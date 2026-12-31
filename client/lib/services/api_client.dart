import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import '../models/admin_models.dart';
import 'client_log.dart';

part 'api_admin.dart';

typedef UnauthorizedHandler = void Function();
typedef SessionChangedHandler = void Function(String cookie, String csrf);

/// HTTP boundary for the MiniHomeMusic server.
///
/// The Go backend authenticates with an HttpOnly `mhm_session` cookie and a
/// matching `X-CSRF-Token` header. Native HTTP does not have a cookie jar, so
/// this client stores both values and attaches them to API, SSE and media
/// requests explicitly.
class ApiClient {
  ApiClient({
    required String baseUrl,
    http.Client? client,
    http.Client Function()? sseClientFactory,
    ClientLogService? logger,
    this.onUnauthorized,
    this.onSessionChanged,
  }) : _client = client ?? http.Client(),
       _sseClientFactory = sseClientFactory ?? http.Client.new,
       logger = logger ?? ClientLogService.instance,
       baseUrl = normalizeBaseUrl(baseUrl);

  String baseUrl;
  final http.Client _client;
  final http.Client Function() _sseClientFactory;
  final ClientLogService logger;
  http.Client? _activeSseClient;

  UnauthorizedHandler? onUnauthorized;
  SessionChangedHandler? onSessionChanged;

  String _cookie = '';
  String _csrf = '';

  String get cookie => _cookie;
  String get csrfToken => _csrf;

  static const _connectErrorMessage = '无法连接 MiniHomeMusic 服务，请确认程序仍在运行或检查服务器地址';

  static String normalizeBaseUrl(String input) {
    var value = input.trim();
    if (value.isEmpty) {
      throw const FormatException('请输入 MiniHomeMusic 服务器地址');
    }
    if (!value.contains('://')) {
      value = 'http://$value';
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException('服务器地址需以 http:// 或 https:// 开头');
    }
    if (uri.host.isEmpty) {
      throw const FormatException('服务器地址缺少主机名或 IP');
    }
    if (uri.hasQuery || uri.hasFragment) {
      throw const FormatException('服务器地址不要包含查询参数或 # 片段');
    }
    var path = uri.path;
    while (path.endsWith('/') && path.length > 1) {
      path = path.substring(0, path.length - 1);
    }
    if (path == '/') path = '';
    return uri.replace(path: path).toString();
  }

  Uri resolveUri(String path, [Map<String, String?>? query]) {
    final base = Uri.parse(baseUrl);
    final target = Uri.parse(path.startsWith('/') ? path : '/$path');
    var combinedPath = '${base.path}${target.path}';
    if (combinedPath.isEmpty) combinedPath = '/';
    combinedPath = combinedPath.replaceAll(RegExp(r'/+'), '/');
    final params = <String, String>{
      ...base.queryParameters,
      ...target.queryParameters,
    };
    if (query != null) {
      query.forEach((key, value) {
        if (value != null && value.isNotEmpty) params[key] = value;
      });
    }
    return base.replace(
      path: combinedPath,
      queryParameters: params.isEmpty ? null : params,
    );
  }

  Uri? absoluteUri(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final text = raw.trim();
    if (text.startsWith('http://') || text.startsWith('https://')) {
      return Uri.tryParse(text);
    }
    if (text.startsWith('/')) return resolveUri(text);
    return null;
  }

  Map<String, String> get authHeaders {
    if (_cookie.isEmpty) return const <String, String>{};
    return <String, String>{'Cookie': 'mhm_session=$_cookie'};
  }

  void setSession({required String cookie, String csrf = ''}) {
    final changed = _cookie != cookie || _csrf != csrf;
    _cookie = cookie;
    _csrf = csrf;
    if (changed) _emitSession();
  }

  void setBaseUrl(String value) {
    baseUrl = normalizeBaseUrl(value);
    _cookie = '';
    _csrf = '';
    _emitSession();
  }

  void clearSession() {
    if (_cookie.isEmpty && _csrf.isEmpty) return;
    _cookie = '';
    _csrf = '';
    _emitSession();
  }

  void _emitSession() {
    onSessionChanged?.call(_cookie, _csrf);
  }

  void _captureResponse(http.Response response) {
    final setCookie = response.headers['set-cookie'] ?? '';
    if (setCookie.isNotEmpty) {
      final match = RegExp(r'mhm_session=([^;,\s]*)').firstMatch(setCookie);
      if (match != null) {
        final value = match.group(1) ?? '';
        final changed = _cookie != value;
        _cookie = value;
        if (changed) _emitSession();
      }
    }
    final contentType = response.headers['content-type'] ?? '';
    if (contentType.contains('json')) {
      try {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map && decoded.containsKey('csrf_token')) {
          final token = asString(decoded['csrf_token']);
          if (token != _csrf) {
            _csrf = token;
            _emitSession();
          }
        }
      } catch (_) {
        // Ignore malformed JSON; the request path will report the real error.
      }
    }
  }

  Future<http.Response> _sendRaw(
    http.BaseRequest request, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    http.Response response;
    try {
      final streamed = await _client.send(request).timeout(timeout);
      response = await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      throw ApiError('请求超时，请检查网络或服务器地址', 0);
    } on SocketException {
      throw ApiError(_connectErrorMessage, 0);
    } on HandshakeException {
      throw ApiError('TLS 连接失败，请检查 HTTPS 证书或服务器地址', 0);
    } on http.ClientException {
      throw ApiError(_connectErrorMessage, 0);
    }
    _captureResponse(response);
    return response;
  }

  dynamic _decodeResponse(http.Response response, String path) {
    dynamic data;
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (text.isNotEmpty) {
      try {
        data = jsonDecode(text);
      } catch (_) {
        data = text;
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data;
    }

    var message = '请求失败 (${response.statusCode})';
    String? code;
    if (data is Map && data['error'] != null) {
      final rawMessage = data['error'].toString().trim();
      if (rawMessage.isNotEmpty) message = rawMessage;
      if (data['code'] != null) code = data['code'].toString();
    } else if (data is String && data.trim().isNotEmpty) {
      final trimmed = data.trim();
      message = trimmed.substring(
        0,
        trimmed.length > 240 ? 240 : trimmed.length,
      );
    }
    Duration? retryAfter;
    final retryHeader = response.headers['retry-after'];
    if (retryHeader != null) {
      final seconds = int.tryParse(retryHeader.trim());
      if (seconds != null && seconds > 0) {
        retryAfter = Duration(seconds: seconds);
      }
    }

    final error = ApiError(
      message,
      response.statusCode,
      code: code,
      retryAfter: retryAfter,
    );
    if (response.statusCode == 401 && !path.startsWith('/api/auth/')) {
      clearSession();
      onUnauthorized?.call();
    }
    throw error;
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, String?>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final request = http.Request(method, resolveUri(path, query));
    request.headers['Accept'] = 'application/json';
    if (_cookie.isNotEmpty) {
      request.headers['Cookie'] = 'mhm_session=$_cookie';
    }
    final upper = method.toUpperCase();
    if (upper != 'GET' &&
        upper != 'HEAD' &&
        upper != 'OPTIONS' &&
        _csrf.isNotEmpty) {
      request.headers['X-CSRF-Token'] = _csrf;
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _sendRaw(request, timeout: timeout);
      final data = _decodeResponse(response, path);
      logger.debug(
        ClientLogCategory.network,
        '$method $path → ${response.statusCode} '
        '(${stopwatch.elapsedMilliseconds} ms)',
        fields: <String, Object?>{
          'method': method,
          'path': path,
          'status': response.statusCode,
          'duration_ms': stopwatch.elapsedMilliseconds,
        },
      );
      return data;
    } on ApiError catch (error) {
      final status = error.status;
      final detail =
          '$method $path 失败'
          '${status > 0 ? '（HTTP $status）' : ''}: ${error.message}'
          ' (${stopwatch.elapsedMilliseconds} ms)';
      final fields = <String, Object?>{
        'method': method,
        'path': path,
        'status': status,
        if (error.code != null && error.code!.isNotEmpty) 'code': error.code,
        'duration_ms': stopwatch.elapsedMilliseconds,
      };
      if (status == 401) {
        logger.warn(ClientLogCategory.auth, detail, fields: fields);
      } else if (status == 0 || status >= 500) {
        logger.error(ClientLogCategory.network, detail, fields: fields);
      } else {
        logger.warn(ClientLogCategory.network, detail, fields: fields);
      }
      rethrow;
    } catch (error, stackTrace) {
      logger.error(
        ClientLogCategory.network,
        '$method $path 请求异常: $error',
        fields: <String, Object?>{
          'method': method,
          'path': path,
          'duration_ms': stopwatch.elapsedMilliseconds,
          'stack': stackTrace.toString(),
        },
      );
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _requestMap(
    String method,
    String path, {
    Map<String, String?>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final data = await _request(
      method,
      path,
      query: query,
      body: body,
      timeout: timeout,
    );
    return data is Map ? asJsonMap(data) : <String, dynamic>{};
  }

  Future<String> _requestText(
    String path, {
    Map<String, String?>? query,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final request = http.Request('GET', resolveUri(path, query));
    request.headers['Accept'] = 'text/plain, text/csv, application/json, */*';
    if (_cookie.isNotEmpty) {
      request.headers['Cookie'] = 'mhm_session=$_cookie';
    }
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _sendRaw(request, timeout: timeout);
      final data = _decodeResponse(response, path);
      logger.debug(
        ClientLogCategory.network,
        'GET $path → ${response.statusCode} '
        '(${stopwatch.elapsedMilliseconds} ms)',
        fields: <String, Object?>{
          'method': 'GET',
          'path': path,
          'status': response.statusCode,
          'duration_ms': stopwatch.elapsedMilliseconds,
        },
      );
      return data is String ? data : (data == null ? '' : jsonEncode(data));
    } on ApiError catch (error) {
      logger.warn(
        ClientLogCategory.network,
        'GET $path 失败'
        '${error.status > 0 ? '（HTTP ${error.status}）' : ''}: ${error.message}',
        fields: <String, Object?>{
          'method': 'GET',
          'path': path,
          'status': error.status,
          'duration_ms': stopwatch.elapsedMilliseconds,
        },
      );
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _requestMultipart(
    String path, {
    required String fileField,
    required String filename,
    required List<int> bytes,
    Map<String, String> fields = const <String, String>{},
    Duration timeout = const Duration(minutes: 5),
  }) async {
    final request = http.MultipartRequest('POST', resolveUri(path));
    request.headers['Accept'] = 'application/json';
    if (_cookie.isNotEmpty) {
      request.headers['Cookie'] = 'mhm_session=$_cookie';
    }
    if (_csrf.isNotEmpty) {
      request.headers['X-CSRF-Token'] = _csrf;
    }
    request.fields.addAll(fields);
    request.files.add(
      http.MultipartFile.fromBytes(fileField, bytes, filename: filename),
    );
    logger.info(
      ClientLogCategory.network,
      '上传文件 $filename → $path',
      fields: <String, Object?>{'path': path, 'bytes': bytes.length},
    );
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _sendRaw(request, timeout: timeout);
      final data = _decodeResponse(response, path);
      logger.debug(
        ClientLogCategory.network,
        'POST $path → ${response.statusCode} '
        '(${stopwatch.elapsedMilliseconds} ms)',
        fields: <String, Object?>{
          'method': 'POST',
          'path': path,
          'status': response.statusCode,
          'duration_ms': stopwatch.elapsedMilliseconds,
          'bytes': bytes.length,
        },
      );
      return data is Map ? asJsonMap(data) : <String, dynamic>{};
    } on ApiError catch (error) {
      logger.error(
        ClientLogCategory.network,
        '上传文件 $filename 到 $path 失败'
        '${error.status > 0 ? '（HTTP ${error.status}）' : ''}: ${error.message}',
        fields: <String, Object?>{
          'path': path,
          'status': error.status,
          'bytes': bytes.length,
          'duration_ms': stopwatch.elapsedMilliseconds,
        },
      );
      rethrow;
    }
  }

  Future<Map<String, dynamic>> health() {
    return _requestMap(
      'GET',
      '/api/health',
      timeout: const Duration(seconds: 6),
    );
  }

  Future<AuthStatus> authStatus() async {
    final json = await _requestMap('GET', '/api/auth/status');
    return AuthStatus.fromJson(json);
  }

  Future<AuthStatus> setup(String username, String password) async {
    final json = await _requestMap(
      'POST',
      '/api/auth/setup',
      body: {'username': username, 'password': password},
    );
    return AuthStatus.fromJson(json);
  }

  Future<AuthStatus> login(String username, String password) async {
    final json = await _requestMap(
      'POST',
      '/api/auth/login',
      body: {'username': username, 'password': password},
    );
    return AuthStatus.fromJson(json);
  }

  Future<void> logout() async {
    try {
      await _request('POST', '/api/auth/logout');
    } finally {
      clearSession();
    }
  }

  Future<Bootstrap> bootstrap() async {
    final json = await _requestMap('GET', '/api/bootstrap');
    return Bootstrap.fromJson(json);
  }

  Future<TracksResponse> libraryTracks(
    String playlistId, {
    String query = '',
  }) async {
    final json = await _requestMap(
      'GET',
      '/api/library/tracks',
      query: {'id': playlistId, if (query.trim().isNotEmpty) 'q': query.trim()},
    );
    return TracksResponse.fromJson(json);
  }

  Future<List<Track>> favorites() async {
    final json = await _requestMap('GET', '/api/favorites');
    return asJsonList(
      json['favorites'],
    ).map((item) => Track.fromJson(asJsonMap(item))).toList(growable: false);
  }

  Future<List<Track>> toggleFavorite(Track track, bool favorite) async {
    final json = await _requestMap(
      'POST',
      '/api/favorites',
      body: {'track': track.toJson(), 'favorite': favorite},
    );
    return asJsonList(
      json['favorites'],
    ).map((item) => Track.fromJson(asJsonMap(item))).toList(growable: false);
  }

  Future<void> refreshLibrary() async {
    await _request('POST', '/api/library/refresh');
  }

  Future<List<Playlist>> libraryPlaylists() async {
    final json = await _requestMap('GET', '/api/library/playlists');
    return asJsonList(
      json['playlists'],
    ).map((item) => Playlist.fromJson(asJsonMap(item))).toList(growable: false);
  }

  Future<List<LocalFolderInfo>> libraryFolders() async {
    final json = await _requestMap('GET', '/api/library/folders');
    return asJsonList(json['folders'])
        .map((item) => LocalFolderInfo.fromJson(asJsonMap(item)))
        .toList(growable: false);
  }

  Future<({Playlist playlist, List<Playlist> playlists})> createFolderPlaylist(
    String name,
  ) async {
    final json = await _requestMap(
      'POST',
      '/api/library/folders',
      body: {'name': name},
    );
    return (
      playlist: Playlist.fromJson(asJsonMap(json['playlist'])),
      playlists: _parsePlaylistList(json['playlists']),
    );
  }

  Future<
    ({
      Playlist playlist,
      List<Playlist> playlists,
      List<LocalFolderInfo> folders,
    })
  >
  renameFolderPlaylist(String id, String name) async {
    final json = await _requestMap(
      'POST',
      '/api/library/folders/rename',
      body: {'id': id, 'name': name},
    );
    return (
      playlist: Playlist.fromJson(asJsonMap(json['playlist'])),
      playlists: _parsePlaylistList(json['playlists']),
      folders: asJsonList(json['folders'])
          .map((item) => LocalFolderInfo.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }

  Future<List<Playlist>> deleteFolderPlaylist(String id) async {
    final json = await _requestMap(
      'POST',
      '/api/library/folders/delete',
      body: {'id': id},
    );
    return _parsePlaylistList(json['playlists']);
  }

  Future<({Track track, List<Playlist> playlists})> _transferLibraryTrack(
    String path,
    String id,
    String targetPlaylistId,
  ) async {
    final json = await _requestMap(
      'POST',
      path,
      body: {'id': id, 'target_playlist_id': targetPlaylistId},
    );
    return (
      track: Track.fromJson(asJsonMap(json['track'])),
      playlists: _parsePlaylistList(json['playlists']),
    );
  }

  Future<({Track track, List<Playlist> playlists})> moveLibraryTrack(
    String id,
    String targetPlaylistId,
  ) {
    return _transferLibraryTrack(
      '/api/library/tracks/move',
      id,
      targetPlaylistId,
    );
  }

  Future<({Track track, List<Playlist> playlists})> copyLibraryTrack(
    String id,
    String targetPlaylistId,
  ) {
    return _transferLibraryTrack(
      '/api/library/tracks/copy',
      id,
      targetPlaylistId,
    );
  }

  Future<({Track track, List<Playlist> playlists})> uploadLibraryTrack({
    required String filename,
    required List<int> bytes,
    required String targetPlaylistId,
  }) async {
    final json = await _requestMultipart(
      '/api/library/tracks/upload',
      fileField: 'file',
      filename: filename,
      bytes: bytes,
      fields: <String, String>{'target_playlist_id': targetPlaylistId},
      timeout: const Duration(minutes: 30),
    );
    return (
      track: Track.fromJson(asJsonMap(json['track'])),
      playlists: _parsePlaylistList(json['playlists']),
    );
  }

  Future<List<Playlist>> deleteLibraryTrack(String id) async {
    final json = await _requestMap(
      'POST',
      '/api/library/tracks/delete',
      body: {'id': id},
    );
    return _parsePlaylistList(json['playlists']);
  }

  Future<SmartRecommendResult> refreshSmartRecommendations({
    String? themeId,
  }) async {
    final json = await _requestMap(
      'POST',
      '/api/recommend/refresh',
      body: <String, dynamic>{
        if (themeId != null && themeId.trim().isNotEmpty)
          'theme_id': themeId.trim(),
      },
      timeout: const Duration(minutes: 10),
    );
    return SmartRecommendResult.fromJson(json);
  }

  Future<AITestResponse> testAI({
    required String aiApiUrl,
    required String aiApiKey,
    required String aiModel,
  }) async {
    final json = await _requestMap(
      'POST',
      '/api/ai/test',
      body: <String, dynamic>{
        'ai_api_url': aiApiUrl.trim(),
        'ai_api_key': aiApiKey.trim(),
        'ai_model': aiModel.trim(),
      },
      timeout: const Duration(seconds: 40),
    );
    return AITestResponse.fromJson(json);
  }

  List<Playlist> _parsePlaylistList(dynamic raw) {
    return asJsonList(
      raw,
    ).map((item) => Playlist.fromJson(asJsonMap(item))).toList(growable: false);
  }

  Future<SearchResponse> searchOnline(
    String query, {
    String source = 'all',
    int limit = 24,
    int page = 1,
  }) async {
    final json = await _requestMap(
      'GET',
      '/api/search',
      query: {
        'q': query.trim(),
        'limit': '$limit',
        'page': '$page',
        'source': source,
      },
      timeout: const Duration(seconds: 45),
    );
    return SearchResponse.fromJson(json);
  }

  Future<String> libraryLyrics(String trackId) async {
    final json = await _requestMap(
      'GET',
      '/api/library/lyrics',
      query: {'id': trackId},
    );
    return asString(json['lyrics']);
  }

  Future<AutoMetadataResult> autoDownloadLibraryMetadata(String trackId) async {
    final json = await _requestMap(
      'POST',
      '/api/library/tracks/auto-metadata',
      body: <String, dynamic>{'track_id': trackId},
      timeout: const Duration(seconds: 45),
    );
    return AutoMetadataResult.fromJson(json);
  }

  Future<String> updateLibraryCover(String trackId, String url) async {
    final json = await _requestMap(
      'POST',
      '/api/library/cover',
      body: <String, dynamic>{'track_id': trackId, 'url': url},
      timeout: const Duration(seconds: 60),
    );
    return asString(json['cover']);
  }

  Future<String> downloadLibraryLyrics(
    String trackId, {
    required String remoteId,
    String source = 'netease',
  }) async {
    final json = await _requestMap(
      'POST',
      '/api/library/lyrics',
      body: <String, dynamic>{
        'track_id': trackId,
        'remote_id': remoteId,
        'source': source,
      },
      timeout: const Duration(seconds: 60),
    );
    return asString(json['lyrics']);
  }

  Future<String> previewLibraryLyrics({
    required String remoteId,
    String source = 'netease',
  }) async {
    final json = await _requestMap(
      'POST',
      '/api/library/lyrics/preview',
      body: <String, dynamic>{
        'remote_id': remoteId,
        'source': source,
      },
      timeout: const Duration(seconds: 60),
    );
    return asString(json['lyrics']);
  }

  Future<List<PluginInfo>> listPlugins() async {
    final json = await _requestMap('GET', '/api/plugins');
    return asJsonList(json['plugins'])
        .map((item) => PluginInfo.fromJson(asJsonMap(item)))
        .toList(growable: false);
  }

  Future<DevicesPayload> refreshDevices() async {
    final json = await _requestMap('POST', '/api/devices/refresh');
    return DevicesPayload.fromJson(json);
  }

  Future<DownloadDirsResponse> downloadDirs() async {
    final json = await _requestMap('GET', '/api/download/dirs');
    return DownloadDirsResponse.fromJson(json);
  }

  Future<DownloadResponse> downloadTrack(Track track, String dir) async {
    final json = await _requestMap(
      'POST',
      '/api/download',
      body: {'track': track.toJson(), 'dir': dir},
      timeout: const Duration(minutes: 5),
    );
    return DownloadResponse.fromJson(json);
  }

  Future<PlayerState> play({
    Track? track,
    List<Track>? queue,
    int? index,
    OutputTarget? target,
    String? deviceDid,
  }) async {
    final body = <String, dynamic>{};
    if (track != null) body['track'] = track.toJson();
    if (queue != null) {
      body['queue'] = queue.map((item) => item.toJson()).toList();
    }
    if (index != null) body['index'] = index;
    if (target != null) body['target'] = target.wireName;
    if (deviceDid != null && deviceDid.isNotEmpty) {
      body['device_did'] = deviceDid;
    }
    final json = await _requestMap(
      'POST',
      '/api/player/play',
      query: _compactPlayerQuery,
      body: body,
      timeout: const Duration(seconds: 60),
    );
    return PlayerState.fromJson(json);
  }

  /// Control responses omit the queue: the queue can hold thousands of tracks
  /// and re-sending it on every control command made actions take seconds on
  /// slow links. Clients keep their existing queue for compact responses.
  static const Map<String, String> _compactPlayerQuery = <String, String>{
    'omit_queue': '1',
  };

  Future<PlayerState> pause() async => PlayerState.fromJson(
    await _requestMap(
      'POST',
      '/api/player/pause',
      query: _compactPlayerQuery,
    ),
  );

  Future<PlayerState> resume() async => PlayerState.fromJson(
    await _requestMap(
      'POST',
      '/api/player/resume',
      query: _compactPlayerQuery,
    ),
  );

  Future<PlayerState> stop() async => PlayerState.fromJson(
    await _requestMap(
      'POST',
      '/api/player/stop',
      query: _compactPlayerQuery,
    ),
  );

  Future<PlayerState> next({bool auto = false}) async => PlayerState.fromJson(
    await _requestMap(
      'POST',
      '/api/player/next',
      query: _compactPlayerQuery,
      body: {'auto': auto},
    ),
  );

  Future<PlayerState> prev() async => PlayerState.fromJson(
    await _requestMap(
      'POST',
      '/api/player/prev',
      query: _compactPlayerQuery,
    ),
  );

  Future<PlayerState> setMode(PlayMode mode) async => PlayerState.fromJson(
    await _requestMap(
      'POST',
      '/api/player/mode',
      query: _compactPlayerQuery,
      body: {'mode': mode.wireName},
    ),
  );

  Future<PlayerState> setVolume(int volume) async => PlayerState.fromJson(
    await _requestMap(
      'POST',
      '/api/player/volume',
      query: _compactPlayerQuery,
      body: {'volume': volume.clamp(0, 100)},
    ),
  );

  Future<PlayerState> setTarget(
    OutputTarget target, {
    String deviceDid = '',
  }) async {
    return PlayerState.fromJson(
      await _requestMap(
        'POST',
        '/api/player/target',
        query: _compactPlayerQuery,
        body: {
          'target': target.wireName,
          if (deviceDid.isNotEmpty) 'device_did': deviceDid,
        },
      ),
    );
  }

  Future<PlayerState> seek(double position) async => PlayerState.fromJson(
    await _requestMap(
      'POST',
      '/api/player/seek',
      query: _compactPlayerQuery,
      body: {'position': position},
    ),
  );

  Future<void> syncPosition(double position) async {
    await _request('POST', '/api/player/sync', body: {'position': position});
  }

  Future<PlayerState> removeFromQueue(int index) async => PlayerState.fromJson(
    await _requestMap(
      'POST',
      '/api/player/queue/remove',
      body: {'index': index},
    ),
  );

  Future<PlayerState> clearQueue() async => PlayerState.fromJson(
    await _requestMap('POST', '/api/player/queue/clear'),
  );

  /// Opens the server-sent event stream. The returned stream yields parsed
  /// events and completes when the server closes the connection.
  Stream<SseEvent> connectEvents() async* {
    final sseClient = _sseClientFactory();
    _activeSseClient = sseClient;
    try {
      final request = http.Request('GET', resolveUri('/api/events', {'compact': '1'}));
      request.headers['Accept'] = 'text/event-stream';
      request.headers['Cache-Control'] = 'no-cache';
      if (_cookie.isNotEmpty) {
        request.headers['Cookie'] = 'mhm_session=$_cookie';
      }

      http.StreamedResponse response;
      try {
        response = await sseClient
            .send(request)
            .timeout(const Duration(seconds: 20));
      } on TimeoutException {
        throw ApiError(_connectErrorMessage, 0);
      } on SocketException {
        throw ApiError(_connectErrorMessage, 0);
      } on http.ClientException {
        throw ApiError(_connectErrorMessage, 0);
      }

      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString();
        var message = '实时连接失败 (${response.statusCode})';
        String? code;
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map) {
            if (decoded['error'] != null) message = decoded['error'].toString();
            if (decoded['code'] != null) code = decoded['code'].toString();
          }
        } catch (_) {
          if (body.trim().isNotEmpty) message = body.trim();
        }
        if (response.statusCode == 401) {
          clearSession();
          onUnauthorized?.call();
        }
        throw ApiError(message, response.statusCode, code: code);
      }

      String? eventName;
      final data = StringBuffer();
      await for (final line
          in response.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (line.isEmpty) {
          if (data.isNotEmpty) {
            yield SseEvent(eventName ?? 'message', data.toString());
            eventName = null;
            data.clear();
          }
          continue;
        }
        if (line.startsWith(':')) continue;
        if (line.startsWith('event:')) {
          eventName = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          final value = line.substring(5);
          if (data.isNotEmpty) data.write('\n');
          data.write(value.startsWith(' ') ? value.substring(1) : value);
        }
      }
      if (data.isNotEmpty) {
        yield SseEvent(eventName ?? 'message', data.toString());
      }
    } finally {
      if (identical(_activeSseClient, sseClient)) {
        _activeSseClient = null;
      }
      sseClient.close();
    }
  }

  void closeEvents() {
    _activeSseClient?.close();
    _activeSseClient = null;
  }

  void close() {
    closeEvents();
    _client.close();
  }
}
