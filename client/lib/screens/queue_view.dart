import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../models/models.dart';
import '../services/audio_engine.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/track_row.dart';

class QueueView extends StatelessWidget {
  const QueueView({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            MediaQuery.orientationOf(context) == Orientation.landscape ||
            constraints.maxWidth >= 780;
        final horizontalPadding = wide ? 24.0 : 14.0;
        final queue = controller.player.queue;
        final totalDuration = queue.fold<double>(
          0,
          (sum, track) => sum + track.duration,
        );
        final tabs = <Widget>[
          if (wide) const Tab(text: '歌曲列表'),
          const Tab(text: '封面'),
          const Tab(text: '歌词'),
          const Tab(text: '特效'),
        ];
        final tabViews = <Widget>[
          if (wide) _buildSongList(context, horizontalPadding),
          _QueueCoverView(controller: controller),
          QueueLyricsView(
            controller: controller,
            horizontalPadding: horizontalPadding,
          ),
          QueueEffectsView(
            controller: controller,
            horizontalPadding: horizontalPadding,
          ),
        ];
        return DefaultTabController(
          key: ValueKey<bool>(wide),
          length: tabs.length,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (wide)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    8,
                    horizontalPadding,
                    2,
                  ),
                  child: Row(
                    children: <Widget>[
                      Text(
                        '接下来播放',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: context.appColors.inkSoft,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          queue.isEmpty
                              ? '队列中还没有歌曲'
                              : '${queue.length} 首${totalDuration > 0 ? ' · 总时长 ${formatTotalDuration(totalDuration)}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.appColors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Container(
                margin: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  wide ? 0 : 8,
                  horizontalPadding,
                  6,
                ),
                decoration: BoxDecoration(
                  color: context.appColors.paper,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: context.appColors.line),
                ),
                clipBehavior: Clip.antiAlias,
                child: TabBar(
                  labelColor: context.appColors.pine700,
                  unselectedLabelColor: context.appColors.muted,
                  labelStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                  unselectedLabelStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                  indicatorColor: context.appColors.amber,
                  indicatorWeight: 2.5,
                  indicatorSize: TabBarIndicatorSize.tab,
                  dividerHeight: 0,
                  labelPadding: EdgeInsets.zero,
                  tabs: tabs,
                ),
              ),
              Expanded(
                child: TabBarView(children: tabViews),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSongList(BuildContext context, double horizontalPadding) {
    final player = controller.player;
    final queue = player.queue;
    if (queue.isEmpty) {
      return const EmptyState(
        icon: Icons.queue_music_rounded,
        title: '队列是空的',
        message: '从音乐库或在线搜歌里点一首歌，就会开始播放并加入这里。',
      );
    }
    return Container(
      margin: EdgeInsets.fromLTRB(horizontalPadding, 0, horizontalPadding, 16),
      decoration: BoxDecoration(
        color: context.appColors.paper,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.appColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          const TrackListHeader(showAlbum: true, hasTrailing: true),
          Expanded(
            child: ListView.builder(
              itemCount: queue.length,
              itemBuilder: (context, index) {
                final track = queue[index];
                final active =
                    player.index == index && player.track?.id == track.id;
                final preparing = controller.isPreparingCurrent && active;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    TrackRow(
                      track: track,
                      index: index,
                      controller: controller,
                      showAlbum: true,
                      active: active,
                      playing: active && player.playing,
                      preparing: preparing,
                      onTap: () => controller.playTrack(queue, index),
                      trailing: IconButton(
                        onPressed: () => controller.removeFromQueue(index),
                        tooltip: '从队列移除',
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        constraints: const BoxConstraints.tightFor(
                          width: 34,
                          height: 34,
                        ),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.remove_circle_outline_rounded,
                          size: 19,
                          color: context.appColors.muted,
                        ),
                      ),
                    ),
                    if (index != queue.length - 1)
                      const Divider(height: 1, indent: 14, endIndent: 14),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class QueueSongDrawer extends StatelessWidget {
  const QueueSongDrawer({super.key, required this.controller});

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
            style: solidFilledButtonStyle(
              background: context.appColors.clay,
              foreground: readableOnColor(context.appColors.clay),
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
    final screenWidth = MediaQuery.sizeOf(context).width;
    return Drawer(
      width: screenWidth < 344 ? screenWidth : 344,
      backgroundColor: context.appColors.paper,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(20)),
      ),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final player = controller.player;
            final queue = player.queue;
            final totalDuration = queue.fold<double>(
              0,
              (sum, track) => sum + track.duration,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 8, 10),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.queue_music_rounded,
                        size: 20,
                        color: context.appColors.pine700,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              '播放列表',
                              style: pinDisplayStyle(context, size: 19),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              queue.isEmpty
                                  ? '队列中还没有歌曲'
                                  : '${queue.length} 首${totalDuration > 0 ? ' · 总时长 ${formatTotalDuration(totalDuration)}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.appColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (queue.isNotEmpty)
                        IconButton(
                          onPressed: () => _confirmClear(context),
                          tooltip: '清空队列',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.delete_sweep_outlined,
                            size: 19,
                            color: context.appColors.clay,
                          ),
                        ),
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
                  child: queue.isEmpty
                      ? const EmptyState(
                          icon: Icons.queue_music_rounded,
                          title: '队列是空的',
                          message: '从音乐库或在线搜歌里点一首歌，就会开始播放并加入这里。',
                          compact: true,
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(6, 8, 6, 14),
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
                                  active: active,
                                  playing: active && player.playing,
                                  preparing: preparing,
                                  onTap: () {
                                    Navigator.of(context).pop();
                                    controller.playTrack(queue, index);
                                  },
                                  trailing: IconButton(
                                    onPressed: () =>
                                        controller.removeFromQueue(index),
                                    tooltip: '从队列移除',
                                    visualDensity: VisualDensity.compact,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 30,
                                      height: 30,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: Icon(
                                      Icons.remove_circle_outline_rounded,
                                      size: 18,
                                      color: context.appColors.muted,
                                    ),
                                  ),
                                ),
                                if (index != queue.length - 1)
                                  const Divider(
                                    height: 1,
                                    indent: 12,
                                    endIndent: 12,
                                  ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<void> showCoverSearchDialog(
  BuildContext context,
  AppController controller,
  Track track,
) async {
  if (!track.isLocal) {
    controller.showMessage('仅支持本地歌曲更换封面', error: true);
    return;
  }
  if (MediaQuery.sizeOf(context).width < 900) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => CoverSearchPage(controller: controller, track: track),
      ),
    );
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (_) => _CoverSearchDialog(controller: controller, track: track),
  );
}

Future<void> showTrackInfoDialog(
  BuildContext context,
  AppController controller,
  Track track,
) {
  int? cachedSize;
  for (final entry in controller.cacheEntries) {
    if (entry.trackId == track.id) {
      cachedSize = entry.size;
      break;
    }
  }
  final sizeText = cachedSize != null && cachedSize > 0
      ? formatBytes(cachedSize)
      : '未知';
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('歌曲信息'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _QueueInfoRow(label: '歌名', value: track.title),
              _QueueInfoRow(label: '歌手', value: track.artistLabel),
              _QueueInfoRow(label: '专辑', value: track.albumLabel),
              _QueueInfoRow(
                label: '时长',
                value: formatDurationLabel(track.duration),
              ),
              _QueueInfoRow(label: '大小', value: sizeText),
              _QueueInfoRow(label: '来源', value: track.providerLabel),
              _QueueInfoRow(
                label: '类型',
                value: track.isLocal ? '本地歌曲' : '在线歌曲',
              ),
              if (track.filename.trim().isNotEmpty)
                _QueueInfoRow(
                  label: '文件名',
                  value: hideMediaFileExtension(track.filename),
                ),
              if (track.playlistName.trim().isNotEmpty)
                _QueueInfoRow(label: '歌单', value: track.playlistName),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        if (track.isLocal)
          TextButton.icon(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              showCoverSearchDialog(context, controller, track);
            },
            icon: const Icon(Icons.image_search_rounded, size: 18),
            label: const Text('更换封面'),
          ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

class _QueueCoverView extends StatelessWidget {
  const _QueueCoverView({required this.controller});

  final AppController controller;

  Future<void> _showTrackInfo(BuildContext context, Track track) {
    return showTrackInfoDialog(context, controller, track);
  }

  @override
  Widget build(BuildContext context) {
    final track = controller.player.track;
    if (track == null) {
      return const EmptyState(
        icon: Icons.album_outlined,
        title: '暂无播放歌曲',
        message: '播放歌曲后会在这里显示封面和歌曲信息。',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final coverSize = math
            .min(
              math.min(constraints.maxWidth * 0.7, constraints.maxHeight * 0.56),
              280.0,
            )
            .clamp(120.0, 280.0);
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: CoverArt(
                    cover: track.cover,
                    seed: '${track.title}${track.artist}',
                    controller: controller,
                    size: coverSize,
                    radius: 20,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        track.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: pinDisplayStyle(context, size: 21),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      onPressed: () => _showTrackInfo(context, track),
                      tooltip: '查看详细信息',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.info_outline_rounded,
                        size: 21,
                        color: context.appColors.muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  track.artistLabel,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: context.appColors.muted,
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

String _coverPreviewUrl(AppController controller, String raw) {
  final api = controller.api;
  if (api == null) return raw;
  return api
      .resolveUri('/api/library/cover/preview', <String, String?>{'url': raw})
      .toString();
}

Map<String, String> _coverPreviewHeaders(AppController controller) {
  return controller.api?.authHeaders ?? const <String, String>{};
}

class CoverSearchPage extends StatelessWidget {
  const CoverSearchPage({
    super.key,
    required this.controller,
    required this.track,
  });

  final AppController controller;
  final Track track;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Scaffold(
      backgroundColor: colors.fog,
      appBar: AppBar(
        title: const Text('搜索并更换封面'),
        backgroundColor: colors.paper,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.paper,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.line),
                ),
                child: Row(
                  children: <Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: CoverArt(
                        cover: track.cover,
                        seed: '${track.title}${track.artist}',
                        controller: controller,
                        size: 46,
                        radius: 10,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '为《${track.title}》更换封面',
                            softWrap: true,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: colors.ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${track.artistLabel} · 本地歌曲',
                            style: TextStyle(fontSize: 12, color: colors.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: _CoverSearchPanel(
                  controller: controller,
                  track: track,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CoverSearchDialog extends StatefulWidget {
  const _CoverSearchDialog({required this.controller, required this.track});

  final AppController controller;
  final Track track;

  @override
  State<_CoverSearchDialog> createState() => _CoverSearchDialogState();
}

class _CoverSearchDialogState extends State<_CoverSearchDialog> {
  bool _applying = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('搜索并更换封面'),
      content: SizedBox(
        width: 460,
        height: 440,
        child: _CoverSearchPanel(
          controller: widget.controller,
          track: widget.track,
          onApplyingChanged: (value) {
            if (!mounted) return;
            setState(() => _applying = value);
          },
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _applying ? null : () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _CoverSearchPanel extends StatefulWidget {
  const _CoverSearchPanel({
    required this.controller,
    required this.track,
    this.onApplyingChanged,
  });

  final AppController controller;
  final Track track;
  final ValueChanged<bool>? onApplyingChanged;

  @override
  State<_CoverSearchPanel> createState() => _CoverSearchPanelState();
}

class _CoverSearchPanelState extends State<_CoverSearchPanel> {
  late final TextEditingController _queryController;
  List<Track> _results = const <Track>[];
  bool _loading = false;
  String? _error;
  String? _applyingId;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(
      text: '${widget.track.title} ${widget.track.artist}'.trim(),
    );
    Future<void>.microtask(_search);
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _queryController.text.trim();
    if (query.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await widget.controller.api?.searchOnline(
        query,
        source: 'all',
        limit: 30,
      );
      if (!mounted) return;
      final candidates = (response?.results ?? const <Track>[])
          .where((track) => track.cover.trim().isNotEmpty)
          .toList(growable: false);
      final builtin = candidates
          .where((track) => track.source == 'netease')
          .toList(growable: false);
      final plugins = candidates
          .where((track) => track.source != 'netease')
          .toList(growable: false);
      setState(() {
        _results = <Track>[...builtin, ...plugins];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is ApiError ? e.message : '搜索封面失败';
      });
    }
  }

  Future<void> _apply(Track candidate) async {
    if (_applyingId != null) return;
    final cover = candidate.cover.trim();
    if (cover.isEmpty) return;
    setState(() {
      _applyingId = candidate.id;
      _error = null;
    });
    widget.onApplyingChanged?.call(true);
    try {
      final url = await widget.controller.api!.updateLibraryCover(
        widget.track.id,
        cover,
      );
      if (!mounted) return;
      widget.controller.applyLocalCover(widget.track.id, url);
      widget.controller.showMessage('封面已更新');
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _applyingId = null;
        _error = e is ApiError ? e.message : '下载或保存封面失败';
      });
      widget.onApplyingChanged?.call(false);
    }
  }

  Future<void> _preview(Track candidate) async {
    await showDialog<void>(
      context: context,
      builder: (previewContext) => Dialog(
        backgroundColor: context.appColors.paper,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 320,
                  maxHeight: 320,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.network(
                    _coverPreviewUrl(widget.controller, candidate.cover),
                    headers: _coverPreviewHeaders(widget.controller),
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => Container(
                      width: 240,
                      height: 240,
                      color: context.appColors.fogDeep,
                      child: Icon(
                        Icons.music_note_rounded,
                        size: 56,
                        color: context.appColors.muted,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                candidate.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                candidate.artistLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: context.appColors.muted),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.of(previewContext).pop(),
                    child: const Text('关闭'),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: _applyingId == null
                        ? () {
                            Navigator.of(previewContext).pop();
                            _apply(candidate);
                          }
                        : null,
                    child: const Text('使用此封面'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: _queryController,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            hintText: '搜索歌名或歌手…',
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            suffixIcon: IconButton(
              tooltip: '搜索',
              onPressed: _loading ? null : _search,
              icon: const Icon(Icons.arrow_forward_rounded, size: 19),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (_error != null) ...<Widget>[
          Text(
            _error!,
            style: TextStyle(fontSize: 12, color: context.appColors.clay),
          ),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _results.isEmpty
              ? Center(
                  child: Text(
                    '没有找到可选封面，换个关键词试试。',
                    style: TextStyle(fontSize: 12.5, color: context.appColors.muted),
                  ),
                )
              : GridView.builder(
                  gridDelegate:
                      const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 210,
                        mainAxisExtent: 274,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                      ),
                  itemCount: _results.length,
                  itemBuilder: (context, index) {
                    final candidate = _results[index];
                    final applying = _applyingId == candidate.id;
                    final imageUrl = _coverPreviewUrl(
                      widget.controller,
                      candidate.cover,
                    );
                    return Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: context.appColors.paperStrong,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: context.appColors.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Expanded(
                            child: InkWell(
                              onTap: () => _preview(candidate),
                              borderRadius: BorderRadius.circular(8),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.network(
                                  imageUrl,
                                  headers: _coverPreviewHeaders(
                                    widget.controller,
                                  ),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Container(
                                    color: context.appColors.fogDeep,
                                    child: Icon(
                                      Icons.music_note_rounded,
                                      size: 36,
                                      color: context.appColors.muted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            candidate.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            candidate.artistLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: context.appColors.muted,
                            ),
                          ),
                          Text(
                            '来源：${candidate.providerLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: context.appColors.amberDeep,
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 30,
                            child: FilledButton(
                              onPressed: _applyingId == null
                                  ? () => _apply(candidate)
                                  : null,
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                minimumSize: const Size(0, 30),
                                tapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: applying
                                  ? SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: context.appColors.onAmber,
                                      ),
                                    )
                                  : const Text(
                                      '使用',
                                      style: TextStyle(fontSize: 12),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class LyricsSearchPage extends StatelessWidget {
  const LyricsSearchPage({
    super.key,
    required this.controller,
    required this.track,
  });

  final AppController controller;
  final Track track;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Scaffold(
      backgroundColor: colors.fog,
      appBar: AppBar(
        title: const Text('搜索并下载歌词'),
        backgroundColor: colors.paper,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.paper,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.line),
                ),
                child: Row(
                  children: <Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: CoverArt(
                        cover: track.cover,
                        seed: '${track.title}${track.artist}',
                        controller: controller,
                        size: 46,
                        radius: 10,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '为《${track.title}》选择歌词',
                            softWrap: true,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: colors.ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${track.artistLabel} · 本地歌曲',
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: _LyricsSearchPanel(
                  controller: controller,
                  track: track,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LyricsSearchDialog extends StatelessWidget {
  const _LyricsSearchDialog({required this.controller, required this.track});

  final AppController controller;
  final Track track;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final height = (media.height * 0.72).clamp(380.0, 560.0);
    final width = (media.width - 80).clamp(320.0, 480.0);
    return AlertDialog(
      title: const Text('搜索并下载歌词'),
      content: SizedBox(
        width: width,
        height: height,
        child: _LyricsSearchPanel(controller: controller, track: track),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _LyricsSearchPanel extends StatefulWidget {
  const _LyricsSearchPanel({required this.controller, required this.track});

  final AppController controller;
  final Track track;

  @override
  State<_LyricsSearchPanel> createState() => _LyricsSearchPanelState();
}

class _LyricsSearchPanelState extends State<_LyricsSearchPanel> {
  late final TextEditingController _queryController;
  List<Track> _candidates = const <Track>[];
  List<Track> _results = const <Track>[];
  final Set<String> _availableKeys = <String>{};
  bool _searching = false;
  bool _probing = false;
  int _probeTotal = 0;
  int _probeChecked = 0;
  int _searchGeneration = 0;
  String? _error;
  String? _applyingId;
  String? _previewKey;
  final Map<String, String> _previewCache = <String, String>{};
  final Map<String, String> _previewErrors = <String, String>{};
  final Set<String> _previewLoading = <String>{};

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(
      text: '${widget.track.title} ${widget.track.artist}'.trim(),
    );
    Future<void>.microtask(_search);
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  String _sourceFor(Track candidate) {
    final source = (candidate.source ?? '').trim();
    return source.isEmpty ? 'netease' : source;
  }

  String _previewKeyFor(Track candidate) {
    final remoteId = (candidate.remoteId ?? '').trim();
    return '${_sourceFor(candidate)}:$remoteId';
  }

  String _sourceLabel(Track candidate) {
    final provider = candidate.providerLabel.trim();
    final source = _sourceFor(candidate);
    if (source == 'netease' || source == provider) {
      return '来源：$provider';
    }
    return '来源：$provider（$source）';
  }

  Future<void> _search() async {
    final query = _queryController.text.trim();
    if (query.isEmpty || _searching) return;
    final generation = ++_searchGeneration;
    setState(() {
      _searching = true;
      _probing = false;
      _error = null;
      _candidates = const <Track>[];
      _results = const <Track>[];
      _availableKeys.clear();
      _previewKey = null;
      _previewErrors.clear();
      _previewLoading.clear();
      _probeTotal = 0;
      _probeChecked = 0;
    });
    try {
      final api = widget.controller.api;
      if (api == null) {
        if (!mounted || generation != _searchGeneration) return;
        setState(() => _searching = false);
        return;
      }
      final response = await api.searchOnline(
        query,
        source: 'all',
        limit: 30,
      );
      if (!mounted || generation != _searchGeneration) return;
      final seen = <String>{};
      final candidates = <Track>[];
      for (final track in response.results) {
        if ((track.remoteId ?? '').trim().isEmpty) continue;
        if (!seen.add(_previewKeyFor(track))) continue;
        candidates.add(track);
      }
      setState(() {
        _searching = false;
        _probing = candidates.isNotEmpty;
        _candidates = candidates;
        _probeTotal = candidates.length;
        _probeChecked = 0;
      });
      if (candidates.isNotEmpty) {
        await _probeCandidates(generation, candidates);
      }
    } catch (e) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searching = false;
        _probing = false;
        _error = e is ApiError ? e.message : '搜索歌词失败';
      });
    }
  }

  List<Track> _visibleCandidates() {
    return _candidates
        .where(
          (candidate) => _availableKeys.contains(_previewKeyFor(candidate)),
        )
        .toList(growable: false);
  }

  Future<void> _probeCandidates(
    int generation,
    List<Track> candidates,
  ) async {
    final api = widget.controller.api;
    if (api == null) {
      if (mounted && generation == _searchGeneration) {
        setState(() => _probing = false);
      }
      return;
    }
    Future<void> probeOne(Track candidate) async {
      if (!mounted || generation != _searchGeneration) return;
      final key = _previewKeyFor(candidate);
      if ((_previewCache[key] ?? '').trim().isNotEmpty) {
        setState(() {
          _probeChecked += 1;
          _availableKeys.add(key);
          _results = _visibleCandidates();
        });
        return;
      }
      try {
        final lyrics = (await api.previewLibraryLyrics(
          remoteId: (candidate.remoteId ?? '').trim(),
          source: _sourceFor(candidate),
        )).trim();
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _probeChecked += 1;
          if (lyrics.isNotEmpty) {
            _previewCache[key] = lyrics;
            _availableKeys.add(key);
            _results = _visibleCandidates();
          }
        });
      } catch (_) {
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _probeChecked += 1;
        });
      }
    }

    final tasks = <Future<void> Function()>[];
    final pluginGroups = <String, List<Track>>{};
    for (final candidate in candidates) {
      final source = _sourceFor(candidate);
      if (source.startsWith('plugin:')) {
        pluginGroups.putIfAbsent(source, () => <Track>[]).add(candidate);
      } else {
        tasks.add(() => probeOne(candidate));
      }
    }
    for (final group in pluginGroups.values) {
      tasks.add(() async {
        for (final candidate in group) {
          if (!mounted || generation != _searchGeneration) return;
          await probeOne(candidate);
        }
      });
    }

    var nextTask = 0;
    Future<void> worker() async {
      while (true) {
        if (!mounted || generation != _searchGeneration) return;
        final index = nextTask++;
        if (index >= tasks.length) return;
        await tasks[index]();
      }
    }

    await Future.wait(<Future<void>>[
      for (var i = 0; i < math.min(6, tasks.length); i++) worker(),
    ]);
    if (!mounted || generation != _searchGeneration) return;
    setState(() => _probing = false);
  }

  Future<void> _togglePreview(Track candidate) async {
    final key = _previewKeyFor(candidate);
    if (_previewKey == key) {
      setState(() => _previewKey = null);
      return;
    }
    setState(() {
      _previewKey = key;
      _previewErrors.remove(key);
    });
    if (_previewCache.containsKey(key) || _previewLoading.contains(key)) {
      return;
    }
    final remoteId = (candidate.remoteId ?? '').trim();
    if (remoteId.isEmpty) {
      setState(() => _previewErrors[key] = '缺少歌词来源 ID');
      return;
    }
    setState(() => _previewLoading.add(key));
    try {
      final lyrics = await widget.controller.api!.previewLibraryLyrics(
        remoteId: remoteId,
        source: _sourceFor(candidate),
      );
      if (!mounted) return;
      setState(() {
        _previewLoading.remove(key);
        _previewCache[key] = lyrics.trim();
        _previewErrors.remove(key);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _previewLoading.remove(key);
        _previewErrors[key] = e is ApiError ? e.message : '预览歌词失败';
      });
    }
  }

  Future<void> _download(Track candidate) async {
    if (_applyingId != null) return;
    final remoteId = (candidate.remoteId ?? '').trim();
    if (remoteId.isEmpty) return;
    setState(() {
      _applyingId = candidate.id;
      _error = null;
    });
    try {
      final lyrics = await widget.controller.api!.downloadLibraryLyrics(
        widget.track.id,
        remoteId: remoteId,
        source: _sourceFor(candidate),
      );
      await widget.controller.cacheLibraryLyrics(
        widget.track.id,
        lyrics,
      );
      if (!mounted) return;
      widget.controller.markMediaMetaChanged();
      widget.controller.showMessage('歌词已下载并保存');
      Navigator.of(context).maybePop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _applyingId = null;
        _error = e is ApiError ? e.message : '下载歌词失败';
      });
    }
  }

  Widget _buildPreviewBody(BuildContext context) {
    final colors = context.appColors;
    final key = _previewKey;
    if (key == null) return const SizedBox.shrink();
    if (_previewLoading.contains(key)) {
      return const SizedBox(
        height: 64,
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2.2),
          ),
        ),
      );
    }
    final error = _previewErrors[key];
    if (error != null) {
      return Text(
        '预览失败：$error',
        style: TextStyle(fontSize: 12, color: colors.clay, height: 1.45),
      );
    }
    final lyrics = (_previewCache[key] ?? '').trim();
    if (lyrics.isEmpty) {
      return Text(
        '该来源暂无歌词预览。',
        style: TextStyle(fontSize: 12, color: colors.muted, height: 1.45),
      );
    }
    return SingleChildScrollView(
      child: SelectableText(
        lyrics,
        style: TextStyle(
          fontSize: 12.5,
          height: 1.55,
          color: colors.inkSoft,
        ),
      ),
    );
  }

  Widget _buildCandidate(BuildContext context, Track candidate) {
    final colors = context.appColors;
    final applying = _applyingId == candidate.id;
    final previewKey = _previewKeyFor(candidate);
    final previewOpen = _previewKey == previewKey;
    final coverUrl = candidate.cover.trim().isEmpty
        ? ''
        : _coverPreviewUrl(widget.controller, candidate.cover);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: coverUrl.isEmpty
                    ? Container(
                        width: 52,
                        height: 52,
                        color: colors.fogDeep,
                        child: Icon(
                          Icons.lyrics_rounded,
                          color: colors.muted,
                        ),
                      )
                    : Image.network(
                        coverUrl,
                        headers: _coverPreviewHeaders(widget.controller),
                        width: 52,
                        height: 52,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          width: 52,
                          height: 52,
                          color: colors.fogDeep,
                          child: Icon(
                            Icons.lyrics_rounded,
                            color: colors.muted,
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      candidate.title,
                      softWrap: true,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${candidate.artistLabel} · ${formatDurationLabel(candidate.duration)}',
                      softWrap: true,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.muted,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _sourceLabel(candidate),
                      softWrap: true,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.amberDeep,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: () => _togglePreview(candidate),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  previewOpen
                      ? Icons.expand_less_rounded
                      : Icons.visibility_outlined,
                  size: 17,
                ),
                label: Text(previewOpen ? '收起预览' : '预览歌词'),
              ),
              FilledButton.icon(
                onPressed: _applyingId == null
                    ? () => _download(candidate)
                    : null,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: applying
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.onAmber,
                        ),
                      )
                    : const Icon(Icons.download_rounded, size: 17),
                label: Text(applying ? '正在使用…' : '使用此歌词'),
              ),
            ],
          ),
          if (previewOpen) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.fog,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.line),
              ),
              child: _buildPreviewBody(context),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProbeStatus(BuildContext context) {
    final colors = context.appColors;
    final total = _probeTotal;
    final checked = total > 0 ? _probeChecked.clamp(0, total) : 0;
    final label = total > 0 ? '正在检查可下载歌词 $checked/$total' : '正在检查可下载歌词…';
    return Row(
      children: <Widget>[
        SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: colors.amberDeep,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: colors.muted),
          ),
        ),
        Text(
          '仅显示可下载歌词',
          style: TextStyle(fontSize: 11, color: colors.amberDeep),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final noCandidatesText = _probeTotal > 0
        ? '没有找到可下载的歌词来源，换个关键词试试。'
        : '没有找到匹配的歌词来源，换个关键词试试。';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: _queryController,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            hintText: '搜索歌名或歌手…',
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            suffixIcon: IconButton(
              tooltip: '搜索',
              onPressed: _searching ? null : _search,
              icon: const Icon(Icons.arrow_forward_rounded, size: 19),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (_error != null) ...<Widget>[
          Text(
            _error!,
            style: TextStyle(fontSize: 12, color: colors.clay),
          ),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: _searching
              ? const Center(child: CircularProgressIndicator())
              : _results.isEmpty
              ? _probing
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: _buildProbeStatus(context),
                        ),
                      )
                    : Center(
                        child: Text(
                          noCandidatesText,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colors.muted,
                          ),
                        ),
                      )
              : _probing
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(2, 2, 2, 8),
                      child: _buildProbeStatus(context),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.only(top: 2, bottom: 8),
                        itemCount: _results.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) =>
                            _buildCandidate(context, _results[index]),
                      ),
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(top: 2, bottom: 8),
                  itemCount: _results.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) =>
                      _buildCandidate(context, _results[index]),
                ),
        ),
      ],
    );
  }
}

class _QueueInfoRow extends StatelessWidget {
  const _QueueInfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 52,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, color: context.appColors.muted),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 13,
                color: context.appColors.inkSoft,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LyricLine {
  const _LyricLine(this.time, this.text);

  final double time;
  final String text;
}

List<_LyricLine> _parseLrc(String raw) {
  final tag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  final lines = <_LyricLine>[];
  for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
    final matches = tag.allMatches(rawLine).toList();
    if (matches.isEmpty) continue;
    final text = rawLine.replaceAll(tag, '').trim();
    if (text.isEmpty) continue;
    for (final match in matches) {
      final minutes = int.tryParse(match.group(1) ?? '') ?? 0;
      final seconds = int.tryParse(match.group(2) ?? '') ?? 0;
      final fractionRaw = match.group(3) ?? '';
      var fraction = 0.0;
      if (fractionRaw.isNotEmpty) {
        final value = int.tryParse(fractionRaw) ?? 0;
        if (fractionRaw.length == 1) {
          fraction = value / 10;
        } else if (fractionRaw.length == 2) {
          fraction = value / 100;
        } else {
          fraction = value / 1000;
        }
      }
      lines.add(_LyricLine(minutes * 60 + seconds + fraction, text));
    }
  }
  lines.sort((a, b) => a.time.compareTo(b.time));
  return lines;
}

class QueueLyricsView extends StatefulWidget {
  const QueueLyricsView({
    super.key,
    required this.controller,
    required this.horizontalPadding,
    this.onDark = false,
  });

  final AppController controller;
  final double horizontalPadding;
  final bool onDark;

  @override
  State<QueueLyricsView> createState() => _QueueLyricsViewState();
}

class _QueueLyricsViewState extends State<QueueLyricsView> {
  static const double _lineExtent = 46;

  final ScrollController _scrollController = ScrollController();
  String? _trackId;
  bool _loading = false;
  String _rawLyrics = '';
  List<_LyricLine> _lines = const <_LyricLine>[];
  int _activeIndex = -1;
  int _requestSeq = 0;
  int _loadedMetaRevision = -1;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    widget.controller.progressNotifier.addListener(_onProgress);
    _startLoad(widget.controller.player.track);
  }

  @override
  void didUpdateWidget(covariant QueueLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.progressNotifier.removeListener(_onProgress);
      widget.controller.addListener(_onControllerChanged);
      widget.controller.progressNotifier.addListener(_onProgress);
      _startLoad(widget.controller.player.track);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.progressNotifier.removeListener(_onProgress);
    _scrollController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final track = widget.controller.player.track;
    if (track?.id != _trackId ||
        widget.controller.mediaMetaRevision != _loadedMetaRevision) {
      _startLoad(track);
    }
  }

  void _onProgress() {
    if (_lines.isEmpty) return;
    final index = _activeFor(widget.controller.progressNotifier.value);
    if (index == _activeIndex) return;
    setState(() => _activeIndex = index);
    _scrollToActive();
  }

  int _activeFor(double position) {
    var index = -1;
    for (var i = 0; i < _lines.length; i++) {
      if (_lines[i].time <= position) {
        index = i;
      } else {
        break;
      }
    }
    return index;
  }

  Future<void> _startLoad(Track? track) async {
    final seq = ++_requestSeq;
    final id = track?.id;
    final isLocal = track?.isLocal == true;
    _loadedMetaRevision = widget.controller.mediaMetaRevision;
    final cached = isLocal && id != null
        ? (widget.controller.cachedLyrics(id) ?? '').trim()
        : '';
    final cachedLines = cached.isEmpty
        ? const <_LyricLine>[]
        : _parseLrc(cached);
    final cachedActive = cachedLines.isEmpty
        ? -1
        : _activeFor(widget.controller.progressNotifier.value);
    setState(() {
      _trackId = id;
      _loading = track != null && isLocal && cached.isEmpty;
      _rawLyrics = cached;
      _lines = cachedLines;
      _activeIndex = cachedActive;
    });
    if (cachedLines.isNotEmpty) _scrollToActive();
    if (track == null || !isLocal) return;
    try {
      final text = (await widget.controller.fetchLibraryLyrics(id!)).trim();
      if (!mounted || seq != _requestSeq) return;
      if (text.isEmpty && cached.isNotEmpty) {
        if (_loading) setState(() => _loading = false);
        return;
      }
      final lines = _parseLrc(text);
      final active = lines.isEmpty
          ? -1
          : _activeFor(widget.controller.progressNotifier.value);
      setState(() {
        _rawLyrics = text;
        _lines = lines;
        _activeIndex = active;
        _loading = false;
      });
      _scrollToActive();
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      if (cached.isNotEmpty) {
        if (_loading) setState(() => _loading = false);
        return;
      }
      setState(() {
        _rawLyrics = '';
        _lines = const <_LyricLine>[];
        _loading = false;
      });
    }
  }

  void _scrollToActive() {
    if (_activeIndex < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      final target = (_activeIndex * _lineExtent -
              position.viewportDimension / 2 +
              _lineExtent / 2)
          .clamp(0.0, position.maxScrollExtent);
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _openLyricsSearch() async {
    final track = widget.controller.player.track;
    if (track == null) return;
    if (!track.isLocal) {
      widget.controller.showMessage('仅支持本地歌曲搜索并保存歌词', error: true);
      return;
    }
    if (MediaQuery.sizeOf(context).width < 900) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => LyricsSearchPage(
            controller: widget.controller,
            track: track,
          ),
        ),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _LyricsSearchDialog(
        controller: widget.controller,
        track: track,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.controller.player.track;
    final content = _buildLyricsContent(context, track);
    if (track == null) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.horizontalPadding,
            6,
            widget.horizontalPadding,
            0,
          ),
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _openLyricsSearch,
              style: TextButton.styleFrom(
                foregroundColor: widget.onDark
                    ? Colors.white70
                    : context.appColors.pine700,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.lyrics_rounded, size: 17),
              label: const Text('搜索歌词', style: TextStyle(fontSize: 12)),
            ),
          ),
        ),
        Expanded(child: content),
      ],
    );
  }

  Widget _buildLyricsMessage(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? message,
  }) {
    if (!widget.onDark) {
      return EmptyState(icon: icon, title: title, message: message);
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 34, color: Colors.white30),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            if (message != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Colors.white54,
                  height: 1.45,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLyricsContent(BuildContext context, Track? track) {
    if (track == null) {
      return _buildLyricsMessage(
        context,
        icon: Icons.lyrics_outlined,
        title: '暂无歌词',
        message: '播放歌曲后会在这里显示歌词。',
      );
    }
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(
          color: widget.onDark ? Colors.white70 : null,
        ),
      );
    }
    if (_rawLyrics.isEmpty) {
      return _buildLyricsMessage(
        context,
        icon: Icons.lyrics_outlined,
        title: '暂无歌词',
        message: '当前歌曲没有可显示的歌词。',
      );
    }
    if (_lines.isEmpty) {
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          widget.horizontalPadding,
          12,
          widget.horizontalPadding,
          24,
        ),
        child: Center(
          child: SelectableText(
            _rawLyrics,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: widget.onDark
                  ? Colors.white70
                  : context.appColors.inkSoft,
              height: 1.7,
            ),
          ),
        ),
      );
    }
    return ListView.builder(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(
        widget.horizontalPadding,
        8,
        widget.horizontalPadding,
        24,
      ),
      itemExtent: _lineExtent,
      itemCount: _lines.length,
      itemBuilder: (context, index) {
        final line = _lines[index];
        final active = index == _activeIndex;
        final activeColor = widget.onDark
            ? context.appColors.onDarkAccent
            : context.appColors.pine700;
        final inactiveColor = widget.onDark
            ? Colors.white60
            : context.appColors.muted;
        return Center(
          child: Text(
            line.text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: active ? 15.5 : 13,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? activeColor : inactiveColor,
              height: 1.3,
            ),
          ),
        );
      },
    );
  }
}

enum _PlayEffect { record, bars, waves }

class QueueEffectsView extends StatefulWidget {
  const QueueEffectsView({
    super.key,
    required this.controller,
    required this.horizontalPadding,
    this.padding,
  });

  final AppController controller;
  final double horizontalPadding;
  final EdgeInsetsGeometry? padding;

  @override
  State<QueueEffectsView> createState() => _QueueEffectsViewState();
}

class _QueueEffectsViewState extends State<QueueEffectsView>
    with SingleTickerProviderStateMixin {
  static const double _vinylRpm = 12;

  late final Ticker _ticker;
  final ValueNotifier<double> _phase = ValueNotifier<double>(0);
  final ValueNotifier<double> _armDrop = ValueNotifier<double>(0);
  final ValueNotifier<AudioSpectrum> _displaySpectrum =
      ValueNotifier<AudioSpectrum>(const AudioSpectrum.empty());
  final Float32List _rawFft = Float32List(256);
  final Float32List _rawWave = Float32List(256);
  final Float32List _smoothedFft = Float32List(256);
  final Float32List _smoothedWave = Float32List(256);
  final List<Float32List> _waveHistory = List<List<double>>.generate(
    9,
    (_) => Float32List(256),
  ).cast<Float32List>();
  int _waveHistoryHead = 0;
  int _waveHistoryTick = 0;
  bool _waveHistoryPrimed = false;
  bool _hasIncoming = false;

  _PlayEffect _effect = _PlayEffect.record;
  Duration? _lastElapsed;
  bool _playing = false;
  String? _trackKey;

  @override
  void initState() {
    super.initState();
    _handlePlaybackState();
    widget.controller.addListener(_handlePlaybackState);
    widget.controller.spectrumNotifier.addListener(_onSpectrum);
    _onSpectrum();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant QueueEffectsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handlePlaybackState);
      oldWidget.controller.spectrumNotifier.removeListener(_onSpectrum);
      widget.controller.addListener(_handlePlaybackState);
      widget.controller.spectrumNotifier.addListener(_onSpectrum);
      _handlePlaybackState();
      _onSpectrum();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    widget.controller.removeListener(_handlePlaybackState);
    widget.controller.spectrumNotifier.removeListener(_onSpectrum);
    _phase.dispose();
    _armDrop.dispose();
    _displaySpectrum.dispose();
    super.dispose();
  }

  void _handlePlaybackState() {
    final controller = widget.controller;
    final track = controller.player.track;
    final key = track == null ? null : '${track.id}|${controller.player.playToken}';
    if (key != _trackKey) {
      _trackKey = key;
      _phase.value = controller.progressNotifier.value;
    }
    _playing = controller.player.playing;
  }

  void _onTick(Duration elapsed) {
    final previous = _lastElapsed;
    _lastElapsed = elapsed;
    if (previous == null) return;
    var dt = (elapsed - previous).inMicroseconds / 1000000.0;
    if (dt <= 0) return;
    if (dt > 0.12) dt = 0.12;
    final armTarget = _playing ? 1.0 : 0.0;
    if (_armDrop.value != armTarget) {
      final step = dt / 1.2;
      final next = _armDrop.value < armTarget
          ? math.min(armTarget, _armDrop.value + step)
          : math.max(armTarget, _armDrop.value - step);
      _armDrop.value = next;
    }
    if (!_playing) return;
    _phase.value += dt;
    _smoothSpectrum(dt);
  }

  void _smoothSpectrum(double dt) {
    if (!_hasIncoming) return;
    final fftAttack = 1 - math.exp(-dt / 0.09);
    final fftDecay = 1 - math.exp(-dt / 0.28);
    for (var i = 0; i < _smoothedFft.length; i++) {
      final target = _rawFft[i];
      final previous = _smoothedFft[i];
      final coefficient = target > previous ? fftAttack : fftDecay;
      _smoothedFft[i] = previous + (target - previous) * coefficient;
    }
    final waveCoefficient = 1 - math.exp(-dt / 0.12);
    for (var i = 0; i < _smoothedWave.length; i++) {
      var sum = 0.0;
      var weight = 0.0;
      for (var offset = -1; offset <= 1; offset++) {
        final index = (i + offset).clamp(0, _rawWave.length - 1);
        final w = offset == 0 ? 1.0 : 0.5;
        sum += _rawWave[index] * w;
        weight += w;
      }
      final target = weight > 0 ? sum / weight : 0.0;
      final previous = _smoothedWave[i];
      _smoothedWave[i] = previous + (target - previous) * waveCoefficient;
    }
    if (!_waveHistoryPrimed) {
      for (final frame in _waveHistory) {
        frame.setAll(0, _smoothedWave);
      }
      _waveHistoryPrimed = true;
    } else {
      _waveHistoryTick += 1;
      if (_waveHistoryTick >= 3) {
        _waveHistoryTick = 0;
        _waveHistoryHead = (_waveHistoryHead + 1) % _waveHistory.length;
        _waveHistory[_waveHistoryHead].setAll(0, _smoothedWave);
      }
    }
    _displaySpectrum.value = AudioSpectrum(
      fft: _smoothedFft,
      wave: _smoothedWave,
    );
  }

  void _onSpectrum() {
    final incoming = widget.controller.spectrumNotifier.value;
    final fft = incoming.fft;
    final wave = incoming.wave;
    if (fft == null && wave == null) {
      _hasIncoming = false;
      _rawFft.fillRange(0, _rawFft.length, 0);
      _rawWave.fillRange(0, _rawWave.length, 0);
      _smoothedFft.fillRange(0, _smoothedFft.length, 0);
      _smoothedWave.fillRange(0, _smoothedWave.length, 0);
      for (final frame in _waveHistory) {
        frame.fillRange(0, frame.length, 0);
      }
      _waveHistoryHead = 0;
      _waveHistoryTick = 0;
      _waveHistoryPrimed = false;
      _displaySpectrum.value = const AudioSpectrum.empty();
      return;
    }
    if (fft != null) {
      final count = math.min(fft.length, _rawFft.length);
      for (var i = 0; i < count; i++) {
        _rawFft[i] = fft[i].clamp(0.0, 1.0);
      }
    }
    if (wave != null) {
      final count = math.min(wave.length, _rawWave.length);
      for (var i = 0; i < count; i++) {
        _rawWave[i] = wave[i].clamp(-1.0, 1.0);
      }
    }
    _hasIncoming = true;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final track = controller.player.track;
    final playing = controller.player.playing;
    return Padding(
      padding:
          widget.padding ??
          EdgeInsets.fromLTRB(
            widget.horizontalPadding,
            4,
            widget.horizontalPadding,
            16,
          ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          decoration: BoxDecoration(gradient: context.appColors.pineGradient),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final shortest = math.min(
                constraints.maxWidth,
                constraints.maxHeight,
              );
              final discSize = (shortest * 0.78).clamp(200.0, 360.0);
              final vinylChild = track == null
                  ? null
                  : RepaintBoundary(
                      child: _VinylDisc(
                        controller: controller,
                        track: track,
                        size: discSize,
                      ),
                    );
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  RepaintBoundary(
                    child: ValueListenableBuilder<AudioSpectrum>(
                      valueListenable: _displaySpectrum,
                      builder: (context, spectrum, _) {
                        return CustomPaint(
                          painter: _EffectPainter(
                            palette: context.appColors,
                            effect: _effect,
                            spectrum: spectrum,
                            hasTrack: track != null,
                            playing: playing,
                            waveHistory: _waveHistory,
                            waveHistoryHead: _waveHistoryHead,
                          ),
                        );
                      },
                    ),
                  ),
                  if (_effect == _PlayEffect.record && vinylChild != null)
                    Center(
                      child: RepaintBoundary(
                        child: ValueListenableBuilder<double>(
                          valueListenable: _phase,
                          child: vinylChild,
                          builder: (context, phase, child) {
                            return Container(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: <BoxShadow>[
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    blurRadius: 28,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                              child: Transform.rotate(
                                angle:
                                    phase * 2 * math.pi * (_vinylRpm / 60),
                                child: child,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  if (_effect == _PlayEffect.record && track != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: ListenableBuilder(
                            listenable: Listenable.merge(<Listenable>[
                              _phase,
                              _armDrop,
                              controller.progressNotifier,
                            ]),
                            builder: (context, _) {
                              final duration = controller.displayDuration;
                              final progress = duration > 0
                                  ? (controller.progressNotifier.value /
                                            duration)
                                        .clamp(0.0, 1.0)
                                  : 0.0;
                              return CustomPaint(
                                painter: _TonearmPainter(
                                  discSize: discSize,
                                  progress: progress,
                                  drop: _armDrop.value,
                                  accent: context.appColors.onDarkAccent,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 10,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            _EffectChoice(
                              icon: Icons.album_rounded,
                              tooltip: '环形音波',
                              selected: _effect == _PlayEffect.record,
                              onTap: () => setState(
                                () => _effect = _PlayEffect.record,
                              ),
                            ),
                            _EffectChoice(
                              icon: Icons.equalizer_rounded,
                              tooltip: '柱状音谱',
                              selected: _effect == _PlayEffect.bars,
                              onTap: () => setState(
                                () => _effect = _PlayEffect.bars,
                              ),
                            ),
                            _EffectChoice(
                              icon: Icons.waves_rounded,
                              tooltip: '波浪音谱',
                              selected: _effect == _PlayEffect.waves,
                              onTap: () => setState(
                                () => _effect = _PlayEffect.waves,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _VinylDisc extends StatelessWidget {
  const _VinylDisc({
    required this.controller,
    required this.track,
    required this.size,
  });

  final AppController controller;
  final Track track;
  final double size;

  @override
  Widget build(BuildContext context) {
    final labelSize = size * 0.34;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          CustomPaint(
            size: Size.square(size),
            painter: const _VinylDiscPainter(),
          ),
          ClipOval(
            child: CoverArt(
              cover: track.cover,
              seed: '${track.title}${track.artist}',
              controller: controller,
              size: labelSize,
              radius: labelSize / 2,
            ),
          ),
          Container(
            width: size * 0.034,
            height: size * 0.034,
            decoration: const BoxDecoration(
              color: Color(0xFF070709),
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }
}

class _VinylDiscPainter extends CustomPainter {
  const _VinylDiscPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: <Color>[
            Color(0xFF25252B),
            Color(0xFF111115),
            Color(0xFF050507),
          ],
          stops: <double>[0.0, 0.68, 1.0],
        ).createShader(rect),
    );

    final groovePaint = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < 36; i++) {
      final t = i / 35;
      final grooveRadius = radius * (0.37 + 0.61 * t);
      groovePaint
        ..strokeWidth = i % 5 == 0 ? 0.9 : 0.65
        ..color = Colors.white.withValues(
          alpha: i % 5 == 0 ? 0.085 : 0.042,
        );
      canvas.drawCircle(center, grooveRadius, groovePaint);
    }

    final sheen = Paint()
      ..shader = SweepGradient(
        colors: <Color>[
          Colors.transparent,
          Colors.white.withValues(alpha: 0.11),
          Colors.transparent,
          Colors.white.withValues(alpha: 0.055),
          Colors.transparent,
        ],
        stops: const <double>[0.0, 0.12, 0.3, 0.5, 1.0],
      ).createShader(rect);
    canvas.drawCircle(center, radius * 0.985, sheen);

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: 0.16),
    );
    canvas.drawCircle(center, radius * 0.35, Paint()..color = const Color(0xFF0A0A0E));
    canvas.drawCircle(
      center,
      radius * 0.342,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.14),
    );
  }

  @override
  bool shouldRepaint(covariant _VinylDiscPainter oldDelegate) => false;
}

class _EffectChoice extends StatelessWidget {
  const _EffectChoice({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: selected
                ? context.appColors.onDarkAccent
                : Colors.white.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 17,
            color: selected ? context.appColors.pine950 : Colors.white60,
          ),
        ),
      ),
    );
  }
}

double _fftEnergy(List<double>? fft) {
  if (fft == null || fft.isEmpty) return 0;
  final end = math.min(fft.length, 96);
  var sum = 0.0;
  for (var i = 1; i < end; i++) {
    sum += fft[i];
  }
  return (sum / math.max(1, end - 1)).clamp(0.0, 1.0);
}

List<double> _spectrumBands(List<double>? fft, int count) {
  final bands = List<double>.filled(count, 0.0);
  if (fft == null || fft.isEmpty || count <= 0) return bands;
  final maxBin = math.min(fft.length - 1, 200);
  if (maxBin < 1) return bands;
  final logMax = math.log(maxBin.toDouble());
  for (var i = 0; i < count; i++) {
    final t0 = i / count;
    final t1 = (i + 1) / count;
    var lo = math.exp(logMax * t0).floor();
    var hi = math.exp(logMax * t1).ceil();
    lo = lo.clamp(1, maxBin);
    hi = hi.clamp(lo, maxBin);
    var sum = 0.0;
    for (var bin = lo; bin <= hi; bin++) {
      sum += fft[bin];
    }
    final average = sum / (hi - lo + 1);
    bands[i] = average.clamp(0.0, 1.0);
  }
  return bands;
}

class _WaveGradientCache {
  Size? _size;
  AppPalette? _palette;
  List<Shader>? _shaders;

  List<Shader> shadersFor(Size size, AppPalette palette) {
    if (_size == size && identical(_palette, palette) && _shaders != null) {
      return _shaders!;
    }
    final seeds = palette.isLiquidGlass
        ? <Color>[
            palette.pine600,
            palette.glowA,
            palette.glowB,
            palette.favorite,
            palette.pine700,
            palette.pine600,
          ]
        : <Color>[
            palette.amber,
            palette.pine600,
            palette.jade,
            palette.favorite,
            palette.amberDeep,
            palette.pine700,
          ];
    final waves = <List<Color>>[
      for (var i = 0; i < 9; i++)
        <Color>[
          seeds[i % seeds.length],
          Color.lerp(seeds[i % seeds.length], Colors.white, 0.78)!,
          seeds[(i + 2) % seeds.length],
        ],
    ];
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    _size = size;
    _palette = palette;
    _shaders = waves
        .map(
          (wave) => LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: <Color>[
              wave[0].withValues(alpha: 0.22),
              wave[0].withValues(alpha: 0.82),
              wave[1],
              wave[2].withValues(alpha: 0.82),
              wave[2].withValues(alpha: 0.22),
            ],
            stops: const <double>[0.0, 0.28, 0.5, 0.72, 1.0],
          ).createShader(rect),
        )
        .toList(growable: false);
    return _shaders!;
  }
}

final _WaveGradientCache _waveGradients = _WaveGradientCache();

class _TonearmPainter extends CustomPainter {
  const _TonearmPainter({
    required this.discSize,
    required this.progress,
    required this.drop,
    required this.accent,
  });

  final double discSize;
  final double progress;
  final double drop;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = discSize / 2;
    final pivot = center + Offset(radius * 1.08, -radius * 1.12);
    final outer = center + Offset(radius * 0.866, radius * 0.158);
    final inner = center + Offset(radius * 0.42, radius * 0.018);
    final contact = Offset.lerp(outer, inner, progress.clamp(0.0, 1.0))!;
    final outerVector = outer - pivot;
    const restAngle = -0.45;
    final rest = pivot +
        Offset(
          outerVector.dx * math.cos(restAngle) -
              outerVector.dy * math.sin(restAngle),
          outerVector.dx * math.sin(restAngle) +
              outerVector.dy * math.cos(restAngle),
        );
    final eased = drop * drop * (3 - 2 * drop);
    final stylus = Offset.lerp(rest, contact, eased)! +
        Offset(0, -(1 - eased) * radius * 0.08);
    final arm = stylus - pivot;
    final armLength = arm.distance;
    if (armLength <= 0.001) return;
    final u = arm / armLength;
    final back = pivot - u * radius * 0.26;

    final shadowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = radius * 0.07
      ..color = Colors.black.withValues(alpha: 0.35);
    canvas.drawLine(
      pivot + const Offset(2, 3),
      stylus + const Offset(2, 3),
      shadowPaint,
    );

    final weightPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = radius * 0.095
      ..color = const Color(0xFF20282B);
    canvas.drawLine(pivot, back, weightPaint);
    canvas.drawCircle(
      back,
      radius * 0.078,
      Paint()..color = const Color(0xFF262F32),
    );
    canvas.drawCircle(
      back,
      radius * 0.078,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = const Color(0xFF8E9C9A).withValues(alpha: 0.55),
    );

    final headBase = stylus - u * radius * 0.13;
    final headPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = radius * 0.085
      ..color = const Color(0xFF151B1D);
    canvas.drawLine(headBase, stylus, headPaint);
    canvas.drawLine(
      headBase + u * radius * 0.02,
      stylus - u * radius * 0.03,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = radius * 0.025
        ..color = const Color(0xFFB4C0BE).withValues(alpha: 0.7),
    );

    final armPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = radius * 0.042
      ..color = const Color(0xFFC8D3D0);
    canvas.drawLine(pivot, headBase, armPaint);
    canvas.drawLine(
      pivot,
      headBase,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = radius * 0.013
        ..color = Colors.white.withValues(alpha: 0.55),
    );

    canvas.drawCircle(
      pivot,
      radius * 0.105,
      Paint()..color = const Color(0xFF192125),
    );
    canvas.drawCircle(
      pivot,
      radius * 0.105,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = const Color(0xFFBFCAC8).withValues(alpha: 0.7),
    );
    canvas.drawCircle(
      pivot,
      radius * 0.04,
      Paint()..color = const Color(0xFF7D8B89),
    );

    canvas.drawCircle(
      stylus,
      radius * 0.028,
      Paint()..color = accent,
    );
  }

  @override
  bool shouldRepaint(covariant _TonearmPainter oldDelegate) {
    return oldDelegate.discSize != discSize ||
        oldDelegate.progress != progress ||
        oldDelegate.drop != drop ||
        oldDelegate.accent != accent;
  }
}

class _EffectPainter extends CustomPainter {
  const _EffectPainter({
    required this.palette,
    required this.effect,
    required this.spectrum,
    required this.hasTrack,
    required this.playing,
    required this.waveHistory,
    required this.waveHistoryHead,
  });

  final AppPalette palette;
  final _PlayEffect effect;
  final AudioSpectrum spectrum;
  final bool hasTrack;
  final bool playing;
  final List<Float32List> waveHistory;
  final int waveHistoryHead;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final shortest = math.min(size.width, size.height);
    final energy = hasTrack ? _fftEnergy(spectrum.fft) : 0.0;

    if (effect == _PlayEffect.waves) {
      _paintWaves(canvas, size, center, palette.onDarkAccent);
      return;
    }

    final backdrop = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          palette.pine800.withValues(alpha: 0.55),
          palette.pine900.withValues(alpha: 0.15),
          Colors.transparent,
        ],
        stops: const <double>[0.0, 0.55, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: shortest * 1.05));
    canvas.drawCircle(center, shortest * 1.05, backdrop);

    final accent = palette.onDarkAccent;
    final accentSoft = palette.onDarkAccentSoft;
    final glow = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          accent.withValues(alpha: 0.04 + energy * 0.22),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: center, radius: shortest * 0.6));
    canvas.drawCircle(center, shortest * 0.6, glow);

    switch (effect) {
      case _PlayEffect.record:
        break;
      case _PlayEffect.bars:
        _paintBars(canvas, size, center, accent, accentSoft);
        break;
      case _PlayEffect.waves:
        _paintWaves(canvas, size, center, accent);
        break;
    }

    final vignette = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          Colors.transparent,
          Colors.black.withValues(alpha: 0.26),
        ],
        stops: const <double>[0.58, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, vignette);
  }

  void _paintBars(
    Canvas canvas,
    Size size,
    Offset center,
    Color accent,
    Color accentSoft,
  ) {
    final count = (size.width / 14).clamp(24, 52).round();
    final bands = _spectrumBands(spectrum.fft, count);
    final baseline = size.height - 54;
    final available = math.max(20.0, baseline - 26);
    final maxBar = math.min(available, 220.0);
    final barWidth = math.min(6.5, size.width / count * 0.42);
    final shaderPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Color.lerp(accent, Colors.white, 0.42)!,
          accent,
          accentSoft,
        ],
        stops: <double>[0.0, 0.55, 1.0],
      ).createShader(Rect.fromLTWH(0, baseline - maxBar, size.width, maxBar));
    canvas.drawLine(
      Offset(14, baseline),
      Offset(size.width - 14, baseline),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.07)
        ..strokeWidth = 1,
    );
    for (var i = 0; i < count; i++) {
      final band = bands[i];
      final smooth = math.pow(band, 0.88).toDouble();
      final height = (3 + smooth * maxBar).clamp(3.0, maxBar);
      final x = size.width * (i + 0.5) / count;
      final rect = Rect.fromLTRB(
        x - barWidth / 2,
        baseline - height,
        x + barWidth / 2,
        baseline,
      );
      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(barWidth));
      if (smooth > 0.08) {
        final glowRect = Rect.fromLTRB(
          x - barWidth / 2 - 1,
          baseline - height - 1,
          x + barWidth / 2 + 1,
          baseline,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(glowRect, Radius.circular(barWidth + 1)),
          Paint()
            ..color = accent.withValues(alpha: 0.04 + smooth * 0.1),
        );
      }
      canvas.drawRRect(rrect, shaderPaint);
      if (smooth > 0.22) {
        canvas.drawCircle(
          Offset(x, baseline - height),
          barWidth * 0.22,
          Paint()
            ..color = Color.lerp(accent, Colors.white, 0.62)!
                .withValues(alpha: 0.3 + smooth * 0.5),
        );
      }
    }
  }

  void _paintWaves(
    Canvas canvas,
    Size size,
    Offset center,
    Color accent,
  ) {
    final current = spectrum.wave;
    final shaders = _waveGradients.shadersFor(size, palette);
    const lineCount = 7;
    final usableHeight = math.max(80.0, size.height - 60.0);
    final baseline = 18.0 + usableHeight / 2;
    const spacing = 5.0;
    final maxAmp = math.min(usableHeight * 0.16, 86.0);

    canvas.drawLine(
      Offset(14, baseline),
      Offset(size.width - 14, baseline),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.06)
        ..strokeWidth = 1,
    );

    if (!playing || current == null || current.isEmpty) {
      for (var line = 0; line < lineCount; line++) {
        final lineIndex = line - (lineCount - 1) ~/ 2;
        final y = baseline + lineIndex * spacing;
        canvas.drawLine(
          Offset(18, y),
          Offset(size.width - 18, y),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.butt
            ..strokeWidth = lineIndex == 0 ? 2.0 : 1.3
            ..shader = shaders[line],
        );
      }
      return;
    }

    var peak = 0.0;
    for (final sample in current) {
      final magnitude = sample.abs();
      if (magnitude > peak) peak = magnitude;
    }
    final sharedGain = peak > 0.001
        ? (0.85 / peak).clamp(1.0, 30.0)
        : 0.0;
    const historyOffsets = <int>[6, 4, 2, 0, 1, 3, 5];
    const steps = 96;
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt
      ..strokeJoin = StrokeJoin.bevel;
    final glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt
      ..strokeJoin = StrokeJoin.bevel
      ..strokeWidth = 5.5
      ..color = accent.withValues(alpha: 0.08);

    for (var line = 0; line < lineCount; line++) {
      final lineIndex = line - (lineCount - 1) ~/ 2;
      final distance = lineIndex.abs() / 3.0;
      final frameOffset = historyOffsets[line];
      Float32List? older;
      if (waveHistory.isNotEmpty) {
        final index =
            (waveHistoryHead - frameOffset) % waveHistory.length;
        older = waveHistory[index];
      }
      final oldSamples = older;
      final length = current.length;
      final scale = 1.0 - distance * 0.05;
      final verticalOffset = lineIndex * spacing;
      final amplitudeFactor = 1.0 - distance * 0.12;
      final blendOld = 0.25 + distance * 0.25;

      double waveY(int step) {
        final ratio = step / steps;
        final position = ratio * (length - 1) * scale;
        final index = position.floor().clamp(0, length - 1);
        final next = math.min(index + 1, length - 1);
        final fraction = position - index.floor();
        final nowSample =
            current[index] * (1 - fraction) + current[next] * fraction;
        var sample = nowSample;
        if (oldSamples != null && oldSamples.isNotEmpty) {
          final oldIndex = position.floor().clamp(0, oldSamples.length - 1);
          final oldNext = math.min(oldIndex + 1, oldSamples.length - 1);
          final oldSample =
              oldSamples[oldIndex] * (1 - fraction) +
              oldSamples[oldNext] * fraction;
          sample = nowSample * (1 - blendOld) + oldSample * blendOld;
        }
        return baseline +
            verticalOffset +
            (sample * sharedGain).clamp(-1.0, 1.0) *
                maxAmp *
                amplitudeFactor;
      }

      final path = Path();
      var previousX = 0.0;
      var previousY = waveY(0);
      path.moveTo(previousX, previousY);
      for (var step = 1; step < steps; step++) {
        final x = size.width * step / steps;
        final y = waveY(step);
        final midX = (previousX + x) * 0.5;
        final midY = (previousY + y) * 0.5;
        path.quadraticBezierTo(previousX, previousY, midX, midY);
        previousX = x;
        previousY = y;
      }
      final lastX = size.width;
      final lastY = waveY(steps);
      path.quadraticBezierTo(previousX, previousY, lastX, lastY);

      if (lineIndex == 0) {
        canvas.drawPath(path, glowPaint);
      }
      linePaint
        ..strokeWidth = lineIndex == 0 ? 2.2 : (distance > 0.5 ? 1.25 : 1.65)
        ..shader = shaders[line];
      canvas.drawPath(path, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _EffectPainter oldDelegate) {
    return oldDelegate.effect != effect ||
        oldDelegate.spectrum != spectrum ||
        oldDelegate.hasTrack != hasTrack ||
        oldDelegate.playing != playing ||
        oldDelegate.waveHistoryHead != waveHistoryHead;
  }
}
