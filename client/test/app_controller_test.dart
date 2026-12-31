import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/services/background_playback.dart';
import 'package:minihomemusic_client/services/offline_cache.dart';
import 'package:minihomemusic_client/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

class _FakeBackgroundPlayback implements BackgroundPlaybackService {
  final List<BackgroundPlaybackState> updates = <BackgroundPlaybackState>[];
  int stopCalls = 0;
  BackgroundPlaybackActionHandler? handler;

  @override
  void setActionHandler(BackgroundPlaybackActionHandler? handler) {
    this.handler = handler;
  }

  @override
  Future<void> update(BackgroundPlaybackState state) async {
    updates.add(state);
  }

  @override
  Future<void> stop() async {
    stopCalls += 1;
  }

  @override
  Future<BackgroundNotificationPermission> requestNotificationPermission() async {
    return BackgroundNotificationPermission.granted;
  }
}

void main() {
  test(
    'local playback caches once and reuses cached files across tracks',
    () async {
      final harness = await TestHarness.create();
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final server = harness.server;
      final engine = harness.engine;
      final trackA = controller.tracks[0];
      final trackB = controller.tracks[1];

      expect(controller.stage, AppStage.ready);
      expect(controller.realtimeConnected, isTrue);

      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () =>
            controller.player.track?.id == trackA.id &&
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.isTrackCached(trackA) &&
            engine.resumeCalls >= 1,
        description: 'first track downloaded, cached and playing',
      );

      expect(engine.sourcePaths.length, 1);
      expect(engine.mimeTypes.single, contains('audio/mpeg'));
      expect(File(engine.sourcePaths.single).existsSync(), isTrue);
      expect(
        await File(engine.sourcePaths.single).length(),
        server.defaultAudio.length,
      );
      expect(controller.loadedFromCache, isFalse);
      expect(server.streamHits[trackA.id], 1);

      expect(server.requestsTo('POST', '/api/player/play'), isEmpty);

      engine.emitPosition(12.5);
      await waitFor(
        () => controller.progressNotifier.value > 12.4,
        description: 'position updates',
      );

      await controller.seek(30);
      expect(controller.player.position, 30);
      expect(engine.seekCalls.last, const Duration(seconds: 30));
      expect(controller.progressNotifier.value, closeTo(30, 0.5));
      expect(server.requestsTo('POST', '/api/player/seek'), isEmpty);

      final modeBefore = controller.player.mode;
      await controller.cycleMode();
      expect(controller.player.mode, modeBefore.next);
      expect(server.requestsTo('POST', '/api/player/mode'), isEmpty);

      await controller.playPause();
      await waitFor(
        () => engine.pauseCalls >= 1 && !controller.player.playing,
        description: 'paused',
      );
      expect(controller.player.queue.length, 2);
      await controller.playPause();
      await waitFor(
        () => engine.resumeCalls >= 2 && controller.player.playing,
        description: 'resumed without re-downloading',
      );
      expect(controller.player.queue.length, 2);
      expect(server.requestsTo('POST', '/api/player/pause'), isEmpty);
      expect(server.requestsTo('POST', '/api/player/resume'), isEmpty);
      expect(server.streamHits[trackA.id], 1);
      expect(engine.sourcePaths.length, 1);

      await controller.next();
      await waitFor(
        () =>
            controller.player.track?.id == trackB.id &&
            !controller.isPreparingCurrent &&
            controller.isTrackCached(trackB),
        description: 'second track cached',
      );
      expect(controller.player.queue.length, 2);
      expect(server.requestsTo('POST', '/api/player/next'), isEmpty);
      expect(server.streamHits[trackB.id], 1);
      expect(engine.sourcePaths.length, 2);
      // Track B may already have been prefetched while track A was playing.
      expect(controller.isTrackCached(trackB), isTrue);

      await controller.previous();
      await waitFor(
        () =>
            controller.player.track?.id == trackA.id &&
            !controller.isPreparingCurrent &&
            controller.loadedFromCache,
        description: 'first track reused from cache',
      );
      expect(
        server.streamHits[trackA.id],
        1,
        reason: 'cached track must not be downloaded again',
      );
      expect(engine.sourcePaths.length, 3);
      expect(engine.sourcePaths.last, engine.sourcePaths.first);
      expect(server.requestsTo('POST', '/api/player/prev'), isEmpty);

      engine.emitComplete();
      await waitFor(
        () =>
            controller.player.track?.id == trackB.id &&
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.loadedFromCache,
        description: 'auto-next reuses cached second track',
      );
      expect(server.streamHits[trackB.id], 1);
      expect(controller.cacheEntries.length, 2);
      expect(controller.cacheTotalBytes, server.defaultAudio.length * 2);
      expect(server.autoNextCalls, 0);
      for (final path in <String>[
        '/api/player/play',
        '/api/player/pause',
        '/api/player/resume',
        '/api/player/next',
        '/api/player/prev',
        '/api/player/mode',
        '/api/player/seek',
        '/api/player/stop',
        '/api/player/sync',
        '/api/player/volume',
        '/api/player/target',
        '/api/player/queue/remove',
        '/api/player/queue/clear',
      ]) {
        expect(
          server.requestsTo('POST', path),
          isEmpty,
          reason: 'local playback must not call $path',
        );
      }

      controller.changeVolume(50);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(controller.player.volume, 50);
      expect(server.requestsTo('POST', '/api/player/volume'), isEmpty);

      await controller.removeFromQueue(1);
      expect(controller.player.queue, hasLength(1));
      expect(server.requestsTo('POST', '/api/player/queue/remove'), isEmpty);
      await controller.clearQueue();
      expect(controller.player.queue, isEmpty);
      expect(server.requestsTo('POST', '/api/player/queue/clear'), isEmpty);
      await controller.setTarget(OutputTarget.local);
      expect(server.requestsTo('POST', '/api/player/target'), isEmpty);
    },
  );

  test(
    'background playback bridge updates state and handles media actions',
    () async {
      final background = _FakeBackgroundPlayback();
      final harness = await TestHarness.create(
        backgroundPlayback: background,
      );
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final trackA = controller.tracks[0];
      final trackB = controller.tracks[1];

      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () =>
            controller.player.playing &&
            controller.isTrackCached(trackA) &&
            !controller.isPreparingCurrent,
        description: 'playback prepared',
      );
      await waitFor(
        () =>
            background.updates.isNotEmpty &&
            background.updates.last.title == trackA.title &&
            background.updates.last.playing &&
            !background.updates.last.preparing &&
            background.updates.last.active,
        description: 'background playback updated',
      );
      expect(background.updates.last.album, trackA.album);

      await background.handler!('pause', null);
      await waitFor(
        () =>
            !controller.player.playing &&
            background.updates.last.playing == false,
        description: 'paused from media notification',
      );

      await background.handler!('play', null);
      await waitFor(
        () =>
            controller.player.playing &&
            background.updates.last.playing == true,
        description: 'resumed from media notification',
      );

      await background.handler!('next', null);
      await waitFor(
        () =>
            controller.player.track?.id == trackB.id &&
            background.updates.last.title == trackB.title,
        description: 'next from media notification',
      );

      await background.handler!('stop', null);
      await waitFor(
        () => !controller.player.playing && background.stopCalls >= 1,
        description: 'stopped from media notification',
      );
      final updatesAfterStop = background.updates.length;
      controller.onAppResumed();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(
        background.updates.length,
        updatesAfterStop,
        reason: 'stop must not resurrect the notification',
      );

      await background.handler!('play', null);
      await waitFor(
        () =>
            controller.player.playing &&
            background.updates.last.active &&
            background.updates.last.playing,
        description: 'resumed after stop',
      );
    },
  );

  test(
    'speaker output uses backend player APIs and syncs server player events',
    () async {
      final harness = await TestHarness.create();
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final server = harness.server;

      await controller.setTarget(OutputTarget.speaker);
      expect(controller.player.target, OutputTarget.speaker);
      expect(server.requestsTo('POST', '/api/player/target'), isNotEmpty);

      await controller.playTrack(controller.tracks, 0);
      expect(server.requestsTo('POST', '/api/player/play'), isNotEmpty);

      await controller.playPause();
      expect(server.requestsTo('POST', '/api/player/pause'), isNotEmpty);
      await controller.playPause();
      expect(server.requestsTo('POST', '/api/player/resume'), isNotEmpty);

      final modeBefore = controller.player.mode;
      await controller.cycleMode();
      expect(controller.player.mode, modeBefore.next);
      expect(server.requestsTo('POST', '/api/player/mode'), isNotEmpty);

      await controller.next();
      expect(server.requestsTo('POST', '/api/player/next'), isNotEmpty);

      final remote = server.player.copyWith(
        playing: false,
        position: 12,
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      );
      server.player = remote;
      server.broadcastSse('player', server.playerJson());
      await waitFor(
        () =>
            !controller.player.playing &&
            (controller.player.position - 12).abs() < 0.5,
        description: 'speaker player state synced from SSE',
      );
    },
  );

  test(
    'remote clients stay on local playback and never send speaker target',
    () async {
      final server = FakeServer(devices: <Device>[]);
      server.lan = false;
      server.bound = false;
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final controller = harness.controller;

      expect(controller.isLan, isFalse);
      expect(controller.canUseSpeaker, isFalse);
      expect(controller.effectiveSelectionTarget, OutputTarget.local);

      await controller.setTarget(OutputTarget.speaker);
      expect(server.requestsTo('POST', '/api/player/target'), isEmpty);

      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () =>
            controller.player.playing &&
            controller.isTrackCached(controller.tracks.first) &&
            !controller.isPreparingCurrent,
        description: 'remote local playback',
      );
      expect(server.requestsTo('POST', '/api/player/play'), isEmpty);
      expect(controller.player.target, OutputTarget.local);
    },
  );

  test(
    'stream 401 during cache download returns the client to login',
    () async {
      final server = FakeServer();
      server.streamUnauthorized = true;
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final controller = harness.controller;

      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () => controller.stage == AppStage.needAuth,
        description: 'session expired',
      );
      expect(controller.authStatus?.authenticated, isFalse);
      expect(controller.player.track, isNull);
      expect(controller.tracks, isEmpty);
      expect(controller.cacheEntries, isEmpty);
    },
  );

  test(
    'local playback failure reports an error and tries the next track',
    () async {
      final server = FakeServer(
        tracks: <Track>[
          makeLocalTrack('local:a', '晚风'),
          makeLocalTrack('local:b', '星河'),
          makeLocalTrack('local:c', '晨光'),
        ],
      );
      server.streamErrors['local:a'] = 404;
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final toasts = <ToastEvent>[];
      final toastSub = controller.toasts.listen(toasts.add);
      addTearDown(toastSub.cancel);
      final tracks = controller.tracks;
      expect(tracks, hasLength(3));

      await controller.playTrack(tracks, 0);
      await waitFor(
        () =>
            controller.player.track?.id == tracks[1].id &&
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.isTrackCached(tracks[1]) &&
            harness.engine.resumeCalls >= 1,
        description: 'next track plays after first track failed',
      );

      expect(controller.player.index, 1);
      expect(server.totalNextCalls, 0);
      expect(server.requestsTo('POST', '/api/player/next'), isEmpty);
      expect(
        toasts.any(
          (toast) =>
              toast.error && toast.message.contains('无法播放《晚风》'),
        ),
        isTrue,
      );
      expect(server.streamHits.containsKey(tracks[0].id), isFalse);
      expect(server.streamHits[tracks[1].id], 1);
      expect(
        harness.log.entries.any(
          (entry) => entry.message == '本机播放跳过失败歌曲，继续播放下一首',
        ),
        isTrue,
      );
    },
  );

  test(
    'repeated playback failures skip failed tracks and play the next good one',
    () async {
      final server = FakeServer(
        tracks: <Track>[
          makeLocalTrack('local:a', '晚风'),
          makeLocalTrack('local:b', '星河'),
          makeLocalTrack('local:c', '晨光'),
        ],
      );
      server.streamErrors['local:a'] = 404;
      server.streamErrors['local:b'] = 500;
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final toasts = <ToastEvent>[];
      final toastSub = controller.toasts.listen(toasts.add);
      addTearDown(toastSub.cancel);
      final tracks = controller.tracks;

      await controller.playTrack(tracks, 0);
      await waitFor(
        () =>
            controller.player.track?.id == tracks[2].id &&
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.isTrackCached(tracks[2]) &&
            harness.engine.resumeCalls >= 1,
        description: 'third track plays after two failures',
      );

      expect(controller.player.index, 2);
      expect(server.totalNextCalls, 0);
      expect(server.streamHits.containsKey(tracks[0].id), isFalse);
      expect(server.streamHits.containsKey(tracks[1].id), isFalse);
      expect(server.streamHits[tracks[2].id], 1);
      final errorToasts = toasts
          .where((toast) => toast.error)
          .map((toast) => toast.message)
          .toList();
      expect(
        errorToasts.any((message) => message.contains('无法播放《晚风》')),
        isTrue,
      );
      expect(
        errorToasts.any((message) => message.contains('无法播放《星河》')),
        isTrue,
      );
    },
  );

  test(
    'playback stops only after every track in the queue failed',
    () async {
      final server = FakeServer(
        tracks: <Track>[
          makeLocalTrack('local:a', '晚风'),
          makeLocalTrack('local:b', '星河'),
        ],
      );
      server.streamErrors['local:a'] = 404;
      server.streamErrors['local:b'] = 500;
      server.player = server.player.copyWith(mode: PlayMode.repeatAll);
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final tracks = controller.tracks;

      await controller.playTrack(tracks, 0);
      await waitFor(
        () =>
            !controller.player.playing &&
            server.requestsTo('POST', '/api/player/pause').isEmpty &&
            harness.log.entries.any(
              (entry) => entry.message == '队列中所有歌曲均无法播放，停止自动跳过',
            ),
        description: 'all tracks failed and playback stopped',
      );

      expect(server.totalNextCalls, 0);
      final requestedIds = server.streamRequests
          .map((url) => Uri.parse(url).queryParameters['id'])
          .toSet();
      expect(requestedIds, <String>{tracks[0].id, tracks[1].id});
      expect(server.streamHits, isEmpty);
      expect(controller.isPreparingCurrent, isFalse);
      expect(controller.loadedFromCache, isFalse);
    },
  );

  test(
    'audio engine failure reports an error and tries the next track',
    () async {
      final harness = await TestHarness.create();
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final engine = harness.engine;
      final trackA = controller.tracks[0];
      final trackB = controller.tracks[1];
      final toasts = <ToastEvent>[];
      final toastSub = controller.toasts.listen(toasts.add);
      addTearDown(toastSub.cancel);

      engine.resumeFailuresRemaining = 1;
      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () =>
            controller.player.track?.id == trackB.id &&
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.isTrackCached(trackB) &&
            engine.resumeCalls >= 2,
        description: 'next track plays after engine failure',
      );

      expect(engine.sourcePaths, hasLength(2));
      expect(
        toasts.any(
          (toast) =>
              toast.error &&
              toast.message.contains('无法播放《${trackA.title}》') &&
              toast.message.contains('模拟音频播放失败'),
        ),
        isTrue,
      );
      expect(
        harness.log.entries.any(
          (entry) => entry.message == '本机播放跳过失败歌曲，继续播放下一首',
        ),
        isTrue,
      );
    },
  );

  test(
    'cache hit that fails to load is removed, re-downloaded and played',
    () async {
      final harness = await TestHarness.create();
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final server = harness.server;
      final engine = harness.engine;
      final trackA = controller.tracks[0];
      final toasts = <ToastEvent>[];
      final toastSub = controller.toasts.listen(toasts.add);
      addTearDown(toastSub.cancel);

      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () =>
            controller.player.track?.id == trackA.id &&
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.isTrackCached(trackA) &&
            engine.sourcePaths.length == 1 &&
            engine.resumeCalls >= 1,
        description: 'first play cached and started',
      );
      final firstPath = engine.sourcePaths.single;

      engine.setSourceFailuresRemaining = 1;
      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () =>
            engine.sourcePaths.length >= 3 &&
            !controller.isPreparingCurrent &&
            controller.player.playing &&
            controller.player.track?.id == trackA.id &&
            controller.isTrackCached(trackA),
        description: 'cache hit reloaded after corrupted file failure',
      );

      expect(engine.sourcePaths[1], firstPath);
      expect(engine.sourcePaths[2], firstPath);
      expect(server.streamHits[trackA.id], 2);
      expect(
        harness.log.entries.any(
          (entry) => entry.message == '缓存音频无法加载，删除后重新下载',
        ),
        isTrue,
      );
      expect(
        harness.log.entries.any(
          (entry) =>
              entry.message.contains('音频文件无法加载:') &&
              entry.message.contains('模拟音频文件加载失败'),
        ),
        isTrue,
      );
      expect(toasts.where((toast) => toast.error), isEmpty);
    },
  );

  test(
    'newly downloaded file that fails to load is evicted and skips next',
    () async {
      final server = FakeServer(
        tracks: <Track>[
          makeLocalTrack('local:a', '晚风'),
          makeLocalTrack('local:b', '星河'),
        ],
      );
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final engine = harness.engine;
      final trackA = controller.tracks[0];
      final trackB = controller.tracks[1];
      final toasts = <ToastEvent>[];
      final toastSub = controller.toasts.listen(toasts.add);
      addTearDown(toastSub.cancel);

      engine.setSourceFailuresRemaining = 1;
      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () =>
            controller.player.track?.id == trackB.id &&
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.isTrackCached(trackB) &&
            engine.resumeCalls >= 1,
        description: 'bad download evicted and next track plays',
      );

      expect(controller.isTrackCached(trackA), isFalse);
      expect(server.streamHits[trackA.id], 1);
      expect(server.streamHits[trackB.id], 1);
      expect(engine.sourcePaths, hasLength(2));
      expect(
        toasts.any(
          (toast) =>
              toast.error &&
              toast.message.contains('无法播放《晚风》') &&
              toast.message.contains('模拟音频文件加载失败'),
        ),
        isTrue,
      );
    },
  );

  test('favorites, filters and SSE library refreshes update state', () async {
    final harness = await TestHarness.create();
    addTearDown(harness.dispose);
    final controller = harness.controller;
    final server = harness.server;
    final trackA = controller.tracks[0];
    final trackB = controller.tracks[1];

    controller.setLibraryFilter('星河');
    expect(
      controller.filteredTracks.map((track) => track.id).toList(),
      <String>[trackB.id],
    );
    controller.setLibraryFilter('歌手 专辑');
    expect(controller.filteredTracks.length, 2);
    controller.setLibraryFilter('');

    await controller.toggleFavorite(trackA);
    await waitFor(
      () => controller.isFavorite(trackA),
      description: 'favorite added',
    );
    expect(controller.favoriteIds, contains(trackA.id));
    await controller.toggleFavorite(trackA);
    await waitFor(
      () => !controller.isFavorite(trackA),
      description: 'favorite removed',
    );

    final newTrack = makeLocalTrack('local:c', '后来');
    server.tracks = <Track>[...server.tracks, newTrack];
    server.broadcastSse('library', server.libraryJson());
    await waitFor(
      () => controller.tracks.any((track) => track.id == newTrack.id),
      description: 'SSE library event reloads tracks',
    );
    expect(controller.playlists.first.count, 3);
  });

  test('caches covers, lyrics and playlists and clears them together', () async {
    final server = FakeServer();
    server.lyricsText = '[00:00.00]缓存歌词';
    final harness = await TestHarness.create(server: server);
    addTearDown(harness.dispose);
    final controller = harness.controller;

    await controller.flushLocalCache();
    expect(controller.cachedPlaylistCount, greaterThan(0));
    expect(controller.cachedPlaylistBytes, greaterThan(0));

    final coverPath = await controller.ensureCoverCached(
      '/api/library/cover?id=local:a',
    );
    expect(coverPath, isNotNull);
    expect(File(coverPath!).existsSync(), isTrue);
    expect(controller.cachedCoverCount, 1);
    expect(controller.cachedCoverBytes, FakeServer.defaultCoverBytes.length);
    final secondCoverPath = await controller.ensureCoverCached(
      '/api/library/cover?id=local:a',
    );
    expect(secondCoverPath, coverPath);
    expect(server.coverFetches, 1);

    final lyrics = await controller.fetchLibraryLyrics('local:a');
    expect(lyrics, contains('缓存歌词'));
    expect(controller.cachedLyrics('local:a'), contains('缓存歌词'));
    expect(controller.cachedLyricCount, 1);
    expect(controller.cachedLyricBytes, greaterThan(0));

    server.offline = true;
    expect(
      await controller.fetchLibraryLyrics('local:a'),
      contains('缓存歌词'),
    );
    expect(controller.offlineMode, isTrue);
    server.offline = false;

    await controller.clearCache();
    expect(controller.cacheEntries, isEmpty);
    expect(controller.cachedCoverCount, 0);
    expect(controller.cachedCoverBytes, 0);
    expect(controller.cachedLyricCount, 0);
    expect(controller.cachedLyricBytes, 0);
    expect(controller.cachedPlaylistCount, 0);
    expect(controller.cachedPlaylistBytes, 0);
    expect(controller.hasLocalCache, isFalse);
  });

  test('user playlists render from local cache before backend updates', () async {
    final sharedDir = await Directory.systemTemp.createTemp(
      'mhm_local_first_',
    );
    addTearDown(() async {
      if (await sharedDir.exists()) await sharedDir.delete(recursive: true);
    });
    final server1 = FakeServer();
    server1.playlistOverrides = <Playlist>[
      const Playlist(id: 'all', name: '全部歌曲', kind: 'system', count: 2),
      const Playlist(id: 'folder:custom', name: '本地旧名称', kind: 'folder', count: 1),
    ];
    final harness1 = await TestHarness.create(
      server: server1,
      cacheDir: sharedDir,
    );
    await harness1.controller.flushLocalCache();
    harness1.dispose();

    SharedPreferences.setMockInitialValues(<String, Object>{
      'mhm_server_url': 'http://music.test:8090',
      'mhm_session_cookie': FakeServer.cookieValue,
      'mhm_csrf_token': FakeServer.csrfValue,
      'mhm_cache_limit_bytes': 8 * 1024 * 1024,
    });
    final server2 = FakeServer();
    server2.playlistOverrides = <Playlist>[
      const Playlist(id: 'all', name: '全部歌曲', kind: 'system', count: 2),
      const Playlist(id: 'folder:custom', name: '后端新名称', kind: 'folder', count: 2),
    ];
    final gate = Completer<void>();
    server2.bootstrapGate = gate;
    final engine2 = FakeAudioEngine();
    final controller2 = AppController(
      apiClientFactory: server2.client,
      sseClientFactory: server2.sseClient,
      cacheClient: server2.client(),
      audioEngineFactory: () async => engine2,
      cacheDirectoryProvider: () async => sharedDir,
      autoLoadWeather: false,
    );
    addTearDown(() async {
      controller2.dispose();
      await engine2.dispose();
      await server2.closeSse();
    });

    final initFuture = controller2.initialize();
    await waitFor(
      () => controller2.stage == AppStage.ready,
      description: 'local snapshot shows before bootstrap returns',
    );
    expect(
      controller2.playlists.any(
        (playlist) => playlist.id == 'folder:custom' && playlist.name == '本地旧名称',
      ),
      isTrue,
    );
    expect(
      controller2.tracks.map((track) => track.id),
      containsAll(<String>['local:a', 'local:b']),
    );

    gate.complete();
    await initFuture;
    await waitFor(
      () => controller2.playlists.any(
        (playlist) => playlist.id == 'folder:custom' && playlist.name == '后端新名称',
      ),
      description: 'playlists updated from backend',
    );
    await controller2.flushLocalCache();
    final meta = await OfflineMetadataCache.open(
      directoryPath: '${sharedDir.path}/metadata',
    );
    expect(
      meta.playlists.any(
        (playlist) => playlist.id == 'folder:custom' && playlist.name == '后端新名称',
      ),
      isTrue,
    );
  });

  test(
    'offline playback keeps cached tracks playing and rejects uncached ones',
    () async {
      final server = FakeServer(
        tracks: <Track>[
          makeLocalTrack('local:a', '晚风'),
          makeLocalTrack('local:b', '星河'),
          makeLocalTrack('local:c', '未缓存'),
        ],
      );
      server.streamErrors['local:c'] = 404;
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final engine = harness.engine;
      final toasts = <ToastEvent>[];
      final toastSub = controller.toasts.listen(toasts.add);
      addTearDown(toastSub.cancel);
      final trackA = controller.tracks[0];
      final trackB = controller.tracks[1];
      final trackC = controller.tracks[2];

      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () =>
            controller.player.track?.id == trackA.id &&
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.isTrackCached(trackA) &&
            engine.resumeCalls >= 1,
        description: 'cached track playing',
      );
      await waitFor(
        () => controller.isTrackCached(trackB),
        description: 'next track prefetched into cache',
      );
      expect(controller.isTrackCached(trackC), isFalse);

      server.offline = true;
      await expectLater(
        controller.fetchLibraryLyrics(trackA.id),
        throwsA(isA<ApiError>()),
      );
      expect(controller.offlineMode, isTrue);
      await controller.playPause();
      await waitFor(
        () => !controller.player.playing,
        description: 'paused locally while offline',
      );

      await controller.playPause();
      await waitFor(
        () => controller.player.playing && engine.resumeCalls >= 2,
        description: 'resumed cached track while offline',
      );

      await controller.seek(30);
      expect(engine.seekCalls.last, const Duration(seconds: 30));
      expect(toasts.where((toast) => toast.error), isEmpty);

      engine.emitComplete();
      await waitFor(
        () =>
            controller.player.track?.id == trackB.id &&
            controller.player.playing &&
            !controller.isPreparingCurrent,
        description: 'offline auto-next plays cached track',
      );
      expect(controller.player.index, 1);

      engine.emitComplete();
      await waitFor(
        () => !controller.player.playing,
        description: 'offline playback stops at uncached track',
      );
      expect(controller.player.track?.id, trackB.id);

      await controller.playTrack(controller.tracks, 2);
      expect(controller.player.track?.id, trackB.id);
      expect(
        toasts.any(
          (toast) =>
              toast.error && toast.message.contains('只能播放已完整缓存的歌曲'),
        ),
        isTrue,
      );
    },
  );

  test('cache limit accepts arbitrary values from 100MB and unlimited', () async {
    final harness = await TestHarness.create();
    addTearDown(harness.dispose);
    final controller = harness.controller;

    await controller.setCacheLimit(150 * AppController.mib);
    expect(controller.cacheLimitBytes, 150 * AppController.mib);
    expect(controller.cacheLimitUnlimited, isFalse);

    await controller.setCacheLimit(AppController.unlimitedCacheLimitBytes);
    expect(controller.cacheLimitUnlimited, isTrue);
    expect(controller.cacheLimitBytes, AppController.unlimitedCacheLimitBytes);

    await controller.setCacheLimit(99 * AppController.mib);
    expect(controller.cacheLimitBytes, AppController.minCacheLimitBytes);
    expect(controller.cacheLimitUnlimited, isFalse);

    await controller.setCacheLimit(1234 * AppController.mib);
    expect(controller.cacheLimitBytes, 1234 * AppController.mib);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('mhm_cache_limit_bytes'), 1234 * AppController.mib);
  });

  test(
    'local playback auto-downloads missing cover and lyrics in the background',
    () async {
      final server = FakeServer();
      server.autoMetadataCover['local:a'] =
          '/api/library/cover?id=local%3Aa&v=auto';
      server.autoMetadataLyrics['local:a'] = '[00:00.00] 自动歌词';
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final toasts = <ToastEvent>[];
      final toastSub = controller.toasts.listen(toasts.add);
      addTearDown(toastSub.cancel);

      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () =>
            controller.player.playing &&
            controller.player.track?.cover.contains('v=auto') == true &&
            controller.cachedLyrics('local:a') == '[00:00.00] 自动歌词',
        description: 'auto metadata downloaded and applied',
      );
      expect(server.autoMetadataCalls, 1);
      expect(toasts.where((toast) => toast.error), isEmpty);
      expect(controller.player.playing, isTrue);
    },
  );

  test(
    'auto metadata failures report an error without stopping playback',
    () async {
      final server = FakeServer();
      server.autoMetadataErrors = <String>[
        '未能自动下载封面：封面下载超时',
        '未能自动下载歌词：歌词接口失败',
      ];
      final harness = await TestHarness.create(server: server);
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final toasts = <ToastEvent>[];
      final toastSub = controller.toasts.listen(toasts.add);
      addTearDown(toastSub.cancel);

      await controller.playTrack(controller.tracks, 0);
      await waitFor(
        () => toasts.any(
          (toast) =>
              toast.error &&
              toast.message.contains('未能自动下载封面') &&
              toast.message.contains('未能自动下载歌词'),
        ),
        description: 'auto metadata failure toast shown',
      );
      await waitFor(
        () =>
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.isTrackCached(controller.tracks.first),
        description: 'playback continues despite metadata failure',
      );
      expect(controller.player.playing, isTrue);
      expect(server.streamHits[controller.tracks.first.id], 1);
    },
  );
}
