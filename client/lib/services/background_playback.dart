import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'client_log.dart';

/// Snapshot sent from the playback controller to the platform notification
/// service. It is intentionally small so Android can render lock-screen and
/// notification controls even while the app is in the background.
class BackgroundPlaybackState {
  const BackgroundPlaybackState({
    required this.active,
    required this.title,
    required this.artist,
    required this.album,
    required this.playing,
    required this.preparing,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.canPrevious,
    required this.canNext,
  });

  final bool active;
  final String title;
  final String artist;
  final String album;
  final bool playing;
  final bool preparing;
  final double positionSeconds;
  final double durationSeconds;
  final bool canPrevious;
  final bool canNext;

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'active': active,
      'title': title,
      'artist': artist,
      'album': album,
      'playing': playing,
      'preparing': preparing,
      'position': positionSeconds,
      'duration': durationSeconds,
      'can_previous': canPrevious,
      'can_next': canNext,
    };
  }
}

typedef BackgroundPlaybackActionHandler =
    FutureOr<void> Function(String action, double? positionSeconds);

enum BackgroundNotificationPermission { granted, requested, denied, unsupported }

/// Platform bridge for background playback, foreground service and media
/// controls. Desktop platforms use [NoopBackgroundPlaybackService].
abstract class BackgroundPlaybackService {
  void setActionHandler(BackgroundPlaybackActionHandler? handler);
  Future<void> update(BackgroundPlaybackState state);
  Future<void> stop();
  Future<BackgroundNotificationPermission> requestNotificationPermission();
}

class NoopBackgroundPlaybackService implements BackgroundPlaybackService {
  const NoopBackgroundPlaybackService();

  @override
  void setActionHandler(BackgroundPlaybackActionHandler? handler) {}

  @override
  Future<void> update(BackgroundPlaybackState state) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<BackgroundNotificationPermission> requestNotificationPermission() async =>
      BackgroundNotificationPermission.unsupported;
}

class AndroidBackgroundPlaybackService implements BackgroundPlaybackService {
  AndroidBackgroundPlaybackService({ClientLogService? logger})
    : _log = logger ?? ClientLogService.instance;

  static const MethodChannel _channel = MethodChannel(
    'minihomemusic/background_playback',
  );

  final ClientLogService _log;
  BackgroundPlaybackActionHandler? _handler;
  bool _missingPluginLogged = false;
  bool _updateErrorLogged = false;

  @override
  void setActionHandler(BackgroundPlaybackActionHandler? handler) {
    _handler = handler;
    _channel.setMethodCallHandler(_handlePlatformCall);
  }

  Future<Object?> _handlePlatformCall(MethodCall call) async {
    if (call.method != 'onAction') return null;
    final arguments = call.arguments;
    var action = '';
    double? positionSeconds;
    if (arguments is Map) {
      action = (arguments['action'] ?? '').toString();
      final rawPosition = arguments['position'];
      if (rawPosition is num) positionSeconds = rawPosition.toDouble();
    } else if (arguments is String) {
      action = arguments;
    }
    if (action.isEmpty) return null;
    _log.info(
      ClientLogCategory.background,
      '收到后台媒体控制动作',
      fields: <String, Object?>{
        'action': action,
        if (positionSeconds != null) 'position': positionSeconds,
      },
    );
    try {
      await _handler?.call(action, positionSeconds);
    } catch (e, stackTrace) {
      _log.error(
        ClientLogCategory.background,
        '处理后台媒体控制动作失败: $e',
        fields: <String, Object?>{'action': action, 'stack': stackTrace.toString()},
      );
    }
    return null;
  }

  @override
  Future<void> update(BackgroundPlaybackState state) async {
    try {
      await _channel.invokeMethod<void>('update', state.toMap());
      _updateErrorLogged = false;
    } on MissingPluginException {
      // Running without the Android host (for example in a widget test).
      if (!_missingPluginLogged) {
        _missingPluginLogged = true;
        _log.debug(
          ClientLogCategory.background,
          'Android 宿主不可用，忽略后台播放通知更新',
        );
      }
    } catch (e) {
      // Playback must keep working even if notification updates fail.
      if (!_updateErrorLogged) {
        _updateErrorLogged = true;
        _log.warn(
          ClientLogCategory.background,
          '后台播放通知更新失败: $e',
          fields: <String, Object?>{
            'active': state.active,
            'playing': state.playing,
            'preparing': state.preparing,
          },
        );
      }
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Ignore.
    } catch (e) {
      _log.debug(
        ClientLogCategory.background,
        '停止后台播放服务失败: $e',
      );
    }
  }

  @override
  Future<BackgroundNotificationPermission> requestNotificationPermission() async {
    try {
      final status = await _channel.invokeMethod<String>(
        'requestNotificationPermission',
      );
      switch (status) {
        case 'granted':
          _log.debug(ClientLogCategory.background, '通知权限：已允许');
          return BackgroundNotificationPermission.granted;
        case 'requested':
          _log.info(ClientLogCategory.background, '已请求通知权限');
          return BackgroundNotificationPermission.requested;
        case 'denied':
          _log.warn(ClientLogCategory.background, '通知权限被拒绝或尚未允许');
          return BackgroundNotificationPermission.denied;
      }
    } on MissingPluginException {
      // Running without the Android host (for example in a widget test).
      if (!_missingPluginLogged) {
        _missingPluginLogged = true;
        _log.debug(
          ClientLogCategory.background,
          'Android 宿主不可用，无法请求通知权限',
        );
      }
    } catch (e) {
      // Treat permission lookup failures as unavailable; playback still works.
      _log.warn(
        ClientLogCategory.background,
        '查询通知权限失败: $e',
      );
    }
    return BackgroundNotificationPermission.unsupported;
  }
}

BackgroundPlaybackService createBackgroundPlaybackService({
  ClientLogService? logger,
}) {
  if (Platform.isAndroid) {
    return AndroidBackgroundPlaybackService(logger: logger);
  }
  return const NoopBackgroundPlaybackService();
}
