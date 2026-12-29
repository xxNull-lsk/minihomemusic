import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/admin_models.dart';
import '../../state/admin_common.dart';
import '../../state/admin_voice_controller.dart';
import '../../state/app_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'admin_voice_detail_view.dart';
import 'admin_voice_dialogs.dart';
import 'admin_voice_shared_panel.dart';
import 'admin_widgets.dart';

enum _VoiceView { plugins, shared, test }

class AdminVoiceTab extends StatefulWidget {
  const AdminVoiceTab({
    super.key,
    required this.app,
    required this.controller,
    this.onDetailChanged,
  });

  final AppController app;
  final AdminVoiceController controller;
  final ValueChanged<bool>? onDetailChanged;

  @override
  State<AdminVoiceTab> createState() => _AdminVoiceTabState();
}

class _AdminVoiceTabState extends State<AdminVoiceTab> {
  _VoiceView _view = _VoiceView.plugins;
  late final TextEditingController _testQueryController;
  String _testPluginId = '';
  String? _detailPluginId;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    _testQueryController = TextEditingController();
  }

  @override
  void dispose() {
    _testQueryController.dispose();
    super.dispose();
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

  void _switchView(_VoiceView view) {
    if (_view == view) return;
    setState(() {
      _view = view;
      _actionError = null;
    });
    if (view == _VoiceView.shared) {
      unawaited(widget.controller.loadShared());
    }
  }

  void _openDetail(VoicePluginInfo plugin) {
    setState(() {
      _detailPluginId = plugin.id;
      _actionError = null;
    });
    widget.onDetailChanged?.call(true);
  }

  void _closeDetail() {
    setState(() => _detailPluginId = null);
    widget.onDetailChanged?.call(false);
  }

  Future<void> _openCreateDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) => VoiceScriptDialog(
        onSave: ({id, fileName, required script, enabled}) =>
            widget.controller.savePlugin(
              id: id,
              fileName: fileName,
              script: script,
              enabled: enabled,
            ),
      ),
    );
  }

  Future<void> _openEditDialog(VoicePluginInfo plugin) async {
    await showDialog<void>(
      context: context,
      builder: (context) => VoiceScriptDialog(
        plugin: plugin,
        onSave: ({id, fileName, required script, enabled}) =>
            widget.controller.savePlugin(
              id: id,
              fileName: fileName,
              script: script,
              enabled: enabled,
            ),
      ),
    );
  }

  Future<void> _uploadPlugin() async {
    await _guard(() async {
      final file = await pickScriptFile(label: '选择语音插件脚本（.js / .cjs）');
      if (file == null) return;
      if (file.size > 256 * 1024) {
        throw const FormatException('语音插件脚本不能超过 256 KB');
      }
      await widget.controller.uploadPlugin(file);
    }, '上传语音插件失败');
  }

  Future<void> _togglePlugin(VoicePluginInfo plugin, bool enabled) async {
    await _guard(
      () => widget.controller.toggleVoicePlugin(plugin.id, enabled),
      '切换语音插件状态失败',
    );
  }

  Future<void> _checkUpdate(VoicePluginInfo plugin) async {
    await _guard(() => widget.controller.checkUpdate(plugin.id), '检查更新失败');
  }

  Future<void> _upgradePlugin(VoicePluginInfo plugin) async {
    await _guard(() => widget.controller.upgrade(plugin.id), '升级语音插件失败');
  }

  Future<void> _removePlugin(VoicePluginInfo plugin) async {
    final confirmed = await showAdminConfirmDialog(
      context,
      title: '删除语音插件「${plugin.name}」？',
      message: plugin.builtin
          ? '这是内置语音插件。删除后可在“可恢复的内置语音插件”中恢复（恢复后默认停用），配置会丢失。'
          : '删除后插件脚本、配置和执行能力会从服务端移除，无法撤销。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!confirmed) return;
    await _guard(() => widget.controller.remove(plugin.id), '删除语音插件失败');
  }

  Future<void> _restoreBuiltin({String? id}) async {
    await _guard(() => widget.controller.restoreBuiltin(id: id), '恢复内置语音插件失败');
  }

  Future<void> _saveAutoUpgrade(bool enabled) async {
    await _guard(
      () => widget.controller.saveAutoUpgrade(enabled),
      '保存自动升级设置失败',
    );
  }

  Future<void> _runVoiceTest() async {
    FocusScope.of(context).unfocus();
    final pluginId = _testPluginId.isEmpty ? null : _testPluginId;
    await widget.controller.test(_testQueryController.text, pluginId: pluginId);
  }

  void _clearTest() {
    _testQueryController.clear();
    widget.controller.clearTestResult();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[widget.app, widget.controller]),
      builder: (context, _) {
        final controller = widget.controller;
        final detailPlugin = _detailPluginId == null
            ? null
            : controller.pluginById(_detailPluginId!);
        if (_detailPluginId != null && detailPlugin == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (_detailPluginId != null &&
                widget.controller.pluginById(_detailPluginId!) == null) {
              _closeDetail();
            }
          });
        }
        if (detailPlugin != null) {
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 28),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: AdminVoiceDetailView(
                  plugin: detailPlugin,
                  controller: controller,
                  onBack: _closeDetail,
                ),
              ),
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.only(top: 2, bottom: 24),
          child: _buildMainSection(controller),
        );
      },
    );
  }

  Widget _buildMainSection(AdminVoiceController controller) {
    final enabled = controller.plugins.where((plugin) => plugin.enabled).length;
    final total = controller.plugins.length;
    final autoUpgrade = widget.app.settings.voicePluginAutoUpgrade;
    final autoBusy = controller.isBusy('autoUpgrade');
    final sharedConfig = controller.sharedConfig;
    final sharedCount = sharedConfig == null
        ? 0
        : sharedConfig.groups.length + sharedConfig.scenes.length;
    return SectionCard(
      title: '语音插件',
      subtitle:
          '用语音插件扩展能听懂的口令：启用后，小爱识别到匹配的口令时会依次交给插件执行；内置语音口令和 AI 推荐主题的语音命令会优先处理。请只安装来源可信的插件。',
      trailing: AdminStatusPill(
        label: total > 0 ? '$enabled/$total 个已启用' : '未安装插件',
        tone: enabled > 0 ? AdminTone.success : AdminTone.neutral,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AdminToggleField(
            title: '自动升级内置语音插件',
            subtitle:
                '开启后，启动时或重新开启该选项时，如果内置语音插件（Home Assistant、NEXHOME、米家）有更新版本会自动升级，并保留已启用状态和插件配置；关闭后，检测到新版本时会在插件列表显示“升级”按钮，可手动升级。',
            value: autoUpgrade,
            onChanged: autoBusy ? null : _saveAutoUpgrade,
          ),
          if (controller.error != null) ...<Widget>[
            const SizedBox(height: 12),
            ErrorBanner(
              message: controller.error!,
              onRetry: controller.refreshVoicePlugins,
            ),
          ],
          if (_actionError != null) ...<Widget>[
            const SizedBox(height: 12),
            ErrorBanner(message: _actionError!),
          ],
          const SizedBox(height: 14),
          AdminPillTabs<_VoiceView>(
            items: <AdminTabItem<_VoiceView>>[
              AdminTabItem<_VoiceView>(
                value: _VoiceView.plugins,
                label: '插件管理（$total）',
              ),
              AdminTabItem<_VoiceView>(
                value: _VoiceView.shared,
                label: '跨插件配置（$sharedCount）',
              ),
              const AdminTabItem<_VoiceView>(
                value: _VoiceView.test,
                label: '测试语音指令',
              ),
            ],
            value: _view,
            onChanged: _switchView,
          ),
          const SizedBox(height: 16),
          if (_view == _VoiceView.plugins)
            ..._buildPluginsView(controller)
          else if (_view == _VoiceView.shared)
            VoiceSharedConfigPanel(controller: controller)
          else
            _buildTestView(controller),
        ],
      ),
    );
  }

  List<Widget> _buildPluginsView(AdminVoiceController controller) {
    final widgets = <Widget>[];
    widgets.add(
      LayoutBuilder(
        builder: (context, constraints) {
          final title = Text(
            '已安装语音插件',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.appColors.inkSoft,
            ),
          );
          final toolbar = Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton.icon(
                onPressed: _openCreateDialog,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                icon: const Icon(Icons.add_rounded, size: 15),
                label: const Text('新增语音插件'),
              ),
              OutlinedButton.icon(
                onPressed: controller.isBusy('upload') ? null : _uploadPlugin,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                icon: controller.isBusy('upload')
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.upload_file_rounded, size: 15),
                label: Text(controller.isBusy('upload') ? '上传中…' : '上传插件文件'),
              ),
              OutlinedButton.icon(
                onPressed: controller.loading
                    ? null
                    : controller.refreshVoicePlugins,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                icon: controller.loading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 15),
                label: Text(controller.loading ? '刷新中…' : '刷新'),
              ),
            ],
          );
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[title, const SizedBox(height: 8), toolbar],
            );
          }
          return Row(
            children: <Widget>[
              Expanded(child: title),
              const SizedBox(width: 12),
              toolbar,
            ],
          );
        },
      ),
    );
    widgets.add(const SizedBox(height: 10));
    if (controller.missingBuiltins.isNotEmpty) {
      widgets.add(_buildMissingBuiltinsPanel(controller));
      widgets.add(const SizedBox(height: 12));
    }
    if (controller.loading && controller.plugins.isEmpty) {
      widgets.add(const AdminHintText('正在读取语音插件…'));
    } else if (controller.plugins.isEmpty) {
      widgets.add(
        const AdminHintText('还没有语音插件，点击“新增语音插件”创建，也可以上传本地的 .js / .cjs 插件文件。'),
      );
    } else {
      for (var i = 0; i < controller.plugins.length; i++) {
        widgets.add(_buildPluginCard(controller.plugins[i], controller));
        if (i != controller.plugins.length - 1) {
          widgets.add(const SizedBox(height: 8));
        }
      }
    }
    return widgets;
  }

  Widget _buildMissingBuiltinsPanel(AdminVoiceController controller) {
    final busyAll = controller.isBusy('restore:all');
    return AdminNestedPanel(
      dashed: true,
      radius: 14,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          LayoutBuilder(
            builder: (context, constraints) {
              final copy = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: const <Widget>[
                  AdminSubSectionTitle('可恢复的内置语音插件'),
                  SizedBox(height: 4),
                  AdminHintText(
                    '以下内置语音插件已被删除，恢复后会按默认状态重新安装（默认停用），并保留原有内置顺序；不会影响其他语音插件的配置。',
                  ),
                ],
              );
              final button = OutlinedButton(
                onPressed: busyAll ? null : () => _restoreBuiltin(),
                child: Text(busyAll ? '恢复中…' : '恢复全部内置插件'),
              );
              if (constraints.maxWidth < 460) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[copy, const SizedBox(height: 8), button],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: copy),
                  const SizedBox(width: 12),
                  button,
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          for (
            var i = 0;
            i < controller.missingBuiltins.length;
            i++
          ) ...<Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: context.appColors.paperStrong,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: context.appColors.line),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              controller.missingBuiltins[i].name,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: context.appColors.ink,
                              ),
                            ),
                            if (controller
                                .missingBuiltins[i]
                                .version
                                .isNotEmpty)
                              AdminStatusPill(
                                label:
                                    'v${controller.missingBuiltins[i].version}',
                              ),
                            const AdminStatusPill(
                              label: '内置 · 已删除',
                              tone: AdminTone.neutral,
                            ),
                          ],
                        ),
                        if (controller.missingBuiltins[i].description
                            .trim()
                            .isNotEmpty) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            controller.missingBuiltins[i].description.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: context.appColors.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed:
                        controller.isBusy(
                          'restore:${controller.missingBuiltins[i].id}',
                        )
                        ? null
                        : () => _restoreBuiltin(
                            id: controller.missingBuiltins[i].id,
                          ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(
                      controller.isBusy(
                            'restore:${controller.missingBuiltins[i].id}',
                          )
                          ? '恢复中…'
                          : '恢复',
                    ),
                  ),
                ],
              ),
            ),
            if (i != controller.missingBuiltins.length - 1)
              const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _buildPluginCard(
    VoicePluginInfo plugin,
    AdminVoiceController controller,
  ) {
    final check = controller.checks[plugin.id];
    final hasUpdate =
        plugin.updateAvailable || (check?.updateAvailable ?? false);
    final latest = (check?.latestVersion ?? '').isNotEmpty
        ? check!.latestVersion
        : plugin.latestVersion;
    final toggleBusy = controller.isBusy('toggle:${plugin.id}');
    final checkBusy = controller.isBusy('check:${plugin.id}');
    final upgradeBusy = controller.isBusy('upgrade:${plugin.id}');
    final removeBusy = controller.isBusy('remove:${plugin.id}');
    final hasConfig =
        plugin.variables.isNotEmpty || plugin.configActions.isNotEmpty;
    final commandCount = plugin.commands.length;
    final summary = plugin.description.trim().isNotEmpty
        ? plugin.description.trim()
        : (commandCount > 0 ? '$commandCount 条语音指令' : '暂无描述');
    final canCheckUpdate =
        !plugin.builtin && plugin.updateCheckUrl.trim().isNotEmpty;
    final smallButton = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll<Size>(Size(0, 32)),
      padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const WidgetStatePropertyAll<TextStyle>(
        TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
    return Opacity(
      opacity: plugin.enabled ? 1 : 0.65,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: context.appColors.paperStrong,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.appColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            LayoutBuilder(
              builder: (context, constraints) {
                final mainInfo = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          plugin.name.isNotEmpty ? plugin.name : plugin.id,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: context.appColors.ink,
                          ),
                        ),
                        if (plugin.version.isNotEmpty)
                          Text(
                            'v${plugin.version}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                              color: context.appColors.muted,
                            ),
                          ),
                        if (plugin.builtin)
                          const AdminStatusPill(
                            label: '内置',
                            tone: AdminTone.neutral,
                          ),
                        AdminStatusPill(
                          label: plugin.error.trim().isNotEmpty
                              ? '加载失败'
                              : plugin.enabled
                              ? '已启用'
                              : '已停用',
                          tone: plugin.error.trim().isNotEmpty
                              ? AdminTone.error
                              : plugin.enabled
                              ? AdminTone.success
                              : AdminTone.neutral,
                        ),
                        if (hasUpdate)
                          AdminStatusPill(
                            label: latest.isNotEmpty ? '有新版本 v$latest' : '有新版本',
                            tone: AdminTone.warning,
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$summary${plugin.description.trim().isNotEmpty && commandCount > 0 ? ' · $commandCount 条指令' : ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.appColors.muted,
                        height: 1.5,
                      ),
                    ),
                    if (plugin.error.trim().isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        plugin.error.trim(),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.appColors.clay,
                          height: 1.45,
                        ),
                      ),
                    ],
                    if (check != null) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        check.updateAvailable
                            ? '更新检查：发现新版本${check.latestVersion.isNotEmpty ? ' v${check.latestVersion}' : ''}${check.notes.isNotEmpty ? ' · ${check.notes}' : ''}'
                            : '更新检查：已是最新版本',
                        style: TextStyle(
                          fontSize: 11,
                          color: check.updateAvailable
                              ? context.appColors.amberDeep
                              : context.appColors.muted,
                          height: 1.45,
                        ),
                      ),
                    ] else if (plugin.builtin && hasUpdate) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        '内置插件有新版本${latest.isNotEmpty ? ' v$latest' : ''}，升级会保留启用状态和配置。',
                        style: TextStyle(
                          fontSize: 11,
                          color: context.appColors.amberDeep,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ],
                );
                final actions = Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: toggleBusy
                          ? null
                          : () => _togglePlugin(plugin, !plugin.enabled),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: Checkbox(
                              value: plugin.enabled,
                              onChanged: toggleBusy
                                  ? null
                                  : (value) =>
                                        _togglePlugin(plugin, value ?? false),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              activeColor: context.appColors.pine700,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '启用',
                            style: TextStyle(
                              fontSize: 12,
                              color: context.appColors.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasUpdate)
                      FilledButton(
                        onPressed: upgradeBusy
                            ? null
                            : () => _upgradePlugin(plugin),
                        style: smallButton,
                        child: Text(upgradeBusy ? '升级中…' : '升级'),
                      ),
                    if (canCheckUpdate)
                      TextButton(
                        onPressed: checkBusy
                            ? null
                            : () => _checkUpdate(plugin),
                        style: smallButton.copyWith(
                          foregroundColor: WidgetStatePropertyAll<Color>(
                            context.appColors.pine700,
                          ),
                        ),
                        child: Text(checkBusy ? '检查中…' : '检查更新'),
                      ),
                    OutlinedButton(
                      onPressed: () => _openDetail(plugin),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: Text(hasConfig ? '详情 / 配置' : '详情'),
                    ),
                    TextButton(
                      onPressed: () => _openEditDialog(plugin),
                      style: smallButton.copyWith(
                        foregroundColor: WidgetStatePropertyAll<Color>(
                          context.appColors.inkSoft,
                        ),
                      ),
                      child: const Text('编辑'),
                    ),
                    TextButton(
                      onPressed: removeBusy
                          ? null
                          : () => _removePlugin(plugin),
                      style: smallButton.copyWith(
                        foregroundColor: WidgetStatePropertyAll<Color>(
                          context.appColors.clay,
                        ),
                      ),
                      child: Text(removeBusy ? '删除中…' : '删除'),
                    ),
                  ],
                );
                if (constraints.maxWidth < 680) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      mainInfo,
                      const SizedBox(height: 10),
                      actions,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: mainInfo),
                    const SizedBox(width: 12),
                    Flexible(child: actions),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTestView(AdminVoiceController controller) {
    final plugins = controller.plugins;
    final selectedId =
        _testPluginId.isNotEmpty && controller.pluginById(_testPluginId) == null
        ? ''
        : _testPluginId;
    final result = controller.lastTest;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AdminNestedPanel(
          padding: const EdgeInsets.all(14),
          radius: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const AdminSubSectionTitle('测试语音指令'),
              const SizedBox(height: 4),
              const AdminHintText('输入模拟口令，查看匹配到的语音插件及返回结果；不会控制音箱播放。'),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final queryField = AdminField(
                    label: '模拟语音口令',
                    child: TextField(
                      controller: _testQueryController,
                      enabled: !controller.testing,
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _runVoiceTest(),
                      decoration: const InputDecoration(hintText: '例如：打个招呼'),
                    ),
                  );
                  final scopeField = AdminField(
                    label: '测试范围',
                    child: DropdownButtonFormField<String>(
                      key: ValueKey<String>(
                        'voice-test-scope-$selectedId-${plugins.length}',
                      ),
                      initialValue: selectedId,
                      isExpanded: true,
                      style: TextStyle(
                        fontSize: 13,
                        color: context.appColors.ink,
                      ),
                      items: <DropdownMenuItem<String>>[
                        const DropdownMenuItem<String>(
                          value: '',
                          child: Text('全部已启用插件'),
                        ),
                        ...plugins.map(
                          (plugin) => DropdownMenuItem<String>(
                            value: plugin.id,
                            child: Text(
                              '${plugin.name}${plugin.enabled ? '' : '（已停用）'}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: controller.testing
                          ? null
                          : (value) =>
                                setState(() => _testPluginId = value ?? ''),
                    ),
                  );
                  final submit = FilledButton(
                    onPressed: controller.testing ? null : _runVoiceTest,
                    child: Text(controller.testing ? '测试中…' : '测试语音指令'),
                  );
                  if (constraints.maxWidth < 620) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        queryField,
                        const SizedBox(height: 10),
                        scopeField,
                        const SizedBox(height: 10),
                        Align(alignment: Alignment.centerLeft, child: submit),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Expanded(flex: 2, child: queryField),
                      const SizedBox(width: 10),
                      Expanded(flex: 2, child: scopeField),
                      const SizedBox(width: 10),
                      submit,
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              if (controller.testError != null)
                AdminFieldErrorText(controller.testError!)
              else if (result != null)
                _TestResultPanel(result: result)
              else
                const AdminHintText(
                  '选择“全部已启用插件”时会按顺序查找所有已启用的插件，跨插件情景模式与设备组也会参与匹配；也可以只测试某一个插件。',
                ),
            ],
          ),
        ),
        if (result != null || controller.testError != null) ...<Widget>[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: controller.testing ? null : _clearTest,
              child: const Text('清空测试结果'),
            ),
          ),
        ],
      ],
    );
  }
}

class _TestResultPanel extends StatelessWidget {
  const _TestResultPanel({required this.result});

  final VoicePluginTestResponse result;

  @override
  Widget build(BuildContext context) {
    if (!result.matched) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.appColors.fog,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: context.appColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '没有匹配到语音指令',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: context.appColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              result.hint.isNotEmpty
                  ? result.hint
                  : '没有匹配到任何已启用语音插件或共享情景。请检查口令文本，或先启用对应插件。',
              style: TextStyle(
                fontSize: 11.5,
                color: context.appColors.muted,
                height: 1.5,
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.appColors.jadeSoft.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.appColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '匹配成功',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: context.appColors.pine700,
                ),
              ),
              if (result.pluginName.isNotEmpty)
                AdminStatusPill(
                  label: result.pluginName,
                  tone: AdminTone.success,
                ),
              if (result.pluginId.isNotEmpty)
                AdminStatusPill(label: result.pluginId),
              if (result.commandId.isNotEmpty)
                AdminStatusPill(label: '指令 ${result.commandId}'),
            ],
          ),
          const SizedBox(height: 8),
          if (result.error.isNotEmpty)
            Text(
              '执行失败：${result.error}',
              style: TextStyle(
                fontSize: 12,
                color: context.appColors.clay,
                height: 1.5,
              ),
            )
          else
            SelectableText(
              result.result.trim().isEmpty
                  ? '已执行（无返回内容）'
                  : result.result.trim(),
              style: TextStyle(
                fontSize: 13,
                color: context.appColors.ink,
                height: 1.5,
              ),
            ),
          if (result.hint.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            AdminHintText(result.hint),
          ],
        ],
      ),
    );
  }
}
