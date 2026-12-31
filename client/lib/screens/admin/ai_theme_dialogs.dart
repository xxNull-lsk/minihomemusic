import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../state/admin_common.dart';
import '../../theme.dart';
import '../../utils/ai_themes.dart';
import '../../utils/format.dart';
import 'admin_widgets.dart';

Future<AIRecommendTheme?> showAiThemeEditorDialog(
  BuildContext context, {
  AIRecommendTheme? editing,
  required List<AIRecommendTheme> existingThemes,
  required Future<void> Function(AIRecommendTheme theme) onSave,
}) async {
  return showDialog<AIRecommendTheme>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _AiThemeEditorDialog(
      editing: editing,
      existingThemes: existingThemes,
      onSave: onSave,
    ),
  );
}

Future<({bool deleteFolder})?> showDeleteAiThemeDialog(
  BuildContext context, {
  required AIRecommendTheme theme,
  required List<AIRecommendTheme> allThemes,
  required List<LocalFolderInfo> folders,
}) {
  return showDialog<({bool deleteFolder})>(
    context: context,
    builder: (context) => _DeleteAiThemeDialog(
      theme: theme,
      allThemes: allThemes,
      folders: folders,
    ),
  );
}

class _ThemeModalFrame extends StatelessWidget {
  const _ThemeModalFrame({
    required this.title,
    required this.subtitle,
    required this.child,
    required this.actions,
  });

  final String title;
  final String subtitle;
  final Widget child;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width < 700 ? size.width - 24 : 620.0;
    return Dialog(
      backgroundColor: context.appColors.paper,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: context.appColors.line),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width,
          maxHeight: size.height * 0.9,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                title,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: context.appColors.ink,
                ),
              ),
              const SizedBox(height: 8),
              AdminHintText(subtitle),
              const SizedBox(height: 14),
              child,
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: actions,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AiThemeEditorDialog extends StatefulWidget {
  const _AiThemeEditorDialog({
    required this.editing,
    required this.existingThemes,
    required this.onSave,
  });

  final AIRecommendTheme? editing;
  final List<AIRecommendTheme> existingThemes;
  final Future<void> Function(AIRecommendTheme theme) onSave;

  @override
  State<_AiThemeEditorDialog> createState() => _AiThemeEditorDialogState();
}

class _AiThemeEditorDialogState extends State<_AiThemeEditorDialog> {
  late final AIRecommendTheme _initial;
  late final TextEditingController _nameController;
  late final TextEditingController _keywordsController;
  late final TextEditingController _directoryController;
  late final TextEditingController _countController;
  late final TextEditingController _maxSongsController;
  late final TextEditingController _voiceController;
  late final TextEditingController _timeController;
  late final TextEditingController _intervalController;
  late final TextEditingController _startDateController;
  late String _scheduleMode;
  late bool _scheduleEnabled;
  late Set<int> _weekdays;
  bool _saving = false;
  String? _error;

  bool get _editing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    _initial = widget.editing ?? defaultNewTheme(widget.existingThemes);
    _nameController = TextEditingController(text: _initial.name);
    _keywordsController = TextEditingController(text: _initial.keywords);
    _directoryController = TextEditingController(text: _initial.directory);
    _countController = TextEditingController(text: '${_initial.count}');
    _maxSongsController = TextEditingController(text: '${_initial.maxSongs}');
    _voiceController = TextEditingController(text: _initial.voiceCommand);
    _timeController = TextEditingController(
      text: _initial.scheduleTime.isEmpty ? '08:00' : _initial.scheduleTime,
    );
    _intervalController = TextEditingController(
      text:
          '${_initial.scheduleIntervalDays > 0 ? _initial.scheduleIntervalDays : 2}',
    );
    _startDateController = TextEditingController(
      text: _initial.scheduleStartDate.isEmpty
          ? localDateInputValue()
          : _initial.scheduleStartDate,
    );
    _scheduleMode =
        ['daily', 'weekdays', 'interval'].contains(_initial.scheduleMode)
        ? _initial.scheduleMode
        : 'daily';
    _scheduleEnabled = _initial.scheduleEnabled;
    _weekdays = _initial.scheduleWeekdays.isEmpty
        ? <int>{1, 3, 5}
        : _initial.scheduleWeekdays.toSet();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _keywordsController.dispose();
    _directoryController.dispose();
    _countController.dispose();
    _maxSongsController.dispose();
    _voiceController.dispose();
    _timeController.dispose();
    _intervalController.dispose();
    _startDateController.dispose();
    super.dispose();
  }

  void _onNameChanged(String value) {
    setState(() {
      _directoryController.text = value;
      _voiceController.text = '刷新本地$value';
      _error = null;
    });
  }

  Future<void> _pickStartDate() async {
    final current =
        DateTime.tryParse(_startDateController.text.trim()) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _startDateController.text = localDateInputValue(picked);
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写主题名称');
      return;
    }
    final directory = _directoryController.text.trim().isEmpty
        ? name
        : _directoryController.text.trim();
    final voiceCommand = _voiceController.text.trim().isEmpty
        ? '刷新本地$name'
        : _voiceController.text.trim();
    final scheduleMode = _scheduleMode;
    final weekdays = _weekdays.toList()..sort();
    final intervalDays = int.tryParse(_intervalController.text.trim());
    final startDate = _startDateController.text.trim();
    final count = int.tryParse(_countController.text.trim());
    final maxSongs = int.tryParse(_maxSongsController.text.trim());
    final scheduleTime = _timeController.text.trim().isEmpty
        ? '08:00'
        : _timeController.text.trim();

    if (scheduleMode == 'weekdays' && weekdays.isEmpty) {
      setState(() => _error = '请至少选择一个定时星期');
      return;
    }
    if (scheduleMode == 'interval' &&
        (intervalDays == null || intervalDays < 1 || intervalDays > 365)) {
      setState(() => _error = '间隔天数需为 1-365 的整数');
      return;
    }
    if (scheduleMode == 'interval' && startDate.isEmpty) {
      setState(() => _error = '请选择间隔定时的开始日期');
      return;
    }
    if (scheduleMode == 'interval' && !validThemeDate(startDate)) {
      setState(() => _error = '开始日期格式应为 yyyy-MM-dd');
      return;
    }
    if (count == null || count < 1 || count > 30) {
      setState(() => _error = '每次推荐数量需为 1-30 的整数');
      return;
    }
    if (maxSongs == null || maxSongs < 1 || maxSongs > 9999) {
      setState(() => _error = '最大歌曲数量需为 1-9999 的整数');
      return;
    }
    if (!validateThemeClockTimes(scheduleTime)) {
      setState(() => _error = '定时时间格式应为 HH:MM，例如 08:00');
      return;
    }
    final duplicate = widget.existingThemes.any(
      (theme) =>
          !(_editing && theme.id == _initial.id) &&
          theme.name.trim().toLowerCase() == name.toLowerCase(),
    );
    if (duplicate) {
      setState(() => _error = '已存在同名主题，请更换主题名称');
      return;
    }
    final duplicateDir = widget.existingThemes.any(
      (theme) =>
          !(_editing && theme.id == _initial.id) &&
          theme.directory.trim().toLowerCase() == directory.toLowerCase(),
    );
    if (duplicateDir) {
      setState(() => _error = '下载目录与其他主题重复，请更换下载目录');
      return;
    }
    final duplicateVoice = widget.existingThemes.any(
      (theme) =>
          !(_editing && theme.id == _initial.id) &&
          theme.voiceCommand.trim().toLowerCase() == voiceCommand.toLowerCase(),
    );
    if (duplicateVoice) {
      setState(() => _error = '语音唤醒命令与其他主题重复，请更换');
      return;
    }
    final cleaned = AIRecommendTheme(
      id: _initial.id,
      name: name,
      keywords: _keywordsController.text.trim(),
      directory: directory,
      scheduleTime: scheduleTime,
      scheduleMode: scheduleMode,
      scheduleWeekdays: scheduleMode == 'weekdays' ? weekdays : const <int>[],
      scheduleIntervalDays: intervalDays ?? 2,
      scheduleStartDate: scheduleMode == 'interval' ? startDate : '',
      voiceCommand: voiceCommand,
      count: count,
      maxSongs: maxSongs,
      scheduleEnabled: _scheduleEnabled,
      createdAt: _initial.createdAt,
      lastRefreshedAt: _initial.lastRefreshedAt,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(cleaned);
      if (mounted) Navigator.of(context).pop(cleaned);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = adminErrorMessage(
          e,
          _editing ? '保存 AI 推荐主题失败' : '添加 AI 推荐主题失败',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheduleTimeField = AdminField(
      label: '定时时间',
      hint: '本地时间 HH:MM，多个时间用逗号分隔。',
      child: TextField(
        controller: _timeController,
        enabled: !_saving,
        autocorrect: false,
        onChanged: (_) => setState(() => _error = null),
        decoration: const InputDecoration(hintText: '08:00'),
      ),
    );
    return _ThemeModalFrame(
      title: _editing ? '修改 AI 推荐主题' : '新增 AI 推荐主题',
      subtitle: '每个主题独立设置下载目录、定时周期、个人喜好、最大歌曲数量与语音唤醒命令，保存设置后生效。',
      actions: <Widget>[
        OutlinedButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? '保存中…' : (_editing ? '保存修改' : '添加主题')),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AdminFormGrid(
            columnWidth: 500,
            children: <Widget>[
              AdminField(
                label: '主题名称',
                hint: '修改主题名称时，下载目录与语音唤醒命令会自动同步更新。',
                child: TextField(
                  controller: _nameController,
                  enabled: !_saving,
                  autofocus: true,
                  autocorrect: false,
                  onChanged: _onNameChanged,
                  decoration: const InputDecoration(hintText: '例如：轻音乐'),
                ),
              ),
              AdminField(
                label: '个人喜好信息',
                hint: '用于引导 AI 在该主题下的推荐方向，留空则按主题名称推荐。',
                child: TextField(
                  controller: _keywordsController,
                  enabled: !_saving,
                  autocorrect: false,
                  onChanged: (_) => setState(() => _error = null),
                  decoration: const InputDecoration(
                    hintText: '例如：钢琴、久石让、放松、90年代',
                  ),
                ),
              ),
              AdminField(
                label: '下载目录',
                hint: '相对于音乐目录，默认与主题名称相同；每个主题目录需不同。',
                child: TextField(
                  controller: _directoryController,
                  enabled: !_saving,
                  autocorrect: false,
                  onChanged: (_) => setState(() => _error = null),
                  decoration: const InputDecoration(
                    hintText: '默认与主题名称相同，例如：轻音乐',
                  ),
                ),
              ),
              AdminField(
                label: '每次推荐数量',
                hint: '每次最多 30 首；已缓存的同歌名/歌手歌曲不会重复下载。',
                child: TextField(
                  controller: _countController,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() => _error = null),
                  decoration: const InputDecoration(hintText: '8'),
                ),
              ),
              AdminField(
                label: '最大歌曲数量',
                hint: '默认 50 首；歌单达到该数量后不再推荐新歌。',
                child: TextField(
                  controller: _maxSongsController,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() => _error = null),
                  decoration: const InputDecoration(hintText: '50'),
                ),
              ),
              AdminField(
                label: '语音唤醒命令',
                hint: '对音箱说该命令即可单独刷新此主题；各主题命令不能重复。',
                child: TextField(
                  controller: _voiceController,
                  enabled: !_saving,
                  autocorrect: false,
                  onChanged: (_) => setState(() => _error = null),
                  decoration: InputDecoration(
                    hintText:
                        '例如：刷新本地${_nameController.text.trim().isEmpty ? '轻音乐' : _nameController.text.trim()}',
                  ),
                ),
              ),
              scheduleTimeField,
            ],
          ),
          const SizedBox(height: 14),
          AdminToggleField(
            title: '启用定时刷新',
            subtitle: '开启后会按下方重复方式和定时时间自动调用 AI 推荐并下载到主题目录。',
            value: _scheduleEnabled,
            onChanged: _saving
                ? null
                : (value) => setState(() => _scheduleEnabled = value),
          ),
          const SizedBox(height: 14),
          AdminField(
            label: '重复方式',
            child: DropdownButtonFormField<String>(
              key: ValueKey<String>('theme-mode-$_scheduleMode'),
              initialValue: _scheduleMode,
              style: TextStyle(fontSize: 13, color: context.appColors.ink),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(value: 'daily', child: Text('每天')),
                DropdownMenuItem<String>(
                  value: 'weekdays',
                  child: Text('指定星期'),
                ),
                DropdownMenuItem<String>(
                  value: 'interval',
                  child: Text('间隔天数'),
                ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _scheduleMode = value ?? 'daily';
                      _error = null;
                    }),
            ),
          ),
          if (_scheduleMode == 'weekdays') ...<Widget>[
            const SizedBox(height: 12),
            Text(
              '选择星期',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: context.appColors.inkSoft,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final day in kThemeWeekdayOptions)
                  FilterChip(
                    label: Text(day.label),
                    selected: _weekdays.contains(day.value),
                    onSelected: _saving
                        ? null
                        : (selected) => setState(() {
                            if (selected) {
                              _weekdays.add(day.value);
                            } else {
                              _weekdays.remove(day.value);
                            }
                            _error = null;
                          }),
                  ),
              ],
            ),
          ],
          if (_scheduleMode == 'interval') ...<Widget>[
            const SizedBox(height: 12),
            AdminFormGrid(
              columnWidth: 500,
              children: <Widget>[
                AdminField(
                  label: '间隔天数',
                  hint: '每隔 N 天执行一次，1-365 天。',
                  child: TextField(
                    controller: _intervalController,
                    enabled: !_saving,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() => _error = null),
                    decoration: const InputDecoration(hintText: '2'),
                  ),
                ),
                AdminField(
                  label: '开始日期',
                  hint: '从该日期起按间隔天数计算执行日。',
                  child: TextField(
                    controller: _startDateController,
                    enabled: !_saving,
                    autocorrect: false,
                    onChanged: (_) => setState(() => _error = null),
                    decoration: InputDecoration(
                      hintText: 'yyyy-MM-dd',
                      suffixIcon: IconButton(
                        tooltip: '选择日期',
                        onPressed: _saving ? null : _pickStartDate,
                        icon: const Icon(
                          Icons.calendar_today_rounded,
                          size: 17,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (_error != null) AdminFieldErrorText(_error!),
        ],
      ),
    );
  }
}

class _DeleteAiThemeDialog extends StatefulWidget {
  const _DeleteAiThemeDialog({
    required this.theme,
    required this.allThemes,
    required this.folders,
  });

  final AIRecommendTheme theme;
  final List<AIRecommendTheme> allThemes;
  final List<LocalFolderInfo> folders;

  @override
  State<_DeleteAiThemeDialog> createState() => _DeleteAiThemeDialogState();
}

class _DeleteAiThemeDialogState extends State<_DeleteAiThemeDialog> {
  bool _deleteFolder = false;

  @override
  Widget build(BuildContext context) {
    final folder = themeDeleteFolderInfo(widget.theme, widget.folders);
    final eligible = themeDeleteFolderEligible(widget.theme, widget.allThemes);
    final deleteFolder = eligible && _deleteFolder;
    return _ThemeModalFrame(
      title: '删除 AI 推荐主题？',
      subtitle: '确定删除 AI 推荐主题「${widget.theme.name}」吗？删除后该主题的语音命令将不再刷新。',
      actions: <Widget>[
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          style: deleteFolder
              ? solidFilledButtonStyle(
                  background: context.appColors.clay,
                  foreground: readableOnColor(context.appColors.clay),
                )
              : null,
          onPressed: () =>
              Navigator.of(context).pop((deleteFolder: deleteFolder)),
          child: Text(deleteFolder ? '删除主题和歌单' : '删除主题'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (folder != null) ...<Widget>[
            AdminToggleField(
              title: '同时删除歌单「${folder.name}」',
              subtitle: eligible
                  ? '该歌单当前有 ${folder.trackCount} 首歌曲（${formatBytes(folder.totalSize)}），删除后歌曲文件无法恢复。'
                  : '该主题使用多级目录，或歌单目录与其他主题共用，无法单独删除歌单。',
              value: deleteFolder,
              onChanged: eligible
                  ? (value) => setState(() => _deleteFolder = value)
                  : null,
            ),
          ] else
            const AdminHintText('该主题尚未生成对应的歌单目录，删除主题不会影响其它文件。'),
        ],
      ),
    );
  }
}
