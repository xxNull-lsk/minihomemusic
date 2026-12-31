import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/track_row.dart';

class _SearchSourceOption {
  const _SearchSourceOption(this.value, this.label);
  final String value;
  final String label;
}

class _ResultSourceOption {
  const _ResultSourceOption(this.key, this.label, this.count);
  final String key;
  final String label;
  final int count;
}

class SearchView extends StatefulWidget {
  const SearchView({super.key, required this.controller});

  final AppController controller;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  late final TextEditingController _queryController;
  String _resultSource = 'all';

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(
      text: widget.controller.searchQuery,
    );
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  List<_SearchSourceOption> _sources(AppController controller) {
    final options = <_SearchSourceOption>[
      const _SearchSourceOption('all', '全部来源'),
    ];
    for (final source in controller.onlineSources) {
      final normalized = source.trim();
      if (normalized.isEmpty || normalized == 'all') continue;
      final label = switch (normalized) {
        'netease' => '网易云',
        _ => normalized,
      };
      options.add(_SearchSourceOption(normalized, label));
    }
    if (options.length == 1) {
      options.add(const _SearchSourceOption('netease', '网易云'));
    }
    for (final plugin in controller.plugins) {
      if (!plugin.enabled) continue;
      final name = plugin.name.trim().isNotEmpty
          ? plugin.name.trim()
          : plugin.id;
      options.add(
        _SearchSourceOption(
          'plugin:${plugin.id}',
          name == '网易云' ? '$name（插件）' : name,
        ),
      );
    }
    final seen = <String>{};
    return options
        .where((option) => seen.add(option.value))
        .toList(growable: false);
  }

  String _resultSourceKey(Track track) {
    final pluginId = (track.pluginId ?? '').trim();
    if (pluginId.isNotEmpty) return 'plugin:$pluginId';
    final source = (track.source ?? '').trim();
    if (source.isNotEmpty) return source;
    return 'netease';
  }

  String _resultSourceLabel(AppController controller, Track track) {
    final pluginId = (track.pluginId ?? '').trim();
    if (pluginId.isNotEmpty) {
      for (final plugin in controller.plugins) {
        if (plugin.id == pluginId) {
          final name = plugin.name.trim();
          if (name.isNotEmpty) return name;
        }
      }
    }
    return track.providerLabel;
  }

  List<_ResultSourceOption> _resultSources(
    AppController controller,
    List<Track> results,
  ) {
    final byKey = <String, _ResultSourceOption>{};
    for (final track in results) {
      final key = _resultSourceKey(track);
      final existing = byKey[key];
      if (existing != null) {
        byKey[key] = _ResultSourceOption(
          existing.key,
          existing.label,
          existing.count + 1,
        );
        continue;
      }
      byKey[key] = _ResultSourceOption(
        key,
        _resultSourceLabel(controller, track),
        1,
      );
    }
    return byKey.values.toList(growable: false);
  }

  Future<void> _showTrackDetail(Track track) async {
    await showDialog<void>(
      context: context,
      builder: (context) =>
          _TrackDetailDialog(controller: widget.controller, track: track),
    );
  }

  Future<void> _runSearch() async {
    final query = _queryController.text.trim();
    FocusScope.of(context).unfocus();
    setState(() => _resultSource = 'all');
    await widget.controller.search(query);
  }

  void _clearSearch() {
    _queryController.clear();
    widget.controller.clearSearch();
    setState(() => _resultSource = 'all');
  }

  Future<void> _changeSearchPage(int page) async {
    final controller = widget.controller;
    if (controller.searching || controller.searchPageLoading) return;
    if (page < 1) return;
    setState(() => _resultSource = 'all');
    await controller.goToSearchPage(page);
  }

  Future<void> _openDownload(Track track) async {
    await showDialog<void>(
      context: context,
      builder: (context) =>
          _DownloadDialog(controller: widget.controller, track: track),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final horizontalPadding = wide ? 24.0 : 14.0;
        final sources = _sources(controller);
        final results = controller.searchResults;
        final resultSources = _resultSources(controller, results);
        final glass = context.appColors.isLiquidGlass;
        final panelRadius = BorderRadius.circular(glass ? 20 : 16);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                14,
                horizontalPadding,
                10,
              ),
              child: GlassContainer(
                padding: EdgeInsets.all(wide ? 14 : 10),
                borderRadius: panelRadius,
                child: _buildSearchControls(context, controller, sources, wide),
              ),
            ),
            Expanded(
              child: _buildResults(
                controller: controller,
                results: results,
                resultSources: resultSources,
                wide: wide,
                horizontalPadding: horizontalPadding,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSearchControls(
    BuildContext context,
    AppController controller,
    List<_SearchSourceOption> sources,
    bool wide,
  ) {
    final queryField = TextField(
      controller: _queryController,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _runSearch(),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: '输入歌名、歌手或专辑…',
        prefixIcon: const Icon(Icons.search_rounded, size: 20),
        suffixIcon: _queryController.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清空',
                onPressed: _clearSearch,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
      ),
    );
    final glass = context.appColors.isLiquidGlass;
    final sourcePicker = Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: glass
            ? Colors.white.withValues(alpha: 0.32)
            : context.appColors.paperStrong,
        borderRadius: BorderRadius.circular(glass ? 16 : 12),
        border: Border.all(
          color: glass
              ? Colors.white.withValues(alpha: 0.72)
              : context.appColors.line,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value:
              sources.any((source) => source.value == controller.searchSource)
              ? controller.searchSource
              : 'all',
          isExpanded: true,
          icon: Icon(
            Icons.expand_more_rounded,
            size: 18,
            color: context.appColors.muted,
          ),
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: context.appColors.inkSoft,
          ),
          items: sources
              .map(
                (source) => DropdownMenuItem<String>(
                  value: source.value,
                  child: Text(
                    source.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: controller.searching
              ? null
              : (value) {
                  if (value != null) {
                    setState(() => _resultSource = 'all');
                    controller.setSearchSource(value);
                  }
                },
        ),
      ),
    );
    final searchButton = FilledButton.icon(
      onPressed: controller.searching ? null : _runSearch,
      icon: controller.searching
          ? SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: context.appColors.ink,
              ),
            )
          : const Icon(Icons.search_rounded, size: 19),
      label: const Text('搜索'),
    );
    if (wide) {
      return Row(
        children: <Widget>[
          Expanded(child: queryField),
          const SizedBox(width: 8),
          SizedBox(width: 150, child: sourcePicker),
          const SizedBox(width: 8),
          searchButton,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        queryField,
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(child: sourcePicker),
            const SizedBox(width: 8),
            SizedBox(height: 48, child: searchButton),
          ],
        ),
      ],
    );
  }

  Widget _buildResults({
    required AppController controller,
    required List<Track> results,
    required List<_ResultSourceOption> resultSources,
    required bool wide,
    required double horizontalPadding,
  }) {
    final glass = context.appColors.isLiquidGlass;
    if (controller.searching && results.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(),
            SizedBox(height: 14),
            Text(
              '正在搜索在线来源…',
              style: TextStyle(color: context.appColors.muted, fontSize: 13),
            ),
          ],
        ),
      );
    }
    if (controller.searchQuery.trim().isEmpty && results.isEmpty) {
      return const EmptyState(
        icon: Icons.travel_explore_rounded,
        title: '搜索在线歌曲',
        message: '输入歌名或歌手，从网易云和已启用插件中查找。点击结果后会先写入本机缓存再播放，下次直接命中缓存。',
      );
    }
    if (results.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: '没有找到相关歌曲',
        message: '没有找到与「${controller.searchQuery.trim()}」匹配的结果，试试更换关键词或搜索来源。',
        action: OutlinedButton(
          onPressed: () {
            _queryController.clear();
            _clearSearch();
          },
          child: const Text('清空搜索'),
        ),
      );
    }

    final completeResultSources = resultSources;
    final activeResultSource =
        _resultSource != 'all' &&
            completeResultSources.any((item) => item.key == _resultSource)
        ? _resultSource
        : 'all';
    final filteredResults = activeResultSource == 'all'
        ? results
        : results
              .where((track) => _resultSourceKey(track) == activeResultSource)
              .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            2,
            horizontalPadding,
            8,
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  activeResultSource == 'all'
                      ? '搜索结果 · ${results.length} 首'
                      : '搜索结果 · ${filteredResults.length} / ${results.length} 首',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.appColors.inkSoft,
                  ),
                ),
              ),
              if (controller.searching) ...<Widget>[
                const SizedBox(width: 8),
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
              if (completeResultSources.length > 1) ...<Widget>[
                const SizedBox(width: 8),
                SizedBox(
                  width: wide ? 240 : 172,
                  child: Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: context.appColors.isLiquidGlass
                          ? Colors.white.withValues(alpha: 0.32)
                          : context.appColors.paperStrong,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: context.appColors.isLiquidGlass
                            ? Colors.white.withValues(alpha: 0.72)
                            : context.appColors.line,
                      ),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: activeResultSource,
                        isExpanded: true,
                        icon: Icon(
                          Icons.expand_more_rounded,
                          size: 16,
                          color: context.appColors.muted,
                        ),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: context.appColors.inkSoft,
                        ),
                        items: <DropdownMenuItem<String>>[
                          DropdownMenuItem<String>(
                            value: 'all',
                            child: Text(
                              '全部来源（${results.length}）',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ...completeResultSources.map(
                            (item) => DropdownMenuItem<String>(
                              value: item.key,
                              child: Text(
                                '${item.label}（${item.count}）',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _resultSource = value);
                          }
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: GlassContainer(
            margin: EdgeInsets.fromLTRB(
              horizontalPadding,
              0,
              horizontalPadding,
              20,
            ),
            borderRadius: BorderRadius.circular(glass ? 20 : 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(glass ? 20 : 16),
              child: Column(
                children: <Widget>[
                  if (wide)
                    TrackListHeader(
                      showAlbum: wide,
                      hasDetail: true,
                      hasDownload: true,
                    ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filteredResults.length,
                      itemBuilder: (context, index) {
                        final track = filteredResults[index];
                        final active = controller.player.track?.id == track.id;
                        final preparing =
                            controller.isPreparingCurrent && active;
                        final row = wide
                            ? TrackRow(
                                track: track,
                                index: index,
                                controller: controller,
                                active: active,
                                playing: active && controller.player.playing,
                                preparing: preparing,
                                showAlbum: wide,
                                onTap: () => controller.playTrack(
                                  filteredResults,
                                  index,
                                ),
                                onDetail: () => _showTrackDetail(track),
                                onDownload: () => _openDownload(track),
                              )
                            : _SearchResultTile(
                                track: track,
                                index: index,
                                controller: controller,
                                active: active,
                                playing: active && controller.player.playing,
                                preparing: preparing,
                                onTap: () => controller.playTrack(
                                  filteredResults,
                                  index,
                                ),
                                onDetail: () => _showTrackDetail(track),
                                onDownload: () => _openDownload(track),
                              );
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            row,
                            if (index != filteredResults.length - 1)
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
                  _buildPagination(controller),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPagination(AppController controller) {
    final page = controller.searchPage;
    final pageCount = controller.searchResults.length;
    final total = controller.searchTotal;
    final busy = controller.searching || controller.searchPageLoading;
    final canPrev = !busy && page > 1;
    final canNext = !busy && controller.searchHasMore;
    final info = total > 0
        ? '第 $page 页 · 本页 $pageCount 首 · 共 $total 首'
        : '第 $page 页 · 本页 $pageCount 首';
    final colors = context.appColors;
    final buttonStyle = OutlinedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(0, 34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.line)),
      ),
      child: Row(
        children: <Widget>[
          OutlinedButton.icon(
            onPressed: canPrev ? () => _changeSearchPage(page - 1) : null,
            icon: const Icon(Icons.chevron_left_rounded, size: 18),
            label: const Text('上一页'),
            style: buttonStyle,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  if (controller.searchPageLoading) ...<Widget>[
                    const SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      info,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colors.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          OutlinedButton.icon(
            onPressed: canNext ? () => _changeSearchPage(page + 1) : null,
            icon: const Icon(Icons.chevron_right_rounded, size: 18),
            label: const Text('下一页'),
            style: buttonStyle,
          ),
        ],
      ),
    );
  }
}

class _SearchResultTile extends StatelessWidget {
  const _SearchResultTile({
    required this.track,
    required this.index,
    required this.controller,
    required this.active,
    required this.playing,
    required this.preparing,
    required this.onTap,
    required this.onDetail,
    required this.onDownload,
  });

  final Track track;
  final int index;
  final AppController controller;
  final bool active;
  final bool playing;
  final bool preparing;
  final VoidCallback onTap;
  final VoidCallback onDetail;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final favorite = controller.isFavorite(track);
    final cached = controller.isTrackCached(track);
    final rowColor = active
        ? colors.amber.withValues(alpha: 0.13)
        : Colors.transparent;
    return Material(
      color: rowColor,
      child: InkWell(
        onTap: onTap,
        hoverColor: colors.pine700.withValues(alpha: 0.05),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(
                    width: 24,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Center(child: _leading(context)),
                    ),
                  ),
                  CoverArt(
                    cover: track.cover,
                    seed: '${track.title}${track.artist}',
                    controller: controller,
                    size: 52,
                    radius: 10,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          track.title,
                          softWrap: true,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: active
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: active ? colors.pine700 : colors.ink,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          track.artistLabel,
                          softWrap: true,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colors.muted,
                            height: 1.35,
                          ),
                        ),
                        if (track.album.trim().isNotEmpty) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            '专辑：${track.albumLabel}',
                            softWrap: true,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.muted,
                              height: 1.35,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: colors.amberSoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                track.providerLabel,
                                softWrap: true,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: colors.amberDeep,
                                  height: 1.2,
                                ),
                              ),
                            ),
                            Text(
                              '时长 ${formatDurationLabel(track.duration)}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: colors.muted,
                              ),
                            ),
                            if (preparing)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  const SizedBox(
                                    width: 12,
                                    height: 12,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '准备中',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: colors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            if (cached)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    Icons.offline_pin_rounded,
                                    size: 14,
                                    color: colors.jade,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    '已缓存',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: colors.muted,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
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
                      color: colors.muted,
                    ),
                  ),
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
                      color: colors.muted,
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
                      color: favorite ? colors.clay : colors.muted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _leading(BuildContext context) {
    if (preparing) {
      return const SizedBox(
        width: 15,
        height: 15,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    if (active && playing) {
      return Icon(
        Icons.graphic_eq_rounded,
        size: 19,
        color: context.appColors.amberDeep,
      );
    }
    if (active) {
      return Icon(
        Icons.pause_circle_filled_rounded,
        size: 18,
        color: context.appColors.pine700,
      );
    }
    return Text(
      '${index + 1}',
      style: TextStyle(
        fontSize: 12,
        color: context.appColors.mutedLight,
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      ),
    );
  }
}

class _TrackDetailDialog extends StatelessWidget {
  const _TrackDetailDialog({required this.controller, required this.track});

  final AppController controller;
  final Track track;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('歌曲详情'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  CoverArt(
                    cover: track.cover,
                    seed: '${track.title}${track.artist}',
                    controller: controller,
                    size: 64,
                    radius: 14,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: SelectableText(
                      track.title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: context.appColors.ink,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _DetailRow(label: '歌手', value: track.artistLabel),
              _DetailRow(label: '专辑', value: track.albumLabel),
              _DetailRow(label: '来源', value: track.providerLabel),
              _DetailRow(
                label: '时长',
                value: formatDurationLabel(track.duration),
              ),
              if (track.filename.trim().isNotEmpty)
                _DetailRow(
                  label: '文件',
                  value: hideMediaFileExtension(track.filename),
                ),
            ],
          ),
        ),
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

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 46,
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

class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog({required this.controller, required this.track});

  final AppController controller;
  final Track track;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  final TextEditingController _dirController = TextEditingController(
    text: '在线搜歌',
  );
  List<String> _dirs = const <String>['在线搜歌'];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDirs();
  }

  @override
  void dispose() {
    _dirController.dispose();
    super.dispose();
  }

  Future<void> _loadDirs() async {
    try {
      final response = await widget.controller.api?.downloadDirs();
      if (!mounted) return;
      final defaultDir = response?.defaultDir.isNotEmpty == true
          ? response!.defaultDir
          : '在线搜歌';
      final dirs = <String>[defaultDir, ...?response?.dirs];
      final unique = <String>[];
      for (final dir in dirs) {
        final trimmed = dir.trim();
        if (trimmed.isNotEmpty && !unique.contains(trimmed)) {
          unique.add(trimmed);
        }
      }
      setState(() {
        _dirs = unique;
        _dirController.text = defaultDir;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final dir = _dirController.text.trim();
    if (dir.isEmpty) {
      setState(() => _error = '请选择或输入下载目录');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.downloadTrack(widget.track, dir);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is ApiError ? e.message : e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    return AlertDialog(
      title: const Text('下载到服务端曲库'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                '《${track.title}》 · ${track.artistLabel}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: context.appColors.muted,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '下载会保存到服务端的音乐目录并加入曲库；本机播放缓存由客户端自动管理，无需手动操作。',
                style: TextStyle(
                  fontSize: 12,
                  color: context.appColors.mutedLight,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '下载目录（相对音乐目录）',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: context.appColors.inkSoft,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _dirController,
                enabled: !_busy,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: const InputDecoration(
                  hintText: '例如：在线搜歌',
                  prefixIcon: Icon(Icons.folder_outlined, size: 19),
                ),
              ),
              if (_loading) ...<Widget>[
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Text(
                      '正在读取目录…',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.appColors.muted,
                      ),
                    ),
                  ],
                ),
              ] else ...<Widget>[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _dirs
                      .map(
                        (dir) => ActionChip(
                          label: Text(dir),
                          onPressed: _busy
                              ? null
                              : () {
                                  setState(() {
                                    _dirController.text = dir;
                                    _error = null;
                                  });
                                },
                        ),
                      )
                      .toList(growable: false),
                ),
              ],
              if (_error != null) ...<Widget>[
                const SizedBox(height: 12),
                ErrorBanner(message: _error!),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton.icon(
          onPressed: _busy ? null : _submit,
          icon: _busy
              ? SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.appColors.ink,
                  ),
                )
              : const Icon(Icons.download_rounded, size: 18),
          label: Text(_busy ? '正在下载…' : '开始下载'),
        ),
      ],
    );
  }
}
