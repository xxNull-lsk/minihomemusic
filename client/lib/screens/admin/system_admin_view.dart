import 'dart:async';

import 'package:flutter/material.dart';

import '../../state/admin_binding_controller.dart';
import '../../state/admin_logs_controller.dart';
import '../../state/admin_maintenance_controller.dart';
import '../../state/admin_plugins_controller.dart';
import '../../state/admin_voice_controller.dart';
import '../../state/app_controller.dart';
import '../../theme.dart';
import 'admin_ai_tab.dart';
import 'admin_binding_tab.dart';
import 'admin_library_tab.dart';
import 'admin_logs_tab.dart';
import 'admin_maintenance_tab.dart';
import 'admin_plugins_tab.dart';
import 'admin_voice_tab.dart';

enum AdminSection { binding, library, plugins, voice, ai, logs, maintenance }

extension AdminSectionMeta on AdminSection {
  String get label {
    switch (this) {
      case AdminSection.binding:
        return '账号绑定';
      case AdminSection.library:
        return '本地曲库';
      case AdminSection.plugins:
        return '下载插件';
      case AdminSection.voice:
        return '语音插件';
      case AdminSection.ai:
        return 'AI 推荐';
      case AdminSection.logs:
        return '系统日志';
      case AdminSection.maintenance:
        return '访问与维护';
    }
  }

  IconData get icon {
    switch (this) {
      case AdminSection.binding:
        return Icons.link_rounded;
      case AdminSection.library:
        return Icons.library_music_rounded;
      case AdminSection.plugins:
        return Icons.extension_rounded;
      case AdminSection.voice:
        return Icons.record_voice_over_rounded;
      case AdminSection.ai:
        return Icons.auto_awesome_rounded;
      case AdminSection.logs:
        return Icons.receipt_long_rounded;
      case AdminSection.maintenance:
        return Icons.build_circle_outlined;
    }
  }
}

class SystemAdminView extends StatefulWidget {
  const SystemAdminView({super.key, required this.app, this.sectionNotifier});

  final AppController app;
  final ValueNotifier<AdminSection>? sectionNotifier;

  @override
  State<SystemAdminView> createState() => _SystemAdminViewState();
}

class _SystemAdminViewState extends State<SystemAdminView> {
  late final AdminBindingController _binding;
  late final AdminPluginsController _plugins;
  late final AdminVoiceController _voice;
  late final AdminLogsController _logs;
  late final AdminMaintenanceController _maintenance;

  final Set<AdminSection> _initialized = <AdminSection>{};
  AdminSection _section = AdminSection.binding;
  bool _voiceDetailOpen = false;

  @override
  void initState() {
    super.initState();
    _binding = AdminBindingController(widget.app);
    _plugins = AdminPluginsController(widget.app);
    _voice = AdminVoiceController(widget.app);
    _logs = AdminLogsController(widget.app);
    _maintenance = AdminMaintenanceController(widget.app);
    widget.sectionNotifier?.addListener(_onSectionRequested);
    final initialSection = widget.sectionNotifier?.value;
    if (initialSection != null) _section = initialSection;
    _loadSection(_section);
  }

  @override
  void didUpdateWidget(covariant SystemAdminView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sectionNotifier != widget.sectionNotifier) {
      oldWidget.sectionNotifier?.removeListener(_onSectionRequested);
      widget.sectionNotifier?.addListener(_onSectionRequested);
      _onSectionRequested();
    }
  }

  @override
  void dispose() {
    widget.sectionNotifier?.removeListener(_onSectionRequested);
    _binding.dispose();
    _plugins.dispose();
    _voice.dispose();
    _logs.dispose();
    _maintenance.dispose();
    super.dispose();
  }

  void _onSectionRequested() {
    if (!mounted) return;
    final section = widget.sectionNotifier?.value;
    if (section != null) _select(section);
  }

  void _loadSection(AdminSection section) {
    switch (section) {
      case AdminSection.binding:
      case AdminSection.library:
      case AdminSection.ai:
        break;
      case AdminSection.plugins:
        if (_initialized.add(section)) {
          unawaited(_plugins.init());
        }
        break;
      case AdminSection.voice:
        if (_initialized.add(section)) {
          unawaited(_voice.init());
        }
        break;
      case AdminSection.logs:
        if (_initialized.add(section)) {
          unawaited(_logs.init());
        }
        break;
      case AdminSection.maintenance:
        if (_initialized.add(section)) {
          unawaited(_maintenance.init());
        }
        break;
    }
  }

  void _select(AdminSection section) {
    if (_section == section) return;
    setState(() {
      _section = section;
      _voiceDetailOpen = false;
    });
    _loadSection(section);
  }

  void _setVoiceDetailOpen(bool open) {
    if (_voiceDetailOpen == open) return;
    setState(() => _voiceDetailOpen = open);
  }

  Widget _buildPages() {
    return IndexedStack(
      index: _section.index,
      children: <Widget>[
        AdminBindingTab(app: widget.app, controller: _binding),
        AdminLibraryTab(
          app: widget.app,
          onOpenAi: () => _select(AdminSection.ai),
        ),
        AdminPluginsTab(app: widget.app, controller: _plugins),
        AdminVoiceTab(
          app: widget.app,
          controller: _voice,
          onDetailChanged: _setVoiceDetailOpen,
        ),
        AdminAiTab(app: widget.app),
        AdminLogsTab(app: widget.app, controller: _logs),
        AdminMaintenanceTab(app: widget.app, controller: _maintenance),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Matches the web settings page: a 200px category card on desktop and a
        // horizontally scrolling category card on narrow screens, with the
        // category content filling the remaining page width. Voice plugin
        // details replace the whole settings layout (including the category
        // navigation), like the web detail page.
        final wide = constraints.maxWidth >= 760;
        final horizontalPadding = wide ? 24.0 : 12.0;
        // Keep the widget tree shape stable when the detail page hides the
        // category navigation so AdminVoiceTab's state (the selected plugin)
        // is preserved instead of being recreated on every toggle.
        if (wide) {
          return Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              _voiceDetailOpen ? 14 : 18,
              horizontalPadding,
              0,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(
                      width: _voiceDetailOpen ? 0 : 200,
                      child: _voiceDetailOpen
                          ? const SizedBox.shrink()
                          : _AdminNavCard(section: _section, onSelect: _select),
                    ),
                    SizedBox(width: _voiceDetailOpen ? 0 : 18),
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        child: _buildPages(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              height: _voiceDetailOpen ? 0 : null,
              child: _voiceDetailOpen
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalPadding,
                        12,
                        horizontalPadding,
                        0,
                      ),
                      child: _AdminNavCard(
                        section: _section,
                        onSelect: _select,
                        horizontal: true,
                      ),
                    ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
                child: _buildPages(),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AdminNavCard extends StatelessWidget {
  const _AdminNavCard({
    required this.section,
    required this.onSelect,
    this.horizontal = false,
  });

  final AdminSection section;
  final ValueChanged<AdminSection> onSelect;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final items = AdminSection.values
        .map(
          (item) => _AdminNavItem(
            section: item,
            selected: item == section,
            onTap: () => onSelect(item),
          ),
        )
        .toList(growable: false);

    final card = Container(
      padding: EdgeInsets.all(horizontal ? 6 : 8),
      decoration: BoxDecoration(
        color: context.appColors.paper.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(horizontal ? 14 : 16),
        border: Border.all(color: context.appColors.line),
        boxShadow: context.appColors.isFlat
            ? const <BoxShadow>[]
            : <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
      ),
      child: horizontal
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (var i = 0; i < items.length; i++) ...<Widget>[
                    items[i],
                    if (i != items.length - 1) const SizedBox(width: 6),
                  ],
                ],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (var i = 0; i < items.length; i++) ...<Widget>[
                  items[i],
                  if (i != items.length - 1) const SizedBox(height: 4),
                ],
              ],
            ),
    );
    return card;
  }
}

class _AdminNavItem extends StatelessWidget {
  const _AdminNavItem({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final AdminSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Material(
      color: selected ? colors.selectedTile : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      elevation: selected && !colors.isFlat ? 1.5 : 0,
      shadowColor: colors.pine950.withValues(alpha: 0.22),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        hoverColor: colors.pine700.withValues(alpha: 0.06),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                section.icon,
                size: 17,
                color: selected
                    ? colors.onSelectedTile
                    : colors.inkSoft.withValues(alpha: 0.8),
              ),
              const SizedBox(width: 9),
              Text(
                section.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? colors.onSelectedTile : colors.inkSoft,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
