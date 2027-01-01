import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/admin_models.dart';
import '../services/api_client.dart';
import 'admin_common.dart';
import 'app_controller.dart';

class AdminMaintenanceController extends ChangeNotifier {
  AdminMaintenanceController(this.app);

  final AppController app;

  List<AuthSessionInfo> _sessions = const <AuthSessionInfo>[];
  bool _sessionsLoading = false;
  String? _sessionsError;
  int _sessionsSeq = 0;

  String? _accountError;
  String? _settingsError;

  UpdateCheckResponse? _updateCheck;
  bool _checkingUpdate = false;
  String? _updateCheckError;

  UpdateStatusResponse? _updateStatus;
  bool _applyingUpdate = false;
  bool _uploadingUpdate = false;
  bool _updateDone = false;
  String _updateDoneMessage = '';
  String? _updateError;
  String? _updateHint;
  String? _uploadError;
  String _initialVersion = '';
  Timer? _updateTimer;
  Timer? _healthTimer;
  bool _healthPolling = false;
  DateTime? _healthStartedAt;
  DateTime? _sameVersionSince;
  int _updateGeneration = 0;

  ChangelogResponse? _changelog;
  bool _changelogLoading = false;
  String? _changelogError;

  bool _disposed = false;

  List<AuthSessionInfo> get sessions => _sessions;
  bool get sessionsLoading => _sessionsLoading;
  String? get sessionsError => _sessionsError;
  String? get accountError => _accountError;
  String? get settingsError => _settingsError;

  UpdateCheckResponse? get updateCheck => _updateCheck;
  bool get checkingUpdate => _checkingUpdate;
  String? get updateCheckError => _updateCheckError;
  UpdateStatusResponse? get updateStatus => _updateStatus;
  bool get applyingUpdate => _applyingUpdate;
  bool get uploadingUpdate => _uploadingUpdate;
  bool get updateDone => _updateDone;
  String get updateDoneMessage => _updateDoneMessage;
  String? get updateError => _updateError;
  String? get updateHint => _updateHint;
  String? get uploadError => _uploadError;
  bool get updateBusy => _applyingUpdate || _checkingUpdate || _uploadingUpdate;

  ChangelogResponse? get changelog => _changelog;
  bool get changelogLoading => _changelogLoading;
  String? get changelogError => _changelogError;

  ApiClient? get _api => app.api;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> init() async {
    await Future.wait<void>(<Future<void>>[
      loadSessions(),
      if (app.serverUpdateSupported) refreshUpdateStatus(),
    ]);
  }

  // --- Access account & sessions -------------------------------------------

  Future<void> loadSessions() async {
    final api = _api;
    if (api == null) return;
    final seq = ++_sessionsSeq;
    _sessionsLoading = true;
    _sessionsError = null;
    _notify();
    try {
      final response = await api.authSessions();
      if (seq != _sessionsSeq || _disposed) return;
      _sessions = response.sessions;
      _sessionsError = null;
    } catch (e) {
      if (seq != _sessionsSeq) return;
      _sessionsError = adminErrorMessage(e, '加载登录设备失败');
    } finally {
      if (seq == _sessionsSeq) {
        _sessionsLoading = false;
        _notify();
      }
    }
  }

  Future<bool> revokeSession(String id) async {
    final api = _api;
    if (api == null) return false;
    try {
      await api.revokeSession(id);
      _sessionsError = null;
      app.showMessage('已退出该设备');
      await loadSessions();
      return true;
    } catch (e) {
      _sessionsError = adminErrorMessage(e, '退出设备会话失败');
      _notify();
      return false;
    }
  }

  Future<bool> updateAccount({
    required String currentPassword,
    String? username,
    String? newPassword,
  }) async {
    _accountError = null;
    if (currentPassword.isEmpty) {
      _accountError = '请输入当前密码';
      _notify();
      return false;
    }
    final trimmedUsername = username?.trim() ?? '';
    final hasUsername = trimmedUsername.isNotEmpty;
    final hasNewPassword = newPassword != null && newPassword.isNotEmpty;
    if (!hasUsername && !hasNewPassword) {
      _accountError = '请填写需要修改的用户名或新密码';
      _notify();
      return false;
    }
    final api = _api;
    if (api == null) return false;
    try {
      _notify();
      await api.updateAccount(
        currentPassword: currentPassword,
        username: hasUsername ? trimmedUsername : null,
        newPassword: hasNewPassword ? newPassword : null,
      );
      _accountError = null;
      await app.refreshAuthStatus();
      if (app.isLocalMode) {
        await app.updateLocalCredentials(
          username: hasUsername ? trimmedUsername : null,
          password: hasNewPassword ? newPassword : null,
        );
      }
      app.showMessage('账号安全信息已更新，其他设备需重新登录');
      await loadSessions();
      return true;
    } catch (e) {
      _accountError = adminErrorMessage(e, '更新账号信息失败');
      _notify();
      return false;
    }
  }

  Future<void> logoutAll() async {
    await app.logoutAllSessions();
  }

  Future<bool> saveUpgradeUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isNotEmpty) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null ||
          !uri.hasScheme ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        _settingsError = '升级源地址需以 http:// 或 https:// 开头';
        _notify();
        return false;
      }
    }
    final api = _api;
    if (api == null) return false;
    try {
      final envelope = await api.updateSettingsPatch(<String, dynamic>{
        'upgrade_url': trimmed,
      });
      _settingsError = null;
      app.applySettingsUpdate(
        envelope.settings,
        system: envelope.system,
        bound: envelope.bound,
      );
      app.showMessage('升级源地址已保存');
      return true;
    } catch (e) {
      _settingsError = adminErrorMessage(e, '保存升级源地址失败');
      _notify();
      return false;
    }
  }

  // --- Update --------------------------------------------------------------

  Future<void> refreshUpdateStatus() async {
    final api = _api;
    if (api == null) return;
    try {
      final status = await api.updateStatus();
      if (_disposed) return;
      _updateStatus = status;
      if (_isActiveUpdateState(status.state)) {
        _applyingUpdate = true;
        _updateDone = false;
        _updateError = null;
        _initialVersion = status.currentVersion.isNotEmpty
            ? status.currentVersion
            : app.version;
        final generation = ++_updateGeneration;
        _scheduleStatusPoll(generation);
      } else if (status.state == 'done') {
        _updateDone = true;
        _updateDoneMessage = '服务端已完成升级';
      } else if (status.state == 'error') {
        _updateError = status.error.isNotEmpty
            ? status.error
            : (status.message.isNotEmpty ? status.message : '升级失败');
      }
      _notify();
    } catch (_) {
      // Status is optional when the updater is unavailable or server is down.
    }
  }

  bool _isActiveUpdateState(String state) {
    return state == 'checking' ||
        state == 'downloading' ||
        state == 'installing' ||
        state == 'restarting';
  }

  Future<void> checkUpdate() async {
    if (_checkingUpdate || _applyingUpdate) return;
    final api = _api;
    if (api == null) return;
    _checkingUpdate = true;
    _updateCheckError = null;
    _notify();
    try {
      final result = await api.checkUpdate();
      _updateCheck = result;
      _updateCheckError = null;
      _updateStatus = null;
      _updateDone = false;
      _updateError = null;
      _updateHint = null;
    } catch (e) {
      _updateCheckError = adminErrorMessage(e, '检查更新失败');
    } finally {
      _checkingUpdate = false;
      _notify();
    }
  }

  Future<void> applyUpdate() async {
    if (_applyingUpdate) return;
    final api = _api;
    if (api == null) return;
    _cancelUpdateTimers();
    final generation = ++_updateGeneration;
    _applyingUpdate = true;
    _updateDone = false;
    _updateError = null;
    _updateHint = null;
    _uploadError = null;
    _initialVersion = _updateCheck?.currentVersion.isNotEmpty == true
        ? _updateCheck!.currentVersion
        : (_updateStatus?.currentVersion.isNotEmpty == true
              ? _updateStatus!.currentVersion
              : app.version);
    _notify();
    try {
      final status = await api.applyUpdate();
      if (generation != _updateGeneration || _disposed) return;
      _updateStatus = status;
      _notify();
      _scheduleStatusPoll(generation);
    } catch (e) {
      if (generation != _updateGeneration) return;
      _applyingUpdate = false;
      _updateError = adminErrorMessage(e, '启动升级失败');
      _notify();
    }
  }

  Future<void> uploadUpdate(
    PickedFileData file, {
    UpdateCheckResponse? check,
  }) async {
    if (_applyingUpdate || _uploadingUpdate) return;
    final api = _api;
    if (api == null) return;
    _cancelUpdateTimers();
    final generation = ++_updateGeneration;
    _uploadingUpdate = true;
    _uploadError = null;
    _updateError = null;
    _updateHint = null;
    _updateDone = false;
    _initialVersion = check?.currentVersion.isNotEmpty == true
        ? check!.currentVersion
        : app.version;
    _notify();
    try {
      String? assetName;
      String? version;
      String? sha256;
      int? size;
      final asset = check?.asset;
      if (asset != null && asset.name == file.name) {
        assetName = asset.name;
        version = check?.latestVersion;
        sha256 = asset.sha256;
        size = asset.size > 0 ? asset.size : file.size;
      }
      final status = await api.uploadUpdate(
        filename: file.name,
        bytes: file.bytes,
        assetName: assetName,
        version: version,
        sha256: sha256,
        size: size,
      );
      if (generation != _updateGeneration || _disposed) return;
      _updateStatus = status;
      _uploadingUpdate = false;
      _applyingUpdate = true;
      _notify();
      _scheduleStatusPoll(generation);
    } catch (e) {
      if (generation != _updateGeneration) return;
      _uploadingUpdate = false;
      _uploadError = adminErrorMessage(e, '上传升级包失败');
      _notify();
    }
  }

  void _scheduleStatusPoll(int generation) {
    _updateTimer?.cancel();
    _updateTimer = Timer(
      const Duration(milliseconds: 800),
      () => _pollUpdateStatus(generation),
    );
  }

  Future<void> _pollUpdateStatus(int generation) async {
    if (generation != _updateGeneration || _disposed) return;
    final api = _api;
    if (api == null) return;
    try {
      final status = await api.updateStatus();
      if (generation != _updateGeneration || _disposed) return;
      _updateStatus = status;
      _notify();
      switch (status.state) {
        case 'done':
          _finishUpdateSuccess(
            _updateDoneMessage.isNotEmpty
                ? _updateDoneMessage
                : '服务端升级完成，服务已重启',
          );
          return;
        case 'error':
          _applyingUpdate = false;
          _updateError = status.error.isNotEmpty
              ? status.error
              : (status.message.isNotEmpty ? status.message : '升级失败');
          _cancelUpdateTimers();
          _notify();
          return;
        case 'restarting':
          _startHealthPolling(generation);
          return;
        case 'checking':
        case 'downloading':
        case 'installing':
          _scheduleStatusPoll(generation);
          return;
        case 'idle':
          _applyingUpdate = false;
          _updateError = '升级失败，服务仍运行原版本或已自动回退';
          _cancelUpdateTimers();
          _notify();
          return;
      }
    } catch (_) {
      if (generation != _updateGeneration || _disposed) return;
      // The service may be restarting; probe health until the new version is up.
      _startHealthPolling(generation);
    }
  }

  void _startHealthPolling(int generation) {
    _updateTimer?.cancel();
    _updateTimer = null;
    _healthStartedAt ??= DateTime.now();
    _sameVersionSince ??= null;
    if (!_healthPolling) {
      _healthPolling = true;
      _notify();
      _pollHealth(generation);
    }
  }

  Future<void> _pollHealth(int generation) async {
    if (generation != _updateGeneration || _disposed) return;
    final started = _healthStartedAt ??= DateTime.now();
    if (DateTime.now().difference(started) > const Duration(seconds: 90)) {
      _healthPolling = false;
      _applyingUpdate = false;
      _updateError = '等待服务重启超时（90 秒），请检查服务状态后重试';
      _notify();
      return;
    }
    final api = _api;
    if (api == null) return;
    try {
      final health = await api.healthInfo();
      if (generation != _updateGeneration || _disposed) return;
      final initial = _initialVersion;
      if (initial.isNotEmpty &&
          health.version.isNotEmpty &&
          health.version != initial) {
        _finishUpdateSuccess('升级完成，服务已更新到 v${health.version} 并重启');
        return;
      }
      if (health.version == initial && initial.isNotEmpty) {
        _sameVersionSince ??= DateTime.now();
        if (DateTime.now().difference(_sameVersionSince!) >=
            const Duration(seconds: 5)) {
          _updateHint = '服务已恢复但版本没有变化，可能已自动回退；可稍后重试升级或手动检查服务状态。';
          _notify();
        }
      } else {
        _sameVersionSince = null;
      }
    } catch (_) {
      // Still restarting; keep polling until the 90 s timeout.
    }
    if (generation != _updateGeneration || _disposed) return;
    _healthTimer?.cancel();
    _healthTimer = Timer(
      const Duration(seconds: 1),
      () => _pollHealth(generation),
    );
  }

  void _finishUpdateSuccess(String message) {
    _cancelUpdateTimers();
    _applyingUpdate = false;
    _uploadingUpdate = false;
    _updateDone = true;
    _updateDoneMessage = message;
    _updateError = null;
    _updateHint = null;
    _notify();
    app.showMessage(message);
    // The server restarted, so the in-memory session is normally gone. Syncing
    // bootstrap will either refresh state or send the app back to login.
    unawaited(app.refreshBootstrap());
  }

  void _cancelUpdateTimers() {
    _updateTimer?.cancel();
    _updateTimer = null;
    _healthTimer?.cancel();
    _healthTimer = null;
    _healthPolling = false;
    _healthStartedAt = null;
    _sameVersionSince = null;
  }

  // --- Changelog -----------------------------------------------------------

  Future<void> loadChangelog({bool force = false}) async {
    if ((_changelog != null && !force) || _changelogLoading) return;
    final api = _api;
    if (api == null) return;
    _changelogLoading = true;
    _changelogError = null;
    _notify();
    try {
      _changelog = await api.systemChangelog();
    } catch (e) {
      _changelogError = adminErrorMessage(e, '读取更新记录失败');
    } finally {
      _changelogLoading = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _updateGeneration += 1;
    _cancelUpdateTimers();
    super.dispose();
  }
}
