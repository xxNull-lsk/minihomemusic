import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/format.dart';
import 'common.dart';
import 'cover_art.dart';

class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.track,
    required this.index,
    required this.controller,
    required this.onTap,
    this.active = false,
    this.playing = false,
    this.preparing = false,
    this.showAlbum = false,
    this.showIndex = true,
    this.trailing,
    this.onDownload,
    this.onDetail,
    this.onMove,
    this.onCopy,
    this.onDelete,
  });

  final Track track;
  final int index;
  final AppController controller;
  final VoidCallback onTap;
  final bool active;
  final bool playing;
  final bool preparing;
  final bool showAlbum;
  final bool showIndex;
  final Widget? trailing;
  final VoidCallback? onDownload;
  final VoidCallback? onDetail;
  final VoidCallback? onMove;
  final VoidCallback? onCopy;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final favorite = controller.isFavorite(track);
    final cached = controller.isTrackCached(track);
    final activeTrack = active;
    final rowColor = activeTrack
        ? context.appColors.amber.withValues(alpha: 0.13)
        : Colors.transparent;

    return Material(
      color: rowColor,
      child: InkWell(
        onTap: onTap,
        hoverColor: context.appColors.pine700.withValues(alpha: 0.05),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Row(
            children: <Widget>[
              SizedBox(width: 34, child: showIndex ? _leading(context) : null),
              CoverArt(
                cover: track.cover,
                seed: '${track.title}${track.artist}',
                controller: controller,
                size: 44,
                radius: 10,
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 5,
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
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: activeTrack
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: activeTrack
                                  ? context.appColors.pine700
                                  : context.appColors.ink,
                            ),
                          ),
                        ),
                        if (preparing) ...<Widget>[
                          const SizedBox(width: 7),
                          const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ],
                        if (!track.isLocal) ...<Widget>[
                          const SizedBox(width: 7),
                          PillBadge(
                            label: track.providerLabel,
                            compact: true,
                            foreground: context.appColors.amberDeep,
                            background: context.appColors.amberSoft,
                          ),
                        ],
                        if (cached) ...<Widget>[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: '已缓存到本机，播放时不重复下载',
                            child: Icon(
                              Icons.offline_pin_rounded,
                              size: 15,
                              color: context.appColors.jade,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      track.artistLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.appColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (showAlbum) ...<Widget>[
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Text(
                    track.albumLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.appColors.muted,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 10),
              SizedBox(
                width: 48,
                child: Text(
                  formatDurationLabel(track.duration),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.appColors.muted,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (onDetail != null)
                IconButton(
                  onPressed: onDetail,
                  tooltip: '查看歌曲详情',
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.info_outline_rounded,
                    size: 19,
                    color: context.appColors.muted,
                  ),
                ),
              if (onDownload != null)
                IconButton(
                  onPressed: onDownload,
                  tooltip: '下载到服务端曲库',
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.download_rounded,
                    size: 19,
                    color: context.appColors.muted,
                  ),
                ),
              if (onMove != null || onCopy != null || onDelete != null)
                Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: PopupMenuButton<String>(
                      tooltip: '歌单操作',
                      padding: EdgeInsets.zero,
                      iconSize: 19,
                      style: IconButton.styleFrom(
                        fixedSize: const Size(34, 34),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: Icon(
                        Icons.more_vert,
                        size: 19,
                        color: context.appColors.muted,
                      ),
                      onSelected: (value) {
                        if (value == 'move') onMove?.call();
                        if (value == 'copy') onCopy?.call();
                        if (value == 'delete') onDelete?.call();
                      },
                      itemBuilder: (context) => <PopupMenuEntry<String>>[
                        if (onMove != null)
                          const PopupMenuItem<String>(
                            value: 'move',
                            child: _TrackMenuEntry(
                              icon: Icons.drive_file_move_rounded,
                              label: '移动到其他歌单',
                            ),
                          ),
                        if (onCopy != null)
                          const PopupMenuItem<String>(
                            value: 'copy',
                            child: _TrackMenuEntry(
                              icon: Icons.copy_rounded,
                              label: '复制到其他歌单',
                            ),
                          ),
                        if (onDelete != null)
                          PopupMenuItem<String>(
                            value: 'delete',
                            child: _TrackMenuEntry(
                              icon: Icons.delete_outline_rounded,
                              label: '删除歌曲',
                              color: context.appColors.clay,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              IconButton(
                onPressed: () => controller.toggleFavorite(track),
                tooltip: favorite ? '取消收藏' : '加入收藏',
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                constraints: const BoxConstraints.tightFor(
                  width: 34,
                  height: 34,
                ),
                padding: EdgeInsets.zero,
                icon: Icon(
                  favorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 19,
                  color: favorite ? context.appColors.clay : context.appColors.muted,
                ),
              ),
              if (trailing != null) ...<Widget>[
                const SizedBox(width: 2),
                trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _leading(BuildContext context) {
    if (preparing) {
      return const Center(
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (active && playing) {
      return Center(
        child: Icon(
          Icons.graphic_eq_rounded,
          size: 20,
          color: context.appColors.amberDeep,
        ),
      );
    }
    if (active) {
      return Center(
        child: Icon(
          Icons.pause_circle_filled_rounded,
          size: 19,
          color: context.appColors.pine700,
        ),
      );
    }
    return Center(
      child: Text(
        '${index + 1}',
        style: TextStyle(
          fontSize: 12.5,
          color: context.appColors.mutedLight,
          fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class TrackListHeader extends StatelessWidget {
  const TrackListHeader({
    super.key,
    this.showAlbum = false,
    this.hasTrailing = false,
    this.hasDetail = false,
    this.hasDownload = false,
    this.hasMenu = false,
  });

  final bool showAlbum;
  final bool hasTrailing;
  final bool hasDetail;
  final bool hasDownload;
  final bool hasMenu;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w700,
      color: context.appColors.mutedLight,
      letterSpacing: 0.2,
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.appColors.line)),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(width: 34, child: Text('#', style: style)),
          const SizedBox(width: 44 + 12),
          Expanded(flex: 5, child: Text('歌曲', style: style)),
          if (showAlbum) ...<Widget>[
            const SizedBox(width: 12),
            Expanded(flex: 3, child: Text('专辑', style: style)),
          ],
          const SizedBox(width: 10),
          SizedBox(
            width: 48,
            child: Text('时长', textAlign: TextAlign.right, style: style),
          ),
          if (hasDetail) const SizedBox(width: 34),
          if (hasDownload) const SizedBox(width: 34),
          if (hasMenu) const SizedBox(width: 36),
          const SizedBox(width: 34), // favorite
          if (hasTrailing) const SizedBox(width: 36),
        ],
      ),
    );
  }
}

class _TrackMenuEntry extends StatelessWidget {
  const _TrackMenuEntry({
    required this.icon,
    required this.label,
    this.color,
  });

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? context.appColors.inkSoft;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 17, color: fg),
        const SizedBox(width: 9),
        Text(label, style: TextStyle(fontSize: 13, color: color)),
      ],
    );
  }
}
