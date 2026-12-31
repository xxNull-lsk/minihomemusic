import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/weather_background.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../widgets/cover_art.dart';
import '../widgets/linux_window_frame.dart';
import '../widgets/player_widgets.dart';
import '../widgets/weather_background.dart';
import 'queue_view.dart';

enum _NowPlayingVisual { cover, lyrics, effects }

/// 移动端竖屏使用的完整“正在播放”页面。
class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final controller = widget.controller;
        final colors = context.appColors;
        final weatherOn = controller.weatherBackgroundEnabled;
        final weather = controller.weather ?? WeatherState.fallback();
        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: colors.pine950,
          drawer: QueueSongDrawer(controller: controller),
          body: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Container(
                decoration: BoxDecoration(
                  color: colors.isFlat ? colors.pine900 : null,
                  gradient: colors.isFlat
                      ? null
                      : LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[colors.pine800, colors.pine950],
                        ),
                ),
              ),
              if (weatherOn)
                WeatherScene(
                  weather: weather,
                  palette: colors,
                  dark: true,
                  heightFraction: 0.36,
                ),
              SafeArea(
                child: Column(
                  children: <Widget>[
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        8,
                        4,
                        8 + linuxWindowControlsInset,
                        0,
                      ),
                      child: Row(
                        children: <Widget>[
                          _NowPlayingQueueButton(
                            controller: controller,
                            onTap: () =>
                                _scaffoldKey.currentState?.openDrawer(),
                          ),
                          const Expanded(
                            child: Center(
                              child: Text(
                                '正在播放',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(context).maybePop(),
                            tooltip: '收起',
                            color: Colors.white70,
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 30,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _NowPlayingContent(controller: controller),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _NowPlayingContent extends StatefulWidget {
  const _NowPlayingContent({required this.controller});

  final AppController controller;

  @override
  State<_NowPlayingContent> createState() => _NowPlayingContentState();
}

class _NowPlayingContentState extends State<_NowPlayingContent>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: _NowPlayingVisual.values.length,
      vsync: this,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _stepVisual(int delta) {
    final values = _NowPlayingVisual.values;
    var next = (_tabController.index + delta) % values.length;
    if (next < 0) next += values.length;
    if (next == _tabController.index) return;
    _tabController.animateTo(
      next,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    _stepVisual(delta > 0 ? 1 : -1);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final track = controller.player.track;
        if (track == null) {
          return _buildEmpty(context);
        }
        final favorite = controller.isFavorite(track);
        return Listener(
          onPointerSignal: _handlePointerSignal,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(child: _VisualSwitcher(controller: _tabController)),
                const SizedBox(height: 10),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: <Widget>[
                      for (final visual in _NowPlayingVisual.values)
                        KeyedSubtree(
                          key: ValueKey<_NowPlayingVisual>(visual),
                          child: _buildVisual(context, track, visual),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            track.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: pinDisplayStyle(
                              context,
                              size: 22,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            track.artistLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 14,
                            ),
                          ),
                          if (track.album.trim().isNotEmpty) ...<Widget>[
                            const SizedBox(height: 3),
                            Text(
                              track.album,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => controller.toggleFavorite(track),
                      tooltip: favorite ? '取消收藏' : '加入收藏',
                      icon: Icon(
                        context.appIcons.favorite(active: favorite),
                        color: favorite
                            ? context.appColors.favorite
                            : Colors.white70,
                      ),
                    ),
                    IconButton(
                      onPressed: () =>
                          showTrackInfoDialog(context, controller, track),
                      tooltip: '查看歌曲详情',
                      icon: const Icon(
                        Icons.info_outline_rounded,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                PlayerProgressBar(controller: controller, dark: true),
                const SizedBox(height: 2),
                Center(
                  child: TransportControls(
                    controller: controller,
                    playButtonSize: 56,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(height: 48),
          Icon(
            Icons.music_note_rounded,
            size: 52,
            color: Colors.white.withValues(alpha: 0.28),
          ),
          const SizedBox(height: 14),
          const Text(
            '还没有在播放',
            style: TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '从音乐库或在线搜歌里选一首歌开始播放。',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54, fontSize: 13, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _buildVisual(
    BuildContext context,
    Track track,
    _NowPlayingVisual visual,
  ) {
    switch (visual) {
      case _NowPlayingVisual.cover:
        return LayoutBuilder(
          builder: (context, constraints) {
            final size = math.min(constraints.maxWidth, constraints.maxHeight);
            return Center(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: CoverArt(
                  cover: track.cover,
                  seed: '${track.title}${track.artist}',
                  controller: widget.controller,
                  size: size,
                  radius: 22,
                  fit: BoxFit.cover,
                ),
              ),
            );
          },
        );
      case _NowPlayingVisual.lyrics:
        return ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Container(
            color: Colors.white.withValues(alpha: 0.05),
            child: QueueLyricsView(
              controller: widget.controller,
              horizontalPadding: 8,
              onDark: true,
            ),
          ),
        );
      case _NowPlayingVisual.effects:
        return QueueEffectsView(
          controller: widget.controller,
          horizontalPadding: 0,
          padding: EdgeInsets.zero,
        );
    }
  }
}

class _VisualSwitcher extends StatelessWidget {
  const _VisualSwitcher({required this.controller});

  final TabController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final available = MediaQuery.sizeOf(context).width - 72;
    final width = math.min(264.0, math.max(180.0, available));
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: SizedBox(
        width: width,
        child: TabBar(
          controller: controller,
          labelColor: colors.onAmber,
          unselectedLabelColor: Colors.white70,
          labelPadding: EdgeInsets.zero,
          labelStyle: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
          unselectedLabelStyle: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
          indicator: BoxDecoration(
            color: colors.amber,
            borderRadius: BorderRadius.circular(999),
          ),
          indicatorSize: TabBarIndicatorSize.tab,
          dividerHeight: 0,
          tabs: const <Widget>[
            Tab(
              height: 34,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.album_rounded, size: 15),
                  SizedBox(width: 5),
                  Text('封面'),
                ],
              ),
            ),
            Tab(
              height: 34,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.lyrics_rounded, size: 15),
                  SizedBox(width: 5),
                  Text('歌词'),
                ],
              ),
            ),
            Tab(
              height: 34,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.equalizer_rounded, size: 15),
                  SizedBox(width: 5),
                  Text('特效'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NowPlayingQueueButton extends StatelessWidget {
  const _NowPlayingQueueButton({required this.controller, required this.onTap});

  final AppController controller;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final count = controller.player.queue.length;
    return IconButton(
      onPressed: onTap,
      tooltip: '播放列表',
      color: Colors.white,
      icon: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Icon(context.appIcons.queue(active: true), size: 24),
          if (count > 0)
            Positioned(
              right: -9,
              top: -6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: context.appColors.amber,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: context.appColors.onAmber,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
