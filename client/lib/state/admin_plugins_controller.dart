import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/admin_models.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import 'admin_common.dart';
import 'app_controller.dart';

class AdminPluginsController extends ChangeNotifier {
  AdminPluginsController(this.app);

  final AppController app;

  List<PluginInfo> _plugins = const <PluginInfo>[];
  String _listUrl = '';
  bool _loaded = false;
  bool _loading = false;
  String? _error;
  int _pluginsSeq = 0;

  List<PluginStoreItem> _storeItems = const <PluginStoreItem>[];
  String _storeUrl = '';
  bool _storeLoading = false;
  String? _storeError;
  bool _storeLoaded = false;
  int _storeSeq = 0;

  final Set<String> _busy = <String>{};
  bool _disposed = false;

  List<PluginInfo> get plugins => _plugins;
  String get listUrl => _listUrl;
  bool get loaded => _loaded;
  bool get loading => _loading;
  String? get error => _error;

  List<PluginStoreItem> get storeItems => _storeItems;
  String get storeUrl => _storeUrl;
  bool get storeLoading => _storeLoading;
  String? get storeError => _storeError;
  bool get storeLoaded => _storeLoaded;

  bool isBusy(String key) => _busy.contains(key);
  ApiClient? get _api => app.api;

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

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> init() async {
    await refreshPlugins();
  }

  Future<void> refreshPlugins({bool quiet = false}) async {
    final api = _api;
    if (api == null) return;
    final seq = ++_pluginsSeq;
    if (!quiet) {
      _loading = true;
      _error = null;
      _notify();
    }
    try {
      final response = await api.pluginsEnvelope();
      if (seq != _pluginsSeq || _disposed) return;
      _plugins = response.plugins;
      _listUrl = response.listUrl;
      _loaded = true;
      _error = null;
      app.applyPlugins(response.plugins);
    } catch (e) {
      if (seq != _pluginsSeq) return;
      _error = adminErrorMessage(e, '加载下载插件失败');
    } finally {
      if (seq == _pluginsSeq) {
        _loading = false;
        _notify();
      }
    }
  }

  Future<void> loadStore({String? url}) async {
    final api = _api;
    if (api == null) return;
    final targetUrl = (url ?? _listUrl).trim();
    final seq = ++_storeSeq;
    _storeLoading = true;
    _storeError = null;
    _notify();
    try {
      final response = await api.fetchPluginStore(url: targetUrl);
      if (seq != _storeSeq || _disposed) return;
      _storeItems = response.plugins;
      _storeUrl = response.url.isNotEmpty ? response.url : targetUrl;
      _storeLoaded = true;
      _storeError = null;
    } catch (e) {
      if (seq != _storeSeq) return;
      _storeError = adminErrorMessage(e, '加载插件商店失败');
    } finally {
      if (seq == _storeSeq) {
        _storeLoading = false;
        _notify();
      }
    }
  }

  Future<PluginInfo> installByUrl(String url) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final trimmed = url.trim();
    if (trimmed.isEmpty) throw const FormatException('请输入插件脚本地址');
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('插件地址需以 http:// 或 https:// 开头');
    }
    return _runBusy('install', () async {
      final plugin = await api.installPlugin(trimmed);
      await refreshPlugins(quiet: true);
      _markStoreInstalled(trimmed, plugin.id);
      app.showMessage('已安装并启用插件「${plugin.name}」');
      return plugin;
    });
  }

  Future<PluginInfo> installStoreItem(PluginStoreItem item) async {
    return _runBusy('store:${item.url}', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.installPlugin(item.url);
      await refreshPlugins(quiet: true);
      _markStoreInstalled(item.url, plugin.id);
      app.showMessage('已安装插件「${plugin.name}」');
      return plugin;
    });
  }

  void _markStoreInstalled(String url, String pluginId) {
    var changed = false;
    _storeItems = _storeItems
        .map((item) {
          if (item.url != url) return item;
          changed = true;
          return PluginStoreItem(
            name: item.name,
            url: item.url,
            version: item.version,
            installed: true,
            pluginId: pluginId,
          );
        })
        .toList(growable: false);
    if (changed) _notify();
  }

  Future<PluginInfo> uploadPlugin(PickedFileData file) async {
    return _runBusy('upload', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.uploadPlugin(
        filename: file.name,
        bytes: file.bytes,
      );
      await refreshPlugins(quiet: true);
      app.showMessage('已上传并启用插件「${plugin.name}」');
      return plugin;
    });
  }

  Future<PluginInfo> updatePlugin(String id) async {
    return _runBusy('update:$id', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.updatePlugin(id);
      await refreshPlugins(quiet: true);
      app.showMessage('插件「${plugin.name}」已更新');
      return plugin;
    });
  }

  Future<PluginInfo> togglePlugin(String id, bool enabled) async {
    return _runBusy('toggle:$id', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.togglePlugin(id, enabled);
      _replacePlugin(plugin);
      app.showMessage(
        enabled ? '已启用插件「${plugin.name}」' : '已停用插件「${plugin.name}」',
      );
      return plugin;
    });
  }

  void _replacePlugin(PluginInfo plugin) {
    _plugins = _plugins
        .map((item) => item.id == plugin.id ? plugin : item)
        .toList(growable: false);
    app.applyPlugins(_plugins);
    _notify();
  }

  Future<void> removePlugin(String id) async {
    await _runBusy('remove:$id', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      String name = '插件';
      for (final plugin in _plugins) {
        if (plugin.id == id) {
          name = plugin.name;
          break;
        }
      }
      await api.removePlugin(id);
      await refreshPlugins(quiet: true);
      app.showMessage('已移除插件「$name」');
    });
  }

  Future<void> movePlugin(int index, int delta) async {
    final target = index + delta;
    if (target < 0 || target >= _plugins.length) return;
    final reordered = List<PluginInfo>.from(_plugins);
    final item = reordered.removeAt(index);
    reordered.insert(target, item);
    _plugins = List<PluginInfo>.unmodifiable(reordered);
    app.applyPlugins(_plugins);
    _notify();
    await _runBusy('reorder', () async {
      try {
        final api = _api;
        if (api == null) throw ApiError('尚未连接服务器', 0);
        final updated = await api.reorderPlugins(
          reordered.map((plugin) => plugin.id).toList(growable: false),
        );
        _plugins = updated;
        app.applyPlugins(updated);
      } catch (e) {
        await refreshPlugins(quiet: true);
        rethrow;
      }
    });
  }

  Future<PluginInfo> saveVariables(
    String id,
    Map<String, String> variables,
  ) async {
    return _runBusy('variables:$id', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final plugin = await api.savePluginVariables(id, variables);
      _replacePlugin(plugin);
      app.showMessage('插件配置已保存');
      return plugin;
    });
  }

  Future<void> saveListUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isNotEmpty) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null ||
          !uri.hasScheme ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        throw const FormatException('插件列表地址需以 http:// 或 https:// 开头');
      }
    }
    await _runBusy('listUrl', () async {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final envelope = await api.updateSettingsPatch(<String, dynamic>{
        'plugin_list_url': trimmed,
      });
      app.applySettingsUpdate(
        envelope.settings,
        system: envelope.system,
        bound: envelope.bound,
      );
      _listUrl = envelope.settings.pluginListUrl.isNotEmpty
          ? envelope.settings.pluginListUrl
          : trimmed;
      app.showMessage('插件列表地址已保存');
      await loadStore(url: _listUrl);
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
