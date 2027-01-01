import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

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

// DynamicLibrary and FFI closures cannot be sent between isolates. Reopen the
// same process library in the worker and copy any native error before returning.
Future<(int, String)> _invokeCore(String path, String? payload) =>
    Isolate.run(() {
      final lib = DynamicLibrary.open(path);
      try {
        final int code;
        if (payload == null) {
          code = lib.lookupFunction<_StopNative, _StopDart>('mhm_stop')();
          if (code == 0) return (code, '');
        } else {
          final pointer = payload.toNativeUtf8();
          try {
            code = lib.lookupFunction<_StartNative, _StartDart>('mhm_start')(
              pointer,
            );
          } finally {
            malloc.free(pointer);
          }
          if (code > 0) return (code, '');
        }
        final error = lib.lookupFunction<_LastErrorNative, _LastErrorDart>(
          'mhm_last_error',
        )();
        return (code, error == nullptr ? '' : error.toDartString().trim());
      } finally {
        // The service retains its own handle for the entire core lifetime.
        lib.close();
      }
    });

class LocalCoreService implements LocalCoreLauncher {
  LocalCoreService({ClientLogService? logger, String? libraryPath})
    : _log = logger ?? ClientLogService.instance,
      _explicitLibraryPath = libraryPath;

  final ClientLogService _log;
  final String? _explicitLibraryPath;

  DynamicLibrary? _library;
  late String _path;
  Future<void> _pending = Future<void>.value();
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
    if (_explicitLibraryPath != null) {
      _path = _explicitLibraryPath;
      lib = DynamicLibrary.open(_path);
    } else if (Platform.isAndroid || Platform.isIOS) {
      _path = 'libmhmcore.so';
      if (Platform.isAndroid) {
        try {
          const channel = MethodChannel('minihomemusic/local_core');
          final path = await channel.invokeMethod<String>('nativeLibraryPath');
          if (path != null && path.isNotEmpty && File(path).existsSync()) {
            lib = DynamicLibrary.open(path);
            _path = path;
          }
        } catch (_) {
          // Fall back to the linker search path below.
        }
      }
      lib ??= DynamicLibrary.open(_path);
    } else {
      final attempted = libraryCandidates();
      for (final candidate in attempted) {
        if (!File(candidate).existsSync()) continue;
        lib = DynamicLibrary.open(candidate);
        _path = candidate;
        break;
      }
      if (lib == null) {
        throw LocalCoreException('未找到内嵌服务核心动态库（${attempted.join(' / ')}）');
      }
    }
    _library = lib;
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<int> start(LocalCoreOptions options) =>
      _serialize(() => _start(options));

  Future<int> _start(LocalCoreOptions options) async {
    await _ensureLoaded();
    if (_started) {
      throw LocalCoreException('内嵌服务已经启动');
    }
    final (port, error) = await _invokeCore(
      _path,
      jsonEncode(options.toJson()),
    );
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
  Future<void> stop() => _serialize(_stop);

  Future<void> _stop() async {
    if (!_started) return;
    try {
      final (code, message) = await _invokeCore(_path, null);
      if (code != 0) {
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
