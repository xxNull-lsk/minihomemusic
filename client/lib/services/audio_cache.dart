import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../models/models.dart';
import 'audio_diagnostics.dart';
import 'client_log.dart';

typedef CacheProgressCallback = void Function(int received, int? total);
typedef CacheChunkCallback =
    FutureOr<void> Function(List<int> chunk, String contentType);
typedef CacheUriResolver = Uri? Function(String raw);
typedef CacheHeadersProvider = Map<String, String> Function();

class CacheDownloadException implements Exception {
  CacheDownloadException(
    this.message, {
    this.statusCode,
    this.aborted = false,
    this.network = false,
  });

  final String message;
  final int? statusCode;
  final bool aborted;
  final bool network;

  @override
  String toString() => message;
}

class CacheEntry {
  const CacheEntry({
    required this.key,
    required this.fileName,
    required this.trackId,
    required this.title,
    required this.artist,
    required this.contentType,
    required this.size,
    required this.lastAccessedMs,
    required this.createdAtMs,
  });

  final String key;
  final String fileName;
  final String trackId;
  final String title;
  final String artist;
  final String contentType;
  final int size;
  final int lastAccessedMs;
  final int createdAtMs;

  factory CacheEntry.fromJson(Map<String, dynamic> json) {
    return CacheEntry(
      key: asString(json['key']),
      fileName: asString(json['file_name']),
      trackId: asString(json['track_id']),
      title: asString(json['title']),
      artist: asString(json['artist']),
      contentType: asString(json['content_type']),
      size: asInt(json['size']),
      lastAccessedMs: asInt(json['last_accessed_ms']),
      createdAtMs: asInt(json['created_at_ms']),
    );
  }

  Map<String, dynamic> toJson() => {
    'key': key,
    'file_name': fileName,
    'track_id': trackId,
    'title': title,
    'artist': artist,
    'content_type': contentType,
    'size': size,
    'last_accessed_ms': lastAccessedMs,
    'created_at_ms': createdAtMs,
  };

  CacheEntry copyWith({int? lastAccessedMs, int? size}) {
    return CacheEntry(
      key: key,
      fileName: fileName,
      trackId: trackId,
      title: title,
      artist: artist,
      contentType: contentType,
      size: size ?? this.size,
      lastAccessedMs: lastAccessedMs ?? this.lastAccessedMs,
      createdAtMs: createdAtMs,
    );
  }
}

class CacheResult {
  const CacheResult({
    required this.entry,
    required this.path,
    required this.cacheHit,
  });

  final CacheEntry entry;
  final String path;
  final bool cacheHit;
}

class CacheSnapshot {
  const CacheSnapshot({
    required this.entries,
    required this.totalBytes,
    required this.maxBytes,
    required this.directoryPath,
  });

  final List<CacheEntry> entries;
  final int totalBytes;
  final int maxBytes;
  final String directoryPath;
}

class _DownloadListener {
  _DownloadListener(this.onProgress, this.onChunk);

  final CacheProgressCallback? onProgress;
  final CacheChunkCallback? onChunk;
}

class _DownloadTask {
  _DownloadTask(this.key);

  final String key;
  late Future<CacheResult> future;
  final abort = Completer<void>();
  final List<_DownloadListener> _listeners = <_DownloadListener>[];
  final List<Uint8List> _chunks = <Uint8List>[];
  int _received = 0;
  int? _total;
  String _contentType = '';
  Future<void> _serial = Future<void>.value();

  bool get hasChunkListener =>
      _listeners.any((listener) => listener.onChunk != null);

  int get received => _received;
  int? get total => _total;
  String get contentType => _contentType;

  void addListener(
    CacheProgressCallback? onProgress,
    CacheChunkCallback? onChunk,
  ) {
    if (onProgress == null && onChunk == null) return;
    _listeners.add(_DownloadListener(onProgress, onChunk));
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serial = _serial.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<void> updateProgress(int received, int? total) {
    return _serialized(() async {
      _received = received;
      _total = total;
      for (final listener in List<_DownloadListener>.of(_listeners)) {
        listener.onProgress?.call(received, total);
      }
    });
  }

  Future<void> publishChunk(
    Uint8List chunk,
    String contentType,
    int received,
    int? total,
  ) {
    return _serialized(() async {
      _chunks.add(chunk);
      _contentType = contentType;
      _received = received;
      _total = total;
      final snapshot = List<_DownloadListener>.of(_listeners);
      for (final listener in snapshot) {
        final onChunk = listener.onChunk;
        if (onChunk != null) {
          try {
            await onChunk(chunk, contentType);
          } on CacheDownloadException catch (error) {
            if (!error.aborted) rethrow;
            _listeners.remove(listener);
            if (_listeners.isEmpty) rethrow;
            continue;
          }
        }
        listener.onProgress?.call(received, total);
      }
    });
  }

  /// Attaches another caller to this in-flight download. Any bytes already
  /// received are replayed in order so streaming playback starts immediately
  /// instead of waiting for the whole file.
  Future<void> attach(
    CacheProgressCallback? onProgress,
    CacheChunkCallback? onChunk,
  ) {
    if (onProgress == null && onChunk == null) return Future<void>.value();
    return _serialized(() async {
      final replay = List<Uint8List>.of(_chunks);
      if (onProgress != null) {
        onProgress(_received, _total);
      }
      if (onChunk != null && replay.isNotEmpty && _contentType.isNotEmpty) {
        for (final chunk in replay) {
          await onChunk(chunk, _contentType);
        }
      }
      _listeners.add(_DownloadListener(onProgress, onChunk));
    });
  }
}

/// Persistent LRU cache for audio streams played by this client.
///
/// A cache hit plays a local file and performs no audio download at all.
/// Downloads are written to `<key>.part` with an accompanying `.part.json`
/// so interrupted transfers can resume with an HTTP Range request instead of
/// starting over from zero.
class AudioCache {
  AudioCache._({
    required this.directory,
    required http.Client client,
    required CacheUriResolver uriResolver,
    required CacheHeadersProvider headersProvider,
    required int maxBytes,
    required ClientLogService logger,
  }) : _client = client,
       _uriResolver = uriResolver,
       _headersProvider = headersProvider,
       _maxBytes = maxBytes,
       _logger = logger;

  static const int indexVersion = 1;
  static const int unlimitedBytes = -1;
  static const _maxPartAge = Duration(days: 14);

  final Directory directory;
  final http.Client _client;
  final CacheUriResolver _uriResolver;
  final CacheHeadersProvider _headersProvider;
  final ClientLogService _logger;

  final Map<String, CacheEntry> _entries = <String, CacheEntry>{};
  final Map<String, String> _keyMemo = <String, String>{};
  final Map<String, _DownloadTask> _inFlight = <String, _DownloadTask>{};

  int _maxBytes;
  int _epoch = 0;
  bool _closed = false;
  int _operations = 0;
  Completer<void>? _drained;
  Future<void> _persistChain = Future<void>.value();

  int get maxBytes => _maxBytes;
  bool get isUnlimited => _maxBytes < 0;
  int get totalBytes =>
      _entries.values.fold(0, (sum, entry) => sum + entry.size);
  int get count => _entries.length;

  static Future<AudioCache> open({
    required String directoryPath,
    required http.Client client,
    required CacheUriResolver uriResolver,
    required CacheHeadersProvider headersProvider,
    required int maxBytes,
    ClientLogService? logger,
  }) async {
    final dir = Directory(directoryPath);
    await dir.create(recursive: true);
    final cache = AudioCache._(
      directory: dir,
      client: client,
      uriResolver: uriResolver,
      headersProvider: headersProvider,
      maxBytes: maxBytes,
      logger: logger ?? ClientLogService.instance,
    );
    await cache._loadIndex();
    await cache._cleanOldParts();
    return cache;
  }

  File _indexFile() => File(p.join(directory.path, 'index.json'));
  File _entryFile(CacheEntry entry) =>
      File(p.join(directory.path, entry.fileName));
  File _partFile(String key) => File(p.join(directory.path, '$key.part'));
  File _partMetaFile(String key) =>
      File(p.join(directory.path, '$key.part.json'));

  String cacheKeyFor(Track track) {
    final memoKey = '${track.id}\u0000${track.streamUrl}';
    final existing = _keyMemo[memoKey];
    if (existing != null) return existing;
    final key = sha256
        .convert(utf8.encode('${track.id}|${track.streamUrl}'))
        .toString();
    _keyMemo[memoKey] = key;
    return key;
  }

  CacheEntry? entryFor(Track track) => _entries[cacheKeyFor(track)];

  bool isCached(Track track) => _entries.containsKey(cacheKeyFor(track));

  Future<void> _loadIndex() async {
    _entries.clear();
    final file = _indexFile();
    if (!await file.exists()) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      final list = decoded is Map
          ? asJsonList(decoded['entries'])
          : const <dynamic>[];
      var dirty = false;
      for (final raw in list) {
        final entry = CacheEntry.fromJson(asJsonMap(raw));
        if (entry.key.isEmpty || entry.fileName.isEmpty) {
          dirty = true;
          continue;
        }
        final entryFile = _entryFile(entry);
        if (!await entryFile.exists()) {
          dirty = true;
          continue;
        }
        final actualSize = await entryFile.length();
        if (actualSize <= 0) {
          await entryFile.delete().catchError((_) => entryFile);
          dirty = true;
          continue;
        }
        if (actualSize != entry.size) {
          _entries[entry.key] = entry.copyWith(size: actualSize);
          dirty = true;
        } else {
          _entries[entry.key] = entry;
        }
      }
      if (dirty) await _persistIndex();
    } catch (e) {
      // A damaged index is rebuilt by dropping unknown entries; audio files
      // remain available as ordinary cache misses and are replaced on demand.
      _logger.warn(
        ClientLogCategory.cache,
        '音频缓存索引损坏，已重置索引',
        fields: <String, Object?>{'error': '$e'},
      );
      _entries.clear();
      await _indexFile().delete().catchError((_) => _indexFile());
    }
  }

  Future<void> _cleanOldParts() async {
    final cutoff = DateTime.now().subtract(_maxPartAge).millisecondsSinceEpoch;
    try {
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.endsWith('.part') && !name.endsWith('.part.json')) continue;
        final stat = await entity.stat();
        if (stat.modified.millisecondsSinceEpoch < cutoff) {
          await entity.delete().catchError((_) => entity);
        }
      }
    } catch (e) {
      // Cleanup is best-effort.
      _logger.debug(
        ClientLogCategory.cache,
        '清理过期缓存临时文件失败',
        fields: <String, Object?>{'error': '$e'},
      );
    }
  }

  Future<void> _persistIndex() {
    final payload = jsonEncode({
      'version': indexVersion,
      'entries': _entries.values
          .map((entry) => entry.toJson())
          .toList(growable: false),
    });
    _persistChain = _persistChain
        .then((_) async {
          final indexFile = _indexFile();
          final temp = File('${indexFile.path}.tmp');
          await temp.writeAsString(payload, flush: true);
          if (Platform.isWindows && await indexFile.exists()) {
            await indexFile.delete();
          }
          await temp.rename(indexFile.path);
        })
        .catchError((Object e) {
          // Persistence failures must not break playback.
          _logger.warn(
            ClientLogCategory.cache,
            '音频缓存索引写入失败',
            fields: <String, Object?>{'error': '$e'},
          );
        });
    return _persistChain;
  }

  // The HTTP client is shared with cover downloads. Abort just our requests
  // and drain file writes before another cache opens this directory.
  Future<void> close() async {
    _closed = true;
    _epoch++;
    for (final task in _inFlight.values) {
      if (!task.abort.isCompleted) task.abort.complete();
    }
    if (_operations > 0) await (_drained ??= Completer<void>()).future;
    await _persistChain;
  }

  Future<T> _withSession<T>(Future<T> Function() action) async {
    _checkOpen();
    _operations++;
    try {
      return await action();
    } finally {
      if (--_operations == 0) _drained?.complete();
    }
  }

  void _checkOpen() {
    if (_closed) throw CacheDownloadException('缓存会话已结束', aborted: true);
  }

  Future<CacheResult> ensureCached(
    Track track, {
    CacheProgressCallback? onProgress,
    CacheChunkCallback? onChunk,
  }) => _withSession(() async {
    final key = cacheKeyFor(track);
    final existing = _entries[key];
    if (existing != null) {
      final file = _entryFile(existing);
      if (file.existsSync() && file.lengthSync() > 0) {
        if (await _looksLikeTextFile(file)) {
          _logger.warn(
            ClientLogCategory.cache,
            '缓存文件不是音频内容，删除并重新下载',
            fields: <String, Object?>{
              'track_id': track.id,
              'title': track.title,
              'file_name': existing.fileName,
              'size': existing.size,
            },
          );
          await _deleteIfExists(file);
          _entries.remove(key);
          unawaited(_persistIndex());
        } else {
          final touched = existing.copyWith(
            lastAccessedMs: DateTime.now().millisecondsSinceEpoch,
          );
          _entries[key] = touched;
          unawaited(_persistIndex());
          _logger.debug(
            ClientLogCategory.cache,
            '音频缓存命中',
            fields: <String, Object?>{
              'track_id': track.id,
              'title': track.title,
              'size': touched.size,
              'content_type': touched.contentType,
            },
          );
          return CacheResult(entry: touched, path: file.path, cacheHit: true);
        }
      } else {
        _entries.remove(key);
        unawaited(_persistIndex());
      }
    }

    _checkOpen();
    final running = _inFlight[key];
    if (running != null) {
      _logger.debug(
        ClientLogCategory.cache,
        '复用进行中的缓存下载',
        fields: <String, Object?>{'track_id': track.id, 'title': track.title},
      );
      await running.attach(onProgress, onChunk);
      return running.future;
    }

    final task = _DownloadTask(key);
    task.addListener(onProgress, onChunk);
    _inFlight[key] = task;
    task.future = _downloadAndStore(track, key, task).whenComplete(() {
      if (identical(_inFlight[key], task)) _inFlight.remove(key);
    });
    return task.future;
  });

  Future<CacheResult> _downloadAndStore(
    Track track,
    String key,
    _DownloadTask task,
  ) async {
    final resolved = _uriResolver(track.streamUrl);
    if (resolved == null) {
      _logger.warn(
        ClientLogCategory.cache,
        '歌曲没有可用的音频地址',
        fields: <String, Object?>{'track_id': track.id, 'title': track.title},
      );
      throw CacheDownloadException('歌曲没有可用的音频地址');
    }
    final headers = Map<String, String>.of(_headersProvider());
    final epoch = _epoch;
    final partFile = _partFile(key);
    final metaFile = _partMetaFile(key);
    final firstAttemptHadPartial =
        await partFile.exists() && await partFile.length() > 0;
    _logger.info(
      ClientLogCategory.cache,
      '开始下载音频',
      fields: <String, Object?>{
        'track_id': track.id,
        'title': track.title,
        'has_partial': firstAttemptHadPartial,
      },
    );
    try {
      return await _performDownload(
        track: track,
        key: key,
        uri: resolved,
        headers: headers,
        partFile: partFile,
        metaFile: metaFile,
        task: task,
        epoch: epoch,
      );
    } on CacheDownloadException catch (e) {
      _checkOpen();
      if (e.statusCode == 416 && firstAttemptHadPartial) {
        _logger.warn(
          ClientLogCategory.cache,
          '音频续传范围失效，重新下载',
          fields: <String, Object?>{'track_id': track.id, 'title': track.title},
        );
        await _deleteIfExists(partFile);
        await _deleteIfExists(metaFile);
        try {
          return await _performDownload(
            track: track,
            key: key,
            uri: resolved,
            headers: headers,
            partFile: partFile,
            metaFile: metaFile,
            task: task,
            epoch: epoch,
          );
        } on CacheDownloadException catch (retryError) {
          _logger.warn(
            ClientLogCategory.cache,
            '音频下载失败: ${retryError.message}',
            fields: <String, Object?>{
              'track_id': track.id,
              'title': track.title,
              if (retryError.statusCode != null)
                'status': retryError.statusCode,
              'aborted': retryError.aborted,
            },
          );
          rethrow;
        }
      }
      if (e.aborted) {
        _logger.debug(
          ClientLogCategory.cache,
          '音频下载已取消',
          fields: <String, Object?>{'track_id': track.id, 'title': track.title},
        );
      } else {
        _logger.warn(
          ClientLogCategory.cache,
          '音频下载失败: ${e.message}',
          fields: <String, Object?>{
            'track_id': track.id,
            'title': track.title,
            if (e.statusCode != null) 'status': e.statusCode,
          },
        );
      }
      rethrow;
    } catch (e, stackTrace) {
      _logger.error(
        ClientLogCategory.cache,
        '音频下载异常: $e',
        fields: <String, Object?>{
          'track_id': track.id,
          'title': track.title,
          'stack': stackTrace.toString(),
        },
      );
      rethrow;
    }
  }

  Future<CacheResult> _performDownload({
    required Track track,
    required String key,
    required Uri uri,
    required Map<String, String> headers,
    required File partFile,
    required File metaFile,
    required _DownloadTask task,
    required int epoch,
  }) async {
    final meta = await _readPartMeta(metaFile);
    final metaMatchesUrl = meta != null && meta.url == uri.toString();
    if (!metaMatchesUrl) {
      await _deleteIfExists(partFile);
      await _deleteIfExists(metaFile);
    }

    var existingBytes = await partFile.exists() ? await partFile.length() : 0;
    if (existingBytes > 0 && task.hasChunkListener) {
      await _deleteIfExists(partFile);
      await _deleteIfExists(metaFile);
      existingBytes = 0;
    }
    if (existingBytes <= 0) await _deleteIfExists(partFile);
    _checkOpen();
    final request = http.AbortableRequest(
      'GET',
      uri,
      abortTrigger: task.abort.future,
    );
    request.headers.addAll(headers);
    request.headers['Accept-Encoding'] = 'identity';
    if (existingBytes > 0) {
      request.headers['Range'] = 'bytes=$existingBytes-';
    }

    http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 45));
    } on http.RequestAbortedException {
      throw CacheDownloadException('缓存会话已结束', aborted: true);
    } on TimeoutException {
      throw CacheDownloadException('连接音频服务器超时，请稍后重试', network: true);
    } on SocketException {
      throw CacheDownloadException('无法连接音频服务器，请检查网络', network: true);
    } on http.ClientException {
      throw CacheDownloadException('音频下载失败，请检查网络', network: true);
    }

    _checkOpen();
    var contentType =
        response.headers['content-type'] ?? meta?.contentType ?? '';
    int? total;
    var append = false;

    if (response.statusCode == 206) {
      final rangeHeader = response.headers['content-range'] ?? '';
      final range = RegExp(
        r'bytes\s+(\d+)-(\d+)/(\d+|\*)',
      ).firstMatch(rangeHeader);
      if (range == null ||
          int.tryParse(range.group(1) ?? '') != existingBytes) {
        await response.stream.drain<void>().catchError((_) {});
        await _deleteIfExists(partFile);
        await _deleteIfExists(metaFile);
        return _performDownload(
          track: track,
          key: key,
          uri: uri,
          headers: headers,
          partFile: partFile,
          metaFile: metaFile,
          task: task,
          epoch: epoch,
        );
      }
      final totalValue = int.tryParse(range.group(3) ?? '');
      total = totalValue ?? meta?.total;
      append = existingBytes > 0;
      _logger.info(
        ClientLogCategory.cache,
        '音频断点续传',
        fields: <String, Object?>{
          'track_id': track.id,
          'title': track.title,
          'existing_bytes': existingBytes,
          'total': total,
        },
      );
    } else if (response.statusCode == 200) {
      total =
          response.contentLength ??
          int.tryParse(response.headers['content-length'] ?? '');
      if (existingBytes > 0) {
        _logger.debug(
          ClientLogCategory.cache,
          '服务器返回完整音频，重新开始写入',
          fields: <String, Object?>{
            'track_id': track.id,
            'title': track.title,
            'dropped_bytes': existingBytes,
          },
        );
        await _deleteIfExists(partFile);
        existingBytes = 0;
      }
      append = false;
    } else {
      await response.stream.drain<void>().catchError((_) {});
      final status = response.statusCode;
      if (status == 401) {
        throw CacheDownloadException('登录已过期，请重新登录后再试', statusCode: status);
      }
      if (status == 404) {
        throw CacheDownloadException('服务器上没有找到这首歌的音频', statusCode: status);
      }
      if (status == 416) {
        throw CacheDownloadException('音频缓存续传范围无效', statusCode: status);
      }
      throw CacheDownloadException(
        '音频缓存下载失败（HTTP $status）',
        statusCode: status,
      );
    }

    final normalizedContentType = contentType
        .split(';')
        .first
        .trim()
        .toLowerCase();
    if (normalizedContentType == 'text/html' ||
        normalizedContentType == 'application/xhtml+xml' ||
        normalizedContentType == 'application/json' ||
        normalizedContentType == 'text/xml' ||
        normalizedContentType == 'application/xml') {
      await response.stream.drain<void>().catchError((_) {});
      await _deleteIfExists(partFile);
      await _deleteIfExists(metaFile);
      _logger.warn(
        ClientLogCategory.cache,
        '音频地址返回了非音频内容',
        fields: <String, Object?>{
          'track_id': track.id,
          'title': track.title,
          'content_type': contentType,
        },
      );
      throw CacheDownloadException('音频地址返回了非音频内容（$contentType）');
    }

    await directory.create(recursive: true);
    await _writePartMeta(
      metaFile,
      _PartMeta(url: uri.toString(), contentType: contentType, total: total),
    );

    final sink = partFile.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    var received = existingBytes;
    if (existingBytes > 0) {
      final prefix = await partFile.readAsBytes();
      await task.publishChunk(prefix, contentType, existingBytes, total);
    } else {
      await task.updateProgress(received, total);
    }
    var writeError = false;
    try {
      await for (final chunk in response.stream) {
        if (epoch != _epoch) {
          throw CacheDownloadException('缓存已清理，下载已取消', aborted: true);
        }
        final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
        sink.add(bytes);
        received += bytes.length;
        await task.publishChunk(bytes, contentType, received, total);
      }
      await sink.flush();
    } on CacheDownloadException {
      writeError = true;
      rethrow;
    } catch (_) {
      writeError = true;
      throw CacheDownloadException('音频下载中断，可重试继续缓存');
    } finally {
      await sink.close().catchError((_) {});
      if (writeError) {
        // Keep the partial file and metadata so the next attempt can use Range.
        await _writePartMeta(
          metaFile,
          _PartMeta(
            url: uri.toString(),
            contentType: contentType,
            total: total,
          ),
        ).catchError((_) {});
      }
    }

    if (epoch != _epoch) {
      await _deleteIfExists(partFile);
      await _deleteIfExists(metaFile);
      throw CacheDownloadException('缓存已清理，下载已取消', aborted: true);
    }

    final actualSize = await partFile.length();
    final expected = total;
    if (expected != null && expected > 0 && actualSize != expected) {
      throw CacheDownloadException('音频下载中断，可重试继续缓存');
    }
    if (actualSize <= 0) {
      await _deleteIfExists(partFile);
      await _deleteIfExists(metaFile);
      throw CacheDownloadException('下载到的音频文件为空');
    }
    final header = await _readFileHeader(partFile);
    if (looksLikeTextResponse(header)) {
      await _deleteIfExists(partFile);
      await _deleteIfExists(metaFile);
      _logger.warn(
        ClientLogCategory.cache,
        '下载到的内容不是音频，可能为错误页面或损坏数据',
        fields: <String, Object?>{
          'track_id': track.id,
          'title': track.title,
          'content_type': contentType,
          'size': actualSize,
          'detected': detectAudioContainer(header).label,
        },
      );
      throw CacheDownloadException('下载到的内容不是音频文件，请稍后重试');
    }

    final extension = _extensionFor(contentType, uri);
    final fileName = '$key.$extension';
    final finalFile = File(p.join(directory.path, fileName));
    if (await finalFile.exists()) await finalFile.delete();
    await partFile.rename(finalFile.path);
    await _deleteIfExists(metaFile);

    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = CacheEntry(
      key: key,
      fileName: fileName,
      trackId: track.id,
      title: track.title,
      artist: track.artist,
      contentType: contentType,
      size: actualSize,
      lastAccessedMs: now,
      createdAtMs: now,
    );
    _entries[key] = entry;
    await _persistIndex();
    _logger.info(
      ClientLogCategory.cache,
      '音频下载完成',
      fields: <String, Object?>{
        'track_id': track.id,
        'title': track.title,
        'size': actualSize,
        'content_type': contentType,
        'file_name': fileName,
      },
    );
    await _evict(protectKey: key);
    return CacheResult(entry: entry, path: finalFile.path, cacheHit: false);
  }

  Future<_PartMeta?> _readPartMeta(File file) async {
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      return _PartMeta(
        url: asString(decoded['url']),
        contentType: asString(decoded['content_type']),
        total: decoded['total'] == null ? null : asInt(decoded['total']),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writePartMeta(File file, _PartMeta meta) async {
    await file.writeAsString(
      jsonEncode({
        'url': meta.url,
        'content_type': meta.contentType,
        'total': meta.total,
      }),
      flush: true,
    );
  }

  Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  Future<Uint8List> _readFileHeader(File file) async {
    RandomAccessFile? raf;
    try {
      raf = await file.open();
      return await raf.read(64);
    } catch (_) {
      return Uint8List(0);
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  Future<bool> _looksLikeTextFile(File file) async {
    final header = await _readFileHeader(file);
    return looksLikeTextResponse(header);
  }

  static String _extensionFor(String contentType, Uri uri) {
    final normalized = contentType.split(';').first.trim().toLowerCase();
    const mimeExtensions = <String, String>{
      'audio/mpeg': 'mp3',
      'audio/mp3': 'mp3',
      'audio/flac': 'flac',
      'audio/x-flac': 'flac',
      'audio/mp4': 'm4a',
      'audio/x-m4a': 'm4a',
      'audio/m4a': 'm4a',
      'audio/aac': 'aac',
      'audio/aacp': 'aac',
      'audio/wav': 'wav',
      'audio/x-wav': 'wav',
      'audio/wave': 'wav',
      'audio/ogg': 'ogg',
      'application/ogg': 'ogg',
      'audio/opus': 'opus',
      'audio/webm': 'webm',
    };
    final mapped = mimeExtensions[normalized];
    if (mapped != null) return mapped;

    const allowed = <String>{
      'mp3',
      'flac',
      'm4a',
      'mp4',
      'aac',
      'wav',
      'ogg',
      'opus',
      'webm',
    };
    final segments = uri.pathSegments;
    if (segments.isNotEmpty) {
      final ext = p
          .extension(segments.last)
          .replaceFirst('.', '')
          .toLowerCase();
      if (allowed.contains(ext)) return ext;
    }
    return 'mp3';
  }

  Future<void> _evict({
    required String protectKey,
    Set<String> extraProtect = const {},
  }) async {
    var total = totalBytes;
    if (isUnlimited || total <= _maxBytes) return;
    final candidates =
        _entries.values
            .where(
              (entry) =>
                  entry.key != protectKey && !extraProtect.contains(entry.key),
            )
            .toList()
          ..sort((a, b) => a.lastAccessedMs.compareTo(b.lastAccessedMs));
    var changed = false;
    var removedCount = 0;
    var removedBytes = 0;
    for (final candidate in candidates) {
      if (total <= _maxBytes) break;
      await _deleteIfExists(_entryFile(candidate));
      _entries.remove(candidate.key);
      total -= candidate.size;
      removedCount += 1;
      removedBytes += candidate.size;
      changed = true;
      _logger.info(
        ClientLogCategory.cache,
        'LRU 淘汰缓存条目',
        fields: <String, Object?>{
          'track_id': candidate.trackId,
          'title': candidate.title,
          'size': candidate.size,
        },
      );
    }
    if (changed) {
      _logger.info(
        ClientLogCategory.cache,
        '缓存空间已清理',
        fields: <String, Object?>{
          'removed_count': removedCount,
          'removed_bytes': removedBytes,
          'total_bytes': total,
          'limit_bytes': _maxBytes,
        },
      );
      await _persistIndex();
    }
  }

  Future<void> setMaxBytes(int value) => _withSession(() async {
    _maxBytes = value < 0 ? unlimitedBytes : value;
    _logger.info(
      ClientLogCategory.cache,
      '调整缓存空间上限',
      fields: <String, Object?>{
        'limit_bytes': _maxBytes,
        'unlimited': isUnlimited,
      },
    );
    await _evict(protectKey: '', extraProtect: _inFlight.keys.toSet());
  });

  Future<void> remove(String key) => _withSession(() async {
    final entry = _entries.remove(key);
    if (entry == null) return;
    await _deleteIfExists(_entryFile(entry));
    await _persistIndex();
    _logger.info(
      ClientLogCategory.cache,
      '删除缓存条目',
      fields: <String, Object?>{
        'track_id': entry.trackId,
        'title': entry.title,
        'size': entry.size,
      },
    );
  });

  Future<void> clear() => _withSession(() async {
    final removedCount = _entries.length;
    _epoch += 1;
    _entries.clear();
    _keyMemo.clear();
    await _persistChain;
    try {
      if (await directory.exists()) {
        await for (final entity in directory.list()) {
          if (entity is! File) continue;
          try {
            await entity.delete();
          } catch (_) {
            // Ignore files kept open by an OS or an in-flight download.
          }
        }
      }
    } catch (e) {
      // Best-effort clear.
      _logger.debug(
        ClientLogCategory.cache,
        '清理缓存目录文件失败',
        fields: <String, Object?>{'error': '$e'},
      );
    }
    await _persistIndex();
    _logger.info(
      ClientLogCategory.cache,
      '已清空音频缓存',
      fields: <String, Object?>{'removed_count': removedCount},
    );
  });

  CacheSnapshot snapshot() {
    final list = _entries.values.toList()
      ..sort((a, b) => b.lastAccessedMs.compareTo(a.lastAccessedMs));
    return CacheSnapshot(
      entries: list,
      totalBytes: totalBytes,
      maxBytes: _maxBytes,
      directoryPath: directory.path,
    );
  }
}

class _PartMeta {
  const _PartMeta({required this.url, required this.contentType, this.total});

  final String url;
  final String contentType;
  final int? total;
}
