import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';

import 'client_log.dart';

/// Real-time audio spectrum snapshot from the playback engine.
class AudioSpectrum {
  const AudioSpectrum({this.fft, this.wave});

  const AudioSpectrum.empty() : fft = null, wave = null;

  /// Normalized FFT magnitudes, low frequency first.
  final Float32List? fft;

  /// Normalized waveform samples in [-1.0, 1.0].
  final Float32List? wave;

  bool get hasData =>
      (fft != null && fft!.isNotEmpty) || (wave != null && wave!.isNotEmpty);
}

/// Small playback boundary so the client state machine can be tested without
/// native audio plugins.
abstract class AudioEngine {
  Stream<Duration> get onPosition;
  Stream<Duration> get onDuration;
  Stream<void> get onComplete;
  Stream<AudioSpectrum> get onSpectrum;

  Future<void> setSource(String path, {String? mimeType});
  Future<void> resume();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> dispose();
}

/// Optional extension for engines that can play a growing stream while it is
/// still being downloaded to the cache.
abstract class StreamingAudioEngine implements AudioEngine {
  Future<void> beginStream({Duration? duration});
  void addStreamChunk(Uint8List chunk);
  Future<void> endStream();
}

class SoLoudAudioEngine implements StreamingAudioEngine {
  SoLoudAudioEngine._(this._log);

  final ClientLogService _log;

  final StreamController<Duration> _position =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _duration =
      StreamController<Duration>.broadcast();
  final StreamController<void> _complete = StreamController<void>.broadcast();
  final StreamController<AudioSpectrum> _spectrum =
      StreamController<AudioSpectrum>.broadcast();

  AudioSource? _source;
  SoundHandle? _handle;
  AudioData? _audioData;
  final Float32List _fftBuffer = Float32List(256);
  final Float32List _waveBuffer = Float32List(256);
  StreamSubscription<StreamSoundEvent>? _sourceEventsSub;
  Timer? _positionTimer;
  Timer? _spectrumTimer;
  double _volume = 1;
  bool _playing = false;
  bool _disposed = false;
  bool _streaming = false;
  bool _streamErrorLogged = false;
  final Stopwatch _streamClock = Stopwatch();
  Duration _streamPositionBase = Duration.zero;
  Duration _pendingSeek = Duration.zero;

  static Future<SoLoudAudioEngine> create({ClientLogService? logger}) async {
    final log = logger ?? ClientLogService.instance;
    final soloud = SoLoud.instance;
    try {
      if (!soloud.isInitialized) {
        await soloud.init(bufferSize: 1024);
      }
      soloud.setVisualizationEnabled(true);
      soloud.setFftSmoothing(0.55);
      final engine = SoLoudAudioEngine._(log);
      engine._audioData = AudioData(GetSamplesKind.linear);
      engine._startTimers();
      log.info(ClientLogCategory.audio, 'SoLoud 音频引擎已初始化');
      return engine;
    } catch (e, stackTrace) {
      log.error(
        ClientLogCategory.audio,
        'SoLoud 音频引擎初始化失败: $e',
        fields: <String, Object?>{'stack': stackTrace.toString()},
      );
      rethrow;
    }
  }

  @override
  Stream<Duration> get onPosition => _position.stream;

  @override
  Stream<Duration> get onDuration => _duration.stream;

  @override
  Stream<void> get onComplete => _complete.stream;

  @override
  Stream<AudioSpectrum> get onSpectrum => _spectrum.stream;

  void _startTimers() {
    _positionTimer = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _pollPosition(),
    );
    _spectrumTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _pollSpectrum(),
    );
  }

  void _pollPosition() {
    if (_disposed) return;
    if (_streaming) {
      final position = _streamPositionBase +
          (_playing ? _streamClock.elapsed : Duration.zero);
      if (!_position.isClosed) _position.add(position);
      return;
    }
    final handle = _handle;
    if (handle == null) return;
    try {
      if (!SoLoud.instance.getIsValidVoiceHandle(handle)) return;
      final position = SoLoud.instance.getPosition(handle);
      if (!_position.isClosed) _position.add(position);
    } catch (_) {
      // Ignore transient FFI errors while a voice is starting or stopping.
    }
  }

  void _pollSpectrum() {
    if (_disposed || !_playing || _spectrum.isClosed) return;
    if (!_spectrum.hasListener) return;
    final data = _audioData;
    if (data == null) return;
    try {
      data.updateSamples();
      final samples = data.getAudioData(alwaysReturnData: true);
      if (samples.length >= 512) {
        for (var i = 0; i < 256; i++) {
          _fftBuffer[i] = samples[i];
          _waveBuffer[i] = samples[256 + i];
        }
        _spectrum.add(AudioSpectrum(fft: _fftBuffer, wave: _waveBuffer));
      }
    } catch (_) {
      // Visualization is unavailable until audio output is active.
    }
  }

  Future<void> _disposeSource() async {
    final source = _source;
    _source = null;
    _handle = null;
    _streaming = false;
    _streamClock.stop();
    _streamClock.reset();
    _streamPositionBase = Duration.zero;
    await _sourceEventsSub?.cancel();
    _sourceEventsSub = null;
    if (source == null) return;
    try {
      await SoLoud.instance.disposeSource(source);
    } catch (_) {}
  }

  @override
  Future<void> setSource(String path, {String? mimeType}) async {
    _playing = false;
    _streaming = false;
    _streamClock.stop();
    _streamClock.reset();
    _streamPositionBase = Duration.zero;
    final oldHandle = _handle;
    _handle = null;
    if (oldHandle != null) {
      try {
        await SoLoud.instance.stop(oldHandle);
      } catch (_) {}
    }
    await _disposeSource();
    _pendingSeek = Duration.zero;
    final AudioSource source;
    try {
      source = await SoLoud.instance.loadFile(path);
    } catch (e, stackTrace) {
      _log.error(
        ClientLogCategory.audio,
        '加载音频文件失败: $e',
        fields: <String, Object?>{
          'file': path.split(RegExp(r'[\\/]')).last,
          'mime_type': mimeType,
          'stack': stackTrace.toString(),
        },
      );
      rethrow;
    }
    if (_disposed) {
      try {
        await SoLoud.instance.disposeSource(source);
      } catch (_) {}
      return;
    }
    _source = source;
    var durationMs = 0;
    try {
      final length = SoLoud.instance.getLength(source);
      durationMs = length.inMilliseconds;
      if (length > Duration.zero && !_duration.isClosed) {
        _duration.add(length);
      }
    } catch (_) {}
    _log.debug(
      ClientLogCategory.audio,
      '音频源已加载',
      fields: <String, Object?>{
        'file': path.split(RegExp(r'[\\/]')).last,
        'mime_type': mimeType,
        'duration_ms': durationMs,
      },
    );
    _listenSourceEvents(source);
  }

  void _listenSourceEvents(AudioSource source) {
    _sourceEventsSub?.cancel();
    _sourceEventsSub = source.soundEvents.listen((event) {
      if (event.event != SoundEventType.handleIsNoMoreValid) return;
      final current = _handle;
      if (current == null || event.handle.id != current.id) return;
      final wasPlaying = _playing;
      _handle = null;
      _playing = false;
      if (_streaming) {
        _streaming = false;
        _streamClock.stop();
        _streamClock.reset();
        _streamPositionBase = Duration.zero;
      }
      if (wasPlaying && !_complete.isClosed) _complete.add(null);
    });
  }

  @override
  Future<void> resume() async {
    if (_disposed) return;
    final handle = _handle;
    if (handle != null) {
      try {
        if (SoLoud.instance.getIsValidVoiceHandle(handle)) {
          SoLoud.instance.setPause(handle, false);
          _playing = true;
          if (_streaming) _streamClock.start();
          return;
        }
      } catch (_) {}
      _handle = null;
    }
    final source = _source;
    if (source == null) return;
    final newHandle = await SoLoud.instance.play(source, volume: _volume);
    if (_disposed) {
      try {
        await SoLoud.instance.stop(newHandle);
      } catch (_) {}
      return;
    }
    _handle = newHandle;
    _playing = true;
    if (_streaming) _streamClock.start();
    if (_pendingSeek > Duration.zero) {
      try {
        SoLoud.instance.seek(newHandle, _pendingSeek);
      } catch (_) {}
      _pendingSeek = Duration.zero;
    }
  }

  @override
  Future<void> pause() async {
    if (_streaming && _playing) {
      _streamPositionBase += _streamClock.elapsed;
      _streamClock.stop();
      _streamClock.reset();
    }
    _playing = false;
    final handle = _handle;
    if (handle == null) return;
    try {
      if (SoLoud.instance.getIsValidVoiceHandle(handle)) {
        SoLoud.instance.setPause(handle, true);
      }
    } catch (_) {}
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _pendingSeek = Duration.zero;
    if (_streaming) {
      _streamClock.stop();
      _streamClock.reset();
      _streamPositionBase = Duration.zero;
      _streaming = false;
    }
    final handle = _handle;
    _handle = null;
    if (handle == null) return;
    try {
      await SoLoud.instance.stop(handle);
    } catch (_) {}
  }

  @override
  Future<void> seek(Duration position) async {
    final target = position.isNegative ? Duration.zero : position;
    if (_streaming) {
      _streamPositionBase = target;
      _streamClock.reset();
      if (_playing) _streamClock.start();
      final streamHandle = _handle;
      if (streamHandle != null) {
        try {
          SoLoud.instance.seek(streamHandle, target);
        } catch (_) {}
      }
      return;
    }
    final handle = _handle;
    if (handle == null) {
      _pendingSeek = target;
      return;
    }
    try {
      if (SoLoud.instance.getIsValidVoiceHandle(handle)) {
        SoLoud.instance.seek(handle, target);
      } else {
        _pendingSeek = target;
      }
    } catch (_) {
      _pendingSeek = target;
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume < 0 ? 0.0 : (volume > 1 ? 1.0 : volume);
    final handle = _handle;
    if (handle == null) return;
    try {
      if (SoLoud.instance.getIsValidVoiceHandle(handle)) {
        SoLoud.instance.setVolume(handle, _volume);
      }
    } catch (_) {}
  }

  @override
  Future<void> beginStream({Duration? duration}) async {
    _playing = false;
    _streaming = false;
    _streamClock.stop();
    _streamClock.reset();
    _streamPositionBase = Duration.zero;
    final oldHandle = _handle;
    _handle = null;
    if (oldHandle != null) {
      try {
        await SoLoud.instance.stop(oldHandle);
      } catch (_) {}
    }
    await _disposeSource();
    _pendingSeek = Duration.zero;
    final source = SoLoud.instance.setBufferStream(
      maxBufferSizeBytes: 128 << 20,
      bufferingType: BufferingType.preserved,
      bufferingTimeNeeds: 1.5,
      format: BufferType.auto,
    );
    if (_disposed) {
      try {
        await SoLoud.instance.disposeSource(source);
      } catch (_) {}
      return;
    }
    _source = source;
    _streaming = true;
    _streamErrorLogged = false;
    if (duration != null &&
        duration > Duration.zero &&
        !_duration.isClosed) {
      _duration.add(duration);
    }
    _log.debug(
      ClientLogCategory.audio,
      '开始流式播放',
      fields: <String, Object?>{
        if (duration != null) 'duration_ms': duration.inMilliseconds,
      },
    );
    _listenSourceEvents(source);
  }

  @override
  void addStreamChunk(Uint8List chunk) {
    final source = _source;
    if (!_streaming || source == null || chunk.isEmpty) return;
    try {
      SoLoud.instance.addAudioDataStream(source, chunk);
    } catch (e) {
      if (!_streamErrorLogged) {
        _streamErrorLogged = true;
        _log.warn(
          ClientLogCategory.audio,
          '写入流式音频数据失败: $e',
          fields: <String, Object?>{'chunk_bytes': chunk.length},
        );
      }
    }
  }

  @override
  Future<void> endStream() async {
    final source = _source;
    if (!_streaming || source == null) return;
    try {
      SoLoud.instance.setDataIsEnded(source);
    } catch (e) {
      _log.warn(ClientLogCategory.audio, '结束流式音频失败: $e');
    }
  }

  /// Fast, synchronous shutdown used when the desktop window is closing.
  void shutdownForExitSync() {
    if (_disposed) return;
    _disposed = true;
    _positionTimer?.cancel();
    _spectrumTimer?.cancel();
    _positionTimer = null;
    _spectrumTimer = null;
    _playing = false;
    _streaming = false;
    _streamClock.stop();
    _handle = null;
    _source = null;
    try {
      SoLoud.instance.deinit();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _positionTimer?.cancel();
    _spectrumTimer?.cancel();
    _playing = false;
    final handle = _handle;
    _handle = null;
    if (handle != null) {
      try {
        await SoLoud.instance.stop(handle);
      } catch (_) {}
    }
    await _disposeSource();
    _audioData?.dispose();
    _audioData = null;
    try {
      SoLoud.instance.deinit();
    } catch (_) {}
    if (!_position.isClosed) await _position.close();
    if (!_duration.isClosed) await _duration.close();
    if (!_complete.isClosed) await _complete.close();
    if (!_spectrum.isClosed) await _spectrum.close();
  }
}
