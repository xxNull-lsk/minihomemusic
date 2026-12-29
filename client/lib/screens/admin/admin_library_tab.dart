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
import 'playlist_dialogs.dart';

class AdminLibraryTab extends StatefulWidget {
  const AdminLibraryTab({super.key, required this.app, this.onOpenAi});

  final AppController app;
  final VoidCallback? onOpenAi;

  @override
  State<AdminLibraryTab> createState() => _AdminLibraryTabState();
}

class _AdminLibraryTabState extends State<AdminLibraryTab> {
  late final TextEditingController _musicPathController;
  late final TextEditingController _excludeController;
  final FocusNode _musicPathFocus = FocusNode();
  final FocusNode _excludeFocus = FocusNode();
  bool _migrateMusicFiles = false;
  bool _saving = false;
  String? _error;
  String? _notice;
  bool _foldersLoading = false;
  String? _foldersError;
  List<LocalFolderInfo> _folders = const <LocalFolderInfo>[];
  String _playlistSignature = '';
  bool _foldersReloadPending = false;

  @override
  void initState() {
    super.initState();
    final settings = widget.app.settings;
    _musicPathController = TextEditingController(text: settings.musicPath);
    _excludeController = TextEditingController(
      text: settings.excludeDirs.join(', '),
    );
    _playlistSignature = _playlistSignatureOf(widget.app);
    widget.app.addListener(_syncFromApp);
    unawaited(_loadFolders());
  }

  @override
  void dispose() {
    widget.app.removeListener(_syncFromApp);
    _musicPathController.dispose();
    _excludeController.dispose();
    _musicPathFocus.dispose();
    _excludeFocus.dispose();
    super.dispose();
  }

  String _playlistSignatureOf(AppController app) => app.playlists
      .map((playlist) => '${playlist.id}:${playlist.name}:${playlist.count}')
      .join('|');

  void _syncFromApp() {
    if (!mounted) return;
    final settings = widget.app.settings;
    if (!_musicPathFocus.hasFocus &&
        _musicPathController.text != settings.musicPath) {
      _musicPathController.text = settings.musicPath;
    }
    final excludes = settings.excludeDirs.join(', ');
    if (!_excludeFocus.hasFocus && _excludeController.text != excludes) {
      _excludeController.text = excludes;
    }
    final signature = _playlistSignatureOf(widget.app);
    if (signature != _playlistSignature) {
      _playlistSignature = signature;
      if (_foldersLoading) {
        _foldersReloadPending = true;
      } else {
        unawaited(_loadFolders());
      }
    }
    setState(() {});
  }

  List<String> _parseExcludes(String raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final part in raw.split(RegExp(r'[,，\n]'))) {
      final value = part.trim();
      if (value.isEmpty || !seen.add(value)) continue;
      result.add(value);
    }
    return result;
  }

  Future<void> _saveSettings() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final musicPath = _musicPathController.text.trim();
    if (musicPath.isEmpty) {
      setState(() => _error = '音乐目录不能为空');
      return;
    }
    final excludes = _parseExcludes(_excludeController.text);
    final oldPath = widget.app.settings.musicPath;
    final willMigrate = musicPath != oldPath && _migrateMusicFiles;
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final patch = <String, dynamic>{
        'music_path': musicPath,
        'exclude_dirs': excludes,
      };
      if (willMigrate) patch['migrate_music_files'] = true;
      final settings = await widget.app.patchSettings(patch);
      if (!mounted) return;
      _musicPathController.text = settings.musicPath;
      _excludeController.text = settings.excludeDirs.join(', ');
      setState(() {
        _saving = false;
        _migrateMusicFiles = false;
        _notice = willMigrate ? '设置已保存，原音乐目录文件已迁移' : '设置已保存';
      });
      widget.app.showMessage(willMigrate ? '设置已保存，已迁移原音乐目录文件' : '设置已保存');
      unawaited(widget.app.reloadPlaylists().catchError((Object _) {}));
      unawaited(_loadFolders());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = adminErrorMessage(e, '保存曲库设置失败');
      });
    }
  }

  Future<void> _loadFolders() async {
    if (!mounted || _foldersLoading) return;
    setState(() {
      _foldersLoading = true;
      _foldersError = null;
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
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _foldersLoading = false;
        _foldersReloadPending = false;
        _foldersError = adminErrorMessage(e, '读取文件夹歌单失败');
      });
    }
  }

  Future<void> _createFolder() async {
    final created = await showCreateFolderPlaylistDialog(context, widget.app);
    if (created && mounted) {
      await _loadFolders();
    }
  }

  Future<void> _uploadTracks() async {
    await showUploadTracksDialog(context, widget.app);
    if (mounted) await _loadFolders();
  }

  Future<void> _renameFolder(LocalFolderInfo folder) async {
    final renamed = await showRenameFolderPlaylistDialog(
      context,
      widget.app,
      id: folder.id,
      initialName: folder.name,
    );
    if (renamed && mounted) {
      await _loadFolders();
    }
  }

  Future<void> _deleteFolder(LocalFolderInfo folder) async {
    final deleted = await showDeleteFolderPlaylistDialog(
      context,
      widget.app,
      id: folder.id,
      name: folder.name,
      trackCount: folder.trackCount,
    );
    if (deleted && mounted) {
      await _loadFolders();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final settings = app.settings;
    final status = app.libraryStatus;
    final musicPathDirty =
        _musicPathController.text.trim() != settings.musicPath.trim();
    final localFolders = _folders
        .where(
          (folder) =>
              !isAIThemeFolderName(folder.name, settings.aiRecommendThemes),
        )
        .toList(growable: false);
    final aiManagedCount = _folders.length - localFolders.length;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 2, bottom: 24),
      child: SectionCard(
        title: '本地曲库',
        subtitle: 'MiniHomeMusic 会递归扫描音乐目录，一级子文件夹会自动成为歌单。',
        trailing: AdminStatusPill(
          label: '${status.tracks} 首歌曲',
          tone: status.scanning ? AdminTone.warning : AdminTone.neutral,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (_error != null) AdminFieldErrorText(_error!),
            if (_notice != null) ...<Widget>[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: AdminSavedNotice(_notice!),
              ),
            ],
            if (_error != null || _notice != null) const SizedBox(height: 12),
            AdminFormGrid(
              children: <Widget>[
                AdminField(
                  label: '音乐目录',
                  hint: '支持 mp3、flac、m4a、wav、ogg、opus、aac 等常见格式。',
                  child: TextField(
                    controller: _musicPathController,
                    focusNode: _musicPathFocus,
                    enabled: !_saving,
                    autocorrect: false,
                    onChanged: (_) => setState(() {
                      _error = null;
                      _notice = null;
                    }),
                    decoration: const InputDecoration(
                      hintText: './music 或 /mnt/music',
                    ),
                  ),
                ),
                AdminField(
                  label: '忽略的文件夹',
                  hint: '用逗号分隔，扫描时会跳过这些文件夹。',
                  child: TextField(
                    controller: _excludeController,
                    focusNode: _excludeFocus,
                    enabled: !_saving,
                    autocorrect: false,
                    onChanged: (_) => setState(() => _error = null),
                    decoration: const InputDecoration(
                      hintText: 'tmp, cache, @eaDir',
                    ),
                  ),
                ),
              ],
            ),
            if (musicPathDirty) ...<Widget>[
              const SizedBox(height: 14),
              AdminToggleField(
                title: '迁移原音乐目录下的文件',
                subtitle:
                    '保存时会把原目录“${settings.musicPath.isEmpty ? './music' : settings.musicPath}”中的歌曲和子文件夹移动到新目录；不勾选则只切换音乐目录，原文件保留在原处。',
                value: _migrateMusicFiles,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _migrateMusicFiles = value),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: _saving ? null : _saveSettings,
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
                  label: Text(_saving ? '保存中…' : '保存曲库设置'),
                ),
                OutlinedButton.icon(
                  onPressed: status.scanning ? null : app.refreshLibrary,
                  icon: status.scanning
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 17),
                  label: Text(status.scanning ? '扫描中…' : '重新扫描'),
                ),
                AdminHintText(
                  status.scanning
                      ? '正在扫描音乐目录…'
                      : status.error != null && status.error!.isNotEmpty
                      ? '上次扫描失败：${status.error}'
                      : '最近扫描：${formatDateTime(status.lastScan)}',
                ),
              ],
            ),
            const SizedBox(height: 20),
            const Divider(height: 1),
            const SizedBox(height: 18),
            LayoutBuilder(
              builder: (context, constraints) {
                final copy = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: const <Widget>[
                    AdminSubSectionTitle('本地文件夹歌单'),
                    SizedBox(height: 4),
                    AdminHintText('音乐目录下的一级子文件夹；可改名、删除或新增'),
                  ],
                );
                final buttons = Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    OutlinedButton.icon(
                      onPressed: _uploadTracks,
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: const Text('上传歌曲'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _createFolder,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('新增文件夹歌单'),
                    ),
                  ],
                );
                if (constraints.maxWidth < 480) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      copy,
                      const SizedBox(height: 10),
                      buttons,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: copy),
                    const SizedBox(width: 12),
                    buttons,
                  ],
                );
              },
            ),
            if (aiManagedCount > 0) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 2,
                runSpacing: 2,
                children: <Widget>[
                  AdminHintText(
                    '另有 $aiManagedCount 个 AI 推荐主题歌单已从本地文件夹歌单中移出，请在',
                  ),
                  TextButton(
                    onPressed: widget.onOpenAi,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('「AI 推荐」'),
                  ),
                  const AdminHintText('中管理或刷新。'),
                ],
              ),
            ],
            const SizedBox(height: 12),
            if (_foldersError != null) ...<Widget>[
              AdminFieldErrorText(_foldersError!),
              const SizedBox(height: 8),
            ],
            if (_foldersLoading && localFolders.isEmpty)
              const AdminHintText('正在读取文件夹歌单…')
            else if (localFolders.isEmpty)
              AdminHintText(
                aiManagedCount > 0
                    ? '没有其它本地文件夹歌单，可点击“新增文件夹歌单”创建。'
                    : '还没有本地文件夹歌单，可点击“新增文件夹歌单”创建。',
              )
            else
              for (var i = 0; i < localFolders.length; i++) ...<Widget>[
                _FolderRow(
                  folder: localFolders[i],
                  onRename: () => _renameFolder(localFolders[i]),
                  onDelete: () => _deleteFolder(localFolders[i]),
                ),
                if (i != localFolders.length - 1) const SizedBox(height: 8),
              ],
          ],
        ),
      ),
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.folder,
    required this.onRename,
    required this.onDelete,
  });

  final LocalFolderInfo folder;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final meta = <String>[
      '${folder.trackCount} 首歌曲',
      if (folder.totalDuration > 0)
        '总时长 ${formatTotalDuration(folder.totalDuration)}',
      '总大小 ${formatBytes(folder.totalSize)}',
      '创建于 ${formatDateTime(folder.createdAt)}',
    ].join(' · ');
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          folder.name,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: context.appColors.ink,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          meta,
          style: TextStyle(
            fontSize: 11.5,
            color: context.appColors.muted,
            height: 1.45,
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 4,
      runSpacing: 4,
      children: <Widget>[
        TextButton(onPressed: onRename, child: const Text('改名')),
        TextButton(
          onPressed: onDelete,
          style: TextButton.styleFrom(foregroundColor: context.appColors.clay),
          child: const Text('删除'),
        ),
      ],
    );
    return AdminNestedPanel(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      radius: 12,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 480) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                info,
                const SizedBox(height: 4),
                Align(alignment: Alignment.centerLeft, child: actions),
              ],
            );
          }
          return Row(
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
