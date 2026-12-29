import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../state/admin_common.dart';
import '../../state/app_controller.dart';
import '../../theme.dart';
import '../../utils/format.dart';
import 'admin_widgets.dart';

Future<bool> showCreateFolderPlaylistDialog(
  BuildContext context,
  AppController controller,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => _FolderNameDialog(
      controller: controller,
      mode: _FolderDialogMode.create,
    ),
  );
  return result == true;
}

Future<bool> showRenameFolderPlaylistDialog(
  BuildContext context,
  AppController controller, {
  required String id,
  required String initialName,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => _FolderNameDialog(
      controller: controller,
      mode: _FolderDialogMode.rename,
      folderId: id,
      initialName: initialName,
    ),
  );
  return result == true;
}

Future<bool> showDeleteFolderPlaylistDialog(
  BuildContext context,
  AppController controller, {
  required String id,
  required String name,
  required int trackCount,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => _DeleteFolderDialog(
      controller: controller,
      folderId: id,
      folderName: name,
      trackCount: trackCount,
    ),
  );
  return result == true;
}

Future<bool> showTrackTransferDialog(
  BuildContext context,
  AppController controller, {
  required Track track,
  required bool move,
  required List<Playlist> targets,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => _TrackTransferDialog(
      controller: controller,
      track: track,
      move: move,
      targets: targets,
    ),
  );
  return result == true;
}

Future<bool> showDeleteTrackDialog(
  BuildContext context,
  AppController controller, {
  required Track track,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) =>
        _DeleteTrackDialog(controller: controller, track: track),
  );
  return result == true;
}

Future<bool> showUploadTracksDialog(
  BuildContext context,
  AppController controller, {
  String? initialPlaylistId,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _UploadTracksDialog(
      controller: controller,
      initialPlaylistId: initialPlaylistId,
    ),
  );
  return result == true;
}

class _ModalFrame extends StatelessWidget {
  const _ModalFrame({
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
    return Dialog(
      backgroundColor: context.appColors.paper,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: context.appColors.line),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: size.height * 0.88,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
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
              const SizedBox(height: 16),
              child,
              const SizedBox(height: 18),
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

enum _FolderDialogMode { create, rename }

class _FolderNameDialog extends StatefulWidget {
  const _FolderNameDialog({
    required this.controller,
    required this.mode,
    this.folderId,
    this.initialName = '',
  });

  final AppController controller;
  final _FolderDialogMode mode;
  final String? folderId;
  final String initialName;

  @override
  State<_FolderNameDialog> createState() => _FolderNameDialogState();
}

class _FolderNameDialogState extends State<_FolderNameDialog> {
  late final TextEditingController _nameController;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _error = widget.mode == _FolderDialogMode.create
            ? '请输入文件夹歌单名称'
            : '请输入新的文件夹歌单名称';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.mode == _FolderDialogMode.create) {
        final playlist = await widget.controller.createFolderPlaylist(name);
        widget.controller.showMessage('文件夹歌单「${playlist.name}」已创建');
      } else {
        await widget.controller.renameFolderPlaylist(
          widget.folderId ?? '',
          name,
        );
        widget.controller.showMessage('文件夹歌单已重命名为「$name」');
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = adminErrorMessage(
          e,
          widget.mode == _FolderDialogMode.create ? '创建文件夹歌单失败' : '重命名文件夹歌单失败',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final creating = widget.mode == _FolderDialogMode.create;
    return _ModalFrame(
      title: creating ? '新建文件夹歌单' : '重命名文件夹歌单',
      subtitle: creating
          ? '将在音乐目录下创建一个新的文件夹作为歌单，可用于移动或复制歌曲。'
          : '将在音乐目录下使用同名一级子文件夹作为歌单。',
      actions: <Widget>[
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '处理中…' : (creating ? '创建歌单' : '确认改名')),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AdminField(
            label: creating ? '歌单名称' : '新的歌单名称',
            hint: '名称不能包含 / 或 \\，不能以点开头，也不能与已有文件夹重名。',
            child: TextField(
              controller: _nameController,
              enabled: !_busy,
              autofocus: true,
              autocorrect: false,
              onSubmitted: (_) => _submit(),
              onChanged: (_) => setState(() => _error = null),
              decoration: const InputDecoration(hintText: '例如：轻音乐'),
            ),
          ),
          if (_error != null) AdminFieldErrorText(_error!),
        ],
      ),
    );
  }
}

class _DeleteFolderDialog extends StatefulWidget {
  const _DeleteFolderDialog({
    required this.controller,
    required this.folderId,
    required this.folderName,
    required this.trackCount,
  });

  final AppController controller;
  final String folderId;
  final String folderName;
  final int trackCount;

  @override
  State<_DeleteFolderDialog> createState() => _DeleteFolderDialogState();
}

class _DeleteFolderDialogState extends State<_DeleteFolderDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.deleteFolderPlaylist(widget.folderId);
      widget.controller.showMessage('文件夹歌单「${widget.folderName}」已删除');
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = adminErrorMessage(e, '删除文件夹歌单失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.trackCount > 0
        ? '确定删除文件夹歌单「${widget.folderName}」吗？其中的 ${widget.trackCount} 首歌曲文件也会一并删除，此操作无法恢复。'
        : '确定删除空的文件夹歌单「${widget.folderName}」吗？';
    return _ModalFrame(
      title: '删除文件夹歌单？',
      subtitle: message,
      actions: <Widget>[
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: context.appColors.clay,
            foregroundColor: readableOnColor(context.appColors.clay),
          ),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '删除中…' : '确认删除'),
        ),
      ],
      child: _error == null
          ? const SizedBox.shrink()
          : AdminFieldErrorText(_error!, padding: EdgeInsets.zero),
    );
  }
}

class _TrackTransferDialog extends StatefulWidget {
  const _TrackTransferDialog({
    required this.controller,
    required this.track,
    required this.move,
    required this.targets,
  });

  final AppController controller;
  final Track track;
  final bool move;
  final List<Playlist> targets;

  @override
  State<_TrackTransferDialog> createState() => _TrackTransferDialogState();
}

class _TrackTransferDialogState extends State<_TrackTransferDialog> {
  late String _targetId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _targetId = widget.targets.isNotEmpty ? widget.targets.first.id : '';
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_targetId.isEmpty) {
      setState(() => _error = '请选择目标文件夹歌单');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.move) {
        await widget.controller.moveLibraryTrack(widget.track.id, _targetId);
        widget.controller.showMessage('歌曲已移动到目标歌单');
      } else {
        await widget.controller.copyLibraryTrack(widget.track.id, _targetId);
        widget.controller.showMessage('歌曲已复制到目标歌单');
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = adminErrorMessage(e, widget.move ? '移动歌曲失败' : '复制歌曲失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final artist = widget.track.artist.trim();
    return _ModalFrame(
      title: widget.move ? '移动歌曲' : '复制歌曲',
      subtitle: '《${widget.track.title}》${artist.isEmpty ? '' : ' - $artist'}',
      actions: <Widget>[
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy || _targetId.isEmpty ? null : _submit,
          child: Text(_busy ? '处理中…' : (widget.move ? '确认移动' : '确认复制')),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AdminField(
            label: '目标文件夹歌单',
            hint: widget.targets.isEmpty
                ? '请先点击“新建歌单”创建其他文件夹歌单。'
                : (widget.move
                      ? '歌曲文件会从当前歌单目录移动到目标歌单目录。'
                      : '原歌曲会保留，同时在目标歌单目录生成一份副本。'),
            child: DropdownButtonFormField<String>(
              key: ValueKey<String>('transfer-$_targetId'),
              initialValue: _targetId.isEmpty ? null : _targetId,
              isExpanded: true,
              items: <DropdownMenuItem<String>>[
                for (final playlist in widget.targets)
                  DropdownMenuItem<String>(
                    value: playlist.id,
                    child: Text(
                      '${playlist.name}（${playlist.count} 首）',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                      _targetId = value ?? '';
                      _error = null;
                    }),
            ),
          ),
          if (_error != null) AdminFieldErrorText(_error!),
        ],
      ),
    );
  }
}

class _DeleteTrackDialog extends StatefulWidget {
  const _DeleteTrackDialog({required this.controller, required this.track});

  final AppController controller;
  final Track track;

  @override
  State<_DeleteTrackDialog> createState() => _DeleteTrackDialogState();
}

class _DeleteTrackDialogState extends State<_DeleteTrackDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.deleteLibraryTrack(widget.track.id);
      widget.controller.showMessage('已删除歌曲《${widget.track.title}》');
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = adminErrorMessage(e, '删除歌曲失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _ModalFrame(
      title: '删除歌曲？',
      subtitle: '将从文件夹歌单中删除《${widget.track.title}》对应的本地音频文件，此操作无法恢复。',
      actions: <Widget>[
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: context.appColors.clay,
            foregroundColor: readableOnColor(context.appColors.clay),
          ),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '删除中…' : '删除歌曲'),
        ),
      ],
      child: _error == null
          ? const SizedBox.shrink()
          : AdminFieldErrorText(_error!, padding: EdgeInsets.zero),
    );
  }
}

class _UploadTracksDialog extends StatefulWidget {
  const _UploadTracksDialog({required this.controller, this.initialPlaylistId});

  final AppController controller;
  final String? initialPlaylistId;

  @override
  State<_UploadTracksDialog> createState() => _UploadTracksDialogState();
}

class _UploadTracksDialogState extends State<_UploadTracksDialog> {
  static const int _maxBytes = 512 * 1024 * 1024;
  static const List<String> _audioExtensions = <String>[
    'mp3',
    'flac',
    'm4a',
    'mp4',
    'm4b',
    'aac',
    'wav',
    'ogg',
    'oga',
    'opus',
  ];

  late String _targetId;
  final List<XFile> _files = <XFile>[];
  final Map<String, int> _sizes = <String, int>{};
  final List<String> _failures = <String>[];
  bool _uploading = false;
  int _uploadIndex = 0;
  int _uploadTotal = 0;
  String? _currentName;
  String? _error;

  @override
  void initState() {
    super.initState();
    final folderIds = widget.controller.playlists
        .where(
          (playlist) =>
              playlist.kind == 'folder' && playlist.id != 'uncategorized',
        )
        .map((playlist) => playlist.id)
        .toSet();
    final initial = widget.initialPlaylistId?.trim() ?? '';
    _targetId = folderIds.contains(initial) ? initial : 'uncategorized';
  }

  String _fileKey(XFile file) => '${file.path}|${file.name}';

  Future<void> _pickFiles() async {
    if (_uploading) return;
    try {
      final picked = await openFiles(
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(
            label: '歌曲文件',
            extensions: _audioExtensions,
            mimeTypes: <String>['audio/*'],
          ),
        ],
      );
      if (picked.isEmpty || !mounted) return;
      final next = List<XFile>.from(_files);
      final sizes = Map<String, int>.from(_sizes);
      for (final file in picked) {
        final key = _fileKey(file);
        if (next.any((existing) => _fileKey(existing) == key)) continue;
        next.add(file);
        try {
          sizes[key] = await file.length();
        } catch (_) {
          sizes[key] = 0;
        }
      }
      if (!mounted) return;
      setState(() {
        _files
          ..clear()
          ..addAll(next);
        _sizes
          ..clear()
          ..addAll(sizes);
        _error = null;
        _failures.clear();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = adminErrorMessage(e, '选择歌曲文件失败'));
    }
  }

  void _removeFile(int index) {
    if (_uploading) return;
    setState(() {
      final removed = _files.removeAt(index);
      _sizes.remove(_fileKey(removed));
      _error = null;
      _failures.clear();
    });
  }

  String _targetLabel(String targetId) {
    if (targetId == 'uncategorized') return '未分类';
    for (final playlist in widget.controller.playlists) {
      if (playlist.id == targetId) return playlist.name;
    }
    return '目标歌单';
  }

  Future<void> _submit() async {
    if (_uploading) return;
    if (_files.isEmpty) {
      setState(() => _error = '请先选择要上传的歌曲文件');
      return;
    }
    final targetId = _targetId;
    final pending = List<XFile>.from(_files);
    final pendingSizes = Map<String, int>.from(_sizes);
    final failed = <XFile>[];
    final failedSizes = <String, int>{};
    final failures = <String>[];
    var completed = 0;
    setState(() {
      _uploading = true;
      _error = null;
      _failures.clear();
      _uploadTotal = pending.length;
      _uploadIndex = 0;
      _currentName = null;
    });
    for (var i = 0; i < pending.length; i++) {
      final file = pending[i];
      final key = _fileKey(file);
      if (mounted) {
        setState(() {
          _uploadIndex = i + 1;
          _currentName = file.name;
        });
      }
      try {
        final size = pendingSizes[key] ?? 0;
        if (size > _maxBytes) {
          throw const FormatException('文件超过 512 MB 限制');
        }
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) {
          throw const FormatException('文件为空');
        }
        await widget.controller.uploadLibraryTrack(
          filename: file.name,
          bytes: bytes,
          targetPlaylistId: targetId,
        );
        completed++;
      } catch (e) {
        failed.add(file);
        failedSizes[key] = pendingSizes[key] ?? 0;
        failures.add('${file.name}：${adminErrorMessage(e, '上传失败')}');
      }
    }
    if (!mounted) return;
    if (failures.isEmpty) {
      setState(() {
        _uploading = false;
        _currentName = null;
      });
      widget.controller.showMessage(
        '已上传 $completed 首歌曲到「${_targetLabel(targetId)}」',
      );
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _uploading = false;
      _currentName = null;
      _files
        ..clear()
        ..addAll(failed);
      _sizes
        ..clear()
        ..addAll(failedSizes);
      _failures
        ..clear()
        ..addAll(failures);
      _error = completed > 0
          ? '已成功上传 $completed 首，仍有 ${failed.length} 首上传失败，可重试或移除后继续。'
          : '有 ${failed.length} 首歌曲上传失败，请检查后重试。';
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final folders = controller.playlists
        .where(
          (playlist) =>
              playlist.kind == 'folder' && playlist.id != 'uncategorized',
        )
        .toList(growable: false);
    final totalBytes = _files.fold<int>(
      0,
      (sum, file) => sum + (_sizes[_fileKey(file)] ?? 0),
    );
    return _ModalFrame(
      title: '上传歌曲',
      subtitle: '选择本机歌曲文件并上传到服务器曲库，上传完成后会自动入库并可立即播放。',
      actions: <Widget>[
        OutlinedButton(
          onPressed: _uploading ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _uploading ? null : _submit,
          child: Text(
            _uploading ? '上传中…' : (_failures.isEmpty ? '开始上传' : '重试上传'),
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AdminField(
            label: '目标歌单',
            hint: '上传的歌曲会保存到所选歌单对应的音乐文件夹；选择“未分类”会保存到音乐库根目录。',
            child: DropdownButtonFormField<String>(
              key: ValueKey<String>('upload-target-$_targetId'),
              initialValue: _targetId,
              isExpanded: true,
              items: <DropdownMenuItem<String>>[
                const DropdownMenuItem<String>(
                  value: 'uncategorized',
                  child: Text('未分类（音乐库根目录）'),
                ),
                for (final playlist in folders)
                  DropdownMenuItem<String>(
                    value: playlist.id,
                    child: Text(
                      '${playlist.name}（${playlist.count} 首）',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _uploading
                  ? null
                  : (value) => setState(() {
                      _targetId = value ?? 'uncategorized';
                      _error = null;
                    }),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: _uploading ? null : _pickFiles,
                icon: const Icon(Icons.upload_file_rounded, size: 18),
                label: const Text('选择歌曲文件'),
              ),
              AdminHintText(
                _files.isEmpty
                    ? '支持 mp3、flac、m4a、mp4、m4b、aac、wav、ogg、oga、opus，可一次选择多首，单首最大 512 MB。'
                    : '已选择 ${_files.length} 首，共 ${formatBytes(totalBytes)}',
              ),
            ],
          ),
          if (_files.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 190),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _files.length,
                separatorBuilder: (context, index) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final file = _files[index];
                  final size = _sizes[_fileKey(file)] ?? 0;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.audio_file_outlined,
                          size: 18,
                          color: context.appColors.muted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            file.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: context.appColors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formatBytes(size),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.appColors.muted,
                          ),
                        ),
                        IconButton(
                          onPressed: _uploading
                              ? null
                              : () => _removeFile(index),
                          tooltip: '移除',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.close_rounded, size: 17),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
          if (_uploading) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              '正在上传第 $_uploadIndex / $_uploadTotal 首${_currentName == null || _currentName!.isEmpty ? '' : '：${_currentName!}'}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: context.appColors.pine700,
              ),
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: _uploadTotal > 0
                  ? ((_uploadIndex - 1) / _uploadTotal).clamp(0.0, 1.0)
                  : null,
            ),
          ],
          if (_error != null) ...<Widget>[
            const SizedBox(height: 10),
            AdminFieldErrorText(_error!),
          ],
          for (final failure in _failures) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              failure,
              style: TextStyle(
                fontSize: 12,
                color: context.appColors.clay,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
