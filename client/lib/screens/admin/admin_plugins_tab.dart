import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/admin_models.dart';
import '../../models/models.dart';
import '../../state/admin_common.dart';
import '../../state/admin_plugins_controller.dart';
import '../../state/app_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'admin_widgets.dart';

class AdminPluginsTab extends StatefulWidget {
  const AdminPluginsTab({
    super.key,
    required this.app,
    required this.controller,
  });

  final AppController app;
  final AdminPluginsController controller;

  @override
  State<AdminPluginsTab> createState() => _AdminPluginsTabState();
}

class _AdminPluginsTabState extends State<AdminPluginsTab> {
  late final TextEditingController _listUrlController;
  final TextEditingController _installUrlController = TextEditingController();
  final FocusNode _listUrlFocus = FocusNode();
  String? _actionError;

  @override
  void initState() {
    super.initState();
    _listUrlController = TextEditingController(text: widget.controller.listUrl);
    widget.controller.addListener(_syncListUrl);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncListUrl);
    _listUrlController.dispose();
    _installUrlController.dispose();
    _listUrlFocus.dispose();
    super.dispose();
  }

  void _syncListUrl() {
    if (!mounted) return;
    final url = widget.controller.listUrl;
    if (!_listUrlFocus.hasFocus &&
        url.isNotEmpty &&
        _listUrlController.text.isEmpty) {
      _listUrlController.text = url;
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

  Future<void> _saveListUrl() async {
    FocusScope.of(context).unfocus();
    await _guard(
      () => widget.controller.saveListUrl(_listUrlController.text),
      '保存插件列表地址失败',
    );
  }

  Future<void> _loadStore() async {
    FocusScope.of(context).unfocus();
    await _guard(
      () => widget.controller.loadStore(url: _listUrlController.text),
      '加载插件商店失败',
    );
  }

  Future<void> _installByUrl() async {
    FocusScope.of(context).unfocus();
    await _guard(() async {
      await widget.controller.installByUrl(_installUrlController.text);
      _installUrlController.clear();
    }, '安装插件失败');
  }

  Future<void> _uploadPlugin() async {
    await _guard(() async {
      final file = await pickScriptFile(label: '选择 MusicFree 插件（.js / .cjs）');
      if (file == null) return;
      await widget.controller.uploadPlugin(file);
    }, '上传插件失败');
  }

  Future<void> _updatePlugin(PluginInfo plugin) async {
    await _guard(() => widget.controller.updatePlugin(plugin.id), '更新插件失败');
  }

  Future<void> _togglePlugin(PluginInfo plugin, bool enabled) async {
    await _guard(
      () => widget.controller.togglePlugin(plugin.id, enabled),
      '切换插件状态失败',
    );
  }

  Future<void> _removePlugin(PluginInfo plugin) async {
    final confirmed = await showAdminConfirmDialog(
      context,
      title: '移除插件「${plugin.name}」？',
      message: '移除后插件脚本与配置会从服务端删除，相关在线搜索来源也会随之消失。',
      confirmLabel: '移除',
      destructive: true,
    );
    if (!confirmed) return;
    await _guard(() => widget.controller.removePlugin(plugin.id), '移除插件失败');
  }

  Future<void> _movePlugin(int index, int delta) async {
    await _guard(() => widget.controller.movePlugin(index, delta), '调整插件顺序失败');
  }

  Future<void> _installStoreItem(PluginStoreItem item) async {
    await _guard(() => widget.controller.installStoreItem(item), '安装商店插件失败');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final plugins = controller.plugins;
        final enabledCount = plugins.where((plugin) => plugin.enabled).length;
        final statusLabel = plugins.isEmpty
            ? '未安装插件'
            : '$enabledCount/${plugins.length} 个已启用';
        final statusTone = plugins.isEmpty
            ? AdminTone.neutral
            : (enabledCount > 0 ? AdminTone.success : AdminTone.warning);
        return SingleChildScrollView(
          padding: const EdgeInsets.only(top: 2, bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SectionCard(
                title: 'MusicFree 下载插件',
                subtitle:
                    '在这里统一管理下载插件：添加、删除、调整使用顺序、启用或禁用。支持 MusicFree 插件格式，可以从官方列表安装，也可以粘贴插件文件地址或上传本地插件文件。',
                trailing: AdminStatusPill(label: statusLabel, tone: statusTone),
                child: _buildContent(controller, plugins),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildContent(
    AdminPluginsController controller,
    List<PluginInfo> plugins,
  ) {
    final listBusy = controller.isBusy('listUrl');
    final installing = controller.isBusy('install');
    final uploading = controller.isBusy('upload');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (controller.error != null) ...<Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: AdminFieldErrorText(controller.error!)),
              TextButton(
                onPressed: controller.loading
                    ? null
                    : controller.refreshPlugins,
                child: Text(controller.loading ? '加载中…' : '重试'),
              ),
            ],
          ),
        ],
        if (_actionError != null) AdminFieldErrorText(_actionError!),
        if (controller.error != null || _actionError != null)
          const SizedBox(height: 12),
        AdminField(
          label: '插件列表来源',
          hint: '修改后点击“保存并读取”，再点击下方“刷新插件列表”。默认使用 MusicFree 官方插件列表。',
          child: LayoutBuilder(
            builder: (context, constraints) {
              final input = TextField(
                controller: _listUrlController,
                focusNode: _listUrlFocus,
                enabled: !listBusy,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  hintText:
                      'https://raw.gitcode.com/maotoumao/MusicFreePlugins/raw/master/plugins.json',
                ),
              );
              final button = OutlinedButton(
                onPressed: listBusy ? null : _saveListUrl,
                child: Text(listBusy ? '保存中…' : '保存并读取'),
              );
              if (constraints.maxWidth < 480) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[input, const SizedBox(height: 8), button],
                );
              }
              return Row(
                children: <Widget>[
                  Expanded(child: input),
                  const SizedBox(width: 10),
                  button,
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        AdminField(
          label: '插件文件地址',
          hint: '粘贴 MusicFree 插件文件地址即可安装，安装成功后会自动启用。',
          child: LayoutBuilder(
            builder: (context, constraints) {
              final input = TextField(
                controller: _installUrlController,
                enabled: !installing,
                keyboardType: TextInputType.url,
                autocorrect: false,
                onSubmitted: (_) => _installByUrl(),
                decoration: const InputDecoration(
                  hintText: 'https://example.com/musicfree-plugin.js',
                ),
              );
              final button = FilledButton.icon(
                onPressed: installing ? null : _installByUrl,
                icon: installing
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.appColors.ink,
                        ),
                      )
                    : const Icon(Icons.download_rounded, size: 18),
                label: Text(installing ? '安装中…' : '安装插件'),
              );
              if (constraints.maxWidth < 480) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[input, const SizedBox(height: 8), button],
                );
              }
              return Row(
                children: <Widget>[
                  Expanded(child: input),
                  const SizedBox(width: 10),
                  button,
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final button = OutlinedButton.icon(
              onPressed: uploading ? null : _uploadPlugin,
              icon: uploading
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.upload_file_rounded, size: 18),
              label: Text(uploading ? '上传中…' : '上传插件文件'),
            );
            const hint = AdminHintText(
              '选择本地的 MusicFree 插件文件（.js / .cjs）上传安装；上传同名文件会更新已有插件，大小不超过 4 MB。',
            );
            if (constraints.maxWidth < 560) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[button, const SizedBox(height: 8), hint],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                button,
                const SizedBox(width: 12),
                const Expanded(child: hint),
              ],
            );
          },
        ),
        const SizedBox(height: 22),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '插件列表',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.inkSoft,
                ),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: controller.storeLoading ? null : _loadStore,
              style: _compactOutlinedButtonStyle(context, 
                minimumSize: const Size(0, 38),
              ),
              icon: controller.storeLoading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 16),
              label: Text(controller.storeLoading ? '加载中…' : '刷新插件列表'),
            ),
          ],
        ),
        if (controller.storeError != null)
          AdminFieldErrorText(
            controller.storeError!,
            padding: const EdgeInsets.only(top: 8),
          ),
        const SizedBox(height: 8),
        if (controller.storeLoading && controller.storeItems.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (!controller.storeLoaded)
          const AdminHintText('点击“刷新插件列表”获取可用插件；也可以直接粘贴插件地址安装。')
        else if (controller.storeItems.isEmpty)
          const AdminHintText('还没有可安装的插件。')
        else ...<Widget>[
          for (var i = 0; i < controller.storeItems.length; i++) ...<Widget>[
            _StoreItemCard(
              item: controller.storeItems[i],
              busy:
                  controller.isBusy('store:${controller.storeItems[i].url}') ||
                  installing,
              onInstall: () => _installStoreItem(controller.storeItems[i]),
            ),
            if (i != controller.storeItems.length - 1)
              const SizedBox(height: 8),
          ],
          if (controller.storeLoading) ...<Widget>[
            const SizedBox(height: 10),
            const LinearProgressIndicator(minHeight: 2),
          ],
        ],
        const SizedBox(height: 18),
        if (controller.loading && plugins.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (plugins.isEmpty)
          const AdminHintText('还没有安装下载插件。可从上方插件列表安装，或输入脚本地址 / 上传 .js 文件添加插件。')
        else ...<Widget>[
          const AdminHintText('优先级按从上到下排列：越靠前越优先参与搜索和自动下载；使用 ↑ / ↓ 调整顺序。'),
          const SizedBox(height: 10),
          for (var i = 0; i < plugins.length; i++) ...<Widget>[
            _PluginCard(
              key: ValueKey<String>(
                '${plugins[i].id}:${plugins[i].variables.map((v) => v.key).join('|')}',
              ),
              plugin: plugins[i],
              index: i,
              total: plugins.length,
              controller: controller,
              onToggle: (value) => _togglePlugin(plugins[i], value),
              onUpdate: () => _updatePlugin(plugins[i]),
              onRemove: () => _removePlugin(plugins[i]),
              onMoveUp: i == 0 ? null : () => _movePlugin(i, -1),
              onMoveDown: i == plugins.length - 1
                  ? null
                  : () => _movePlugin(i, 1),
            ),
            if (i != plugins.length - 1) const SizedBox(height: 8),
          ],
        ],
        const SizedBox(height: 16),
        const AdminInfoNote(
          message:
              '插件按从上到下的顺序参与在线搜歌和语音自动下载，越靠前优先级越高。插件只会运行在服务端的隔离脚本环境中，上传前请确认来源可信。',
        ),
      ],
    );
  }
}

ButtonStyle _compactOutlinedButtonStyle(
  BuildContext context, {
  Color? foreground,
  Color? side,
  Size minimumSize = const Size(0, 34),
  EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
    horizontal: 10,
    vertical: 6,
  ),
}) {
  return OutlinedButton.styleFrom(
    foregroundColor: foreground ?? context.appColors.inkSoft,
    disabledForegroundColor: context.appColors.mutedLight,
    side: BorderSide(color: side ?? context.appColors.line),
    minimumSize: minimumSize,
    padding: padding,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
  );
}

class _PluginCard extends StatefulWidget {
  const _PluginCard({
    super.key,
    required this.plugin,
    required this.index,
    required this.total,
    required this.controller,
    required this.onToggle,
    required this.onUpdate,
    required this.onRemove,
    required this.onMoveUp,
    required this.onMoveDown,
  });

  final PluginInfo plugin;
  final int index;
  final int total;
  final AdminPluginsController controller;
  final ValueChanged<bool> onToggle;
  final VoidCallback onUpdate;
  final VoidCallback onRemove;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  State<_PluginCard> createState() => _PluginCardState();
}

class _PluginCardState extends State<_PluginCard> {
  final Map<String, TextEditingController> _varControllers =
      <String, TextEditingController>{};
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _initVariableControllers();
  }

  @override
  void dispose() {
    _disposeVariableControllers();
    super.dispose();
  }

  void _initVariableControllers() {
    for (final variable in widget.plugin.variables) {
      _varControllers[variable.key] = TextEditingController(
        text: widget.plugin.variableValues[variable.key] ?? '',
      );
    }
  }

  void _disposeVariableControllers() {
    for (final controller in _varControllers.values) {
      controller.dispose();
    }
    _varControllers.clear();
  }

  @override
  void didUpdateWidget(covariant _PluginCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_saving ||
        mapEquals(
          oldWidget.plugin.variableValues,
          widget.plugin.variableValues,
        )) {
      return;
    }
    for (final variable in widget.plugin.variables) {
      final controller = _varControllers[variable.key];
      if (controller == null) continue;
      final next = widget.plugin.variableValues[variable.key] ?? '';
      if (controller.text != next) {
        controller.text = next;
      }
    }
  }

  Future<void> _saveVariables() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final values = <String, String>{...widget.plugin.variableValues};
      for (final entry in _varControllers.entries) {
        values[entry.key] = entry.value.text;
      }
      final saved = await widget.controller.saveVariables(
        widget.plugin.id,
        values,
      );
      if (!mounted) return;
      for (final entry in _varControllers.entries) {
        final next = saved.variableValues[entry.key];
        if (next != null && entry.value.text != next) {
          entry.value.text = next;
        }
      }
      setState(() {
        _saving = false;
        _saveError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = adminErrorMessage(e, '保存插件配置失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final plugin = widget.plugin;
    final controller = widget.controller;
    final toggleBusy = controller.isBusy('toggle:${plugin.id}');
    final updateBusy = controller.isBusy('update:${plugin.id}');
    final removeBusy = controller.isBusy('remove:${plugin.id}');
    final reorderBusy = controller.isBusy('reorder');
    final varsBusy = _saving || controller.isBusy('variables:${plugin.id}');
    final meta = <String>[
      if (plugin.platform.trim().isNotEmpty) plugin.platform.trim(),
      if (plugin.author.trim().isNotEmpty) plugin.author.trim(),
    ].join(' · ');
    final source = plugin.uploadName.isNotEmpty
        ? '上传文件：${plugin.uploadName}'
        : (plugin.url.isNotEmpty ? plugin.url : '本地上传文件');
    return Opacity(
      opacity: plugin.enabled ? 1 : 0.65,
      child: AdminNestedPanel(
        radius: 14,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: <Widget>[
                Container(
                  height: 20,
                  constraints: const BoxConstraints(minWidth: 22),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: context.appColors.fogDeep,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '#${widget.index + 1}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.muted,
                      height: 1,
                    ),
                  ),
                ),
                Text(
                  plugin.name,
                  style: TextStyle(
                    fontSize: 13,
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
                      height: 1,
                    ),
                  ),
                AdminStatusPill(
                  label: plugin.enabled ? '已启用' : '已停用',
                  tone: plugin.enabled ? AdminTone.success : AdminTone.neutral,
                ),
                AdminStatusPill(
                  label: plugin.supportsMediaSource ? '支持播放/下载' : '仅搜索',
                  tone: plugin.supportsMediaSource
                      ? AdminTone.success
                      : AdminTone.warning,
                ),
                if (plugin.error.trim().isNotEmpty)
                  const AdminStatusPill(label: '加载失败', tone: AdminTone.error),
              ],
            ),
            if (meta.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                meta,
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.appColors.muted,
                  height: 1.5,
                ),
              ),
            ],
            if (plugin.description.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                plugin.description.trim(),
                style: TextStyle(
                  fontSize: 12.5,
                  color: context.appColors.inkSoft,
                  height: 1.45,
                ),
              ),
            ],
            if (plugin.error.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                plugin.error.trim(),
                style: TextStyle(
                  fontSize: 12,
                  color: context.appColors.clay,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 6),
            SelectableText(
              source,
              style: TextStyle(
                fontSize: 11.5,
                color: context.appColors.mutedLight,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Tooltip(
                  message: '提高优先级',
                  child: OutlinedButton(
                    onPressed: reorderBusy || widget.index == 0
                        ? null
                        : widget.onMoveUp,
                    style: _compactOutlinedButtonStyle(context, 
                      minimumSize: const Size(30, 30),
                      padding: EdgeInsets.zero,
                    ),
                    child: const Text(
                      '↑',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1,
                      ),
                    ),
                  ),
                ),
                Tooltip(
                  message: '降低优先级',
                  child: OutlinedButton(
                    onPressed: reorderBusy || widget.index == widget.total - 1
                        ? null
                        : widget.onMoveDown,
                    style: _compactOutlinedButtonStyle(context, 
                      minimumSize: const Size(30, 30),
                      padding: EdgeInsets.zero,
                    ),
                    child: const Text(
                      '↓',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1,
                      ),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: Checkbox(
                        value: plugin.enabled,
                        onChanged: toggleBusy
                            ? null
                            : (checked) => widget.onToggle(checked ?? false),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        activeColor: context.appColors.pine700,
                        side: BorderSide(
                          color: toggleBusy
                              ? context.appColors.line
                              : context.appColors.lineStrong,
                          width: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: toggleBusy
                          ? null
                          : () => widget.onToggle(!plugin.enabled),
                      child: Text(
                        '启用',
                        style: TextStyle(
                          fontSize: 12,
                          color: toggleBusy
                              ? context.appColors.mutedLight
                              : context.appColors.inkSoft,
                        ),
                      ),
                    ),
                  ],
                ),
                if (plugin.url.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: updateBusy ? null : widget.onUpdate,
                    style: _compactOutlinedButtonStyle(context, ),
                    icon: updateBusy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded, size: 15),
                    label: Text(updateBusy ? '更新中…' : '更新'),
                  ),
                OutlinedButton.icon(
                  onPressed: removeBusy ? null : widget.onRemove,
                  style: _compactOutlinedButtonStyle(context, 
                    foreground: context.appColors.clay,
                    side: context.appColors.clay.withValues(alpha: 0.35),
                  ),
                  icon: removeBusy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline_rounded, size: 15),
                  label: Text(removeBusy ? '移除中…' : '移除'),
                ),
              ],
            ),
            if (plugin.variables.isNotEmpty) ...<Widget>[
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.only(top: 12),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: context.appColors.line)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    AdminFormGrid(
                      columnWidth: 460,
                      spacing: 14,
                      runSpacing: 12,
                      children: <Widget>[
                        for (final variable in plugin.variables)
                          AdminField(
                            label: variable.name?.trim().isNotEmpty == true
                                ? variable.name!.trim()
                                : variable.key,
                            hint: variable.hint?.trim(),
                            child: TextField(
                              controller: _varControllers[variable.key],
                              enabled: !varsBusy,
                              obscureText: variable.type == 'password',
                              autocorrect: false,
                              enableSuggestions: false,
                              decoration: InputDecoration(
                                hintText:
                                    variable.hint?.trim().isNotEmpty == true
                                    ? variable.hint!.trim()
                                    : variable.key,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const AdminHintText('只显示插件声明的配置项，未声明的值会保留在服务端。'),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: varsBusy ? null : _saveVariables,
                        icon: varsBusy
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined, size: 16),
                        label: Text(varsBusy ? '保存中…' : '保存插件配置'),
                      ),
                    ),
                    if (_saveError != null) AdminFieldErrorText(_saveError!),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StoreItemCard extends StatelessWidget {
  const _StoreItemCard({
    required this.item,
    required this.busy,
    required this.onInstall,
  });

  final PluginStoreItem item;
  final bool busy;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final buttonStyle = FilledButton.styleFrom(
      minimumSize: const Size(72, 36),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
    );
    final action = item.installed
        ? OutlinedButton(
            onPressed: busy ? null : onInstall,
            style: _compactOutlinedButtonStyle(context, minimumSize: const Size(72, 36)),
            child: Text(busy ? '处理中…' : '更新'),
          )
        : FilledButton(
            onPressed: busy ? null : onInstall,
            style: buttonStyle,
            child: Text(busy ? '处理中…' : '安装'),
          );
    final meta = [
      if (item.version.trim().isNotEmpty) 'v${item.version.trim()}',
      item.url,
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: context.appColors.paper.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.appColors.line),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  item.name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.appColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  meta,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.appColors.muted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          action,
        ],
      ),
    );
  }
}
