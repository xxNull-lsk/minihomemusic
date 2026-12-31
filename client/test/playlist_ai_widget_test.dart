import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/screens/admin/admin_ai_tab.dart';
import 'package:minihomemusic_client/screens/admin/admin_library_tab.dart';
import 'package:minihomemusic_client/screens/library_view.dart';
import 'package:minihomemusic_client/screens/playlist_drawer.dart';

import 'support/fakes.dart';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  String description = 'condition',
  int maxFrames = 360,
}) async {
  for (var frame = 0; frame < maxFrames; frame++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 8)),
    );
    if (predicate()) {
      await tester.pump();
      return;
    }
  }
  fail('Timed out waiting for $description');
}

void _setWindowSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _openMoreMenu(WidgetTester tester) async {
  await _tapVisible(tester, find.byTooltip('更多操作'));
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _tapMoreAction(WidgetTester tester, String label) async {
  await _openMoreMenu(tester);
  await _tapVisible(tester, find.text(label));
  await tester.pump(const Duration(milliseconds: 350));
}

FakeServer _buildServer() {
  const themeHot = AIRecommendTheme(
    id: 'theme-hot',
    name: '热门歌曲',
    keywords: '流行',
    directory: '热门歌曲',
    scheduleTime: '08:00',
    scheduleMode: 'daily',
    count: 8,
    scheduleEnabled: true,
    voiceCommand: '刷新本地热门歌曲',
  );
  final server = FakeServer();
  server.settings = server.settings.copyWith(
    aiSelectEnabled: false,
    aiApiUrl: 'https://api.example.com/v1',
    aiModel: 'model-a',
    aiRecommendThemes: const <AIRecommendTheme>[themeHot],
  );
  server.playlistOverrides = const <Playlist>[
    Playlist(id: 'all', name: '全部歌曲', kind: 'system', count: 2),
    Playlist(id: 'favorites', name: '我的收藏', kind: 'favorites', count: 0),
    Playlist(id: 'folder:test', name: '测试歌单', kind: 'folder', count: 1),
    Playlist(id: 'folder:theme-hot', name: '热门歌曲', kind: 'folder', count: 1),
    Playlist(id: 'folder:light', name: '轻音乐', kind: 'folder', count: 0),
  ];
  server.folderOverrides = const <LocalFolderInfo>[
    LocalFolderInfo(
      id: 'folder:test',
      name: '测试歌单',
      trackCount: 1,
      totalSize: 4096,
      totalDuration: 200,
      createdAt: '2026-12-28T09:00:00+08:00',
    ),
    LocalFolderInfo(
      id: 'folder:theme-hot',
      name: '热门歌曲',
      trackCount: 1,
      totalSize: 4096,
      totalDuration: 200,
      createdAt: '2026-12-28T09:00:00+08:00',
    ),
    LocalFolderInfo(
      id: 'folder:light',
      name: '轻音乐',
      trackCount: 0,
      createdAt: '2026-12-28T09:00:00+08:00',
    ),
  ];
  server.trackFolderAssignments['local:a'] = 'folder:theme-hot';
  server.trackFolderAssignments['local:b'] = 'folder:test';
  return server;
}

void main() {
  testWidgets(
    'library playlist management, AI playlists and admin library/AI tabs',
    (WidgetTester tester) async {
      final server = _buildServer();
      final harness = (await tester.runAsync(
        () => TestHarness.create(server: server),
      ))!;
      addTearDown(harness.disposeSync);
      _setWindowSize(tester, const Size(1280, 840));
      final controller = harness.controller;

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: controller, autoInitialize: false),
      );
      await tester.pump();

      // Sidebar groups AI and local folder playlists separately.
      expect(find.text('AI 推荐主题'), findsOneWidget);
      expect(find.text('本地文件夹歌单'), findsOneWidget);

      // --- Folder playlist management on the library page ----------------------
      await _tapVisible(tester, find.text('测试歌单').first);
      await _pumpUntil(
        tester,
        () =>
            find.byType(LibraryView).evaluate().isNotEmpty &&
            find.text('文件夹歌单').evaluate().isNotEmpty &&
            find.text('星河').evaluate().isNotEmpty,
        description: 'folder playlist selected',
      );
      expect(find.byTooltip('更多操作'), findsOneWidget);
      expect(find.byTooltip('新建歌单'), findsNothing);
      expect(find.byTooltip('重命名'), findsNothing);
      expect(find.byTooltip('删除歌单'), findsNothing);
      expect(find.byTooltip('管理歌单'), findsNothing);
      expect(find.byTooltip('上传歌曲'), findsNothing);
      expect(find.text('新建歌单'), findsNothing);
      expect(find.text('管理歌单'), findsNothing);
      expect(find.text('浏览本地曲库与文件夹歌单'), findsNothing);
      final folderActionY = tester.getCenter(find.text('播放全部')).dy;
      for (final finder in <Finder>[
        find.text('随机播放'),
        find.byTooltip('更多操作'),
      ]) {
        expect(
          (tester.getCenter(finder).dy - folderActionY).abs() <= 1,
          isTrue,
          reason: '$finder should stay on the same action row',
        );
      }
      await _openMoreMenu(tester);
      for (final label in <String>[
        '上传歌曲',
        '新建歌单',
        '重命名',
        '删除歌单',
        '管理歌单',
        '刷新曲库',
      ]) {
        expect(find.text(label), findsOneWidget, reason: '$label menu item');
      }

      // Upload dialog targets the current folder playlist by default.
      await _tapVisible(tester, find.text('上传歌曲'));
      await _pumpUntil(
        tester,
        () =>
            find.byType(Dialog).evaluate().isNotEmpty &&
            find.text('目标歌单').evaluate().isNotEmpty &&
            find.text('选择歌曲文件').evaluate().isNotEmpty &&
            find.text('开始上传').evaluate().isNotEmpty &&
            find.text('测试歌单（1 首）').evaluate().isNotEmpty,
        description: 'upload tracks dialog opened',
      );
      await _tapVisible(
        tester,
        find.descendant(of: find.byType(Dialog), matching: find.text('取消')),
      );
      await _pumpUntil(
        tester,
        () => find.byType(Dialog).evaluate().isEmpty,
        description: 'upload tracks dialog closed',
      );

      // Copy and move a local track via the track menu.
      await _tapVisible(tester, find.byTooltip('歌单操作').first);
      await _pumpUntil(
        tester,
        () => find.text('复制到其他歌单').evaluate().isNotEmpty,
        description: 'track menu opened',
      );
      await tester.pump(const Duration(milliseconds: 350));
      await _tapVisible(tester, find.text('复制到其他歌单'));
      await _pumpUntil(
        tester,
        () =>
            find.byType(Dialog).evaluate().isNotEmpty &&
            find.text('复制歌曲').evaluate().isNotEmpty,
        description: 'copy track dialog opened',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '确认复制'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.trackCopyCalls == 1 &&
            find.byType(Dialog).evaluate().isEmpty,
        description: 'track copied',
      );

      await _tapVisible(tester, find.byTooltip('歌单操作').first);
      await _pumpUntil(
        tester,
        () => find.text('移动到其他歌单').evaluate().isNotEmpty,
        description: 'track menu reopened',
      );
      await tester.pump(const Duration(milliseconds: 350));
      await _tapVisible(tester, find.text('移动到其他歌单'));
      await _pumpUntil(
        tester,
        () =>
            find.byType(Dialog).evaluate().isNotEmpty &&
            find.text('移动歌曲').evaluate().isNotEmpty,
        description: 'move track dialog opened',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '确认移动'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.trackMoveCalls == 1 &&
            find.byType(Dialog).evaluate().isEmpty &&
            find.text('这个歌单还是空的').evaluate().isNotEmpty,
        description: 'track moved out of folder playlist',
      );

      // Create, rename and delete a folder playlist from the hero menu.
      await _tapMoreAction(tester, '新建歌单');
      await _pumpUntil(
        tester,
        () => find.text('新建文件夹歌单').evaluate().isNotEmpty,
        description: 'create folder dialog opened',
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        '新歌单',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '创建歌单'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.folderCreateCalls == 1 &&
            find.byType(Dialog).evaluate().isEmpty &&
            find.text('新歌单').evaluate().isNotEmpty,
        description: 'folder playlist created',
      );

      await _tapMoreAction(tester, '重命名');
      await _pumpUntil(
        tester,
        () => find.text('重命名文件夹歌单').evaluate().isNotEmpty,
        description: 'rename folder dialog opened',
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        '改名歌单',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '确认改名'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.folderRenameCalls == 1 &&
            find.byType(Dialog).evaluate().isEmpty &&
            find.text('改名歌单').evaluate().isNotEmpty,
        description: 'folder playlist renamed',
      );

      await _tapMoreAction(tester, '删除歌单');
      await _pumpUntil(
        tester,
        () => find.text('删除文件夹歌单？').evaluate().isNotEmpty,
        description: 'delete folder dialog opened',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '确认删除'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.folderDeleteCalls == 1 &&
            find.byType(Dialog).evaluate().isEmpty &&
            controller.selectedPlaylistId == 'all',
        description: 'folder playlist deleted',
      );

      // --- AI playlist hero + admin AI tab ------------------------------------
      await _tapVisible(tester, find.text('热门歌曲').first);
      await _pumpUntil(
        tester,
        () =>
            find.text('AI推荐主题').evaluate().isNotEmpty &&
            find.text('定时刷新').evaluate().isNotEmpty &&
            find.byTooltip('更多操作').evaluate().isNotEmpty,
        description: 'AI playlist hero shown',
      );
      final aiActionY = tester.getCenter(find.text('播放全部')).dy;
      for (final finder in <Finder>[
        find.text('随机播放'),
        find.byTooltip('更多操作'),
      ]) {
        expect(
          (tester.getCenter(finder).dy - aiActionY).abs() <= 1,
          isTrue,
          reason: '$finder should stay on the same action row',
        );
      }
      expect(
        find.byType(PopupMenuItem<String>).evaluate().length,
        0,
        reason: 'hero menu should be closed before opening it',
      );
      expect(find.text('刷新歌单'), findsNothing);
      expect(find.text('新增主题'), findsNothing);
      expect(find.text('删除主题'), findsNothing);
      expect(find.text('管理主题'), findsNothing);
      expect(find.text('刷新曲库'), findsNothing);
      await _openMoreMenu(tester);
      for (final label in <String>[
        '上传歌曲',
        '刷新歌单',
        '刷新曲库',
        '新增主题',
        '删除主题',
        '管理主题',
      ]) {
        expect(find.text(label), findsOneWidget, reason: '$label menu item');
      }
      await _tapVisible(tester, find.text('刷新歌单'));
      await _pumpUntil(
        tester,
        () =>
            server.smartRecommendCalls == 1 &&
            server.lastSmartRecommendThemeId == 'theme-hot',
        description: 'AI playlist refreshed',
      );

      await _tapMoreAction(tester, '管理主题');
      await _pumpUntil(
        tester,
        () =>
            find.text('AI 自动选歌与智能推荐').evaluate().isNotEmpty &&
            find.text('#1 热门歌曲').evaluate().isNotEmpty,
        description: 'admin AI tab opened from library',
      );

      // AI config detection and save.
      await _tapVisible(tester, find.text('检测'));
      await _pumpUntil(
        tester,
        () =>
            server.aiTestCalls == 1 &&
            find.textContaining('连接成功，模型配置可用').evaluate().isNotEmpty,
        description: 'AI config test succeeded',
      );
      final aiCheckbox = find.descendant(
        of: find.byType(AdminAiTab),
        matching: find.byType(Checkbox),
      );
      await _tapVisible(tester, aiCheckbox.first);
      await _tapVisible(tester, find.text('保存 AI 设置'));
      await _pumpUntil(
        tester,
        () =>
            server.lastSettingsPatch?['ai_select_enabled'] == true &&
            controller.settings.aiSelectEnabled,
        description: 'AI settings saved',
      );

      // Add a theme via the structured dialog.
      await _tapVisible(tester, find.text('新增主题'));
      await _pumpUntil(
        tester,
        () => find.text('新增 AI 推荐主题').evaluate().isNotEmpty,
        description: 'add AI theme dialog opened',
      );
      expect(find.text('最大歌曲数量'), findsOneWidget);
      await tester.enterText(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextField),
            )
            .first,
        '轻音乐',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '添加主题'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            find.byType(Dialog).evaluate().isEmpty &&
            controller.settings.aiRecommendThemes.length == 2 &&
            find.text('#2 轻音乐').evaluate().isNotEmpty,
        description: 'AI theme added',
      );

      // Edit the first theme (change count).
      await _tapVisible(
        tester,
        find
            .descendant(
              of: find.byType(AdminAiTab),
              matching: find.widgetWithText(OutlinedButton, '修改'),
            )
            .first,
      );
      await _pumpUntil(
        tester,
        () => find.text('修改 AI 推荐主题').evaluate().isNotEmpty,
        description: 'edit AI theme dialog opened',
      );
      final editFields = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(editFields.at(3), '12');
      await tester.enterText(editFields.at(4), '80');
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '保存修改'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            find.byType(Dialog).evaluate().isEmpty &&
            controller.settings.aiRecommendThemes.first.count == 12 &&
            controller.settings.aiRecommendThemes.first.maxSongs == 80,
        description: 'AI theme edited',
      );

      // Delete the first theme together with its playlist folder.
      final deleteButtons = find.descendant(
        of: find.byType(AdminAiTab),
        matching: find.widgetWithText(TextButton, '删除'),
      );
      await _tapVisible(tester, deleteButtons.first);
      await _pumpUntil(
        tester,
        () =>
            find.text('删除 AI 推荐主题？').evaluate().isNotEmpty &&
            find.text('同时删除歌单「热门歌曲」').evaluate().isNotEmpty,
        description: 'delete AI theme dialog opened',
      );
      await _tapVisible(tester, find.text('同时删除歌单「热门歌曲」'));
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '删除主题和歌单'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            find.byType(Dialog).evaluate().isEmpty &&
            server.folderDeleteCalls == 2 &&
            controller.settings.aiRecommendThemes.length == 1 &&
            controller.playlists.every(
              (playlist) => playlist.id != 'folder:theme-hot',
            ),
        description: 'AI theme and folder deleted',
      );

      // Refresh all remaining themes.
      await _tapVisible(tester, find.text('立即刷新全部主题'));
      await _pumpUntil(
        tester,
        () =>
            server.smartRecommendCalls == 2 &&
            server.lastSmartRecommendThemeId == '',
        description: 'all AI themes refreshed',
      );

      // --- Admin library tab: settings save and folder creation/deletion ------
      await _tapVisible(tester, find.text('本地曲库').first);
      await _pumpUntil(
        tester,
        () =>
            find.text('音乐目录').evaluate().isNotEmpty &&
            find.text('本地文件夹歌单').evaluate().isNotEmpty,
        description: 'admin library tab shown',
      );
      expect(find.textContaining('另有 1 个 AI 推荐主题歌单'), findsOneWidget);
      expect(find.text('上传歌曲'), findsOneWidget);
      final libraryFields = find.descendant(
        of: find.byType(AdminLibraryTab),
        matching: find.byType(TextField),
      );
      await tester.enterText(libraryFields.at(0), '/new-music');
      await tester.enterText(libraryFields.at(1), 'tmp, cache');
      await _pumpUntil(
        tester,
        () => find.text('迁移原音乐目录下的文件').evaluate().isNotEmpty,
        description: 'migrate music option shown',
      );
      await _tapVisible(tester, find.text('迁移原音乐目录下的文件'));
      await _tapVisible(tester, find.text('保存曲库设置'));
      await _pumpUntil(
        tester,
        () =>
            server.settings.musicPath == '/new-music' &&
            server.settings.excludeDirs.length == 2 &&
            server.lastSettingsPatch?['migrate_music_files'] == true,
        description: 'library settings saved',
      );

      await _tapVisible(tester, find.text('新增文件夹歌单'));
      await _pumpUntil(
        tester,
        () => find.text('新建文件夹歌单').evaluate().isNotEmpty,
        description: 'admin create folder dialog opened',
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        '管理新歌单',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '创建歌单'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.folderCreateCalls == 2 &&
            find.byType(Dialog).evaluate().isEmpty &&
            find.text('管理新歌单').evaluate().isNotEmpty,
        description: 'admin folder created',
      );
      final folderDeleteButtons = find.descendant(
        of: find.byType(AdminLibraryTab),
        matching: find.widgetWithText(TextButton, '删除'),
      );
      await _tapVisible(tester, folderDeleteButtons.last);
      await _pumpUntil(
        tester,
        () => find.text('删除文件夹歌单？').evaluate().isNotEmpty,
        description: 'admin delete folder dialog opened',
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, '确认删除'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            server.folderDeleteCalls == 3 &&
            find.byType(Dialog).evaluate().isEmpty &&
            find.text('管理新歌单').evaluate().isEmpty,
        description: 'admin folder deleted',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );

  testWidgets(
    'playlist management and AI admin render on mobile without overflow',
    (WidgetTester tester) async {
      final server = _buildServer();
      final harness = (await tester.runAsync(
        () => TestHarness.create(server: server),
      ))!;
      addTearDown(harness.disposeSync);
      _setWindowSize(tester, const Size(420, 860));
      final controller = harness.controller;

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: controller, autoInitialize: false),
      );
      await tester.pump();

      // Playlist picker lives in the end drawer instead of pushing the page down.
      expect(find.text('AI 推荐主题'), findsNothing);
      expect(find.text('本地文件夹歌单'), findsNothing);
      await _pumpUntil(
        tester,
        () => find.byTooltip('选择歌单').evaluate().isNotEmpty,
        description: 'playlist drawer trigger shown',
      );
      await _tapVisible(tester, find.byTooltip('选择歌单'));
      await _pumpUntil(
        tester,
        () =>
            find.byType(PlaylistDrawer).evaluate().isNotEmpty &&
            find.text('选择歌单').evaluate().isNotEmpty &&
            find
                .descendant(
                  of: find.byType(PlaylistDrawer),
                  matching: find.byTooltip('管理主题'),
                )
                .evaluate()
                .isNotEmpty &&
            find
                .descendant(
                  of: find.byType(PlaylistDrawer),
                  matching: find.byTooltip('管理歌单'),
                )
                .evaluate()
                .isNotEmpty,
        description: 'playlist drawer opened',
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.descendant(
          of: find.byType(PlaylistDrawer),
          matching: find.text('管理主题'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(PlaylistDrawer),
          matching: find.text('管理歌单'),
        ),
        findsNothing,
      );
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(PlaylistDrawer),
          matching: find.text('测试歌单'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            find.byType(PlaylistDrawer).evaluate().isEmpty &&
            find.text('文件夹歌单').evaluate().isNotEmpty &&
            find.byTooltip('播放全部').evaluate().isNotEmpty &&
            find.byTooltip('更多操作').evaluate().isNotEmpty,
        description: 'narrow folder hero shown',
      );
      expect(find.text('新建歌单'), findsNothing);
      expect(find.text('刷新曲库'), findsNothing);
      expect(find.text('播放全部'), findsNothing);
      expect(find.text('随机播放'), findsNothing);
      final compactY = tester.getCenter(find.byTooltip('播放全部')).dy;
      expect(
        (tester.getCenter(find.byTooltip('随机播放')).dy - compactY).abs() <= 1,
        isTrue,
        reason: 'primary actions should stay on one compact row',
      );
      await _tapVisible(tester, find.byTooltip('更多操作'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('新建歌单'), findsOneWidget);
      expect(find.text('重命名'), findsOneWidget);
      expect(find.text('删除歌单'), findsOneWidget);
      expect(find.text('刷新曲库'), findsOneWidget);
      expect(find.text('管理歌单'), findsOneWidget);
      expect(find.text('上传歌曲'), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await _pumpUntil(
        tester,
        () => find.text('新建歌单').evaluate().isEmpty,
        description: 'more menu dismissed',
      );
      await _tapVisible(tester, find.byTooltip('选择歌单'));
      await _pumpUntil(
        tester,
        () =>
            find.byType(PlaylistDrawer).evaluate().isNotEmpty &&
            find
                .descendant(
                  of: find.byType(PlaylistDrawer),
                  matching: find.byTooltip('管理主题'),
                )
                .evaluate()
                .isNotEmpty,
        description: 'playlist drawer reopened',
      );
      await tester.pump(const Duration(milliseconds: 350));
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byType(PlaylistDrawer),
          matching: find.byTooltip('管理主题'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            find.byType(PlaylistDrawer).evaluate().isEmpty &&
            find.text('AI 自动选歌与智能推荐').evaluate().isNotEmpty,
        description: 'mobile admin AI tab shown',
      );
      await _tapVisible(tester, find.text('本地曲库').first);
      await _pumpUntil(
        tester,
        () => find.text('本地文件夹歌单').evaluate().isNotEmpty,
        description: 'mobile admin library tab shown',
      );
      expect(find.byType(AdminLibraryTab), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
    },
  );
}
