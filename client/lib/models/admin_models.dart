import 'models.dart';

class SettingsEnvelope {
  const SettingsEnvelope({
    required this.settings,
    required this.system,
    this.bound,
  });

  final Settings settings;
  final SystemInfo system;
  final bool? bound;

  factory SettingsEnvelope.fromJson(Map<String, dynamic> json) {
    return SettingsEnvelope(
      settings: Settings.fromJson(asJsonMap(json['settings'])),
      system: SystemInfo.fromJson(asJsonMap(json['system'])),
      bound: json.containsKey('bound') ? asBool(json['bound']) : null,
    );
  }
}

class PluginsResponse {
  const PluginsResponse({required this.plugins, required this.listUrl});

  final List<PluginInfo> plugins;
  final String listUrl;

  factory PluginsResponse.fromJson(Map<String, dynamic> json) {
    return PluginsResponse(
      plugins: asJsonList(json['plugins'])
          .map((item) => PluginInfo.fromJson(asJsonMap(item)))
          .toList(growable: false),
      listUrl: asString(json['list_url']),
    );
  }
}

class PluginStoreItem {
  const PluginStoreItem({
    required this.name,
    required this.url,
    this.version = '',
    this.installed = false,
    this.pluginId = '',
  });

  final String name;
  final String url;
  final String version;
  final bool installed;
  final String pluginId;

  factory PluginStoreItem.fromJson(Map<String, dynamic> json) {
    return PluginStoreItem(
      name: asString(json['name'], '未命名插件'),
      url: asString(json['url']),
      version: asString(json['version']),
      installed: asBool(json['installed']),
      pluginId: asString(json['plugin_id']),
    );
  }
}

class PluginStoreResponse {
  const PluginStoreResponse({required this.url, required this.plugins});

  final String url;
  final List<PluginStoreItem> plugins;

  factory PluginStoreResponse.fromJson(Map<String, dynamic> json) {
    return PluginStoreResponse(
      url: asString(json['url']),
      plugins: asJsonList(json['plugins'])
          .map((item) => PluginStoreItem.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }
}

class AuthSessionInfo {
  const AuthSessionInfo({
    required this.id,
    required this.current,
    this.createdAt = '',
    this.lastSeenAt = '',
    this.expiresAt = '',
    this.ip = '',
    this.userAgent = '',
  });

  final String id;
  final bool current;
  final String createdAt;
  final String lastSeenAt;
  final String expiresAt;
  final String ip;
  final String userAgent;

  factory AuthSessionInfo.fromJson(Map<String, dynamic> json) {
    return AuthSessionInfo(
      id: asString(json['id']),
      current: asBool(json['current']),
      createdAt: asString(json['created_at']),
      lastSeenAt: asString(json['last_seen_at']),
      expiresAt: asString(json['expires_at']),
      ip: asString(json['ip']),
      userAgent: asString(json['user_agent']),
    );
  }
}

class AuthSessionsResponse {
  const AuthSessionsResponse({required this.sessions});

  final List<AuthSessionInfo> sessions;

  factory AuthSessionsResponse.fromJson(Map<String, dynamic> json) {
    return AuthSessionsResponse(
      sessions: asJsonList(json['sessions'])
          .map((item) => AuthSessionInfo.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }
}

class QrStartResponse {
  const QrStartResponse({
    required this.id,
    required this.qrUrl,
    required this.expiresIn,
  });

  final String id;
  final String qrUrl;
  final int expiresIn;

  factory QrStartResponse.fromJson(Map<String, dynamic> json) {
    return QrStartResponse(
      id: asString(json['id']),
      qrUrl: asString(json['qr_url']),
      expiresIn: asInt(json['expires_in'], 120),
    );
  }
}

class QrStatusResponse {
  const QrStatusResponse({required this.status, this.message = ''});

  final String status;
  final String message;

  bool get isPending => status == 'pending';
  bool get isAuthenticated => status == 'authenticated';
  bool get isExpired => status == 'expired';
  bool get isError => status == 'error';

  factory QrStatusResponse.fromJson(Map<String, dynamic> json) {
    return QrStatusResponse(
      status: asString(json['status'], 'pending'),
      message: asString(json['message']),
    );
  }
}

class OnboardingDismissResponse {
  const OnboardingDismissResponse({
    required this.ok,
    required this.bindingPromptSeen,
  });

  final bool ok;
  final bool bindingPromptSeen;

  factory OnboardingDismissResponse.fromJson(Map<String, dynamic> json) {
    return OnboardingDismissResponse(
      ok: asBool(json['ok'], true),
      bindingPromptSeen: asBool(json['binding_prompt_seen'], true),
    );
  }
}

class AuditLogQuery {
  const AuditLogQuery({
    this.type = '',
    this.status = '',
    this.from = '',
    this.to = '',
    this.q = '',
    this.limit = 50,
    this.offset = 0,
  });

  final String type;
  final String status;
  final String from;
  final String to;
  final String q;
  final int limit;
  final int offset;

  AuditLogQuery copyWith({
    String? type,
    String? status,
    String? from,
    String? to,
    String? q,
    int? limit,
    int? offset,
    bool clearKeyword = false,
  }) {
    return AuditLogQuery(
      type: type ?? this.type,
      status: status ?? this.status,
      from: from ?? this.from,
      to: to ?? this.to,
      q: clearKeyword ? '' : (q ?? this.q),
      limit: limit ?? this.limit,
      offset: offset ?? this.offset,
    );
  }

  Map<String, String?> toQueryParameters() {
    return <String, String?>{
      if (type.isNotEmpty) 'type': type,
      if (status.isNotEmpty) 'status': status,
      if (from.isNotEmpty) 'from': from,
      if (to.isNotEmpty) 'to': to,
      if (q.trim().isNotEmpty) 'q': q.trim(),
      'limit': '$limit',
      'offset': '$offset',
    };
  }

  Map<String, String?> exportQueryParameters() {
    return <String, String?>{
      if (type.isNotEmpty) 'type': type,
      if (status.isNotEmpty) 'status': status,
      if (from.isNotEmpty) 'from': from,
      if (to.isNotEmpty) 'to': to,
      if (q.trim().isNotEmpty) 'q': q.trim(),
    };
  }

  bool get hasFilters =>
      type.isNotEmpty ||
      status.isNotEmpty ||
      from.isNotEmpty ||
      to.isNotEmpty ||
      q.trim().isNotEmpty;
}

class AuditLogEntry {
  const AuditLogEntry({
    required this.id,
    required this.time,
    required this.type,
    required this.action,
    required this.status,
    required this.message,
    this.actor = '',
    this.ip = '',
    this.archiveId = '',
    this.meta,
  });

  final String id;
  final String time;
  final String type;
  final String action;
  final String status;
  final String message;
  final String actor;
  final String ip;
  final String archiveId;
  final Map<String, dynamic>? meta;

  factory AuditLogEntry.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['meta'];
    return AuditLogEntry(
      id: asString(json['id']),
      time: asString(json['time']),
      type: asString(json['type']),
      action: asString(json['action']),
      status: asString(json['status']),
      message: asString(json['message']),
      actor: asString(json['actor']),
      ip: asString(json['ip']),
      archiveId: asString(json['archive_id']),
      meta: rawMeta is Map && rawMeta.isNotEmpty ? asJsonMap(rawMeta) : null,
    );
  }

  String get typeLabel {
    switch (type) {
      case 'auth':
        return '登录 / 账号';
      case 'playback':
        return '音乐播放';
      case 'voice':
        return '语音指令';
      case 'settings':
        return '系统设置';
      case 'plugin':
        return '插件管理';
      case 'system':
        return '系统操作';
      default:
        return type.isEmpty ? '系统' : type;
    }
  }

  String get statusLabel {
    switch (status) {
      case 'success':
        return '成功';
      case 'failure':
        return '失败';
      case 'info':
        return '提示';
      case 'unmatched':
        return '未匹配';
      default:
        return status.isEmpty ? '未知' : status;
    }
  }
}

class AuditLogResponse {
  const AuditLogResponse({
    required this.entries,
    required this.total,
    required this.limit,
    required this.offset,
  });

  final List<AuditLogEntry> entries;
  final int total;
  final int limit;
  final int offset;

  factory AuditLogResponse.fromJson(Map<String, dynamic> json) {
    return AuditLogResponse(
      entries: asJsonList(json['entries'])
          .map((item) => AuditLogEntry.fromJson(asJsonMap(item)))
          .toList(growable: false),
      total: asInt(json['total']),
      limit: asInt(json['limit'], 50),
      offset: asInt(json['offset']),
    );
  }
}

class AuditArchiveInfo {
  const AuditArchiveInfo({
    required this.id,
    required this.createdAt,
    required this.entryCount,
    required this.sizeBytes,
    this.fileName = '',
    this.firstEntryAt = '',
    this.lastEntryAt = '',
    this.trigger = '',
  });

  final String id;
  final String fileName;
  final String createdAt;
  final int entryCount;
  final String firstEntryAt;
  final String lastEntryAt;
  final int sizeBytes;
  final String trigger;

  String get triggerLabel {
    switch (trigger) {
      case 'auto':
        return '定时归档';
      case 'manual':
        return '手动归档';
      default:
        return trigger.isEmpty ? '归档' : trigger;
    }
  }

  factory AuditArchiveInfo.fromJson(Map<String, dynamic> json) {
    return AuditArchiveInfo(
      id: asString(json['id']),
      fileName: asString(json['file_name']),
      createdAt: asString(json['created_at']),
      entryCount: asInt(json['entry_count']),
      firstEntryAt: asString(json['first_entry_at']),
      lastEntryAt: asString(json['last_entry_at']),
      sizeBytes: asInt(json['size_bytes']),
      trigger: asString(json['trigger']),
    );
  }
}

class AuditArchiveListResponse {
  const AuditArchiveListResponse({required this.archives});

  final List<AuditArchiveInfo> archives;

  factory AuditArchiveListResponse.fromJson(Map<String, dynamic> json) {
    return AuditArchiveListResponse(
      archives: asJsonList(json['archives'])
          .map((item) => AuditArchiveInfo.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }
}

class AuditArchiveQueryResponse {
  const AuditArchiveQueryResponse({
    required this.entries,
    required this.total,
    required this.limit,
    required this.offset,
  });

  final List<AuditLogEntry> entries;
  final int total;
  final int limit;
  final int offset;

  factory AuditArchiveQueryResponse.fromJson(Map<String, dynamic> json) {
    return AuditArchiveQueryResponse(
      entries: asJsonList(json['entries'])
          .map((item) => AuditLogEntry.fromJson(asJsonMap(item)))
          .toList(growable: false),
      total: asInt(json['total']),
      limit: asInt(json['limit'], 50),
      offset: asInt(json['offset']),
    );
  }
}

class AuditArchiveCreateResponse {
  const AuditArchiveCreateResponse({
    required this.ok,
    required this.archived,
    required this.archive,
  });

  final bool ok;
  final int archived;
  final AuditArchiveInfo archive;

  factory AuditArchiveCreateResponse.fromJson(Map<String, dynamic> json) {
    return AuditArchiveCreateResponse(
      ok: asBool(json['ok'], true),
      archived: asInt(json['archived']),
      archive: AuditArchiveInfo.fromJson(asJsonMap(json['archive'])),
    );
  }
}

class RawLogLinkResponse {
  const RawLogLinkResponse({
    required this.action,
    required this.url,
    required this.expiresAt,
    required this.ttlSeconds,
  });

  final String action;
  final String url;
  final String expiresAt;
  final int ttlSeconds;

  factory RawLogLinkResponse.fromJson(Map<String, dynamic> json) {
    return RawLogLinkResponse(
      action: asString(json['action']),
      url: asString(json['url']),
      expiresAt: asString(json['expires_at']),
      ttlSeconds: asInt(json['ttl_seconds'], 900),
    );
  }
}

class RawLogContent {
  const RawLogContent({required this.link, required this.text});

  final RawLogLinkResponse link;
  final String text;
}

class VoicePluginCommandInfo {
  const VoicePluginCommandInfo({
    required this.id,
    this.description = '',
    this.match = '',
    this.examples = const <String>[],
  });

  final String id;
  final String description;
  final String match;
  final List<String> examples;

  factory VoicePluginCommandInfo.fromJson(Map<String, dynamic> json) {
    return VoicePluginCommandInfo(
      id: asString(json['id']),
      description: asString(json['description']),
      match: asString(json['match']),
      examples: asJsonList(
        json['examples'],
      ).map((item) => item.toString()).toList(growable: false),
    );
  }
}

class VoicePluginHelpSection {
  const VoicePluginHelpSection({
    this.title = '',
    this.items = const <String>[],
  });

  final String title;
  final List<String> items;

  factory VoicePluginHelpSection.fromJson(Map<String, dynamic> json) {
    return VoicePluginHelpSection(
      title: asString(json['title']),
      items: asJsonList(
        json['items'],
      ).map((item) => item.toString()).toList(growable: false),
    );
  }
}

class VoicePluginHelp {
  const VoicePluginHelp({
    this.intro = '',
    this.sections = const <VoicePluginHelpSection>[],
  });

  final String intro;
  final List<VoicePluginHelpSection> sections;

  factory VoicePluginHelp.fromJson(Map<String, dynamic> json) {
    return VoicePluginHelp(
      intro: asString(json['intro']),
      sections: asJsonList(json['sections'])
          .map((item) => VoicePluginHelpSection.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }
}

class VoicePluginInfo {
  const VoicePluginInfo({
    required this.id,
    required this.name,
    this.version = '',
    this.author = '',
    this.description = '',
    this.help,
    this.fileName = '',
    this.enabled = true,
    this.commands = const <VoicePluginCommandInfo>[],
    this.variables = const <PluginVariable>[],
    this.variableValues = const <String, String>{},
    this.configActions = const <String>[],
    this.script = '',
    this.error = '',
    this.installedAt = '',
    this.updatedAt = '',
    this.builtin = false,
    this.builtinVersion = '',
    this.latestVersion = '',
    this.updateAvailable = false,
    this.updateCheckUrl = '',
  });

  final String id;
  final String name;
  final String version;
  final String author;
  final String description;
  final VoicePluginHelp? help;
  final String fileName;
  final bool enabled;
  final List<VoicePluginCommandInfo> commands;
  final List<PluginVariable> variables;
  final Map<String, String> variableValues;
  final List<String> configActions;
  final String script;
  final String error;
  final String installedAt;
  final String updatedAt;
  final bool builtin;
  final String builtinVersion;
  final String latestVersion;
  final bool updateAvailable;
  final String updateCheckUrl;

  bool get supportsListDevices => configActions.contains('list_devices');
  bool get hasConfig => variables.isNotEmpty || configActions.isNotEmpty;

  factory VoicePluginInfo.fromJson(Map<String, dynamic> json) {
    final rawValues = asJsonMap(json['variable_values']);
    final rawHelp = json['help'];
    return VoicePluginInfo(
      id: asString(json['id']),
      name: asString(json['name'], '语音插件'),
      version: asString(json['version']),
      author: asString(json['author']),
      description: asString(json['description']),
      help: rawHelp is Map && rawHelp.isNotEmpty
          ? VoicePluginHelp.fromJson(asJsonMap(rawHelp))
          : null,
      fileName: asString(json['file_name']),
      enabled: asBool(json['enabled'], true),
      commands: asJsonList(json['commands'])
          .map((item) => VoicePluginCommandInfo.fromJson(asJsonMap(item)))
          .toList(growable: false),
      variables: asJsonList(json['variables'])
          .map((item) => PluginVariable.fromJson(asJsonMap(item)))
          .toList(growable: false),
      variableValues: <String, String>{
        for (final entry in rawValues.entries)
          entry.key: entry.value?.toString() ?? '',
      },
      configActions: asJsonList(
        json['config_actions'],
      ).map((item) => item.toString()).toList(growable: false),
      script: asString(json['script']),
      error: asString(json['error']),
      installedAt: asString(json['installed_at']),
      updatedAt: asString(json['updated_at']),
      builtin: asBool(json['builtin']),
      builtinVersion: asString(json['builtin_version']),
      latestVersion: asString(json['latest_version']),
      updateAvailable: asBool(json['update_available']),
      updateCheckUrl: asString(json['update_check_url']),
    );
  }
}

class VoicePluginMissingBuiltin {
  const VoicePluginMissingBuiltin({
    required this.id,
    required this.name,
    this.version = '',
    this.description = '',
    this.fileName = '',
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final String fileName;

  factory VoicePluginMissingBuiltin.fromJson(Map<String, dynamic> json) {
    return VoicePluginMissingBuiltin(
      id: asString(json['id']),
      name: asString(json['name'], '内置语音插件'),
      version: asString(json['version']),
      description: asString(json['description']),
      fileName: asString(json['file_name']),
    );
  }
}

class VoicePluginsResponse {
  const VoicePluginsResponse({
    required this.plugins,
    this.missingBuiltins = const <VoicePluginMissingBuiltin>[],
  });

  final List<VoicePluginInfo> plugins;
  final List<VoicePluginMissingBuiltin> missingBuiltins;

  factory VoicePluginsResponse.fromJson(Map<String, dynamic> json) {
    return VoicePluginsResponse(
      plugins: asJsonList(json['plugins'])
          .map((item) => VoicePluginInfo.fromJson(asJsonMap(item)))
          .toList(growable: false),
      missingBuiltins: asJsonList(json['missing_builtins'])
          .map((item) => VoicePluginMissingBuiltin.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }
}

class VoicePluginUpdateCheck {
  const VoicePluginUpdateCheck({
    required this.pluginId,
    this.currentVersion = '',
    this.latestVersion = '',
    this.updateAvailable = false,
    this.builtin = false,
    this.updateCheckUrl = '',
    this.notes = '',
  });

  final String pluginId;
  final String currentVersion;
  final String latestVersion;
  final bool updateAvailable;
  final bool builtin;
  final String updateCheckUrl;
  final String notes;

  factory VoicePluginUpdateCheck.fromJson(Map<String, dynamic> json) {
    return VoicePluginUpdateCheck(
      pluginId: asString(json['plugin_id']),
      currentVersion: asString(json['current_version']),
      latestVersion: asString(json['latest_version']),
      updateAvailable: asBool(json['update_available']),
      builtin: asBool(json['builtin']),
      updateCheckUrl: asString(json['update_check_url']),
      notes: asString(json['notes']),
    );
  }
}

class VoicePluginTestResponse {
  const VoicePluginTestResponse({
    required this.matched,
    this.pluginId = '',
    this.pluginName = '',
    this.commandId = '',
    this.result = '',
    this.error = '',
    this.hint = '',
  });

  final bool matched;
  final String pluginId;
  final String pluginName;
  final String commandId;
  final String result;
  final String error;
  final String hint;

  factory VoicePluginTestResponse.fromJson(Map<String, dynamic> json) {
    return VoicePluginTestResponse(
      matched: asBool(json['matched']),
      pluginId: asString(json['plugin_id']),
      pluginName: asString(json['plugin_name']),
      commandId: asString(json['command_id']),
      result: asString(json['result']),
      error: asString(json['error']),
      hint: asString(json['hint']),
    );
  }
}

class VoicePluginSharedDevice {
  const VoicePluginSharedDevice({
    required this.pluginId,
    required this.entityId,
    this.pluginName = '',
    this.name = '',
    this.target = '',
    this.domain = '',
  });

  final String pluginId;
  final String pluginName;
  final String entityId;
  final String name;
  final String target;
  final String domain;

  factory VoicePluginSharedDevice.fromJson(Map<String, dynamic> json) {
    return VoicePluginSharedDevice(
      pluginId: asString(json['plugin_id']),
      pluginName: asString(json['plugin_name']),
      entityId: asString(json['entity_id']),
      name: asString(json['name']),
      target: asString(json['target']),
      domain: asString(json['domain']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'plugin_id': pluginId,
    if (pluginName.isNotEmpty) 'plugin_name': pluginName,
    'entity_id': entityId,
    if (name.isNotEmpty) 'name': name,
    if (target.isNotEmpty) 'target': target,
    if (domain.isNotEmpty) 'domain': domain,
  };
}

class VoicePluginSharedGroup {
  const VoicePluginSharedGroup({required this.name, required this.devices});

  final String name;
  final List<VoicePluginSharedDevice> devices;

  factory VoicePluginSharedGroup.fromJson(Map<String, dynamic> json) {
    return VoicePluginSharedGroup(
      name: asString(json['name']),
      devices: asJsonList(json['devices'])
          .map((item) => VoicePluginSharedDevice.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'devices': devices.map((device) => device.toJson()).toList(growable: false),
  };
}

class VoicePluginSharedSceneCondition {
  const VoicePluginSharedSceneCondition({
    this.type = '',
    this.start = '',
    this.end = '',
  });

  final String type;
  final String start;
  final String end;

  factory VoicePluginSharedSceneCondition.fromJson(Map<String, dynamic> json) {
    return VoicePluginSharedSceneCondition(
      type: asString(json['type']),
      start: asString(json['start']),
      end: asString(json['end']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': type,
    if (start.isNotEmpty) 'start': start,
    if (end.isNotEmpty) 'end': end,
  };
}

class VoicePluginSharedSceneStep {
  const VoicePluginSharedSceneStep({required this.command, this.condition});

  final String command;
  final VoicePluginSharedSceneCondition? condition;

  factory VoicePluginSharedSceneStep.fromJson(Map<String, dynamic> json) {
    final rawCondition = json['condition'];
    return VoicePluginSharedSceneStep(
      command: asString(json['command']),
      condition: rawCondition is Map && rawCondition.isNotEmpty
          ? VoicePluginSharedSceneCondition.fromJson(asJsonMap(rawCondition))
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'command': command,
    if (condition != null) 'condition': condition!.toJson(),
  };
}

class VoicePluginSharedScene {
  const VoicePluginSharedScene({
    required this.name,
    this.aliases = const <String>[],
    this.steps = const <VoicePluginSharedSceneStep>[],
    this.exitSteps = const <VoicePluginSharedSceneStep>[],
  });

  final String name;
  final List<String> aliases;
  final List<VoicePluginSharedSceneStep> steps;
  final List<VoicePluginSharedSceneStep> exitSteps;

  factory VoicePluginSharedScene.fromJson(Map<String, dynamic> json) {
    return VoicePluginSharedScene(
      name: asString(json['name']),
      aliases: asJsonList(
        json['aliases'],
      ).map((item) => item.toString()).toList(growable: false),
      steps: asJsonList(json['steps'])
          .map((item) => VoicePluginSharedSceneStep.fromJson(asJsonMap(item)))
          .toList(growable: false),
      exitSteps: asJsonList(json['exit_steps'])
          .map((item) => VoicePluginSharedSceneStep.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    if (aliases.isNotEmpty) 'aliases': aliases,
    'steps': steps.map((step) => step.toJson()).toList(growable: false),
    if (exitSteps.isNotEmpty)
      'exit_steps': exitSteps
          .map((step) => step.toJson())
          .toList(growable: false),
  };
}

class VoicePluginSharedConfig {
  const VoicePluginSharedConfig({
    this.groups = const <VoicePluginSharedGroup>[],
    this.scenes = const <VoicePluginSharedScene>[],
    this.raw = const <String, dynamic>{},
  });

  final List<VoicePluginSharedGroup> groups;
  final List<VoicePluginSharedScene> scenes;
  final Map<String, dynamic> raw;

  factory VoicePluginSharedConfig.fromJson(Map<String, dynamic> json) {
    return VoicePluginSharedConfig(
      groups: asJsonList(json['groups'])
          .map((item) => VoicePluginSharedGroup.fromJson(asJsonMap(item)))
          .toList(growable: false),
      scenes: asJsonList(json['scenes'])
          .map((item) => VoicePluginSharedScene.fromJson(asJsonMap(item)))
          .toList(growable: false),
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'groups': groups.map((group) => group.toJson()).toList(growable: false),
    'scenes': scenes.map((scene) => scene.toJson()).toList(growable: false),
  };
}

class VoicePluginDevice {
  const VoicePluginDevice({
    required this.entityId,
    required this.name,
    this.domain = '',
    this.state = '',
    this.controllable = true,
  });

  final String entityId;
  final String name;
  final String domain;
  final String state;
  final bool controllable;

  factory VoicePluginDevice.fromJson(Map<String, dynamic> json) {
    return VoicePluginDevice(
      entityId: asString(json['entity_id']),
      name: asString(json['name'], '未命名设备'),
      domain: asString(json['domain']),
      state: asString(json['state']),
      controllable: asBool(json['controllable'], true),
    );
  }
}

class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.url,
    this.size = 0,
    this.sha256 = '',
  });

  final String name;
  final String url;
  final int size;
  final String sha256;

  factory UpdateAsset.fromJson(Map<String, dynamic> json) {
    return UpdateAsset(
      name: asString(json['name']),
      url: asString(json['url']),
      size: asInt(json['size']),
      sha256: asString(json['sha256']),
    );
  }
}

class UpdateRelease {
  const UpdateRelease({
    required this.version,
    this.tagName = '',
    this.name = '',
    this.notes = '',
    this.pageUrl = '',
    this.publishedAt = '',
    this.assets = const <UpdateAsset>[],
  });

  final String version;
  final String tagName;
  final String name;
  final String notes;
  final String pageUrl;
  final String publishedAt;
  final List<UpdateAsset> assets;

  factory UpdateRelease.fromJson(Map<String, dynamic> json) {
    return UpdateRelease(
      version: asString(json['version']),
      tagName: asString(json['tag_name']),
      name: asString(json['name']),
      notes: asString(json['notes']),
      pageUrl: asString(json['page_url']),
      publishedAt: asString(json['published_at']),
      assets: asJsonList(json['assets'])
          .map((item) => UpdateAsset.fromJson(asJsonMap(item)))
          .toList(growable: false),
    );
  }
}

class UpdateCheckResponse {
  const UpdateCheckResponse({
    required this.currentVersion,
    required this.latestVersion,
    required this.updateAvailable,
    required this.release,
    this.currentRelease,
    this.currentNotes = '',
    this.platform = '',
    this.asset,
  });

  final String currentVersion;
  final String latestVersion;
  final bool updateAvailable;
  final UpdateRelease release;
  final UpdateRelease? currentRelease;
  final String currentNotes;
  final String platform;
  final UpdateAsset? asset;

  factory UpdateCheckResponse.fromJson(Map<String, dynamic> json) {
    final rawAsset = json['asset'];
    final rawCurrent = json['current_release'];
    return UpdateCheckResponse(
      currentVersion: asString(json['current_version']),
      latestVersion: asString(json['latest_version']),
      updateAvailable: asBool(json['update_available']),
      release: UpdateRelease.fromJson(asJsonMap(json['release'])),
      currentRelease: rawCurrent is Map && rawCurrent.isNotEmpty
          ? UpdateRelease.fromJson(asJsonMap(rawCurrent))
          : null,
      currentNotes: asString(json['current_notes']),
      platform: asString(json['platform']),
      asset: rawAsset is Map && rawAsset.isNotEmpty
          ? UpdateAsset.fromJson(asJsonMap(rawAsset))
          : null,
    );
  }
}

class UpdateStatusResponse {
  const UpdateStatusResponse({
    required this.state,
    required this.currentVersion,
    this.latestVersion = '',
    this.updateAvailable,
    this.release,
    this.downloaded = 0,
    this.total = 0,
    this.percent = 0,
    this.message = '',
    this.error = '',
    this.updatedAt = '',
  });

  final String state;
  final String currentVersion;
  final String latestVersion;
  final bool? updateAvailable;
  final UpdateRelease? release;
  final int downloaded;
  final int total;
  final double percent;
  final String message;
  final String error;
  final String updatedAt;

  double get effectivePercent {
    if (percent > 0) return percent.clamp(0, 100).toDouble();
    if (total > 0) return (downloaded / total * 100).clamp(0, 100).toDouble();
    return 0;
  }

  factory UpdateStatusResponse.fromJson(Map<String, dynamic> json) {
    final rawRelease = json['release'];
    return UpdateStatusResponse(
      state: asString(json['state'], 'idle'),
      currentVersion: asString(json['current_version']),
      latestVersion: asString(json['latest_version']),
      updateAvailable: json.containsKey('update_available')
          ? asBool(json['update_available'])
          : null,
      release: rawRelease is Map && rawRelease.isNotEmpty
          ? UpdateRelease.fromJson(asJsonMap(rawRelease))
          : null,
      downloaded: asInt(json['downloaded']),
      total: asInt(json['total']),
      percent: asDouble(json['percent']),
      message: asString(json['message']),
      error: asString(json['error']),
      updatedAt: asString(json['updated_at']),
    );
  }
}

class ChangelogResponse {
  const ChangelogResponse({
    required this.found,
    this.content = '',
    this.path = '',
    this.updatedAt = '',
  });

  final bool found;
  final String content;
  final String path;
  final String updatedAt;

  factory ChangelogResponse.fromJson(Map<String, dynamic> json) {
    return ChangelogResponse(
      found: asBool(json['found']),
      content: asString(json['content']),
      path: asString(json['path']),
      updatedAt: asString(json['updated_at']),
    );
  }
}

class HealthInfo {
  const HealthInfo({
    required this.status,
    required this.version,
    this.uptimeSeconds = 0,
  });

  final String status;
  final String version;
  final int uptimeSeconds;

  factory HealthInfo.fromJson(Map<String, dynamic> json) {
    return HealthInfo(
      status: asString(json['status']),
      version: asString(json['version']),
      uptimeSeconds: asInt(json['uptime_seconds']),
    );
  }
}
