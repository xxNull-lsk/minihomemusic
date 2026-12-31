import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/models/models.dart';

import 'support/fakes.dart';

void main() {
  test(
    'playlist management: create, rename, delete, move, copy and delete track',
    () async {
      final harness = await TestHarness.create();
      addTearDown(harness.dispose);
      final controller = harness.controller;
      final server = harness.server;

      final created = await controller.createFolderPlaylist('新歌单');
      expect(server.folderCreateCalls, 1);
      expect(created.name, '新歌单');
      expect(controller.selectedPlaylistId, created.id);
      expect(
        controller.playlists.any((playlist) => playlist.name == '新歌单'),
        isTrue,
      );

      await controller.renameFolderPlaylist(created.id, '改名歌单');
      expect(server.folderRenameCalls, 1);
      expect(
        controller.playlists
            .firstWhere((playlist) => playlist.id == created.id)
            .name,
        '改名歌单',
      );

      await controller.moveLibraryTrack('local:a', created.id);
      expect(server.trackMoveCalls, 1);
      expect(controller.tracks.map((track) => track.id), contains('local:a'));

      await controller.copyLibraryTrack('local:a', created.id);
      expect(server.trackCopyCalls, 1);
      expect(controller.tracks.length, 2);

      await controller.deleteLibraryTrack('local:a');
      expect(server.trackDeleteCalls, 1);
      expect(
        controller.tracks.map((track) => track.id),
        isNot(contains('local:a')),
      );

      await controller.deleteFolderPlaylist(created.id);
      expect(server.folderDeleteCalls, 1);
      expect(
        controller.playlists.any((playlist) => playlist.id == created.id),
        isFalse,
      );
      expect(controller.selectedPlaylistId, 'all');

      final folders = await controller.loadLibraryFolders();
      expect(folders.single.name, '测试歌单');
    },
  );

  test('upload local track into a folder playlist or the music root', () async {
    final harness = await TestHarness.create();
    addTearDown(harness.dispose);
    final controller = harness.controller;
    final server = harness.server;

    final uploaded = await controller.uploadLibraryTrack(
      filename: '新上传歌曲.mp3',
      bytes: utf8.encode('fake-mp3-data'),
      targetPlaylistId: 'folder:test',
    );
    expect(server.trackUploadCalls, 1);
    expect(server.lastTrackUploadFilename, '新上传歌曲.mp3');
    expect(server.lastTrackUploadFields?['target_playlist_id'], 'folder:test');
    expect(uploaded.playlistId, 'folder:test');
    expect(uploaded.playlistName, '测试歌单');
    expect(controller.tracks.any((track) => track.id == uploaded.id), isTrue);

    final rootTrack = await controller.uploadLibraryTrack(
      filename: '根目录歌曲.flac',
      bytes: utf8.encode('fake-flac-data'),
      targetPlaylistId: 'uncategorized',
    );
    expect(server.trackUploadCalls, 2);
    expect(rootTrack.playlistId, 'uncategorized');
    expect(rootTrack.playlistName, '未分类');

    server.trackUploadError = '不支持的音频格式';
    await expectLater(
      controller.uploadLibraryTrack(
        filename: 'bad.txt',
        bytes: utf8.encode('x'),
        targetPlaylistId: 'folder:test',
      ),
      throwsA(isA<ApiError>()),
    );
  });

  test('AI settings, theme refresh and AI test API', () async {
    const theme = AIRecommendTheme(
      id: 'theme-hot',
      name: '热门歌曲',
      directory: '热门歌曲',
      scheduleEnabled: true,
      voiceCommand: '刷新本地热门歌曲',
      count: 8,
      maxSongs: 60,
    );
    final server = FakeServer();
    server.settings = server.settings.copyWith(
      aiSelectEnabled: false,
      aiApiUrl: 'https://api.example.com/v1',
      aiModel: 'model-a',
      aiRecommendThemes: const <AIRecommendTheme>[theme],
    );
    final harness = await TestHarness.create(server: server);
    addTearDown(harness.dispose);
    final controller = harness.controller;

    final settings = await controller.patchSettings(<String, dynamic>{
      'ai_select_enabled': true,
      'ai_api_key': 'secret-key',
      'ai_model': 'model-b',
      'ai_api_url': 'https://api.example.com/v1',
      'ai_recommend_themes': <Map<String, dynamic>>[theme.toJson()],
    });
    expect(server.lastSettingsPatch?['ai_select_enabled'], isTrue);
    expect(settings.aiSelectEnabled, isTrue);
    expect(settings.aiModel, 'model-b');
    expect(settings.aiApiKeySet, isTrue);
    expect(controller.settings.aiApiKeySet, isTrue);
    expect(controller.settings.aiRecommendThemes.single.id, 'theme-hot');
    expect(controller.settings.aiRecommendThemes.single.maxSongs, 60);

    final result = await controller.refreshSmartRecommendations(
      themeId: 'theme-hot',
    );
    expect(server.smartRecommendCalls, 1);
    expect(server.lastSmartRecommendThemeId, 'theme-hot');
    expect(result.added, 2);
    expect(result.skipped, 1);
    expect(
      controller.settings.aiRecommendThemes.single.lastRefreshedAt,
      isNotEmpty,
    );

    final testResult = await controller.api!.testAI(
      aiApiUrl: 'https://api.example.com/v1',
      aiApiKey: '',
      aiModel: 'model-b',
    );
    expect(server.aiTestCalls, 1);
    expect(server.lastAiTestPayload?['ai_model'], 'model-b');
    expect(testResult.ok, isTrue);
    expect(testResult.reply, 'OK');

    server.aiTestError = 'AI 不可用';
    await expectLater(
      controller.api!.testAI(
        aiApiUrl: 'https://api.example.com/v1',
        aiApiKey: '',
        aiModel: 'model-b',
      ),
      throwsA(
        predicate(
          (error) => error.toString().contains('AI 不可用'),
          'ApiError with server message',
        ),
      ),
    );
  });
}
