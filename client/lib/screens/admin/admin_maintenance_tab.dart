import 'package:flutter/material.dart';

import '../../app_info.dart';
import '../../models/admin_models.dart';
import '../../state/admin_common.dart';
import '../../state/admin_maintenance_controller.dart';
import '../../state/app_controller.dart';
import '../../theme.dart';
import '../../utils/format.dart';
import '../../widgets/common.dart';
import 'admin_widgets.dart';

class AdminMaintenanceTab extends StatefulWidget {
  const AdminMaintenanceTab({
    super.key,
    required this.app,
    required this.controller,
  });

  final AppController app;
  final AdminMaintenanceController controller;

  @override
  State<AdminMaintenanceTab> createState() => _AdminMaintenanceTabState();
}

class _AdminMaintenanceTabState extends State<AdminMaintenanceTab> {
  final TextEditingController _currentPasswordController =
      TextEditingController();
  late final TextEditingController _usernameController;
  final TextEditingController _newPasswordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();
  late final TextEditingController _upgradeUrlController;
  final FocusNode _usernameFocus = FocusNode();
  final FocusNode _upgradeUrlFocus = FocusNode();

  bool _accountBusy = false;
  bool _obscureCurrent = true;
  bool _obscureNew = true;
  String? _accountLocalError;
  bool _showChangelog = false;

  @override
  void initState() {
    super.initState();
    _usernameController = TextEditingController(
      text: widget.app.authStatus?.username ?? '',
    );
    _upgradeUrlController = TextEditingController(
      text: widget.app.settings.upgradeUrl,
    );
    widget.app.addListener(_syncFromApp);
  }

  @override
  void dispose() {
    widget.app.removeListener(_syncFromApp);
    _currentPasswordController.dispose();
    _usernameController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    _upgradeUrlController.dispose();
    _usernameFocus.dispose();
    _upgradeUrlFocus.dispose();
    super.dispose();
  }

  void _syncFromApp() {
    if (!mounted) return;
    final username = widget.app.authStatus?.username ?? '';
    if (!_usernameFocus.hasFocus &&
        username.isNotEmpty &&
        _usernameController.text.trim().isEmpty) {
      _usernameController.text = username;
    }
    final upgradeUrl = widget.app.settings.upgradeUrl;
    if (!_upgradeUrlFocus.hasFocus &&
        _upgradeUrlController.text != upgradeUrl &&
        _upgradeUrlController.text.trim().isEmpty) {
      _upgradeUrlController.text = upgradeUrl;
    }
  }

  Future<void> _updateAccount() async {
    if (_accountBusy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _accountLocalError = null;
      _accountBusy = true;
    });
    try {
      final current = _currentPasswordController.text;
      final username = _usernameController.text.trim();
      final currentUsername = widget.app.authStatus?.username.trim() ?? '';
      final usernameChanged =
          username.isNotEmpty && username != currentUsername;
      final newPassword = _newPasswordController.text;
      final confirm = _confirmPasswordController.text;

      if (current.isEmpty) {
        throw const FormatException('请输入当前密码');
      }
      if (usernameChanged &&
          (username.runes.length < 2 || username.runes.length > 32)) {
        throw const FormatException('用户名长度需为 2-32 个字符');
      }
      if (newPassword.isNotEmpty || confirm.isNotEmpty) {
        if (newPassword.runes.length < 8) {
          throw const FormatException('新密码至少需要 8 个字符');
        }
        if (newPassword != confirm) {
          throw const FormatException('两次输入的新密码不一致');
        }
      }
      if (!usernameChanged && newPassword.isEmpty) {
        throw const FormatException('请填写需要修改的用户名或新密码');
      }

      final ok = await widget.controller.updateAccount(
        currentPassword: current,
        username: usernameChanged ? username : null,
        newPassword: newPassword.isEmpty ? null : newPassword,
      );
      if (!mounted) return;
      if (ok) {
        _currentPasswordController.clear();
        _newPasswordController.clear();
        _confirmPasswordController.clear();
        _usernameController.text = widget.app.authStatus?.username ?? username;
        setState(() {});
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _accountLocalError = adminErrorMessage(e, '更新账号信息失败'));
    } finally {
      if (mounted) setState(() => _accountBusy = false);
    }
  }

  Future<void> _revokeSession(AuthSessionInfo session) async {
    if (session.current) {
      final confirmed = await showAdminConfirmDialog(
        context,
        title: '退出当前登录？',
        message: '退出后需要重新登录才能继续使用客户端。本机音频缓存会保留。',
        confirmLabel: '退出登录',
        destructive: true,
      );
      if (!confirmed) return;
      await widget.app.logout();
      return;
    }
    final confirmed = await showAdminConfirmDialog(
      context,
      title: '退出该设备？',
      message:
          '将撤销 ${session.ip.isEmpty ? '未知地址' : session.ip} 的登录会话，该设备需要重新登录。',
      confirmLabel: '退出该设备',
    );
    if (!confirmed) return;
    await widget.controller.revokeSession(session.id);
  }

  Future<void> _logoutAll() async {
    final confirmed = await showAdminConfirmDialog(
      context,
      title: '退出全部设备？',
      message: '包括当前设备在内的所有登录会话都会被撤销，之后所有客户端都需要重新登录。本机音频缓存不会受影响。',
      confirmLabel: '退出全部设备',
      destructive: true,
    );
    if (!confirmed) return;
    await widget.controller.logoutAll();
  }

  Future<void> _saveUpgradeUrl() async {
    FocusScope.of(context).unfocus();
    await widget.controller.saveUpgradeUrl(_upgradeUrlController.text);
  }

  Future<void> _applyUpdate() async {
    final confirmed = await showAdminConfirmDialog(
      context,
      title: '立即升级服务端？',
      message: '服务端会下载并替换程序后重启，期间网页与客户端会短暂断开；重启后需要重新登录。升级失败时通常会自动回退旧版本。',
      confirmLabel: '立即升级',
    );
    if (!confirmed) return;
    await widget.controller.applyUpdate();
  }

  Future<void> _pickAndUploadUpdate() async {
    try {
      final file = await pickAdminFile(label: '选择 MiniHomeMusic 升级包');
      if (file == null) return;
      if (file.size > 512 * 1024 * 1024) {
        if (!mounted) return;
        setState(() {});
        if (mounted) {
          await showAdminConfirmDialog(
            context,
            title: '升级包过大',
            message: '升级包最大支持 512 MB，请选择正确的服务端升级包。',
            confirmLabel: '知道了',
          );
        }
        return;
      }
      if (!mounted) return;
      final confirmed = await showAdminConfirmDialog(
        context,
        title: '上传并升级服务端？',
        message:
            '文件：${file.name}\n大小：${formatBytes(file.size)}\n\n上传后服务端会校验、替换程序并重启，期间连接会短暂中断；重启后需要重新登录。',
        confirmLabel: '上传并升级',
      );
      if (!confirmed) return;
      await widget.controller.uploadUpdate(
        file,
        check: widget.controller.updateCheck,
      );
    } catch (e) {
      if (!mounted) return;
      widget.app.showMessage(adminErrorMessage(e, '选择升级包失败'), error: true);
    }
  }

  void _toggleChangelog() {
    final next = !_showChangelog;
    setState(() => _showChangelog = next);
    if (next) {
      widget.controller.loadChangelog();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[widget.app, widget.controller]),
      builder: (context, _) {
        return SingleChildScrollView(
          padding: const EdgeInsets.only(top: 2, bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildAccountSecurityCard(),
              const SizedBox(height: 14),
              _buildUpdateCard(),
              const SizedBox(height: 14),
              const AdminInfoNote(
                message: '服务端升级依赖外网访问升级源地址；升级或上传升级包前建议先确认当前服务运行正常。',
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAccountSecurityCard() {
    final app = widget.app;
    final controller = widget.controller;
    final auth = app.authStatus;
    final username = auth?.username.isNotEmpty == true ? auth!.username : '—';
    final expiresAt = auth?.expiresAt;
    return SectionCard(
      title: '访问账号与安全',
      subtitle: '管理客户端登录使用的管理员账号、修改密码并查看当前登录会话。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              AdminStatusPill(label: '当前账号：$username'),
              AdminStatusPill(
                label: app.isLan ? '局域网访问' : '公网访问',
                tone: app.isLan ? AdminTone.success : AdminTone.neutral,
              ),
              AdminStatusPill(label: '${controller.sessions.length} 个活跃会话'),
              if (expiresAt != null)
                AdminStatusPill(
                  label:
                      '登录有效期至 ${formatDateTime(expiresAt.toIso8601String())}',
                ),
            ],
          ),
          const Divider(height: 26),
          const AdminSubHeader(
            title: '修改账号或密码',
            subtitle: '修改成功后，当前会话会换发新凭据，其他设备会被强制退出登录。',
          ),
          const SizedBox(height: 14),
          AdminFormGrid(
            children: <Widget>[
              AdminField(
                label: '当前密码（必填）',
                child: TextField(
                  controller: _currentPasswordController,
                  enabled: !_accountBusy,
                  obscureText: _obscureCurrent,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    hintText: '输入当前登录密码',
                    suffixIcon: IconButton(
                      tooltip: _obscureCurrent ? '显示密码' : '隐藏密码',
                      onPressed: () =>
                          setState(() => _obscureCurrent = !_obscureCurrent),
                      icon: Icon(
                        _obscureCurrent
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 19,
                      ),
                    ),
                  ),
                ),
              ),
              AdminField(
                label: '新用户名（可选）',
                child: TextField(
                  controller: _usernameController,
                  focusNode: _usernameFocus,
                  enabled: !_accountBusy,
                  autocorrect: false,
                  decoration: const InputDecoration(hintText: '2-32 个字符'),
                ),
              ),
              AdminField(
                label: '新密码（可选）',
                child: TextField(
                  controller: _newPasswordController,
                  enabled: !_accountBusy,
                  obscureText: _obscureNew,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    hintText: '至少 8 个字符',
                    suffixIcon: IconButton(
                      tooltip: _obscureNew ? '显示密码' : '隐藏密码',
                      onPressed: () =>
                          setState(() => _obscureNew = !_obscureNew),
                      icon: Icon(
                        _obscureNew
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 19,
                      ),
                    ),
                  ),
                ),
              ),
              AdminField(
                label: '确认新密码',
                child: TextField(
                  controller: _confirmPasswordController,
                  enabled: !_accountBusy,
                  obscureText: _obscureNew,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => _updateAccount(),
                  decoration: const InputDecoration(hintText: '再次输入新密码'),
                ),
              ),
            ],
          ),
          if (_accountLocalError != null || controller.accountError != null)
            AdminFieldErrorText(_accountLocalError ?? controller.accountError!),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              FilledButton.icon(
                onPressed: _accountBusy ? null : _updateAccount,
                icon: _accountBusy
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.appColors.ink,
                        ),
                      )
                    : const Icon(Icons.save_outlined, size: 17),
                label: Text(_accountBusy ? '更新中…' : '更新账号信息'),
              ),
              const AdminHintText('用户名长度 2-32 个字符；新密码至少 8 位，需与确认密码一致；至少修改一项。'),
            ],
          ),
          const Divider(height: 28),
          AdminSubHeader(
            title: '登录会话',
            subtitle: '列出当前账号的活跃登录设备；退出其他设备会立即撤销其登录状态。',
            trailing: IconButton(
              onPressed: controller.sessionsLoading
                  ? null
                  : controller.loadSessions,
              tooltip: '刷新会话列表',
              icon: controller.sessionsLoading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 20),
            ),
          ),
          const SizedBox(height: 10),
          if (controller.sessionsError != null) ...<Widget>[
            ErrorBanner(
              message: controller.sessionsError!,
              onRetry: controller.loadSessions,
            ),
            const SizedBox(height: 10),
          ],
          if (controller.sessionsLoading && controller.sessions.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (controller.sessions.isEmpty)
            const AdminEmptyHint(
              message: '暂未读取到登录会话，点击右上角刷新重试。',
              icon: Icons.devices_outlined,
            )
          else
            for (var i = 0; i < controller.sessions.length; i++) ...<Widget>[
              _SessionCard(
                session: controller.sessions[i],
                onAction: () => _revokeSession(controller.sessions[i]),
              ),
              if (i != controller.sessions.length - 1)
                const SizedBox(height: 8),
            ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: _logoutAll,
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.appColors.clay,
                  side: BorderSide(
                    color: context.appColors.clay.withValues(alpha: 0.35),
                  ),
                ),
                icon: const Icon(Icons.logout_rounded, size: 17),
                label: const Text('退出全部设备'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildUpdateCard() {
    final app = widget.app;
    final controller = widget.controller;
    final check = controller.updateCheck;
    final status = controller.updateStatus;
    final applying = controller.applyingUpdate || controller.uploadingUpdate;
    final busyCheck = controller.checkingUpdate;
    final system = app.system;
    final settings = app.settings;
    final hasUpdate = check?.updateAvailable == true;
    final stateLabel = _updateStateLabel(status?.state ?? '');
    return SectionCard(
      title: '系统更新',
      subtitle: '检查服务端新版本、一键升级或上传离线升级包。升级会重启服务端并短暂中断连接。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AdminNestedPanel(
            padding: const EdgeInsets.symmetric(vertical: 2),
            radius: 12,
            child: Column(
              children: <Widget>[
                _UpdateInfoRow(
                  label: '服务端版本',
                  value: app.version.isEmpty ? '—' : app.version,
                ),
                const Divider(height: 1, indent: 12, endIndent: 12),
                _UpdateInfoRow(label: '客户端版本', value: kClientVersion),
                const Divider(height: 1, indent: 12, endIndent: 12),
                _UpdateInfoRow(
                  label: '监听地址',
                  value: system.bind.isEmpty
                      ? '—'
                      : '${system.bind}:${system.port}',
                ),
                const Divider(height: 1, indent: 12, endIndent: 12),
                _UpdateInfoRow(
                  label: '配置路径',
                  value: system.configPath.isEmpty ? '—' : system.configPath,
                ),
                const Divider(height: 1, indent: 12, endIndent: 12),
                _UpdateInfoRow(
                  label: '音乐目录',
                  value: system.musicPath.isEmpty ? '—' : system.musicPath,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          AdminField(
            label: '升级源地址（upgrade_url）',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _upgradeUrlController,
                    focusNode: _upgradeUrlFocus,
                    enabled: !applying,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    onSubmitted: (_) => _saveUpgradeUrl(),
                    decoration: const InputDecoration(
                      hintText:
                          'https://github.com/xxNull-lsk/minihomemusic/releases',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: applying ? null : _saveUpgradeUrl,
                  child: const Text('保存地址'),
                ),
              ],
            ),
          ),
          if (controller.settingsError != null)
            AdminFieldErrorText(controller.settingsError!),
          const SizedBox(height: 8),
          AdminHintText(
            settings.upgradeUrl.isEmpty
                ? '当前使用服务端默认升级源地址；留空保存可恢复默认。'
                : '当前升级源：${settings.upgradeUrl}',
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton.icon(
                onPressed: applying || busyCheck
                    ? null
                    : controller.checkUpdate,
                icon: busyCheck
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.appColors.ink,
                        ),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
                label: Text(busyCheck ? '正在检查…' : '检查更新'),
              ),
              if (hasUpdate && !controller.updateDone)
                FilledButton.icon(
                  onPressed: applying ? null : _applyUpdate,
                  style: FilledButton.styleFrom(
                    backgroundColor: context.appColors.clay,
                    foregroundColor: readableOnColor(context.appColors.clay),
                  ),
                  icon: const Icon(Icons.downloading_rounded, size: 18),
                  label: const Text('立即升级'),
                ),
              OutlinedButton.icon(
                onPressed: applying ? null : _pickAndUploadUpdate,
                icon: controller.uploadingUpdate
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.upload_file_rounded, size: 17),
                label: Text(controller.uploadingUpdate ? '上传中…' : '选择升级包上传'),
              ),
              OutlinedButton.icon(
                onPressed: _toggleChangelog,
                icon: Icon(
                  _showChangelog
                      ? Icons.expand_less_rounded
                      : Icons.article_outlined,
                  size: 17,
                ),
                label: Text(_showChangelog ? '收起更新记录' : '查看更新记录'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const AdminInfoNote(
            message: '手动上传升级包最大支持 512 MB；上传前请确认升级包适用于当前服务端平台。升级过程会异步进行并自动轮询状态。',
          ),
          if (controller.updateCheckError != null) ...<Widget>[
            const SizedBox(height: 12),
            ErrorBanner(
              message: controller.updateCheckError!,
              onRetry: controller.checkUpdate,
            ),
          ],
          if (controller.updateError != null)
            AdminFieldErrorText(controller.updateError!),
          if (controller.uploadError != null)
            AdminFieldErrorText(controller.uploadError!),
          if (controller.updateHint != null) ...<Widget>[
            const SizedBox(height: 12),
            InfoBanner(
              message: controller.updateHint!,
              icon: Icons.warning_amber_rounded,
              foreground: context.appColors.amberDeep,
              background: context.appColors.amberSoft,
            ),
          ],
          if (check != null) ...<Widget>[
            const SizedBox(height: 14),
            AdminNestedPanel(
              padding: const EdgeInsets.all(14),
              radius: 14,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        hasUpdate
                            ? Icons.new_releases_rounded
                            : Icons.verified_rounded,
                        size: 20,
                        color: hasUpdate ? context.appColors.amberDeep : context.appColors.jade,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          hasUpdate
                              ? '发现新版本 v${check.latestVersion}（当前 v${check.currentVersion}）'
                              : '当前已是最新版本 v${check.currentVersion}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: hasUpdate
                                ? context.appColors.amberDeep
                                : context.appColors.jade,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (check.release.publishedAt.isNotEmpty ||
                      check.release.name.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
                    Text(
                      [
                        if (check.release.name.trim().isNotEmpty)
                          check.release.name.trim(),
                        if (check.release.publishedAt.isNotEmpty)
                          '发布于 ${formatDateTime(check.release.publishedAt)}',
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.appColors.muted,
                      ),
                    ),
                  ],
                  if (hasUpdate &&
                      check.release.notes.trim().isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: context.appColors.fog,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: context.appColors.line),
                      ),
                      child: SelectableText(
                        check.release.notes.trim(),
                        style: TextStyle(
                          fontSize: 12,
                          color: context.appColors.inkSoft,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                  if (hasUpdate && check.asset != null) ...<Widget>[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        if (check.platform.isNotEmpty)
                          AdminStatusPill(label: '平台 ${check.platform}'),
                        if (check.asset!.name.isNotEmpty)
                          AdminStatusPill(label: check.asset!.name),
                        if (check.asset!.size > 0)
                          AdminStatusPill(
                            label: formatBytes(check.asset!.size),
                          ),
                        if (check.asset!.url.isNotEmpty)
                          TextButton.icon(
                            onPressed: () => copyTextWithToast(
                              context,
                              check.asset!.url,
                              message: '下载地址已复制',
                            ),
                            icon: const Icon(Icons.copy_rounded, size: 15),
                            label: const Text('复制下载地址'),
                          ),
                        if (check.asset!.sha256.isNotEmpty)
                          TextButton.icon(
                            onPressed: () => copyTextWithToast(
                              context,
                              check.asset!.sha256,
                              message: 'SHA-256 已复制',
                            ),
                            icon: const Icon(
                              Icons.fingerprint_rounded,
                              size: 15,
                            ),
                            label: const Text('复制 SHA-256'),
                          ),
                      ],
                    ),
                  ],
                  if (check.currentNotes.trim().isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 6),
                      title: const Text(
                        '当前版本更新说明',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      children: <Widget>[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: SelectableText(
                            check.currentNotes.trim(),
                            style: TextStyle(
                              fontSize: 12,
                              color: context.appColors.inkSoft,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (applying || controller.updateDone) ...<Widget>[
            const SizedBox(height: 14),
            _buildUpdateProgress(applying, status, stateLabel),
          ],
          if (_showChangelog) ...<Widget>[
            const SizedBox(height: 14),
            _buildChangelogPanel(controller),
          ],
        ],
      ),
    );
  }

  Widget _buildUpdateProgress(
    bool applying,
    UpdateStatusResponse? status,
    String stateLabel,
  ) {
    final controller = widget.controller;
    if (controller.updateDone) {
      return InfoBanner(
        message: controller.updateDoneMessage.isEmpty
            ? '服务端升级完成，服务已重启。'
            : controller.updateDoneMessage,
        icon: Icons.check_circle_outline_rounded,
        foreground: context.appColors.jade,
        background: context.appColors.jadeSoft,
      );
    }
    final percent = status?.effectivePercent ?? 0;
    final isDownloading = status?.state == 'downloading';
    return AdminNestedPanel(
      padding: const EdgeInsets.all(14),
      radius: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  '升级进行中：${stateLabel.isEmpty ? '处理中' : stateLabel}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: context.appColors.ink,
                  ),
                ),
              ),
              if (isDownloading && percent > 0)
                Text(
                  '${percent.round()}%',
                  style: TextStyle(fontSize: 12, color: context.appColors.muted),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: isDownloading && percent > 0 ? percent / 100 : null,
              minHeight: 7,
            ),
          ),
          if (status != null && status.message.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              status.message.trim(),
              style: TextStyle(
                fontSize: 12,
                color: context.appColors.muted,
                height: 1.45,
              ),
            ),
          ],
          const SizedBox(height: 6),
          AdminInfoNote(
            message: status?.state == 'restarting'
                ? '服务端正在重启，客户端会自动探测健康状态；重启完成后当前登录会失效，需要重新登录。'
                : '升级期间请勿关闭服务端电源；状态会自动刷新。',
          ),
        ],
      ),
    );
  }

  Widget _buildChangelogPanel(AdminMaintenanceController controller) {
    return AdminNestedPanel(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 16),
      radius: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: AdminSubSectionTitle('更新记录')),
              IconButton(
                onPressed: controller.changelogLoading
                    ? null
                    : () => controller.loadChangelog(force: true),
                tooltip: '重新读取更新记录',
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
          if (controller.changelogLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (controller.changelogError != null)
            ErrorBanner(
              message: controller.changelogError!,
              onRetry: () => controller.loadChangelog(force: true),
            )
          else if (controller.changelog == null ||
              !controller.changelog!.found ||
              controller.changelog!.content.trim().isEmpty)
            const AdminEmptyHint(
              message: '未找到安装目录下的 update.md 更新记录文件。',
              icon: Icons.description_outlined,
            )
          else ...<Widget>[
            SelectableText.rich(
              _buildMarkdownSpan(context, controller.changelog!.content),
              style: TextStyle(
                fontSize: 12.5,
                color: context.appColors.inkSoft,
                height: 1.55,
              ),
            ),
            if (controller.changelog!.updatedAt.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                '文件更新于 ${formatDateTime(controller.changelog!.updatedAt)}'
                '${controller.changelog!.path.isNotEmpty ? ' · ${controller.changelog!.path}' : ''}',
                style: TextStyle(
                  fontSize: 11,
                  color: context.appColors.mutedLight,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

String _updateStateLabel(String state) {
  switch (state) {
    case 'idle':
      return '空闲';
    case 'checking':
      return '检查更新';
    case 'downloading':
      return '下载新版本';
    case 'installing':
      return '安装新版本';
    case 'restarting':
      return '重启服务';
    case 'done':
      return '升级完成';
    case 'error':
      return '升级失败';
    default:
      return state;
  }
}

TextSpan _buildMarkdownSpan(BuildContext context, String content) {
  final spans = <InlineSpan>[];
  final lines = content.replaceAll('\r\n', '\n').split('\n');
  for (var i = 0; i < lines.length; i++) {
    final raw = lines[i];
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      spans.add(const TextSpan(text: '\n'));
      continue;
    }
    var text = raw;
    TextStyle? lineStyle;
    if (trimmed.startsWith('# ')) {
      // Skip the document title; the page already has its own heading.
      continue;
    } else if (trimmed.startsWith('### ')) {
      text = trimmed.substring(4).trim();
      lineStyle = TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w800,
        color: context.appColors.ink,
      );
    } else if (trimmed.startsWith('## ')) {
      text = trimmed.substring(3).trim();
      lineStyle = TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w800,
        color: context.appColors.ink,
      );
    } else if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
      text = '• ${trimmed.substring(2).trim()}';
    }
    spans.addAll(_inlineMarkdownSpans(context, text, lineStyle));
    if (i != lines.length - 1) spans.add(const TextSpan(text: '\n'));
  }
  return TextSpan(children: spans);
}

List<InlineSpan> _inlineMarkdownSpans(
  BuildContext context,
  String text,
  TextStyle? baseStyle,
) {
  final pattern = RegExp(r'(\*\*[^*]+\*\*|`[^`]+`)');
  final result = <InlineSpan>[];
  var cursor = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > cursor) {
      result.add(
        TextSpan(text: text.substring(cursor, match.start), style: baseStyle),
      );
    }
    final token = match.group(0)!;
    if (token.startsWith('**') && token.endsWith('**')) {
      result.add(
        TextSpan(
          text: token.substring(2, token.length - 2),
          style: (baseStyle ?? const TextStyle()).copyWith(
            fontWeight: FontWeight.w800,
            color: context.appColors.ink,
          ),
        ),
      );
    } else {
      result.add(
        TextSpan(
          text: token.substring(1, token.length - 1),
          style: (baseStyle ?? const TextStyle()).copyWith(
            fontFamily: 'monospace',
            fontSize: 11.5,
            color: context.appColors.pine700,
            backgroundColor: context.appColors.jadeSoft,
          ),
        ),
      );
    }
    cursor = match.end;
  }
  if (cursor < text.length) {
    result.add(TextSpan(text: text.substring(cursor), style: baseStyle));
  }
  return result;
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.session, required this.onAction});

  final AuthSessionInfo session;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final ip = session.ip.trim().isEmpty ? '未知地址' : session.ip.trim();
    final userAgent = session.userAgent.trim();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: session.current ? context.appColors.jadeSoft : context.appColors.paperStrong,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: session.current ? context.appColors.pine600 : context.appColors.line,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      ip,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: context.appColors.ink,
                      ),
                    ),
                    if (session.current)
                      const AdminStatusPill(
                        label: '当前设备',
                        tone: AdminTone.success,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '登录 ${formatDateTime(session.createdAt)} · 最近活跃 ${formatDateTime(session.lastSeenAt)} · 过期 ${formatDateTime(session.expiresAt)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.appColors.muted,
                    height: 1.45,
                  ),
                ),
                if (userAgent.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Tooltip(
                    message: userAgent,
                    child: Text(
                      userAgent,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.appColors.mutedLight,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: onAction,
            style: session.current
                ? OutlinedButton.styleFrom(
                    foregroundColor: context.appColors.clay,
                    side: BorderSide(
                      color: context.appColors.clay.withValues(alpha: 0.35),
                    ),
                  )
                : null,
            child: Text(session.current ? '退出登录' : '退出该设备'),
          ),
        ],
      ),
    );
  }
}

class _UpdateInfoRow extends StatelessWidget {
  const _UpdateInfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: context.appColors.muted),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: context.appColors.inkSoft,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
