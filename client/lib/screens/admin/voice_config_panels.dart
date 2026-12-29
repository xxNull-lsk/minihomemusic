import 'dart:convert';

import 'package:flutter/material.dart';

import '../../models/admin_models.dart';
import '../../state/admin_common.dart';
import '../../state/admin_voice_controller.dart';
import '../../theme.dart';
import '../../utils/voice_config.dart';
import 'admin_widgets.dart';

Map<String, String> baseVoiceVariableValues(VoicePluginInfo plugin) {
  final values = Map<String, String>.from(plugin.variableValues);
  for (final variable in plugin.variables) {
    values.putIfAbsent(variable.key, () => '');
  }
  return values;
}

/// Reusable searchable multi-select device list used by device groups,
/// shared groups and access control.
class VoiceDeviceChecklist extends StatelessWidget {
  const VoiceDeviceChecklist({
    super.key,
    required this.devices,
    required this.selectedIds,
    required this.onToggle,
    required this.emptyText,
    this.aliasOf,
    this.subtitleOf,
    this.maxHeight = 220,
    this.disabled = false,
  });

  final List<VoicePluginDevice> devices;
  final Set<String> selectedIds;
  final void Function(String entityId, bool selected) onToggle;
  final String emptyText;
  final String? Function(VoicePluginDevice device)? aliasOf;
  final String Function(VoicePluginDevice device)? subtitleOf;
  final double maxHeight;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    if (devices.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: AdminHintText(emptyText),
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (var i = 0; i < devices.length; i++) ...<Widget>[
              _CheckRow(
                selected: selectedIds.contains(devices[i].entityId),
                disabled: disabled,
                title: devices[i].name.isNotEmpty
                    ? devices[i].name
                    : devices[i].entityId,
                subtitle:
                    subtitleOf?.call(devices[i]) ??
                    <String>[
                      devices[i].entityId,
                      if (devices[i].domain.isNotEmpty) devices[i].domain,
                      if (devices[i].state.isNotEmpty) devices[i].state,
                      devices[i].controllable ? '可控' : '不可控',
                    ].join(' · '),
                badge: aliasOf?.call(devices[i]),
                onChanged: (value) => onToggle(devices[i].entityId, value),
              ),
              if (i != devices.length - 1) const SizedBox(height: 4),
            ],
          ],
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.selected,
    required this.disabled,
    required this.title,
    required this.subtitle,
    required this.onChanged,
    this.badge,
  });

  final bool selected;
  final bool disabled;
  final String title;
  final String subtitle;
  final String? badge;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.paper.withValues(alpha: 0.86),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: context.appColors.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: disabled ? null : () => onChanged(!selected),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              SizedBox(
                width: 20,
                height: 20,
                child: Checkbox(
                  value: selected,
                  onChanged: disabled
                      ? null
                      : (value) => onChanged(value ?? false),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  activeColor: context.appColors.pine700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: context.appColors.ink,
                          ),
                        ),
                        if (badge != null && badge!.trim().isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: context.appColors.jadeSoft,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              badge!.trim(),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: context.appColors.pine700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: context.appColors.muted,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Edits `aliases` variable values from the plugin's readable device list.
class VoiceDeviceAliasesPanel extends StatefulWidget {
  const VoiceDeviceAliasesPanel({
    super.key,
    required this.plugin,
    required this.controller,
  });

  final VoicePluginInfo plugin;
  final AdminVoiceController controller;

  @override
  State<VoiceDeviceAliasesPanel> createState() =>
      _VoiceDeviceAliasesPanelState();
}

class _VoiceDeviceAliasesPanelState extends State<VoiceDeviceAliasesPanel> {
  final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{};
  final TextEditingController _filterController = TextEditingController();
  String _filter = '';
  bool _saving = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _syncControllers();
    _filterController.addListener(() {
      if (_filter == _filterController.text) return;
      setState(() => _filter = _filterController.text);
    });
  }

  @override
  void didUpdateWidget(covariant VoiceDeviceAliasesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plugin.id != widget.plugin.id) {
      for (final controller in _controllers.values) {
        controller.dispose();
      }
      _controllers.clear();
    }
    _syncControllers();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _filterController.dispose();
    super.dispose();
  }

  void _syncControllers() {
    final devices = widget.controller.devicesFor(widget.plugin.id);
    final aliases = parseVoiceDeviceAliases(
      widget.plugin.variableValues['aliases'],
      devices,
    );
    final validIds = <String>{};
    for (final device in devices) {
      validIds.add(device.entityId);
      _controllers.putIfAbsent(
        device.entityId,
        () => TextEditingController(text: aliases[device.entityId] ?? ''),
      );
    }
    final stale = _controllers.keys
        .where((key) => !validIds.contains(key))
        .toList(growable: false);
    for (final key in stale) {
      _controllers.remove(key)?.dispose();
    }
  }

  Future<void> _refresh() async {
    setState(() => _error = null);
    try {
      await widget.controller.loadDevices(widget.plugin.id);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        setState(() => _error = adminErrorMessage(e, '读取设备列表失败'));
      }
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final aliasMap = <String, String>{};
    for (final device in widget.controller.devicesFor(widget.plugin.id)) {
      final alias = (_controllers[device.entityId]?.text ?? '').trim();
      if (alias.isNotEmpty) aliasMap[device.entityId] = alias;
    }
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final values = baseVoiceVariableValues(widget.plugin);
      values['aliases'] = jsonEncode(aliasMap);
      final saved = await widget.controller.saveVariables(
        widget.plugin.id,
        values,
      );
      if (!mounted) return;
      final savedAliases = parseVoiceDeviceAliases(
        saved.variableValues['aliases'],
        widget.controller.devicesFor(widget.plugin.id),
      );
      for (final entry in _controllers.entries) {
        final next = savedAliases[entry.key] ?? '';
        if (entry.value.text != next) entry.value.text = next;
      }
      setState(() {
        _saving = false;
        _notice = '已保存 ${aliasMap.length} 个设备别名';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = adminErrorMessage(e, '保存设备别名失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final devices = controller.devicesFor(widget.plugin.id);
    final loading = controller.devicesLoadingFor(widget.plugin.id);
    final loadError = _error ?? controller.deviceErrorFor(widget.plugin.id);
    final vendor = voicePluginVendorName(widget.plugin);
    final keyword = _filter.trim().toLowerCase();
    final filtered = devices
        .where((device) {
          if (keyword.isEmpty) return true;
          final alias = _controllers[device.entityId]?.text ?? '';
          return device.name.toLowerCase().contains(keyword) ||
              device.entityId.toLowerCase().contains(keyword) ||
              device.domain.toLowerCase().contains(keyword) ||
              alias.toLowerCase().contains(keyword);
        })
        .toList(growable: false);
    final busy = _saving || controller.isBusy('variables:${widget.plugin.id}');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _PanelHead(
          title: '设备与别名',
          hint: '这里列出从 $vendor 读取到的设备；直接在设备右侧填写别名并点击“保存别名”，即可用别名进行语音控制。',
          action: OutlinedButton.icon(
            onPressed: loading || busy ? null : _refresh,
            icon: loading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 15),
            label: Text(loading ? '加载中…' : '刷新设备列表'),
          ),
        ),
        if (loadError != null) AdminFieldErrorText(loadError),
        if (loading && devices.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: AdminHintText('正在加载设备列表…'),
          ),
        if (devices.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          AdminField(
            label: '搜索设备',
            child: TextField(
              controller: _filterController,
              enabled: !busy,
              autocorrect: false,
              decoration: const InputDecoration(hintText: '设备名称、设备标识/地址或别名'),
            ),
          ),
          const SizedBox(height: 10),
          if (filtered.isEmpty)
            const AdminHintText('没有匹配的设备。')
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 340),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (var i = 0; i < filtered.length; i++) ...<Widget>[
                      _AliasDeviceRow(
                        device: filtered[i],
                        controller: _controllers.putIfAbsent(
                          filtered[i].entityId,
                          () => TextEditingController(),
                        ),
                        enabled: !busy,
                        onChanged: () {
                          if (_error != null) setState(() => _error = null);
                        },
                      ),
                      if (i != filtered.length - 1) const SizedBox(height: 6),
                    ],
                  ],
                ),
              ),
            ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: busy ? null : _save,
              child: Text(_saving ? '保存中…' : '保存别名'),
            ),
          ),
        ] else if (!loading && loadError == null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: AdminHintText(
              isNexhomeVoicePlugin(widget.plugin)
                  ? '暂无设备。请先填写并保存 NEXHOME 网关地址与 IOTID / SN，然后点击“刷新设备列表”。'
                  : '暂无设备。请先填写并保存 Home Assistant 地址与长期访问令牌，然后点击“刷新设备列表”。',
            ),
          ),
        if (_notice != null) ...<Widget>[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: AdminSavedNotice(_notice!),
          ),
        ],
      ],
    );
  }
}

class _AliasDeviceRow extends StatelessWidget {
  const _AliasDeviceRow({
    required this.device,
    required this.controller,
    required this.enabled,
    required this.onChanged,
  });

  final VoicePluginDevice device;
  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          device.name.isNotEmpty ? device.name : device.entityId,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: context.appColors.ink,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          <String>[
            device.entityId,
            if (device.domain.isNotEmpty) device.domain,
            if (device.state.isNotEmpty) device.state,
            if (device.controllable) '可控',
          ].join(' · '),
          style: TextStyle(
            fontSize: 10.5,
            color: context.appColors.muted,
            height: 1.45,
          ),
        ),
      ],
    );
    final aliasField = SizedBox(
      width: 180,
      child: TextField(
        controller: controller,
        enabled: enabled,
        autocorrect: false,
        onChanged: (_) => onChanged(),
        decoration: const InputDecoration(hintText: '别名（可选）'),
      ),
    );
    return AdminNestedPanel(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      radius: 10,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 420) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                info,
                const SizedBox(height: 6),
                TextField(
                  controller: controller,
                  enabled: enabled,
                  autocorrect: false,
                  onChanged: (_) => onChanged(),
                  decoration: const InputDecoration(hintText: '别名（可选）'),
                ),
              ],
            );
          }
          return Row(
            children: <Widget>[
              Expanded(child: info),
              const SizedBox(width: 12),
              aliasField,
            ],
          );
        },
      ),
    );
  }
}

/// Edits `groups` variable values with a structured picker.
class VoiceDeviceGroupsPanel extends StatefulWidget {
  const VoiceDeviceGroupsPanel({
    super.key,
    required this.plugin,
    required this.controller,
  });

  final VoicePluginInfo plugin;
  final AdminVoiceController controller;

  @override
  State<VoiceDeviceGroupsPanel> createState() => _VoiceDeviceGroupsPanelState();
}

class _VoiceDeviceGroupsPanelState extends State<VoiceDeviceGroupsPanel> {
  late List<VoiceDeviceGroupDraft> _groups;
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _filterController = TextEditingController();
  final Set<String> _selected = <String>{};
  String _filter = '';
  bool _saving = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _groups = parseVoiceDeviceGroups(widget.plugin.variableValues['groups']);
    _filterController.addListener(() {
      if (_filter == _filterController.text) return;
      setState(() => _filter = _filterController.text);
    });
    if (!widget.controller.devicesLoadingFor(widget.plugin.id) &&
        widget.controller.devicesFor(widget.plugin.id).isEmpty &&
        widget.controller.deviceErrorFor(widget.plugin.id) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.controller
            .loadDevices(widget.plugin.id)
            .catchError((Object _) => const <VoicePluginDevice>[]);
      });
    }
  }

  @override
  void didUpdateWidget(covariant VoiceDeviceGroupsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plugin.id != widget.plugin.id) {
      _groups = parseVoiceDeviceGroups(widget.plugin.variableValues['groups']);
      _nameController.clear();
      _selected.clear();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _filterController.dispose();
    super.dispose();
  }

  void _addGroup() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写设备组名称');
      return;
    }
    final devices = widget.controller.devicesFor(widget.plugin.id);
    final known = devices.map((device) => device.entityId).toSet();
    final ids = normalizeVoiceGroupMembers(<String>[
      ...devices
          .map((device) => device.entityId)
          .where((id) => _selected.contains(id)),
      ..._selected.where((id) => !known.contains(id)),
    ]);
    if (ids.isEmpty) {
      setState(() => _error = '请至少选择一个设备加入设备组');
      return;
    }
    setState(() {
      _groups.removeWhere((group) => group.name == name);
      _groups.add(VoiceDeviceGroupDraft(name: name, entityIds: ids));
      _nameController.clear();
      _selected.clear();
      _error = null;
      _notice = null;
    });
  }

  void _removeGroup(String name) {
    setState(() {
      _groups.removeWhere((group) => group.name == name);
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final serialized = serializeVoiceDeviceGroups(_groups);
    final canonical = parseVoiceDeviceGroups(serialized);
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final values = baseVoiceVariableValues(widget.plugin);
      values['groups'] = serialized;
      await widget.controller.saveVariables(widget.plugin.id, values);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _groups = canonical
            .map(
              (group) => VoiceDeviceGroupDraft(
                name: group.name,
                entityIds: List<String>.from(group.entityIds),
              ),
            )
            .toList(growable: true);
        _notice = '已保存 ${canonical.length} 个设备组';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = adminErrorMessage(e, '保存设备组失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final devices = controller.devicesFor(widget.plugin.id);
    final loading = controller.devicesLoadingFor(widget.plugin.id);
    final deviceError = controller.deviceErrorFor(widget.plugin.id);
    final aliases = parseVoiceDeviceAliases(
      widget.plugin.variableValues['aliases'],
      devices,
    );
    String aliasOf(VoicePluginDevice device) => aliases[device.entityId] ?? '';
    final keyword = _filter.trim().toLowerCase();
    final filtered = devices
        .where((device) {
          if (keyword.isEmpty) return true;
          final alias = aliasOf(device);
          return device.name.toLowerCase().contains(keyword) ||
              device.entityId.toLowerCase().contains(keyword) ||
              alias.toLowerCase().contains(keyword);
        })
        .toList(growable: false);
    final busy = _saving || controller.isBusy('variables:${widget.plugin.id}');
    final deviceNameById = <String, String>{
      for (final device in devices)
        device.entityId: device.name.isNotEmpty ? device.name : device.entityId,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _PanelHead(
          title: '设备组（${_groups.length}）',
          hint:
              '${_groups.isNotEmpty ? '已配置 ${_groups.length} 个设备组。' : '还没有配置设备组。'}'
              '把多个设备编成一组后，可以用一句语音指令（例如“打开客厅灯组”）同时控制组内设备。',
          action: OutlinedButton.icon(
            onPressed: loading || busy
                ? null
                : () => controller
                      .loadDevices(widget.plugin.id)
                      .catchError((Object _) => const <VoicePluginDevice>[]),
            icon: loading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 15),
            label: Text(loading ? '加载中…' : '刷新设备列表'),
          ),
        ),
        if (deviceError != null) AdminFieldErrorText(deviceError),
        if (_groups.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 4, bottom: 10),
            child: AdminHintText('还没有设备组。'),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 12),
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
                                  for (final entityId in _groups[i].entityIds)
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
                                        '${deviceNameById[entityId] ?? ''} $entityId'
                                            .trim(),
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
                  controller: _nameController,
                  enabled: !busy,
                  autocorrect: false,
                  onChanged: (_) => setState(() => _error = null),
                  decoration: const InputDecoration(hintText: '例如：客厅灯组'),
                ),
              ),
              const SizedBox(height: 10),
              const AdminHintText('选择设备（可多选）'),
              const SizedBox(height: 6),
              AdminField(
                label: '搜索设备',
                child: TextField(
                  controller: _filterController,
                  enabled: !busy,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    hintText: '设备名称、设备标识/地址或别名',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (devices.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: AdminHintText(
                    loading
                        ? '正在加载设备列表，请稍候…'
                        : deviceError != null
                        ? '设备列表加载失败，请先到「设备与别名」重试刷新。'
                        : (isNexhomeVoicePlugin(widget.plugin)
                              ? '暂无可用设备，请先到「设备与别名」加载设备列表。'
                              : '暂无可用设备，请先到「设备与别名」加载设备列表。'),
                  ),
                )
              else
                VoiceDeviceChecklist(
                  devices: filtered,
                  selectedIds: _selected,
                  disabled: busy,
                  emptyText: '没有匹配的设备。',
                  aliasOf: aliasOf,
                  onToggle: (entityId, selected) {
                    setState(() {
                      if (selected) {
                        _selected.add(entityId);
                      } else {
                        _selected.remove(entityId);
                      }
                      _error = null;
                    });
                  },
                ),
              if (_error != null) AdminFieldErrorText(_error!),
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
                    onPressed: busy ? null : _save,
                    child: Text(_saving ? '保存中…' : '保存设备组'),
                  ),
                ],
              ),
              if (_notice != null) ...<Widget>[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AdminSavedNotice(_notice!),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _PanelHead extends StatelessWidget {
  const _PanelHead({required this.title, required this.hint, this.action});

  final String title;
  final String hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AdminSubSectionTitle(title),
        const SizedBox(height: 4),
        AdminHintText(hint),
      ],
    );
    if (action == null) return copy;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 460) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[copy, const SizedBox(height: 8), action!],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(child: copy),
            const SizedBox(width: 12),
            action!,
          ],
        );
      },
    );
  }
}

class _TextStep {
  _TextStep(this.command);

  static int _nextId = 0;
  final int id = _nextId++;
  String command;
}

class _SceneState {
  _SceneState({required this.name, required List<String> steps})
    : steps = steps.map(_TextStep.new).toList(growable: true);

  final String name;
  final List<_TextStep> steps;
}

/// Edits the per-plugin simple `scenes` variable (name + ordered steps).
class VoiceScenesPanel extends StatefulWidget {
  const VoiceScenesPanel({
    super.key,
    required this.plugin,
    required this.controller,
  });

  final VoicePluginInfo plugin;
  final AdminVoiceController controller;

  @override
  State<VoiceScenesPanel> createState() => _VoiceScenesPanelState();
}

class _VoiceScenesPanelState extends State<VoiceScenesPanel> {
  late List<_SceneState> _scenes;
  final TextEditingController _newNameController = TextEditingController();
  final TextEditingController _newStepController = TextEditingController();
  final List<_TextStep> _newSteps = <_TextStep>[];
  bool _saving = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _loadFromPlugin();
  }

  @override
  void didUpdateWidget(covariant VoiceScenesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plugin.id != widget.plugin.id) {
      _loadFromPlugin();
      _newNameController.clear();
      _newStepController.clear();
      _newSteps.clear();
    }
  }

  @override
  void dispose() {
    _newNameController.dispose();
    _newStepController.dispose();
    super.dispose();
  }

  void _loadFromPlugin() {
    _scenes = parseVoiceScenes(widget.plugin.variableValues['scenes'])
        .map((scene) => _SceneState(name: scene.name, steps: scene.steps))
        .toList(growable: true);
  }

  void _addDraftStep() {
    final step = _newStepController.text.trim();
    if (step.isEmpty) {
      setState(() => _error = '请填写语音指令步骤');
      return;
    }
    setState(() {
      _newSteps.add(_TextStep(step));
      _newStepController.clear();
      _error = null;
    });
  }

  void _addScene() {
    final name = _newNameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写情景模式名称');
      return;
    }
    if (_newSteps.any((step) => step.command.trim().isEmpty)) {
      setState(() => _error = '情景模式步骤不能为空，请填写或移除空白步骤');
      return;
    }
    final steps = normalizeVoiceSceneSteps(
      _newSteps.map((step) => step.command).toList(growable: false),
    );
    if (steps.isEmpty) {
      setState(() => _error = '请至少添加一个语音指令步骤');
      return;
    }
    setState(() {
      _scenes.removeWhere((scene) => scene.name == name);
      _scenes.add(_SceneState(name: name, steps: steps));
      _newNameController.clear();
      _newSteps.clear();
      _newStepController.clear();
      _error = null;
      _notice = null;
    });
  }

  void _moveStep(List<_TextStep> steps, int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= steps.length) return;
    setState(() {
      final item = steps.removeAt(index);
      steps.insert(target, item);
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_newSteps.any((step) => step.command.trim().isEmpty)) {
      setState(() => _error = '情景模式步骤不能为空，请填写或移除空白步骤');
      return;
    }
    var scenes = List<_SceneState>.from(_scenes);
    final pendingName = _newNameController.text.trim();
    final pendingInput = _newStepController.text.trim();
    var pendingSteps = normalizeVoiceSceneSteps(
      _newSteps.map((step) => step.command).toList(growable: false),
    );
    if (pendingInput.isNotEmpty) {
      pendingSteps = normalizeVoiceSceneSteps(<String>[
        ...pendingSteps,
        pendingInput,
      ]);
    }
    if (pendingName.isNotEmpty || pendingSteps.isNotEmpty) {
      if (pendingName.isEmpty) {
        setState(() => _error = '请填写情景模式名称');
        return;
      }
      if (pendingSteps.isEmpty) {
        setState(() => _error = '请至少添加一个语音指令步骤');
        return;
      }
      scenes = <_SceneState>[
        ...scenes.where((scene) => scene.name.trim() != pendingName),
        _SceneState(name: pendingName, steps: pendingSteps),
      ];
    }
    for (final scene in scenes) {
      final name = scene.name.trim();
      if (name.isEmpty) {
        setState(() => _error = '存在未命名情景模式，请删除该情景后再保存');
        return;
      }
      if (scene.steps.isEmpty) {
        setState(() => _error = '情景模式「$name」没有语音指令步骤，请添加或删除该情景后再保存');
        return;
      }
      if (scene.steps.any((step) => step.command.trim().isEmpty)) {
        setState(() => _error = '情景模式「$name」存在空白步骤，请填写或删除后再保存');
        return;
      }
    }
    final drafts = scenes
        .map(
          (scene) => VoiceSceneDraft(
            name: scene.name.trim(),
            steps: scene.steps
                .map((step) => step.command.trim())
                .toList(growable: false),
          ),
        )
        .toList(growable: false);
    final serialized = serializeVoiceScenes(drafts);
    final canonical = parseVoiceScenes(serialized);
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final values = baseVoiceVariableValues(widget.plugin);
      values['scenes'] = serialized;
      await widget.controller.saveVariables(widget.plugin.id, values);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _scenes = canonical
            .map((scene) => _SceneState(name: scene.name, steps: scene.steps))
            .toList(growable: true);
        _newNameController.clear();
        _newStepController.clear();
        _newSteps.clear();
        _notice = '已保存 ${canonical.length} 个情景模式';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = adminErrorMessage(e, '保存情景模式失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy =
        _saving || widget.controller.isBusy('variables:${widget.plugin.id}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _PanelHead(
          title: '情景模式（${_scenes.length}）',
          hint:
              '${_scenes.isNotEmpty ? '已配置 ${_scenes.length} 个情景模式。' : '还没有配置情景模式。'}'
              '一个情景模式包含若干按顺序执行的语音指令。对小爱说“观影模式”或“切换到观影模式”即可触发，并依次执行下面配置的所有步骤。',
        ),
        const SizedBox(height: 4),
        if (_scenes.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 4, bottom: 10),
            child: AdminHintText('还没有情景模式。'),
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              children: <Widget>[
                for (var s = 0; s < _scenes.length; s++) ...<Widget>[
                  _buildSceneEditor(_scenes[s], busy),
                  if (s != _scenes.length - 1) const SizedBox(height: 6),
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
                label: '情景模式名称',
                child: TextField(
                  controller: _newNameController,
                  enabled: !busy,
                  autocorrect: false,
                  onChanged: (_) => setState(() => _error = null),
                  decoration: const InputDecoration(hintText: '例如：观影模式'),
                ),
              ),
              const SizedBox(height: 10),
              AdminField(
                label: '语音指令步骤',
                child: TextField(
                  controller: _newStepController,
                  enabled: !busy,
                  autocorrect: false,
                  onSubmitted: (_) => _addDraftStep(),
                  onChanged: (_) => setState(() => _error = null),
                  decoration: const InputDecoration(hintText: '例如：关闭客厅的所有窗帘'),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: busy ? null : _addDraftStep,
                  child: const Text('添加步骤'),
                ),
              ),
              const SizedBox(height: 8),
              if (_newSteps.isEmpty)
                const AdminHintText('还没有添加步骤，请逐条填写指令并点击“添加步骤”。')
              else
                for (var i = 0; i < _newSteps.length; i++) ...<Widget>[
                  _StepEditorRow(
                    index: i,
                    entry: _newSteps[i],
                    enabled: !busy,
                    onChanged: (value) {
                      _newSteps[i].command = value;
                      if (_error != null) setState(() => _error = null);
                    },
                    onMoveUp: i == 0 ? null : () => _moveStep(_newSteps, i, -1),
                    onMoveDown: i == _newSteps.length - 1
                        ? null
                        : () => _moveStep(_newSteps, i, 1),
                    onRemove: busy
                        ? null
                        : () => setState(() => _newSteps.removeAt(i)),
                  ),
                  if (i != _newSteps.length - 1) const SizedBox(height: 4),
                ],
              if (_error != null) AdminFieldErrorText(_error!),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton(
                    onPressed: busy ? null : _addScene,
                    child: const Text('添加情景模式'),
                  ),
                  FilledButton(
                    onPressed: busy ? null : _save,
                    child: Text(_saving ? '保存中…' : '保存情景模式'),
                  ),
                ],
              ),
              if (_notice != null) ...<Widget>[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AdminSavedNotice(_notice!),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSceneEditor(_SceneState scene, bool busy) {
    return AdminNestedPanel(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      radius: 10,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  scene.name,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: context.appColors.ink,
                  ),
                ),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        _scenes.removeWhere((item) => item.name == scene.name);
                        _error = null;
                      }),
                style: TextButton.styleFrom(foregroundColor: context.appColors.clay),
                child: const Text('删除情景'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < scene.steps.length; i++) ...<Widget>[
            _StepEditorRow(
              index: i,
              entry: scene.steps[i],
              enabled: !busy,
              onChanged: (value) {
                scene.steps[i].command = value;
                if (_error != null) setState(() => _error = null);
              },
              onMoveUp: i == 0 || busy
                  ? null
                  : () => _moveStep(scene.steps, i, -1),
              onMoveDown: i == scene.steps.length - 1 || busy
                  ? null
                  : () => _moveStep(scene.steps, i, 1),
              onRemove: busy
                  ? null
                  : () => setState(() {
                      scene.steps.removeAt(i);
                      _error = null;
                    }),
            ),
            if (i != scene.steps.length - 1) const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }
}

class _StepEditorRow extends StatelessWidget {
  const _StepEditorRow({
    required this.index,
    required this.entry,
    required this.enabled,
    required this.onChanged,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
  });

  final int index;
  final _TextStep entry;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final input = TextFormField(
      key: ValueKey<int>(entry.id),
      initialValue: entry.command,
      enabled: enabled,
      autocorrect: false,
      style: TextStyle(fontSize: 12, color: context.appColors.ink),
      onChanged: onChanged,
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      ),
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        TextButton(
          onPressed: enabled ? onMoveUp : null,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            minimumSize: const Size(0, 26),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: context.appColors.pine700,
            textStyle: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          child: const Text('上移'),
        ),
        TextButton(
          onPressed: enabled ? onMoveDown : null,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            minimumSize: const Size(0, 26),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: context.appColors.pine700,
            textStyle: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          child: const Text('下移'),
        ),
        TextButton(
          onPressed: enabled ? onRemove : null,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            minimumSize: const Size(0, 26),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: context.appColors.clay,
            textStyle: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          child: const Text('删除'),
        ),
      ],
    );
    return Column(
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
            Expanded(child: input),
          ],
        ),
        Align(alignment: Alignment.centerRight, child: actions),
      ],
    );
  }
}

/// Edits `deviceAccessMode` / `deviceAccessList` for built-in plugins.
class VoiceAccessControlPanel extends StatefulWidget {
  const VoiceAccessControlPanel({
    super.key,
    required this.plugin,
    required this.controller,
  });

  final VoicePluginInfo plugin;
  final AdminVoiceController controller;

  @override
  State<VoiceAccessControlPanel> createState() =>
      _VoiceAccessControlPanelState();
}

class _VoiceAccessControlPanelState extends State<VoiceAccessControlPanel> {
  late String _mode;
  late Set<String> _selected;
  final TextEditingController _filterController = TextEditingController();
  String _filter = '';
  bool _saving = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _loadFromPlugin();
    _filterController.addListener(() {
      if (_filter == _filterController.text) return;
      setState(() => _filter = _filterController.text);
    });
  }

  @override
  void didUpdateWidget(covariant VoiceAccessControlPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plugin.id != widget.plugin.id) {
      _loadFromPlugin();
    }
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  void _loadFromPlugin() {
    _mode = parseVoiceDeviceAccessMode(
      widget.plugin.variableValues['deviceAccessMode'],
    );
    _selected = parseVoiceDeviceAccessList(
      widget.plugin.variableValues['deviceAccessList'],
    ).toSet();
  }

  Future<void> _save() async {
    if (_saving) return;
    final ids = _selected.toList(growable: false);
    if (_mode != 'all' && ids.isEmpty) {
      setState(() => _error = '请至少选择一个设备；不限制时请选择“不限制（允许所有设备）”');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final values = baseVoiceVariableValues(widget.plugin);
      values['deviceAccessMode'] = _mode == 'all' ? '' : _mode;
      values['deviceAccessList'] = _mode == 'all' ? '' : jsonEncode(ids);
      await widget.controller.saveVariables(widget.plugin.id, values);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _notice = _mode == 'all'
            ? '已保存：不限制设备（全部设备允许通过语音指令操作）'
            : _mode == 'whitelist'
            ? '已保存白名单（${ids.length} 个设备）'
            : '已保存黑名单（${ids.length} 个设备）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = adminErrorMessage(e, '保存访问控制失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final devices = controller.devicesFor(widget.plugin.id);
    final loading = controller.devicesLoadingFor(widget.plugin.id);
    final deviceError = controller.deviceErrorFor(widget.plugin.id);
    final aliases = parseVoiceDeviceAliases(
      widget.plugin.variableValues['aliases'],
      devices,
    );
    final keyword = _filter.trim().toLowerCase();
    final filtered = devices
        .where((device) {
          if (keyword.isEmpty) return true;
          final alias = aliases[device.entityId] ?? '';
          return device.name.toLowerCase().contains(keyword) ||
              device.entityId.toLowerCase().contains(keyword) ||
              alias.toLowerCase().contains(keyword);
        })
        .toList(growable: false);
    final busy = _saving || controller.isBusy('variables:${widget.plugin.id}');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _PanelHead(
          title: '设备访问控制',
          hint: '控制哪些设备允许通过语音指令操作。默认不限制（全部设备允许）；白名单与黑名单二选一，只能启用其中一种。',
          action: OutlinedButton.icon(
            onPressed: loading || busy
                ? null
                : () => controller
                      .loadDevices(widget.plugin.id)
                      .catchError((Object _) => const <VoicePluginDevice>[]),
            icon: loading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 15),
            label: Text(loading ? '加载中…' : '刷新列表'),
          ),
        ),
        if (deviceError != null) AdminFieldErrorText(deviceError),
        const SizedBox(height: 10),
        _AccessModeCard(
          title: '不限制',
          subtitle: '默认：全部设备都允许通过语音指令操作',
          selected: _mode == 'all',
          enabled: !busy,
          onTap: () => setState(() {
            _mode = 'all';
            _error = null;
            _notice = null;
          }),
        ),
        const SizedBox(height: 8),
        _AccessModeCard(
          title: '白名单',
          subtitle: '只有选中的设备允许通过语音指令操作',
          selected: _mode == 'whitelist',
          enabled: !busy,
          onTap: () => setState(() {
            _mode = 'whitelist';
            _error = null;
            _notice = null;
          }),
        ),
        const SizedBox(height: 8),
        _AccessModeCard(
          title: '黑名单',
          subtitle: '选中的设备不允许通过语音指令操作，其他设备仍允许',
          selected: _mode == 'blacklist',
          enabled: !busy,
          onTap: () => setState(() {
            _mode = 'blacklist';
            _error = null;
            _notice = null;
          }),
        ),
        const SizedBox(height: 12),
        if (_mode != 'all') ...<Widget>[
          AdminField(
            label: '搜索设备',
            child: TextField(
              controller: _filterController,
              enabled: !busy,
              autocorrect: false,
              decoration: const InputDecoration(hintText: '设备名称、设备标识/地址或别名'),
            ),
          ),
          const SizedBox(height: 8),
          if (devices.isEmpty)
            AdminHintText(loading ? '正在读取设备列表…' : '还没有读取到设备，请点击“刷新列表”加载设备。')
          else
            VoiceDeviceChecklist(
              devices: filtered,
              selectedIds: _selected,
              disabled: busy,
              emptyText: '没有匹配的设备。',
              aliasOf: (device) => aliases[device.entityId],
              onToggle: (entityId, selected) {
                setState(() {
                  if (selected) {
                    _selected.add(entityId);
                  } else {
                    _selected.remove(entityId);
                  }
                  _error = null;
                });
              },
            ),
          const SizedBox(height: 8),
          AdminHintText(
            _mode == 'whitelist'
                ? '白名单已选择 ${_selected.length} 个设备；只有这些设备允许通过语音指令操作。'
                : '黑名单已选择 ${_selected.length} 个设备；这些设备不允许通过语音指令操作。',
          ),
        ] else
          const AdminHintText('当前未限制设备，全部设备都允许通过语音指令操作和查询。'),
        if (_error != null) AdminFieldErrorText(_error!),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: busy ? null : _save,
            child: Text(_saving ? '保存中…' : '保存访问控制'),
          ),
        ),
        if (_notice != null) ...<Widget>[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: AdminSavedNotice(_notice!),
          ),
        ],
      ],
    );
  }
}

class _AccessModeCard extends StatelessWidget {
  const _AccessModeCard({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.paper.withValues(alpha: 0.86),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected ? context.appColors.pine600 : context.appColors.line,
          width: selected ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 18,
                  color: selected ? context.appColors.pine700 : context.appColors.lineStrong,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: context.appColors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.appColors.muted,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
