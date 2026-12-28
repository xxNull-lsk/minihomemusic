import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/track_row.dart';

class _SearchSourceOption {
  const _SearchSourceOption(this.value, this.label);
  final String value;
  final String label;
}

class SearchView extends StatefulWidget {
  const SearchView({super.key, required this.controller});

  final AppController controller;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  late final TextEditingController _queryController;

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

  Future<void> _runSearch() async {
    final query = _queryController.text.trim();
    FocusScope.of(context).unfocus();
    await widget.controller.search(query);
  }

  void _clearSearch() {
    _queryController.clear();
    widget.controller.clearSearch();
    setState(() {});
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

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                18,
                horizontalPadding,
                10,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    padding: EdgeInsets.all(wide ? 18 : 14),
                    decoration: BoxDecoration(
                      color: AppColors.paper,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  const PillBadge(
                                    label: '在线搜歌',
                                    icon: Icons.travel_explore_rounded,
                                    compact: true,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '找到想听的歌，先缓存再播放',
                                    style: pinDisplayStyle(
                                      size: wide ? 22 : 18,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    '支持网易云与已启用的 MusicFree 插件；播放时自动写入本机缓存。',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.muted,
                                      height: 1.45,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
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
                            const SizedBox(width: 10),
                            FilledButton.icon(
                              onPressed: controller.searching
                                  ? null
                                  : _runSearch,
                              icon: controller.searching
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.ink,
                                      ),
                                    )
                                  : const Icon(Icons.search_rounded, size: 19),
                              label: Text(wide ? '搜索' : '搜'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: sources
                              .map(
                                (source) => ChoiceChip(
                                  label: Text(source.label),
                                  selected:
                                      controller.searchSource == source.value,
                                  onSelected: (_) =>
                                      controller.setSearchSource(source.value),
                                ),
                              )
                              .toList(growable: false),
                        ),
                      ],
                    ),
                  ),
                  if (controller.searchWarnings.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    InfoBanner(
                      message:
                          '部分来源搜索失败：${controller.searchWarnings.join('；')}',
                      icon: Icons.warning_amber_rounded,
                      foreground: AppColors.amberDeep,
                      background: AppColors.amberSoft,
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: _buildResults(
                controller: controller,
                results: results,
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
    required bool wide,
    required double horizontalPadding,
  }) {
    if (controller.searching && results.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(),
            SizedBox(height: 14),
            Text(
              '正在搜索在线来源…',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
            ),
          ],
        ),
      );
    }
    if (controller.searchError != null) {
      return Padding(
        padding: EdgeInsets.all(horizontalPadding),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ErrorBanner(
              message: controller.searchError!,
              retryLabel: '重新搜索',
              onRetry: _runSearch,
            ),
          ),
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
                '搜索结果 · ${results.length} 首',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.inkSoft,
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
              Text(
                '点击播放 · 图标下载到服务端',
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.muted.withValues(alpha: 0.85),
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
              color: AppColors.paper,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: <Widget>[
                TrackListHeader(showAlbum: wide, hasDownload: true),
                Expanded(
                  child: ListView.builder(
                    itemCount: results.length,
                    itemBuilder: (context, index) {
                      final track = results[index];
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
                            onTap: () => controller.playTrack(results, index),
                            onDownload: () => _openDownload(track),
                          ),
                          if (index != results.length - 1)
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
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.muted,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                '下载会保存到服务端的音乐目录并加入曲库；本机播放缓存由客户端自动管理，无需手动操作。',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.mutedLight,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                '下载目录（相对音乐目录）',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.inkSoft,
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
                const Row(
                  children: <Widget>[
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Text(
                      '正在读取目录…',
                      style: TextStyle(fontSize: 12, color: AppColors.muted),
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
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.ink,
                  ),
                )
              : const Icon(Icons.download_rounded, size: 18),
          label: Text(_busy ? '正在下载…' : '开始下载'),
        ),
      ],
    );
  }
}
