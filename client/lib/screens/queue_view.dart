import 'package:flutter/material.dart';

import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import '../widgets/track_row.dart';

class QueueView extends StatelessWidget {
  const QueueView({super.key, required this.controller});

  final AppController controller;

  Future<void> _confirmClear(BuildContext context) async {
    final count = controller.player.queue.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空播放队列？'),
        content: Text('将停止当前播放并清空队列中的 $count 首歌曲。收藏的歌曲不会受到影响。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.clay,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空队列'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.clearQueue();
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = controller.player;
    final queue = player.queue;
    final totalDuration = queue.fold<double>(
      0,
      (sum, track) => sum + track.duration,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 780;
        final horizontalPadding = wide ? 24.0 : 14.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                18,
                horizontalPadding,
                12,
              ),
              child: Container(
                padding: EdgeInsets.all(wide ? 22 : 16),
                decoration: BoxDecoration(
                  color: AppColors.paper,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const PillBadge(
                      label: '播放队列',
                      icon: Icons.queue_music_rounded,
                      compact: true,
                    ),
                    const SizedBox(height: 9),
                    Text('接下来播放', style: pinDisplayStyle(size: wide ? 26 : 21)),
                    const SizedBox(height: 5),
                    Text(
                      queue.isEmpty
                          ? '队列中还没有歌曲'
                          : '${queue.length} 首歌曲${totalDuration > 0 ? ' · 总时长 ${formatTotalDuration(totalDuration)}' : ''}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.muted,
                      ),
                    ),
                    if (queue.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          OutlinedButton.icon(
                            onPressed: () => _confirmClear(context),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.clay,
                              side: BorderSide(
                                color: AppColors.clay.withValues(alpha: 0.35),
                              ),
                            ),
                            icon: const Icon(
                              Icons.delete_sweep_outlined,
                              size: 18,
                            ),
                            label: const Text('清空队列'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Expanded(
              child: queue.isEmpty
                  ? const EmptyState(
                      icon: Icons.queue_music_rounded,
                      title: '队列是空的',
                      message: '从音乐库或在线搜歌里点一首歌，就会开始播放并加入这里。',
                    )
                  : Container(
                      margin: EdgeInsets.fromLTRB(
                        horizontalPadding,
                        0,
                        horizontalPadding,
                        20,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.paper,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.line),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: <Widget>[
                          TrackListHeader(showAlbum: wide, hasTrailing: true),
                          Expanded(
                            child: ListView.builder(
                              itemCount: queue.length,
                              itemBuilder: (context, index) {
                                final track = queue[index];
                                final active =
                                    player.index == index &&
                                    player.track?.id == track.id;
                                final preparing =
                                    controller.isPreparingCurrent && active;
                                return Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    TrackRow(
                                      track: track,
                                      index: index,
                                      controller: controller,
                                      showAlbum: wide,
                                      active: active,
                                      playing: active && player.playing,
                                      preparing: preparing,
                                      onTap: () =>
                                          controller.playTrack(queue, index),
                                      trailing: IconButton(
                                        onPressed: () =>
                                            controller.removeFromQueue(index),
                                        tooltip: '从队列移除',
                                        visualDensity: VisualDensity.compact,
                                        constraints:
                                            const BoxConstraints.tightFor(
                                              width: 34,
                                              height: 34,
                                            ),
                                        padding: EdgeInsets.zero,
                                        icon: const Icon(
                                          Icons.remove_circle_outline_rounded,
                                          size: 19,
                                          color: AppColors.muted,
                                        ),
                                      ),
                                    ),
                                    if (index != queue.length - 1)
                                      const Divider(
                                        height: 1,
                                        indent: 14,
                                        endIndent: 14,
                                      ),
                                  ],
                                );
                              },
                            ),
                          ),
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
