import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

/// Small playback boundary so the client state machine can be tested without
/// native audio plugins.
abstract class AudioEngine {
  Stream<Duration> get onPosition;
  Stream<Duration> get onDuration;
  Stream<void> get onComplete;

  Future<void> setSource(String path, {String? mimeType});
  Future<void> resume();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> dispose();
}

class AudioplayersEngine implements AudioEngine {
  AudioplayersEngine._(this._player);

  final AudioPlayer _player;

  static Future<AudioplayersEngine> create() async {
    final player = AudioPlayer();
    await player.setReleaseMode(ReleaseMode.stop);
    return AudioplayersEngine._(player);
  }

  @override
  Stream<Duration> get onPosition => _player.onPositionChanged;

  @override
  Stream<Duration> get onDuration => _player.onDurationChanged;

  @override
  Stream<void> get onComplete => _player.onPlayerComplete;

  @override
  Future<void> setSource(String path, {String? mimeType}) {
    return _player.setSource(DeviceFileSource(path, mimeType: mimeType));
  }

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) {
    final clamped = volume < 0 ? 0.0 : (volume > 1 ? 1.0 : volume);
    return _player.setVolume(clamped);
  }

  @override
  Future<void> dispose() => _player.dispose();
}
