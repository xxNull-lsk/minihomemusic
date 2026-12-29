import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/admin_models.dart';
import '../../models/models.dart';
import '../../state/admin_common.dart';
import '../../state/admin_voice_controller.dart';
import '../../theme.dart';
import '../../utils/format.dart';
import '../../utils/voice_config.dart';
import '../../widgets/common.dart';
import 'admin_widgets.dart';
import 'voice_config_panels.dart';

enum _DetailTab { basic, config, commands, help }

String _variableGroupName(PluginVariable variable) =>
    (variable.group ?? '').trim();

String _pluginConnectionKey(VoicePluginInfo plugin) {
  final entries =
      plugin.variableValues.entries
          .where(
            (entry) =>
                entry.key != 'aliases' &&
                entry.key != 'groups' &&
                entry.key != 'scenes' &&
                entry.key != 'deviceAccessMode' &&
                entry.key != 'deviceAccessList',
          )
          .toList(growable: false)
        ..sort((a, b) => a.key.compareTo(b.key));
  return entries.map((entry) => '${entry.key}=${entry.value}').join('\n');
}

/// Inline full-page voice plugin detail matching the web detail page.
class AdminVoiceDetailView extends StatefulWidget {
  const AdminVoiceDetailView({
    super.key,
    required this.plugin,
    required this.controller,
    required this.onBack,
  });

  final VoicePluginInfo plugin;
  final AdminVoiceController controller;
  final VoidCallback onBack;

  @override
  State<AdminVoiceDetailView> createState() => _AdminVoiceDetailViewState();
}

class _AdminVoiceDetailViewState extends State<AdminVoiceDetailView> {
  late _DetailTab _detailTab;
  String _configSection = '';
  late final Map<String, TextEditingController> _variableControllers;
  String? _varsSavingKey;
  String? _varsError;
  String? _varsNotice;
  String? _loadedPluginId;
  String? _loadedConnectionKey;

  bool get _hasConfig => widget.plugin.hasConfig;

  List<PluginVariable> get _configVariables {
    final canListDevices = widget.plugin.supportsListDevices;
    return widget.plugin.variables
        .where(
          (variable) =>
              !(canListDevices &&
                  (variable.key == 'aliases' ||
                      variable.key == 'groups' ||
                      variable.key == 'scenes')),
        )
        .toList(growable: false);
  }

  List<_VariableGroup> get _variableGroups {
    final groups = <_VariableGroup>[];
    for (final variable in _configVariables) {
      final name = _variableGroupName(variable);
      _VariableGroup? group;
      for (final item in groups) {
        if (item.name == name) {
          group = item;
          break;
        }
      }
      if (group == null) {
        group = _VariableGroup(name: name, variables: <PluginVariable>[]);
        groups.add(group);
      }
      group.variables.add(variable);
    }
    return groups;
  }

  bool get _supportsAccess =>
      widget.plugin.supportsListDevices &&
      voicePluginHasAccessControl(widget.plugin);

  List<AdminTabItem<String>> get _configTabs {
    final tabs = <AdminTabItem<String>>[
      for (final group in _variableGroups)
        AdminTabItem<String>(
          value: 'vars:${group.name.isEmpty ? 'default' : group.name}',
          label: group.name.isEmpty ? '基本配置' : group.name,
        ),
    ];
    if (widget.plugin.supportsListDevices) {
      final count = widget.controller.devicesFor(widget.plugin.id).length;
      tabs.add(
        AdminTabItem<String>(
          value: 'devices',
          label: count > 0 ? '设备与别名（$count）' : '设备与别名',
        ),
      );
      tabs.add(
        AdminTabItem<String>(
          value: 'groups',
          label:
              '设备组（${parseVoiceDeviceGroups(widget.plugin.variableValues['groups']).length}）',
        ),
      );
      tabs.add(
        AdminTabItem<String>(
          value: 'scenes',
          label:
              '情景模式（${parseVoiceScenes(widget.plugin.variableValues['scenes']).length}）',
        ),
      );
    }
    if (_supportsAccess) {
      tabs.add(const AdminTabItem<String>(value: 'access', label: '访问控制'));
    }
    return tabs;
  }

  @override
  void initState() {
    super.initState();
    _variableControllers = <String, TextEditingController>{};
    _initForPlugin();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ensureDevicesLoaded();
    });
  }

  @override
  void didUpdateWidget(covariant AdminVoiceDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plugin.id != widget.plugin.id) {
      _disposeVariableControllers();
      _initForPlugin();
    } else {
      _syncVariableControllers();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ensureDevicesLoaded();
    });
  }

  @override
  void dispose() {
    _disposeVariableControllers();
    super.dispose();
  }

  void _initForPlugin() {
    _detailTab = _hasConfig ? _DetailTab.config : _DetailTab.basic;
    _configSection = _configTabs.isEmpty ? '' : _configTabs.first.value;
    _varsError = null;
    _varsNotice = null;
    _varsSavingKey = null;
    _loadedPluginId = null;
    _loadedConnectionKey = null;
    _syncVariableControllers();
  }

  void _disposeVariableControllers() {
    for (final controller in _variableControllers.values) {
      controller.dispose();
    }
    _variableControllers.clear();
  }

  void _syncVariableControllers() {
    final allowed = _configVariables.map((variable) => variable.key).toSet();
    final stale = _variableControllers.keys
        .where((key) => !allowed.contains(key))
        .toList(growable: false);
    for (final key in stale) {
      _variableControllers.remove(key)?.dispose();
    }
    for (final variable in _configVariables) {
      _variableControllers.putIfAbsent(
        variable.key,
        () => TextEditingController(
          text: widget.plugin.variableValues[variable.key] ?? '',
        ),
      );
    }
  }

  void _ensureDevicesLoaded() {
    final plugin = widget.plugin;
    if (!plugin.supportsListDevices) return;
    final connectionKey = _pluginConnectionKey(plugin);
    if (_loadedPluginId == plugin.id && _loadedConnectionKey == connectionKey) {
      return;
    }
    if (widget.controller.devicesLoadingFor(plugin.id)) {
      _loadedPluginId = plugin.id;
      _loadedConnectionKey = connectionKey;
      return;
    }
    _loadedPluginId = plugin.id;
    _loadedConnectionKey = connectionKey;
    unawaited(
      widget.controller
          .loadDevices(plugin.id)
          .catchError((Object _) => const <VoicePluginDevice>[]),
    );
  }

  Future<void> _saveVariableGroup(_VariableGroup group) async {
    if (_varsSavingKey != null) return;
    final key = 'vars:${group.name.isEmpty ? 'default' : group.name}';
    setState(() {
      _varsSavingKey = key;
      _varsError = null;
      _varsNotice = null;
    });
    try {
      final values = baseVoiceVariableValues(widget.plugin);
      for (final variable in group.variables) {
        values[variable.key] = _variableControllers[variable.key]?.text ?? '';
      }
      final saved = await widget.controller.saveVariables(
        widget.plugin.id,
        values,
      );
      if (!mounted) return;
      final connectionChanged =
          _pluginConnectionKey(saved) != _loadedConnectionKey;
      setState(() {
        _varsSavingKey = null;
        _varsNotice = '插件配置已保存';
      });
      if (connectionChanged && saved.supportsListDevices) {
        _loadedConnectionKey = _pluginConnectionKey(saved);
        unawaited(
          widget.controller
              .loadDevices(saved.id)
              .catchError((Object _) => const <VoicePluginDevice>[]),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _varsSavingKey = null;
        _varsError = adminErrorMessage(e, '保存语音插件配置失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final plugin = widget.plugin;
    final tabs = <AdminTabItem<_DetailTab>>[
      const AdminTabItem<_DetailTab>(value: _DetailTab.basic, label: '基本信息'),
      if (_hasConfig)
        const AdminTabItem<_DetailTab>(value: _DetailTab.config, label: '插件配置'),
      AdminTabItem<_DetailTab>(
        value: _DetailTab.commands,
        label: '语音指令（${plugin.commands.length}）',
      ),
      const AdminTabItem<_DetailTab>(value: _DetailTab.help, label: '配置帮助'),
    ];
    final statusLabel = plugin.error.trim().isNotEmpty
        ? '加载失败'
        : plugin.enabled
        ? '已启用'
        : '已停用';
    final statusTone = plugin.error.trim().isNotEmpty
        ? AdminTone.error
        : plugin.enabled
        ? AdminTone.success
        : AdminTone.neutral;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.onBack,
            style: TextButton.styleFrom(
              foregroundColor: context.appColors.inkSoft,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            ),
            icon: const Icon(Icons.arrow_back_rounded, size: 17),
            label: const Text('返回语音插件'),
          ),
        ),
        const SizedBox(height: 8),
        SectionCard(
          title: plugin.name.isNotEmpty ? plugin.name : plugin.id,
          subtitle: <String>[
            plugin.version.isNotEmpty ? '版本 ${plugin.version}' : '未声明版本',
            if (plugin.author.trim().isNotEmpty) '作者 ${plugin.author.trim()}',
          ].join(' · '),
          trailing: AdminStatusPill(label: statusLabel, tone: statusTone),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AdminPillTabs<_DetailTab>(
                items: tabs,
                value: _detailTab,
                onChanged: (value) => setState(() {
                  _detailTab = value;
                  _varsError = null;
                  _varsNotice = null;
                }),
              ),
              const SizedBox(height: 16),
              switch (_detailTab) {
                _DetailTab.basic => _buildBasicTab(plugin),
                _DetailTab.config => _buildConfigTab(plugin),
                _DetailTab.commands => _buildCommandsTab(plugin),
                _DetailTab.help => _buildHelpTab(plugin),
              },
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBasicTab(VoicePluginInfo plugin) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (plugin.description.trim().isNotEmpty)
          Text(
            plugin.description.trim(),
            style: TextStyle(
              fontSize: 12.5,
              color: context.appColors.inkSoft,
              height: 1.65,
            ),
          ),
        if (plugin.error.trim().isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          AdminFieldErrorText(plugin.error.trim()),
        ],
        const SizedBox(height: 14),
        AdminNestedPanel(
          dashed: true,
          child: AdminFormGrid(
            columnWidth: 480,
            spacing: 16,
            runSpacing: 12,
            children: <Widget>[
              _MetaItem(label: '插件标识', value: plugin.id),
              _MetaItem(
                label: '插件来源',
                value: plugin.builtin
                    ? '内置插件${plugin.builtinVersion.isNotEmpty ? '（当前内置版本 v${plugin.builtinVersion}）' : ''}'
                    : '用户安装',
              ),
              _MetaItem(
                label: '插件文件',
                value: plugin.fileName.isEmpty ? '未命名' : plugin.fileName,
              ),
              if (plugin.updateCheckUrl.trim().isNotEmpty)
                _MetaItem(
                  label: '更新检查地址（updateCheckUrl）',
                  value: plugin.updateCheckUrl.trim(),
                ),
              _MetaItem(label: '最近更新', value: formatDateTime(plugin.updatedAt)),
              _MetaItem(
                label: '安装时间',
                value: formatDateTime(plugin.installedAt),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const AdminHintText('需要修改或删除插件，请返回语音插件列表后操作。'),
      ],
    );
  }

  Widget _buildConfigTab(VoicePluginInfo plugin) {
    final configTabs = _configTabs;
    if (configTabs.isEmpty) {
      return const AdminHintText('此插件没有声明可配置项。');
    }
    final active = configTabs.any((tab) => tab.value == _configSection)
        ? _configSection
        : configTabs.first.value;
    final Widget body;
    if (active.startsWith('vars:')) {
      final key = active.substring('vars:'.length);
      final groupName = key == 'default' ? '' : key;
      final group = _variableGroups.firstWhere(
        (item) => (item.name.isEmpty ? 'default' : item.name) == key,
        orElse: () => _VariableGroup(name: groupName, variables: const []),
      );
      body = _buildVariableGroupBody(group, active);
    } else if (active == 'devices') {
      body = VoiceDeviceAliasesPanel(
        key: ValueKey<String>('aliases-${plugin.id}'),
        plugin: plugin,
        controller: widget.controller,
      );
    } else if (active == 'groups') {
      body = VoiceDeviceGroupsPanel(
        key: ValueKey<String>('groups-${plugin.id}'),
        plugin: plugin,
        controller: widget.controller,
      );
    } else if (active == 'scenes') {
      body = VoiceScenesPanel(
        key: ValueKey<String>('scenes-${plugin.id}'),
        plugin: plugin,
        controller: widget.controller,
      );
    } else {
      body = VoiceAccessControlPanel(
        key: ValueKey<String>('access-${plugin.id}'),
        plugin: plugin,
        controller: widget.controller,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AdminPillTabs<String>(
          items: configTabs,
          value: active,
          subtabs: true,
          onChanged: (value) => setState(() {
            _configSection = value;
            _varsError = null;
            _varsNotice = null;
          }),
        ),
        const SizedBox(height: 16),
        body,
      ],
    );
  }

  Widget _buildVariableGroupBody(_VariableGroup group, String sectionKey) {
    final saving = _varsSavingKey == sectionKey;
    final busy =
        _varsSavingKey != null ||
        widget.controller.isBusy('variables:${widget.plugin.id}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const AdminSubSectionTitle('插件配置'),
        const SizedBox(height: 4),
        const AdminHintText('保存后，这些设置会在执行对应语音指令时交给插件使用。'),
        const SizedBox(height: 12),
        AdminFormGrid(
          children: <Widget>[
            for (final variable in group.variables)
              AdminField(
                key: ValueKey<String>('${widget.plugin.id}-${variable.key}'),
                label: variable.name?.trim().isNotEmpty == true
                    ? variable.name!.trim()
                    : variable.key,
                hint: variable.hint,
                child: TextField(
                  controller: _variableControllers.putIfAbsent(
                    variable.key,
                    () => TextEditingController(
                      text: widget.plugin.variableValues[variable.key] ?? '',
                    ),
                  ),
                  enabled: !busy,
                  obscureText: variable.type == 'password',
                  autocorrect: false,
                  enableSuggestions: variable.type != 'password',
                  minLines: variable.type == 'textarea' ? 3 : 1,
                  maxLines: variable.type == 'textarea' ? 6 : 1,
                  style: variable.type == 'textarea'
                      ? const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          height: 1.55,
                        )
                      : TextStyle(fontSize: 13, color: context.appColors.ink),
                  onChanged: (_) {
                    if (_varsError != null) {
                      setState(() => _varsError = null);
                    }
                  },
                  decoration: InputDecoration(
                    hintText: variable.hint ?? variable.key,
                  ),
                ),
              ),
          ],
        ),
        if (_varsError != null) AdminFieldErrorText(_varsError!),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: busy ? null : () => _saveVariableGroup(group),
            child: Text(saving ? '保存中…' : '保存插件配置'),
          ),
        ),
        if (_varsNotice != null) ...<Widget>[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: AdminSavedNotice(_varsNotice!),
          ),
        ],
      ],
    );
  }

  Widget _buildCommandsTab(VoicePluginInfo plugin) {
    if (plugin.commands.isEmpty) {
      return const AdminHintText('该插件未声明语音指令。');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const AdminSubSectionTitle('能对它说的语音操作'),
        const SizedBox(height: 4),
        const AdminHintText(
          '下面每项是一类能听懂的操作。先看“作用”，再把“示例口令”里的任意一句说给小爱音箱；同一项里的标签只是不同说法，任选一句即可。',
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < plugin.commands.length; i++) ...<Widget>[
          AdminNestedPanel(
            padding: const EdgeInsets.all(12),
            radius: 10,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: Text(
                        '作用',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: context.appColors.muted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        plugin.commands[i].description.trim().isNotEmpty
                            ? plugin.commands[i].description.trim()
                            : plugin.commands[i].id,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: context.appColors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                if (plugin.commands[i].examples.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    '示例口令（任选一句）：',
                    style: TextStyle(fontSize: 11, color: context.appColors.muted),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final example in plugin.commands[i].examples)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: context.appColors.jadeSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            example,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: context.appColors.pine700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (plugin.commands[i].id.isNotEmpty ||
                    plugin.commands[i].match.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(top: 4),
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: Text(
                      '高级：指令标识与匹配规则（一般不用看）',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.appColors.muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    children: <Widget>[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            SelectableText(
                              '指令标识：${plugin.commands[i].id}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.appColors.inkSoft,
                              ),
                            ),
                            if (plugin.commands[i].match.trim().isNotEmpty)
                              SelectableText(
                                '匹配规则：${plugin.commands[i].match.trim()}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: context.appColors.muted,
                                  height: 1.45,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (i != plugin.commands.length - 1) const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildHelpTab(VoicePluginInfo plugin) {
    final help = plugin.help;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const AdminSubSectionTitle('配置帮助'),
        const SizedBox(height: 8),
        if (help != null && help.intro.trim().isNotEmpty) ...<Widget>[
          Text(
            help.intro.trim(),
            style: TextStyle(
              fontSize: 12.5,
              color: context.appColors.inkSoft,
              height: 1.65,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (help != null)
          for (final section in help.sections) ...<Widget>[
            if (section.title.trim().isNotEmpty) ...<Widget>[
              AdminSubSectionTitle(section.title.trim()),
              const SizedBox(height: 5),
            ],
            for (final item in section.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Icon(
                        Icons.circle,
                        size: 4,
                        color: context.appColors.muted,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        item,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.appColors.inkSoft,
                          height: 1.55,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
          ],
        if (help == null) ...<Widget>[
          if (plugin.description.trim().isNotEmpty) ...<Widget>[
            Text(
              plugin.description.trim(),
              style: TextStyle(
                fontSize: 12.5,
                color: context.appColors.inkSoft,
                height: 1.65,
              ),
            ),
            const SizedBox(height: 10),
          ],
          const AdminHintText('该插件没有提供详细使用说明，可以先查看“基本信息”“插件配置”和“语音指令”标签页。'),
        ],
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: plugin.script.trim().isEmpty
                ? null
                : () => copyTextWithToast(
                    context,
                    plugin.script,
                    message: '插件脚本已复制',
                  ),
            icon: const Icon(Icons.copy_rounded, size: 15),
            label: const Text('复制插件脚本'),
          ),
        ),
      ],
    );
  }
}

class _VariableGroup {
  _VariableGroup({required this.name, required this.variables});

  final String name;
  final List<PluginVariable> variables;
}

class _MetaItem extends StatelessWidget {
  const _MetaItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          style: TextStyle(fontSize: 10.5, color: context.appColors.muted),
        ),
        const SizedBox(height: 2),
        SelectableText(
          value.trim().isEmpty ? '—' : value,
          style: TextStyle(
            fontSize: 11.5,
            color: context.appColors.inkSoft,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}
