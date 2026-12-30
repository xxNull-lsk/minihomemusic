import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../app_info.dart';

enum ClientLogLevel {
  debug,
  info,
  warn,
  error;

  String get wireName => name;

  String get label {
    switch (this) {
      case ClientLogLevel.debug:
        return '调试';
      case ClientLogLevel.info:
        return '信息';
      case ClientLogLevel.warn:
        return '警告';
      case ClientLogLevel.error:
        return '错误';
    }
  }

  static ClientLogLevel parse(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'debug':
        return ClientLogLevel.debug;
      case 'info':
        return ClientLogLevel.info;
      case 'warn':
      case 'warning':
        return ClientLogLevel.warn;
      case 'error':
      case 'fatal':
        return ClientLogLevel.error;
      default:
        return ClientLogLevel.info;
    }
  }
}

enum ClientLogCategory {
  app,
  lifecycle,
  network,
  sse,
  auth,
  library,
  search,
  playback,
  cache,
  audio,
  background,
  ui;

  String get wireName => name;

  String get label {
    switch (this) {
      case ClientLogCategory.app:
        return '应用';
      case ClientLogCategory.lifecycle:
        return '生命周期';
      case ClientLogCategory.network:
        return '网络请求';
      case ClientLogCategory.sse:
        return '实时同步';
      case ClientLogCategory.auth:
        return '登录鉴权';
      case ClientLogCategory.library:
        return '曲库';
      case ClientLogCategory.search:
        return '搜索下载';
      case ClientLogCategory.playback:
        return '播放';
      case ClientLogCategory.cache:
        return '音频缓存';
      case ClientLogCategory.audio:
        return '音频引擎';
      case ClientLogCategory.background:
        return '后台播放';
      case ClientLogCategory.ui:
        return '界面';
    }
  }

  static ClientLogCategory parse(String raw) {
    final name = raw.trim().toLowerCase();
    for (final category in ClientLogCategory.values) {
      if (category.wireName == name) return category;
    }
    return ClientLogCategory.app;
  }
}

enum ClientLogExportFormat {
  text,
  json;

  String get extension => this == ClientLogExportFormat.json ? 'json' : 'txt';
  String get mimeType =>
      this == ClientLogExportFormat.json ? 'application/json' : 'text/plain';
  String get label =>
      this == ClientLogExportFormat.json ? 'JSON' : '文本 (TXT)';
}

class ClientLogFilter {
  const ClientLogFilter({
    this.level,
    this.category,
    this.keyword = '',
  });

  final ClientLogLevel? level;
  final ClientLogCategory? category;
  final String keyword;

  bool get isActive =>
      level != null || category != null || keyword.trim().isNotEmpty;

  bool matches(ClientLogEntry entry) {
    if (level != null && entry.level != level) return false;
    if (category != null && entry.category != category) return false;
    final query = keyword.trim().toLowerCase();
    if (query.isNotEmpty) {
      final haystack = <String>[
        entry.message,
        entry.category.label,
        entry.level.label,
        if (entry.fields != null) jsonEncode(entry.fields),
      ].join('\n').toLowerCase();
      if (!haystack.contains(query)) return false;
    }
    return true;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'level': level?.wireName ?? 'all',
    'category': category?.wireName ?? 'all',
    'keyword': keyword.trim(),
  };

  String get summary {
    final parts = <String>[];
    parts.add('级别=${level?.label ?? '全部'}');
    parts.add('分类=${category?.label ?? '全部'}');
    if (keyword.trim().isNotEmpty) parts.add('关键词=${keyword.trim()}');
    return parts.join(', ');
  }
}

class ClientLogEntry {
  const ClientLogEntry({
    required this.seq,
    required this.timestamp,
    required this.level,
    required this.category,
    required this.message,
    this.fields,
  });

  final int seq;
  final DateTime timestamp;
  final ClientLogLevel level;
  final ClientLogCategory category;
  final String message;
  final Map<String, Object?>? fields;

  String get formattedTime {
    final t = timestamp.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.'
        '${t.millisecond.toString().padLeft(3, '0')}';
  }

  String toTextLine() {
    final buffer = StringBuffer()
      ..write(formattedTime)
      ..write(' [')
      ..write(level.wireName.toUpperCase().padRight(5))
      ..write('] [')
      ..write(category.wireName)
      ..write('] ')
      ..write(message);
    final data = fields;
    if (data != null && data.isNotEmpty) {
      buffer
        ..write(' | ')
        ..write(jsonEncode(data));
    }
    return buffer.toString();
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'ts': timestamp.toIso8601String(),
    'level': level.wireName,
    'category': category.wireName,
    'message': message,
    if (fields != null && fields!.isNotEmpty) 'fields': fields,
  };

  static ClientLogEntry? tryParseLine(String line) {
    final text = line.trim();
    if (text.isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final rawTs = map['ts'];
      if (rawTs is! String || rawTs.trim().isEmpty) return null;
      final timestamp = DateTime.tryParse(rawTs);
      if (timestamp == null) return null;
      final rawMessage = map['message'];
      if (rawMessage is! String) return null;
      final rawFields = map['fields'];
      Map<String, Object?>? fields;
      if (rawFields is Map) {
        fields = rawFields.map(
          (key, value) => MapEntry(key.toString(), value as Object?),
        );
      }
      return ClientLogEntry(
        seq: 0,
        timestamp: timestamp.toLocal(),
        level: ClientLogLevel.parse(map['level']?.toString() ?? 'info'),
        category: ClientLogCategory.parse(
          map['category']?.toString() ?? 'app',
        ),
        message: rawMessage,
        fields: fields == null || fields.isEmpty ? null : fields,
      );
    } catch (_) {
      return null;
    }
  }
}

typedef ClientLogSaveHandler =
    Future<String?> Function({
      required String suggestedName,
      required String content,
      required String mimeType,
    });

class ClientLogExportResult {
  const ClientLogExportResult({
    required this.content,
    required this.suggestedName,
    this.savedPath,
    this.cancelled = false,
    this.error,
  });

  final String content;
  final String suggestedName;
  final String? savedPath;
  final bool cancelled;
  final String? error;

  bool get succeeded =>
      !cancelled && error == null && savedPath != null && savedPath!.isNotEmpty;
}

/// Persistent local log store for the MiniHomeMusic client.
///
/// Entries are kept in a bounded in-memory ring buffer and appended as JSON
/// lines to `client.log` under the application support directory. The file is
/// rotated when it grows past [maxFileBytes], keeping [maxRotatedFiles] older
/// files. Logging never throws and never blocks shutdown; persistence failures
/// are surfaced through [writeError] instead.
class ClientLogService extends ChangeNotifier {
  ClientLogService({
    Directory? directory,
    DateTime Function()? clock,
    this.maxEntries = 2000,
    this.maxFileBytes = 2 * 1024 * 1024,
    this.maxRotatedFiles = 2,
    ClientLogSaveHandler? saveHandler,
  }) : _directory = directory,
       _clock = clock ?? DateTime.now,
       _saveHandler = saveHandler;

  static final ClientLogService instance = ClientLogService();

  static const String logDirName = 'client_logs';
  static const String logFileName = 'client.log';

  final int maxEntries;
  final int maxFileBytes;
  final int maxRotatedFiles;
  final DateTime Function() _clock;
  ClientLogSaveHandler? _saveHandler;

  Directory? _directory;
  bool _initialized = false;
  Future<void>? _initialization;
  final List<ClientLogEntry> _entries = <ClientLogEntry>[];
  Future<void> _writeChain = Future<void>.value();
  int _nextSeq = 1;
  String? _writeError;
  int _exportCounter = 0;
  bool _disposed = false;

  bool get initialized => _initialized;
  String get directoryPath => _directory?.path ?? '';
  String? get writeError => _writeError;
  List<ClientLogEntry> get entries =>
      List<ClientLogEntry>.unmodifiable(_entries);
  ClientLogEntry? get lastEntry => _entries.isEmpty ? null : _entries.last;
  int get count => _entries.length;
  int get errorCount =>
      _entries.where((entry) => entry.level == ClientLogLevel.error).length;
  int get warningCount =>
      _entries.where((entry) => entry.level == ClientLogLevel.warn).length;
  int get totalBytes => _entries.fold(
    0,
    (sum, entry) => sum + utf8.encode(entry.toTextLine()).length,
  );
  int get exportCounter => _exportCounter;

  File get logFile =>
      File(p.join(_directory?.path ?? '', logFileName));

  File _rotatedFile(int index) =>
      File(p.join(_directory?.path ?? '', '$logFileName.$index'));

  /// Resolves the log directory (defaults to the application support
  /// directory), creates it and loads existing log entries.
  Future<void> initialize({Directory? directory}) {
    if (_initialized) return Future<void>.value();
    final pending = _initialization;
    if (pending != null) return pending;
    final future = _initializeWith(directory);
    _initialization = future;
    return future;
  }

  Future<void> _initializeWith(Directory? directory) async {
    Directory? target = directory ?? _directory;
    try {
      if (target == null) {
        final support = await getApplicationSupportDirectory();
        target = Directory(p.join(support.path, logDirName));
      }
      await target.create(recursive: true);
    } catch (e) {
      _writeError = '初始化日志目录失败：$e';
      _initialized = true;
      notifyListeners();
      return;
    }
    _directory = target;
    final early = List<ClientLogEntry>.of(_entries);
    final loaded = await _readExistingEntries();
    _entries
      ..clear()
      ..addAll(loaded)
      ..addAll(early);
    _trimMemory();
    _reindex();
    _initialized = true;
    // Persist entries logged before initialization finished.
    for (final entry in early) {
      _enqueueWrite(entry);
    }
    notifyListeners();
  }

  void setSaveHandler(ClientLogSaveHandler? handler) {
    _saveHandler = handler;
  }

  void debug(
    ClientLogCategory category,
    String message, {
    Map<String, Object?>? fields,
  }) => log(ClientLogLevel.debug, category, message, fields: fields);

  void info(
    ClientLogCategory category,
    String message, {
    Map<String, Object?>? fields,
  }) => log(ClientLogLevel.info, category, message, fields: fields);

  void warn(
    ClientLogCategory category,
    String message, {
    Map<String, Object?>? fields,
  }) => log(ClientLogLevel.warn, category, message, fields: fields);

  void error(
    ClientLogCategory category,
    String message, {
    Map<String, Object?>? fields,
  }) => log(ClientLogLevel.error, category, message, fields: fields);

  void log(
    ClientLogLevel level,
    ClientLogCategory category,
    String message, {
    Map<String, Object?>? fields,
  }) {
    if (_disposed) return;
    final safeMessage = _sanitizeText(message, maxLength: 2000);
    final safeFields = _sanitizeFields(fields);
    final entry = ClientLogEntry(
      seq: _nextSeq++,
      timestamp: _clock(),
      level: level,
      category: category,
      message: safeMessage,
      fields: safeFields,
    );
    _entries.add(entry);
    _trimMemory();
    _enqueueWrite(entry);
    notifyListeners();
  }

  /// Returns entries matching [filter] in chronological order (oldest first).
  List<ClientLogEntry> filtered([ClientLogFilter filter = const ClientLogFilter()]) {
    if (!filter.isActive) {
      return List<ClientLogEntry>.unmodifiable(_entries);
    }
    return _entries.where(filter.matches).toList(growable: false);
  }

  Future<void> clear() async {
    _entries.clear();
    _nextSeq = 1;
    notifyListeners();
    final dir = _directory;
    if (dir == null) return;
    _writeChain = _writeChain
        .then((_) async {
          for (var i = 0; i <= maxRotatedFiles; i++) {
            final file = i == 0 ? logFile : _rotatedFile(i);
            try {
              if (await file.exists()) await file.delete();
            } catch (_) {
              // Best-effort cleanup; a later write recreates the main file.
            }
          }
        })
        .catchError((Object e) {
          _writeError = '清空日志文件失败：$e';
        });
    await _writeChain;
  }

  Future<void> flush() async {
    try {
      await _writeChain;
    } catch (_) {
      // Errors are captured into writeError by the write chain.
    }
  }

  String buildExportContent({
    ClientLogExportFormat format = ClientLogExportFormat.text,
    ClientLogFilter filter = const ClientLogFilter(),
  }) {
    final list = filtered(filter);
    final exportedAt = _clock().toLocal().toIso8601String();
    final metadata = <String, Object?>{
      'client_version': kClientVersion,
      'platform': Platform.operatingSystem,
      'platform_version': Platform.operatingSystemVersion,
      'exported_at': exportedAt,
      'count': list.length,
      'filter': filter.toJson(),
      'log_directory': directoryPath,
      if (_writeError != null) 'log_write_error': _writeError,
    };
    if (format == ClientLogExportFormat.json) {
      return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        ...metadata,
        'entries': list.map((entry) => entry.toJson()).toList(growable: false),
      });
    }
    final buffer = StringBuffer()
      ..writeln('MiniHomeMusic 客户端日志')
      ..writeln('客户端版本: $kClientVersion')
      ..writeln('平台: ${Platform.operatingSystem} (${Platform.operatingSystemVersion})')
      ..writeln('导出时间: $exportedAt')
      ..writeln('筛选条件: ${filter.summary}')
      ..writeln('日志条数: ${list.length}')
      ..writeln('日志目录: ${directoryPath.isEmpty ? '（仅内存）' : directoryPath}');
    if (_writeError != null) {
      buffer.writeln('日志写入警告: $_writeError');
    }
    buffer.writeln('------------------------------------------------------------');
    for (final entry in list) {
      buffer.writeln(entry.toTextLine());
    }
    return buffer.toString();
  }

  String suggestedExportName(ClientLogExportFormat format) {
    final now = _clock().toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    final stamp =
        '${now.year.toString().padLeft(4, '0')}${two(now.month)}${two(now.day)}'
        '-${two(now.hour)}${two(now.minute)}${two(now.second)}';
    _exportCounter += 1;
    final suffix = _exportCounter > 1 ? '-$_exportCounter' : '';
    return 'minihomemusic-client-logs-$stamp$suffix.${format.extension}';
  }

  Future<ClientLogExportResult> exportToFile({
    ClientLogExportFormat format = ClientLogExportFormat.text,
    ClientLogFilter filter = const ClientLogFilter(),
  }) async {
    final content = buildExportContent(format: format, filter: filter);
    final name = suggestedExportName(format);
    final saver = _saveHandler ?? _defaultSaveHandler;
    try {
      final savedPath = await saver(
        suggestedName: name,
        content: content,
        mimeType: format.mimeType,
      );
      if (savedPath == null) {
        return ClientLogExportResult(
          content: content,
          suggestedName: name,
          cancelled: true,
        );
      }
      debug(
        ClientLogCategory.app,
        '导出客户端日志',
        fields: <String, Object?>{
          'format': format.extension,
          'entries': filtered(filter).length,
          'path': savedPath,
        },
      );
      return ClientLogExportResult(
        content: content,
        suggestedName: name,
        savedPath: savedPath,
      );
    } catch (e) {
      if (!_disposed) {
        error(
          ClientLogCategory.app,
          '导出客户端日志失败',
          fields: <String, Object?>{'format': format.extension, 'error': '$e'},
        );
      }
      return ClientLogExportResult(
        content: content,
        suggestedName: name,
        error: '$e',
      );
    }
  }

  Future<String?> _defaultSaveHandler({
    required String suggestedName,
    required String content,
    required String mimeType,
  }) {
    if (Platform.isAndroid) {
      return _saveOnAndroid(
        suggestedName: suggestedName,
        content: content,
        mimeType: mimeType,
      );
    }
    return _saveWithFileSelector(
      suggestedName: suggestedName,
      content: content,
      mimeType: mimeType,
    );
  }

  Future<String?> _saveOnAndroid({
    required String suggestedName,
    required String content,
    required String mimeType,
  }) async {
    const channel = MethodChannel('minihomemusic/client_logs');
    try {
      final saved = await channel.invokeMethod<String>('saveLogFile', <String, Object?>{
        'name': suggestedName,
        'content': content,
        'mime': mimeType,
      });
      if (saved != null && saved.trim().isNotEmpty) return saved;
    } on MissingPluginException {
      // Fall through to the app documents directory.
    } on PlatformException {
      // Fall through to the app documents directory.
    }
    final docs = await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(docs.path, 'client_log_export'));
    await exportDir.create(recursive: true);
    final file = File(p.join(exportDir.path, suggestedName));
    await file.writeAsString(content, flush: true);
    return file.path;
  }

  Future<String?> _saveWithFileSelector({
    required String suggestedName,
    required String content,
    required String mimeType,
  }) async {
    if (kIsWeb) return null;
    final extension = p.extension(suggestedName).replaceFirst('.', '');
    try {
      final location = await getSaveLocation(
        suggestedName: suggestedName,
        acceptedTypeGroups: <XTypeGroup>[
          XTypeGroup(
            label: '客户端日志',
            extensions: <String>[if (extension.isNotEmpty) extension],
            mimeTypes: <String>[mimeType],
          ),
        ],
      );
      if (location == null) return null;
      final file = XFile.fromData(
        Uint8List.fromList(utf8.encode(content)),
        mimeType: mimeType,
        name: suggestedName,
      );
      await file.saveTo(location.path);
      return location.path;
    } on UnimplementedError {
      return _fallbackSaveToDocuments(
        suggestedName: suggestedName,
        content: content,
      );
    } on MissingPluginException {
      return _fallbackSaveToDocuments(
        suggestedName: suggestedName,
        content: content,
      );
    }
  }

  Future<String> _fallbackSaveToDocuments({
    required String suggestedName,
    required String content,
  }) async {
    final docs = await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(docs.path, 'client_log_export'));
    await exportDir.create(recursive: true);
    final file = File(p.join(exportDir.path, suggestedName));
    await file.writeAsString(content, flush: true);
    return file.path;
  }

  Future<List<ClientLogEntry>> _readExistingEntries() async {
    final dir = _directory;
    if (dir == null) return const <ClientLogEntry>[];
    final files = <File>[
      for (var i = maxRotatedFiles; i >= 1; i--) _rotatedFile(i),
      logFile,
    ];
    final result = <ClientLogEntry>[];
    for (final file in files) {
      try {
        if (!await file.exists()) continue;
        final lines = await file.readAsLines();
        for (final line in lines) {
          final entry = ClientLogEntry.tryParseLine(line);
          if (entry != null) result.add(entry);
        }
      } catch (e) {
        _writeError = '读取历史日志失败（${p.basename(file.path)}）：$e';
      }
    }
    if (result.length > maxEntries) {
      return result.sublist(result.length - maxEntries);
    }
    return result;
  }

  void _reindex() {
    var seq = 1;
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      _entries[i] = ClientLogEntry(
        seq: seq++,
        timestamp: entry.timestamp,
        level: entry.level,
        category: entry.category,
        message: entry.message,
        fields: entry.fields,
      );
    }
    _nextSeq = seq;
  }

  void _trimMemory() {
    if (_entries.length <= maxEntries) return;
    _entries.removeRange(0, _entries.length - maxEntries);
  }

  void _enqueueWrite(ClientLogEntry entry) {
    if (!_initialized || _directory == null) return;
    final line = '${jsonEncode(entry.toJson())}\n';
    final bytes = utf8.encode(line);
    _writeChain = _writeChain
        .then((_) => _appendToFile(bytes))
        .catchError((Object e) {
          _writeError = '写入日志文件失败：$e';
        });
  }

  Future<void> _appendToFile(List<int> bytes) async {
    final dir = _directory;
    if (dir == null) return;
    await dir.create(recursive: true);
    final file = logFile;
    int existingLength = 0;
    try {
      if (await file.exists()) existingLength = await file.length();
    } catch (_) {
      existingLength = 0;
    }
    if (existingLength > 0 && existingLength + bytes.length > maxFileBytes) {
      await _rotate();
    }
    try {
      await file.writeAsBytes(bytes, mode: FileMode.append, flush: true);
      _writeError = null;
    } catch (e) {
      _writeError = '写入日志文件失败：$e';
    }
  }

  Future<void> _rotate() async {
    final dir = _directory;
    if (dir == null) return;
    try {
      final oldest = _rotatedFile(maxRotatedFiles);
      if (await oldest.exists()) await oldest.delete();
      for (var i = maxRotatedFiles - 1; i >= 1; i--) {
        final source = _rotatedFile(i);
        final target = _rotatedFile(i + 1);
        if (!await source.exists()) continue;
        if (await target.exists()) await target.delete();
        await source.rename(target.path);
      }
      final main = logFile;
      if (await main.exists()) {
        final target = _rotatedFile(1);
        if (await target.exists()) await target.delete();
        await main.rename(target.path);
      }
    } catch (e) {
      _writeError = '轮转日志文件失败：$e';
    }
  }

  static final RegExp _sessionCookiePattern = RegExp(
    r'mhm_session\s*=\s*[^;,\s]+',
    caseSensitive: false,
  );
  static final RegExp _quotedSecretPattern = RegExp(
    r'''"(cookie|set-cookie|password|passwd|secret|token|csrf|csrf_token|authorization|api[_-]?key|session)"\s*:\s*"[^"]*"''',
    caseSensitive: false,
  );
  static final RegExp _bareSecretPattern = RegExp(
    r'\b(cookie|set-cookie|password|passwd|secret|token|csrf|csrf_token|authorization|api[_-]?key|session)\b\s*[:=]\s*[^,;\s}]+',
    caseSensitive: false,
  );
  static const Set<String> _exactSensitiveKeys = <String>{
    'cookie',
    'set-cookie',
    'set_cookie',
    'password',
    'passwd',
    'pwd',
    'secret',
    'token',
    'csrf',
    'csrf_token',
    'csrftoken',
    'authorization',
    'api_key',
    'api-key',
    'apikey',
    'session',
    'sessionid',
    'session_id',
    'session_cookie',
  };

  static final RegExp _sensitiveKeyPattern = RegExp(
    r'(cookie|password|passwd|secret|token|csrf|authorization|api[_-]?key)',
    caseSensitive: false,
  );

  static String _sanitizeText(String input, {int maxLength = 800}) {
    var text = input;
    text = text.replaceAllMapped(
      _sessionCookiePattern,
      (match) => 'mhm_session=[REDACTED]',
    );
    text = text.replaceAllMapped(
      _quotedSecretPattern,
      (match) => '"${match.group(1)}":"[REDACTED]"',
    );
    text = text.replaceAllMapped(_bareSecretPattern, (match) {
      final key = match.group(1) ?? 'secret';
      return '$key=[REDACTED]';
    });
    if (text.length > maxLength) {
      text = '${text.substring(0, maxLength)}…（已截断）';
    }
    return text;
  }

  static bool _isSensitiveKey(String key) {
    final normalized = key.trim().toLowerCase();
    if (_exactSensitiveKeys.contains(normalized)) return true;
    if (normalized.endsWith('token') ||
        normalized.endsWith('password') ||
        normalized.endsWith('passwd') ||
        normalized.endsWith('secret') ||
        normalized.endsWith('cookie') ||
        normalized.endsWith('csrf')) {
      return true;
    }
    return _sensitiveKeyPattern.hasMatch(normalized) &&
        (normalized.endsWith('_key') || normalized.endsWith('key'));
  }

  static Map<String, Object?>? _sanitizeFields(
    Map<String, Object?>? fields,
  ) {
    if (fields == null || fields.isEmpty) return null;
    final out = <String, Object?>{};
    for (final entry in fields.entries) {
      final key = entry.key.toString();
      if (_isSensitiveKey(key)) {
        out[key] = '[REDACTED]';
        continue;
      }
      out[key] = _sanitizeValue(entry.value, key, 0);
    }
    return out.isEmpty ? null : out;
  }

  static Object? _sanitizeValue(Object? value, String key, int depth) {
    if (value == null) return null;
    if (depth > 4) return '…';
    if (value is num || value is bool) return value;
    if (value is String) {
      final limit = key == 'stack' ? 4000 : 800;
      return _sanitizeText(value, maxLength: limit);
    }
    if (value is Map) {
      final result = <String, Object?>{};
      var count = 0;
      for (final item in value.entries) {
        if (count >= 32) {
          result['…'] = '已截断';
          break;
        }
        count += 1;
        final childKey = item.key.toString();
        if (_isSensitiveKey(childKey)) {
          result[childKey] = '[REDACTED]';
        } else {
          result[childKey] = _sanitizeValue(item.value, childKey, depth + 1);
        }
      }
      return result;
    }
    if (value is Iterable) {
      final result = <Object?>[];
      var count = 0;
      for (final item in value) {
        if (count >= 32) {
          result.add('…');
          break;
        }
        count += 1;
        result.add(_sanitizeValue(item, key, depth + 1));
      }
      return result;
    }
    return _sanitizeText(value.toString(), maxLength: 500);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
