import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../state/admin_common.dart';
import '../../state/app_controller.dart';
import '../../theme.dart';
import '../../utils/ai_themes.dart';
import '../../utils/format.dart';
import '../../widgets/common.dart';
import 'admin_widgets.dart';
import 'ai_theme_dialogs.dart';

class AdminAiTab extends StatefulWidget {
  const AdminAiTab({super.key, required this.app});

  final AppController app;

  @override
  State<AdminAiTab> createState() => _AdminAiTabState();
}

class _AdminAiTabState extends State<AdminAiTab> {
  late final TextEditingController _apiUrlController;
  late final TextEditingController _modelController;
  final TextEditingController _apiKeyController = TextEditingController();
  final FocusNode _apiUrlFocus = FocusNode();
  final FocusNode _modelFocus = FocusNode();

  bool _aiSelectEnabled = false;
  List<AIRecommendTheme> _themes = const <AIRecommendTheme>[];
  List<LocalFolderInfo> _folders = const <LocalFolderInfo>[];
  bool _foldersLoading = false;
  bool _foldersReloadPending = false;
  String _playlistSignature = '';
  bool _configDirty = false;
  bool _saving = false;
  bool _testing = false;
  String? _error;
  String? _recommendBusy;
  ({bool ok, String text})? _testResult;

  @override
  void initState() {
    super.initState();
    final settings = widget.app.settings;
    _apiUrlController = TextEditingController(text: settings.aiApiUrl);
    _modelController = TextEditingController(text: settings.aiModel);
    _aiSelectEnabled = settings.aiSelectEnabled;
    _themes = List<AIRecommendTheme>.from(settings.aiRecommendThemes);
    _playlistSignature = _playlistSignatureOf(widget.app);
    widget.app.addListener(_syncFromApp);
    unawaited(_loadFolders());
  }

  @override
  void dispose() {
    widget.app.removeListener(_syncFromApp);
    _apiUrlController.dispose();
    _modelController.dispose();
    _apiKeyController.dispose();
    _apiUrlFocus.dispose();
    _modelFocus.dispose();
    super.dispose();
  }

  String _playlistSignatureOf(AppController app) => app.playlists
      .map((playlist) => '${playlist.id}:${playlist.name}:${playlist.count}')
      .join('|');

  void _syncFromApp() {
    if (!mounted) return;
    final settings = widget.app.settings;
    final signature = _playlistSignatureOf(widget.app);
    if (signature != _playlistSignature) {
      _playlistSignature = signature;
      if (_foldersLoading) {
        _foldersReloadPending = true;
      } else {
        unawaited(_loadFolders());
      }
    }
    setState(() {
      _themes = List<AIRecommendTheme>.from(settings.aiRecommendThemes);
      if (!_configDirty) {
        if (!_apiUrlFocus.hasFocus &&
            _apiUrlController.text != settings.aiApiUrl) {
          _apiUrlController.text = settings.aiApiUrl;
        }
        if (!_modelFocus.hasFocus &&
            _modelController.text != settings.aiModel) {
          _modelController.text = settings.aiModel;
        }
        _aiSelectEnabled = settings.aiSelectEnabled;
      }
    });
  }

  Future<void> _loadFolders() async {
    if (!mounted || _foldersLoading) return;
    setState(() {
      _foldersLoading = true;
    });
    try {
      while (true) {
        final folders = await widget.app.loadLibraryFolders();
        if (!mounted) return;
        if (!_foldersReloadPending) {
          setState(() {
            _folders = folders;
            _foldersLoading = false;
            _playlistSignature = _playlistSignatureOf(widget.app);
          });
          return;
        }
        _foldersReloadPending = false;
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _foldersLoading = false;
        _foldersReloadPending = false;
      });
      // Folder info is only used for the optional "delete playlist" checkbox.
    }
  }

  void _markConfigDirty() {
    if (_configDirty && _error == null) return;
    setState(() {
      _configDirty = true;
      _error = null;
    });
  }

  Future<Settings> _persistSettings({
    List<AIRecommendTheme>? themesOverride,
    bool silent = false,
  }) async {
    if (_saving) {
      throw const FormatException('正在保存，请稍候');
    }
    final api = widget.app.api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    final themes = themesOverride ?? _themes;
    final patch = <String, dynamic>{
      'ai_select_enabled': _aiSelectEnabled,
      'ai_api_url': _apiUrlController.text.trim(),
      'ai_model': _modelController.text.trim(),
      'ai_recommend_themes': themes
          .map((theme) => theme.toJson())
          .toList(growable: false),
    };
    final apiKey = _apiKeyController.text.trim();
    if (apiKey.isNotEmpty) patch['ai_api_key'] = apiKey;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final settings = await widget.app.patchSettings(patch);
      if (!mounted) return settings;
      _apiUrlController.text = settings.aiApiUrl;
      _modelController.text = settings.aiModel;
      _apiKeyController.clear();
      setState(() {
        _saving = false;
        _configDirty = false;
        _aiSelectEnabled = settings.aiSelectEnabled;
        _themes = List<AIRecommendTheme>.from(settings.aiRecommendThemes);
      });
      if (!silent) widget.app.showMessage('AI 设置已保存');
      return settings;
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = adminErrorMessage(e, '保存 AI 设置失败');
        });
      }
      rethrow;
    }
  }

  Future<void> _saveConfig() async {
    try {
      await _persistSettings();
    } catch (_) {
      // Error is shown inline.
    }
  }

  Future<void> _testAI() async {
    if (_testing) return;
    final api = widget.app.api;
    if (api == null) {
      widget.app.showMessage('尚未连接服务器', error: true);
      return;
    }
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final result = await api.testAI(
        aiApiUrl: _apiUrlController.text,
        aiApiKey: _apiKeyController.text,
        aiModel: _modelController.text,
      );
      if (!mounted) return;
      final parts = <String>[
        result.message.isEmpty ? '连接成功' : result.message,
        if (result.model.isNotEmpty) '模型：${result.model}',
        if (result.latencyMs > 0) '${result.latencyMs}ms',
        if (result.reply.isNotEmpty) '回复：${result.reply}',
      ];
      setState(() {
        _testing = false;
        _testResult = (ok: true, text: parts.join(' · '));
      });
      widget.app.showMessage('AI 配置检测成功');
    } catch (e) {
      if (!mounted) return;
      final message = adminErrorMessage(e, 'AI 配置检测失败');
      setState(() {
        _testing = false;
        _testResult = (ok: false, text: message);
      });
      widget.app.showMessage(message, error: true);
    }
  }

  Future<void> _addTheme() async {
    if (_saving) return;
    final result = await showAiThemeEditorDialog(
      context,
      existingThemes: _themes,
      onSave: (theme) async {
        await _persistSettings(
          themesOverride: <AIRecommendTheme>[..._themes, theme],
          silent: true,
        );
      },
    );
    if (result == null || !mounted) return;
    widget.app.showMessage('AI 推荐主题「${result.name}」已添加');
    unawaited(widget.app.reloadPlaylists().catchError((Object _) {}));
    unawaited(_loadFolders());
  }

  Future<void> _editTheme(AIRecommendTheme theme) async {
    if (_saving) return;
    final result = await showAiThemeEditorDialog(
      context,
      editing: theme,
      existingThemes: _themes,
      onSave: (updated) async {
        final next = _themes
            .map((item) => item.id == updated.id ? updated : item)
            .toList(growable: false);
        await _persistSettings(themesOverride: next, silent: true);
      },
    );
    if (result == null || !mounted) return;
    widget.app.showMessage('AI 推荐主题「${result.name}」已保存');
    unawaited(widget.app.reloadPlaylists().catchError((Object _) {}));
    unawaited(_loadFolders());
  }

  Future<void> _deleteTheme(AIRecommendTheme theme) async {
    if (_saving || _recommendBusy != null) return;
    final choice = await showDeleteAiThemeDialog(
      context,
      theme: theme,
      allThemes: _themes,
      folders: _folders,
    );
    if (choice == null || !mounted) return;
    final next = _themes
        .where((item) => item.id != theme.id)
        .toList(growable: false);
    try {
      await _persistSettings(themesOverride: next, silent: true);
    } catch (e) {
      widget.app.showMessage(adminErrorMessage(e, '删除 AI 推荐主题失败'), error: true);
      return;
    }
    var folderDeleted = false;
    if (choice.deleteFolder) {
      final folder = themeDeleteFolderInfo(theme, _folders);
      if (folder != null) {
        try {
          await widget.app.deleteFolderPlaylist(folder.id);
          folderDeleted = true;
        } catch (e) {
          widget.app.showMessage(
            '主题已删除，但歌单删除失败：${adminErrorMessage(e, '删除歌单失败')}',
            error: true,
          );
        }
      }
    }
    if (!mounted) return;
    if (folderDeleted) {
      widget.app.showMessage('AI 推荐主题「${theme.name}」及歌单已删除');
    } else {
      widget.app.showMessage('AI 推荐主题「${theme.name}」已删除');
    }
    unawaited(widget.app.reloadPlaylists().catchError((Object _) {}));
    unawaited(_loadFolders());
  }

  Future<void> _refresh({String? themeId}) async {
    if (_recommendBusy != null || _saving) return;
    final key = themeId ?? 'all';
    setState(() {
      _recommendBusy = key;
      _error = null;
    });
    try {
      if (_configDirty) {
        await _persistSettings(silent: true);
      }
      final result = await widget.app.refreshSmartRecommendations(
        themeId: themeId,
      );
      if (!mounted) return;
      widget.app.showMessage(
        result.message.isNotEmpty ? result.message : '智能推荐已刷新',
        error: result.failed > 0 && result.added == 0,
      );
      unawaited(_loadFolders());
    } catch (e) {
      if (!mounted) return;
      widget.app.showMessage(adminErrorMessage(e, '刷新智能推荐失败'), error: true);
    } finally {
      if (mounted) {
        setState(() => _recommendBusy = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.app.settings;
    final busy = _saving || _recommendBusy != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 2, bottom: 24),
      child: SectionCard(
        title: 'AI 自动选歌与智能推荐',
        subtitle:
            '填写支持 OpenAI 格式的 AI 服务后，可以在语音自动下载前让 AI 帮我们挑选最匹配的歌曲，还可以按计划推荐热门歌曲并保存到主题文件夹。',
        trailing: AdminStatusPill(
          label: _aiSelectEnabled ? '已启用' : '未启用',
          tone: _aiSelectEnabled ? AdminTone.success : AdminTone.neutral,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (_error != null) ...<Widget>[
              AdminFieldErrorText(_error!),
              const SizedBox(height: 10),
            ],
            AdminFormGrid(
              children: <Widget>[
                AdminField(
                  label: 'AI 接口地址',
                  hint: '填写完整的接口地址；如果只填到 /v1，会自动补全后面的地址。',
                  child: TextField(
                    controller: _apiUrlController,
                    focusNode: _apiUrlFocus,
                    enabled: !_saving,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    onChanged: (_) => _markConfigDirty(),
                    decoration: const InputDecoration(
                      hintText: 'https://api.openai.com/v1/chat/completions',
                    ),
                  ),
                ),
                AdminField(
                  label: '模型名称',
                  hint: '填写服务提供方要求的模型名称。',
                  child: TextField(
                    controller: _modelController,
                    focusNode: _modelFocus,
                    enabled: !_saving,
                    autocorrect: false,
                    onChanged: (_) => _markConfigDirty(),
                    decoration: const InputDecoration(
                      hintText: '例如：gpt-4o-mini、deepseek-chat',
                    ),
                  ),
                ),
                AdminField(
                  label: '接口密钥',
                  labelTrailing: settings.aiApiKeySet
                      ? const AdminSavedNotice('已保存')
                      : null,
                  hint: '接口密钥只保存在这台设备上，保存后不会在页面上显示。',
                  child: TextField(
                    controller: _apiKeyController,
                    enabled: !_saving,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) => _markConfigDirty(),
                    decoration: InputDecoration(
                      hintText: settings.aiApiKeySet
                          ? '留空保持不变'
                          : '输入接口密钥（本地模型可留空）',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: _testing ? null : _testAI,
                  icon: _testing
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_rounded, size: 17),
                  label: Text(_testing ? '检测中…' : '检测'),
                ),
                if (_testResult != null)
                  Text(
                    _testResult!.text,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _testResult!.ok
                          ? context.appColors.pine700
                          : context.appColors.clay,
                      height: 1.45,
                    ),
                  )
                else
                  const AdminHintText(
                    '检测会使用当前填写的接口地址、模型名称和接口密钥（留空时使用已保存的值）发送一条短消息。',
                  ),
              ],
            ),
            const SizedBox(height: 14),
            AdminToggleField(
              title: '启用 AI 自动选歌',
              subtitle:
                  '仅影响语音口令触发的自动搜索下载：AI 会从候选中选出最匹配歌曲并优先尝试下载；AI 暂时不可用时会改用本地规则挑选，AI 明确表示没有合适歌曲时不会下载。',
              value: _aiSelectEnabled,
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _aiSelectEnabled = value;
                      _configDirty = true;
                      _error = null;
                    }),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: _saving ? null : _saveConfig,
                  icon: _saving
                      ? SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: context.appColors.ink,
                          ),
                        )
                      : const Icon(Icons.save_outlined, size: 17),
                  label: Text(_saving ? '保存中…' : '保存 AI 设置'),
                ),
                const AdminHintText('修改后点击保存；新增或修改主题时会自动保存当前 AI 设置。'),
              ],
            ),
            const SizedBox(height: 20),
            const Divider(height: 1),
            const SizedBox(height: 18),
            LayoutBuilder(
              builder: (context, constraints) {
                final heading = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: const <Widget>[
                    AdminSubSectionTitle('AI 推荐主题'),
                    SizedBox(height: 4),
                    AdminHintText(
                      '每个主题独立设置个人喜好、下载目录、定时周期、最大歌曲数量、是否启用定时和语音唤醒命令；达到最大歌曲数量后该歌单不再推荐新歌。AI 推荐主题对应的歌单会在歌单列表中显示 AI 标识，不重复出现在本地文件夹歌单列表中，请在此处统一修改主题、更换下载目录或刷新歌单。',
                    ),
                  ],
                );
                final addButton = OutlinedButton.icon(
                  onPressed: busy ? null : _addTheme,
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('新增主题'),
                );
                if (constraints.maxWidth < 500) {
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
            const SizedBox(height: 12),
            if (_themes.isEmpty)
              const AdminHintText('还没有 AI 推荐主题，点击“新增主题”创建。')
            else
              for (var i = 0; i < _themes.length; i++) ...<Widget>[
                _ThemeCard(
                  theme: _themes[i],
                  index: i,
                  busy: busy,
                  refreshing: _recommendBusy == _themes[i].id,
                  onRefresh: () => _refresh(themeId: _themes[i].id),
                  onEdit: () => _editTheme(_themes[i]),
                  onDelete: () => _deleteTheme(_themes[i]),
                ),
                if (i != _themes.length - 1) const SizedBox(height: 8),
              ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: busy || _themes.isEmpty ? null : () => _refresh(),
                  icon: _recommendBusy == 'all'
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(_recommendBusy == 'all' ? '推荐刷新中…' : '立即刷新全部主题'),
                ),
                const AdminHintText(
                  '会先自动保存当前设置，再调用已配置的 AI 接口并下载到各主题目录，可能需要几分钟。语音说“刷新智能推荐歌单”也会刷新全部主题。',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.theme,
    required this.index,
    required this.busy,
    required this.refreshing,
    required this.onRefresh,
    required this.onEdit,
    required this.onDelete,
  });

  final AIRecommendTheme theme;
  final int index;
  final bool busy;
  final bool refreshing;
  final VoidCallback onRefresh;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final name = theme.name.trim().isEmpty ? '未命名主题' : theme.name.trim();
    final meta = <String>[
      '下载目录：${theme.directory.trim().isEmpty ? '未设置' : theme.directory.trim()}',
      '定时计划：${formatThemeSchedule(theme)}',
      '创建时间：${theme.createdAt.trim().isEmpty ? '未记录' : formatDateTime(theme.createdAt)}',
      '最后刷新时间：${theme.lastRefreshedAt.trim().isEmpty ? '尚未刷新' : formatDateTime(theme.lastRefreshedAt)}',
      '每次 ${theme.count} 首',
      '最多 ${theme.maxSongs} 首',
      '语音命令：${theme.voiceCommand.trim().isEmpty ? '未设置' : theme.voiceCommand.trim()}',
      if (theme.keywords.trim().isNotEmpty) '个人喜好：${theme.keywords.trim()}',
    ];
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              '#${index + 1} $name',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: context.appColors.ink,
              ),
            ),
            AdminStatusPill(
              label: theme.scheduleEnabled ? '定时已启用' : '定时未启用',
              tone: theme.scheduleEnabled
                  ? AdminTone.success
                  : AdminTone.neutral,
            ),
          ],
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: <Widget>[
            for (final item in meta)
              Text(
                item,
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.appColors.muted,
                  height: 1.45,
                ),
              ),
          ],
        ),
      ],
    );
    final actions = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        TextButton.icon(
          onPressed: busy ? null : onRefresh,
          icon: refreshing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded, size: 15),
          label: Text(refreshing ? '刷新中…' : '立即刷新'),
        ),
        OutlinedButton(
          onPressed: busy ? null : onEdit,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 34),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            textStyle: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: const Text('修改'),
        ),
        TextButton(
          onPressed: busy ? null : onDelete,
          style: TextButton.styleFrom(foregroundColor: context.appColors.clay),
          child: const Text('删除'),
        ),
      ],
    );
    return AdminNestedPanel(
      padding: const EdgeInsets.all(14),
      radius: 14,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                info,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerLeft, child: actions),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: info),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}
