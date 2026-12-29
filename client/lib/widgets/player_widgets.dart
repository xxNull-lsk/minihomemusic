import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/format.dart';
import 'common.dart';
import 'cover_art.dart';

IconData playModeIcon(PlayMode mode) {
  switch (mode) {
    case PlayMode.sequence:
      return Icons.playlist_play_rounded;
    case PlayMode.repeatAll:
      return Icons.repeat_rounded;
    case PlayMode.repeatOne:
      return Icons.repeat_one_rounded;
    case PlayMode.shuffle:
      return Icons.shuffle_rounded;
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
        final textColor = widget.dark ? Colors.white70 : AppColors.muted;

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
                  activeTrackColor: AppColors.amber,
                  inactiveTrackColor: widget.dark
                      ? Colors.white24
                      : AppColors.line,
                  thumbColor: AppColors.amber,
                  disabledActiveTrackColor: AppColors.amber.withValues(
                    alpha: 0.35,
                  ),
                  disabledInactiveTrackColor: widget.dark
                      ? Colors.white12
                      : AppColors.line,
                  disabledThumbColor: AppColors.amber.withValues(alpha: 0.5),
                  overlayColor: AppColors.amber.withValues(alpha: 0.18),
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
    this.amber = AppColors.amber,
    this.playButtonSize = 46,
    this.showStop = true,
  });

  final AppController controller;
  final Color foreground;
  final Color amber;
  final double playButtonSize;
  final bool showStop;

  @override
  Widget build(BuildContext context) {
    final player = controller.player;
    final preparing = controller.isPreparingCurrent;
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        IconButton(
          onPressed: controller.cycleMode,
          tooltip: '播放模式：${player.mode.label}',
          color: player.mode == PlayMode.sequence ? foreground : amber,
          icon: Icon(playModeIcon(player.mode), size: 21),
        ),
        IconButton(
          onPressed: controller.previous,
          tooltip: '上一首',
          color: foreground,
          icon: const Icon(Icons.skip_previous_rounded, size: 28),
        ),
        const SizedBox(width: 2),
        SizedBox(
          width: playButtonSize,
          height: playButtonSize,
          child: Material(
            color: amber,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: controller.playPause,
              child: Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  if (preparing)
                    SizedBox(
                      width: playButtonSize - 14,
                      height: playButtonSize - 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        value: controller.preparingProgress,
                        color: AppColors.pine900,
                        backgroundColor: AppColors.pine900.withValues(
                          alpha: 0.18,
                        ),
                      ),
                    )
                  else
                    Icon(
                      player.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: playButtonSize * 0.58,
                      color: AppColors.pine950,
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 2),
        IconButton(
          onPressed: controller.next,
          tooltip: '下一首',
          color: foreground,
          icon: const Icon(Icons.skip_next_rounded, size: 28),
        ),
        if (showStop)
          IconButton(
            onPressed: controller.stop,
            tooltip: '停止',
            color: foreground,
            icon: const Icon(Icons.stop_rounded, size: 22),
          )
        else
          const SizedBox(width: 40),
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
    final icon = volume <= 0
        ? Icons.volume_off_rounded
        : (volume < 45 ? Icons.volume_down_rounded : Icons.volume_up_rounded);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          onPressed: controller.toggleMute,
          tooltip: volume > 0 ? '静音' : '恢复音量',
          color: dark ? Colors.white70 : AppColors.inkSoft,
          icon: Icon(icon, size: 21),
        ),
        SizedBox(
          width: width,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3.5,
              activeTrackColor: AppColors.amber,
              inactiveTrackColor: dark ? Colors.white24 : AppColors.line,
              thumbColor: AppColors.amber,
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
              color: dark ? Colors.white70 : AppColors.muted,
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
    final textColor = onDark ? Colors.white70 : AppColors.muted;
    final highlight = onDark ? AppColors.amber : AppColors.jade;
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
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: AppColors.amber,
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
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[AppColors.pine900, AppColors.pine950],
        ),
        border: Border(top: BorderSide(color: AppColors.amber, width: 2)),
      ),
      child: SafeArea(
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
                        TransportControls(controller: controller),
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
                              color: Colors.white70,
                              icon: const Icon(
                                Icons.queue_music_rounded,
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
                                    color: AppColors.amber,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    player.queue.length > 99
                                        ? '99+'
                                        : '${player.queue.length}',
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.pine950,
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
      ),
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
                        const PillBadge(
                          label: '小爱音箱',
                          compact: true,
                          foreground: AppColors.pine950,
                          background: AppColors.amber,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    track == null ? '从曲库或在线搜歌里挑一首' : track.artistLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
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
                color: favorite ? const Color(0xFFF08B70) : Colors.white60,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  favorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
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

    return Material(
      color: AppColors.pine900,
      child: InkWell(
        onTap: onOpen,
        child: Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.amber, width: 2)),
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
                            color: AppColors.amber,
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
                          const Icon(
                            Icons.favorite_rounded,
                            size: 13,
                            color: Color(0xFFF08B70),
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
                        color: preparing ? AppColors.amber : Colors.white60,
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
                  ),
                ),
              ],
              IconButton(
                onPressed: controller.cycleMode,
                tooltip: '播放模式：${player.mode.label}',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                padding: EdgeInsets.zero,
                color: player.mode == PlayMode.sequence
                    ? Colors.white70
                    : AppColors.amber,
                icon: Icon(playModeIcon(player.mode), size: 21),
              ),
              IconButton(
                onPressed: controller.previous,
                tooltip: '上一首',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                padding: EdgeInsets.zero,
                color: Colors.white70,
                icon: const Icon(Icons.skip_previous_rounded, size: 26),
              ),
              IconButton(
                onPressed: controller.playPause,
                tooltip: player.playing ? '暂停' : '播放',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 40,
                  height: 40,
                ),
                padding: EdgeInsets.zero,
                icon: Icon(
                  player.playing
                      ? Icons.pause_circle_filled_rounded
                      : Icons.play_circle_filled_rounded,
                  size: 36,
                  color: AppColors.amber,
                ),
              ),
              IconButton(
                onPressed: controller.next,
                tooltip: '下一首',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                padding: EdgeInsets.zero,
                color: Colors.white70,
                icon: const Icon(Icons.skip_next_rounded, size: 26),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class OutputTargetButton extends StatelessWidget {
  const OutputTargetButton({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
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
                    ? Icons.check_rounded
                    : Icons.headphones_rounded,
                size: 18,
                color: target == OutputTarget.local
                    ? AppColors.pine700
                    : AppColors.muted,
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
                        ? Icons.check_rounded
                        : Icons.speaker_rounded,
                    size: 18,
                    color:
                        isSpeaker && device.did == controller.player.deviceDid
                        ? AppColors.pine700
                        : AppColors.muted,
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
                          ? AppColors.jade
                          : AppColors.lineStrong,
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
              style: const TextStyle(fontSize: 12, color: AppColors.mutedLight),
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.paperStrong,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              isSpeaker ? Icons.speaker_rounded : Icons.headphones_rounded,
              size: 16,
              color: isSpeaker ? AppColors.amberDeep : AppColors.pine700,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(
                deviceName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.inkSoft,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 3),
            const Icon(
              Icons.expand_more_rounded,
              size: 16,
              color: AppColors.muted,
            ),
          ],
        ),
      ),
    );
  }
}

class NowPlayingSheet extends StatelessWidget {
  const NowPlayingSheet({
    super.key,
    required this.controller,
    required this.onOpenQueue,
  });

  final AppController controller;
  final VoidCallback onOpenQueue;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final player = controller.player;
        final track = player.track;
        final favorite = track != null && controller.isFavorite(track);
        final screenHeight = MediaQuery.sizeOf(context).height;
        return SafeArea(
          top: false,
          child: Container(
            constraints: BoxConstraints(maxHeight: screenHeight * 0.92),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[AppColors.pine800, AppColors.pine950],
              ),
              borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 12, 0),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Text(
                        '正在播放',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        tooltip: '收起',
                        color: Colors.white70,
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 28,
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
                    child: track == null
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 48),
                            child: EmptyState(
                              icon: Icons.music_note_rounded,
                              title: '还没有在播放',
                              message: '从音乐库或在线搜歌里选一首歌开始播放。',
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 320,
                                  ),
                                  child: AspectRatio(
                                    aspectRatio: 1,
                                    child: LayoutBuilder(
                                      builder: (context, constraints) =>
                                          CoverArt(
                                            cover: track.cover,
                                            seed:
                                                '${track.title}${track.artist}',
                                            controller: controller,
                                            size: constraints.maxWidth,
                                            radius: 22,
                                            fit: BoxFit.cover,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 22),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          track.title,
                                          style: pinDisplayStyle(
                                            size: 22,
                                            color: Colors.white,
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          track.artistLabel,
                                          style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 14,
                                          ),
                                        ),
                                        if (track.album
                                            .trim()
                                            .isNotEmpty) ...<Widget>[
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
                                    onPressed: () =>
                                        controller.toggleFavorite(track),
                                    tooltip: favorite ? '取消收藏' : '加入收藏',
                                    icon: Icon(
                                      favorite
                                          ? Icons.favorite_rounded
                                          : Icons.favorite_border_rounded,
                                      color: favorite
                                          ? const Color(0xFFF08B70)
                                          : Colors.white70,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: <Widget>[
                                  if (controller.activeTarget ==
                                      OutputTarget.speaker)
                                    const PillBadge(
                                      label: '小爱音箱',
                                      icon: Icons.speaker_rounded,
                                      foreground: AppColors.pine950,
                                      background: AppColors.amber,
                                    ),
                                  if (controller.activeTarget ==
                                      OutputTarget.speaker)
                                    const SizedBox(width: 8),
                                  Expanded(
                                    child: _CacheStatusLine(
                                      controller: controller,
                                      onDark: true,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              PlayerProgressBar(
                                controller: controller,
                                dark: true,
                              ),
                              const SizedBox(height: 4),
                              Center(
                                child: TransportControls(
                                  controller: controller,
                                  playButtonSize: 58,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: <Widget>[
                                  const Icon(
                                    Icons.volume_up_rounded,
                                    color: Colors.white60,
                                    size: 19,
                                  ),
                                  Expanded(
                                    child: Slider(
                                      min: 0,
                                      max: 100,
                                      value: controller.displayVolume
                                          .toDouble(),
                                      onChanged: controller.changeVolume,
                                    ),
                                  ),
                                  SizedBox(
                                    width: 30,
                                    child: Text(
                                      '${controller.displayVolume}',
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                '输出设备',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <Widget>[
                                  _TargetChip(
                                    label: '本机播放',
                                    icon: Icons.headphones_rounded,
                                    selected:
                                        controller.activeTarget ==
                                        OutputTarget.local,
                                    onTap: () => controller.setTarget(
                                      OutputTarget.local,
                                    ),
                                  ),
                                  if (controller.canUseSpeaker)
                                    ...controller.devices.devices.map(
                                      (device) => _TargetChip(
                                        label: device.name,
                                        icon: Icons.speaker_rounded,
                                        selected:
                                            controller.activeTarget ==
                                                OutputTarget.speaker &&
                                            controller.player.deviceDid ==
                                                device.did,
                                        onTap: () => controller.setTarget(
                                          OutputTarget.speaker,
                                          deviceDid: device.did,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              if (!controller.canUseSpeaker) ...<Widget>[
                                const SizedBox(height: 8),
                                Text(
                                  controller.isLan
                                      ? '绑定小米账号并发现音箱后，可在这里切换到小爱音箱。'
                                      : '公网访问仅支持本机播放与本地缓存。',
                                  style: const TextStyle(
                                    color: Colors.white38,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 18),
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () {
                                        Navigator.of(context).maybePop();
                                        onOpenQueue();
                                      },
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.white,
                                        side: const BorderSide(
                                          color: Colors.white24,
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.queue_music_rounded,
                                        size: 19,
                                      ),
                                      label: Text(
                                        '播放队列 (${player.queue.length})',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  IconButton.outlined(
                                    onPressed: controller.stop,
                                    tooltip: '停止播放',
                                    style: IconButton.styleFrom(
                                      foregroundColor: Colors.white70,
                                      side: const BorderSide(
                                        color: Colors.white24,
                                      ),
                                    ),
                                    icon: const Icon(Icons.stop_rounded),
                                  ),
                                ],
                              ),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TargetChip extends StatelessWidget {
  const _TargetChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.amber : Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 15,
                color: selected ? AppColors.pine950 : Colors.white70,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? AppColors.pine950 : Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
