part of 'fakes.dart';

http.Response _textResp(
  String text, {
  String contentType = 'text/plain; charset=utf-8',
  int status = 200,
}) {
  return http.Response(
    text,
    status,
    headers: <String, String>{'content-type': contentType},
  );
}

String _multipartFilename(String body) {
  final match = RegExp(r'filename="([^"]+)"').firstMatch(body);
  return match?.group(1) ?? 'upload.bin';
}

Map<String, String> _multipartFields(String body) {
  final fields = <String, String>{};
  final pattern = RegExp(r'name="([^"]+)"\r\n\r\n([^\r\n]*)');
  for (final match in pattern.allMatches(body)) {
    final name = match.group(1) ?? '';
    if (name.isEmpty || name == 'file') continue;
    fields[name] = match.group(2) ?? '';
  }
  return fields;
}

List<AuditLogEntry> _filterFakeAudit(
  List<AuditLogEntry> source,
  Map<String, String> query, {
  String archiveId = '',
}) {
  Iterable<AuditLogEntry> list = source;
  if (archiveId.isNotEmpty) {
    list = list.where((entry) => entry.archiveId == archiveId);
  }
  final type = query['type'] ?? '';
  if (type.isNotEmpty && type != 'all') {
    list = list.where((entry) => entry.type == type);
  }
  final status = query['status'] ?? '';
  if (status.isNotEmpty && status != 'all') {
    list = list.where((entry) => entry.status == status);
  }
  final from = query['from'] ?? '';
  if (from.isNotEmpty) {
    final fromDate = DateTime.tryParse(from);
    if (fromDate != null) {
      list = list.where((entry) {
        final time = DateTime.tryParse(entry.time);
        return time == null || !time.isBefore(fromDate);
      });
    }
  }
  final to = query['to'] ?? '';
  if (to.isNotEmpty) {
    final toDate = DateTime.tryParse(to);
    if (toDate != null) {
      list = list.where((entry) {
        final time = DateTime.tryParse(entry.time);
        return time == null ||
            !time.isAfter(toDate.add(const Duration(days: 1)));
      });
    }
  }
  final keyword = (query['q'] ?? '').trim().toLowerCase();
  if (keyword.isNotEmpty) {
    list = list.where((entry) {
      final haystack = <String>[
        entry.message,
        entry.action,
        entry.type,
        entry.status,
        entry.actor,
        entry.ip,
        entry.meta == null ? '' : jsonEncode(entry.meta),
      ].join('\n').toLowerCase();
      return haystack.contains(keyword);
    });
  }
  return list.toList(growable: false);
}

http.Response _auditPage(
  FakeServer s,
  List<AuditLogEntry> filtered,
  Map<String, String> query,
) {
  final limit = int.tryParse(query['limit'] ?? '') ?? 50;
  final offset = int.tryParse(query['offset'] ?? '') ?? 0;
  final safeOffset = offset < 0 ? 0 : offset;
  final safeLimit = limit <= 0 ? 50 : limit;
  final end = safeOffset + safeLimit > filtered.length
      ? filtered.length
      : safeOffset + safeLimit;
  final slice = safeOffset >= filtered.length
      ? const <AuditLogEntry>[]
      : filtered.sublist(safeOffset, end);
  return s._json(<String, dynamic>{
    'entries': slice.map(s.auditEntryJson).toList(growable: false),
    'total': filtered.length,
    'limit': safeLimit,
    'offset': safeOffset,
  });
}

Future<http.Response?> handleFakeAdmin(
  FakeServer s,
  http.Request request,
  String bodyText,
) async {
  final path = request.url.path;
  final method = request.method;
  final query = request.url.queryParameters;

  Map<String, dynamic> body() {
    if (bodyText.trim().isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(bodyText);
      return decoded is Map ? asJsonMap(decoded) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  // ---- Settings / onboarding ----------------------------------------------
  if (path == '/api/settings' && method == 'GET') {
    return s._json(s.settingsEnvelopeJson());
  }
  if (path == '/api/settings' && method == 'PUT') {
    s.settingsPutCalls += 1;
    if (s.settingsFail) {
      return s._json(<String, dynamic>{
        'error': s.settingsError ?? '保存设置失败',
      }, status: 500);
    }
    final data = body();
    var next = s.settings;
    if (data.containsKey('account')) {
      next = next.copyWith(account: asString(data['account']));
    }
    if (data.containsKey('hostname')) {
      next = next.copyWith(hostname: asString(data['hostname']));
    }
    if (data.containsKey('device_did')) {
      next = next.copyWith(deviceDid: asString(data['device_did']));
    }
    if (data.containsKey('plugin_list_url')) {
      next = next.copyWith(pluginListUrl: asString(data['plugin_list_url']));
    }
    if (data.containsKey('upgrade_url')) {
      next = next.copyWith(upgradeUrl: asString(data['upgrade_url']));
    }
    if (data.containsKey('voice_enabled')) {
      next = next.copyWith(voiceEnabled: asBool(data['voice_enabled']));
    }
    if (data.containsKey('voice_plugin_auto_upgrade')) {
      next = next.copyWith(
        voicePluginAutoUpgrade: asBool(data['voice_plugin_auto_upgrade']),
      );
    }
    if (data.containsKey('log_archive_enabled')) {
      next = next.copyWith(
        logArchiveEnabled: asBool(data['log_archive_enabled']),
      );
    }
    if (data.containsKey('log_archive_interval_days')) {
      next = next.copyWith(
        logArchiveIntervalDays: asInt(data['log_archive_interval_days'], 7),
      );
    }
    if (data.containsKey('music_path')) {
      next = next.copyWith(musicPath: asString(data['music_path']));
    }
    if (data.containsKey('exclude_dirs')) {
      next = next.copyWith(
        excludeDirs: asJsonList(
          data['exclude_dirs'],
        ).map((item) => item.toString()).toList(growable: false),
      );
    }
    if (data.containsKey('ai_select_enabled')) {
      next = next.copyWith(aiSelectEnabled: asBool(data['ai_select_enabled']));
    }
    if (data.containsKey('ai_api_url')) {
      next = next.copyWith(aiApiUrl: asString(data['ai_api_url']));
    }
    if (data.containsKey('ai_model')) {
      next = next.copyWith(aiModel: asString(data['ai_model']));
    }
    if (data.containsKey('ai_api_key') &&
        asString(data['ai_api_key']).trim().isNotEmpty) {
      next = next.copyWith(aiApiKeySet: true);
    }
    if (data.containsKey('ai_recommend_themes')) {
      next = next.copyWith(
        aiRecommendThemes: asJsonList(data['ai_recommend_themes'])
            .map((item) => AIRecommendTheme.fromJson(asJsonMap(item)))
            .toList(growable: false),
      );
    }
    s.lastSettingsPatch = Map<String, dynamic>.from(data);
    final password = asString(data['password']);
    if (password.isNotEmpty) {
      next = next.copyWith(passwordSet: true);
      s.bound = true;
    }
    final cookie = asString(data['cookie']);
    if (cookie.isNotEmpty) {
      next = next.copyWith(cookieSet: true);
      s.bound = true;
    }
    s.settings = next;
    return s._json(s.settingsEnvelopeJson());
  }
  if (path == '/api/onboarding/dismiss' && method == 'POST') {
    return s._json(<String, dynamic>{'ok': true, 'binding_prompt_seen': true});
  }
  if (path == '/api/system/info' && method == 'GET') {
    return s._json(s.systemJson());
  }

  // ---- Library playlist management / AI recommendations -------------------
  Map<String, dynamic> playlistJson(Playlist playlist) => <String, dynamic>{
    'id': playlist.id,
    'name': playlist.name,
    'kind': playlist.kind,
    'count': playlist.count,
  };

  List<Map<String, dynamic>> playlistsJson() =>
      s.playlists.map(playlistJson).toList(growable: false);

  List<Map<String, dynamic>> foldersJson() => s.libraryFolderInfos
      .map(
        (folder) => <String, dynamic>{
          'id': folder.id,
          'name': folder.name,
          'track_count': folder.trackCount,
          'total_size': folder.totalSize,
          'total_duration': folder.totalDuration,
          'created_at': folder.createdAt,
        },
      )
      .toList(growable: false);

  if (path == '/api/library/playlists' && method == 'GET') {
    return s._json(<String, dynamic>{'playlists': playlistsJson()});
  }
  if (path == '/api/library/folders' && method == 'GET') {
    return s._json(<String, dynamic>{'folders': foldersJson()});
  }
  if (path == '/api/library/folders' && method == 'POST') {
    s.folderCreateCalls += 1;
    final data = body();
    final name = asString(data['name']).trim();
    if (name.isEmpty) {
      return s._json(<String, dynamic>{'error': '请输入文件夹歌单名称'}, status: 400);
    }
    s.ensurePlaylistState();
    if (s.playlistOverrides!.any((playlist) => playlist.name == name)) {
      return s._json(<String, dynamic>{'error': '文件夹歌单已存在'}, status: 400);
    }
    s._customFolderSeq += 1;
    final id = 'folder:custom-${s._customFolderSeq}';
    final playlist = Playlist(id: id, name: name, kind: 'folder', count: 0);
    s.playlistOverrides = <Playlist>[...s.playlistOverrides!, playlist];
    s.folderOverrides = <LocalFolderInfo>[
      ...s.folderOverrides!,
      LocalFolderInfo(
        id: id,
        name: name,
        createdAt: DateTime.now().toIso8601String(),
      ),
    ];
    return s._json(<String, dynamic>{
      'playlist': playlistJson(playlist),
      'playlists': playlistsJson(),
    });
  }
  if (path == '/api/library/folders/rename' && method == 'POST') {
    s.folderRenameCalls += 1;
    final data = body();
    final id = asString(data['id']);
    final name = asString(data['name']).trim();
    if (id.isEmpty) {
      return s._json(<String, dynamic>{'error': '缺少文件夹歌单 ID'}, status: 400);
    }
    if (name.isEmpty) {
      return s._json(<String, dynamic>{'error': '请输入新的文件夹歌单名称'}, status: 400);
    }
    s.ensurePlaylistState();
    final index = s.playlistOverrides!.indexWhere(
      (playlist) => playlist.id == id,
    );
    if (index < 0) {
      return s._json(<String, dynamic>{'error': '文件夹歌单不存在'}, status: 400);
    }
    final old = s.playlistOverrides![index];
    final updated = Playlist(
      id: old.id,
      name: name,
      kind: old.kind,
      count: old.count,
    );
    s.playlistOverrides = List<Playlist>.from(s.playlistOverrides!)
      ..[index] = updated;
    s.folderOverrides = s.folderOverrides!
        .map(
          (folder) => folder.id == id
              ? LocalFolderInfo(
                  id: folder.id,
                  name: name,
                  trackCount: folder.trackCount,
                  totalSize: folder.totalSize,
                  totalDuration: folder.totalDuration,
                  createdAt: folder.createdAt,
                )
              : folder,
        )
        .toList(growable: false);
    return s._json(<String, dynamic>{
      'playlist': playlistJson(updated),
      'folders': foldersJson(),
      'playlists': playlistsJson(),
    });
  }
  if (path == '/api/library/folders/delete' && method == 'POST') {
    s.folderDeleteCalls += 1;
    final data = body();
    final id = asString(data['id']);
    if (id.isEmpty) {
      return s._json(<String, dynamic>{'error': '缺少文件夹歌单 ID'}, status: 400);
    }
    s.ensurePlaylistState();
    s.playlistOverrides = s.playlistOverrides!
        .where((playlist) => playlist.id != id)
        .toList(growable: false);
    s.folderOverrides = s.folderOverrides!
        .where((folder) => folder.id != id)
        .toList(growable: false);
    s.trackFolderAssignments.removeWhere((key, value) => value == id);
    return s._json(<String, dynamic>{'ok': true, 'playlists': playlistsJson()});
  }
  if ((path == '/api/library/tracks/move' ||
          path == '/api/library/tracks/copy') &&
      method == 'POST') {
    final move = path.endsWith('/move');
    if (move) {
      s.trackMoveCalls += 1;
    } else {
      s.trackCopyCalls += 1;
    }
    final data = body();
    final id = asString(data['id']);
    final targetId = asString(data['target_playlist_id']);
    Track? track;
    for (final item in s.tracks) {
      if (item.id == id) track = item;
    }
    if (track == null) {
      return s._json(<String, dynamic>{'error': '歌曲不存在'}, status: 400);
    }
    s.ensurePlaylistState();
    if (!s.playlistOverrides!.any(
      (playlist) => playlist.id == targetId && playlist.kind == 'folder',
    )) {
      return s._json(<String, dynamic>{'error': '目标文件夹歌单不存在'}, status: 400);
    }
    Track result = track;
    if (move) {
      s.trackFolderAssignments[track.id] = targetId;
    } else {
      s._copyTrackSeq += 1;
      result = Track(
        id: '${track.id}-copy-${s._copyTrackSeq}',
        type: track.type,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: track.duration,
        streamUrl: track.streamUrl,
        playlistId: targetId,
        playlistName: s.playlistOverrides!
            .firstWhere((playlist) => playlist.id == targetId)
            .name,
        filename: track.filename,
        raw: Map<String, dynamic>.from(track.raw),
      );
      s.tracks = <Track>[...s.tracks, result];
      s.trackFolderAssignments[result.id] = targetId;
    }
    s.refreshPlaylistCounts();
    return s._json(<String, dynamic>{
      'track': result.toJson(),
      'playlists': playlistsJson(),
    });
  }
  if (path == '/api/library/tracks/delete' && method == 'POST') {
    s.trackDeleteCalls += 1;
    final data = body();
    final id = asString(data['id']);
    final before = s.tracks.length;
    s.tracks = s.tracks
        .where((track) => track.id != id)
        .toList(growable: false);
    if (s.tracks.length == before) {
      return s._json(<String, dynamic>{'error': '歌曲不存在'}, status: 400);
    }
    s.trackFolderAssignments.remove(id);
    s.favorites = s.favorites
        .where((track) => track.id != id)
        .toList(growable: false);
    s.ensurePlaylistState();
    s.refreshPlaylistCounts();
    return s._json(<String, dynamic>{'ok': true, 'playlists': playlistsJson()});
  }
  if (path == '/api/library/tracks/upload' && method == 'POST') {
    s.trackUploadCalls += 1;
    final filename = _multipartFilename(bodyText);
    final fields = _multipartFields(bodyText);
    s.lastTrackUploadFilename = filename;
    s.lastTrackUploadFields = fields;
    if (s.trackUploadError != null) {
      return s._json(<String, dynamic>{
        'error': s.trackUploadError!,
      }, status: 400);
    }
    final targetId = fields['target_playlist_id'] ?? '';
    s.ensurePlaylistState();
    var playlistId = 'uncategorized';
    var playlistName = '未分类';
    if (targetId.isNotEmpty &&
        targetId != 'uncategorized' &&
        targetId != 'all') {
      final matches = s.playlistOverrides!
          .where(
            (playlist) => playlist.id == targetId && playlist.kind == 'folder',
          )
          .toList(growable: false);
      if (matches.isEmpty) {
        return s._json(<String, dynamic>{'error': '目标文件夹歌单不存在'}, status: 400);
      }
      playlistId = targetId;
      playlistName = matches.first.name;
    }
    final id = 'local:upload-${s.uploadedFilenames.length + 1}';
    final title = filename.replaceAll(RegExp(r'\.[^.]+$'), '');
    final track = Track(
      id: id,
      type: 'local',
      title: title,
      artist: '',
      album: '',
      duration: 0,
      streamUrl: '/api/stream/local?id=$id',
      playlistId: playlistId,
      playlistName: playlistName,
      filename: filename,
    );
    s.tracks = <Track>[...s.tracks, track];
    if (playlistId != 'uncategorized') {
      s.trackFolderAssignments[track.id] = playlistId;
    }
    s.uploadedFilenames.add(filename);
    s.refreshPlaylistCounts();
    return s._json(<String, dynamic>{
      'track': track.toJson(),
      'playlists': playlistsJson(),
    });
  }
  if (path == '/api/ai/test' && method == 'POST') {
    s.aiTestCalls += 1;
    final data = body();
    s.lastAiTestPayload = Map<String, dynamic>.from(data);
    if (s.aiTestError != null) {
      return s._json(<String, dynamic>{'error': s.aiTestError!}, status: 502);
    }
    return s._json(<String, dynamic>{
      'ok': true,
      'message': '连接成功，模型配置可用',
      'model': asString(data['ai_model'], 'test-model'),
      'reply': 'OK',
      'latency_ms': 42,
    });
  }
  if (path == '/api/recommend/refresh' && method == 'POST') {
    s.smartRecommendCalls += 1;
    final data = body();
    final themeId = asString(data['theme_id']);
    s.lastSmartRecommendThemeId = themeId;
    final now = DateTime.now().toIso8601String();
    if (themeId.isNotEmpty) {
      s.settings = s.settings.copyWith(
        aiRecommendThemes: s.settings.aiRecommendThemes
            .map(
              (theme) => theme.id == themeId
                  ? theme.copyWith(lastRefreshedAt: now)
                  : theme,
            )
            .toList(growable: false),
      );
    }
    if (s.smartRecommendResult != null) {
      return s._json(s.smartRecommendResult!);
    }
    return s._json(<String, dynamic>{
      'directory': '智能推荐',
      if (themeId.isNotEmpty) 'theme_id': themeId,
      if (themeId.isNotEmpty) 'theme_name': '主题',
      'total': 3,
      'added': 2,
      'skipped': 1,
      'failed': 0,
      'tracks': <dynamic>[],
      'message': '智能推荐已刷新：新增 2 首，已缓存 1 首',
    });
  }

  // ---- Xiaomi binding / devices ------------------------------------------
  if (path == '/api/xiaomi/qr/start' && method == 'POST') {
    s.qrStartCalls += 1;
    s.qrPollCount = 0;
    return s._json(<String, dynamic>{
      'id': 'qr-${s.qrStartCalls}',
      'qr_url': 'https://example.com/qr-${s.qrStartCalls}.png',
      'expires_in': 120,
    });
  }
  if (path == '/api/xiaomi/qr/status' && method == 'GET') {
    s.qrStatusCalls += 1;
    if ((query['id'] ?? '').isEmpty) {
      return s._json(<String, dynamic>{'error': '扫码会话不存在或已过期'}, status: 404);
    }
    s.qrPollCount += 1;
    if (s.qrPollCount <= s.qrPendingPolls) {
      return s._json(<String, dynamic>{'status': 'pending', 'message': '等待扫码'});
    }
    if (s.qrOutcome == 'authenticated') {
      s.bound = true;
      return s._json(<String, dynamic>{
        'status': 'authenticated',
        'message': '登录成功',
      });
    }
    if (s.qrOutcome == 'expired') {
      return s._json(<String, dynamic>{
        'status': 'expired',
        'message': '二维码已过期',
      });
    }
    return s._json(<String, dynamic>{'status': 'error', 'message': '扫码失败'});
  }
  if (path == '/api/devices/refresh' && method == 'POST') {
    s.deviceRefreshCalls += 1;
    if (s.deviceRefreshError != null) {
      return s._json(<String, dynamic>{
        'error': s.deviceRefreshError!,
      }, status: 502);
    }
    if (!s.bound) {
      return s._json(<String, dynamic>{
        'error': '尚未配置小米账号或登录 Cookie',
      }, status: 400);
    }
    final payload = s.devicesJson();
    s.broadcastSse('devices', payload);
    return s._json(payload);
  }
  if (path == '/api/devices/tts' && method == 'POST') {
    s.ttsCalls += 1;
    final data = body();
    s.lastTtsDid = asString(data['did']);
    return s._json(<String, dynamic>{'ok': true});
  }

  // ---- Access account & sessions ------------------------------------------
  if (path == '/api/auth/logout-all' && method == 'POST') {
    s.logoutAllCalls += 1;
    s.authenticated = false;
    return s._json(
      <String, dynamic>{'ok': true},
      headers: <String, String>{
        'set-cookie': 'mhm_session=; Path=/; Max-Age=0; HttpOnly',
      },
    );
  }
  if (path == '/api/auth/sessions' && method == 'GET') {
    return s._json(<String, dynamic>{
      'sessions': s.authSessions
          .map((session) => Map<String, dynamic>.from(session))
          .toList(growable: false),
    });
  }
  if (path == '/api/auth/sessions/revoke' && method == 'POST') {
    s.sessionsRevokeCalls += 1;
    final data = body();
    final id = asString(data['id']);
    s.authSessions = s.authSessions
        .where((session) => asString(session['id']) != id)
        .toList(growable: false);
    if (id == 'session-current') s.authenticated = false;
    return s._json(<String, dynamic>{'ok': true});
  }
  if (path == '/api/auth/account' && method == 'PUT') {
    s.accountUpdateCalls += 1;
    final data = body();
    if (asString(data['current_password']) != s.webPassword) {
      return s._json(<String, dynamic>{'error': '当前密码不正确'}, status: 400);
    }
    final newUsername = asString(data['username']).trim();
    final newPassword = asString(data['new_password']);
    if (newUsername.isEmpty && newPassword.isEmpty) {
      return s._json(<String, dynamic>{'error': '没有需要修改的账号信息'}, status: 400);
    }
    if (newUsername.isNotEmpty) {
      s.username = newUsername;
      s.lastAccountUpdateUsername = newUsername;
    }
    if (newPassword.isNotEmpty) s.webPassword = newPassword;
    s.authSessions = s.authSessions
        .where((session) => asString(session['id']) == 'session-current')
        .toList(growable: false);
    s.csrf = 'csrf-rotated-${s.accountUpdateCalls}';
    return s._json(s._statusJson(), headers: s._cookieHeader());
  }

  // ---- Logs ----------------------------------------------------------------
  if (path == '/api/logs' && method == 'GET') {
    s.rawLogCalls += 1;
    if ((query['token'] ?? '').isEmpty) {
      return s._json(<String, dynamic>{'error': '请先生成日志链接'}, status: 403);
    }
    return _textResp('2026-12-28 INFO 服务运行正常\n2026-12-28 INFO 扫描曲库完成\n');
  }
  if (path == '/api/logs/raw-link' && method == 'POST') {
    s.rawLogLinkCalls += 1;
    final data = body();
    final action = asString(data['action'], 'view').trim().isEmpty
        ? 'view'
        : asString(data['action']).trim();
    return s._json(<String, dynamic>{
      'action': action,
      'url':
          '/api/logs?token=test-token${action == 'download' ? '&download=1' : ''}',
      'expires_at': DateTime.now()
          .add(const Duration(minutes: 15))
          .toIso8601String(),
      'ttl_seconds': 900,
    });
  }
  if (path == '/api/logs/audit' && method == 'GET') {
    return _auditPage(s, _filterFakeAudit(s.auditEntries, query), query);
  }
  if (path == '/api/logs/audit/export' && method == 'GET') {
    s.auditExportCalls += 1;
    final filtered = _filterFakeAudit(s.auditEntries, query);
    final format = (query['format'] ?? 'csv').toLowerCase();
    if (format == 'json') {
      return _textResp(
        jsonEncode(filtered.map(s.auditEntryJson).toList(growable: false)),
        contentType: 'application/json; charset=utf-8',
      );
    }
    final lines = <String>['时间,类型,动作,状态,消息,操作者,IP,详情'];
    for (final entry in filtered) {
      lines.add(
        '${entry.time},${entry.type},${entry.action},${entry.status},${entry.message},${entry.actor},${entry.ip},',
      );
    }
    return _textResp(
      '\uFEFF${lines.join('\n')}',
      contentType: 'text/csv; charset=utf-8',
    );
  }
  if (path == '/api/logs/archives' && method == 'GET') {
    return s._json(<String, dynamic>{
      'archives': s.auditArchives.map(s.archiveJson).toList(growable: false),
    });
  }
  if (path == '/api/logs/archives' && method == 'POST') {
    s.archiveCreateCalls += 1;
    if (s.auditEntries.isEmpty) {
      return s._json(<String, dynamic>{'error': '当前没有可归档的日志'}, status: 400);
    }
    final now = DateTime.now().toIso8601String();
    final archiveId = 'audit-test-${s.auditArchives.length + 1}';
    final moved = s.auditEntries
        .map(
          (entry) => AuditLogEntry(
            id: entry.id,
            time: entry.time,
            type: entry.type,
            action: entry.action,
            status: entry.status,
            message: entry.message,
            actor: entry.actor,
            ip: entry.ip,
            archiveId: archiveId,
            meta: entry.meta,
          ),
        )
        .toList(growable: false);
    final info = AuditArchiveInfo(
      id: archiveId,
      fileName: '$archiveId.jsonl',
      createdAt: now,
      entryCount: moved.length,
      firstEntryAt: moved.isEmpty ? '' : moved.last.time,
      lastEntryAt: moved.isEmpty ? '' : moved.first.time,
      sizeBytes: moved.length * 128,
      trigger: 'manual',
    );
    s.archivedEntries = <AuditLogEntry>[...s.archivedEntries, ...moved];
    s.auditArchives = <AuditArchiveInfo>[info, ...s.auditArchives];
    s.auditEntries = <AuditLogEntry>[];
    return s._json(<String, dynamic>{
      'ok': true,
      'archived': moved.length,
      'archive': s.archiveJson(info),
    });
  }
  if (path == '/api/logs/archives/query' && method == 'GET') {
    final archiveId = query['archive_id'] ?? '';
    if (archiveId.isNotEmpty &&
        !s.auditArchives.any((archive) => archive.id == archiveId)) {
      return s._json(<String, dynamic>{'error': '归档日志不存在'}, status: 404);
    }
    return _auditPage(
      s,
      _filterFakeAudit(s.archivedEntries, query, archiveId: archiveId),
      query,
    );
  }
  if (path == '/api/logs/archives/download' && method == 'GET') {
    s.archiveDownloadCalls += 1;
    final id = query['id'] ?? '';
    AuditArchiveInfo? archive;
    for (final item in s.auditArchives) {
      if (item.id == id) archive = item;
    }
    if (archive == null) {
      return s._json(<String, dynamic>{'error': '归档日志不存在'}, status: 404);
    }
    final entries = s.archivedEntries
        .where((entry) => entry.archiveId == id)
        .toList(growable: false);
    final format = (query['format'] ?? 'jsonl').toLowerCase();
    if (format == 'json') {
      return _textResp(
        jsonEncode(entries.map(s.auditEntryJson).toList(growable: false)),
        contentType: 'application/json; charset=utf-8',
      );
    }
    if (format == 'csv') {
      final lines = <String>['时间,类型,动作,状态,消息,操作者,IP,详情'];
      for (final entry in entries) {
        lines.add(
          '${entry.time},${entry.type},${entry.action},${entry.status},${entry.message},${entry.actor},${entry.ip},',
        );
      }
      return _textResp(
        '\uFEFF${lines.join('\n')}',
        contentType: 'text/csv; charset=utf-8',
      );
    }
    return _textResp(
      entries.map((entry) => jsonEncode(s.auditEntryJson(entry))).join('\n'),
      contentType: 'application/x-ndjson; charset=utf-8',
    );
  }

  // ---- MusicFree plugins ---------------------------------------------------
  if (path == '/api/plugins' && method == 'GET') {
    return s._json(<String, dynamic>{
      'plugins': s.plugins.map(s.pluginJson).toList(growable: false),
      'list_url': s.settings.pluginListUrl,
    });
  }
  if (path == '/api/plugins/store' && method == 'GET') {
    final reqUrl = (query['url'] ?? '').trim();
    final url = reqUrl.isNotEmpty
        ? reqUrl
        : (s.settings.pluginListUrl.isNotEmpty
              ? s.settings.pluginListUrl
              : 'https://example.com/plugins.json');
    return s._json(<String, dynamic>{
      'url': url,
      'plugins': s.pluginStoreItems
          .map((item) {
            String installedId = '';
            for (final plugin in s.plugins) {
              if (plugin.url == item.url) installedId = plugin.id;
            }
            return <String, dynamic>{
              'name': item.name,
              'url': item.url,
              'version': item.version,
              'installed': installedId.isNotEmpty,
              'plugin_id': installedId,
            };
          })
          .toList(growable: false),
    });
  }
  if (path == '/api/plugins/install' && method == 'POST') {
    s.pluginInstallCalls += 1;
    final data = body();
    final url = asString(data['url']).trim();
    if (url.isEmpty) {
      return s._json(<String, dynamic>{'error': '请输入插件地址'}, status: 400);
    }
    var index = -1;
    for (var i = 0; i < s.plugins.length; i++) {
      if (s.plugins[i].url == url) index = i;
    }
    PluginInfo plugin;
    if (index >= 0) {
      final old = s.plugins[index];
      plugin = PluginInfo(
        id: old.id,
        name: old.name,
        enabled: old.enabled,
        platform: old.platform,
        version: '1.1.0',
        author: old.author,
        description: old.description,
        url: old.url,
        uploadName: old.uploadName,
        methods: old.methods,
        supportedSearchTypes: old.supportedSearchTypes,
        variables: old.variables,
        variableValues: old.variableValues,
        error: old.error,
        installedAt: old.installedAt,
        updatedAt: DateTime.now().toIso8601String(),
      );
      s.plugins = List<PluginInfo>.from(s.plugins)..[index] = plugin;
    } else {
      final segment = url.split('/').last.replaceAll('.js', '');
      plugin = PluginInfo(
        id: 'mf-test-${s.plugins.length + 1}',
        name: segment.isEmpty ? '示例插件' : segment,
        enabled: true,
        platform: '示例平台',
        version: '1.0.0',
        author: '测试',
        description: '测试 MusicFree 插件',
        url: url,
        methods: const <String>['search', 'getMediaSource'],
        variables: const <PluginVariable>[
          PluginVariable(
            key: 'token',
            name: 'Token',
            hint: 'API Token',
            type: 'password',
          ),
        ],
        installedAt: DateTime.now().toIso8601String(),
        updatedAt: DateTime.now().toIso8601String(),
      );
      s.plugins = <PluginInfo>[...s.plugins, plugin];
    }
    return s._json(<String, dynamic>{'plugin': s.pluginJson(plugin)});
  }
  if (path == '/api/plugins/upload' && method == 'POST') {
    s.pluginUploadCalls += 1;
    final filename = _multipartFilename(bodyText);
    var index = -1;
    for (var i = 0; i < s.plugins.length; i++) {
      if (s.plugins[i].uploadName == filename) index = i;
    }
    PluginInfo plugin;
    if (index >= 0) {
      plugin = s.plugins[index];
    } else {
      plugin = PluginInfo(
        id: 'mf-up-${s.plugins.length + 1}',
        name: filename.replaceAll(RegExp(r'\.(js|cjs)$'), ''),
        enabled: true,
        platform: '本地上传',
        version: '1.0.0',
        uploadName: filename,
        methods: const <String>['search'],
        installedAt: DateTime.now().toIso8601String(),
        updatedAt: DateTime.now().toIso8601String(),
      );
      s.plugins = <PluginInfo>[...s.plugins, plugin];
    }
    return s._json(<String, dynamic>{'plugin': s.pluginJson(plugin)});
  }
  if (path == '/api/plugins/update' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    var index = -1;
    for (var i = 0; i < s.plugins.length; i++) {
      if (s.plugins[i].id == id) index = i;
    }
    if (index < 0) {
      return s._json(<String, dynamic>{'error': '插件不存在'}, status: 400);
    }
    final old = s.plugins[index];
    if (old.url.isEmpty) {
      return s._json(<String, dynamic>{
        'error': '该插件通过本地上传添加，请重新上传文件更新',
      }, status: 400);
    }
    final updated = _copyPlugin(
      old,
      version: old.version == '1.0.0' ? '1.1.0' : old.version,
    );
    s.plugins = List<PluginInfo>.from(s.plugins)..[index] = updated;
    return s._json(<String, dynamic>{'plugin': s.pluginJson(updated)});
  }
  if (path == '/api/plugins/toggle' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    var index = -1;
    for (var i = 0; i < s.plugins.length; i++) {
      if (s.plugins[i].id == id) index = i;
    }
    if (index < 0) {
      return s._json(<String, dynamic>{'error': '插件不存在'}, status: 400);
    }
    final updated = _copyPlugin(
      s.plugins[index],
      enabled: asBool(data['enabled']),
    );
    s.plugins = List<PluginInfo>.from(s.plugins)..[index] = updated;
    return s._json(<String, dynamic>{'plugin': s.pluginJson(updated)});
  }
  if (path == '/api/plugins/remove' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    s.plugins = s.plugins
        .where((plugin) => plugin.id != id)
        .toList(growable: false);
    return s._json(<String, dynamic>{'ok': true});
  }
  if (path == '/api/plugins/reorder' && method == 'POST') {
    s.pluginReorderCalls += 1;
    final data = body();
    final ids = asJsonList(
      data['ids'],
    ).map((item) => item.toString()).toList(growable: false);
    s.lastPluginReorderIds = ids;
    final byId = <String, PluginInfo>{
      for (final plugin in s.plugins) plugin.id: plugin,
    };
    final reordered = <PluginInfo>[];
    for (final id in ids) {
      final plugin = byId[id];
      if (plugin != null) reordered.add(plugin);
    }
    if (reordered.length != s.plugins.length) {
      return s._json(<String, dynamic>{'error': '插件顺序无效'}, status: 400);
    }
    s.plugins = reordered;
    return s._json(<String, dynamic>{
      'plugins': s.plugins.map(s.pluginJson).toList(growable: false),
    });
  }
  if (path == '/api/plugins/variables' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    var index = -1;
    for (var i = 0; i < s.plugins.length; i++) {
      if (s.plugins[i].id == id) index = i;
    }
    if (index < 0) {
      return s._json(<String, dynamic>{'error': '插件不存在'}, status: 400);
    }
    final raw = asJsonMap(data['variables']);
    final values = <String, String>{
      for (final entry in raw.entries) entry.key: entry.value.toString(),
    };
    s.lastPluginVariables = values;
    final updated = _copyPlugin(s.plugins[index], variableValues: values);
    s.plugins = List<PluginInfo>.from(s.plugins)..[index] = updated;
    return s._json(<String, dynamic>{'plugin': s.pluginJson(updated)});
  }

  // ---- Voice plugins -------------------------------------------------------
  if (path == '/api/voice/plugins' && method == 'GET') {
    return s._json(<String, dynamic>{
      'plugins': s.voicePlugins.map(s.voicePluginJson).toList(growable: false),
      if (s.missingVoiceBuiltins.isNotEmpty)
        'missing_builtins': s.missingVoiceBuiltins
            .map(
              (plugin) => <String, dynamic>{
                'id': plugin.id,
                'name': plugin.name,
                'version': plugin.version,
                'description': plugin.description,
                'file_name': plugin.fileName,
              },
            )
            .toList(growable: false),
    });
  }
  if (path == '/api/voice/plugins/shared' && method == 'GET') {
    return s._json(s.sharedVoiceConfig);
  }
  if (path == '/api/voice/plugins/shared/save' && method == 'POST') {
    s.voiceSharedSaveCalls += 1;
    final data = body();
    s.sharedVoiceConfig = <String, dynamic>{
      'groups': data['groups'] is List ? data['groups'] : <dynamic>[],
      'scenes': data['scenes'] is List ? data['scenes'] : <dynamic>[],
    };
    return s._json(s.sharedVoiceConfig);
  }
  if (path == '/api/voice/plugins/save' && method == 'POST') {
    s.voiceSaveCalls += 1;
    final data = body();
    final id = asString(data['id']);
    final script = asString(data['script']);
    if (script.trim().isEmpty) {
      return s._json(<String, dynamic>{'error': '缺少脚本内容'}, status: 400);
    }
    final fileName = asString(data['file_name']);
    var index = -1;
    if (id.isNotEmpty) {
      for (var i = 0; i < s.voicePlugins.length; i++) {
        if (s.voicePlugins[i].id == id) index = i;
      }
    }
    VoicePluginInfo plugin;
    if (index >= 0) {
      final old = s.voicePlugins[index];
      plugin = _copyVoicePlugin(
        old,
        fileName: fileName.isEmpty ? old.fileName : fileName,
        script: script,
        enabled: data.containsKey('enabled')
            ? asBool(data['enabled'])
            : old.enabled,
      );
      s.voicePlugins = List<VoicePluginInfo>.from(s.voicePlugins)
        ..[index] = plugin;
    } else {
      final newId = id.isEmpty ? 'vp-test-${s.voicePlugins.length + 1}' : id;
      final source = fileName.isNotEmpty ? fileName : script;
      final name = source
          .replaceAll(RegExp(r'\.(js|cjs)$'), '')
          .split('\n')
          .first
          .trim();
      plugin = VoicePluginInfo(
        id: newId,
        name: name.isEmpty ? '示例语音插件' : name,
        version: '1.0.0',
        author: '测试',
        description: '测试语音插件',
        fileName: fileName.isEmpty ? '$newId.js' : fileName,
        enabled: data.containsKey('enabled') ? asBool(data['enabled']) : true,
        commands: const <VoicePluginCommandInfo>[
          VoicePluginCommandInfo(
            id: 'greet',
            description: '打个招呼',
            match: '打个招呼',
            examples: <String>['打个招呼'],
          ),
        ],
        variables: const <PluginVariable>[
          PluginVariable(
            key: 'token',
            name: 'Token',
            hint: '访问令牌',
            type: 'password',
          ),
        ],
        configActions: const <String>['list_devices'],
        script: script,
        installedAt: DateTime.now().toIso8601String(),
        updatedAt: DateTime.now().toIso8601String(),
      );
      s.voicePlugins = <VoicePluginInfo>[...s.voicePlugins, plugin];
    }
    return s._json(<String, dynamic>{'plugin': s.voicePluginJson(plugin)});
  }
  if (path == '/api/voice/plugins/upload' && method == 'POST') {
    s.voiceUploadCalls += 1;
    final filename = _multipartFilename(bodyText);
    final newId = 'vp-up-${s.voicePlugins.length + 1}';
    final plugin = VoicePluginInfo(
      id: newId,
      name: filename.replaceAll(RegExp(r'\.(js|cjs)$'), ''),
      version: '1.0.0',
      fileName: filename,
      enabled: true,
      commands: const <VoicePluginCommandInfo>[
        VoicePluginCommandInfo(id: 'greet', description: '打个招呼'),
      ],
      script: bodyText,
      installedAt: DateTime.now().toIso8601String(),
      updatedAt: DateTime.now().toIso8601String(),
    );
    s.voicePlugins = <VoicePluginInfo>[...s.voicePlugins, plugin];
    return s._json(<String, dynamic>{'plugin': s.voicePluginJson(plugin)});
  }
  if (path == '/api/voice/plugins/toggle' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    var index = -1;
    for (var i = 0; i < s.voicePlugins.length; i++) {
      if (s.voicePlugins[i].id == id) index = i;
    }
    if (index < 0) {
      return s._json(<String, dynamic>{'error': '语音插件不存在'}, status: 404);
    }
    final updated = _copyVoicePlugin(
      s.voicePlugins[index],
      enabled: asBool(data['enabled']),
    );
    s.voicePlugins = List<VoicePluginInfo>.from(s.voicePlugins)
      ..[index] = updated;
    return s._json(<String, dynamic>{'plugin': s.voicePluginJson(updated)});
  }
  if (path == '/api/voice/plugins/check-update' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    VoicePluginInfo? plugin;
    for (final item in s.voicePlugins) {
      if (item.id == id) plugin = item;
    }
    if (plugin == null) {
      return s._json(<String, dynamic>{'error': '语音插件不存在'}, status: 404);
    }
    if (!plugin.builtin && plugin.updateCheckUrl.isEmpty) {
      return s._json(<String, dynamic>{
        'error': '插件脚本未声明 updateCheckUrl',
      }, status: 400);
    }
    final hasUpdate = plugin.builtin
        ? plugin.updateAvailable
        : plugin.version != '1.2.0';
    return s._json(<String, dynamic>{
      'plugin_id': plugin.id,
      'current_version': plugin.version,
      'latest_version': plugin.builtin ? plugin.latestVersion : '1.2.0',
      'update_available': hasUpdate,
      'builtin': plugin.builtin,
      if (plugin.updateCheckUrl.isNotEmpty)
        'update_check_url': plugin.updateCheckUrl,
      if (hasUpdate) 'notes': '测试更新说明',
    });
  }
  if (path == '/api/voice/plugins/upgrade' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    var index = -1;
    for (var i = 0; i < s.voicePlugins.length; i++) {
      if (s.voicePlugins[i].id == id) index = i;
    }
    if (index < 0) {
      return s._json(<String, dynamic>{'error': '语音插件不存在'}, status: 404);
    }
    final updated = _copyVoicePlugin(
      s.voicePlugins[index],
      version: '1.2.0',
      latestVersion: '1.2.0',
      updateAvailable: false,
    );
    s.voicePlugins = List<VoicePluginInfo>.from(s.voicePlugins)
      ..[index] = updated;
    return s._json(<String, dynamic>{'plugin': s.voicePluginJson(updated)});
  }
  if (path == '/api/voice/plugins/restore-builtin' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    VoicePluginInfo restore(VoicePluginMissingBuiltin item) => VoicePluginInfo(
      id: item.id,
      name: item.name,
      version: item.version,
      description: item.description,
      fileName: item.fileName,
      enabled: false,
      builtin: true,
      builtinVersion: item.version,
      script: 'module.exports = { name: "${item.name}", commands: [] };',
      installedAt: DateTime.now().toIso8601String(),
      updatedAt: DateTime.now().toIso8601String(),
    );
    if (id.isNotEmpty) {
      var index = -1;
      for (var i = 0; i < s.missingVoiceBuiltins.length; i++) {
        if (s.missingVoiceBuiltins[i].id == id) index = i;
      }
      if (index < 0) {
        return s._json(<String, dynamic>{'error': '不是内置语音插件'}, status: 400);
      }
      final plugin = restore(s.missingVoiceBuiltins[index]);
      s.missingVoiceBuiltins = List<VoicePluginMissingBuiltin>.from(
        s.missingVoiceBuiltins,
      )..removeAt(index);
      s.voicePlugins = <VoicePluginInfo>[...s.voicePlugins, plugin];
      return s._json(<String, dynamic>{'plugin': s.voicePluginJson(plugin)});
    }
    final created = s.missingVoiceBuiltins.map(restore).toList(growable: false);
    s.voicePlugins = <VoicePluginInfo>[...s.voicePlugins, ...created];
    s.missingVoiceBuiltins = const <VoicePluginMissingBuiltin>[];
    return s._json(<String, dynamic>{
      'plugins': created.map(s.voicePluginJson).toList(growable: false),
    });
  }
  if (path == '/api/voice/plugins/variables' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    var index = -1;
    for (var i = 0; i < s.voicePlugins.length; i++) {
      if (s.voicePlugins[i].id == id) index = i;
    }
    if (index < 0) {
      return s._json(<String, dynamic>{'error': '语音插件不存在'}, status: 404);
    }
    final raw = asJsonMap(data['variables']);
    final values = <String, String>{
      for (final entry in raw.entries) entry.key: entry.value.toString(),
    };
    s.lastVoiceVariables = values;
    final updated = _copyVoicePlugin(
      s.voicePlugins[index],
      variableValues: values,
    );
    s.voicePlugins = List<VoicePluginInfo>.from(s.voicePlugins)
      ..[index] = updated;
    return s._json(<String, dynamic>{'plugin': s.voicePluginJson(updated)});
  }
  if (path == '/api/voice/plugins/action' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    final action = asString(data['action']);
    var exists = false;
    for (final plugin in s.voicePlugins) {
      if (plugin.id == id) exists = true;
    }
    if (!exists) {
      return s._json(<String, dynamic>{'error': '语音插件不存在'}, status: 404);
    }
    if (action.isEmpty) {
      return s._json(<String, dynamic>{'error': '缺少 action'}, status: 400);
    }
    if (action == 'list_devices') {
      return s._json(<String, dynamic>{
        'result': s.voiceDevices
            .map(
              (device) => <String, dynamic>{
                'entity_id': device.entityId,
                'name': device.name,
                'domain': device.domain,
                'state': device.state,
                'controllable': device.controllable,
              },
            )
            .toList(growable: false),
      });
    }
    return s._json(<String, dynamic>{
      'result': <String, dynamic>{'ok': true, 'action': action},
    });
  }
  if (path == '/api/voice/plugins/remove' && method == 'POST') {
    final data = body();
    final id = asString(data['id']);
    VoicePluginInfo? existing;
    for (final plugin in s.voicePlugins) {
      if (plugin.id == id) existing = plugin;
    }
    if (existing == null) {
      return s._json(<String, dynamic>{'error': '语音插件不存在'}, status: 404);
    }
    s.voicePlugins = s.voicePlugins
        .where((plugin) => plugin.id != id)
        .toList(growable: false);
    if (existing.builtin) {
      s.missingVoiceBuiltins = <VoicePluginMissingBuiltin>[
        ...s.missingVoiceBuiltins,
        VoicePluginMissingBuiltin(
          id: existing.id,
          name: existing.name,
          version: existing.builtinVersion,
          description: existing.description,
          fileName: existing.fileName,
        ),
      ];
    }
    return s._json(<String, dynamic>{'ok': true});
  }
  if (path == '/api/voice/plugins/test' && method == 'POST') {
    s.voiceTestCalls += 1;
    final data = body();
    s.lastVoiceTestQuery = asString(data['query']);
    s.lastVoiceTestId = asString(data['id']);
    final text = asString(data['query']).trim();
    if (text.isEmpty) {
      return s._json(<String, dynamic>{'error': '缺少语音文本 query'}, status: 400);
    }
    if (text == '未匹配' || text == 'nothing') {
      return s._json(<String, dynamic>{
        'matched': false,
        'hint': (s.lastVoiceTestId ?? '').isNotEmpty
            ? '该语音插件没有匹配该指令'
            : '没有匹配的已启用语音插件',
      });
    }
    final result = s.voiceTestResult;
    return s._json(<String, dynamic>{
      'matched': result.matched,
      if (result.pluginId.isNotEmpty) 'plugin_id': result.pluginId,
      if (result.pluginName.isNotEmpty) 'plugin_name': result.pluginName,
      if (result.commandId.isNotEmpty) 'command_id': result.commandId,
      if (result.result.isNotEmpty) 'result': result.result,
      if (result.error.isNotEmpty) 'error': result.error,
      if (result.hint.isNotEmpty) 'hint': result.hint,
    });
  }

  // ---- System update / changelog ------------------------------------------
  if (path == '/api/system/changelog' && method == 'GET') {
    s.changelogCalls += 1;
    final c = s.changelogResponse;
    return s._json(<String, dynamic>{
      'found': c.found,
      if (c.content.isNotEmpty) 'content': c.content,
      if (c.path.isNotEmpty) 'path': c.path,
      if (c.updatedAt.isNotEmpty) 'updated_at': c.updatedAt,
    });
  }
  if (path == '/api/system/update/check' && method == 'GET') {
    s.updateCheckCalls += 1;
    return s._json(s.updateCheckJson());
  }
  if (path == '/api/system/update/apply' && method == 'POST') {
    s.updateApplyCalls += 1;
    s.updateStatusIndex = 0;
    return s._json(<String, dynamic>{
      'state': 'checking',
      'current_version': s.healthVersion,
    }, status: 202);
  }
  if (path == '/api/system/update/status' && method == 'GET') {
    if (s.updateStatusSequence.isEmpty) {
      return s._json(<String, dynamic>{
        'state': 'idle',
        'current_version': s.healthVersion,
      });
    }
    final index = s.updateStatusIndex < s.updateStatusSequence.length - 1
        ? s.updateStatusIndex
        : s.updateStatusSequence.length - 1;
    final map = s.updateStatusSequence[index];
    s.updateStatusIndex += 1;
    if (asString(map['state']) == 'restarting') {
      final nextVersion = map['_health_version'];
      if (nextVersion != null) s.healthVersion = nextVersion.toString();
    }
    final clean = Map<String, dynamic>.from(map)..remove('_health_version');
    return s._json(clean);
  }
  if (path == '/api/system/update/upload' && method == 'POST') {
    s.updateUploadCalls += 1;
    s.lastUploadFilename = _multipartFilename(bodyText);
    s.lastUploadFields = _multipartFields(bodyText);
    s.updateUploadFiles.add(s.lastUploadFilename);
    s.updateStatusIndex = 0;
    return s._json(<String, dynamic>{
      'state': 'checking',
      'current_version': s.healthVersion,
    }, status: 202);
  }

  return null;
}
