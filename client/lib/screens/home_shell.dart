import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/weather_background.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/ai_themes.dart';
import '../widgets/brand_mark.dart';
import '../widgets/hero_backdrop.dart';
import '../widgets/linux_window_frame.dart';
import '../widgets/player_widgets.dart';
import '../widgets/weather_background.dart';
import 'library_view.dart';
import 'now_playing_page.dart';
import 'playlist_drawer.dart';
import 'queue_view.dart';
import 'search_view.dart';
import 'admin/system_admin_view.dart';
import 'settings_view.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  AppSection _section = AppSection.library;
  final ValueNotifier<AdminSection> _adminSection = ValueNotifier<AdminSection>(
    AdminSection.binding,
  );

  @override
  void dispose() {
    _adminSection.dispose();
    super.dispose();
  }

  void _selectSection(AppSection section) {
    if (_section == section) return;
    setState(() => _section = section);
  }

  void _openAdmin(AdminSection section) {
    _adminSection.value = section;
    _selectSection(AppSection.admin);
  }

  Future<void> _openSettingsPage() {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _SettingsPageScaffold(
          title: '本地设置',
          child: SettingsView(controller: widget.controller),
        ),
      ),
    );
  }

  Future<void> _openAdminPage(AdminSection section) {
    _adminSection.value = section;
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _SettingsPageScaffold(
          title: '后台管理',
          child: SystemAdminView(
            app: widget.controller,
            sectionNotifier: _adminSection,
          ),
        ),
      ),
    );
  }

  void _selectPlaylist(String playlistId) {
    setState(() => _section = AppSection.library);
    widget.controller.selectPlaylist(playlistId);
  }

  Future<void> _showNowPlaying() async {
    final size = MediaQuery.sizeOf(context);
    final isPortraitPhone = size.width < 900 && size.height >= size.width;
    if (!isPortraitPhone) {
      _selectSection(AppSection.queue);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => NowPlayingPage(controller: widget.controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final desktop = constraints.maxWidth >= 900;
            final pages = <Widget>[
              LibraryView(
                controller: controller,
                onOpenAdminLibrary: () => desktop
                    ? _openAdmin(AdminSection.library)
                    : _openAdminPage(AdminSection.library),
                onOpenAdminAi: () => desktop
                    ? _openAdmin(AdminSection.ai)
                    : _openAdminPage(AdminSection.ai),
              ),
              SearchView(controller: controller),
              QueueView(controller: controller),
              SettingsView(controller: controller),
              SystemAdminView(app: controller, sectionNotifier: _adminSection),
            ];
            final body = IndexedStack(index: _section.index, children: pages);

            Widget withWeather(Widget shell) {
              final showWeather =
                  controller.weatherBackgroundEnabled &&
                  (_section == AppSection.library ||
                      _section == AppSection.queue);
              if (!showWeather) return shell;
              final weather = controller.weather ?? WeatherState.fallback();
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  shell,
                  WeatherScene(weather: weather, palette: context.appColors),
                ],
              );
            }

            if (desktop) {
              return withWeather(
                Scaffold(
                body: Column(
                  children: <Widget>[
                    Expanded(
                      child: Row(
                        children: <Widget>[
                          SizedBox(
                            width: 264,
                            child: _DesktopSidebar(
                              controller: controller,
                              section: _section,
                              onSelectSection: _selectSection,
                              onSelectPlaylist: _selectPlaylist,
                              onManagePlaylists: () =>
                                  _openAdmin(AdminSection.library),
                              onManageAIThemes: () =>
                                  _openAdmin(AdminSection.ai),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              children: <Widget>[
                                _TopBar(
                                  controller: controller,
                                  desktop: true,
                                  section: _section,
                                ),
                                Expanded(child: body),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_section == AppSection.library ||
                        _section == AppSection.queue)
                      PlayerDock(
                        controller: controller,
                        onOpenQueue: () => _selectSection(AppSection.queue),
                        onOpenNowPlaying: _showNowPlaying,
                      ),
                  ],
                ),
              ),
              );
            }

            final wideLayout =
                MediaQuery.orientationOf(context) == Orientation.landscape ||
                constraints.maxWidth >= 780;
            final selectedTabIndex = switch (_section) {
              AppSection.library => 0,
              AppSection.queue => 1,
              AppSection.search => 2,
              _ => 0,
            };
            final showPlaylistDrawer = _section == AppSection.library;
            final showQueueDrawer = _section == AppSection.queue && !wideLayout;
            return withWeather(
              Scaffold(
                key: _scaffoldKey,
              drawerEnableOpenDragGesture:
                  showPlaylistDrawer || showQueueDrawer,
              drawer: showPlaylistDrawer
                  ? PlaylistDrawer(
                      controller: controller,
                      onSelectPlaylist: _selectPlaylist,
                      onManagePlaylists: () =>
                          _openAdminPage(AdminSection.library),
                      onManageAiThemes: () => _openAdminPage(AdminSection.ai),
                    )
                  : (showQueueDrawer
                        ? QueueSongDrawer(controller: controller)
                        : null),
              body: Column(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      children: <Widget>[
                        _TopBar(
                          controller: controller,
                          desktop: false,
                          section: _section,
                          onOpenPlaylists:
                              (showPlaylistDrawer || showQueueDrawer)
                              ? () => _scaffoldKey.currentState?.openDrawer()
                              : null,
                          onOpenSettings: _openSettingsPage,
                          onOpenAdmin: () =>
                              _openAdminPage(AdminSection.binding),
                        ),
                        Expanded(child: body),
                      ],
                    ),
                  ),
                  if (_section == AppSection.library ||
                      _section == AppSection.queue)
                    MiniPlayer(controller: controller, onOpen: _showNowPlaying),
                  MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: NavigationBar(
                      selectedIndex: selectedTabIndex,
                      onDestinationSelected: (index) {
                        switch (index) {
                          case 0:
                            _selectSection(AppSection.library);
                            break;
                          case 1:
                            _showNowPlaying();
                            break;
                          case 2:
                            _selectSection(AppSection.search);
                            break;
                        }
                      },
                      destinations: <NavigationDestination>[
                        NavigationDestination(
                          icon: Icon(context.appIcons.library()),
                          selectedIcon: Icon(
                            context.appIcons.library(active: true),
                          ),
                          label: '音乐库',
                        ),
                        NavigationDestination(
                          icon: Icon(
                            context.appIcons.playCircle(playing: false),
                          ),
                          selectedIcon: Icon(
                            context.appIcons.playCircle(
                              playing: false,
                              active: true,
                            ),
                          ),
                          label: '正在播放',
                        ),
                        NavigationDestination(
                          icon: Icon(context.appIcons.search()),
                          selectedIcon: Icon(
                            context.appIcons.search(active: true),
                          ),
                          label: '搜歌',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              ),
            );
          },
        );
      },
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.controller,
    required this.section,
    required this.onSelectSection,
    required this.onSelectPlaylist,
    required this.onManagePlaylists,
    required this.onManageAIThemes,
  });

  final AppController controller;
  final AppSection section;
  final ValueChanged<AppSection> onSelectSection;
  final ValueChanged<String> onSelectPlaylist;
  final VoidCallback onManagePlaylists;
  final VoidCallback onManageAIThemes;

  @override
  Widget build(BuildContext context) {
    final playlists = controller.playlists;
    final themes = controller.settings.aiRecommendThemes;
    final status = controller.libraryStatus;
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
    final glass = context.appColors.isLiquidGlass;
    return HeroBackdrop(
      border: glass
          ? Border(
              right: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
            )
          : null,
      child: SafeArea(
        right: false,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 16),
              child: Row(
                children: <Widget>[
                  const BrandMark(size: 42),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'MiniHomeMusic',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          '小家音乐台',
                          style: TextStyle(
                            color: glass ? Colors.white.withValues(alpha: 0.90) : Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                children: <Widget>[
                  _SidebarNavItem(
                    icon: context.appIcons.library(
                      active: section == AppSection.library,
                    ),
                    label: '音乐库',
                    selected: section == AppSection.library,
                    onTap: () => onSelectSection(AppSection.library),
                  ),
                  _SidebarNavItem(
                    icon: context.appIcons.search(
                      active: section == AppSection.search,
                    ),
                    label: '在线搜歌',
                    selected: section == AppSection.search,
                    onTap: () => onSelectSection(AppSection.search),
                  ),
                  _SidebarNavItem(
                    icon: context.appIcons.queue(
                      active: section == AppSection.queue,
                    ),
                    label: '播放队列',
                    badge: controller.player.queue.isEmpty
                        ? null
                        : '${controller.player.queue.length}',
                    selected: section == AppSection.queue,
                    onTap: () => onSelectSection(AppSection.queue),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 6),
              child: Row(
                children: <Widget>[
                  Text(
                    '歌单',
                    style: TextStyle(
                      color: glass ? Colors.white.withValues(alpha: 0.90) : Colors.white54,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: status.scanning
                        ? null
                        : controller.refreshLibrary,
                    tooltip: status.scanning ? '正在扫描曲库' : '重新扫描曲库',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 30,
                      height: 30,
                    ),
                    padding: EdgeInsets.zero,
                    icon: status.scanning
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: glass
                                  ? Colors.white
                                  : context.appColors.amber,
                            ),
                          )
                        : Icon(
                            Icons.refresh_rounded,
                            size: 17,
                            color: glass ? Colors.white.withValues(alpha: 0.90) : Colors.white54,
                          ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                children: <Widget>[
                  for (final playlist in systemPlaylists)
                    _buildPlaylistItem(context, playlist, themes),
                  if (themes.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    _buildGroupHeader(
                      context,
                      'AI 推荐主题',
                      tooltip: '管理 AI 推荐主题',
                      onManage: onManageAIThemes,
                    ),
                    if (aiPlaylists.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
                        child: Text(
                          '暂无歌单',
                          style: TextStyle(
                            color: glass ? Colors.white.withValues(alpha: 0.82) : Colors.white38,
                            fontSize: 11.5,
                          ),
                        ),
                      )
                    else
                      for (final playlist in aiPlaylists)
                        _buildPlaylistItem(context, playlist, themes),
                  ],
                  const SizedBox(height: 6),
                  _buildGroupHeader(
                    context,
                    '本地文件夹歌单',
                    tooltip: '管理本地文件夹歌单',
                    onManage: onManagePlaylists,
                  ),
                  if (localFolderPlaylists.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
                      child: Text(
                        '暂无歌单',
                        style: TextStyle(
                          color: glass ? Colors.white.withValues(alpha: 0.82) : Colors.white38,
                          fontSize: 11.5,
                        ),
                      ),
                    )
                  else
                    for (final playlist in localFolderPlaylists)
                      _buildPlaylistItem(context, playlist, themes),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(18, 12, 10, 14),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: Colors.white.withValues(
                      alpha: glass ? 0.24 : 0.08,
                    ),
                  ),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '${status.tracks} 首歌曲',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: glass
                            ? Colors.white.withValues(alpha: 0.92)
                            : Colors.white60,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _buildFooterAction(
                    context,
                    icon: context.appIcons.settings(
                      active: section == AppSection.settings,
                    ),
                    tooltip: '本地设置',
                    selected: section == AppSection.settings,
                    onTap: () => onSelectSection(AppSection.settings),
                  ),
                  const SizedBox(width: 2),
                  _buildFooterAction(
                    context,
                    icon: context.appIcons.admin(
                      active: section == AppSection.admin,
                    ),
                    tooltip: '后台管理',
                    selected: section == AppSection.admin,
                    onTap: () => onSelectSection(AppSection.admin),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooterAction(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final glass = context.appColors.isLiquidGlass;
    final color = selected
        ? (glass ? Colors.white : context.appColors.amber)
        : (glass
              ? Colors.white.withValues(alpha: 0.84)
              : Colors.white54);
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        backgroundColor: selected
            ? Colors.white.withValues(alpha: glass ? 0.22 : 0.12)
            : Colors.transparent,
        shape: const CircleBorder(),
      ),
      icon: Icon(icon, size: 18, color: color),
    );
  }

  Widget _buildGroupHeader(
    BuildContext context,
    String title, {
    required String tooltip,
    required VoidCallback onManage,
  }) {
    final glass = context.appColors.isLiquidGlass;
    final tint = glass ? Colors.white.withValues(alpha: 0.90) : Colors.white54;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 2, 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: tint,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
          ),
          IconButton(
            onPressed: onManage,
            tooltip: tooltip,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            padding: EdgeInsets.zero,
            icon: Icon(Icons.settings_rounded, size: 15, color: tint),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaylistItem(
    BuildContext context,
    Playlist playlist,
    List<AIRecommendTheme> themes,
  ) {
    final glass = context.appColors.isLiquidGlass;
    final selected =
        section == AppSection.library &&
        playlist.id == controller.selectedPlaylistId;
    final radius = glass ? 12.0 : 10.0;
    final glassPill = glass && selected;
    final badges = playlistThemeBadges(playlist, themes);
    final icon = badges.ai
        ? Icons.auto_awesome_rounded
        : switch (playlist.kind) {
            'favorites' => Icons.favorite_rounded,
            'system' when playlist.id == 'recent' => Icons.schedule_rounded,
            'folder' => Icons.folder_rounded,
            _ => Icons.queue_music_rounded,
          };
    final content = Material(
      color: selected && !glass
          ? Colors.white.withValues(alpha: 0.10)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        onTap: () => onSelectPlaylist(playlist.id),
        borderRadius: BorderRadius.circular(radius),
        hoverColor: Colors.white.withValues(alpha: glass ? 0.10 : 0.06),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: <Widget>[
              Icon(
                icon,
                size: 16,
                color: selected
                    ? (glass ? Colors.white : context.appColors.amber)
                    : (glass ? Colors.white.withValues(alpha: 0.84) : Colors.white38),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        playlist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected
                              ? Colors.white
                              : (glass
                                    ? Colors.white.withValues(alpha: 0.90)
                                    : Colors.white70),
                        ),
                      ),
                    ),
                    if (badges.ai) ...<Widget>[
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: glass
                              ? Colors.white.withValues(alpha: 0.30)
                              : context.appColors.amber,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'AI',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: glass ? Colors.white : context.appColors.pine950,
                          ),
                        ),
                      ),
                    ],
                    if (badges.scheduled) ...<Widget>[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(
                            alpha: glass ? 0.24 : 0.14,
                          ),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '定时',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: glass
                                ? Colors.white.withValues(alpha: 0.94)
                                : Colors.white70,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${playlist.count}',
                style: TextStyle(
                  fontSize: 11,
                  color: glass ? Colors.white.withValues(alpha: 0.82) : Colors.white38,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: glassPill
          ? DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    Colors.white.withValues(alpha: 0.30),
                    Colors.white.withValues(alpha: 0.16),
                  ],
                ),
                border: Border.all(color: Colors.white.withValues(alpha: 0.55)),
                borderRadius: BorderRadius.circular(radius),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: content,
            )
          : content,
    );
  }
}

class _SidebarNavItem extends StatelessWidget {
  const _SidebarNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final glass = context.appColors.isLiquidGlass;
    final radius = glass ? 12.0 : 11.0;
    final glassPill = glass && selected;
    final content = Material(
      color: selected && !glass
          ? Colors.white.withValues(alpha: 0.10)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        hoverColor: Colors.white.withValues(alpha: glass ? 0.10 : 0.06),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          child: Row(
            children: <Widget>[
              Icon(
                icon,
                size: 19,
                color: selected
                    ? (glass ? Colors.white : context.appColors.amber)
                    : (glass ? Colors.white.withValues(alpha: 0.84) : Colors.white54),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? Colors.white
                        : (glass
                              ? Colors.white.withValues(alpha: 0.90)
                              : Colors.white70),
                  ),
                ),
              ),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? (glass
                              ? Colors.white.withValues(alpha: 0.26)
                              : context.appColors.amber)
                        : Colors.white.withValues(
                            alpha: glass ? 0.22 : 0.12,
                          ),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    badge!,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: selected
                          ? (glass ? Colors.white : context.appColors.pine950)
                          : (glass
                                ? Colors.white.withValues(alpha: 0.94)
                                : Colors.white70),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: glassPill
          ? DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    Colors.white.withValues(alpha: 0.30),
                    Colors.white.withValues(alpha: 0.16),
                  ],
                ),
                border: Border.all(color: Colors.white.withValues(alpha: 0.55)),
                borderRadius: BorderRadius.circular(radius),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: content,
            )
          : content,
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.controller,
    required this.desktop,
    required this.section,
    this.onOpenPlaylists,
    this.onOpenSettings,
    this.onOpenAdmin,
  });

  final AppController controller;
  final bool desktop;
  final AppSection section;
  final VoidCallback? onOpenPlaylists;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenAdmin;

  String get _title {
    switch (section) {
      case AppSection.library:
        return '音乐库';
      case AppSection.search:
        return '在线搜歌';
      case AppSection.queue:
        return '播放队列';
      case AppSection.settings:
        return '本地设置';
      case AppSection.admin:
        return '后台管理';
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final glass = colors.id == AppThemeId.liquidGlass;
    final showOutput =
        section == AppSection.library || section == AppSection.queue;
    final bar = Container(
      decoration: BoxDecoration(
        color: glass
            ? Colors.white.withValues(alpha: 0.20)
            : colors.fog.withValues(alpha: 0.96),
        border: Border(
          bottom: BorderSide(
            color: glass
                ? Colors.white.withValues(alpha: 0.38)
                : colors.line.withValues(alpha: 0.8),
          ),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            desktop ? 24 : 12,
            desktop ? 7 : 7,
            (desktop ? 20 : 10) + linuxWindowControlsInset,
            desktop ? 7 : 7,
          ),
          child: Row(
            children: <Widget>[
              if (onOpenPlaylists != null) ...<Widget>[
                IconButton(
                  onPressed: onOpenPlaylists,
                  tooltip: section == AppSection.queue ? '歌曲列表' : '选择歌单',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.menu_rounded,
                    size: 22,
                    color: context.appColors.inkSoft,
                  ),
                ),
                const SizedBox(width: 2),
              ],
              Expanded(
                child: Text(
                  _title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: context.appColors.ink,
                  ),
                ),
              ),
              if (showOutput) ...<Widget>[
                if (controller.activeTarget != OutputTarget.local) ...<Widget>[
                  _RealtimePill(controller: controller, compact: !desktop),
                  const SizedBox(width: 8),
                ],
                if (controller.isLan) ...<Widget>[
                  OutputTargetButton(controller: controller),
                  const SizedBox(width: 2),
                ],
              ],
              if (onOpenSettings != null || onOpenAdmin != null) ...<Widget>[
                const SizedBox(width: 2),
                PopupMenuButton<String>(
                  tooltip: '菜单',
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    size: 22,
                    color: context.appColors.inkSoft,
                  ),
                  onSelected: (value) {
                    if (value == 'settings') {
                      onOpenSettings?.call();
                    } else if (value == 'admin') {
                      onOpenAdmin?.call();
                    }
                  },
                  itemBuilder: (context) => <PopupMenuEntry<String>>[
                    if (onOpenSettings != null)
                      PopupMenuItem<String>(
                        value: 'settings',
                        child: Row(
                          children: <Widget>[
                            Icon(
                              context.appIcons.settings(),
                              size: 18,
                              color: context.appColors.muted,
                            ),
                            const SizedBox(width: 9),
                            Text(
                              '本地设置',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: context.appColors.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (onOpenAdmin != null)
                      PopupMenuItem<String>(
                        value: 'admin',
                        child: Row(
                          children: <Widget>[
                            Icon(
                              context.appIcons.admin(),
                              size: 18,
                              color: context.appColors.muted,
                            ),
                            const SizedBox(width: 9),
                            Text(
                              '后台管理',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: context.appColors.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (!glass) return bar;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: bar,
      ),
    );
  }
}

class _SettingsPageScaffold extends StatelessWidget {
  const _SettingsPageScaffold({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Scaffold(
      backgroundColor: colors.fog,
      appBar: AppBar(
        backgroundColor: colors.fog,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          tooltip: '返回',
          icon: Icon(
            Icons.arrow_back_rounded,
            color: colors.ink,
          ),
        ),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: colors.ink,
          ),
        ),
        actions: <Widget>[
          if (linuxWindowControlsInset > 0)
            const SizedBox(width: kLinuxWindowControlsReserve),
        ],
      ),
      body: SafeArea(top: false, child: child),
    );
  }
}

class _RealtimePill extends StatelessWidget {
  const _RealtimePill({required this.controller, this.compact = false});

  final AppController controller;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final connected = controller.realtimeConnected;
    final colors = context.appColors;
    final foreground = connected ? colors.jade : colors.amberDeep;
    // Plain dot + label so the status never reads as a tappable control.
    return Tooltip(
      message: connected
          ? '播放器、曲库与设备状态实时同步中'
          : '实时连接中断，正在自动重连',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: compact ? 6 : 7,
            height: compact ? 6 : 7,
            decoration: BoxDecoration(
              color: foreground,
              shape: BoxShape.circle,
            ),
          ),
          SizedBox(width: compact ? 4 : 6),
          Text(
            connected ? '实时同步' : '重连中…',
            style: TextStyle(
              color: foreground,
              fontSize: compact ? 10.5 : 11.5,
              fontWeight: FontWeight.w600,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}
