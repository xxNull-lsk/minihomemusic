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
