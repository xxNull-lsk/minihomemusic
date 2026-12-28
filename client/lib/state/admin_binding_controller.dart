import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/admin_models.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import 'admin_common.dart';
import 'app_controller.dart';

class AdminBindingController extends ChangeNotifier {
  AdminBindingController(this.app);

  final AppController app;

  final Set<String> _busy = <String>{};
  String? _settingsError;
  String? _devicesError;
  String? _bindingError;

  QrStartResponse? _qr;
  QrStatusResponse? _qrStatus;
  String _qrMessage = '';
  String? _qrError;
  bool _qrStarting = false;
  bool _qrBusy = false;
  bool _qrAuthenticated = false;
  Timer? _qrTimer;
  int _qrGeneration = 0;

  bool _disposed = false;

  QrStartResponse? get qr => _qr;
  QrStatusResponse? get qrStatus => _qrStatus;
  String get qrMessage => _qrMessage;
  String? get qrError => _qrError;
  bool get qrStarting => _qrStarting;
  bool get qrBusy => _qrBusy;
  bool get qrAuthenticated => _qrAuthenticated;

  String? get settingsError => _settingsError;
  String? get devicesError => _devicesError;
  String? get bindingError => _bindingError;

  bool isBusy(String key) => _busy.contains(key);
  bool get canUseLan => app.isLan;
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

  // --- QR login ------------------------------------------------------------

  Future<void> startQr() async {
    if (!app.isLan) {
      _qrError = '小米账号扫码登录仅支持局域网访问';
      _notify();
      return;
    }
    if (_qrStarting || _qrBusy) return;
    _qrTimer?.cancel();
    _qrTimer = null;
    final generation = ++_qrGeneration;
    _qrStarting = true;
    _qr = null;
    _qrStatus = null;
    _qrMessage = '正在生成米家登录二维码…';
    _qrError = null;
    _qrAuthenticated = false;
    _notify();
    try {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final result = await api.qrStart();
      if (generation != _qrGeneration || _disposed) return;
      _qr = result;
      _qrMessage = '请打开米家 App，扫一扫并在手机上确认登录';
      _scheduleQrPoll(generation, const Duration(milliseconds: 900));
    } catch (e) {
      if (generation != _qrGeneration) return;
      _qrMessage = '';
      _qrError = adminErrorMessage(e, '生成米家登录二维码失败');
    } finally {
      if (generation == _qrGeneration) {
        _qrStarting = false;
        _notify();
      }
    }
  }

  void _scheduleQrPoll(int generation, Duration delay) {
    _qrTimer?.cancel();
    _qrTimer = Timer(delay, () => _pollQr(generation));
  }

  Future<void> _pollQr(int generation) async {
    if (generation != _qrGeneration || _disposed) return;
    final current = _qr;
    final api = _api;
    if (current == null || api == null) return;
    try {
      final status = await api.qrStatus(current.id);
      if (generation != _qrGeneration || _disposed) return;
      _qrStatus = status;
      if (status.isPending) {
        _qrMessage = status.message.isNotEmpty
            ? status.message
            : '等待米家 App 扫码确认…';
        _qrError = null;
        _notify();
        _scheduleQrPoll(generation, const Duration(seconds: 2));
        return;
      }
      if (status.isAuthenticated) {
        _qrAuthenticated = true;
        _qrMessage = '扫码成功，正在读取小爱音箱…';
        _qrError = null;
        _notify();
        await _finishQrAuth(generation);
        return;
      }
      if (status.isExpired) {
        _qrMessage = status.message.isNotEmpty
            ? status.message
            : '二维码已过期，请刷新后重新扫码';
        _qrError = null;
        _notify();
        return;
      }
      _qrMessage = '';
      _qrError = status.message.isNotEmpty ? status.message : '扫码登录失败，请刷新二维码重试';
      _notify();
    } catch (e) {
      if (generation != _qrGeneration || _disposed) return;
      _qrMessage = '';
      _qrError = adminErrorMessage(e, '查询扫码状态失败，请刷新二维码重试');
      _notify();
    }
  }

  Future<void> _finishQrAuth(int generation) async {
    if (_qrBusy) return;
    _qrBusy = true;
    _qrError = null;
    if (generation == _qrGeneration) _qrMessage = '扫码成功，正在读取小爱音箱…';
    _notify();
    try {
      final api = _api;
      if (api == null) throw ApiError('尚未连接服务器', 0);
      final devices = await api.refreshDevices();
      try {
        await app.refreshBootstrap();
      } catch (_) {
        // The device list was refreshed; bootstrap is a best-effort sync.
      }
      if (generation == _qrGeneration) {
        _qrMessage = devices.devices.isEmpty
            ? '扫码成功，但账号下暂未发现小爱音箱'
            : '扫码成功，已发现 ${devices.devices.length} 台小爱音箱';
      }
      app.showMessage(
        devices.devices.isEmpty ? '扫码成功，未发现可用的小爱音箱' : '扫码成功，已读取小爱音箱',
      );
    } catch (e) {
      if (generation == _qrGeneration) {
        _qrError = '扫码成功，但读取小爱音箱失败：${adminErrorMessage(e, '请重试')}';
        _qrMessage = '登录已完成，可点击“重试查找设备”';
      }
    } finally {
      _qrBusy = false;
      _notify();
    }
  }

  Future<void> retryDevicesAfterQr() async {
    if (!_qrAuthenticated) return;
    await _finishQrAuth(_qrGeneration);
  }

  void cancelQr({bool notify = true}) {
    _qrGeneration += 1;
    _qrTimer?.cancel();
    _qrTimer = null;
    _qrBusy = false;
    _qrStarting = false;
    if (notify) _notify();
  }

  // --- Password / cookie binding ------------------------------------------

  Future<void> bindWithPassword({
    required String account,
    required String password,
  }) async {
    _bindingError = null;
    final trimmedAccount = account.trim();
    if (trimmedAccount.isEmpty) {
      _bindingError = '请填写小米账号';
      _notify();
      return;
    }
    if (password.isEmpty) {
      _bindingError = '请填写小米账号密码';
      _notify();
      return;
    }
    if (!app.isLan) {
      _bindingError = '小米账号绑定仅支持局域网访问';
      _notify();
      return;
    }
    await _runBusy('bindPassword', () async {
      try {
        final api = _api;
        if (api == null) throw ApiError('尚未连接服务器', 0);
        final envelope = await api.updateSettingsPatch(<String, dynamic>{
          'account': trimmedAccount,
          'password': password,
        });
        app.applySettingsUpdate(
          envelope.settings,
          system: envelope.system,
          bound: envelope.bound,
        );
        await _refreshDevicesAfterBinding('已保存小米账号，正在连接设备…');
      } catch (e) {
        _bindingError = adminErrorMessage(e, '小米账号绑定失败');
      }
    });
  }

  Future<void> bindWithCookie({required String cookie}) async {
    _bindingError = null;
    final trimmed = cookie.trim();
    if (trimmed.isEmpty) {
      _bindingError = '请填写登录 Cookie';
      _notify();
      return;
    }
    if (!app.isLan) {
      _bindingError = '小米账号绑定仅支持局域网访问';
      _notify();
      return;
    }
    await _runBusy('bindCookie', () async {
      try {
        final api = _api;
        if (api == null) throw ApiError('尚未连接服务器', 0);
        final envelope = await api.updateSettingsPatch(<String, dynamic>{
          'cookie': trimmed,
        });
        app.applySettingsUpdate(
          envelope.settings,
          system: envelope.system,
          bound: envelope.bound,
        );
        await _refreshDevicesAfterBinding('已保存登录 Cookie，正在连接设备…');
      } catch (e) {
        _bindingError = adminErrorMessage(e, 'Cookie 绑定失败');
      }
    });
  }

  Future<void> _refreshDevicesAfterBinding(String startingMessage) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final devices = await api.refreshDevices();
    try {
      await app.refreshBootstrap();
    } catch (_) {}
    _bindingError = null;
    app.showMessage(
      devices.devices.isEmpty
          ? '账号已保存，但暂未发现小爱音箱'
          : '绑定成功，已发现 ${devices.devices.length} 台小爱音箱',
    );
  }

  // --- Settings / devices / TTS -------------------------------------------

  Future<bool> saveSettingsPatch(
    Map<String, dynamic> patch, {
    String busyKey = 'settings',
    String? successMessage,
    String errorPrefix = '保存设置失败',
  }) async {
    var success = false;
    await _runBusy(busyKey, () async {
      try {
        final api = _api;
        if (api == null) throw ApiError('尚未连接服务器', 0);
        final envelope = await api.updateSettingsPatch(patch);
        _settingsError = null;
        app.applySettingsUpdate(
          envelope.settings,
          system: envelope.system,
          bound: envelope.bound,
        );
        if (successMessage != null) app.showMessage(successMessage);
        success = true;
      } catch (e) {
        _settingsError = adminErrorMessage(e, errorPrefix);
      }
    });
    return success;
  }

  Future<bool> saveHostname(String hostname) async {
    final trimmed = hostname.trim();
    if (trimmed.isNotEmpty) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null ||
          !uri.hasScheme ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        _settingsError = '主机地址需以 http:// 或 https:// 开头';
        _notify();
        return false;
      }
    }
    return saveSettingsPatch(
      <String, dynamic>{'hostname': trimmed},
      successMessage: '音箱推流主机地址已保存',
      errorPrefix: '保存主机地址失败',
    );
  }

  Future<bool> saveAccount(String account) {
    return saveSettingsPatch(
      <String, dynamic>{'account': account.trim()},
      successMessage: '小米账号已保存',
      errorPrefix: '保存小米账号失败',
    );
  }

  Future<bool> saveVoiceEnabled(bool enabled) {
    return saveSettingsPatch(
      <String, dynamic>{'voice_enabled': enabled},
      successMessage: enabled ? '已启用语音口令' : '已关闭语音口令',
      errorPrefix: '保存语音口令设置失败',
    );
  }

  Future<bool> saveDeviceDid(String did) {
    return saveSettingsPatch(
      <String, dynamic>{'device_did': did},
      successMessage: did.isEmpty ? '已设为自动选择音箱' : '默认音箱已更新',
      errorPrefix: '保存默认音箱失败',
    );
  }

  Future<void> refreshDevices() async {
    if (!app.isLan) {
      _devicesError = '刷新小爱音箱仅支持局域网访问';
      _notify();
      return;
    }
    _devicesError = null;
    await _runBusy('refreshDevices', () async {
      try {
        final api = _api;
        if (api == null) throw ApiError('尚未连接服务器', 0);
        final devices = await api.refreshDevices();
        try {
          await app.refreshBootstrap();
        } catch (_) {}
        _devicesError = null;
        app.showMessage(
          devices.devices.isEmpty
              ? '暂未发现小爱音箱'
              : '已刷新设备列表（${devices.devices.length} 台）',
        );
      } catch (e) {
        _devicesError = adminErrorMessage(e, '刷新设备失败');
      }
    });
  }

  Future<void> sendTts() async {
    if (!app.isLan) {
      _devicesError = '语音测试仅支持局域网访问';
      _notify();
      return;
    }
    String did = app.settings.deviceDid.trim();
    if (did.isEmpty) did = app.devices.selectedDid.trim();
    if (did.isEmpty && app.devices.devices.isNotEmpty) {
      did = app.devices.devices.first.did;
    }
    if (did.isEmpty) {
      _devicesError = '请先保存账号并刷新设备';
      _notify();
      return;
    }
    _devicesError = null;
    await _runBusy('tts', () async {
      try {
        final api = _api;
        if (api == null) throw ApiError('尚未连接服务器', 0);
        await api.deviceTts(did, '小爱同学，MiniHomeMusic 已经连接');
        app.showMessage('已向小爱音箱发送语音测试');
      } catch (e) {
        _devicesError = adminErrorMessage(e, '语音测试失败');
      }
    });
  }

  Future<void> dismissBindingPrompt() async {
    await _runBusy('dismissPrompt', () async {
      try {
        final api = _api;
        if (api == null) throw ApiError('尚未连接服务器', 0);
        await api.dismissBindingPrompt();
        try {
          await app.refreshBootstrap();
        } catch (_) {}
        app.showMessage('已关闭首页绑定引导');
      } catch (e) {
        _settingsError = adminErrorMessage(e, '关闭绑定引导失败');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _qrTimer?.cancel();
    super.dispose();
  }
}
