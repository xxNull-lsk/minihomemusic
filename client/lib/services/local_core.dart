import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'client_log.dart';

/// Options passed to the embedded Go core (`mhm_start`).
class LocalCoreOptions {
  const LocalCoreOptions({
    required this.configPath,
    required this.dataDir,
    required this.version,
    required this.localUsername,
    required this.localPassword,
    this.listenHost = '127.0.0.1',
    this.listenPort = 0,
  });

  final String configPath;
  final String dataDir;
  final String version;
  final String localUsername;
  final String localPassword;
  final String listenHost;
  final int listenPort;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'config_path': configPath,
    'data_dir': dataDir,
    'version': version,
    'local_username': localUsername,
    'local_password': localPassword,
    'listen_host': listenHost,
    'listen_port': listenPort,
  };
}

/// Application data paths used by the embedded core.
class LocalCorePaths {
  const LocalCorePaths({required this.dataDir, required this.configPath});

  final String dataDir;
  final String configPath;

  String get musicDir => p.join(dataDir, 'music');
}

typedef LocalCorePathProvider = Future<LocalCorePaths> Function();

class LocalCoreException implements Exception {
  LocalCoreException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Abstraction so AppController tests can inject a fake embedded core.
abstract class LocalCoreLauncher {
  Future<int> start(LocalCoreOptions options);
  Future<void> stop();
  String logs();
}

typedef _StartNative = Int32 Function(Pointer<Utf8> optionsJson);
typedef _StartDart = int Function(Pointer<Utf8> optionsJson);
typedef _StopNative = Int32 Function();
typedef _StopDart = int Function();
typedef _LastErrorNative = Pointer<Utf8> Function();
typedef _LastErrorDart = Pointer<Utf8> Function();

class LocalCoreService implements LocalCoreLauncher {
  LocalCoreService({ClientLogService? logger, String? libraryPath})
    : _log = logger ?? ClientLogService.instance,
      _explicitLibraryPath = libraryPath;

  final ClientLogService _log;
  final String? _explicitLibraryPath;

  DynamicLibrary? _library;
  _StartDart? _start;
  _StopDart? _stop;
  _LastErrorDart? _lastError;
  bool _started = false;

  static Future<LocalCorePaths> defaultPaths() async {
    final support = await getApplicationSupportDirectory();
    final dataDir = p.join(support.path, 'local_core');
    return LocalCorePaths(
      dataDir: dataDir,
      configPath: p.join(dataDir, 'conf', 'setting.json'),
    );
  }

  static List<String> libraryCandidates() {
    final env = Platform.environment['MHM_CORE_LIB'];
    final candidates = <String>[];
    if (env != null && env.trim().isNotEmpty) candidates.add(env.trim());
    if (Platform.isMacOS) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      candidates.addAll(<String>[
        p.join(exeDir, '..', 'Frameworks', 'libmhmcore.dylib'),
        p.join(exeDir, 'libmhmcore.dylib'),
        p.join(exeDir, '..', 'Resources', 'libmhmcore.dylib'),
      ]);
    } else if (Platform.isLinux) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      candidates.addAll(<String>[
        p.join(exeDir, 'lib', 'libmhmcore.so'),
        p.join(exeDir, 'libmhmcore.so'),
        p.join(exeDir, '..', 'lib', 'libmhmcore.so'),
      ]);
    } else if (Platform.isWindows) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      candidates.addAll(<String>[
        p.join(exeDir, 'libmhmcore.dll'),
        p.join(exeDir, 'lib', 'libmhmcore.dll'),
        p.join(exeDir, '..', 'lib', 'libmhmcore.dll'),
      ]);
    }
    return candidates;
  }

  Future<void> _ensureLoaded() async {
    if (_library != null) return;
    DynamicLibrary? lib;
    if (Platform.isAndroid || Platform.isIOS) {
      if (Platform.isAndroid) {
        try {
          const channel = MethodChannel('minihomemusic/local_core');
          final path = await channel.invokeMethod<String>('nativeLibraryPath');
          if (path != null && path.isNotEmpty && File(path).existsSync()) {
            lib = DynamicLibrary.open(path);
          }
        } catch (_) {
          // Fall back to the linker search path below.
        }
      }
      lib ??= DynamicLibrary.open('libmhmcore.so');
    } else {
      final attempted = libraryCandidates();
      for (final candidate in attempted) {
        if (!File(candidate).existsSync()) continue;
        lib = DynamicLibrary.open(candidate);
        break;
      }
      if (lib == null) {
        throw LocalCoreException(
          '未找到内嵌服务核心动态库（${_explicitLibraryPath ?? attempted.join(' / ')}）',
        );
      }
    }
    _start = lib.lookupFunction<_StartNative, _StartDart>('mhm_start');
    _stop = lib.lookupFunction<_StopNative, _StopDart>('mhm_stop');
    _lastError = lib.lookupFunction<_LastErrorNative, _LastErrorDart>(
      'mhm_last_error',
    );
    _library = lib;
  }

  String _errorText() {
    try {
      final ptr = _lastError?.call();
      if (ptr == null || ptr == nullptr) return '';
      final text = ptr.toDartString();
      return text.trim();
    } catch (_) {
      return '';
    }
  }

  @override
  Future<int> start(LocalCoreOptions options) async {
    await _ensureLoaded();
    if (_started) {
      throw LocalCoreException('内嵌服务已经启动');
    }
    final payload = jsonEncode(options.toJson());
    final pointer = payload.toNativeUtf8();
    int port;
    String error = '';
    try {
      port = _start!(pointer);
      if (port <= 0) {
        error = _errorText();
      }
    } catch (e) {
      error = e.toString();
      port = -1;
    } finally {
      malloc.free(pointer);
    }
    if (port <= 0) {
      final message = error.isEmpty ? '内嵌服务启动失败' : error;
      _log.error(ClientLogCategory.app, '内嵌服务启动失败: $message');
      throw LocalCoreException(message);
    }
    _started = true;
    await _setAndroidMulticastLock(true);
    _log.info(
      ClientLogCategory.app,
      '内嵌服务已启动',
      fields: <String, Object?>{
        'port': port,
        'data_dir': options.dataDir,
        'listen_host': options.listenHost,
      },
    );
    return port;
  }

  @override
  Future<void> stop() async {
    if (!_started || _stop == null) return;
    try {
      final code = _stop!();
      if (code != 0) {
        final message = _errorText();
        _log.warn(ClientLogCategory.app, '停止内嵌服务异常: $message');
      }
    } finally {
      _started = false;
      await _setAndroidMulticastLock(false);
    }
  }

  static Future<void> _setAndroidMulticastLock(bool acquire) async {
    if (!Platform.isAndroid) return;
    try {
      const channel = MethodChannel('minihomemusic/local_core');
      await channel.invokeMethod<void>(
        acquire ? 'acquireMulticastLock' : 'releaseMulticastLock',
      );
    } catch (_) {
      // Device discovery still works when multicast locking is unavailable.
    }
  }

  @override
  String logs() {
    if (_library == null) return '';
    try {
      final fn = _library!.lookupFunction<_LastErrorNative, _LastErrorDart>(
        'mhm_logs',
      );
      final ptr = fn();
      if (ptr == nullptr) return '';
      return ptr.toDartString();
    } catch (_) {
      return '';
    }
  }
}
