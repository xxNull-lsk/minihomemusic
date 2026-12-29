import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../widgets/cover_art.dart';
import '../widgets/player_widgets.dart';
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
        final colors = context.appColors;
        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: colors.pine950,
          drawer: QueueSongDrawer(controller: controller),
          body: Container(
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
            child: SafeArea(
              child: Column(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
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

class _NowPlayingContentState extends State<_NowPlayingContent> {
  _NowPlayingVisual _visual = _NowPlayingVisual.cover;
  double _horizontalDragDx = 0;

  void _stepVisual(int delta) {
    final values = _NowPlayingVisual.values;
    final current = values.indexOf(_visual);
    final next = ((current + delta) % values.length + values.length) %
        values.length;
    setState(() => _visual = values[next]);
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    _stepVisual(delta > 0 ? 1 : -1);
  }

  void _handleHorizontalDragStart(DragStartDetails details) {
    _horizontalDragDx = 0;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    _horizontalDragDx += details.delta.dx;
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final byVelocity = velocity.abs() >= 120;
    final byDistance = _horizontalDragDx.abs() >= 40;
    if (byVelocity) {
      _stepVisual(velocity < 0 ? 1 : -1);
    } else if (byDistance) {
      _stepVisual(_horizontalDragDx < 0 ? 1 : -1);
    }
    _horizontalDragDx = 0;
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
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: _handleHorizontalDragStart,
            onHorizontalDragUpdate: _handleHorizontalDragUpdate,
            onHorizontalDragEnd: _handleHorizontalDragEnd,
            onHorizontalDragCancel: () => _horizontalDragDx = 0,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Center(
                    child: _VisualSwitcher(
                      visual: _visual,
                      onChanged: (value) => setState(() => _visual = value),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(child: _buildVisual(context, track)),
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
                          favorite
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: favorite
                              ? context.appColors.favorite
                              : Colors.white70,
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

  Widget _buildVisual(BuildContext context, Track track) {
    switch (_visual) {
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
  const _VisualSwitcher({required this.visual, required this.onChanged});

  final _NowPlayingVisual visual;
  final ValueChanged<_NowPlayingVisual> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _VisualOption(
            icon: Icons.album_rounded,
            label: '封面',
            selected: visual == _NowPlayingVisual.cover,
            onTap: () => onChanged(_NowPlayingVisual.cover),
          ),
          _VisualOption(
            icon: Icons.lyrics_rounded,
            label: '歌词',
            selected: visual == _NowPlayingVisual.lyrics,
            onTap: () => onChanged(_NowPlayingVisual.lyrics),
          ),
          _VisualOption(
            icon: Icons.equalizer_rounded,
            label: '特效',
            selected: visual == _NowPlayingVisual.effects,
            onTap: () => onChanged(_NowPlayingVisual.effects),
          ),
        ],
      ),
    );
  }
}

class _VisualOption extends StatelessWidget {
  const _VisualOption({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = context.appColors.amber;
    final onAccent = context.appColors.onAmber;
    return Material(
      color: selected ? accent : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 15,
                color: selected ? onAccent : Colors.white70,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? onAccent : Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NowPlayingQueueButton extends StatelessWidget {
  const _NowPlayingQueueButton({
    required this.controller,
    required this.onTap,
  });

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
          const Icon(Icons.queue_music_rounded, size: 24),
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
                    color: context.appColors.pine950,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
