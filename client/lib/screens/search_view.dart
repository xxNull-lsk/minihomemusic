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
              child: Container(
                padding: EdgeInsets.all(wide ? 14 : 10),
                decoration: BoxDecoration(
                  color: context.appColors.paper,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: context.appColors.line),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _runSearch(),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: '输入歌名、歌手或专辑…',
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 20,
                          ),
                          suffixIcon: _queryController.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清空',
                                  onPressed: _clearSearch,
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                  ),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: wide ? 150 : 104,
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: context.appColors.paperStrong,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: context.appColors.line),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: sources.any(
                                (source) =>
                                    source.value == controller.searchSource,
                              )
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
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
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
                      label: Text(wide ? '搜索' : '搜'),
                    ),
                  ],
                ),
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

  Widget _buildResults({
    required AppController controller,
    required List<Track> results,
    required List<_ResultSourceOption> resultSources,
    required bool wide,
    required double horizontalPadding,
  }) {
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
              Text(
                activeResultSource == 'all'
                    ? '搜索结果 · ${results.length} 首'
                    : '搜索结果 · ${filteredResults.length} / ${results.length} 首',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: context.appColors.inkSoft,
                ),
              ),
              const SizedBox(width: 8),
              if (controller.searching)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              const Spacer(),
              if (completeResultSources.length > 1)
                Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  decoration: BoxDecoration(
                    color: context.appColors.paperStrong,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: context.appColors.line),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: activeResultSource,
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
                          child: Text('全部来源（${results.length}）'),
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
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: EdgeInsets.fromLTRB(
              horizontalPadding,
              0,
              horizontalPadding,
              20,
            ),
            decoration: BoxDecoration(
              color: context.appColors.paper,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: context.appColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: <Widget>[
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
                      final preparing = controller.isPreparingCurrent && active;
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          TrackRow(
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
                          ),
                          if (index != filteredResults.length - 1)
                            const Divider(height: 1, indent: 14, endIndent: 14),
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
              _DetailRow(label: '时长', value: formatDurationLabel(track.duration)),
              if (track.filename.trim().isNotEmpty)
                _DetailRow(label: '文件', value: track.filename),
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
                      style: TextStyle(fontSize: 12, color: context.appColors.muted),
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
