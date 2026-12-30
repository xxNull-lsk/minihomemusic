import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/client_log.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Full-screen viewer for the local client diagnostics log.
class ClientLogView extends StatefulWidget {
  const ClientLogView({super.key, required this.log});

  final ClientLogService log;

  @override
  State<ClientLogView> createState() => _ClientLogViewState();
}

class _ClientLogViewState extends State<ClientLogView> {
  final TextEditingController _keywordController = TextEditingController();
  ClientLogLevel? _level;
  ClientLogCategory? _category;
  bool _exporting = false;
  bool _clearing = false;

  @override
  void dispose() {
    _keywordController.dispose();
    super.dispose();
  }

  ClientLogFilter get _filter => ClientLogFilter(
    level: _level,
    category: _category,
    keyword: _keywordController.text,
  );

  void _resetFilters() {
    _keywordController.clear();
    setState(() {
      _level = null;
      _category = null;
    });
  }

  void _showSnack(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyFiltered(ClientLogFilter filter, int shown) async {
    final content = widget.log.buildExportContent(
      format: ClientLogExportFormat.text,
      filter: filter,
    );
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    _showSnack('已复制 $shown 条客户端日志到剪贴板');
  }

  Future<void> _export(
    ClientLogFilter filter,
    ClientLogExportFormat format,
  ) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    ClientLogExportResult? result;
    String? thrown;
    try {
      result = await widget.log.exportToFile(format: format, filter: filter);
    } catch (e) {
      thrown = '$e';
    }
    if (!mounted) return;
    setState(() => _exporting = false);
    if (result == null) {
      _showSnack('导出失败：${thrown ?? '未知错误'}');
      return;
    }
    if (result.cancelled) return;
    if (result.succeeded) {
      _showSnack('已导出客户端日志：${result.savedPath}');
      return;
    }
    final error = result.error ?? '未知错误';
    _showSnack('导出失败：$error');
    await _showExportFallback(
      content: result.content,
      format: format,
      error: error,
    );
  }

  Future<void> _showExportFallback({
    required String content,
    required ClientLogExportFormat format,
    required String error,
  }) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final colors = dialogContext.appColors;
        return AlertDialog(
          title: const Text('导出失败'),
          content: SizedBox(
            width: 560,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  '无法保存为文件：$error。可以将下面的内容复制后，自行保存为 .${format.extension} 文件。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colors.muted,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.4,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.fog,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: colors.line),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        content,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          height: 1.45,
                          color: colors.inkSoft,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: content));
                if (!dialogContext.mounted) return;
                ScaffoldMessenger.maybeOf(
                  dialogContext,
                )?.showSnackBar(const SnackBar(content: Text('已复制到剪贴板')));
              },
              icon: const Icon(Icons.copy_rounded, size: 17),
              label: const Text('复制内容'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _confirmClear() async {
    final count = widget.log.count;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = dialogContext.appColors;
        return AlertDialog(
          title: const Text('清空全部客户端日志？'),
          content: Text(
            '将删除这台设备上保存的全部客户端日志（共 $count 条），包括已写入的日志文件，此操作无法撤销。',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.clay,
                foregroundColor: readableOnColor(colors.clay),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('清空日志'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      await widget.log.clear();
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
    if (!mounted) return;
    _showSnack('已清空客户端日志');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appColors.fog,
      appBar: AppBar(
        title: const Text('客户端日志'),
        backgroundColor: context.appColors.paper,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: widget.log,
          builder: (context, _) {
            final log = widget.log;
            final filter = _filter;
            final entries = log
                .filtered(filter)
                .reversed
                .toList(growable: false);
            var debugCount = 0;
            var infoCount = 0;
            for (final entry in log.entries) {
              if (entry.level == ClientLogLevel.debug) {
                debugCount += 1;
              } else if (entry.level == ClientLogLevel.info) {
                infoCount += 1;
              }
            }
            return LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final horizontal = width >= 840
                    ? ((width - 1120) / 2).clamp(24.0, double.infinity)
                    : 12.0;
                return CustomScrollView(
                  slivers: <Widget>[
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _buildSummaryCard(
                              log: log,
                              shown: entries.length,
                              debugCount: debugCount,
                              infoCount: infoCount,
                            ),
                            const SizedBox(height: 10),
                            _buildFilterPanel(filter),
                            const SizedBox(height: 10),
                            _buildActions(log, filter, entries.length),
                          ],
                        ),
                      ),
                    ),
                    if (entries.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: EmptyState(
                          icon: filter.isActive
                              ? Icons.filter_alt_off_rounded
                              : Icons.receipt_long_outlined,
                          title: filter.isActive ? '没有符合条件的日志' : '暂无客户端日志',
                          message: filter.isActive
                              ? '当前筛选条件下没有匹配的日志，可以尝试放宽条件或重置筛选。'
                              : '连接、播放、缓存、后台播放等操作产生的日志会显示在这里，便于排查和反馈问题。',
                          compact: true,
                          action: filter.isActive
                              ? OutlinedButton.icon(
                                  onPressed: _resetFilters,
                                  icon: const Icon(Icons.restart_alt_rounded, size: 17),
                                  label: const Text('重置筛选'),
                                )
                              : null,
                        ),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          horizontal,
                          10,
                          horizontal,
                          24,
                        ),
                        sliver: SliverList.separated(
                          itemCount: entries.length,
                          separatorBuilder: (context, index) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, index) => _ClientLogTile(
                            key: ValueKey<int>(entries[index].seq),
                            entry: entries[index],
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildSummaryCard({
    required ClientLogService log,
    required int shown,
    required int debugCount,
    required int infoCount,
  }) {
    final colors = context.appColors;
    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              PillBadge(
                label: '显示 $shown / 共 ${log.count} 条',
                icon: Icons.receipt_long_rounded,
              ),
              PillBadge(
                label: '错误 ${log.errorCount}',
                foreground: colors.clay,
                background: colors.claySoft,
              ),
              PillBadge(
                label: '警告 ${log.warningCount}',
                foreground: colors.amberDeep,
                background: colors.amberSoft,
              ),
              PillBadge(
                label: '信息 $infoCount',
                foreground: colors.pine700,
                background: colors.jadeSoft,
              ),
              PillBadge(
                label: '调试 $debugCount',
                foreground: colors.muted,
                background: colors.fogDeep,
              ),
            ],
          ),
          if (log.writeError != null) ...<Widget>[
            const SizedBox(height: 12),
            ErrorBanner(message: log.writeError!),
          ],
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.folder_outlined,
                  size: 15,
                  color: colors.mutedLight,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SelectableText(
                  log.directoryPath.isNotEmpty
                      ? '日志目录：${log.directoryPath}'
                      : '日志当前仅保存在内存中，尚未初始化持久化目录。',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colors.mutedLight,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFilterPanel(ClientLogFilter filter) {
    final colors = context.appColors;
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
          TextField(
            controller: _keywordController,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: '搜索消息、分类或字段内容…',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 38,
                minHeight: 38,
              ),
              suffixIcon: _keywordController.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空关键词',
                      onPressed: () {
                        _keywordController.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.close_rounded, size: 16),
                    ),
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey<String>(
              'client-log-category-${_category?.wireName ?? 'all'}',
            ),
            initialValue: _category?.wireName ?? '',
            isExpanded: true,
            decoration: const InputDecoration(labelText: '日志分类'),
            items: <DropdownMenuItem<String>>[
              const DropdownMenuItem<String>(
                value: '',
                child: Text('全部分类'),
              ),
              for (final category in ClientLogCategory.values)
                DropdownMenuItem<String>(
                  value: category.wireName,
                  child: Text(category.label),
                ),
            ],
            onChanged: (value) {
              setState(() {
                _category = value == null || value.isEmpty
                    ? null
                    : ClientLogCategory.parse(value);
              });
            },
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              ChoiceChip(
                label: const Text('全部'),
                selected: _level == null,
                onSelected: (_) => setState(() => _level = null),
              ),
              for (final level in ClientLogLevel.values)
                ChoiceChip(
                  label: Text(level.label),
                  selected: _level == level,
                  onSelected: (_) => setState(() => _level = level),
                ),
              if (filter.isActive)
                TextButton.icon(
                  onPressed: _resetFilters,
                  icon: const Icon(Icons.restart_alt_rounded, size: 16),
                  label: const Text('重置'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActions(
    ClientLogService log,
    ClientLogFilter filter,
    int shown,
  ) {
    final colors = context.appColors;
    final busy = _exporting || _clearing;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        FilledButton.icon(
          onPressed: shown == 0 || busy
              ? null
              : () => _export(filter, ClientLogExportFormat.text),
          icon: _exporting
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.file_download_outlined, size: 17),
          label: Text(_exporting ? '导出中…' : '导出 TXT'),
        ),
        OutlinedButton.icon(
          onPressed: shown == 0 || busy
              ? null
              : () => _export(filter, ClientLogExportFormat.json),
          icon: const Icon(Icons.data_object_rounded, size: 17),
          label: const Text('导出 JSON'),
        ),
        OutlinedButton.icon(
          onPressed: shown == 0 || busy ? null : () => _copyFiltered(filter, shown),
          icon: const Icon(Icons.copy_all_rounded, size: 17),
          label: const Text('复制文本'),
        ),
        OutlinedButton.icon(
          onPressed: log.count == 0 || busy ? null : _confirmClear,
          style: OutlinedButton.styleFrom(
            foregroundColor: colors.clay,
            side: BorderSide(
              color: colors.clay.withValues(
                alpha: log.count == 0 ? 0.15 : 0.35,
              ),
            ),
          ),
          icon: _clearing
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_sweep_outlined, size: 18),
          label: Text(_clearing ? '正在清空…' : '清空日志'),
        ),
      ],
    );
  }
}

class _ClientLogTile extends StatefulWidget {
  const _ClientLogTile({super.key, required this.entry});

  final ClientLogEntry entry;

  @override
  State<_ClientLogTile> createState() => _ClientLogTileState();
}

class _ClientLogTileState extends State<_ClientLogTile> {
  bool _expanded = false;

  Future<void> _copyEntry() async {
    await Clipboard.setData(ClipboardData(text: widget.entry.toTextLine()));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('已复制该条日志')));
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final colors = context.appColors;
    final fields = entry.fields;
    final hasFields = fields != null && fields.isNotEmpty;
    final (Color levelFg, Color levelBg) = _levelColors(context, entry.level);
    final jsonText = hasFields
        ? const JsonEncoder.withIndent('  ').convert(fields)
        : '';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 4, 10),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(
                        entry.formattedTime,
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.muted,
                          fontFamily: 'monospace',
                        ),
                      ),
                      PillBadge(
                        label: entry.level.label,
                        foreground: levelFg,
                        background: levelBg,
                        compact: true,
                      ),
                      PillBadge(
                        label: entry.category.label,
                        foreground: colors.muted,
                        background: colors.fogDeep,
                        compact: true,
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                onPressed: _copyEntry,
                tooltip: '复制这条日志',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(width: 32, height: 32),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.copy_rounded,
                  size: 15,
                  color: colors.muted,
                ),
              ),
              if (hasFields)
                IconButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  tooltip: _expanded ? '收起字段' : '查看字段',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: colors.muted,
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SelectableText(
              entry.message.isEmpty ? '（无消息内容）' : entry.message,
              style: TextStyle(
                fontSize: 13,
                color: colors.ink,
                height: 1.45,
              ),
            ),
          ),
          if (hasFields && _expanded) ...<Widget>[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colors.fog,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.line),
                ),
                child: SelectableText(
                  jsonText,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    height: 1.45,
                    color: colors.inkSoft,
                  ),
                ),
              ),
            ),
          ] else if (hasFields) ...<Widget>[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _expanded = true),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  minimumSize: const Size(0, 26),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('查看字段 JSON', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

(Color, Color) _levelColors(BuildContext context, ClientLogLevel level) {
  final colors = context.appColors;
  switch (level) {
    case ClientLogLevel.debug:
      return (colors.muted, colors.fogDeep);
    case ClientLogLevel.info:
      return (colors.pine700, colors.jadeSoft);
    case ClientLogLevel.warn:
      return (colors.amberDeep, colors.amberSoft);
    case ClientLogLevel.error:
      return (colors.clay, colors.claySoft);
  }
}
