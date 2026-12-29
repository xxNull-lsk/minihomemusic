import 'dart:convert';

import 'package:flutter/material.dart';

import '../../models/admin_models.dart';
import '../../state/admin_common.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'admin_widgets.dart';

const String kVoicePluginExampleScript = '''module.exports = {
  name: "我的语音插件",
  version: "1.0.0",
  // updateCheckUrl: "https://example.com/voice-plugins/my-voice-plugin.json",
  author: "allan",
  description: "用 JS 扩展语音指令",
  timeoutMs: 30000,
  commands: [
    {
      id: "greet",
      description: "打个招呼",
      match: "打个招呼",
      handler(ctx) {
        return "你好，语音插件已执行";
      }
    },
    {
      id: "calc",
      description: "计算两个数字之和",
      match: /^计算 (\\d+) 加 (\\d+)\$/,
      handler(ctx, match) {
        return String(Number(match[1]) + Number(match[2]));
      }
    }
  ]
};''';

class VoiceScriptDialog extends StatefulWidget {
  const VoiceScriptDialog({super.key, this.plugin, required this.onSave});

  final VoicePluginInfo? plugin;
  final Future<void> Function({
    String? id,
    String? fileName,
    required String script,
    bool? enabled,
  })
  onSave;

  @override
  State<VoiceScriptDialog> createState() => _VoiceScriptDialogState();
}

class _VoiceScriptDialogState extends State<VoiceScriptDialog> {
  late final TextEditingController _fileController;
  late final TextEditingController _scriptController;
  bool _saving = false;
  bool _readingFile = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fileController = TextEditingController(
      text: widget.plugin?.fileName ?? '',
    );
    _scriptController = TextEditingController(
      text: widget.plugin?.script ?? '',
    );
  }

  @override
  void dispose() {
    _fileController.dispose();
    _scriptController.dispose();
    super.dispose();
  }

  Future<void> _readFile() async {
    if (_readingFile || _saving) return;
    setState(() {
      _readingFile = true;
      _error = null;
    });
    try {
      final file = await pickScriptFile(label: '选择语音插件脚本（.js / .cjs）');
      if (file == null) return;
      if (file.size > 256 * 1024) {
        throw const FormatException('语音插件脚本不能超过 256 KB');
      }
      if (!mounted) return;
      setState(() {
        _scriptController.text = utf8.decode(file.bytes, allowMalformed: true);
        if (_fileController.text.trim().isEmpty || widget.plugin == null) {
          _fileController.text = file.name;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = adminErrorMessage(e, '读取脚本文件失败'));
      }
    } finally {
      if (mounted) setState(() => _readingFile = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final script = _scriptController.text;
    if (script.trim().isEmpty) {
      setState(() => _error = '插件脚本不能为空');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
        id: widget.plugin?.id,
        fileName: _fileController.text.trim(),
        script: script,
        enabled: widget.plugin?.enabled,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = adminErrorMessage(e, '保存语音插件失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.plugin != null;
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 760,
          maxHeight: size.height * 0.9,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                editing ? '编辑语音插件' : '新增语音插件',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: context.appColors.ink,
                ),
              ),
              const SizedBox(height: 6),
              const AdminHintText(
                '插件在这台设备上运行，可以根据语音口令返回文字结果；保存后立即生效。启用状态和插件标识保持当前设置不变。',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton.icon(
                    onPressed: _saving || _readingFile ? null : _readFile,
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: Text(_readingFile ? '读取中…' : '从文件读取'),
                  ),
                  TextButton.icon(
                    onPressed: _saving
                        ? null
                        : () {
                            setState(() {
                              _scriptController.text =
                                  kVoicePluginExampleScript;
                              _error = null;
                            });
                          },
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                    label: const Text('填入示例'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AdminField(
                label: '插件文件名（可选）',
                hint: editing
                    ? '文件名仅用于列表展示和默认插件名称；留空会保留原值。'
                    : '文件名仅用于列表展示和默认插件名称；留空会自动生成。',
                child: TextField(
                  controller: _fileController,
                  enabled: !_saving,
                  autocorrect: false,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: const InputDecoration(
                    hintText: '例如：my-voice-plugin.js',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              AdminField(
                label: '插件内容（JavaScript）',
                hint:
                    '用 commands 中的 match（完整口令或正则）或 prefix（前缀口令，剩余内容通过 ctx.arg 获取）定义指令；handler 返回的文字会作为执行结果。脚本顶层可用 userVariables 声明配置项、timeoutMs 设置超时、help 提供帮助内容、updateCheckUrl 声明更新检查地址。',
                child: TextField(
                  controller: _scriptController,
                  enabled: !_saving,
                  maxLines: 18,
                  minLines: 12,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.45,
                  ),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: const InputDecoration(
                    hintText:
                        "module.exports = { name: '我的语音插件', commands: [...] }",
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const AdminInfoNote(
                icon: Icons.code_rounded,
                message:
                    'handler 内可用：ctx.rawQuery、ctx.query、ctx.arg、ctx.device、ctx.plugin、ctx.config、ctx.exec、ctx.execShell、ctx.http、ctx.log。',
              ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 12),
                ErrorBanner(message: _error!),
              ],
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
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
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
                    label: Text(_saving ? '保存中…' : (editing ? '保存修改' : '保存插件')),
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
