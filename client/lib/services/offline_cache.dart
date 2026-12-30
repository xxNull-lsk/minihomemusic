import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart';
import 'client_log.dart';

/// Local metadata cache used when the server is unreachable or slow:
/// playlists/track lists/favorites, lyrics text and cover images.
class OfflineMetadataCache {
  OfflineMetadataCache._({
    required this.directory,
    required ClientLogService logger,
  }) : _logger = logger {
    _coversDir = Directory(p.join(directory.path, 'covers'));
    _playlistsFile = File(p.join(directory.path, 'playlists.json'));
    _playlistTracksFile = File(p.join(directory.path, 'playlist_tracks.json'));
    _favoritesFile = File(p.join(directory.path, 'favorites.json'));
    _lyricsFile = File(p.join(directory.path, 'lyrics.json'));
  }

  final Directory directory;
  final ClientLogService _logger;
  late final Directory _coversDir;
  late final File _playlistsFile;
  late final File _playlistTracksFile;
  late final File _favoritesFile;
  late final File _lyricsFile;

  List<Playlist> _playlists = const <Playlist>[];
  Map<String, List<Track>> _playlistTracks = <String, List<Track>>{};
  List<Track> _favorites = const <Track>[];
  Map<String, String> _lyrics = <String, String>{};
  int _coverCount = 0;
  int _coverBytes = 0;
  int _playlistsBytes = 0;
  int _lyricsBytes = 0;
  Future<void> _persistChain = Future<void>.value();

  List<Playlist> get playlists => _playlists;
  List<Track> get favorites => _favorites;
  int get coverCount => _coverCount;
  int get coverBytes => _coverBytes;
  int get lyricCount => _lyrics.length;
  int get lyricsBytes => _lyricsBytes;
  int get playlistCount => _playlists.length;
  int get playlistTrackListCount => _playlistTracks.length;
  int get playlistsBytes => _playlistsBytes;

  static Future<OfflineMetadataCache> open({
    required String directoryPath,
    ClientLogService? logger,
  }) async {
    final dir = Directory(directoryPath);
    await dir.create(recursive: true);
    final cache = OfflineMetadataCache._(
      directory: dir,
      logger: logger ?? ClientLogService.instance,
    );
    await cache._load();
    return cache;
  }

  Future<void> _load() async {
    try {
      await _coversDir.create(recursive: true);
    } catch (_) {}
    _playlists = await _readPlaylists();
    _playlistTracks = await _readPlaylistTracks();
    _favorites = await _readFavorites();
    _lyrics = await _readLyrics();
    await _refreshCoverStats();
    await _refreshPlaylistStats();
    try {
      _lyricsBytes = await _fileLength(_lyricsFile);
    } catch (_) {
      _lyricsBytes = 0;
    }
    _logger.info(
      ClientLogCategory.cache,
      '本地元数据缓存已就绪',
      fields: <String, Object?>{
        'directory': directory.path,
        'playlists': _playlists.length,
        'playlist_tracks': _playlistTracks.length,
        'favorites': _favorites.length,
        'lyrics': _lyrics.length,
        'covers': _coverCount,
      },
    );
  }

  Future<List<Playlist>> _readPlaylists() async {
    final decoded = await _readJson(_playlistsFile);
    final list = decoded is Map
        ? asJsonList(decoded['playlists'])
        : decoded is List
        ? decoded
        : const <dynamic>[];
    return list
        .map((item) => Playlist.fromJson(asJsonMap(item)))
        .where((playlist) => playlist.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<Map<String, List<Track>>> _readPlaylistTracks() async {
    final decoded = await _readJson(_playlistTracksFile);
    if (decoded is! Map) return <String, List<Track>>{};
    final raw = decoded['tracks'] is Map ? decoded['tracks'] : decoded;
    if (raw is! Map) return <String, List<Track>>{};
    final result = <String, List<Track>>{};
    for (final entry in raw.entries) {
      final id = entry.key.toString();
      if (id.isEmpty || entry.value is! List) continue;
      result[id] = (entry.value as List)
          .map((item) => Track.fromJson(asJsonMap(item)))
          .toList(growable: false);
    }
    return result;
  }

  Future<List<Track>> _readFavorites() async {
    final decoded = await _readJson(_favoritesFile);
    final list = decoded is Map
        ? asJsonList(decoded['favorites'])
        : decoded is List
        ? decoded
        : const <dynamic>[];
    return list
        .map((item) => Track.fromJson(asJsonMap(item)))
        .toList(growable: false);
  }

  Future<Map<String, String>> _readLyrics() async {
    final decoded = await _readJson(_lyricsFile);
    if (decoded is! Map) return <String, String>{};
    final raw = decoded['lyrics'] is Map ? decoded['lyrics'] : decoded;
    if (raw is! Map) return <String, String>{};
    final result = <String, String>{};
    for (final entry in raw.entries) {
      final id = entry.key.toString();
      final text = entry.value;
      if (id.isEmpty || text is! String) continue;
      result[id] = text;
    }
    return result;
  }

  Future<dynamic> _readJson(File file) async {
    try {
      if (!await file.exists()) return null;
      final text = await file.readAsString();
      if (text.trim().isEmpty) return null;
      return jsonDecode(text);
    } catch (e) {
      _logger.warn(
        ClientLogCategory.cache,
        '读取本地元数据缓存失败，已忽略损坏内容',
        fields: <String, Object?>{
          'file': p.basename(file.path),
          'error': '$e',
        },
      );
      return null;
    }
  }

  Future<void> _refreshCoverStats() async {
    var count = 0;
    var bytes = 0;
    try {
      await for (final entity in _coversDir.list()) {
        if (entity is! File) continue;
        count += 1;
        try {
          bytes += await entity.length();
        } catch (_) {}
      }
    } catch (_) {}
    _coverCount = count;
    _coverBytes = bytes;
  }

  Future<void> _refreshPlaylistStats() async {
    _playlistsBytes =
        await _fileLength(_playlistsFile) +
        await _fileLength(_playlistTracksFile) +
        await _fileLength(_favoritesFile);
  }

  Future<int> _fileLength(File file) async {
    try {
      if (await file.exists()) return await file.length();
    } catch (_) {}
    return 0;
  }

  bool hasPlaylistTracks(String playlistId) =>
      _playlistTracks.containsKey(playlistId);

  List<Track> tracksForPlaylist(String playlistId) =>
      _playlistTracks[playlistId] ?? const <Track>[];

  String? lyricsFor(String trackId) {
    final text = _lyrics[trackId];
    if (text == null || text.isEmpty) return null;
    return text;
  }

  String? coverPathFor(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final file = _coverFile(trimmed);
    try {
      if (file.existsSync() && file.lengthSync() > 0) return file.path;
    } catch (_) {}
    return null;
  }

  File _coverFile(String url) {
    final hash = sha256.convert(utf8.encode(url)).toString();
    return File(p.join(_coversDir.path, '$hash.img'));
  }

  Future<String?> cacheCover(
    String url,
    Uint8List bytes, {
    String? contentType,
  }) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty || bytes.isEmpty) return null;
    await _coversDir.create(recursive: true);
    final file = _coverFile(trimmed);
    var previous = 0;
    try {
      if (await file.exists()) previous = await file.length();
    } catch (_) {}
    await _enqueueWriteBytes(file, bytes);
    if (previous <= 0) _coverCount += 1;
    _coverBytes += bytes.length - previous;
    if (_coverBytes < 0) _coverBytes = 0;
    _logger.debug(
      ClientLogCategory.cache,
      '封面已写入本地缓存',
      fields: <String, Object?>{
        'size': bytes.length,
        'content_type': contentType,
        'covers': _coverCount,
      },
    );
    return file.path;
  }

  Future<void> savePlaylists(List<Playlist> playlists) async {
    _playlists = List<Playlist>.unmodifiable(playlists);
    await _enqueueWrite(
      _playlistsFile,
      jsonEncode(<String, dynamic>{
        'updated_at': DateTime.now().toIso8601String(),
        'playlists': playlists.map((playlist) => playlist.toJson()).toList(),
      }),
    );
    await _refreshPlaylistStats();
  }

  Future<void> savePlaylistTracks(String playlistId, List<Track> tracks) async {
    final id = playlistId.trim();
    if (id.isEmpty) return;
    _playlistTracks = <String, List<Track>>{
      ..._playlistTracks,
      id: List<Track>.unmodifiable(tracks),
    };
    await _persistPlaylistTracks();
  }

  Future<void> removePlaylistTracks(String playlistId) async {
    if (!_playlistTracks.containsKey(playlistId)) return;
    final next = Map<String, List<Track>>.from(_playlistTracks)
      ..remove(playlistId);
    _playlistTracks = next;
    await _persistPlaylistTracks();
  }

  Future<void> _persistPlaylistTracks() async {
    await _enqueueWrite(
      _playlistTracksFile,
      jsonEncode(<String, dynamic>{
        'updated_at': DateTime.now().toIso8601String(),
        'tracks': <String, dynamic>{
          for (final entry in _playlistTracks.entries)
            entry.key: entry.value.map((track) => track.toJson()).toList(),
        },
      }),
    );
    await _refreshPlaylistStats();
  }

  Future<void> saveFavorites(List<Track> favorites) async {
    _favorites = List<Track>.unmodifiable(favorites);
    await _enqueueWrite(
      _favoritesFile,
      jsonEncode(<String, dynamic>{
        'updated_at': DateTime.now().toIso8601String(),
        'favorites': favorites.map((track) => track.toJson()).toList(),
      }),
    );
    await _refreshPlaylistStats();
  }

  Future<void> saveLyrics(String trackId, String lyrics) async {
    final id = trackId.trim();
    if (id.isEmpty) return;
    _lyrics = <String, String>{..._lyrics, id: lyrics};
    await _enqueueWrite(
      _lyricsFile,
      jsonEncode(<String, dynamic>{
        'updated_at': DateTime.now().toIso8601String(),
        'lyrics': _lyrics,
      }),
    );
    _lyricsBytes = await _fileLength(_lyricsFile);
  }

  Future<void> clearCovers() async {
    try {
      if (await _coversDir.exists()) {
        await for (final entity in _coversDir.list()) {
          if (entity is File) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    _coverCount = 0;
    _coverBytes = 0;
  }

  Future<void> clearLyrics() async {
    _lyrics = <String, String>{};
    await _deleteIfExists(_lyricsFile);
    _lyricsBytes = 0;
  }

  Future<void> clearPlaylists() async {
    _playlists = const <Playlist>[];
    _playlistTracks = <String, List<Track>>{};
    _favorites = const <Track>[];
    await _deleteIfExists(_playlistsFile);
    await _deleteIfExists(_playlistTracksFile);
    await _deleteIfExists(_favoritesFile);
    _playlistsBytes = 0;
  }

  Future<void> clearAll() async {
    await _persistChain;
    await clearCovers();
    await clearLyrics();
    await clearPlaylists();
  }

  Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> _enqueueWrite(File file, String content) {
    return _enqueueWriteBytes(file, utf8.encode(content));
  }

  Future<void> _enqueueWriteBytes(File file, List<int> bytes) {
    _persistChain = _persistChain
        .then((_) async {
          await file.parent.create(recursive: true);
          final temp = File('${file.path}.tmp');
          await temp.writeAsBytes(bytes, flush: true);
          if (Platform.isWindows && await file.exists()) {
            await file.delete();
          }
          await temp.rename(file.path);
        })
        .catchError((Object e) {
          _logger.warn(
            ClientLogCategory.cache,
            '写入本地元数据缓存失败',
            fields: <String, Object?>{
              'file': p.basename(file.path),
              'error': '$e',
            },
          );
        });
    return _persistChain;
  }

  Future<void> flush() => _persistChain;
}
