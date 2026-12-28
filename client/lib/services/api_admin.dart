part of 'api_client.dart';

/// System-management API calls. Kept in a part file so they can share the
/// session/cookie/CSRF handling and error parsing of [ApiClient].
extension AdminApi on ApiClient {
  // --- Access account & sessions -------------------------------------------

  Future<AuthStatus> updateAccount({
    required String currentPassword,
    String? username,
    String? newPassword,
  }) async {
    final body = <String, dynamic>{'current_password': currentPassword};
    if (username != null && username.trim().isNotEmpty) {
      body['username'] = username.trim();
    }
    if (newPassword != null && newPassword.isNotEmpty) {
      body['new_password'] = newPassword;
    }
    final json = await _requestMap('PUT', '/api/auth/account', body: body);
    return AuthStatus.fromJson(json);
  }

  Future<void> logoutAll() async {
    try {
      await _request('POST', '/api/auth/logout-all');
    } finally {
      clearSession();
    }
  }

  Future<AuthSessionsResponse> authSessions() async {
    final json = await _requestMap('GET', '/api/auth/sessions');
    return AuthSessionsResponse.fromJson(json);
  }

  Future<void> revokeSession(String id) async {
    await _requestMap('POST', '/api/auth/sessions/revoke', body: {'id': id});
  }

  // --- Settings, onboarding, Xiaomi binding --------------------------------

  Future<SettingsEnvelope> settingsEnvelope() async {
    final json = await _requestMap('GET', '/api/settings');
    return SettingsEnvelope.fromJson(json);
  }

  Future<SettingsEnvelope> updateSettingsPatch(
    Map<String, dynamic> patch,
  ) async {
    final json = await _requestMap('PUT', '/api/settings', body: patch);
    return SettingsEnvelope.fromJson(json);
  }

  Future<OnboardingDismissResponse> dismissBindingPrompt() async {
    final json = await _requestMap('POST', '/api/onboarding/dismiss');
    return OnboardingDismissResponse.fromJson(json);
  }

  Future<QrStartResponse> qrStart() async {
    final json = await _requestMap(
      'POST',
      '/api/xiaomi/qr/start',
      timeout: const Duration(seconds: 35),
    );
    return QrStartResponse.fromJson(json);
  }

  Future<QrStatusResponse> qrStatus(String id) async {
    final json = await _requestMap(
      'GET',
      '/api/xiaomi/qr/status',
      query: {'id': id},
    );
    return QrStatusResponse.fromJson(json);
  }

  Future<void> deviceTts(String did, String text) async {
    await _requestMap(
      'POST',
      '/api/devices/tts',
      body: {'did': did, 'text': text},
      timeout: const Duration(seconds: 25),
    );
  }

  // --- Logs ----------------------------------------------------------------

  Future<AuditLogResponse> auditLogs(AuditLogQuery query) async {
    final json = await _requestMap(
      'GET',
      '/api/logs/audit',
      query: query.toQueryParameters(),
    );
    return AuditLogResponse.fromJson(json);
  }

  Future<AuditArchiveListResponse> auditArchives() async {
    final json = await _requestMap('GET', '/api/logs/archives');
    return AuditArchiveListResponse.fromJson(json);
  }

  Future<AuditArchiveCreateResponse> createAuditArchive() async {
    final json = await _requestMap(
      'POST',
      '/api/logs/archives',
      body: const <String, dynamic>{},
      timeout: const Duration(seconds: 60),
    );
    return AuditArchiveCreateResponse.fromJson(json);
  }

  Future<AuditArchiveQueryResponse> auditArchiveLogs({
    required String archiveId,
    required AuditLogQuery query,
  }) async {
    final json = await _requestMap(
      'GET',
      '/api/logs/archives/query',
      query: <String, String?>{
        'archive_id': archiveId,
        ...query.toQueryParameters(),
      },
    );
    return AuditArchiveQueryResponse.fromJson(json);
  }

  Future<RawLogLinkResponse> rawLogLink(String action) async {
    final json = await _requestMap(
      'POST',
      '/api/logs/raw-link',
      body: {'action': action},
    );
    return RawLogLinkResponse.fromJson(json);
  }

  /// Fetches the current diagnostic ring-buffer log through a signed raw-log
  /// link (the `/api/logs` endpoint validates the token embedded in the URL).
  Future<String> fetchRawLog({String action = 'view'}) async {
    final link = await rawLogLink(action);
    return _requestText(link.url, timeout: const Duration(seconds: 45));
  }

  Future<RawLogContent> fetchRawLogContent({String action = 'view'}) async {
    final link = await rawLogLink(action);
    final text = await _requestText(
      link.url,
      timeout: const Duration(seconds: 45),
    );
    return RawLogContent(link: link, text: text);
  }

  Future<String> exportAuditLogs(AuditLogQuery query, {String format = 'csv'}) {
    return _requestText(
      '/api/logs/audit/export',
      query: <String, String?>{
        ...query.exportQueryParameters(),
        'format': format,
      },
      timeout: const Duration(seconds: 60),
    );
  }

  Future<String> downloadAuditArchive(
    String archiveId, {
    String format = 'jsonl',
  }) {
    return _requestText(
      '/api/logs/archives/download',
      query: {'id': archiveId, 'format': format},
      timeout: const Duration(seconds: 60),
    );
  }

  // --- MusicFree (download) plugins ---------------------------------------

  Future<PluginsResponse> pluginsEnvelope() async {
    final json = await _requestMap('GET', '/api/plugins');
    return PluginsResponse.fromJson(json);
  }

  Future<PluginStoreResponse> fetchPluginStore({String url = ''}) async {
    final json = await _requestMap(
      'GET',
      '/api/plugins/store',
      query: {'url': url.trim()},
      timeout: const Duration(seconds: 45),
    );
    return PluginStoreResponse.fromJson(json);
  }

  Future<PluginInfo> installPlugin(String url) async {
    final json = await _requestMap(
      'POST',
      '/api/plugins/install',
      body: {'url': url.trim()},
      timeout: const Duration(seconds: 60),
    );
    return PluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  Future<PluginInfo> uploadPlugin({
    required String filename,
    required List<int> bytes,
  }) async {
    final json = await _requestMultipart(
      '/api/plugins/upload',
      fileField: 'file',
      filename: filename,
      bytes: bytes,
      timeout: const Duration(minutes: 2),
    );
    return PluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  Future<PluginInfo> updatePlugin(String id) async {
    final json = await _requestMap(
      'POST',
      '/api/plugins/update',
      body: {'id': id},
      timeout: const Duration(seconds: 60),
    );
    return PluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  Future<PluginInfo> togglePlugin(String id, bool enabled) async {
    final json = await _requestMap(
      'POST',
      '/api/plugins/toggle',
      body: {'id': id, 'enabled': enabled},
    );
    return PluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  Future<void> removePlugin(String id) async {
    await _requestMap('POST', '/api/plugins/remove', body: {'id': id});
  }

  Future<List<PluginInfo>> reorderPlugins(List<String> ids) async {
    final json = await _requestMap(
      'POST',
      '/api/plugins/reorder',
      body: {'ids': ids},
    );
    return asJsonList(json['plugins'])
        .map((item) => PluginInfo.fromJson(asJsonMap(item)))
        .toList(growable: false);
  }

  Future<PluginInfo> savePluginVariables(
    String id,
    Map<String, String> variables,
  ) async {
    final json = await _requestMap(
      'POST',
      '/api/plugins/variables',
      body: {'id': id, 'variables': variables},
    );
    return PluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  // --- Voice plugins -------------------------------------------------------

  Future<VoicePluginsResponse> voicePlugins() async {
    final json = await _requestMap('GET', '/api/voice/plugins');
    return VoicePluginsResponse.fromJson(json);
  }

  Future<VoicePluginInfo> saveVoicePlugin({
    String? id,
    String? fileName,
    required String script,
    bool? enabled,
  }) async {
    final body = <String, dynamic>{'script': script};
    if (id != null && id.isNotEmpty) body['id'] = id;
    if (fileName != null && fileName.trim().isNotEmpty) {
      body['file_name'] = fileName.trim();
    }
    if (enabled != null) body['enabled'] = enabled;
    final json = await _requestMap(
      'POST',
      '/api/voice/plugins/save',
      body: body,
    );
    return VoicePluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  Future<VoicePluginInfo> uploadVoicePlugin({
    required String filename,
    required List<int> bytes,
  }) async {
    final json = await _requestMultipart(
      '/api/voice/plugins/upload',
      fileField: 'file',
      filename: filename,
      bytes: bytes,
      timeout: const Duration(minutes: 2),
    );
    return VoicePluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  Future<VoicePluginInfo> toggleVoicePlugin(String id, bool enabled) async {
    final json = await _requestMap(
      'POST',
      '/api/voice/plugins/toggle',
      body: {'id': id, 'enabled': enabled},
    );
    return VoicePluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  Future<VoicePluginUpdateCheck> checkVoicePluginUpdate(String id) async {
    final json = await _requestMap(
      'POST',
      '/api/voice/plugins/check-update',
      body: {'id': id},
      timeout: const Duration(seconds: 45),
    );
    return VoicePluginUpdateCheck.fromJson(json);
  }

  Future<VoicePluginInfo> upgradeVoicePlugin(String id) async {
    final json = await _requestMap(
      'POST',
      '/api/voice/plugins/upgrade',
      body: {'id': id},
      timeout: const Duration(seconds: 60),
    );
    return VoicePluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  Future<void> restoreVoiceBuiltin({String? id}) async {
    await _requestMap(
      'POST',
      '/api/voice/plugins/restore-builtin',
      body: <String, dynamic>{if (id != null && id.isNotEmpty) 'id': id},
      timeout: const Duration(seconds: 60),
    );
  }

  Future<VoicePluginInfo> saveVoicePluginVariables(
    String id,
    Map<String, String> variables,
  ) async {
    final json = await _requestMap(
      'POST',
      '/api/voice/plugins/variables',
      body: {'id': id, 'variables': variables},
    );
    return VoicePluginInfo.fromJson(asJsonMap(json['plugin']));
  }

  Future<dynamic> runVoicePluginAction(
    String id,
    String action, {
    Map<String, dynamic>? params,
  }) async {
    final json = await _requestMap(
      'POST',
      '/api/voice/plugins/action',
      body: <String, dynamic>{
        'id': id,
        'action': action,
        if (params != null) 'params': params,
      },
      timeout: const Duration(seconds: 65),
    );
    return json['result'];
  }

  Future<void> removeVoicePlugin(String id) async {
    await _requestMap('POST', '/api/voice/plugins/remove', body: {'id': id});
  }

  Future<VoicePluginTestResponse> testVoicePlugin(
    String query, {
    String? id,
  }) async {
    final json = await _requestMap(
      'POST',
      '/api/voice/plugins/test',
      body: <String, dynamic>{
        'query': query.trim(),
        if (id != null && id.isNotEmpty) 'id': id,
      },
      timeout: const Duration(minutes: 6),
    );
    return VoicePluginTestResponse.fromJson(json);
  }

  Future<VoicePluginSharedConfig> voicePluginShared() async {
    final json = await _requestMap('GET', '/api/voice/plugins/shared');
    return VoicePluginSharedConfig.fromJson(json);
  }

  Future<VoicePluginSharedConfig> saveVoicePluginShared(
    Map<String, dynamic> payload,
  ) async {
    final json = await _requestMap(
      'POST',
      '/api/voice/plugins/shared/save',
      body: payload,
    );
    return VoicePluginSharedConfig.fromJson(json);
  }

  // --- System update / changelog -------------------------------------------

  Future<UpdateCheckResponse> checkUpdate() async {
    final json = await _requestMap(
      'GET',
      '/api/system/update/check',
      timeout: const Duration(seconds: 45),
    );
    return UpdateCheckResponse.fromJson(json);
  }

  Future<UpdateStatusResponse> applyUpdate() async {
    final json = await _requestMap(
      'POST',
      '/api/system/update/apply',
      timeout: const Duration(seconds: 45),
    );
    return UpdateStatusResponse.fromJson(json);
  }

  Future<UpdateStatusResponse> updateStatus() async {
    final json = await _requestMap(
      'GET',
      '/api/system/update/status',
      timeout: const Duration(seconds: 15),
    );
    return UpdateStatusResponse.fromJson(json);
  }

  Future<UpdateStatusResponse> uploadUpdate({
    required String filename,
    required List<int> bytes,
    String? assetName,
    String? version,
    String? sha256,
    int? size,
  }) async {
    final fields = <String, String>{
      if (assetName != null && assetName.isNotEmpty) 'asset_name': assetName,
      if (version != null && version.isNotEmpty) 'version': version,
      if (sha256 != null && sha256.isNotEmpty) 'sha256': sha256,
      if (size != null && size > 0) 'size': '$size',
    };
    final json = await _requestMultipart(
      '/api/system/update/upload',
      fileField: 'file',
      filename: filename,
      bytes: bytes,
      fields: fields,
      timeout: const Duration(minutes: 15),
    );
    return UpdateStatusResponse.fromJson(json);
  }

  Future<ChangelogResponse> systemChangelog() async {
    final json = await _requestMap('GET', '/api/system/changelog');
    return ChangelogResponse.fromJson(json);
  }

  Future<HealthInfo> healthInfo() async {
    final json = await _requestMap(
      'GET',
      '/api/health',
      timeout: const Duration(seconds: 6),
    );
    return HealthInfo.fromJson(json);
  }
}
