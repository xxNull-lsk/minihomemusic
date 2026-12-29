import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/admin_models.dart';
import '../../state/admin_common.dart';
import '../../state/admin_voice_controller.dart';
import '../../theme.dart';
import '../../utils/voice_config.dart';
import 'admin_widgets.dart';
import 'voice_config_panels.dart';

enum _SharedView { scenes, groups }

class VoiceSharedConfigPanel extends StatefulWidget {
  const VoiceSharedConfigPanel({super.key, required this.controller});

  final AdminVoiceController controller;

  @override
  State<VoiceSharedConfigPanel> createState() => _VoiceSharedConfigPanelState();
}

class _VoiceSharedConfigPanelState extends State<VoiceSharedConfigPanel> {
  _SharedView _view = _SharedView.scenes;
  bool _synced = false;
  List<VoicePluginSharedGroup> _groups = <VoicePluginSharedGroup>[];
  List<VoicePluginSharedGroup> _savedGroups = <VoicePluginSharedGroup>[];
  List<VoicePluginSharedScene> _scenes = <VoicePluginSharedScene>[];
  List<VoicePluginSharedScene> _savedScenes = <VoicePluginSharedScene>[];

  final TextEditingController _groupNameController = TextEditingController();
  final TextEditingController _deviceFilterController = TextEditingController();
  final Set<String> _selectedDeviceKeys = <String>{};
  String _deviceFilter = '';

  final TextEditingController _sceneFilterController = TextEditingController();
  String _sceneFilter = '';
  final Set<String> _expandedScenes = <String>{};
  final Map<String, ({bool ok, String text})> _sceneTestResults =
      <String, ({bool ok, String text})>{};
  String? _testingScene;
  String? _groupError;
  String? _groupNotice;
  String? _sceneError;
  String? _sceneNotice;
  String? _sceneDeleting;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _deviceFilterController.addListener(() {
      if (_deviceFilter == _deviceFilterController.text) return;
      setState(() => _deviceFilter = _deviceFilterController.text);
    });
    _sceneFilterController.addListener(() {
      if (_sceneFilter == _sceneFilterController.text) return;
      setState(() => _sceneFilter = _sceneFilterController.text);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = widget.controller;
      if (!controller.sharedLoaded && !controller.sharedLoading) {
        unawaited(controller.loadShared());
      }
      setState(_syncSharedConfig);
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _groupNameController.dispose();
    _deviceFilterController.dispose();
    _sceneFilterController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncSharedConfig();
    if (_view == _SharedView.groups &&
        widget.controller.sharedLoaded &&
        !widget.controller.sharedDevicesLoaded &&
        !widget.controller.sharedDevicesLoading &&
        widget.controller.sharedDevicesError == null) {
      unawaited(widget.controller.loadSharedDevices());
    }
  }

  void _syncSharedConfig() {
    final config = widget.controller.sharedConfig;
    if (!_synced && widget.controller.sharedLoaded && config != null) {
      _synced = true;
      _groups = List<VoicePluginSharedGroup>.from(config.groups);
      _savedGroups = List<VoicePluginSharedGroup>.from(config.groups);
      _scenes = List<VoicePluginSharedScene>.from(config.scenes);
      _savedScenes = List<VoicePluginSharedScene>.from(config.scenes);
    }
  }

  VoicePluginSharedScene _normalizeScene(VoicePluginSharedScene scene) {
    final aliases = normalizeVoiceSharedSceneAliases(scene.aliases);
    final steps = normalizeVoiceSharedSceneSteps(scene.steps);
    final exitSteps = normalizeVoiceSharedSceneSteps(scene.exitSteps);
    return VoicePluginSharedScene(
      name: scene.name.trim(),
      aliases: aliases,
      steps: steps,
      exitSteps: exitSteps,
    );
  }

  Future<void> _saveScenes(List<VoicePluginSharedScene> nextScenes) async {
    final payload = VoicePluginSharedConfig(
      groups: _savedGroups,
      scenes: nextScenes.map(_normalizeScene).toList(growable: false),
    );
    final saved = await widget.controller.saveSharedConfig(payload);
    if (!mounted) return;
    setState(() {
      // Keep unsaved cross-plugin group drafts; only the saved snapshot and
      // the immediately-saved scenes lists follow the server response.
      _savedGroups = List<VoicePluginSharedGroup>.from(saved.groups);
      _scenes = List<VoicePluginSharedScene>.from(saved.scenes);
      _savedScenes = List<VoicePluginSharedScene>.from(saved.scenes);
      _sceneError = null;
    });
  }

  Future<void> _saveGroups() async {
    if (widget.controller.sharedSaving) return;
    final groups = _groups
        .map(
          (group) => VoicePluginSharedGroup(
            name: group.name.trim(),
            devices: group.devices
                .map((device) {
                  final pluginName = widget.controller
                      .pluginById(device.pluginId)
                      ?.name;
                  return VoicePluginSharedDevice(
                    pluginId: device.pluginId.trim(),
                    pluginName: (pluginName ?? device.pluginName).trim(),
                    entityId: device.entityId.trim(),
                    name: device.name.trim(),
                    target: device.target.trim(),
                    domain: device.domain.trim(),
                  );
                })
                .toList(growable: false),
          ),
        )
        .toList(growable: false);
    if (groups.any((group) => group.name.isEmpty)) {
      setState(() => _groupError = '存在未命名设备组，请删除该组后再保存');
      return;
    }
    if (groups.any((group) => group.devices.isEmpty)) {
      setState(() => _groupError = '存在没有设备的设备组，请删除该组后再保存');
      return;
    }
    setState(() {
      _groupError = null;
      _groupNotice = null;
    });
    try {
      final saved = await widget.controller.saveSharedConfig(
        VoicePluginSharedConfig(groups: groups, scenes: _savedScenes),
      );
      if (!mounted) return;
      setState(() {
        _groups = List<VoicePluginSharedGroup>.from(saved.groups);
        _savedGroups = List<VoicePluginSharedGroup>.from(saved.groups);
        _scenes = List<VoicePluginSharedScene>.from(saved.scenes);
        _savedScenes = List<VoicePluginSharedScene>.from(saved.scenes);
        _groupNotice = '已保存 ${saved.groups.length} 个跨插件设备组';
      });
    } catch (e) {
      if (!mounted) return;
      final message = adminErrorMessage(e, '保存跨插件设备组失败');
      setState(() => _groupError = message);
    }
  }

  List<VoicePluginSharedDevice> _enabledSharedDevices() {
    final enabledIds = widget.controller.plugins
        .where((plugin) => plugin.enabled)
        .map((plugin) => plugin.id)
        .toSet();
    return widget.controller.sharedDevices
        .where((device) => enabledIds.contains(device.pluginId))
        .toList(growable: false);
  }

  String _sharedKey(VoicePluginSharedDevice device) =>
      sharedVoiceDeviceKey(device.pluginId, device.entityId);

  void _addGroup() {
    final name = _groupNameController.text.trim();
    if (name.isEmpty) {
      setState(() => _groupError = '请填写设备组名称');
      return;
    }
    final allDevices = _enabledSharedDevices();
    final devices = allDevices
        .where((device) => _selectedDeviceKeys.contains(_sharedKey(device)))
        .map(
          (device) => VoicePluginSharedDevice(
            pluginId: device.pluginId,
            pluginName:
                widget.controller.pluginById(device.pluginId)?.name ??
                device.pluginName,
            entityId: device.entityId,
            name: device.name.isNotEmpty ? device.name : device.entityId,
            target: device.target.isNotEmpty
                ? device.target
                : (device.name.isNotEmpty ? device.name : device.entityId),
            domain: device.domain,
          ),
        )
        .toList(growable: false);
    if (devices.isEmpty) {
      setState(() => _groupError = '请至少选择一个设备');
      return;
    }
    setState(() {
      _groups.removeWhere((group) => group.name.trim() == name);
      _groups.add(VoicePluginSharedGroup(name: name, devices: devices));
      _groupNameController.clear();
      _selectedDeviceKeys.clear();
      _groupError = null;
      _groupNotice = null;
    });
  }

  void _removeGroup(String name) {
    setState(() {
      _groups.removeWhere((group) => group.name == name);
      _groupError = null;
      _groupNotice = null;
    });
  }

  Future<void> _testScene(VoicePluginSharedScene scene) async {
    if (_testingScene != null) return;
    setState(() {
      _testingScene = scene.name;
      _sceneTestResults.remove(scene.name);
    });
    final result = await widget.controller.test(scene.name);
    if (!mounted) return;
    setState(() {
      _testingScene = null;
      if (result == null) {
        final error = widget.controller.testError ?? '测试跨插件情景模式失败';
        _sceneTestResults[scene.name] = (ok: false, text: '执行失败：$error');
      } else if (result.error.isNotEmpty) {
        _sceneTestResults[scene.name] = (
          ok: false,
          text: '执行失败：${result.error}',
        );
      } else if (!result.matched) {
        _sceneTestResults[scene.name] = (
          ok: false,
          text: result.hint.isNotEmpty
              ? result.hint
              : '没有匹配到该情景模式，请确认已启用相关语音插件',
        );
      } else {
        _sceneTestResults[scene.name] = (
          ok: true,
          text: result.result.trim().isEmpty ? '已触发（无返回内容）' : result.result,
        );
      }
    });
  }

  Future<void> _openSceneDialog({VoicePluginSharedScene? editing}) async {
    final saved = await showDialog<VoicePluginSharedScene>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => VoiceSharedSceneDialog(
        editing: editing,
        otherScenes: _scenes,
        onSave: (scene) async {
          final original = editing?.name;
          final next = editing == null
              ? <VoicePluginSharedScene>[..._scenes, scene]
              : _scenes
                    .map((item) => item.name == original ? scene : item)
                    .toList(growable: false);
          await _saveScenes(next);
        },
      ),
    );
    if (saved != null && mounted) {
      setState(() {
        _sceneNotice = editing == null
            ? '已添加跨插件情景模式「${saved.name}」'
            : '已更新跨插件情景模式「${saved.name}」';
        _sceneError = null;
      });
    }
  }

  Future<void> _deleteScene(VoicePluginSharedScene scene) async {
    final confirmed = await showAdminConfirmDialog(
      context,
      title: '删除跨插件情景模式？',
      message: '确定删除跨插件情景模式「${scene.name}」吗？删除后说该情景名称将不再依次执行这些指令。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!confirmed) return;
    setState(() {
      _sceneDeleting = scene.name;
      _sceneError = null;
      _sceneNotice = null;
    });
    try {
      await _saveScenes(
        _scenes
            .where((item) => item.name != scene.name)
            .toList(growable: false),
      );
      if (!mounted) return;
      setState(() {
        _sceneDeleting = null;
        _sceneNotice = '已删除跨插件情景模式「${scene.name}」';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sceneDeleting = null;
        _sceneError = adminErrorMessage(e, '删除跨插件情景模式失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.sharedLoading && !controller.sharedLoaded) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 26),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AdminSubSectionTitle('跨插件设备组与情景模式'),
            const SizedBox(height: 4),
            const AdminHintText(
              '把不同语音插件（例如 Home Assistant、NEXHOME、米家）里的设备编成同一个设备组，或把多个插件的语音指令编成同一个情景模式。共享配置优先于单个插件内的同名配置，保存后可直接在下方测试。',
            ),
            if (controller.sharedError != null)
              AdminFieldErrorText(controller.sharedError!),
            if (controller.sharedDevicesError != null)
              AdminFieldErrorText(controller.sharedDevicesError!),
            const SizedBox(height: 12),
            AdminPillTabs<_SharedView>(
              items: <AdminTabItem<_SharedView>>[
                AdminTabItem<_SharedView>(
                  value: _SharedView.scenes,
                  label: '情景模式（${_scenes.length}）',
                ),
                AdminTabItem<_SharedView>(
                  value: _SharedView.groups,
                  label: '设备组（${_groups.length}）',
                ),
              ],
              value: _view,
              subtabs: true,
              onChanged: (value) {
                setState(() {
                  _view = value;
                  if (_sceneError != null) _sceneError = null;
                  if (_groupError != null) _groupError = null;
                });
                if (value == _SharedView.groups &&
                    !controller.sharedDevicesLoaded &&
                    !controller.sharedDevicesLoading) {
                  unawaited(controller.loadSharedDevices());
                }
              },
            ),
            const SizedBox(height: 16),
            if (_view == _SharedView.groups)
              _buildGroupsView(controller)
            else
              _buildScenesView(controller),
          ],
        );
      },
    );
  }

  Widget _buildGroupsView(AdminVoiceController controller) {
    final allDevices = _enabledSharedDevices();
    final keyword = _deviceFilter.trim().toLowerCase();
    final filtered = allDevices
        .where((device) {
          if (keyword.isEmpty) return true;
          final pluginName = controller.pluginById(device.pluginId)?.name ?? '';
          return device.name.toLowerCase().contains(keyword) ||
              device.entityId.toLowerCase().contains(keyword) ||
              device.pluginName.toLowerCase().contains(keyword) ||
              pluginName.toLowerCase().contains(keyword) ||
              device.target.toLowerCase().contains(keyword);
        })
        .toList(growable: false);
    final busy = controller.sharedSaving;
    final devicesLoading = controller.sharedDevicesLoading;
    final originalsByKey = <String, VoicePluginSharedDevice>{
      for (final device in allDevices) _sharedKey(device): device,
    };
    String pluginLabel(VoicePluginSharedDevice device) =>
        controller.pluginById(device.pluginId)?.name ??
        (device.pluginName.isNotEmpty ? device.pluginName : device.pluginId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AdminSubSectionTitle('跨插件设备组（${_groups.length}）'),
        const SizedBox(height: 4),
        AdminHintText(
          '${_groups.isNotEmpty ? '已配置 ${_groups.length} 个跨插件设备组。' : '还没有跨插件设备组。'}'
          '组内设备可以来自不同插件；说出“打开客厅灯组”“把客厅灯组亮度调到 50%”“查询客厅灯组状态”等口令时，会把组名替换成各设备的语音名称并交给对应插件执行。',
        ),
        if (_groups.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: AdminHintText('还没有跨插件设备组。'),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 12),
            child: Column(
              children: <Widget>[
                for (var i = 0; i < _groups.length; i++) ...<Widget>[
                  AdminNestedPanel(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    radius: 10,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                _groups[i].name,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: context.appColors.ink,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: <Widget>[
                                  for (final device in _groups[i].devices)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: context.appColors.jadeSoft,
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: Text(
                                        '${pluginLabel(device)} · ${device.name.isNotEmpty ? device.name : (device.target.isNotEmpty ? device.target : device.entityId)}（${device.entityId}）',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: context.appColors.pine700,
                                          height: 1.4,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => _removeGroup(_groups[i].name),
                          style: TextButton.styleFrom(
                            foregroundColor: context.appColors.clay,
                          ),
                          child: const Text('删除'),
                        ),
                      ],
                    ),
                  ),
                  if (i != _groups.length - 1) const SizedBox(height: 6),
                ],
              ],
            ),
          ),
        AdminNestedPanel(
          dashed: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AdminField(
                label: '设备组名称',
                child: TextField(
                  controller: _groupNameController,
                  enabled: !busy,
                  autocorrect: false,
                  onChanged: (_) => setState(() => _groupError = null),
                  decoration: const InputDecoration(hintText: '例如：全屋灯组'),
                ),
              ),
              const SizedBox(height: 10),
              const AdminHintText(
                '选择设备（仅显示已启用语音插件的设备，可跨插件多选，使用各插件当前别名或设备名称作为语音名称）',
              ),
              const SizedBox(height: 6),
              LayoutBuilder(
                builder: (context, constraints) {
                  final filterField = AdminField(
                    label: '搜索设备',
                    child: TextField(
                      controller: _deviceFilterController,
                      enabled: !busy,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        hintText: '设备名称、标识/地址、插件或语音名称',
                      ),
                    ),
                  );
                  final refreshButton = OutlinedButton.icon(
                    onPressed:
                        devicesLoading ||
                            controller.loading ||
                            busy ||
                            !controller.sharedLoaded
                        ? null
                        : () => controller.loadSharedDevices().catchError(
                            (Object _) {},
                          ),
                    icon: devicesLoading
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 15),
                    label: Text(devicesLoading ? '读取中…' : '刷新列表'),
                  );
                  if (constraints.maxWidth < 460) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        filterField,
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: refreshButton,
                        ),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Expanded(child: filterField),
                      const SizedBox(width: 8),
                      refreshButton,
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              if (allDevices.isEmpty)
                AdminHintText(
                  devicesLoading
                      ? '正在读取已启用语音插件的设备列表…'
                      : controller.sharedDevicesLoaded
                      ? '已启用的语音插件暂未返回设备，请先启用插件并到对应插件的“设备与别名”配置和刷新设备列表。'
                      : '点击“刷新列表”，读取已启用语音插件当前的设备。',
                )
              else if (filtered.isEmpty)
                const AdminHintText('没有匹配的设备。')
              else
                VoiceDeviceChecklist(
                  devices: filtered
                      .map(
                        (device) => VoicePluginDevice(
                          entityId: _sharedKey(device),
                          name: device.name.isNotEmpty
                              ? device.name
                              : device.entityId,
                          domain: device.domain,
                          state: '',
                          controllable: true,
                        ),
                      )
                      .toList(growable: false),
                  selectedIds: _selectedDeviceKeys,
                  disabled: busy,
                  emptyText: '没有匹配的设备。',
                  aliasOf: (device) {
                    final original = originalsByKey[device.entityId];
                    return original == null ? null : pluginLabel(original);
                  },
                  subtitleOf: (device) {
                    final original = originalsByKey[device.entityId];
                    if (original == null) return '';
                    return <String>[
                      original.entityId,
                      if (original.domain.isNotEmpty) original.domain,
                      if (original.target.isNotEmpty &&
                          original.target != original.name)
                        '语音名称：${original.target}',
                    ].join(' · ');
                  },
                  onToggle: (key, selected) {
                    setState(() {
                      if (selected) {
                        _selectedDeviceKeys.add(key);
                      } else {
                        _selectedDeviceKeys.remove(key);
                      }
                      _groupError = null;
                    });
                  },
                ),
              if (_groupError != null) AdminFieldErrorText(_groupError!),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton(
                    onPressed: busy ? null : _addGroup,
                    child: const Text('添加设备组'),
                  ),
                  FilledButton(
                    onPressed: busy ? null : _saveGroups,
                    child: Text(controller.sharedSaving ? '保存中…' : '保存设备组'),
                  ),
                ],
              ),
              if (_groupNotice != null) ...<Widget>[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AdminSavedNotice(_groupNotice!),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildScenesView(AdminVoiceController controller) {
    final busy = controller.sharedSaving;
    final keyword = _sceneFilter.trim().toLowerCase();
    final visible = _scenes
        .where((scene) {
          if (keyword.isEmpty) return true;
          return scene.name.toLowerCase().contains(keyword) ||
              scene.aliases.any(
                (alias) => alias.toLowerCase().contains(keyword),
              ) ||
              scene.steps.any(
                (step) => step.command.toLowerCase().contains(keyword),
              );
        })
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        LayoutBuilder(
          builder: (context, constraints) {
            final heading = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AdminSubSectionTitle('跨插件情景模式（${_scenes.length}）'),
                const SizedBox(height: 4),
                AdminHintText(
                  '${_scenes.isNotEmpty ? '已配置 ${_scenes.length} 个跨插件情景模式。' : '还没有跨插件情景模式。'}'
                  '每一步都是一条语音指令，可以分别交给不同插件执行，也可以引用上面的跨插件设备组；可为一个情景模式添加多个别名；每个步骤还可设置时间段前置条件，不满足条件时跳过该步骤；也可以配置退出情景模式时执行的动作（可选）。对小爱说“观影模式”或“切换到观影模式”即可依次执行，说“退出观影模式”可触发退出动作。',
                ),
              ],
            );
            final addButton = FilledButton.icon(
              onPressed: busy ? null : () => _openSceneDialog(),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('添加情景模式'),
            );
            if (constraints.maxWidth < 480) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  heading,
                  const SizedBox(height: 10),
                  addButton,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(child: heading),
                const SizedBox(width: 12),
                addButton,
              ],
            );
          },
        ),
        if (_sceneError != null) AdminFieldErrorText(_sceneError!),
        if (_scenes.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: AdminHintText('还没有跨插件情景模式，点击“添加情景模式”创建。'),
          )
        else ...<Widget>[
          const SizedBox(height: 10),
          TextField(
            controller: _sceneFilterController,
            enabled: !busy,
            autocorrect: false,
            decoration: const InputDecoration(hintText: '搜索情景模式、别名或步骤口令'),
          ),
          const SizedBox(height: 8),
          if (visible.isEmpty)
            const AdminHintText('没有匹配的情景模式。')
          else
            for (var i = 0; i < visible.length; i++) ...<Widget>[
              _buildSceneRow(visible[i], controller),
              if (i != visible.length - 1) const SizedBox(height: 6),
            ],
        ],
        if (_sceneNotice != null) ...<Widget>[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: AdminSavedNotice(_sceneNotice!),
          ),
        ],
      ],
    );
  }

  Widget _buildSceneRow(
    VoicePluginSharedScene scene,
    AdminVoiceController controller,
  ) {
    final expanded = _expandedScenes.contains(scene.name);
    final testing = _testingScene == scene.name;
    final testResult = _sceneTestResults[scene.name];
    final busy = controller.sharedSaving || _sceneDeleting != null;
    final deleting = _sceneDeleting == scene.name;
    return AdminNestedPanel(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      radius: 10,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => setState(() {
                        if (expanded) {
                          _expandedScenes.remove(scene.name);
                        } else {
                          _expandedScenes.add(scene.name);
                        }
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Icon(
                              expanded
                                  ? Icons.expand_more_rounded
                                  : Icons.chevron_right_rounded,
                              size: 15,
                              color: context.appColors.muted,
                            ),
                            Text(
                              scene.name,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: context.appColors.ink,
                              ),
                            ),
                            Text(
                              '${scene.steps.length} 步'
                              '${scene.aliases.isNotEmpty ? ' · ${scene.aliases.length} 个别名' : ''}'
                              '${scene.exitSteps.isNotEmpty ? ' · 退出 ${scene.exitSteps.length} 项' : ''}',
                              style: TextStyle(
                                fontSize: 11,
                                color: context.appColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (expanded) ...<Widget>[
                      if (scene.aliases.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              '别名：',
                              style: TextStyle(
                                fontSize: 11,
                                color: context.appColors.muted,
                              ),
                            ),
                            for (final alias in scene.aliases)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: context.appColors.jadeSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  alias,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: context.appColors.pine700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 6),
                      _SceneStepsPreview(steps: scene.steps),
                      if (scene.exitSteps.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 6),
                        Text(
                          '退出时执行：',
                          style: TextStyle(
                            fontSize: 11,
                            color: context.appColors.muted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        _SceneStepsPreview(steps: scene.exitSteps),
                      ],
                    ],
                    if (testResult != null) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        testResult.text,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: testResult.ok
                              ? context.appColors.pine700
                              : context.appColors.clay,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                alignment: WrapAlignment.end,
                children: <Widget>[
                  OutlinedButton(
                    onPressed: testing || busy || controller.loading
                        ? null
                        : () => _testScene(scene),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(testing ? '测试中…' : '触发测试'),
                  ),
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => _openSceneDialog(editing: scene),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: const Text('编辑'),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => _deleteScene(scene),
                    style: TextButton.styleFrom(
                      foregroundColor: context.appColors.clay,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(deleting ? '删除中…' : '删除'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SceneStepsPreview extends StatelessWidget {
  const _SceneStepsPreview({required this.steps});

  final List<VoicePluginSharedSceneStep> steps;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (var i = 0; i < steps.length; i++) ...<Widget>[
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: context.appColors.fogDeep,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 18,
                  child: Text(
                    '${i + 1}.',
                    style: TextStyle(
                      fontSize: 11,
                      color: context.appColors.muted,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    steps[i].command,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.appColors.inkSoft,
                      height: 1.5,
                    ),
                  ),
                ),
                if (steps[i].condition != null &&
                    steps[i].condition!.type == 'time_range')
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: context.appColors.pine600.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '仅 ${steps[i].condition!.start}–${steps[i].condition!.end}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: context.appColors.pine700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SceneStepDraft {
  _SceneStepDraft({this.command = ''})
    : conditionEnabled = false,
      start = '08:00',
      end = '22:00';

  _SceneStepDraft.fromStep(VoicePluginSharedSceneStep step)
    : command = step.command,
      conditionEnabled =
          step.condition != null && step.condition!.type == 'time_range',
      start = step.condition?.start.isNotEmpty == true
          ? step.condition!.start
          : '08:00',
      end = step.condition?.end.isNotEmpty == true
          ? step.condition!.end
          : '22:00';

  static int _nextId = 0;
  final int id = _nextId++;
  String command;
  bool conditionEnabled;
  String start;
  String end;

  VoicePluginSharedSceneStep toStep() {
    return VoicePluginSharedSceneStep(
      command: command,
      condition: conditionEnabled
          ? VoicePluginSharedSceneCondition(
              type: 'time_range',
              start: start,
              end: end,
            )
          : null,
    );
  }
}

/// Web `voice-shared-scene-modal` structured scene editor.
class VoiceSharedSceneDialog extends StatefulWidget {
  const VoiceSharedSceneDialog({
    super.key,
    required this.otherScenes,
    required this.onSave,
    this.editing,
  });

  final VoicePluginSharedScene? editing;
  final List<VoicePluginSharedScene> otherScenes;
  final Future<void> Function(VoicePluginSharedScene scene) onSave;

  @override
  State<VoiceSharedSceneDialog> createState() => _VoiceSharedSceneDialogState();
}

class _VoiceSharedSceneDialogState extends State<VoiceSharedSceneDialog> {
  late final TextEditingController _nameController;
  final TextEditingController _aliasInputController = TextEditingController();
  final TextEditingController _stepInputController = TextEditingController();
  final TextEditingController _exitStepInputController =
      TextEditingController();
  final List<String> _aliases = <String>[];
  final List<_SceneStepDraft> _steps = <_SceneStepDraft>[];
  final List<_SceneStepDraft> _exitSteps = <_SceneStepDraft>[];
  bool _saving = false;
  String? _error;

  bool get _editing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final scene = widget.editing;
    _nameController = TextEditingController(text: scene?.name ?? '');
    if (scene != null) {
      _aliases.addAll(scene.aliases);
      _steps.addAll(scene.steps.map(_SceneStepDraft.fromStep));
      _exitSteps.addAll(scene.exitSteps.map(_SceneStepDraft.fromStep));
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _aliasInputController.dispose();
    _stepInputController.dispose();
    _exitStepInputController.dispose();
    super.dispose();
  }

  void _addAliases() {
    final raw = _aliasInputController.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = '请填写情景模式别名');
      return;
    }
    final editingName = _editing ? widget.editing!.name : null;
    final others = widget.otherScenes
        .where((scene) => scene.name != editingName)
        .toList(growable: false);
    final result = collectVoiceSharedSceneAliases(
      _nameController.text.trim(),
      <String>[..._aliases, ...raw.split(RegExp(r'[,，、\n]'))],
      '',
      others,
    );
    if (result.error != null) {
      setState(() => _error = result.error);
      return;
    }
    setState(() {
      _aliases
        ..clear()
        ..addAll(result.aliases);
      _aliasInputController.clear();
      _error = null;
    });
  }

  void _addStep() {
    final command = _stepInputController.text.trim();
    if (command.isEmpty) {
      setState(() => _error = '请填写语音指令步骤');
      return;
    }
    setState(() {
      _steps.add(_SceneStepDraft(command: command));
      _stepInputController.clear();
      _error = null;
    });
  }

  void _addExitStep() {
    final command = _exitStepInputController.text.trim();
    if (command.isEmpty) {
      setState(() => _error = '请填写退出动作步骤');
      return;
    }
    setState(() {
      _exitSteps.add(_SceneStepDraft(command: command));
      _exitStepInputController.clear();
      _error = null;
    });
  }

  void _moveStep(List<_SceneStepDraft> list, int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= list.length) return;
    setState(() {
      final item = list.removeAt(index);
      list.insert(target, item);
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写情景模式名称');
      return;
    }
    final mainResult = collectVoiceSharedSceneDraftSteps(
      _steps.map((step) => step.toStep()).toList(growable: false),
      _stepInputController.text,
      false,
    );
    if (mainResult.error != null) {
      setState(() => _error = mainResult.error);
      return;
    }
    final normalizedSteps =
        mainResult.steps ?? const <VoicePluginSharedSceneStep>[];
    if (normalizedSteps.isEmpty) {
      setState(() => _error = '请至少添加一个语音指令步骤');
      return;
    }
    final exitResult = collectVoiceSharedSceneDraftSteps(
      _exitSteps.map((step) => step.toStep()).toList(growable: false),
      _exitStepInputController.text,
      true,
    );
    if (exitResult.error != null) {
      setState(() => _error = exitResult.error);
      return;
    }
    final normalizedExitSteps =
        exitResult.steps ?? const <VoicePluginSharedSceneStep>[];
    final editingName = _editing ? widget.editing!.name : null;
    final otherScenes = widget.otherScenes
        .where((scene) => scene.name != editingName)
        .toList(growable: false);
    final aliasResult = collectVoiceSharedSceneAliases(
      name,
      _aliases,
      _aliasInputController.text,
      otherScenes,
    );
    if (aliasResult.error != null) {
      setState(() => _error = aliasResult.error);
      return;
    }
    final normalizedAliases = aliasResult.aliases;
    final nameKey = normalizeVoiceSharedName(name);
    final duplicate = otherScenes.any(
      (scene) =>
          normalizeVoiceSharedName(scene.name) == nameKey ||
          scene.aliases.any(
            (alias) => normalizeVoiceSharedName(alias) == nameKey,
          ),
    );
    if (duplicate) {
      setState(() => _error = '已存在同名情景模式或与其他情景模式的别名重复，请更换名称');
      return;
    }
    final scene = VoicePluginSharedScene(
      name: name,
      aliases: normalizedAliases,
      steps: normalizedSteps,
      exitSteps: normalizedExitSteps,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(scene);
      if (mounted) Navigator.of(context).pop(scene);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = adminErrorMessage(e, '保存跨插件情景模式失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width < 660 ? size.width - 24 : 620.0;
    final maxHeight = size.height * 0.88;
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                _editing ? '编辑跨插件情景模式' : '添加跨插件情景模式',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: context.appColors.ink,
                ),
              ),
              const SizedBox(height: 8),
              const AdminHintText(
                '每一步都是一条语音指令，可以分别交给不同插件执行，也可以引用跨插件设备组；可添加多个别名，说情景模式名称或任分别名都能触发；每个步骤可设置时间段前置条件，只有符合条件时才执行；也可另行配置退出时执行的动作（可选）。',
              ),
              const SizedBox(height: 14),
              AdminField(
                label: '情景模式名称',
                child: TextField(
                  controller: _nameController,
                  enabled: !_saving,
                  autofocus: true,
                  autocorrect: false,
                  onChanged: (_) => setState(() => _error = null),
                  decoration: const InputDecoration(hintText: '例如：回家模式'),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '情景模式别名（可选）',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.ink,
                ),
              ),
              const SizedBox(height: 4),
              const AdminHintText(
                '可以添加多个别名，说情景模式名称或任分别名都能触发该情景模式；“退出 + 别名”同样会触发退出动作。',
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _aliasInputController,
                      enabled: !_saving,
                      autocorrect: false,
                      onSubmitted: (_) => _addAliases(),
                      onChanged: (_) => setState(() => _error = null),
                      style: TextStyle(
                        fontSize: 12,
                        color: context.appColors.ink,
                      ),
                      decoration: const InputDecoration(
                        hintText: '例如：看电影、影院模式（多个可用逗号 / 顿号分隔）',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _saving ? null : _addAliases,
                    child: const Text('添加别名'),
                  ),
                ],
              ),
              if (_aliases.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (var i = 0; i < _aliases.length; i++)
                      Container(
                        padding: const EdgeInsets.fromLTRB(9, 2, 4, 2),
                        decoration: BoxDecoration(
                          color: context.appColors.pine600.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              _aliases[i],
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: context.appColors.pine700,
                              ),
                            ),
                            const SizedBox(width: 2),
                            InkWell(
                              onTap: _saving
                                  ? null
                                  : () => setState(() {
                                      _aliases.removeAt(i);
                                      _error = null;
                                    }),
                              borderRadius: BorderRadius.circular(999),
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 13,
                                  color: context.appColors.pine700.withValues(
                                    alpha: 0.85,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              _StepListEditor(
                label: '语音指令步骤',
                inputController: _stepInputController,
                inputHint: '例如：打开客厅灯（可以是任意插件的口令）',
                emptyHint: '还没有添加步骤，请逐条填写指令并点击“添加步骤”。',
                hint:
                    '添加步骤后可勾选“仅在时间段内执行（前置条件）”，例如只在 08:00 至 22:00 之间执行该步骤（24 小时制 HH:MM）；结束时间早于开始时间表示跨越午夜。',
                steps: _steps,
                enabled: !_saving,
                onInputChanged: () => setState(() => _error = null),
                onAdd: _addStep,
                onChanged: () => setState(() => _error = null),
                onToggleCondition: (index, enabled) {
                  setState(() {
                    _steps[index].conditionEnabled = enabled;
                    _error = null;
                  });
                },
                onMoveUp: (index) => _moveStep(_steps, index, -1),
                onMoveDown: (index) => _moveStep(_steps, index, 1),
                onRemove: (index) => setState(() {
                  _steps.removeAt(index);
                  _error = null;
                }),
              ),
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Text(
                '退出情景模式时执行的动作（可选）',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.ink,
                ),
              ),
              const SizedBox(height: 4),
              const AdminHintText(
                '默认不执行任何动作。对音箱说“退出 + 情景名”（如“退出观影模式”，也可使用“关闭 / 停止 / 结束 / 取消”）时会依次执行这里的退出动作。',
              ),
              const SizedBox(height: 8),
              _StepListEditor(
                label: '退出动作步骤',
                inputController: _exitStepInputController,
                inputHint: '例如：打开客厅灯',
                emptyHint: '未配置退出动作：退出情景模式时不执行任何动作。',
                hint: '退出动作同样可勾选时间段前置条件（24 小时制 HH:MM）；不满足条件时跳过该退出动作。',
                steps: _exitSteps,
                enabled: !_saving,
                onInputChanged: () => setState(() => _error = null),
                onAdd: _addExitStep,
                onChanged: () => setState(() => _error = null),
                onToggleCondition: (index, enabled) {
                  setState(() {
                    _exitSteps[index].conditionEnabled = enabled;
                    _error = null;
                  });
                },
                onMoveUp: (index) => _moveStep(_exitSteps, index, -1),
                onMoveDown: (index) => _moveStep(_exitSteps, index, 1),
                onRemove: (index) => setState(() {
                  _exitSteps.removeAt(index);
                  _error = null;
                }),
              ),
              if (_error != null) AdminFieldErrorText(_error!),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(
                      _saving ? '保存中…' : (_editing ? '保存修改' : '添加情景模式'),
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
}

class _StepListEditor extends StatelessWidget {
  const _StepListEditor({
    required this.label,
    required this.inputController,
    required this.inputHint,
    required this.emptyHint,
    required this.hint,
    required this.steps,
    required this.enabled,
    required this.onInputChanged,
    required this.onAdd,
    required this.onChanged,
    required this.onToggleCondition,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
  });

  final String label;
  final TextEditingController inputController;
  final String inputHint;
  final String emptyHint;
  final String hint;
  final List<_SceneStepDraft> steps;
  final bool enabled;
  final VoidCallback onInputChanged;
  final VoidCallback onAdd;
  final VoidCallback onChanged;
  final void Function(int index, bool enabled) onToggleCondition;
  final void Function(int index) onMoveUp;
  final void Function(int index) onMoveDown;
  final void Function(int index) onRemove;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AdminField(
          label: label,
          hint: hint,
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: inputController,
                  enabled: enabled,
                  autocorrect: false,
                  onSubmitted: (_) => onAdd(),
                  onChanged: (_) => onInputChanged(),
                  style: TextStyle(fontSize: 12, color: context.appColors.ink),
                  decoration: InputDecoration(hintText: inputHint),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: enabled ? onAdd : null,
                child: const Text('添加步骤'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (steps.isEmpty)
          AdminHintText(emptyHint)
        else
          for (var i = 0; i < steps.length; i++) ...<Widget>[
            _SharedStepEditor(
              key: ValueKey<int>(steps[i].id),
              index: i,
              draft: steps[i],
              enabled: enabled,
              canMoveUp: i > 0,
              canMoveDown: i < steps.length - 1,
              onChanged: onChanged,
              onToggleCondition: (value) => onToggleCondition(i, value),
              onMoveUp: () => onMoveUp(i),
              onMoveDown: () => onMoveDown(i),
              onRemove: () => onRemove(i),
            ),
            if (i != steps.length - 1) const SizedBox(height: 6),
          ],
      ],
    );
  }
}

class _SharedStepEditor extends StatelessWidget {
  const _SharedStepEditor({
    super.key,
    required this.index,
    required this.draft,
    required this.enabled,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onChanged,
    required this.onToggleCondition,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
  });

  final int index;
  final _SceneStepDraft draft;
  final bool enabled;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onChanged;
  final ValueChanged<bool> onToggleCondition;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final overnight =
        draft.conditionEnabled && isOvernightClockRange(draft.start, draft.end);
    return AdminNestedPanel(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      radius: 10,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              SizedBox(
                width: 20,
                child: Text(
                  '${index + 1}.',
                  style: TextStyle(
                    fontSize: 11,
                    color: context.appColors.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Expanded(
                child: TextFormField(
                  initialValue: draft.command,
                  enabled: enabled,
                  autocorrect: false,
                  style: TextStyle(fontSize: 12, color: context.appColors.ink),
                  onChanged: (value) {
                    draft.command = value;
                    onChanged();
                  },
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 7,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 2,
            runSpacing: 2,
            alignment: WrapAlignment.end,
            children: <Widget>[
              TextButton(
                onPressed: enabled && canMoveUp ? onMoveUp : null,
                style: _smallButtonStyle(context.appColors.pine700),
                child: const Text('上移'),
              ),
              TextButton(
                onPressed: enabled && canMoveDown ? onMoveDown : null,
                style: _smallButtonStyle(context.appColors.pine700),
                child: const Text('下移'),
              ),
              TextButton(
                onPressed: enabled ? onRemove : null,
                style: _smallButtonStyle(context.appColors.clay),
                child: const Text('删除步骤'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          InkWell(
            onTap: enabled
                ? () => onToggleCondition(!draft.conditionEnabled)
                : null,
            borderRadius: BorderRadius.circular(4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox(
                  width: 20,
                  height: 20,
                  child: Checkbox(
                    value: draft.conditionEnabled,
                    onChanged: enabled
                        ? (value) => onToggleCondition(value ?? false)
                        : null,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    activeColor: context.appColors.pine700,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '仅在时间段内执行（前置条件）',
                    style: TextStyle(fontSize: 11.5, color: context.appColors.inkSoft),
                  ),
                ),
              ],
            ),
          ),
          if (draft.conditionEnabled) ...<Widget>[
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                SizedBox(
                  width: 78,
                  child: TextFormField(
                    initialValue: draft.start,
                    enabled: enabled,
                    autocorrect: false,
                    style: TextStyle(fontSize: 12, color: context.appColors.ink),
                    onChanged: (value) {
                      draft.start = value.replaceAll('：', ':');
                      onChanged();
                    },
                    decoration: const InputDecoration(
                      hintText: 'HH:MM',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    '至',
                    style: TextStyle(fontSize: 11.5, color: context.appColors.muted),
                  ),
                ),
                SizedBox(
                  width: 78,
                  child: TextFormField(
                    initialValue: draft.end,
                    enabled: enabled,
                    autocorrect: false,
                    style: TextStyle(fontSize: 12, color: context.appColors.ink),
                    onChanged: (value) {
                      draft.end = value.replaceAll('：', ':');
                      onChanged();
                    },
                    decoration: const InputDecoration(
                      hintText: 'HH:MM',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                    ),
                  ),
                ),
                if (overnight) ...<Widget>[
                  const SizedBox(width: 8),
                  Text(
                    '跨越午夜',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: context.appColors.pine700,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  ButtonStyle _smallButtonStyle(Color color) {
    return TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      minimumSize: const Size(0, 26),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: color,
      textStyle: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500),
    );
  }
}
