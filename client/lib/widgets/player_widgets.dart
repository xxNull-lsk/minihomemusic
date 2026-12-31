import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/format.dart';
import 'common.dart';
import 'cover_art.dart';

// Liquid glass accents: bright blue bars with sky-white highlights.
const Color _glassIce = Color(0xFFE8F2FF);
const Color _glassBlue = Color(0xFF2196F3);
const LinearGradient _glassDockGradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: <Color>[Color(0xB81C76C4), Color(0xA32E90DC)],
);
const LinearGradient _glassPlayGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: <Color>[Color(0xFF1565C0), Color(0xFF0D47A1)],
);

IconData playModeIcon(PlayMode mode, {AppIcons? icons}) {
  final resolved = icons ?? const AppIcons(AppIconStyle.rounded);
  switch (mode) {
    case PlayMode.sequence:
      return resolved.playlistPlay(active: true);
    case PlayMode.repeatAll:
      return resolved.repeat(active: true);
    case PlayMode.repeatOne:
      return resolved.repeat(one: true, active: true);
    case PlayMode.shuffle:
      return resolved.shuffle(active: true);
  }
}

String playbackStatusText(AppController controller) {
  if (controller.isPreparingCurrent) {
    final progress = controller.preparingProgress;
    if (progress != null) {
      return '正在下载到本机缓存 ${(progress * 100).round()}%';
    }
    if (controller.preparingReceivedBytes > 0) {
      return '正在缓存 ${formatBytes(controller.preparingReceivedBytes)}';
    }
    return '正在准备本地缓存…';
  }
  final track = controller.player.track;
  if (track == null) return '从曲库或在线搜歌里挑一首';
  if (controller.activeTarget == OutputTarget.speaker) {
    return '小爱音箱播放中 · 由服务端推送音频';
  }
  if (controller.loadedFromCache) {
    return '本地缓存播放 · 不重复下载';
  }
  if (controller.isTrackCached(track)) {
    return '已缓存到本机 · 下次直接播放';
  }
  return track.artistLabel;
}

class PlayerProgressBar extends StatefulWidget {
  const PlayerProgressBar({
    super.key,
    required this.controller,
    this.dark = false,
  });

  final AppController controller;
  final bool dark;

  @override
  State<PlayerProgressBar> createState() => _PlayerProgressBarState();
}

class _PlayerProgressBarState extends State<PlayerProgressBar> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        controller,
        controller.progressNotifier,
      ]),
      builder: (context, _) {
        final track = controller.player.track;
        final duration = controller.displayDuration;
        final livePosition = controller.progressNotifier.value;
        final effectiveDuration = duration > 0 ? duration : 1.0;
        final shown = (_dragValue ?? livePosition).clamp(
          0.0,
          effectiveDuration,
        );
        final enabled =
            track != null &&
            controller.activeTarget == OutputTarget.local &&
            !controller.isPreparingCurrent &&
            duration > 0;
        final textColor = widget.dark
            ? Colors.white.withValues(alpha: 0.90)
            : context.appColors.muted;
        final glass = context.appColors.isLiquidGlass && widget.dark;
        final activeColor = glass ? _glassIce : context.appColors.amber;
        final thumbColor = glass
            ? const Color(0xFFF2F9FF)
            : context.appColors.amber;

        return Row(
          children: <Widget>[
            SizedBox(
              width: 42,
              child: Text(
                formatTime(shown),
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 11.5,
                  color: textColor,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: activeColor,
                  inactiveTrackColor: widget.dark
                      ? Colors.white24
                      : context.appColors.line,
                  thumbColor: thumbColor,
                  disabledActiveTrackColor: activeColor.withValues(alpha: 0.35),
                  disabledInactiveTrackColor: widget.dark
                      ? Colors.white12
                      : context.appColors.line,
                  disabledThumbColor: glass
                      ? const Color(0xFFF2F9FF).withValues(alpha: 0.5)
                      : context.appColors.amber.withValues(alpha: 0.5),
                  overlayColor: activeColor.withValues(alpha: 0.18),
                ),
                child: Slider(
                  min: 0,
                  max: effectiveDuration,
                  value: shown,
                  onChanged: enabled
                      ? (value) {
                          setState(() => _dragValue = value);
                        }
                      : null,
                  onChangeEnd: enabled
                      ? (value) {
                          setState(() => _dragValue = null);
                          controller.seek(value);
                        }
                      : null,
                ),
              ),
            ),
            SizedBox(
              width: 42,
              child: Text(
                formatTime(duration),
                style: TextStyle(
                  fontSize: 11.5,
                  color: textColor,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class TransportControls extends StatelessWidget {
  const TransportControls({
    super.key,
    required this.controller,
    this.foreground = Colors.white,
    this.amber,
    this.playButtonSize = 46,
    this.showStop = true,
    this.trailing,
    this.glass = false,
  });

  final AppController controller;
  final Color foreground;
  final Color? amber;
  final double playButtonSize;
  final bool showStop;
  final Widget? trailing;

  /// Marks the controls as living on a liquid-glass surface (the dock). The
  /// glass styling still requires the active theme to be liquid glass.
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final player = controller.player;
    final preparing = controller.isPreparingCurrent;
    final useGlass =
        context.appColors.isLiquidGlass &&
        (glass || foreground == Colors.white);
    final accent = useGlass ? _glassIce : (amber ?? context.appColors.amber);
    final onAccent = useGlass ? Colors.white : context.appColors.onAmber;
    final playIcon = Icon(
      player.playing ? context.appIcons.pause() : context.appIcons.play(),
      size: playButtonSize * 0.58,
      color: onAccent,
    );
    final playProgress = SizedBox(
      width: playButtonSize - 14,
      height: playButtonSize - 14,
      child: CircularProgressIndicator(
        strokeWidth: 2.4,
        value: controller.preparingProgress,
        color: onAccent,
        backgroundColor: onAccent.withValues(alpha: useGlass ? 0.28 : 0.18),
      ),
    );
    final playButton = Material(
      color: useGlass ? Colors.transparent : accent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: controller.playPause,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[if (preparing) playProgress else playIcon],
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        IconButton(
          onPressed: controller.cycleMode,
          tooltip: '播放模式：${player.mode.label}',
          color: player.mode == PlayMode.sequence ? foreground : accent,
          icon: Icon(
            playModeIcon(player.mode, icons: context.appIcons),
            size: 21,
          ),
        ),
        IconButton(
          onPressed: controller.previous,
          tooltip: '上一首',
          color: foreground,
          icon: Icon(context.appIcons.skipPrevious(), size: 28),
        ),
        const SizedBox(width: 2),
        SizedBox(
          width: playButtonSize,
          height: playButtonSize,
          child: useGlass
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: _glassPlayGradient,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.55),
                      width: 1.2,
                    ),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: _glassBlue.withValues(alpha: 0.45),
                        blurRadius: 16,
                        spreadRadius: 1,
                        offset: const Offset(0, 3),
                      ),
                      BoxShadow(
                        color: _glassIce.withValues(alpha: 0.30),
                        blurRadius: 22,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: playButton,
                )
              : playButton,
        ),
        const SizedBox(width: 2),
        IconButton(
          onPressed: controller.next,
          tooltip: '下一首',
          color: foreground,
          icon: Icon(context.appIcons.skipNext(), size: 28),
        ),
        if (showStop)
          IconButton(
            onPressed: controller.stop,
            tooltip: '停止',
            color: foreground,
            icon: Icon(context.appIcons.stop(), size: 22),
          )
        else if (trailing == null)
          const SizedBox(width: 40),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _VolumeControl extends StatelessWidget {
  const _VolumeControl({
    required this.controller,
    this.dark = false,
    this.width = 108,
  });

  final AppController controller;
  final bool dark;
  final double width;

  @override
  Widget build(BuildContext context) {
    final volume = controller.displayVolume;
    final icon = context.appIcons.volume(level: volume);
    final glass = context.appColors.isLiquidGlass && dark;
    final activeColor = glass ? _glassIce : context.appColors.amber;
    final thumbColor = glass ? Colors.white : context.appColors.amber;
    final foreground = glass
        ? Colors.white
        : (dark
              ? Colors.white.withValues(alpha: 0.90)
              : context.appColors.inkSoft);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          onPressed: controller.toggleMute,
          tooltip: volume > 0 ? '静音' : '恢复音量',
          color: foreground,
          icon: Icon(icon, size: 21),
        ),
        SizedBox(
          width: width,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3.5,
              activeTrackColor: activeColor,
              inactiveTrackColor: dark
                  ? Colors.white24
                  : context.appColors.line,
              thumbColor: thumbColor,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
            ),
            child: Slider(
              min: 0,
              max: 100,
              value: volume.toDouble(),
              onChanged: controller.changeVolume,
            ),
          ),
        ),
        SizedBox(
          width: 30,
          child: Text(
            '$volume',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              color: glass
                  ? Colors.white
                  : (dark
                        ? Colors.white.withValues(alpha: 0.90)
                        : context.appColors.muted),
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _CacheStatusLine extends StatelessWidget {
  const _CacheStatusLine({required this.controller, this.onDark = false});

  final AppController controller;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final track = controller.player.track;
    if (track == null) return const SizedBox.shrink();
    final preparing = controller.isPreparingCurrent;
    final cached = controller.isTrackCached(track);
    final glass = context.appColors.isLiquidGlass && onDark;
    final textColor = onDark
        ? Colors.white.withValues(alpha: 0.90)
        : context.appColors.muted;
    final highlight = onDark
        ? (glass ? _glassIce : context.appColors.amber)
        : context.appColors.jade;
    IconData icon;
    String label;
    if (preparing) {
      icon = Icons.downloading_rounded;
      label = playbackStatusText(controller);
    } else if (controller.loadedFromCache || cached) {
      icon = Icons.offline_pin_rounded;
      label = playbackStatusText(controller);
    } else {
      icon = Icons.cloud_download_outlined;
      label = '播放时自动缓存到本机';
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (preparing)
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: highlight,
            ),
          )
        else
          Icon(icon, size: 14, color: highlight),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              color: textColor,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class PlayerDock extends StatelessWidget {
  const PlayerDock({
    super.key,
    required this.controller,
    required this.onOpenQueue,
    this.onOpenNowPlaying,
  });

  final AppController controller;
  final VoidCallback onOpenQueue;
  final VoidCallback? onOpenNowPlaying;

  @override
  Widget build(BuildContext context) {
    final player = controller.player;
    final colors = context.appColors;
    final glass = colors.isLiquidGlass;
    final body = SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactDock = constraints.maxWidth < 1080;
          final sideWidth = compactDock ? 250.0 : 300.0;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: sideWidth,
                  child: _DockTrackInfo(
                    controller: controller,
                    onTap: onOpenNowPlaying,
                  ),
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      TransportControls(controller: controller, glass: true),
                      PlayerProgressBar(controller: controller, dark: true),
                    ],
                  ),
                ),
                SizedBox(
                  width: sideWidth,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      Stack(
                        clipBehavior: Clip.none,
                        children: <Widget>[
                          IconButton(
                            onPressed: onOpenQueue,
                            tooltip: '播放队列',
                            color: glass ? Colors.white : Colors.white70,
                            icon: Icon(
                              context.appIcons.queue(active: true),
                              size: 22,
                            ),
                          ),
                          if (player.queue.isNotEmpty)
                            Positioned(
                              right: 2,
                              top: 2,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: glass
                                      ? const Color(0xFF1976D2)
                                      : context.appColors.amber,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  player.queue.length > 99
                                      ? '99+'
                                      : '${player.queue.length}',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: glass
                                        ? Colors.white
                                        : context.appColors.pine950,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 4),
                      _VolumeControl(
                        controller: controller,
                        dark: true,
                        width: compactDock ? 76 : 104,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (glass) {
      return Container(
        decoration: BoxDecoration(
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 24,
              offset: const Offset(0, -8),
            ),
            BoxShadow(
              color: _glassIce.withValues(alpha: 0.16),
              blurRadius: 18,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              decoration: BoxDecoration(
                gradient: _glassDockGradient,
                border: Border(
                  top: BorderSide(
                    color: Colors.white.withValues(alpha: 0.55),
                    width: 1.2,
                  ),
                ),
              ),
              child: body,
            ),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: colors.isFlat ? colors.pine900 : null,
        gradient: colors.isFlat ? null : colors.pineGradient,
        border: Border(top: BorderSide(color: colors.amber, width: 2)),
      ),
      child: body,
    );
  }
}

class _DockTrackInfo extends StatelessWidget {
  const _DockTrackInfo({required this.controller, this.onTap});

  final AppController controller;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final player = controller.player;
    final track = player.track;
    final favorite = track != null && controller.isFavorite(track);
    final glass = context.appColors.isLiquidGlass;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: <Widget>[
            CoverArt(
              cover: track?.cover ?? '',
              seed: track == null ? 'empty' : '${track.title}${track.artist}',
              controller: controller,
              size: 58,
              radius: 12,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          track?.title ?? '还没有在播放',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (controller.activeTarget ==
                          OutputTarget.speaker) ...<Widget>[
                        const SizedBox(width: 6),
                        PillBadge(
                          label: '小爱音箱',
                          compact: true,
                          foreground: glass
                              ? Colors.white
                              : context.appColors.pine950,
                          background: glass
                              ? Colors.white.withValues(alpha: 0.24)
                              : context.appColors.amber,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    track == null ? '从曲库或在线搜歌里挑一首' : track.artistLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: glass
                          ? Colors.white.withValues(alpha: 0.90)
                          : Colors.white60,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  _CacheStatusLine(controller: controller, onDark: true),
                ],
              ),
            ),
            if (track != null)
              IconButton(
                onPressed: () => controller.toggleFavorite(track),
                tooltip: favorite ? '取消收藏' : '加入收藏',
                color: favorite
                    ? (glass ? Colors.white : context.appColors.favorite)
                    : (glass
                          ? Colors.white.withValues(alpha: 0.90)
                          : Colors.white60),
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  context.appIcons.favorite(active: favorite),
                  size: 19,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.controller, required this.onOpen});

  final AppController controller;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final player = controller.player;
    final track = player.track;
    if (track == null) return const SizedBox.shrink();
    final preparing = controller.isPreparingCurrent;
    final favorite = controller.isFavorite(track);

    final colors = context.appColors;
    final glass = colors.isLiquidGlass;
    final bar = Container(
      decoration: glass
          ? BoxDecoration(
              gradient: _glassDockGradient,
              border: Border(
                top: BorderSide(
                  color: Colors.white.withValues(alpha: 0.55),
                  width: 1.2,
                ),
              ),
            )
          : BoxDecoration(
              color: colors.isFlat ? colors.pine900 : null,
              gradient: colors.isFlat ? null : colors.pineGradient,
              border: Border(top: BorderSide(color: colors.amber, width: 2)),
            ),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Row(
        children: <Widget>[
          Stack(
            alignment: Alignment.center,
            children: <Widget>[
              CoverArt(
                cover: track.cover,
                seed: '${track.title}${track.artist}',
                controller: controller,
                size: 44,
                radius: 10,
              ),
              if (preparing)
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.black45,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        value: controller.preparingProgress,
                        color: glass ? _glassIce : context.appColors.amber,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    if (favorite) ...<Widget>[
                      const SizedBox(width: 5),
                      Icon(
                        context.appIcons.favorite(active: true),
                        size: 13,
                        color: glass ? Colors.white : context.appColors.favorite,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  preparing
                      ? playbackStatusText(controller)
                      : track.artistLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: preparing
                        ? (glass ? _glassIce : context.appColors.amber)
                        : (glass
                              ? Colors.white.withValues(alpha: 0.90)
                              : Colors.white60),
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          if (preparing) ...[
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                value: controller.preparingProgress,
                color: glass ? _glassIce : null,
              ),
            ),
          ],
          IconButton(
            onPressed: controller.cycleMode,
            tooltip: '播放模式：${player.mode.label}',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            color: player.mode == PlayMode.sequence
                ? (glass ? Colors.white : Colors.white70)
                : (glass ? _glassIce : context.appColors.amber),
            icon: Icon(
              playModeIcon(player.mode, icons: context.appIcons),
              size: 21,
            ),
          ),
          IconButton(
            onPressed: controller.previous,
            tooltip: '上一首',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            color: glass ? Colors.white : Colors.white70,
            icon: Icon(context.appIcons.skipPrevious(), size: 26),
          ),
          IconButton(
            onPressed: controller.playPause,
            tooltip: player.playing ? '暂停' : '播放',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            padding: EdgeInsets.zero,
            icon: glass
                ? Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: _glassPlayGradient,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.55),
                        width: 1,
                      ),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: _glassBlue.withValues(alpha: 0.45),
                          blurRadius: 12,
                          spreadRadius: 1,
                        ),
                        BoxShadow(
                          color: _glassIce.withValues(alpha: 0.30),
                          blurRadius: 16,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Icon(
                      player.playing
                          ? context.appIcons.pause()
                          : context.appIcons.play(),
                      size: 19,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    context.appIcons.playCircle(playing: player.playing),
                    size: 36,
                    color: context.appColors.amber,
                  ),
          ),
          IconButton(
            onPressed: controller.next,
            tooltip: '下一首',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            color: glass ? Colors.white : Colors.white70,
            icon: Icon(context.appIcons.skipNext(), size: 26),
          ),
        ],
      ),
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onOpen,
        child: glass
            ? Container(
                decoration: BoxDecoration(
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.16),
                      blurRadius: 24,
                      offset: const Offset(0, -8),
                    ),
                    BoxShadow(
                      color: _glassIce.withValues(alpha: 0.16),
                      blurRadius: 18,
                      offset: const Offset(0, -2),
                    ),
                  ],
                ),
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                    child: bar,
                  ),
                ),
              )
            : bar,
      ),
    );
  }
}

class OutputTargetButton extends StatelessWidget {
  const OutputTargetButton({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    if (!controller.isLan) return const SizedBox.shrink();
    final target = controller.activeTarget;
    final isSpeaker = target == OutputTarget.speaker;
    final deviceName = () {
      if (!isSpeaker) return '本机播放';
      final did = controller.player.deviceDid ?? '';
      for (final device in controller.devices.devices) {
        if (device.did == did) return device.name;
      }
      return '小爱音箱';
    }();
    final canPickSpeaker =
        controller.canUseSpeaker && controller.devices.devices.isNotEmpty;

    return PopupMenuButton<String>(
      tooltip: controller.isLan ? '选择输出设备' : '公网访问仅支持本机播放',
      onSelected: (value) {
        if (value.isEmpty) {
          controller.setTarget(OutputTarget.local);
        } else {
          controller.setTarget(OutputTarget.speaker, deviceDid: value);
        }
      },
      itemBuilder: (context) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: '',
          child: Row(
            children: <Widget>[
              Icon(
                target == OutputTarget.local
                    ? context.appIcons.check(active: true)
                    : context.appIcons.headphones(),
                size: 18,
                color: target == OutputTarget.local
                    ? context.appColors.pine700
                    : context.appColors.muted,
              ),
              const SizedBox(width: 9),
              const Text('本机播放'),
              const SizedBox(width: 10),
              const PillBadge(label: '本地缓存', compact: true),
            ],
          ),
        ),
        if (canPickSpeaker) const PopupMenuDivider(),
        if (canPickSpeaker)
          ...controller.devices.devices.map(
            (device) => PopupMenuItem<String>(
              value: device.did,
              child: Row(
                children: <Widget>[
                  Icon(
                    isSpeaker && device.did == controller.player.deviceDid
                        ? context.appIcons.check(active: true)
                        : context.appIcons.speaker(),
                    size: 18,
                    color:
                        isSpeaker && device.did == controller.player.deviceDid
                        ? context.appColors.pine700
                        : context.appColors.muted,
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(device.name, overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: device.online
                          ? context.appColors.jade
                          : context.appColors.lineStrong,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (!canPickSpeaker)
          PopupMenuItem<String>(
            enabled: false,
            child: Text(
              controller.canUseSpeaker ? '暂未发现小爱音箱' : '公网访问仅支持本机播放',
              style: TextStyle(
                fontSize: 12,
                color: context.appColors.mutedLight,
              ),
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: context.appColors.paperStrong,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: context.appColors.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              isSpeaker
                  ? context.appIcons.speaker(active: true)
                  : context.appIcons.headphones(),
              size: 16,
              color: isSpeaker
                  ? context.appColors.amberDeep
                  : context.appColors.pine700,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(
                deviceName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: context.appColors.inkSoft,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 3),
            Icon(
              context.appIcons.expandMore(),
              size: 16,
              color: context.appColors.muted,
            ),
          ],
        ),
      ),
    );
  }
}
