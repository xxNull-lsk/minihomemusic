import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/services/background_playback.dart';
import 'package:minihomemusic_client/state/app_controller.dart';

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

      final playRequest = server.requestsTo('POST', '/api/player/play').single;
      expect(
        playRequest.headers['cookie'],
        'mhm_session=${FakeServer.cookieValue}',
      );
      expect(playRequest.headers['x-csrf-token'], FakeServer.csrfValue);
      expect(playRequest.json['target'], 'browser');
      expect(asJsonList(playRequest.json['queue']).length, 2);

      engine.emitPosition(12.5);
      await waitFor(
        () => controller.progressNotifier.value > 12.4,
        description: 'position updates',
      );

      await controller.seek(30);
      expect(controller.player.position, 30);
      expect(engine.seekCalls.last, const Duration(seconds: 30));
      expect(controller.progressNotifier.value, closeTo(30, 0.5));

      await controller.playPause();
      await waitFor(
        () => engine.pauseCalls >= 1 && !controller.player.playing,
        description: 'paused',
      );
      await controller.playPause();
      await waitFor(
        () => engine.resumeCalls >= 2 && controller.player.playing,
        description: 'resumed without re-downloading',
      );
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

      engine.emitComplete();
      await waitFor(
        () =>
            server.autoNextCalls == 1 &&
            controller.player.track?.id == trackB.id &&
            controller.player.playing &&
            !controller.isPreparingCurrent &&
            controller.loadedFromCache,
        description: 'auto-next reuses cached second track',
      );
      expect(server.streamHits[trackB.id], 1);
      expect(controller.cacheEntries.length, 2);
      expect(controller.cacheTotalBytes, server.defaultAudio.length * 2);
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
      final playRequest = server.requestsTo('POST', '/api/player/play').single;
      expect(playRequest.json['target'], 'browser');
      expect(playRequest.json.containsKey('device_did'), isFalse);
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
      expect(server.totalNextCalls, 1);
      expect(
        server.requestsTo('POST', '/api/player/next').single.json['auto'],
        isFalse,
      );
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
          (entry) => entry.message == '播放失败后已自动切换到下一首',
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
      expect(server.totalNextCalls, 2);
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
            server.requestsTo('POST', '/api/player/pause').isNotEmpty &&
            harness.log.entries.any(
              (entry) => entry.message == '队列中所有歌曲均无法播放，停止自动跳过',
            ),
        description: 'all tracks failed and playback stopped',
      );

      expect(server.totalNextCalls, 1);
      expect(server.streamRequests, hasLength(2));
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
          (entry) => entry.message == '播放失败后已自动切换到下一首',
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
}
