import 'dart:convert';

import 'package:flutter/material.dart';

import '../../models/admin_models.dart';
import '../../state/admin_common.dart';
import '../../state/admin_logs_controller.dart';
import '../../state/app_controller.dart';
import '../../theme.dart';
import '../../utils/format.dart';
import '../../widgets/common.dart';
import 'admin_widgets.dart';

enum _LogsView { audit, archives }

class AdminLogsTab extends StatefulWidget {
  const AdminLogsTab({super.key, required this.app, required this.controller});

  final AppController app;
  final AdminLogsController controller;

  @override
  State<AdminLogsTab> createState() => _AdminLogsTabState();
}

class _AdminLogsTabState extends State<AdminLogsTab> {
  _LogsView _view = _LogsView.audit;
  String? _actionError;

  late bool _archiveEnabled;
  late final TextEditingController _intervalController;
  bool _archiveSettingsDirty = false;
  String? _archiveSettingsError;

  @override
  void initState() {
    super.initState();
    _archiveEnabled = widget.app.settings.logArchiveEnabled;
    _intervalController = TextEditingController(
      text: '${widget.app.settings.logArchiveIntervalDays}',
    );
    widget.app.addListener(_syncArchiveSettings);
  }

  @override
  void dispose() {
    widget.app.removeListener(_syncArchiveSettings);
    _intervalController.dispose();
    super.dispose();
  }

  void _syncArchiveSettings() {
    if (!mounted || _archiveSettingsDirty) return;
    final settings = widget.app.settings;
    final nextEnabled = settings.logArchiveEnabled;
    final nextInterval = '${settings.logArchiveIntervalDays}';
    if (_archiveEnabled != nextEnabled ||
        _intervalController.text != nextInterval) {
      setState(() {
        _archiveEnabled = nextEnabled;
        _intervalController.text = nextInterval;
      });
    }
  }

  Future<void> _guard(Future<void> Function() action, String fallback) async {
    if (mounted) setState(() => _actionError = null);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      setState(() => _actionError = adminErrorMessage(e, fallback));
    }
  }

  Future<void> _exportAudit(String format) async {
    await _guard(() async {
      final text = await widget.controller.exportAudit(format);
      if (!mounted) return;
      await showAdminTextDialog(
        context,
        title: '导出审计日志（${format.toUpperCase()}）',
        subtitle: '已导出当前筛选条件下的全部日志。可点击“复制内容”保存为 .$format 文件。',
        text: text,
      );
    }, '导出审计日志失败');
  }

  Future<void> _viewRawLogs() async {
    await _guard(() async {
      final content = await widget.controller.fetchRawLog(action: 'view');
      if (!mounted) return;
      await showAdminTextDialog(
        context,
        title: '原始诊断日志',
        subtitle: '来自服务端内存日志缓冲的诊断日志，敏感信息已脱敏；链接生成后 15 分钟内有效。',
        text: content.text,
      );
    }, '读取原始诊断日志失败');
  }

  Future<void> _copyRawDownloadLink() async {
    await _guard(() async {
      final link = await widget.controller.createRawLogLink('download');
      final url = widget.controller.absoluteUrlFor(link);
      if (!mounted) return;
      await copyTextWithToast(
        context,
        url,
        message: '原始日志下载链接已复制（15 分钟内有效），可在浏览器中打开下载',
      );
    }, '生成原始日志下载链接失败');
  }

  Future<void> _downloadArchive(String archiveId, String format) async {
    await _guard(() async {
      final text = await widget.controller.downloadArchive(
        archiveId,
        format: format,
      );
      if (!mounted) return;
      await showAdminTextDialog(
        context,
        title: '归档日志下载（${format.toUpperCase()}）',
        subtitle: '归档：$archiveId。点击“复制内容”即可保存为 .$format 文件。',
        text: text,
      );
    }, '下载归档日志失败');
  }

  Future<void> _createArchive() async {
    final confirmed = await showAdminConfirmDialog(
      context,
      title: '归档当前系统日志？',
      message: '归档会把当前全部审计日志保存为一个归档文件，并清空当前日志列表。归档后仍可在下方归档列表中查询和下载。',
      confirmLabel: '归档当前日志',
    );
    if (!confirmed) return;
    await _guard(() async => widget.controller.createArchive(), '归档系统日志失败');
  }

  Future<void> _saveArchiveSettings() async {
    final days = int.tryParse(_intervalController.text.trim());
    if (_archiveEnabled && (days == null || days < 1 || days > 365)) {
      setState(() => _archiveSettingsError = '归档周期需为 1-365 的整数天');
      return;
    }
    setState(() {
      _archiveSettingsError = null;
      _actionError = null;
    });
    try {
      await widget.controller.saveArchiveSettings(
        enabled: _archiveEnabled,
        intervalDays: days ?? 7,
      );
      if (!mounted) return;
      setState(() {
        _archiveSettingsDirty = false;
        _archiveSettingsError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _archiveSettingsError = adminErrorMessage(e, '保存归档设置失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        return SingleChildScrollView(
          padding: const EdgeInsets.only(top: 2, bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildHeaderCard(controller),
              const SizedBox(height: 14),
              if (_view == _LogsView.audit)
                ..._buildAuditView(controller)
              else
                ..._buildArchivesView(controller),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeaderCard(AdminLogsController controller) {
    return SectionCard(
      title: '系统日志',
      subtitle: '记录登录、播放、语音指令、设置修改、插件操作与系统维护。支持条件筛选、分页、导出归档和查看原始诊断日志。',
      trailing: AdminStatusPill(
        label: '审计日志 ${controller.total} 条',
        tone: AdminTone.neutral,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AdminPillTabs<_LogsView>(
            items: const <AdminTabItem<_LogsView>>[
              AdminTabItem<_LogsView>(value: _LogsView.audit, label: '审计日志'),
              AdminTabItem<_LogsView>(value: _LogsView.archives, label: '归档日志'),
            ],
            value: _view,
            onChanged: (view) {
              if (_view == view) return;
              setState(() {
                _view = view;
                _actionError = null;
              });
              if (view == _LogsView.archives) {
                controller.loadArchives();
              }
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              AdminStatusPill(label: '归档 ${controller.archives.length} 个'),
              AdminStatusPill(
                label: widget.app.settings.logArchiveEnabled
                    ? '定时归档：每 ${widget.app.settings.logArchiveIntervalDays} 天'
                    : '定时归档：已关闭',
                tone: widget.app.settings.logArchiveEnabled
                    ? AdminTone.success
                    : AdminTone.neutral,
              ),
            ],
          ),
          if (controller.error != null && _view == _LogsView.audit) ...<Widget>[
            const SizedBox(height: 12),
            ErrorBanner(
              message: controller.error!,
              onRetry: controller.refreshAudit,
            ),
          ],
          if (_actionError != null) ...<Widget>[
            const SizedBox(height: 12),
            AdminFieldErrorText(_actionError!),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildAuditView(AdminLogsController controller) {
    final entries = controller.entries;
    return <Widget>[
      SectionCard(
        title: '筛选条件',
        child: _AuditFilterPanel(
          key: const ValueKey<String>('audit-filter-panel'),
          query: controller.query,
          onTypeChanged: controller.setType,
          onStatusChanged: controller.setStatus,
          onDateRangeChanged: (from, to) =>
              controller.setDateRange(from: from, to: to),
          onKeywordChanged: controller.setKeyword,
          onReset: controller.resetFilters,
        ),
      ),
      const SizedBox(height: 14),
      SectionCard(
        title: '审计日志列表',
        subtitle: controller.total == 0
            ? '共 0 条记录'
            : '共 ${controller.total} 条 · 当前显示第 ${controller.query.offset + 1}-${controller.query.offset + entries.length} 条',
        trailing: IconButton(
          onPressed: controller.loading ? null : controller.refreshAudit,
          tooltip: '刷新审计日志',
          icon: controller.loading
              ? const SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded, size: 20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: controller.isBusy('export:csv')
                      ? null
                      : () => _exportAudit('csv'),
                  icon: controller.isBusy('export:csv')
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.table_chart_outlined, size: 16),
                  label: const Text('导出 CSV'),
                ),
                OutlinedButton.icon(
                  onPressed: controller.isBusy('export:json')
                      ? null
                      : () => _exportAudit('json'),
                  icon: controller.isBusy('export:json')
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.data_object_rounded, size: 16),
                  label: const Text('导出 JSON'),
                ),
                OutlinedButton.icon(
                  onPressed: controller.isBusy('raw:view')
                      ? null
                      : _viewRawLogs,
                  icon: controller.isBusy('raw:view')
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.terminal_rounded, size: 16),
                  label: const Text('查看原始日志'),
                ),
                OutlinedButton.icon(
                  onPressed: controller.isBusy('rawlink:download')
                      ? null
                      : _copyRawDownloadLink,
                  icon: controller.isBusy('rawlink:download')
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.link_rounded, size: 16),
                  label: const Text('复制原始日志下载链接'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const AdminInfoNote(
              message: '导出内容包含当前筛选条件下的全部匹配日志；原始诊断日志与审计日志分开保存，原始日志链接 15 分钟内有效。',
            ),
            const SizedBox(height: 14),
            if (controller.loading && entries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (entries.isEmpty)
              AdminEmptyHint(
                message: controller.query.hasFilters
                    ? '当前筛选条件下没有匹配的日志，可以尝试放宽筛选或重置条件。'
                    : '暂时没有审计日志。登录、播放、语音、插件或系统操作发生后会显示在这里。',
                icon: Icons.inbox_outlined,
              )
            else
              for (var i = 0; i < entries.length; i++) ...<Widget>[
                _AuditEntryCard(entry: entries[i]),
                if (i != entries.length - 1) const SizedBox(height: 8),
              ],
            if (controller.hasPreviousPage ||
                controller.hasNextPage) ...<Widget>[
              const SizedBox(height: 12),
              _PaginationBar(
                hasPrevious: controller.hasPreviousPage,
                hasNext: controller.hasNextPage,
                onPrevious: controller.previousPage,
                onNext: controller.nextPage,
                label:
                    '第 ${controller.query.offset + 1}-${controller.query.offset + entries.length} 条 / 共 ${controller.total} 条',
              ),
            ],
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildArchivesView(AdminLogsController controller) {
    final archives = controller.archives;
    final selectedId = controller.selectedArchiveId;
    return <Widget>[
      SectionCard(
        title: '日志归档',
        subtitle: '把当前审计日志归档保存并从当前列表清空；归档可继续按条件查询和下载为 JSONL / CSV / JSON。',
        trailing: IconButton(
          onPressed: controller.archivesLoading
              ? null
              : controller.loadArchives,
          tooltip: '刷新归档列表',
          icon: controller.archivesLoading
              ? const SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded, size: 20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: controller.isBusy('createArchive')
                      ? null
                      : _createArchive,
                  icon: controller.isBusy('createArchive')
                      ? SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: context.appColors.ink,
                          ),
                        )
                      : const Icon(Icons.archive_outlined, size: 17),
                  label: Text(
                    controller.isBusy('createArchive') ? '正在归档…' : '归档当前日志',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => controller.selectArchive(''),
                  icon: const Icon(Icons.search_rounded, size: 16),
                  label: const Text('查询全部归档'),
                ),
              ],
            ),
            if (controller.archivesError != null) ...<Widget>[
              const SizedBox(height: 12),
              ErrorBanner(
                message: controller.archivesError!,
                onRetry: controller.loadArchives,
              ),
            ],
            const SizedBox(height: 12),
            if (controller.archivesLoading && archives.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 26),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (archives.isEmpty)
              const AdminEmptyHint(
                message: '还没有归档日志。点击“归档当前日志”可以把当前审计记录保存为一个归档文件。',
                icon: Icons.inventory_2_outlined,
              )
            else
              for (var i = 0; i < archives.length; i++) ...<Widget>[
                _ArchiveCard(
                  archive: archives[i],
                  selected: selectedId == archives[i].id,
                  controller: controller,
                  onView: () => controller.selectArchive(archives[i].id),
                  onDownload: (format) =>
                      _downloadArchive(archives[i].id, format),
                ),
                if (i != archives.length - 1) const SizedBox(height: 8),
              ],
          ],
        ),
      ),
      if (controller.archiveQueryActive) ...<Widget>[
        const SizedBox(height: 14),
        SectionCard(
          title: selectedId == null || selectedId.isEmpty
              ? '全部归档查询'
              : '归档查询：$selectedId',
          subtitle: controller.archiveTotal == 0
              ? '共 0 条归档记录'
              : '共 ${controller.archiveTotal} 条 · 当前显示第 ${controller.archiveQuery.offset + 1}-${controller.archiveQuery.offset + controller.archiveEntries.length} 条',
          trailing: TextButton(
            onPressed: () => controller.selectArchive(null),
            child: const Text('关闭'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _AuditFilterPanel(
                key: const ValueKey<String>('archive-filter-panel'),
                query: controller.archiveQuery,
                onTypeChanged: controller.setArchiveType,
                onStatusChanged: controller.setArchiveStatus,
                onDateRangeChanged: (from, to) =>
                    controller.setArchiveDateRange(from: from, to: to),
                onKeywordChanged: controller.setArchiveKeyword,
                onReset: controller.resetArchiveFilters,
              ),
              const SizedBox(height: 12),
              if (controller.archiveError != null)
                ErrorBanner(
                  message: controller.archiveError!,
                  onRetry: controller.loadArchiveLogs,
                )
              else if (controller.archiveLoading &&
                  controller.archiveEntries.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 26),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (controller.archiveEntries.isEmpty)
                const AdminEmptyHint(
                  message: '该归档中没有符合条件的日志。',
                  icon: Icons.inbox_outlined,
                )
              else
                for (
                  var i = 0;
                  i < controller.archiveEntries.length;
                  i++
                ) ...<Widget>[
                  _AuditEntryCard(entry: controller.archiveEntries[i]),
                  if (i != controller.archiveEntries.length - 1)
                    const SizedBox(height: 8),
                ],
              if (controller.archiveHasPreviousPage ||
                  controller.archiveHasNextPage) ...<Widget>[
                const SizedBox(height: 12),
                _PaginationBar(
                  hasPrevious: controller.archiveHasPreviousPage,
                  hasNext: controller.archiveHasNextPage,
                  onPrevious: controller.previousArchivePage,
                  onNext: controller.nextArchivePage,
                  label:
                      '第 ${controller.archiveQuery.offset + 1}-${controller.archiveQuery.offset + controller.archiveEntries.length} 条 / 共 ${controller.archiveTotal} 条',
                ),
              ],
            ],
          ),
        ),
      ],
      const SizedBox(height: 14),
      _buildArchiveSettingsCard(controller),
    ];
  }

  Widget _buildArchiveSettingsCard(AdminLogsController controller) {
    final lastRun = widget.app.settings.logArchiveLastRun;
    final busy = controller.isBusy('archiveSettings');
    return SectionCard(
      title: '定时归档设置',
      subtitle: '按固定周期自动把当前审计日志归档，避免当前日志无限增长。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AdminToggleField(
            title: '启用定时归档',
            subtitle: lastRun.trim().isEmpty
                ? '尚未归档过；开启后会从当前时间开始计时。'
                : '上次归档时间：${formatDateTime(lastRun)}',
            value: _archiveEnabled,
            onChanged: busy
                ? null
                : (value) => setState(() {
                    _archiveEnabled = value;
                    _archiveSettingsDirty = true;
                    _archiveSettingsError = null;
                  }),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: <Widget>[
              SizedBox(
                width: 170,
                child: AdminField(
                  label: '归档周期（天）',
                  child: TextField(
                    controller: _intervalController,
                    enabled: _archiveEnabled && !busy,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {
                      _archiveSettingsDirty = true;
                      _archiveSettingsError = null;
                    }),
                    decoration: const InputDecoration(
                      hintText: '1-365',
                      suffixText: '天',
                    ),
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: busy ? null : _saveArchiveSettings,
                icon: busy
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.appColors.ink,
                        ),
                      )
                    : const Icon(Icons.save_outlined, size: 16),
                label: Text(busy ? '保存中…' : '保存归档设置'),
              ),
            ],
          ),
          if (_archiveSettingsError != null)
            AdminFieldErrorText(_archiveSettingsError!),
          const SizedBox(height: 10),
          AdminHintText(
            _archiveEnabled
                ? '每 ${_intervalController.text.trim().isEmpty ? 'N' : _intervalController.text.trim()} 天自动归档一次；开启或修改后保存生效。'
                : '定时归档已关闭，仍可手动点击“归档当前日志”。',
          ),
        ],
      ),
    );
  }
}

class _AuditFilterPanel extends StatefulWidget {
  const _AuditFilterPanel({
    super.key,
    required this.query,
    required this.onTypeChanged,
    required this.onStatusChanged,
    required this.onDateRangeChanged,
    required this.onKeywordChanged,
    required this.onReset,
  });

  final AuditLogQuery query;
  final ValueChanged<String> onTypeChanged;
  final ValueChanged<String> onStatusChanged;
  final void Function(String? from, String? to) onDateRangeChanged;
  final ValueChanged<String> onKeywordChanged;
  final VoidCallback onReset;

  @override
  State<_AuditFilterPanel> createState() => _AuditFilterPanelState();
}

class _AuditFilterPanelState extends State<_AuditFilterPanel> {
  late final TextEditingController _keywordController;
  final FocusNode _keywordFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _keywordController = TextEditingController(text: widget.query.q);
  }

  @override
  void didUpdateWidget(covariant _AuditFilterPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_keywordFocus.hasFocus &&
        widget.query.q != _keywordController.text &&
        (widget.query.q.isEmpty || oldWidget.query.q != widget.query.q)) {
      _keywordController.text = widget.query.q;
    }
  }

  @override
  void dispose() {
    _keywordController.dispose();
    _keywordFocus.dispose();
    super.dispose();
  }

  DateTime? _parseDate(String value) {
    if (value.trim().isEmpty) return null;
    return DateTime.tryParse(value.trim());
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final q = widget.query;
    final initial = _parseDate(isFrom ? q.from : q.to) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: isFrom ? '选择开始日期' : '选择结束日期',
    );
    if (picked == null) return;
    final text =
        '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    if (isFrom) {
      widget.onDateRangeChanged(text, q.to);
    } else {
      widget.onDateRangeChanged(q.from, text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.query;
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: <Widget>[
        SizedBox(
          width: 164,
          child: AdminField(
            label: '类型',
            child: DropdownButtonFormField<String>(
              key: ValueKey<String>('audit-type-${q.type}'),
              initialValue: q.type,
              isExpanded: true,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem(value: '', child: Text('全部类型')),
                DropdownMenuItem(value: 'auth', child: Text('登录 / 账号')),
                DropdownMenuItem(value: 'playback', child: Text('音乐播放')),
                DropdownMenuItem(value: 'voice', child: Text('语音指令')),
                DropdownMenuItem(value: 'settings', child: Text('系统设置')),
                DropdownMenuItem(value: 'plugin', child: Text('插件管理')),
                DropdownMenuItem(value: 'system', child: Text('系统操作')),
              ],
              onChanged: (value) => widget.onTypeChanged(value ?? ''),
            ),
          ),
        ),
        SizedBox(
          width: 150,
          child: AdminField(
            label: '状态',
            child: DropdownButtonFormField<String>(
              key: ValueKey<String>('audit-status-${q.status}'),
              initialValue: q.status,
              isExpanded: true,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem(value: '', child: Text('全部状态')),
                DropdownMenuItem(value: 'success', child: Text('成功')),
                DropdownMenuItem(value: 'failure', child: Text('失败')),
                DropdownMenuItem(value: 'info', child: Text('提示')),
                DropdownMenuItem(value: 'unmatched', child: Text('未匹配')),
              ],
              onChanged: (value) => widget.onStatusChanged(value ?? ''),
            ),
          ),
        ),
        SizedBox(
          width: 176,
          child: AdminField(
            label: '开始日期',
            child: OutlinedButton.icon(
              onPressed: () => _pickDate(isFrom: true),
              icon: const Icon(Icons.event_rounded, size: 15),
              label: Text(q.from.isEmpty ? '不限' : q.from),
            ),
          ),
        ),
        SizedBox(
          width: 176,
          child: AdminField(
            label: '结束日期',
            child: OutlinedButton.icon(
              onPressed: () => _pickDate(isFrom: false),
              icon: const Icon(Icons.event_available_rounded, size: 15),
              label: Text(q.to.isEmpty ? '不限' : q.to),
            ),
          ),
        ),
        if (q.from.isNotEmpty || q.to.isNotEmpty)
          TextButton(
            onPressed: () => widget.onDateRangeChanged('', ''),
            child: const Text('清除日期'),
          ),
        SizedBox(
          width: 240,
          child: AdminField(
            label: '关键字',
            child: TextField(
              controller: _keywordController,
              focusNode: _keywordFocus,
              onChanged: (value) {
                widget.onKeywordChanged(value);
                setState(() {});
              },
              decoration: InputDecoration(
                hintText: '搜索消息 / 动作 / IP…',
                isDense: true,
                suffixIcon: _keywordController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空关键词',
                        onPressed: () {
                          _keywordController.clear();
                          widget.onKeywordChanged('');
                          setState(() {});
                        },
                        icon: const Icon(Icons.close_rounded, size: 16),
                      ),
              ),
            ),
          ),
        ),
        TextButton(
          onPressed: () {
            _keywordController.clear();
            widget.onReset();
          },
          child: const Text('重置'),
        ),
      ],
    );
  }
}

class _AuditEntryCard extends StatefulWidget {
  const _AuditEntryCard({required this.entry});

  final AuditLogEntry entry;

  @override
  State<_AuditEntryCard> createState() => _AuditEntryCardState();
}

class _AuditEntryCardState extends State<_AuditEntryCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final tone = switch (entry.status) {
      'success' => AdminTone.success,
      'failure' => AdminTone.error,
      'info' => AdminTone.warning,
      _ => AdminTone.neutral,
    };
    final metaText = entry.meta == null
        ? ''
        : const JsonEncoder.withIndent('  ').convert(entry.meta);
    return AdminNestedPanel(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      radius: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      formatDateTime(entry.time),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.appColors.muted,
                      ),
                    ),
                    AdminStatusPill(label: entry.typeLabel),
                    AdminStatusPill(label: entry.statusLabel, tone: tone),
                    if (entry.archiveId.isNotEmpty)
                      AdminStatusPill(label: '归档 ${entry.archiveId}'),
                  ],
                ),
              ),
              if (entry.meta != null && entry.meta!.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(_expanded ? '收起详情' : '查看详情'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            entry.message.isEmpty ? '（无消息内容）' : entry.message,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: context.appColors.ink,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 10,
            runSpacing: 3,
            children: <Widget>[
              if (entry.action.isNotEmpty)
                Text(
                  '动作：${entry.action}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.appColors.muted,
                  ),
                ),
              if (entry.actor.isNotEmpty)
                Text(
                  '操作者：${entry.actor}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.appColors.muted,
                  ),
                ),
              if (entry.ip.isNotEmpty)
                Text(
                  'IP：${entry.ip}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.appColors.muted,
                  ),
                ),
            ],
          ),
          if (_expanded && metaText.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: context.appColors.fog,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: context.appColors.line),
              ),
              child: SelectableText(
                metaText,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                  color: context.appColors.inkSoft,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ArchiveCard extends StatelessWidget {
  const _ArchiveCard({
    required this.archive,
    required this.selected,
    required this.controller,
    required this.onView,
    required this.onDownload,
  });

  final AuditArchiveInfo archive;
  final bool selected;
  final AdminLogsController controller;
  final VoidCallback onView;
  final ValueChanged<String> onDownload;

  @override
  Widget build(BuildContext context) {
    final jsonlBusy = controller.isBusy('archiveDownload:${archive.id}:jsonl');
    final csvBusy = controller.isBusy('archiveDownload:${archive.id}:csv');
    final jsonBusy = controller.isBusy('archiveDownload:${archive.id}:json');
    final anyBusy = jsonlBusy || csvBusy || jsonBusy;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: selected ? context.appColors.jadeSoft : context.appColors.paperStrong,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected ? context.appColors.pine600 : context.appColors.line,
        ),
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
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          archive.fileName.isNotEmpty
                              ? archive.fileName
                              : archive.id,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: context.appColors.ink,
                          ),
                        ),
                        AdminStatusPill(label: archive.triggerLabel),
                        if (selected)
                          const AdminStatusPill(
                            label: '当前查询',
                            tone: AdminTone.success,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${archive.entryCount} 条 · ${formatBytes(archive.sizeBytes)} · 归档于 ${formatDateTime(archive.createdAt)}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.appColors.muted,
                        height: 1.4,
                      ),
                    ),
                    if (archive.firstEntryAt.isNotEmpty ||
                        archive.lastEntryAt.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        '记录范围：${formatDateTime(archive.firstEntryAt)} ～ ${formatDateTime(archive.lastEntryAt)}',
                        style: TextStyle(
                          fontSize: 11,
                          color: context.appColors.mutedLight,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: onView,
                icon: const Icon(Icons.search_rounded, size: 15),
                label: Text(selected ? '重新查询' : '查看日志'),
              ),
              PopupMenuButton<String>(
                enabled: !anyBusy,
                tooltip: '下载归档',
                onSelected: onDownload,
                itemBuilder: (context) => const <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'jsonl',
                    child: Text('下载 JSONL（原始顺序）'),
                  ),
                  PopupMenuItem<String>(value: 'csv', child: Text('下载 CSV')),
                  PopupMenuItem<String>(value: 'json', child: Text('下载 JSON')),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: context.appColors.paperStrong,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: context.appColors.lineStrong),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (anyBusy)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        Icon(
                          Icons.download_rounded,
                          size: 16,
                          color: context.appColors.inkSoft,
                        ),
                      const SizedBox(width: 6),
                      Text(
                        '下载',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: context.appColors.inkSoft,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.expand_more_rounded,
                        size: 16,
                        color: context.appColors.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PaginationBar extends StatelessWidget {
  const _PaginationBar({
    required this.hasPrevious,
    required this.hasNext,
    required this.onPrevious,
    required this.onNext,
    required this.label,
  });

  final bool hasPrevious;
  final bool hasNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        Text(
          label,
          style: TextStyle(fontSize: 11.5, color: context.appColors.muted),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            OutlinedButton.icon(
              onPressed: hasPrevious ? onPrevious : null,
              icon: const Icon(Icons.chevron_left_rounded, size: 17),
              label: const Text('上一页'),
            ),
            const SizedBox(width: 6),
            OutlinedButton.icon(
              onPressed: hasNext ? onNext : null,
              icon: const Icon(Icons.chevron_right_rounded, size: 17),
              label: const Text('下一页'),
              iconAlignment: IconAlignment.end,
            ),
          ],
        ),
      ],
    );
  }
}
