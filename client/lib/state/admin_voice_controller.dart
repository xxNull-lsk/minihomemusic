import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/admin_models.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import 'admin_common.dart';
import 'app_controller.dart';

class AdminVoiceController extends ChangeNotifier {
  AdminVoiceController(this.app);

  final AppController app;

  List<VoicePluginInfo> _plugins = const <VoicePluginInfo>[];
  List<VoicePluginMissingBuiltin> _missingBuiltins =
      const <VoicePluginMissingBuiltin>[];
  bool _loaded = false;
  bool _loading = false;
  String? _error;
  int _seq = 0;

  final Map<String, VoicePluginUpdateCheck> _checks =
      <String, VoicePluginUpdateCheck>{};
  final Set<String> _busy = <String>{};

  VoicePluginTestResponse? _lastTest;
  bool _testing = false;
  String? _testError;
  int _testSeq = 0;

  VoicePluginSharedConfig? _shared;
  String _sharedJson = '{\n  "groups": [],\n  "scenes": []\n}';
  bool _sharedLoaded = false;
  bool _sharedLoading = false;
  bool _sharedSaving = false;
  String? _sharedError;
  int _sharedSeq = 0;

  final Map<String, List<VoicePluginDevice>> _devicesByPlugin =
      <String, List<VoicePluginDevice>>{};
  final Map<String, String> _deviceErrors = <String, String>{};
  final Set<String> _deviceBusy = <String>{};

  List<VoicePluginSharedDevice> _sharedDevices =
      const <VoicePluginSharedDevice>[];
  bool _sharedDevicesLoaded = false;
  bool _sharedDevicesLoading = false;
  String? _sharedDevicesError;

  bool _disposed = false;

  List<VoicePluginInfo> get plugins => _plugins;
  List<VoicePluginMissingBuiltin> get missingBuiltins => _missingBuiltins;
  bool get loaded => _loaded;
  bool get loading => _loading;
  String? get error => _error;
  Map<String, VoicePluginUpdateCheck> get checks => _checks;

  VoicePluginTestResponse? get lastTest => _lastTest;
  bool get testing => _testing;
  String? get testError => _testError;

  VoicePluginSharedConfig? get sharedConfig => _shared;
  String get sharedJson => _sharedJson;
  bool get sharedLoaded => _sharedLoaded;
  bool get sharedLoading => _sharedLoading;
  bool get sharedSaving => _sharedSaving;
  String? get sharedError => _sharedError;

  List<VoicePluginDevice> devicesFor(String pluginId) =>
      _devicesByPlugin[pluginId] ?? const <VoicePluginDevice>[];
  String? deviceErrorFor(String pluginId) => _deviceErrors[pluginId];
  bool devicesLoadingFor(String pluginId) => _deviceBusy.contains(pluginId);

  List<VoicePluginSharedDevice> get sharedDevices => _sharedDevices;
  bool get sharedDevicesLoaded => _sharedDevicesLoaded;
  bool get sharedDevicesLoading => _sharedDevicesLoading;
  String? get sharedDevicesError => _sharedDevicesError;

  bool isBusy(String key) => _busy.contains(key);
  ApiClient? get _api => app.api;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<T> _runBusy<T>(String key, Future<T> Function() action) async {
    _busy.add(key);
    _notify();
    try {
      return await action();
    } finally {
      _busy.remove(key);
      _notify();
    }
  }

  VoicePluginInfo? pluginById(String id) {
    for (final plugin in _plugins) {
      if (plugin.id == id) return plugin;
    }
    return null;
  }

  Future<void> init() async {
    await refreshVoicePlugins();
  }

  Future<void> refreshVoicePlugins({bool quiet = false}) async {
    final api = _api;
    if (api == null) return;
    final seq = ++_seq;
    if (!quiet) {
      _loading = true;
      _error = null;
      _notify();
    }
    try {
      final response = await api.voicePlugins();
      if (seq != _seq || _disposed) return;
      _plugins = response.plugins;
      _missingBuiltins = response.missingBuiltins;
      _loaded = true;
      _error = null;
      _notify();
      unawaited(_autoCheckUpdates(response.plugins));
    } catch (e) {
      if (seq != _seq) return;
      _error = adminErrorMessage(e, '加载语音插件失败');
    } finally {
      if (seq == _seq) {
        _loading = false;
        _notify();
      }
    }
  }

  Future<void> _autoCheckUpdates(List<VoicePluginInfo> plugins) async {
    final api = _api;
    if (api == null) return;
    for (final plugin in plugins) {
      if (plugin.builtin || plugin.updateCheckUrl.isEmpty) continue;
      try {
        final result = await api.checkVoicePluginUpdate(plugin.id);
        if (_disposed) return;
        _checks[plugin.id] = result;
        _notify();
      } catch (_) {
        // Update check failure is non-fatal.
      }
    }
  }

  void _replacePlugin(VoicePluginInfo plugin) {
    _plugins = _plugins
        .map((item) => item.id == plugin.id ? plugin : item)
        .toList(growable: false);
    _notify();
  }

  Future<VoicePluginInfo> toggleVoicePlugin(String id, bool enabled) async {
    return _runBusy('toggle:$id', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.toggleVoicePlugin(id, enabled);
      _replacePlugin(plugin);
      app.showMessage(
        enabled ? '已启用语音插件「${plugin.name}」' : '已停用语音插件「${plugin.name}」',
      );
      return plugin;
    });
  }

  Future<VoicePluginUpdateCheck> checkUpdate(String id) async {
    return _runBusy('check:$id', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final result = await api.checkVoicePluginUpdate(id);
      _checks[id] = result;
      _notify();
      app.showMessage(
        result.updateAvailable
            ? '发现新版本${result.latestVersion.isNotEmpty ? ' v${result.latestVersion}' : ''}'
            : '已是最新版本',
      );
      return result;
    });
  }

  Future<VoicePluginInfo> upgrade(String id) async {
    return _runBusy('upgrade:$id', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.upgradeVoicePlugin(id);
      _checks.remove(id);
      await refreshVoicePlugins(quiet: true);
      app.showMessage(
        '语音插件「${plugin.name}」已升级${plugin.version.isNotEmpty ? '到 v${plugin.version}' : ''}',
      );
      return plugin;
    });
  }

  Future<void> restoreBuiltin({String? id}) async {
    await _runBusy('restore:${id ?? 'all'}', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      await api.restoreVoiceBuiltin(id: id);
      await refreshVoicePlugins(quiet: true);
      app.showMessage(id == null ? '已恢复缺失的内置语音插件' : '已恢复内置语音插件');
    });
  }

  Future<void> remove(String id) async {
    await _runBusy('remove:$id', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final name = pluginById(id)?.name ?? '语音插件';
      await api.removeVoicePlugin(id);
      _checks.remove(id);
      _devicesByPlugin.remove(id);
      await refreshVoicePlugins(quiet: true);
      app.showMessage('已删除语音插件「$name」');
    });
  }

  Future<VoicePluginInfo> savePlugin({
    String? id,
    String? fileName,
    required String script,
    bool? enabled,
  }) async {
    if (script.trim().isEmpty) {
      throw const FormatException('插件脚本不能为空');
    }
    return _runBusy('save:${id ?? 'new'}', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.saveVoicePlugin(
        id: id,
        fileName: fileName,
        script: script,
        enabled: enabled,
      );
      await refreshVoicePlugins(quiet: true);
      app.showMessage(id == null ? '语音插件已创建' : '语音插件已保存');
      return plugin;
    });
  }

  Future<VoicePluginInfo> uploadPlugin(PickedFileData file) async {
    return _runBusy('upload', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.uploadVoicePlugin(
        filename: file.name,
        bytes: file.bytes,
      );
      await refreshVoicePlugins(quiet: true);
      app.showMessage('已上传语音插件「${plugin.name}」');
      return plugin;
    });
  }

  Future<VoicePluginInfo> saveVariables(
    String id,
    Map<String, String> variables,
  ) async {
    return _runBusy('variables:$id', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.saveVoicePluginVariables(id, variables);
      _replacePlugin(plugin);
      app.showMessage('语音插件配置已保存');
      return plugin;
    });
  }

  Future<dynamic> runAction(
    String id,
    String action, {
    Map<String, dynamic>? params,
  }) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    return api.runVoicePluginAction(id, action, params: params);
  }

  Future<List<VoicePluginDevice>> loadDevices(String pluginId) async {
    _deviceBusy.add(pluginId);
    _deviceErrors.remove(pluginId);
    _notify();
    try {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final result = await api.runVoicePluginAction(pluginId, 'list_devices');
      final rawList = result is List
          ? result
          : (result is Map && result['devices'] is List
                ? result['devices'] as List
                : const <dynamic>[]);
      final devices = rawList
          .whereType<Map>()
          .map((item) => VoicePluginDevice.fromJson(asJsonMap(item)))
          .toList(growable: false);
      _devicesByPlugin[pluginId] = devices;
      return devices;
    } catch (e) {
      _deviceErrors[pluginId] = adminErrorMessage(e, '读取设备列表失败');
      rethrow;
    } finally {
      _deviceBusy.remove(pluginId);
      _notify();
    }
  }

  Future<void> saveAutoUpgrade(bool enabled) async {
    await _runBusy('autoUpgrade', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final envelope = await api.updateSettingsPatch(<String, dynamic>{
        'voice_plugin_auto_upgrade': enabled,
      });
      app.applySettingsUpdate(
        envelope.settings,
        system: envelope.system,
        bound: envelope.bound,
      );
      app.showMessage(enabled ? '已开启内置语音插件自动升级' : '已关闭内置语音插件自动升级');
      if (enabled) await refreshVoicePlugins(quiet: true);
    });
  }

  // --- Shared config -------------------------------------------------------

  static String prettyJson(Object value) {
    return const JsonEncoder.withIndent('  ').convert(value);
  }

  Future<void> loadShared({bool force = false}) async {
    if (_sharedLoaded && !force) return;
    final api = _api;
    if (api == null) return;
    final seq = ++_sharedSeq;
    _sharedLoading = true;
    _sharedError = null;
    _notify();
    try {
      final config = await api.voicePluginShared();
      if (seq != _sharedSeq || _disposed) return;
      _shared = config;
      _sharedJson = prettyJson(config.raw);
      _sharedLoaded = true;
      _sharedError = null;
    } catch (e) {
      if (seq != _sharedSeq) return;
      _sharedError = adminErrorMessage(e, '加载跨插件配置失败');
    } finally {
      if (seq == _sharedSeq) {
        _sharedLoading = false;
        _notify();
      }
    }
  }

  Future<VoicePluginSharedConfig> saveSharedConfig(
    VoicePluginSharedConfig config,
  ) async {
    _sharedSaving = true;
    _sharedError = null;
    _notify();
    try {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final saved = await api.saveVoicePluginShared(config.toJson());
      _shared = saved;
      _sharedJson = prettyJson(saved.raw);
      _sharedLoaded = true;
      app.showMessage('跨插件配置已保存');
      return saved;
    } catch (e) {
      _sharedError = adminErrorMessage(e, '保存跨插件配置失败');
      rethrow;
    } finally {
      _sharedSaving = false;
      _notify();
    }
  }

  Future<VoicePluginSharedConfig> saveSharedJson(String jsonText) async {
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map) {
      throw const FormatException('配置必须是 JSON 对象，至少包含 groups 和 scenes');
    }
    final map = asJsonMap(decoded);
    if (map['groups'] != null && map['groups'] is! List) {
      throw const FormatException('groups 必须是数组');
    }
    if (map['scenes'] != null && map['scenes'] is! List) {
      throw const FormatException('scenes 必须是数组');
    }
    _sharedSaving = true;
    _sharedError = null;
    _notify();
    try {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final saved = await api.saveVoicePluginShared(map);
      _shared = saved;
      _sharedJson = prettyJson(saved.raw);
      _sharedLoaded = true;
      app.showMessage('跨插件配置已保存');
      return saved;
    } catch (e) {
      _sharedError = adminErrorMessage(e, '保存跨插件配置失败');
      rethrow;
    } finally {
      _sharedSaving = false;
      _notify();
    }
  }

  Future<void> loadSharedDevices() async {
    final api = _api;
    if (api == null) return;
    _sharedDevicesLoading = true;
    _sharedDevicesError = null;
    _notify();
    final collected = <VoicePluginSharedDevice>[];
    final errors = <String>[];
    try {
      for (final plugin in _plugins) {
        if (!plugin.enabled || !plugin.supportsListDevices) continue;
        try {
          final result = await api.runVoicePluginAction(
            plugin.id,
            'list_devices',
          );
          final rawList = result is List
              ? result
              : (result is Map && result['devices'] is List
                    ? result['devices'] as List
                    : const <dynamic>[]);
          Map<String, String> aliases = <String, String>{};
          final rawAliases = plugin.variableValues['aliases'];
          if (rawAliases != null && rawAliases.trim().isNotEmpty) {
            try {
              final decoded = jsonDecode(rawAliases);
              if (decoded is Map) {
                aliases = <String, String>{
                  for (final entry in decoded.entries)
                    entry.key.toString(): entry.value.toString(),
                };
              }
            } catch (_) {
              // Ignore malformed alias map.
            }
          }
          final devices = rawList
              .whereType<Map>()
              .map((item) => VoicePluginDevice.fromJson(asJsonMap(item)))
              .toList(growable: false);
          _devicesByPlugin[plugin.id] = devices;
          for (final device in devices) {
            collected.add(
              VoicePluginSharedDevice(
                pluginId: plugin.id,
                pluginName: plugin.name,
                entityId: device.entityId,
                name: device.name,
                target:
                    aliases[device.entityId] ??
                    (device.name.isNotEmpty ? device.name : device.entityId),
                domain: device.domain,
              ),
            );
          }
        } catch (e) {
          errors.add('${plugin.name}: ${adminErrorMessage(e, '读取设备失败')}');
        }
      }
      if (_disposed) return;
      _sharedDevices = List<VoicePluginSharedDevice>.unmodifiable(collected);
      _sharedDevicesLoaded = true;
      _sharedDevicesError = errors.isEmpty ? null : errors.join('；');
    } finally {
      _sharedDevicesLoading = false;
      _notify();
    }
  }

  // --- Voice test ----------------------------------------------------------

  Future<VoicePluginTestResponse?> test(
    String query, {
    String? pluginId,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _testError = '请输入要模拟的语音口令';
      _lastTest = null;
      _notify();
      return null;
    }
    final seq = ++_testSeq;
    _testing = true;
    _testError = null;
    _lastTest = null;
    _notify();
    try {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final result = await api.testVoicePlugin(trimmed, id: pluginId);
      if (seq != _testSeq || _disposed) return null;
      _lastTest = result;
      return result;
    } catch (e) {
      if (seq != _testSeq) return null;
      _testError = adminErrorMessage(e, '语音测试失败');
      return null;
    } finally {
      if (seq == _testSeq) {
        _testing = false;
        _notify();
      }
    }
  }

  void clearTestResult() {
    _testSeq += 1;
    _testing = false;
    _lastTest = null;
    _testError = null;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
