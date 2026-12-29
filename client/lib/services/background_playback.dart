import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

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

/// Platform bridge for background playback, foreground service and media
/// controls. Desktop platforms use [NoopBackgroundPlaybackService].
abstract class BackgroundPlaybackService {
  void setActionHandler(BackgroundPlaybackActionHandler? handler);
  Future<void> update(BackgroundPlaybackState state);
  Future<void> stop();
}

class NoopBackgroundPlaybackService implements BackgroundPlaybackService {
  const NoopBackgroundPlaybackService();

  @override
  void setActionHandler(BackgroundPlaybackActionHandler? handler) {}

  @override
  Future<void> update(BackgroundPlaybackState state) async {}

  @override
  Future<void> stop() async {}
}

class AndroidBackgroundPlaybackService implements BackgroundPlaybackService {
  static const MethodChannel _channel = MethodChannel(
    'minihomemusic/background_playback',
  );

  BackgroundPlaybackActionHandler? _handler;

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
    await _handler?.call(action, positionSeconds);
    return null;
  }

  @override
  Future<void> update(BackgroundPlaybackState state) async {
    try {
      await _channel.invokeMethod<void>('update', state.toMap());
    } on MissingPluginException {
      // Running without the Android host (for example in a widget test).
    } catch (_) {
      // Playback must keep working even if notification updates fail.
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Ignore.
    } catch (_) {
      // Ignore.
    }
  }
}

BackgroundPlaybackService createBackgroundPlaybackService() {
  if (Platform.isAndroid) return AndroidBackgroundPlaybackService();
  return const NoopBackgroundPlaybackService();
}
