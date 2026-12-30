import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/services/offline_cache.dart';

Track _track(String id, String title) {
  return Track(
    id: id,
    type: 'local',
    title: title,
    artist: '歌手',
    album: '专辑',
    duration: 180,
    streamUrl: '/api/stream/local?id=$id',
    playlistId: 'all',
    playlistName: '全部歌曲',
  );
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mhm_metadata_test_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('persists playlists, tracks, favorites, lyrics and covers', () async {
    final cache = await OfflineMetadataCache.open(directoryPath: dir.path);
    final playlists = <Playlist>[
      const Playlist(id: 'all', name: '全部歌曲', kind: 'system', count: 2),
      const Playlist(id: 'folder:a', name: '我的歌单', kind: 'folder', count: 1),
    ];
    final tracks = <Track>[_track('local:a', '晚风'), _track('local:b', '星河')];
    await cache.savePlaylists(playlists);
    await cache.savePlaylistTracks('all', tracks);
    await cache.savePlaylistTracks('folder:a', <Track>[tracks.first]);
    await cache.saveFavorites(<Track>[tracks.last]);
    await cache.saveLyrics('local:a', '[00:00.00]晚风歌词');
    final cover = await cache.cacheCover(
      '/api/library/cover?id=local:a',
      Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
      contentType: 'image/png',
    );
    await cache.flush();

    expect(cover, isNotNull);
    expect(File(cover!).existsSync(), isTrue);
    expect(cache.playlistCount, 2);
    expect(cache.playlistTrackListCount, 2);
    expect(cache.lyricCount, 1);
    expect(cache.coverCount, 1);
    expect(cache.coverBytes, 5);
    expect(cache.playlistsBytes, greaterThan(0));
    expect(cache.lyricsBytes, greaterThan(0));
    expect(cache.coverPathFor('/api/library/cover?id=local:a'), cover);

    final reopened = await OfflineMetadataCache.open(directoryPath: dir.path);
    expect(
      reopened.playlists.map((playlist) => playlist.name).toList(),
      <String>['全部歌曲', '我的歌单'],
    );
    expect(
      reopened.tracksForPlaylist('all').map((track) => track.title).toList(),
      <String>['晚风', '星河'],
    );
    expect(reopened.tracksForPlaylist('folder:a').single.title, '晚风');
    expect(reopened.favorites.single.title, '星河');
    expect(reopened.lyricsFor('local:a'), '[00:00.00]晚风歌词');
    expect(
      reopened.coverPathFor('/api/library/cover?id=local:a'),
      cover,
    );
    expect(reopened.coverCount, 1);
    expect(reopened.coverBytes, 5);
    expect(reopened.playlistsBytes, greaterThan(0));
    expect(reopened.lyricsBytes, greaterThan(0));

    await reopened.clearAll();
    await reopened.flush();
    expect(reopened.playlistCount, 0);
    expect(reopened.playlistTrackListCount, 0);
    expect(reopened.lyricCount, 0);
    expect(reopened.coverCount, 0);
    expect(reopened.coverBytes, 0);
    expect(reopened.playlistsBytes, 0);
    expect(reopened.lyricsBytes, 0);
    expect(reopened.coverPathFor('/api/library/cover?id=local:a'), isNull);

    final empty = await OfflineMetadataCache.open(directoryPath: dir.path);
    expect(empty.playlists, isEmpty);
    expect(empty.favorites, isEmpty);
    expect(empty.lyricsFor('local:a'), isNull);
    expect(empty.coverCount, 0);
  });

  test('ignores corrupted metadata files without throwing', () async {
    final metadata = Directory('${dir.path}/metadata');
    await metadata.create(recursive: true);
    for (final name in <String>[
      'playlists.json',
      'playlist_tracks.json',
      'favorites.json',
      'lyrics.json',
    ]) {
      await File('${metadata.path}/$name').writeAsString('{broken json');
    }
    final cache = await OfflineMetadataCache.open(directoryPath: metadata.path);
    expect(cache.playlists, isEmpty);
    expect(cache.tracksForPlaylist('all'), isEmpty);
    expect(cache.favorites, isEmpty);
    expect(cache.lyricCount, 0);
  });
}
