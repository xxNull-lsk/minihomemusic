import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/services/audio_cache.dart';

Track _track(String id, {String title = '测试歌曲', String? streamUrl}) {
  return Track(
    id: id,
    type: 'local',
    title: title,
    artist: '测试歌手',
    duration: 180,
    streamUrl: streamUrl ?? '/api/stream/local?id=$id',
  );
}

Uint8List _payload(int size, {int seed = 1}) {
  return Uint8List.fromList(
    List<int>.generate(size, (index) => (index * seed + seed) % 251),
  );
}

Future<AudioCache> _openCache(
  Directory dir,
  http.Client client, {
  int maxBytes = 1024 * 1024,
}) {
  return AudioCache.open(
    directoryPath: dir.path,
    client: client,
    uriResolver: (raw) => Uri.parse('http://music.test:8090$raw'),
    headersProvider: () => const <String, String>{
      'Cookie': 'mhm_session=cookie',
    },
    maxBytes: maxBytes,
  );
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mhm_cache_test_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test(
    'downloads once, then serves cache hits and persists across reopen',
    () async {
      final bytes = _payload(4096);
      final hits = <String, int>{};
      final cookies = <String?>[];
      final client = MockClient((request) async {
        cookies.add(request.headers['cookie']);
        final id = request.url.queryParameters['id']!;
        hits[id] = (hits[id] ?? 0) + 1;
        return http.Response.bytes(
          bytes,
          200,
          headers: <String, String>{
            'content-type': 'audio/mpeg',
            'content-length': '${bytes.length}',
          },
        );
      });
      final track = _track('local:a', title: '晚风');
      final progress = <List<int?>>[];
      final cache = await _openCache(dir, client);

      final first = await cache.ensureCached(
        track,
        onProgress: (received, total) => progress.add(<int?>[received, total]),
      );
      expect(first.cacheHit, isFalse);
      expect(first.entry.title, '晚风');
      expect(first.entry.artist, '测试歌手');
      expect(first.entry.contentType, contains('audio/mpeg'));
      expect(first.entry.size, bytes.length);
      expect(first.path.endsWith('.mp3'), isTrue);
      expect(await File(first.path).readAsBytes(), bytes);
      expect(cookies.single, 'mhm_session=cookie');
      expect(progress.last, <int?>[bytes.length, bytes.length]);
      expect(progress.every((item) => item[1] == bytes.length), isTrue);
      expect(cache.totalBytes, bytes.length);
      expect(cache.isCached(track), isTrue);

      final second = await cache.ensureCached(track);
      expect(second.cacheHit, isTrue);
      expect(second.path, first.path);
      expect(hits[track.id], 1);

      // Reopening from disk must keep the cache entry without touching network.
      final reopened = await _openCache(dir, client);
      expect(reopened.isCached(track), isTrue);
      expect(reopened.totalBytes, bytes.length);
      final third = await reopened.ensureCached(track);
      expect(third.cacheHit, isTrue);
      expect(third.path, first.path);
      expect(hits[track.id], 1);
    },
  );

  test('Range retry keeps the original session headers', () async {
    final track = _track('local:retry');
    final interrupted = await _openCache(dir, _FailFirstClient(_payload(100)));
    await expectLater(
      interrupted.ensureCached(track),
      throwsA(isA<CacheDownloadException>()),
    );
    await interrupted.close();
    var cookie = 'old';
    final cookies = <String?>[];
    final cache = await AudioCache.open(
      directoryPath: dir.path,
      client: MockClient((request) async {
        cookies.add(request.headers['cookie']);
        if (cookies.length == 1) {
          expect(request.headers['range'], 'bytes=40-');
          cookie = 'new';
          return http.Response('', 416);
        }
        return http.Response.bytes(_payload(100), 200);
      }),
      uriResolver: (raw) => Uri.parse('http://music.test:8090$raw'),
      headersProvider: () => {'Cookie': cookie},
      maxBytes: 1024,
    );
    await cache.ensureCached(track);
    expect(cookies, ['old', 'old']);
  });

  test('closing a cache prevents late writes after switching modes', () async {
    final pending = Completer<http.Response>();
    final started = Completer<void>();
    final client = MockClient((request) async {
      if (!started.isCompleted) {
        started.complete();
        return pending.future;
      }
      return http.Response.bytes(_payload(100), 200);
    });
    final old = await _openCache(dir, client);
    final track = _track('local:old');
    final aborted = throwsA(
      isA<CacheDownloadException>().having((e) => e.aborted, 'aborted', true),
    );
    final download = expectLater(old.ensureCached(track), aborted);
    await started.future;
    final closing = old.close();
    pending.complete(http.Response.bytes(_payload(100), 200));
    await Future.wait([download, closing]);
    final current = await _openCache(dir, client);
    final next = _track('local:new');
    await current.ensureCached(next);
    await expectLater(old.ensureCached(track), aborted);
    final reopened = await _openCache(dir, client);
    expect(reopened.isCached(track), isFalse);
    expect(reopened.isCached(next), isTrue);
  });

  test('deduplicates concurrent requests for the same track', () async {
    final bytes = _payload(2048);
    var hits = 0;
    final client = MockClient((request) async {
      hits += 1;
      await Future<void>.delayed(const Duration(milliseconds: 25));
      return http.Response.bytes(
        bytes,
        200,
        headers: <String, String>{
          'content-type': 'audio/mpeg',
          'content-length': '${bytes.length}',
        },
      );
    });
    final cache = await _openCache(dir, client);
    final track = _track('local:concurrent');
    final results = await Future.wait(<Future<CacheResult>>[
      cache.ensureCached(track),
      cache.ensureCached(track),
      cache.ensureCached(track),
    ]);
    expect(hits, 1);
    expect(results.map((result) => result.path).toSet().length, 1);
    expect(results.every((result) => File(result.path).existsSync()), isTrue);
  });

  test(
    'a late streaming listener receives already-downloaded chunks and remaining bytes',
    () async {
      final bytes = _payload(2048, seed: 3);
      final streamController = StreamController<List<int>>();
      final requestStarted = Completer<void>();
      final client = MockClient.streaming((request, bodyStream) async {
        if (!requestStarted.isCompleted) requestStarted.complete();
        return http.StreamedResponse(
          streamController.stream,
          200,
          contentLength: bytes.length,
          headers: <String, String>{
            'content-type': 'audio/mpeg',
            'content-length': '${bytes.length}',
          },
        );
      });
      final cache = await _openCache(dir, client);
      final track = _track('local:late-join');

      final firstProgress = <List<int?>>[];
      final firstFuture = cache.ensureCached(
        track,
        onProgress: (received, total) =>
            firstProgress.add(<int?>[received, total]),
      );
      await requestStarted.future;
      streamController.add(bytes.sublist(0, 512));
      for (var i = 0; i < 100; i++) {
        if (firstProgress.any((entry) => entry[0] == 512)) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(firstProgress.any((entry) => entry[0] == 512), isTrue);

      final streamed = <int>[];
      final secondProgress = <List<int?>>[];
      final secondFuture = cache.ensureCached(
        track,
        onProgress: (received, total) =>
            secondProgress.add(<int?>[received, total]),
        onChunk: (chunk, contentType) async {
          streamed.addAll(chunk);
        },
      );
      for (var i = 0; i < 100 && streamed.length < 512; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(streamed.length, 512);
      expect(secondProgress.first, <int?>[512, bytes.length]);

      streamController.add(bytes.sublist(512, 1200));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      streamController.add(bytes.sublist(1200));
      await streamController.close();

      final results = await Future.wait(<Future<CacheResult>>[
        firstFuture,
        secondFuture,
      ]);
      expect(streamed, bytes);
      expect(secondProgress.last, <int?>[bytes.length, bytes.length]);
      expect(results[0].path, results[1].path);
      expect(await File(results[0].path).readAsBytes(), bytes);
    },
  );

  test('resumes an interrupted part file with a Range request', () async {
    final bytes = _payload(100, seed: 7);
    final client = _FailFirstClient(bytes);
    final cache = await _openCache(dir, client);
    final track = _track('local:resume');

    await expectLater(
      cache.ensureCached(track),
      throwsA(isA<CacheDownloadException>()),
    );
    expect(client.ranges.first, isNull);
    expect(cache.isCached(track), isFalse);
    final partFiles = dir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.part'))
        .toList(growable: false);
    expect(partFiles.single.lengthSync(), 40);

    final progress = <List<int?>>[];
    final result = await cache.ensureCached(
      track,
      onProgress: (received, total) => progress.add(<int?>[received, total]),
    );
    expect(client.ranges, <String?>[null, 'bytes=40-']);
    expect(result.cacheHit, isFalse);
    expect(result.entry.size, 100);
    expect(await File(result.path).readAsBytes(), bytes);
    expect(progress.last, <int?>[100, 100]);
    expect(
      dir.listSync().whereType<File>().where(
        (file) => file.path.endsWith('.part'),
      ),
      isEmpty,
    );
  });

  test(
    'evicts least recently used entries when the limit is reached',
    () async {
      const perTrack = 100;
      final bytesA = _payload(perTrack, seed: 1);
      final bytesB = _payload(perTrack, seed: 3);
      final client = MockClient((request) async {
        final id = request.url.queryParameters['id']!;
        final data = id == 'local:a' ? bytesA : bytesB;
        return http.Response.bytes(
          data,
          200,
          headers: <String, String>{
            'content-type': 'audio/mpeg',
            'content-length': '${data.length}',
          },
        );
      });
      final cache = await _openCache(dir, client, maxBytes: 150);
      final trackA = _track('local:a');
      final trackB = _track('local:b');

      await cache.ensureCached(trackA);
      expect(cache.isCached(trackA), isTrue);
      expect(cache.isCached(trackB), isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 10));
      await cache.ensureCached(trackB);
      expect(cache.isCached(trackB), isTrue);
      expect(
        cache.isCached(trackA),
        isFalse,
        reason: 'oldest entry should be evicted',
      );
      expect(cache.totalBytes, perTrack);

      await Future<void>.delayed(const Duration(milliseconds: 10));
      await cache.ensureCached(trackA);
      expect(cache.isCached(trackA), isTrue);
      expect(
        cache.isCached(trackB),
        isFalse,
        reason: 'LRU order should move A ahead of B',
      );
      expect(cache.totalBytes, perTrack);
    },
  );

  test('re-downloads when a cached file disappears', () async {
    final bytes = _payload(512);
    var hits = 0;
    final client = MockClient((request) async {
      hits += 1;
      return http.Response.bytes(
        bytes,
        200,
        headers: <String, String>{
          'content-type': 'audio/mpeg',
          'content-length': '${bytes.length}',
        },
      );
    });
    final cache = await _openCache(dir, client);
    final track = _track('local:gone');
    final first = await cache.ensureCached(track);
    await File(first.path).delete();
    expect(cache.isCached(track), isTrue); // in-memory index until next ensure

    final second = await cache.ensureCached(track);
    expect(second.cacheHit, isFalse);
    expect(second.path, first.path);
    expect(hits, 2);
    expect(File(second.path).existsSync(), isTrue);
  });

  test('clears cache files and entries', () async {
    final bytes = _payload(600);
    final client = MockClient((request) async {
      return http.Response.bytes(
        bytes,
        200,
        headers: <String, String>{
          'content-type': 'audio/mpeg',
          'content-length': '${bytes.length}',
        },
      );
    });
    final cache = await _openCache(dir, client);
    await cache.ensureCached(_track('local:a'));
    await cache.ensureCached(_track('local:b'));
    expect(cache.count, 2);

    await cache.clear();
    expect(cache.count, 0);
    expect(cache.totalBytes, 0);
    expect(cache.isCached(_track('local:a')), isFalse);
    final audioFiles = dir.listSync().whereType<File>().where(
      (file) => !file.path.endsWith('.json'),
    );
    expect(audioFiles, isEmpty);

    // A new instance sees an empty index too.
    final reopened = await _openCache(dir, client);
    expect(reopened.count, 0);
  });

  test('surfaces HTTP 401 so the controller can return to login', () async {
    final client = MockClient((request) async {
      return http.Response(
        '{"error":"请先登录","code":"unauthorized"}',
        401,
        headers: <String, String>{'content-type': 'application/json'},
      );
    });
    final cache = await _openCache(dir, client);
    await expectLater(
      cache.ensureCached(_track('local:unauthorized')),
      throwsA(
        isA<CacheDownloadException>()
            .having((error) => error.statusCode, 'statusCode', 401)
            .having((error) => error.aborted, 'aborted', isFalse),
      ),
    );
    expect(cache.count, 0);
  });

  test('rejects HTML error pages returned by the audio endpoint', () async {
    final client = MockClient((request) async {
      return http.Response(
        '<html><body>502 Bad Gateway</body></html>',
        200,
        headers: <String, String>{
          'content-type': 'text/html; charset=utf-8',
        },
      );
    });
    final cache = await _openCache(dir, client);
    await expectLater(
      cache.ensureCached(_track('local:html')),
      throwsA(
        isA<CacheDownloadException>().having(
          (error) => error.message,
          'message',
          contains('非音频内容'),
        ),
      ),
    );
    expect(cache.count, 0);
    final leftover = dir
        .listSync()
        .whereType<File>()
        .where((file) => !file.path.endsWith('.json'));
    expect(leftover, isEmpty);
  });

  test('rejects JSON/text payload disguised as audio', () async {
    final client = MockClient((request) async {
      return http.Response(
        '  {"error":"upstream failed"}',
        200,
        headers: <String, String>{'content-type': 'audio/mpeg'},
      );
    });
    final cache = await _openCache(dir, client);
    await expectLater(
      cache.ensureCached(_track('local:json')),
      throwsA(
        isA<CacheDownloadException>().having(
          (error) => error.message,
          'message',
          contains('不是音频文件'),
        ),
      ),
    );
    expect(cache.count, 0);
    final leftover = dir
        .listSync()
        .whereType<File>()
        .where((file) => !file.path.endsWith('.json'));
    expect(leftover, isEmpty);
  });

  test('discards a cached text file and downloads the track again', () async {
    final bytes = _payload(256);
    final downloads = <String, int>{};
    final client = MockClient((request) async {
      final id = request.url.queryParameters['id']!;
      downloads[id] = (downloads[id] ?? 0) + 1;
      return http.Response.bytes(
        bytes,
        200,
        headers: <String, String>{
          'content-type': 'audio/mpeg',
          'content-length': '${bytes.length}',
        },
      );
    });
    final track = _track('local:corrupt');
    final cache = await _openCache(dir, client);
    final first = await cache.ensureCached(track);
    expect(first.cacheHit, isFalse);
    await File(first.path).writeAsBytes(
      Uint8List.fromList('<html><body>cached error</body></html>'.codeUnits),
    );

    final second = await cache.ensureCached(track);
    expect(second.cacheHit, isFalse);
    expect(downloads[track.id], 2);
    expect(await File(second.path).readAsBytes(), bytes);
  });

  test('unlimited cache keeps all entries until a finite limit is applied', () async {
    final bytesA = _payload(60, seed: 1);
    final bytesB = _payload(60, seed: 3);
    final client = MockClient((request) async {
      final id = request.url.queryParameters['id']!;
      final data = id == 'local:a' ? bytesA : bytesB;
      return http.Response.bytes(
        data,
        200,
        headers: <String, String>{
          'content-type': 'audio/mpeg',
          'content-length': '${data.length}',
        },
      );
    });
    final cache = await _openCache(
      dir,
      client,
      maxBytes: AudioCache.unlimitedBytes,
    );
    final trackA = _track('local:a');
    final trackB = _track('local:b');

    await cache.ensureCached(trackA);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await cache.ensureCached(trackB);
    expect(cache.isUnlimited, isTrue);
    expect(cache.isCached(trackA), isTrue);
    expect(cache.isCached(trackB), isTrue);
    expect(cache.totalBytes, 120);

    await cache.setMaxBytes(100);
    expect(cache.isUnlimited, isFalse);
    expect(cache.isCached(trackA), isFalse);
    expect(cache.isCached(trackB), isTrue);
    expect(cache.totalBytes, 60);

    await cache.setMaxBytes(AudioCache.unlimitedBytes);
    expect(cache.isUnlimited, isTrue);
    await cache.ensureCached(trackA);
    expect(cache.isCached(trackA), isTrue);
    expect(cache.isCached(trackB), isTrue);
  });
}

class _FailFirstClient extends http.BaseClient {
  _FailFirstClient(this.bytes);

  final Uint8List bytes;
  int calls = 0;
  final List<String?> ranges = <String?>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls += 1;
    ranges.add(request.headers['range']);
    if (calls == 1) {
      final controller = StreamController<List<int>>();
      scheduleMicrotask(() {
        controller.add(bytes.sublist(0, 40));
        controller.addError(const SocketException('connection reset'));
        controller.close();
      });
      return http.StreamedResponse(
        controller.stream,
        200,
        contentLength: bytes.length,
        headers: <String, String>{
          'content-type': 'audio/mpeg',
          'content-length': '${bytes.length}',
        },
      );
    }
    expect(request.headers['range'], 'bytes=40-');
    final remaining = bytes.sublist(40);
    return http.StreamedResponse(
      Stream<List<int>>.value(remaining),
      206,
      contentLength: remaining.length,
      headers: <String, String>{
        'content-type': 'audio/mpeg',
        'content-range': 'bytes 40-${bytes.length - 1}/${bytes.length}',
        'content-length': '${remaining.length}',
      },
    );
  }
}
