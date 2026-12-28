import 'dart:convert';

import '../models/admin_models.dart';
import '../models/models.dart';

class VoiceDeviceGroupDraft {
  VoiceDeviceGroupDraft({required this.name, required this.entityIds});

  String name;
  final List<String> entityIds;
}

class VoiceSceneDraft {
  VoiceSceneDraft({required this.name, required this.steps});

  String name;
  final List<String> steps;
}

typedef VoiceDeviceAliasMap = Map<String, String>;

List<String> normalizeVoiceStringList(dynamic value) {
  final raw = value is String
      ? value.split(RegExp(r'[,，\n]'))
      : (value is List ? value : const <dynamic>[]);
  final seen = <String>{};
  final result = <String>[];
  for (final item in raw) {
    if (item is! String) continue;
    final text = item.trim();
    if (text.isEmpty || !seen.add(text)) continue;
    result.add(text);
  }
  return result;
}

VoiceDeviceAliasMap parseVoiceDeviceAliases(
  String? raw,
  List<VoicePluginDevice> devices,
) {
  final result = <String, String>{};
  final text = (raw ?? '').trim();
  if (text.isEmpty) return result;
  dynamic data;
  try {
    data = jsonDecode(text);
  } catch (_) {
    return result;
  }
  if (data is! Map) return result;
  final ids = devices.map((device) => device.entityId).toSet();
  for (final entry in data.entries) {
    final key = entry.key.toString();
    final value = entry.value;
    if (ids.contains(key)) {
      if (value is String) {
        result[key] = value;
      } else if (value is List && value.isNotEmpty && value.first is String) {
        result[key] = value.first as String;
      }
      continue;
    }
    final targets = value is String
        ? <String>[value]
        : (value is List
              ? value.whereType<String>().toList(growable: false)
              : const <String>[]);
    for (final target in targets) {
      if (ids.contains(target) && !result.containsKey(target)) {
        result[target] = key;
      }
    }
  }
  return result;
}

List<VoiceDeviceGroupDraft> parseVoiceDeviceGroups(String? raw) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return <VoiceDeviceGroupDraft>[];
  dynamic data;
  try {
    data = jsonDecode(text);
  } catch (_) {
    return <VoiceDeviceGroupDraft>[];
  }
  if (data is! Map && data is! List) return <VoiceDeviceGroupDraft>[];
  final groups = <VoiceDeviceGroupDraft>[];

  void pushGroup(dynamic name, dynamic members) {
    final groupName = name is String ? name.trim() : '';
    if (groupName.isEmpty) return;
    final ids = normalizeVoiceGroupMembers(members);
    if (ids.isEmpty) return;
    final index = groups.indexWhere((group) => group.name == groupName);
    final draft = VoiceDeviceGroupDraft(name: groupName, entityIds: ids);
    if (index >= 0) {
      groups[index] = draft;
    } else {
      groups.add(draft);
    }
  }

  if (data is List) {
    for (final item in data) {
      if (item is! Map) continue;
      pushGroup(
        item['name'] ?? item['group'] ?? item['title'],
        item['entities'] ??
            item['members'] ??
            item['devices'] ??
            item['targets'],
      );
    }
    return groups;
  }
  for (final entry in (data as Map).entries) {
    pushGroup(entry.key, entry.value);
  }
  return groups;
}

List<String> normalizeVoiceGroupMembers(dynamic value) {
  return normalizeVoiceStringList(value);
}

String serializeVoiceDeviceGroups(List<VoiceDeviceGroupDraft> groups) {
  final map = <String, List<String>>{};
  for (final group in groups) {
    final name = group.name.trim();
    if (name.isEmpty) continue;
    final ids = normalizeVoiceGroupMembers(group.entityIds);
    if (ids.isEmpty) continue;
    map[name] = ids;
  }
  return jsonEncode(map);
}

List<String> normalizeVoiceSceneSteps(dynamic value) {
  return normalizeVoiceStringList(value);
}

List<VoiceSceneDraft> parseVoiceScenes(String? raw) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return <VoiceSceneDraft>[];
  dynamic data;
  try {
    data = jsonDecode(text);
  } catch (_) {
    return <VoiceSceneDraft>[];
  }
  if (data is! Map && data is! List) return <VoiceSceneDraft>[];
  final scenes = <VoiceSceneDraft>[];

  void pushScene(dynamic name, dynamic steps) {
    final sceneName = name is String ? name.trim() : '';
    if (sceneName.isEmpty) return;
    final normalized = normalizeVoiceStringList(steps);
    if (normalized.isEmpty) return;
    final index = scenes.indexWhere((scene) => scene.name == sceneName);
    final draft = VoiceSceneDraft(name: sceneName, steps: normalized);
    if (index >= 0) {
      scenes[index] = draft;
    } else {
      scenes.add(draft);
    }
  }

  if (data is List) {
    for (final item in data) {
      if (item is! Map) continue;
      pushScene(
        item['name'] ?? item['scene'] ?? item['title'],
        item['steps'] ?? item['commands'] ?? item['actions'],
      );
    }
    return scenes;
  }
  for (final entry in (data as Map).entries) {
    pushScene(entry.key, entry.value);
  }
  return scenes;
}

String serializeVoiceScenes(List<VoiceSceneDraft> scenes) {
  final map = <String, List<String>>{};
  for (final scene in scenes) {
    final name = scene.name.trim();
    if (name.isEmpty) continue;
    final steps = normalizeVoiceStringList(scene.steps);
    if (steps.isEmpty) continue;
    map[name] = steps;
  }
  return jsonEncode(map);
}

String parseVoiceDeviceAccessMode(String? raw) {
  final value = (raw ?? '').trim().toLowerCase();
  if (value == 'whitelist' || value == 'allowlist' || value == 'allow') {
    return 'whitelist';
  }
  if (value == 'blacklist' || value == 'denylist' || value == 'deny') {
    return 'blacklist';
  }
  return 'all';
}

List<String> parseVoiceDeviceAccessList(String? raw) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return const <String>[];
  dynamic decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    decoded = null;
  }
  return normalizeVoiceStringList(
    decoded is List ? decoded : text.split(RegExp(r'[,，、\n]')),
  );
}

List<String> parseSharedSceneAliases(String raw) {
  return normalizeVoiceStringList(raw.split(RegExp(r'[,，、\n]')));
}

String normalizeVoiceSharedName(String value) {
  return value.trim().toLowerCase().replaceAll(
    RegExp(r'''[\s\u3000_\-,，。.、;；:：'"“”‘’()（）\[\]【】的·•－]'''),
    '',
  );
}

bool isValidClockTime(String value) {
  return normalizeClockTimeInput(value) != null;
}

String? normalizeClockTimeInput(String value) {
  final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(value.trim());
  if (match == null) return null;
  final hour = int.tryParse(match.group(1) ?? '');
  final minute = int.tryParse(match.group(2) ?? '');
  if (hour == null || minute == null) return null;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
  return formatClockTime(hour, minute);
}

bool isValidTimeRange(String start, String end) {
  final normalizedStart = normalizeClockTimeInput(start);
  final normalizedEnd = normalizeClockTimeInput(end);
  if (normalizedStart == null || normalizedEnd == null) return false;
  return normalizedStart != normalizedEnd;
}

bool isOvernightClockRange(String start, String end) {
  final normalizedStart = normalizeClockTimeInput(start);
  final normalizedEnd = normalizeClockTimeInput(end);
  if (normalizedStart == null || normalizedEnd == null) return false;
  return normalizedStart.compareTo(normalizedEnd) > 0;
}

String formatClockTime(int hour, int minute) {
  return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

const Set<String> kVoiceAccessControlPluginIds = <String>{
  'builtin-home-assistant',
  'builtin-nexhome',
  'builtin-mijia',
};

bool voicePluginHasAccessControl(VoicePluginInfo plugin) {
  return kVoiceAccessControlPluginIds.contains(plugin.id);
}

bool isNexhomeVoicePlugin(VoicePluginInfo plugin) {
  final id = plugin.id.toLowerCase();
  final name = plugin.name.toLowerCase();
  return id.contains('nexhome') || name.contains('nexhome');
}

String voicePluginVendorName(VoicePluginInfo plugin) {
  if (isNexhomeVoicePlugin(plugin)) return 'NEXHOME';
  return 'Home Assistant';
}

String sharedVoiceDeviceKey(String pluginId, String entityId) {
  return '$pluginId\u0000$entityId';
}

List<String> normalizeVoiceSharedSceneAliases(dynamic raw) {
  final items = raw is String
      ? raw.split(RegExp(r'[,，、\n]'))
      : (raw is List ? raw : const <dynamic>[]);
  final seen = <String>{};
  final aliases = <String>[];
  for (final item in items) {
    if (item is! String) continue;
    final alias = item.trim();
    if (alias.isEmpty || alias.length > 120) continue;
    final key = normalizeVoiceSharedName(alias);
    if (key.isEmpty || !seen.add(key)) continue;
    aliases.add(alias);
    if (aliases.length >= 20) break;
  }
  return aliases;
}

/// Validates alias input against the scene name and other scenes, mirroring
/// the web `collectVoiceSharedSceneAliases` rules.
({List<String> aliases, String? error}) collectVoiceSharedSceneAliases(
  String sceneName,
  List<String> draftAliases,
  String pendingInput,
  List<VoicePluginSharedScene> otherScenes,
) {
  final raw = <String>[...draftAliases];
  final trimmedPending = pendingInput.trim();
  if (trimmedPending.isNotEmpty) {
    raw.addAll(trimmedPending.split(RegExp(r'[,，、\n]')));
  }
  final nameKey = normalizeVoiceSharedName(sceneName);
  final seen = <String>{};
  final aliases = <String>[];
  for (final value in raw) {
    final alias = value.trim();
    if (alias.isEmpty) continue;
    if (alias.length > 120) {
      return (aliases: const <String>[], error: '别名过长（最多 120 个字符）：$alias');
    }
    final key = normalizeVoiceSharedName(alias);
    if (key.isEmpty) {
      return (aliases: const <String>[], error: '别名无效：$alias');
    }
    if (nameKey.isNotEmpty && key == nameKey) {
      return (aliases: const <String>[], error: '别名不能与情景模式名称相同');
    }
    if (!seen.add(key)) {
      return (aliases: const <String>[], error: '别名重复：$alias');
    }
    VoicePluginSharedScene? conflict;
    for (final scene in otherScenes) {
      if (normalizeVoiceSharedName(scene.name) == key ||
          scene.aliases.any((item) => normalizeVoiceSharedName(item) == key)) {
        conflict = scene;
        break;
      }
    }
    if (conflict != null) {
      return (
        aliases: const <String>[],
        error: '别名「$alias」与情景模式「${conflict.name}」的名称或别名重复',
      );
    }
    if (aliases.length >= 20) {
      return (aliases: const <String>[], error: '每个情景模式最多添加 20 个别名');
    }
    aliases.add(alias);
  }
  return (aliases: aliases, error: null);
}

/// Normalizes shared scene steps, keeping only valid time_range conditions.
List<VoicePluginSharedSceneStep> normalizeVoiceSharedSceneSteps(dynamic raw) {
  final items = raw is String
      ? raw.split(RegExp(r'[,，\n]'))
      : (raw is List ? raw : const <dynamic>[]);
  final seen = <String>{};
  final steps = <VoicePluginSharedSceneStep>[];
  for (final item in items) {
    var command = '';
    VoicePluginSharedSceneCondition? condition;
    if (item is String) {
      command = item.trim();
    } else if (item is VoicePluginSharedSceneStep) {
      command = item.command.trim();
      condition = normalizeVoiceSharedSceneCondition(item.condition);
    } else if (item is Map) {
      final map = asJsonMap(item);
      command = (map['command'] ?? '').toString().trim();
      final rawCondition = map['condition'];
      condition = rawCondition is Map
          ? normalizeVoiceSharedSceneCondition(
              VoicePluginSharedSceneCondition.fromJson(asJsonMap(rawCondition)),
            )
          : null;
    }
    if (command.isEmpty) continue;
    final key = condition == null
        ? command
        : '$command\u0000${condition.type}|${condition.start}|${condition.end}';
    if (!seen.add(key)) continue;
    steps.add(
      condition == null
          ? VoicePluginSharedSceneStep(command: command)
          : VoicePluginSharedSceneStep(command: command, condition: condition),
    );
  }
  return steps;
}

VoicePluginSharedSceneCondition? normalizeVoiceSharedSceneCondition(
  VoicePluginSharedSceneCondition? raw,
) {
  if (raw == null) return null;
  if (raw.type.trim().toLowerCase() != 'time_range') return null;
  final start = raw.start.trim();
  final end = raw.end.trim();
  if (start.isEmpty || end.isEmpty) return null;
  return VoicePluginSharedSceneCondition(
    type: 'time_range',
    start: start,
    end: end,
  );
}

/// Validates draft scene steps and appends a pending input step, matching web
/// `collectVoiceSharedSceneDraftSteps`.
({List<VoicePluginSharedSceneStep>? steps, String? error})
collectVoiceSharedSceneDraftSteps(
  List<VoicePluginSharedSceneStep> drafts,
  String pendingInput,
  bool exitActions,
) {
  if (drafts.any((step) => step.command.trim().isEmpty)) {
    return (
      steps: null,
      error: exitActions ? '退出动作步骤不能为空，请填写或移除空白步骤' : '情景模式步骤不能为空，请填写或移除空白步骤',
    );
  }
  final steps = <VoicePluginSharedSceneStep>[];
  for (final step in drafts) {
    final command = step.command.trim();
    final condition = step.condition;
    if (condition != null && condition.type == 'time_range') {
      final start = normalizeClockTimeInput(condition.start);
      final end = normalizeClockTimeInput(condition.end);
      if (start == null || end == null) {
        return (
          steps: null,
          error: exitActions
              ? '请填写退出动作步骤的有效前置条件时间段（HH:MM）'
              : '请填写有效的前置条件时间段（HH:MM）',
        );
      }
      if (start == end) {
        return (
          steps: null,
          error: exitActions ? '退出动作步骤的前置条件开始和结束时间不能相同' : '前置条件的开始和结束时间不能相同',
        );
      }
      steps.add(
        VoicePluginSharedSceneStep(
          command: command,
          condition: VoicePluginSharedSceneCondition(
            type: 'time_range',
            start: start,
            end: end,
          ),
        ),
      );
    } else {
      steps.add(VoicePluginSharedSceneStep(command: command));
    }
  }
  final pending = pendingInput.trim();
  if (pending.isNotEmpty) {
    steps.add(VoicePluginSharedSceneStep(command: pending));
  }
  return (steps: normalizeVoiceSharedSceneSteps(steps), error: null);
}
