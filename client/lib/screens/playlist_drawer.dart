import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/ai_themes.dart';

class PlaylistDrawer extends StatelessWidget {
  const PlaylistDrawer({
    super.key,
    required this.controller,
    required this.onSelectPlaylist,
    required this.onManagePlaylists,
    required this.onManageAiThemes,
  });

  final AppController controller;
  final ValueChanged<String> onSelectPlaylist;
  final VoidCallback onManagePlaylists;
  final VoidCallback onManageAiThemes;

  @override
  Widget build(BuildContext context) {
    final playlists = controller.playlists;
    final themes = controller.settings.aiRecommendThemes;
    final systemPlaylists = playlists
        .where((playlist) => playlist.kind != 'folder')
        .toList(growable: false);
    final folderPlaylists = playlists
        .where((playlist) => playlist.kind == 'folder')
        .toList(growable: false);
    final aiPlaylists = folderPlaylists
        .where((playlist) => themesForPlaylist(playlist, themes).isNotEmpty)
        .toList(growable: false);
    final localFolderPlaylists = folderPlaylists
        .where((playlist) => themesForPlaylist(playlist, themes).isEmpty)
        .toList(growable: false);
    final screenWidth = MediaQuery.sizeOf(context).width;

    void select(Playlist playlist) {
      Navigator.of(context).pop();
      onSelectPlaylist(playlist.id);
    }

    void manage(VoidCallback callback) {
      Navigator.of(context).pop();
      callback();
    }

    return Drawer(
      width: screenWidth < 328 ? screenWidth : 328,
      backgroundColor: context.appColors.paper,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(20)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 8, 10),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.queue_music_rounded,
                    size: 20,
                    color: context.appColors.pine700,
                  ),
                  const SizedBox(width: 9),
                  Text('选择歌单', style: pinDisplayStyle(context, size: 19)),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 18),
                children: <Widget>[
                  for (final playlist in systemPlaylists)
                    _DrawerPlaylistTile(
                      playlist: playlist,
                      selected: playlist.id == controller.selectedPlaylistId,
                      themes: themes,
                      onTap: () => select(playlist),
                    ),
                  if (themes.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    _DrawerGroupHeader(
                      title: 'AI 推荐主题',
                      tooltip: '管理主题',
                      onManage: () => manage(onManageAiThemes),
                    ),
                    if (aiPlaylists.isEmpty)
                      const _DrawerEmptyHint('暂无歌单')
                    else
                      for (final playlist in aiPlaylists)
                        _DrawerPlaylistTile(
                          playlist: playlist,
                          selected:
                              playlist.id == controller.selectedPlaylistId,
                          themes: themes,
                          onTap: () => select(playlist),
                        ),
                  ],
                  const SizedBox(height: 8),
                  _DrawerGroupHeader(
                    title: '本地文件夹歌单',
                    tooltip: '管理歌单',
                    onManage: () => manage(onManagePlaylists),
                  ),
                  if (localFolderPlaylists.isEmpty)
                    const _DrawerEmptyHint('暂无歌单')
                  else
                    for (final playlist in localFolderPlaylists)
                      _DrawerPlaylistTile(
                        playlist: playlist,
                        selected: playlist.id == controller.selectedPlaylistId,
                        themes: themes,
                        onTap: () => select(playlist),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerGroupHeader extends StatelessWidget {
  const _DrawerGroupHeader({
    required this.title,
    required this.tooltip,
    required this.onManage,
  });

  final String title;
  final String tooltip;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 0, 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: context.appColors.muted,
              ),
            ),
          ),
          IconButton(
            onPressed: onManage,
            tooltip: tooltip,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            icon: Icon(
              Icons.settings_outlined,
              size: 18,
              color: context.appColors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

class _DrawerEmptyHint extends StatelessWidget {
  const _DrawerEmptyHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: context.appColors.mutedLight),
      ),
    );
  }
}

class _DrawerPlaylistTile extends StatelessWidget {
  const _DrawerPlaylistTile({
    required this.playlist,
    required this.selected,
    required this.themes,
    required this.onTap,
  });

  final Playlist playlist;
  final bool selected;
  final List<AIRecommendTheme> themes;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final badges = playlistThemeBadges(playlist, themes);
    final icon = badges.ai
        ? Icons.auto_awesome_rounded
        : switch (playlist.kind) {
            'favorites' => Icons.favorite_rounded,
            'system' when playlist.id == 'recent' => Icons.schedule_rounded,
            'folder' => Icons.folder_rounded,
            _ => Icons.library_music_rounded,
          };
    final colors = context.appColors;
    final foreground = selected ? colors.onSelectedTile : colors.inkSoft;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? colors.selectedTile : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: <Widget>[
                Icon(
                  icon,
                  size: 17,
                  color: selected ? colors.amber : colors.muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          playlist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: foreground,
                          ),
                        ),
                      ),
                      if (badges.scheduled) ...<Widget>[
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: selected
                                ? colors.onSelectedTile.withValues(alpha: 0.16)
                                : colors.jadeSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '定时',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? colors.onSelectedTile
                                  : colors.pine700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${playlist.count}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: selected
                        ? colors.onSelectedTile.withValues(alpha: 0.72)
                        : colors.mutedLight,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
