import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../state/admin_common.dart';
import '../../state/app_controller.dart';
import '../../theme.dart';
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
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.line),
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
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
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
            backgroundColor: AppColors.clay,
            foregroundColor: Colors.white,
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
            backgroundColor: AppColors.clay,
            foregroundColor: Colors.white,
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
