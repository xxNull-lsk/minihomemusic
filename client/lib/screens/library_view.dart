import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/admin_common.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/ai_themes.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import '../widgets/track_row.dart';
import 'admin/ai_theme_dialogs.dart';
import 'admin/playlist_dialogs.dart';

class LibraryView extends StatefulWidget {
  const LibraryView({
    super.key,
    required this.controller,
    this.onOpenAdminLibrary,
    this.onOpenAdminAi,
  });

  final AppController controller;
  final VoidCallback? onOpenAdminLibrary;
  final VoidCallback? onOpenAdminAi;

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  late final TextEditingController _filterController;
  bool _recommendRefreshing = false;

  @override
  void initState() {
    super.initState();
    _filterController = TextEditingController(
      text: widget.controller.libraryFilter,
    );
    widget.controller.addListener(_syncFilterFromController);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncFilterFromController);
    _filterController.dispose();
    super.dispose();
  }

  void _syncFilterFromController() {
    final value = widget.controller.libraryFilter;
    if (_filterController.text != value &&
        !_filterController.selection.isValid) {
      _filterController.text = value;
    } else if (_filterController.text != value && value.isEmpty) {
      _filterController.value = TextEditingValue(
        text: value,
        selection: const TextSelection.collapsed(offset: 0),
      );
    }
  }

  Future<void> _createFolderPlaylist() async {
    await showCreateFolderPlaylistDialog(context, widget.controller);
  }

  Future<void> _renameFolderPlaylist(Playlist playlist) async {
    await showRenameFolderPlaylistDialog(
      context,
      widget.controller,
      id: playlist.id,
      initialName: playlist.name,
    );
  }

  Future<void> _deleteFolderPlaylist(Playlist playlist) async {
    await showDeleteFolderPlaylistDialog(
      context,
      widget.controller,
      id: playlist.id,
      name: playlist.name,
      trackCount: playlist.count,
    );
  }

  Future<void> _transferTrack(Track track, {required bool move}) async {
    final controller = widget.controller;
    final selectedId = controller.selectedPlaylist?.id;
    final targets = controller.playlists
        .where(
          (playlist) => playlist.kind == 'folder' && playlist.id != selectedId,
        )
        .toList(growable: false);
    await showTrackTransferDialog(
      context,
      controller,
      track: track,
      move: move,
      targets: targets,
    );
  }

  Future<void> _deleteTrack(Track track) async {
    await showDeleteTrackDialog(context, widget.controller, track: track);
  }

  Future<void> _uploadTracks() async {
    final selected = widget.controller.selectedPlaylist;
    final initial = selected != null && selected.kind == 'folder'
        ? selected.id
        : 'uncategorized';
    await showUploadTracksDialog(
      context,
      widget.controller,
      initialPlaylistId: initial,
    );
  }

  Future<void> _refreshAiThemes() async {
    if (_recommendRefreshing) return;
    final controller = widget.controller;
    final selected = controller.selectedPlaylist;
    final themes = selected == null
        ? const <AIRecommendTheme>[]
        : themesForPlaylist(selected, controller.settings.aiRecommendThemes);
    if (themes.isEmpty) return;
    setState(() => _recommendRefreshing = true);
    var added = 0;
    var skipped = 0;
    var failed = 0;
    String? singleMessage;
    try {
      for (final theme in themes) {
        final result = await controller.refreshSmartRecommendations(
          themeId: theme.id,
        );
        added += result.added;
        skipped += result.skipped;
        failed += result.failed;
        if (themes.length == 1 && result.message.trim().isNotEmpty) {
          singleMessage = result.message.trim();
        }
      }
      if (!mounted) return;
      controller.showMessage(
        singleMessage ?? 'AI 推荐歌单已刷新：新增 $added 首，已缓存 $skipped 首，失败 $failed 首',
      );
    } catch (e) {
      if (!mounted) return;
      controller.showMessage(adminErrorMessage(e, '刷新 AI 推荐歌单失败'), error: true);
    } finally {
      if (mounted) {
        setState(() => _recommendRefreshing = false);
      }
    }
  }

  Future<void> _addAiTheme() async {
    final controller = widget.controller;
    final themes = controller.settings.aiRecommendThemes;
    final created = await showAiThemeEditorDialog(
      context,
      existingThemes: themes,
      onSave: (theme) async {
        await controller.patchSettings(<String, dynamic>{
          'ai_recommend_themes': <Map<String, dynamic>>[
            ...themes.map((item) => item.toJson()),
            theme.toJson(),
          ],
        });
      },
    );
    if (created == null || !mounted) return;
    controller.showMessage('AI 推荐主题已添加');
    unawaited(controller.reloadPlaylists().catchError((Object _) {}));
  }

  Future<void> _deleteAiTheme() async {
    final controller = widget.controller;
    final themes = controller.settings.aiRecommendThemes;
    final selected = controller.selectedPlaylist;
    final selectedThemes = selected == null
        ? const <AIRecommendTheme>[]
        : themesForPlaylist(selected, themes);
    if (selectedThemes.isEmpty) return;
    final target = selectedThemes.first;
    List<LocalFolderInfo> folders;
    try {
      folders = await controller.loadLibraryFolders();
    } catch (_) {
      folders = const <LocalFolderInfo>[];
    }
    if (!mounted) return;
    final result = await showDeleteAiThemeDialog(
      context,
      theme: target,
      allThemes: themes,
      folders: folders,
    );
    if (result == null || !mounted) return;
    try {
      final nextThemes = themes
          .where((theme) => theme.id != target.id)
          .toList(growable: false);
      await controller.patchSettings(<String, dynamic>{
        'ai_recommend_themes': nextThemes
            .map((theme) => theme.toJson())
            .toList(growable: false),
      });
      var message = 'AI 推荐主题已删除';
      if (result.deleteFolder) {
        final folder = themeDeleteFolderInfo(target, folders);
        if (folder != null && themeDeleteFolderEligible(target, themes)) {
          await controller.deleteFolderPlaylist(folder.id);
          message = 'AI 推荐主题已删除，歌单「${folder.name}」也已删除';
        }
      }
      if (!mounted) return;
      controller.showMessage(message);
      unawaited(controller.reloadPlaylists().catchError((Object _) {}));
    } catch (e) {
      if (!mounted) return;
      controller.showMessage(adminErrorMessage(e, '删除 AI 推荐主题失败'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 780;
        final horizontalPadding = wide ? 24.0 : 14.0;
        final tracks = controller.filteredTracks;
        final allTracks = controller.tracks;
        final selected = controller.selectedPlaylist;
        final themes = controller.settings.aiRecommendThemes;
        final selectedThemes = selected == null
            ? const <AIRecommendTheme>[]
            : themesForPlaylist(selected, themes);
        final isAI = selectedThemes.isNotEmpty;
        final isLocalFolder = selected?.kind == 'folder' && !isAI;
        final canManageFolder =
            selected?.kind == 'folder' &&
            selected?.id != 'uncategorized' &&
            !isAI;
        final canManageTracks = selected?.kind == 'folder';
        final scheduled = selectedThemes.any((theme) => theme.scheduleEnabled);
        final showTrackMenu =
            canManageTracks && tracks.any((track) => track.isLocal);
        final totalDuration = allTracks.fold<double>(
          0,
          (sum, track) => sum + track.duration,
        );
        final cachedCount = allTracks.where(controller.isTrackCached).length;
        final scanning = controller.libraryStatus.scanning;
        final colors = context.appColors;
        final glass = colors.isLiquidGlass;
        const glassRowGradient = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0x1FFFFFFF), Color(0x0DFFFFFF)],
        );

        return RefreshIndicator(
          color: context.appColors.pine700,
          onRefresh: controller.refreshLibrary,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: <Widget>[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    18,
                    horizontalPadding,
                    12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _LibraryHero(
                        controller: controller,
                        selected: selected,
                        totalDuration: totalDuration,
                        totalTracks: allTracks.length,
                        cachedCount: cachedCount,
                        scanning: scanning,
                        wide: wide,
                        themes: themes,
                        isAI: isAI,
                        isLocalFolder: isLocalFolder,
                        scheduled: scheduled,
                        canManageFolder: canManageFolder,
                        recommendRefreshing: _recommendRefreshing,
                        onCreateFolder: _createFolderPlaylist,
                        onRenameFolder: selected == null
                            ? null
                            : () => _renameFolderPlaylist(selected),
                        onDeleteFolder: selected == null
                            ? null
                            : () => _deleteFolderPlaylist(selected),
                        onRefreshAi: _refreshAiThemes,
                        onAddAiTheme: _addAiTheme,
                        onDeleteAiTheme: _deleteAiTheme,
                        onManageLibrary: widget.onOpenAdminLibrary,
                        onManageAi: widget.onOpenAdminAi,
                        onUploadTracks: _uploadTracks,
                      ),
                      const SizedBox(height: 12),
                      _glassBlur(
                        context,
                        TextField(
                          controller: _filterController,
                          onChanged: controller.setLibraryFilter,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: wide
                                ? '筛选当前歌单的歌曲、歌手、专辑或文件名…'
                                : '筛选歌曲、歌手、专辑…',
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              size: 20,
                            ),
                            suffixIcon: _filterController.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清除筛选',
                                    onPressed: () {
                                      _filterController.clear();
                                      controller.setLibraryFilter('');
                                      setState(() {});
                                    },
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                    ),
                                  ),
                          ),
                        ),
                        radius: 18,
                        sigma: 24,
                      ),
                      if (controller.libraryStatus.error != null &&
                          controller
                              .libraryStatus
                              .error!
                              .isNotEmpty) ...<Widget>[
                        const SizedBox(height: 10),
                        ErrorBanner(message: controller.libraryStatus.error!),
                      ],
                      const SizedBox(height: 6),
                    ],
                  ),
                ),
              ),
              if (controller.tracksLoading && allTracks.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (controller.tracksError != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: ErrorBanner(
                          message: controller.tracksError!,
                          retryLabel: '重新加载',
                          onRetry: controller.retryLoadTracks,
                        ),
                      ),
                    ),
                  ),
                )
              else if (allTracks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: isAI
                        ? Icons.auto_awesome_rounded
                        : Icons.library_music_outlined,
                    title: controller.libraryStatus.scanning
                        ? '正在扫描曲库…'
                        : (isAI ? '这个 AI 推荐歌单还是空的' : '这个歌单还是空的'),
                    message: scanning
                        ? '服务端正在扫描音乐目录，完成后歌曲会自动出现。'
                        : (isAI
                              ? '点击上方「刷新歌单」，让 AI 按主题推荐歌曲并下载到这个歌单。'
                              : '可以在服务端设置音乐目录，或在线搜歌后下载到曲库。'),
                    action: isAI
                        ? OutlinedButton.icon(
                            onPressed: (_recommendRefreshing || scanning)
                                ? null
                                : _refreshAiThemes,
                            icon: _recommendRefreshing
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 18,
                                  ),
                            label: Text(_recommendRefreshing ? '刷新中…' : '刷新歌单'),
                          )
                        : OutlinedButton.icon(
                            onPressed: scanning
                                ? null
                                : controller.refreshLibrary,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: Text(scanning ? '扫描中…' : '重新扫描曲库'),
                          ),
                  ),
                )
              else if (tracks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.search_off_rounded,
                    title: '没有匹配的歌曲',
                    message: '当前筛选「${controller.libraryFilter.trim()}」没有命中结果。',
                    action: OutlinedButton(
                      onPressed: () {
                        _filterController.clear();
                        controller.setLibraryFilter('');
                        setState(() {});
                      },
                      child: const Text('清除筛选'),
                    ),
                  ),
                )
              else ...<Widget>[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    0,
                    horizontalPadding,
                    0,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _glassBlur(
                      context,
                      Container(
                        decoration: BoxDecoration(
                          color: glass ? null : colors.paper,
                          gradient: glass
                              ? const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: <Color>[
                                    Color(0x66FFFFFF),
                                    Color(0x30FFFFFF),
                                  ],
                                )
                              : null,
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(glass ? 20 : 16),
                          ),
                          border: Border(
                            top: BorderSide(
                              color: glass
                                  ? Colors.white.withValues(alpha: 0.58)
                                  : colors.line,
                              width: glass ? 1.2 : 1,
                            ),
                            left: BorderSide(
                              color: glass
                                  ? Colors.white.withValues(alpha: 0.58)
                                  : colors.line,
                              width: glass ? 1.2 : 1,
                            ),
                            right: BorderSide(
                              color: glass
                                  ? Colors.white.withValues(alpha: 0.58)
                                  : colors.line,
                              width: glass ? 1.2 : 1,
                            ),
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(glass ? 20 : 16),
                          ),
                          child: TrackListHeader(
                            showAlbum: wide,
                            hasMenu: showTrackMenu,
                          ),
                        ),
                      ),
                      radius: 20,
                      sigma: 26,
                      topOnly: true,
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    0,
                    horizontalPadding,
                    24,
                  ),
                  sliver: SliverList.builder(
                    itemCount: tracks.length,
                    itemBuilder: (context, index) {
                      final track = tracks[index];
                      final active = controller.player.track?.id == track.id;
                      final preparing = controller.isPreparingCurrent && active;
                      return Container(
                        decoration: BoxDecoration(
                          color: glass ? null : colors.paper,
                          gradient: glass ? glassRowGradient : null,
                          border: Border(
                            left: BorderSide(
                              color: glass
                                  ? Colors.white.withValues(alpha: 0.58)
                                  : colors.line,
                              width: glass ? 1.2 : 1,
                            ),
                            right: BorderSide(
                              color: glass
                                  ? Colors.white.withValues(alpha: 0.58)
                                  : colors.line,
                              width: glass ? 1.2 : 1,
                            ),
                            bottom: BorderSide(
                              color: glass
                                  ? Colors.white.withValues(
                                      alpha: index == tracks.length - 1
                                          ? 0.58
                                          : 0.28,
                                    )
                                  : index == tracks.length - 1
                                  ? colors.line
                                  : colors.line.withValues(alpha: 0.55),
                              width: glass ? 1.2 : 1,
                            ),
                          ),
                          borderRadius: index == tracks.length - 1
                              ? BorderRadius.vertical(
                                  bottom: Radius.circular(glass ? 20 : 16),
                                )
                              : null,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: TrackRow(
                          track: track,
                          index: index,
                          controller: controller,
                          showAlbum: wide,
                          active: active,
                          playing: active && controller.player.playing,
                          preparing: preparing,
                          onTap: () => controller.playTrack(tracks, index),
                          onMove: canManageTracks && track.isLocal
                              ? () => _transferTrack(track, move: true)
                              : null,
                          onCopy: canManageTracks && track.isLocal
                              ? () => _transferTrack(track, move: false)
                              : null,
                          onDelete: canManageTracks && track.isLocal
                              ? () => _deleteTrack(track)
                              : null,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

Widget _glassBlur(
  BuildContext context,
  Widget child, {
  double radius = 18,
  double sigma = 26,
  bool topOnly = false,
}) {
  if (!context.appColors.isLiquidGlass) return child;
  final borderRadius = topOnly
      ? BorderRadius.vertical(top: Radius.circular(radius))
      : BorderRadius.circular(radius);
  return ClipRRect(
    borderRadius: borderRadius,
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
      child: child,
    ),
  );
}

class _LibraryHero extends StatelessWidget {
  const _LibraryHero({
    required this.controller,
    required this.selected,
    required this.totalDuration,
    required this.totalTracks,
    required this.cachedCount,
    required this.scanning,
    required this.wide,
    required this.themes,
    required this.isAI,
    required this.isLocalFolder,
    required this.scheduled,
    required this.canManageFolder,
    required this.recommendRefreshing,
    required this.onCreateFolder,
    required this.onRenameFolder,
    required this.onDeleteFolder,
    required this.onRefreshAi,
    required this.onAddAiTheme,
    required this.onDeleteAiTheme,
    required this.onManageLibrary,
    required this.onManageAi,
    required this.onUploadTracks,
  });

  final AppController controller;
  final Playlist? selected;
  final double totalDuration;
  final int totalTracks;
  final int cachedCount;
  final bool scanning;
  final bool wide;
  final List<AIRecommendTheme> themes;
  final bool isAI;
  final bool isLocalFolder;
  final bool scheduled;
  final bool canManageFolder;
  final bool recommendRefreshing;
  final VoidCallback onCreateFolder;
  final VoidCallback? onRenameFolder;
  final VoidCallback? onDeleteFolder;
  final VoidCallback onRefreshAi;
  final VoidCallback onAddAiTheme;
  final VoidCallback onDeleteAiTheme;
  final VoidCallback? onManageLibrary;
  final VoidCallback? onManageAi;
  final VoidCallback onUploadTracks;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final glass = colors.isLiquidGlass;
    final filterActive = controller.libraryFilter.trim().isNotEmpty;
    final shownCount = controller.filteredTracks.length;
    final subtitleParts = <String>[
      filterActive ? '筛选 $shownCount / $totalTracks 首' : '$totalTracks 首歌曲',
      if (totalDuration > 0) formatTotalDuration(totalDuration),
      if (cachedCount > 0) '已缓存 $cachedCount 首',
    ];
    final scheduleThemes = selected == null
        ? const <AIRecommendTheme>[]
        : themesForPlaylist(
            selected!,
            themes,
          ).where((theme) => theme.scheduleEnabled).toList(growable: false);

    final playAllButton = FilledButton.icon(
      onPressed: totalTracks == 0
          ? null
          : () => controller.playAll(controller.tracks),
      icon: const Icon(Icons.play_arrow_rounded, size: 20),
      label: const Text('播放全部'),
    );
    final shuffleButton = OutlinedButton.icon(
      onPressed: totalTracks == 0
          ? null
          : () => controller.playAll(controller.tracks, shuffle: true),
      icon: const Icon(Icons.shuffle_rounded, size: 18),
      label: const Text('随机播放'),
    );
    final refreshLibraryButton = OutlinedButton.icon(
      onPressed: scanning ? null : controller.refreshLibrary,
      icon: scanning
          ? const SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_rounded, size: 18),
      label: Text(scanning ? '扫描中…' : '刷新曲库'),
    );

    Widget iconAction({
      required String tooltip,
      required IconData icon,
      required VoidCallback? onPressed,
      bool danger = false,
    }) {
      final foreground = danger ? colors.clay : colors.inkSoft;
      return IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        icon: Icon(icon, size: 18),
        style: IconButton.styleFrom(
          foregroundColor: foreground,
          disabledForegroundColor: foreground.withValues(alpha: 0.4),
          backgroundColor: glass ? Colors.white.withValues(alpha: 0.30) : null,
          side: BorderSide(
            color: glass
                ? Colors.white.withValues(alpha: 0.72)
                : (danger ? colors.clay.withValues(alpha: 0.4) : colors.line),
            width: glass ? 1.2 : 1,
          ),
          shape: const CircleBorder(),
        ),
      );
    }

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        playAllButton,
        shuffleButton,
        iconAction(
          tooltip: '上传歌曲',
          icon: Icons.upload_file_rounded,
          onPressed: onUploadTracks,
        ),
        if (isAI) ...<Widget>[
          OutlinedButton.icon(
            onPressed: recommendRefreshing ? null : onRefreshAi,
            icon: recommendRefreshing
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome_rounded, size: 18),
            label: Text(recommendRefreshing ? '刷新中…' : '刷新歌单'),
          ),
          iconAction(
            tooltip: '新增主题',
            icon: Icons.add_rounded,
            onPressed: recommendRefreshing ? null : onAddAiTheme,
          ),
          iconAction(
            tooltip: '删除主题',
            icon: Icons.delete_outline_rounded,
            onPressed: recommendRefreshing ? null : onDeleteAiTheme,
            danger: true,
          ),
          iconAction(
            tooltip: '管理主题',
            icon: Icons.settings_outlined,
            onPressed: onManageAi,
          ),
        ] else ...<Widget>[
          iconAction(
            tooltip: '新建歌单',
            icon: Icons.create_new_folder_outlined,
            onPressed: onCreateFolder,
          ),
          if (canManageFolder) ...<Widget>[
            iconAction(
              tooltip: '重命名',
              icon: Icons.drive_file_rename_outline_rounded,
              onPressed: onRenameFolder,
            ),
            iconAction(
              tooltip: '删除歌单',
              icon: Icons.delete_outline_rounded,
              onPressed: onDeleteFolder,
              danger: true,
            ),
          ],
          iconAction(
            tooltip: '管理歌单',
            icon: Icons.settings_outlined,
            onPressed: onManageLibrary,
          ),
        ],
        refreshLibraryButton,
      ],
    );

    final secondaryItems =
        <({String value, String label, IconData icon, bool danger})>[
          (
            value: 'upload-tracks',
            label: '上传歌曲',
            icon: Icons.upload_file_rounded,
            danger: false,
          ),
          if (isAI) ...<
            ({String value, String label, IconData icon, bool danger})
          >[
            (
              value: 'refresh-ai',
              label: recommendRefreshing ? '刷新中…' : '刷新歌单',
              icon: Icons.auto_awesome_rounded,
              danger: false,
            ),
            (
              value: 'refresh-library',
              label: scanning ? '扫描中…' : '刷新曲库',
              icon: Icons.refresh_rounded,
              danger: false,
            ),
            (
              value: 'add-theme',
              label: '新增主题',
              icon: Icons.add_rounded,
              danger: false,
            ),
            (
              value: 'delete-theme',
              label: '删除主题',
              icon: Icons.delete_outline_rounded,
              danger: true,
            ),
            (
              value: 'manage-theme',
              label: '管理主题',
              icon: Icons.settings_outlined,
              danger: false,
            ),
          ] else ...<
            ({String value, String label, IconData icon, bool danger})
          >[
            (
              value: 'refresh-library',
              label: scanning ? '扫描中…' : '刷新曲库',
              icon: Icons.refresh_rounded,
              danger: false,
            ),
            (
              value: 'create',
              label: '新建歌单',
              icon: Icons.create_new_folder_outlined,
              danger: false,
            ),
            if (canManageFolder) ...<
              ({String value, String label, IconData icon, bool danger})
            >[
              (
                value: 'rename',
                label: '重命名',
                icon: Icons.drive_file_rename_outline_rounded,
                danger: false,
              ),
              (
                value: 'delete-folder',
                label: '删除歌单',
                icon: Icons.delete_outline_rounded,
                danger: true,
              ),
            ],
            (
              value: 'manage-library',
              label: '管理歌单',
              icon: Icons.settings_outlined,
              danger: false,
            ),
          ],
        ];

    void handleSecondary(String value) {
      final callback = switch (value) {
        'upload-tracks' => onUploadTracks,
        'refresh-ai' => onRefreshAi,
        'add-theme' => onAddAiTheme,
        'delete-theme' => onDeleteAiTheme,
        'manage-theme' => onManageAi,
        'create' => onCreateFolder,
        'rename' => onRenameFolder,
        'delete-folder' => onDeleteFolder,
        'manage-library' => onManageLibrary,
        'refresh-library' => controller.refreshLibrary,
        _ => null,
      };
      callback?.call();
    }

    final compactButtonStyle = FilledButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      minimumSize: const Size(0, 38),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final compactActions = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        FilledButton.icon(
          onPressed: totalTracks == 0
              ? null
              : () => controller.playAll(controller.tracks),
          style: compactButtonStyle,
          icon: const Icon(Icons.play_arrow_rounded, size: 19),
          label: const Text('播放全部'),
        ),
        OutlinedButton.icon(
          onPressed: totalTracks == 0
              ? null
              : () => controller.playAll(controller.tracks, shuffle: true),
          style: compactButtonStyle,
          icon: const Icon(Icons.shuffle_rounded, size: 17),
          label: const Text('随机播放'),
        ),
        PopupMenuButton<String>(
          tooltip: '更多操作',
          icon: const Icon(Icons.more_horiz_rounded),
          style: IconButton.styleFrom(
            backgroundColor: glass
                ? Colors.white.withValues(alpha: 0.30)
                : null,
            side: BorderSide(
              color: glass ? Colors.white.withValues(alpha: 0.72) : colors.line,
              width: glass ? 1.2 : 1,
            ),
            shape: const CircleBorder(),
          ),
          onSelected: handleSecondary,
          itemBuilder: (context) => <PopupMenuEntry<String>>[
            for (final item in secondaryItems)
              PopupMenuItem<String>(
                value: item.value,
                enabled: !(item.value == 'refresh-ai' && recommendRefreshing),
                child: Row(
                  children: <Widget>[
                    Icon(
                      item.icon,
                      size: 18,
                      color: item.danger
                          ? context.appColors.clay
                          : context.appColors.muted,
                    ),
                    const SizedBox(width: 9),
                    Text(
                      item.label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: item.danger
                            ? context.appColors.clay
                            : context.appColors.ink,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );

    final kickerLabel = isAI
        ? 'AI推荐主题'
        : (isLocalFolder ? '文件夹歌单' : (selected?.kindLabel ?? '音乐库'));
    final kickerIcon = isAI
        ? Icons.auto_awesome_rounded
        : (selected?.isFolder == true
              ? Icons.folder_rounded
              : Icons.library_music_rounded);

    return GlassContainer(
      padding: EdgeInsets.all(wide ? 22 : 16),
      borderRadius: BorderRadius.circular(glass ? 24 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              PillBadge(
                label: kickerLabel,
                icon: kickerIcon,
                compact: true,
                foreground: glass ? colors.pine700 : null,
                background: glass ? Colors.white.withValues(alpha: 0.42) : null,
              ),
              if (isAI && scheduled)
                Tooltip(
                  message: scheduleThemes.isEmpty
                      ? '已开启定时刷新'
                      : scheduleThemes
                            .map(
                              (theme) =>
                                  '${theme.name}：${formatThemeSchedule(theme)}',
                            )
                            .join('\n'),
                  child: PillBadge(
                    label: '定时刷新',
                    icon: Icons.schedule_rounded,
                    foreground: context.appColors.amberDeep,
                    background: context.appColors.amberSoft,
                    compact: true,
                  ),
                ),
              if (scanning)
                PillBadge(
                  label: '正在扫描',
                  foreground: context.appColors.amberDeep,
                  background: context.appColors.amberSoft,
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            selected?.name ?? '音乐库',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: pinDisplayStyle(context, size: wide ? 26 : 21),
          ),
          const SizedBox(height: 4),
          Text(
            subtitleParts.isEmpty ? '0 首歌曲' : subtitleParts.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: context.appColors.muted),
          ),
          SizedBox(height: wide ? 14 : 12),
          wide ? actions : compactActions,
        ],
      ),
    );
  }
}
