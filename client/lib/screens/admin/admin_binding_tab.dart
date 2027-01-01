import 'package:flutter/material.dart';

import '../../models/admin_models.dart';
import '../../models/models.dart';
import '../../state/admin_binding_controller.dart';
import '../../state/app_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'admin_widgets.dart';

class AdminBindingTab extends StatefulWidget {
  const AdminBindingTab({
    super.key,
    required this.app,
    required this.controller,
  });

  final AppController app;
  final AdminBindingController controller;

  @override
  State<AdminBindingTab> createState() => _AdminBindingTabState();
}

class _AdminBindingTabState extends State<AdminBindingTab> {
  late final TextEditingController _accountController;
  late final TextEditingController _passwordController;
  late final TextEditingController _cookieController;
  late final TextEditingController _hostnameController;
  late final FocusNode _accountFocus;
  late final FocusNode _hostnameFocus;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _accountController = TextEditingController(
      text: widget.app.settings.account,
    );
    _passwordController = TextEditingController();
    _cookieController = TextEditingController();
    _hostnameController = TextEditingController(
      text: widget.app.settings.hostname,
    );
    _accountFocus = FocusNode();
    _hostnameFocus = FocusNode();
    widget.app.addListener(_syncFromApp);
  }

  @override
  void dispose() {
    widget.app.removeListener(_syncFromApp);
    _accountController.dispose();
    _passwordController.dispose();
    _cookieController.dispose();
    _hostnameController.dispose();
    _accountFocus.dispose();
    _hostnameFocus.dispose();
    super.dispose();
  }

  void _syncFromApp() {
    if (!mounted) return;
    final settings = widget.app.settings;
    if (!_accountFocus.hasFocus &&
        _accountController.text != settings.account) {
      _accountController.text = settings.account;
    }
    if (!_hostnameFocus.hasFocus &&
        _hostnameController.text != settings.hostname) {
      _hostnameController.text = settings.hostname;
    }
  }

  Future<void> _bindPassword() async {
    FocusScope.of(context).unfocus();
    await widget.controller.bindWithPassword(
      account: _accountController.text,
      password: _passwordController.text,
    );
    if (!mounted) return;
    if (widget.controller.bindingError == null) {
      _passwordController.clear();
      setState(() {});
    }
  }

  Future<void> _saveAccountOnly() async {
    final ok = await widget.controller.saveAccount(_accountController.text);
    if (ok && mounted) setState(() {});
  }

  Future<void> _bindCookie() async {
    FocusScope.of(context).unfocus();
    await widget.controller.bindWithCookie(cookie: _cookieController.text);
    if (!mounted) return;
    if (widget.controller.bindingError == null) {
      _cookieController.clear();
      setState(() {});
    }
  }

  Future<void> _saveHostname() async {
    FocusScope.of(context).unfocus();
    await widget.controller.saveHostname(_hostnameController.text);
  }

  Future<void> _openQrDialog() async {
    FocusScope.of(context).unfocus();
    await showDialog<void>(
      context: context,
      barrierColor: context.appColors.pine950.withValues(alpha: 0.55),
      builder: (dialogContext) => _QrLoginDialog(
        controller: widget.controller,
        canUse: widget.app.isLan,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[widget.app, widget.controller]),
      builder: (context, _) {
        final app = widget.app;
        final controller = widget.controller;
        final settings = app.settings;
        return SingleChildScrollView(
          padding: const EdgeInsets.only(top: 2, bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildAccountCard(app, controller, settings),
              const SizedBox(height: 14),
              _buildPlaybackCard(app, controller),
              const SizedBox(height: 14),
              const AdminInfoNote(
                message:
                    '密码和 Cookie 只提交给服务端保存，客户端不会保存或展示已保存的密码。修改账号或密码后仍需要刷新设备并确认已成功绑定。',
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAccountCard(
    AppController app,
    AdminBindingController controller,
    Settings settings,
  ) {
    final isLan = app.isLan;
    final bound = app.bound;
    final devices = app.devices.devices;
    final canUse = isLan;
    final busy =
        controller.isBusy('bindPassword') || controller.isBusy('settings');
    final bindPasswordBusy = controller.isBusy('bindPassword');
    final bindCookieBusy = controller.isBusy('bindCookie');
    final busyDevices = controller.isBusy('refreshDevices');
    final ttsBusy = controller.isBusy('tts');
    final hasDevice = settings.deviceDid.isNotEmpty || devices.isNotEmpty;
    final showCookiePanel = !settings.passwordSet && settings.cookieSet;
    return SectionCard(
      title: '智能音箱',
      subtitle: '登录小米账号后即可发现小爱音箱，并把音乐推送到音箱播放。',
      trailing: AdminStatusPill(
        label: devices.isEmpty ? '未连接设备' : '${devices.length} 台设备',
        tone: devices.isEmpty ? AdminTone.warning : AdminTone.success,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              AdminStatusPill(
                label: bound ? '已绑定小米账号' : '未绑定小米账号',
                tone: bound ? AdminTone.success : AdminTone.warning,
              ),
              AdminStatusPill(
                label: isLan ? '局域网访问' : '公网访问',
                tone: isLan ? AdminTone.success : AdminTone.neutral,
              ),
            ],
          ),
          if (!isLan) ...<Widget>[
            const SizedBox(height: 12),
            InfoBanner(
              message:
                  '当前为公网访问：小爱音箱设备发现、扫码登录、语音与音箱播放控制仅支持局域网使用；本地曲库、在线搜歌与浏览器播放仍可正常使用。',
              icon: Icons.lan_outlined,
              foreground: context.appColors.amberDeep,
              background: context.appColors.amberSoft,
            ),
          ],
          const SizedBox(height: 16),
          AdminFormGrid(
            children: <Widget>[
              AdminField(
                label: '小米账号',
                child: TextField(
                  controller: _accountController,
                  focusNode: _accountFocus,
                  enabled: !busy,
                  autocorrect: false,
                  decoration: const InputDecoration(hintText: '手机号、邮箱或小米 ID'),
                ),
              ),
              AdminField(
                label: '密码',
                labelTrailing: settings.passwordSet
                    ? const AdminSavedNotice('已保存')
                    : null,
                child: TextField(
                  controller: _passwordController,
                  enabled: !busy,
                  obscureText: _obscurePassword,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => _bindPassword(),
                  decoration: InputDecoration(
                    hintText: settings.passwordSet ? '留空保持不变' : '输入小米账号密码',
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 19,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (controller.bindingError != null)
            AdminFieldErrorText(controller.bindingError!),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton.icon(
                onPressed: !canUse || busy ? null : _bindPassword,
                icon: bindPasswordBusy
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.appColors.ink,
                        ),
                      )
                    : const Icon(Icons.link_rounded, size: 18),
                label: Text(bindPasswordBusy ? '正在连接设备…' : '保存并连接设备'),
              ),
              OutlinedButton(
                onPressed: busy ? null : _saveAccountOnly,
                child: const Text('仅保存账号'),
              ),
            ],
          ),
          if (!canUse) ...<Widget>[
            const SizedBox(height: 8),
            const AdminHintText('公网访问下不能进行小米账号绑定或读取设备，请回到家庭局域网后操作。'),
          ],
          const SizedBox(height: 16),
          _buildQrRow(canUse),
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.appColors.line)),
            ),
            child: Theme(
              data: Theme.of(
                context,
              ).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                initiallyExpanded: showCookiePanel,
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(top: 4, bottom: 4),
                iconColor: context.appColors.pine700,
                collapsedIconColor: context.appColors.muted,
                shape: const Border(),
                collapsedShape: const Border(),
                title: Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        '使用浏览器登录信息（可选）',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: context.appColors.muted,
                        ),
                      ),
                    ),
                    if (settings.cookieSet) ...<Widget>[
                      const SizedBox(width: 8),
                      const AdminSavedNotice('已保存'),
                    ],
                  ],
                ),
                children: <Widget>[
                  AdminField(
                    label: '浏览器登录信息（Cookie）',
                    hint: '遇到小米安全验证时，可粘贴从浏览器登录小米账号后复制的登录信息；也可以继续使用旧版本保存的登录信息。',
                    child: TextField(
                      controller: _cookieController,
                      enabled: !bindCookieBusy,
                      maxLines: 2,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        hintText: settings.cookieSet
                            ? '留空保持不变'
                            : 'userId=...; passToken=... 或 userId=...; serviceToken=...',
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: !canUse || bindCookieBusy ? null : _bindCookie,
                      icon: bindCookieBusy
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.link_rounded, size: 17),
                      label: Text(bindCookieBusy ? '正在绑定…' : '使用 Cookie 绑定'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _buildDeviceRow(
            app: app,
            controller: controller,
            settings: settings,
            devices: devices,
            canUse: canUse,
            hasDevice: hasDevice,
            busyDevices: busyDevices,
            ttsBusy: ttsBusy,
          ),
          if (controller.devicesError != null)
            AdminFieldErrorText(controller.devicesError!),
          if (app.devices.error != null &&
              app.devices.error!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            InfoBanner(
              message: app.devices.error!,
              icon: Icons.warning_amber_rounded,
              foreground: context.appColors.amberDeep,
              background: context.appColors.amberSoft,
            ),
          ],
          if (!canUse) ...<Widget>[
            const SizedBox(height: 8),
            const AdminHintText('公网访问不会返回小爱音箱列表，也无法刷新设备或发送语音测试。'),
          ] else if (devices.isEmpty) ...<Widget>[
            const SizedBox(height: 8),
            const AdminHintText('暂未发现小爱音箱。确认账号已绑定、音箱和设备在同一个家庭局域网，然后点击“刷新设备”。'),
          ],
          const SizedBox(height: 16),
          AdminToggleField(
            title: '启用语音口令',
            subtitle: '允许通过小爱音箱说出语音指令点歌或控制设备。',
            value: settings.voiceEnabled,
            onChanged: controller.isBusy('settings')
                ? null
                : (value) => controller.saveVoiceEnabled(value),
          ),
          const SizedBox(height: 12),
          const AdminHintText(
            '小米账号和密码只保存在这台设备上。频繁登录可能触发小米安全验证，建议连接成功后不要反复刷新设备。',
          ),
        ],
      ),
    );
  }

  Widget _buildQrRow(bool canUse) {
    final button = OutlinedButton.icon(
      onPressed: !canUse ? null : _openQrDialog,
      icon: const Icon(Icons.qr_code_2_rounded, size: 17),
      label: const Text('扫码登录'),
    );
    final copy = Row(
      children: <Widget>[
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: context.appColors.paperStrong,
            borderRadius: BorderRadius.circular(11),
            boxShadow: context.appColors.isFlat
                ? const <BoxShadow>[]
                : <BoxShadow>[
                    BoxShadow(
                      color: context.appColors.pine900.withValues(alpha: 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
          ),
          child: Icon(
            Icons.qr_code_2_rounded,
            size: 20,
            color: context.appColors.pine700,
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '使用米家 App 扫码登录',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: context.appColors.ink,
                ),
              ),
              SizedBox(height: 2),
              Text(
                '推荐优先使用扫码登录，无需输入密码，也能避免新设备安全验证。',
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.appColors.muted,
                  height: 1.6,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.appColors.line),
        gradient: context.appColors.isFlat
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  context.appColors.jadeSoft.withValues(alpha: 0.68),
                  context.appColors.amberSoft.withValues(alpha: 0.36),
                ],
              ),
        color: context.appColors.isFlat
            ? context.appColors.paperStrong
            : null,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 460) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                copy,
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerLeft, child: button),
              ],
            );
          }
          return Row(
            children: <Widget>[
              Expanded(child: copy),
              const SizedBox(width: 14),
              button,
            ],
          );
        },
      ),
    );
  }

  Widget _buildDeviceRow({
    required AppController app,
    required AdminBindingController controller,
    required Settings settings,
    required List<Device> devices,
    required bool canUse,
    required bool hasDevice,
    required bool busyDevices,
    required bool ttsBusy,
  }) {
    final settingsBusy = controller.isBusy('settings');
    final currentDid = settings.deviceDid.trim();
    final known = devices.any((device) => device.did == currentDid);
    final disabled = !canUse || settingsBusy || busyDevices || devices.isEmpty;
    final items = <DropdownMenuItem<String>>[
      DropdownMenuItem<String>(
        value: '',
        child: Text(
          devices.isEmpty ? '暂无设备，先保存并刷新' : '自动选择第一台设备',
          style: const TextStyle(fontSize: 13),
        ),
      ),
      for (final device in devices)
        DropdownMenuItem<String>(
          value: device.did,
          child: Text(
            '${device.name}（${device.hardware?.isNotEmpty == true ? device.hardware : device.did}）',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
        ),
      if (currentDid.isNotEmpty && !known)
        DropdownMenuItem<String>(
          value: currentDid,
          child: Text(
            '${_deviceLabel(app, currentDid)}（当前设备）',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
        ),
    ];
    final field = AdminField(
      label: '默认小爱音箱',
      child: DropdownButtonFormField<String>(
        key: ValueKey<String>('binding-device-$currentDid-${devices.length}'),
        initialValue: currentDid,
        isExpanded: true,
        decoration: const InputDecoration(),
        items: items,
        onChanged: disabled
            ? null
            : (value) => controller.saveDeviceDid(value ?? ''),
      ),
    );
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        OutlinedButton.icon(
          onPressed: !canUse || busyDevices ? null : controller.refreshDevices,
          icon: busyDevices
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded, size: 17),
          label: Text(busyDevices ? '刷新中…' : '刷新设备'),
        ),
        OutlinedButton.icon(
          onPressed: !canUse || !hasDevice || ttsBusy
              ? null
              : controller.sendTts,
          icon: ttsBusy
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.volume_up_rounded, size: 17),
          label: Text(ttsBusy ? '发送中…' : '语音测试'),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[field, const SizedBox(height: 10), buttons],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Expanded(child: field),
            const SizedBox(width: 12),
            buttons,
          ],
        );
      },
    );
  }

  String _deviceLabel(AppController app, String did) {
    for (final device in app.devices.devices) {
      if (device.did == did) return device.name;
    }
    return did;
  }

  Widget _buildPlaybackCard(
    AppController app,
    AdminBindingController controller,
  ) {
    final settingsBusy = controller.isBusy('settings');
    final dismissBusy = controller.isBusy('dismissPrompt');
    final showPrompt =
        app.bootstrap?.bindingPromptSeen == false ||
        app.bootstrap?.bindingPromptSeen == null;
    return SectionCard(
      title: '播放与访问',
      subtitle: '配置小爱音箱拉取音频时使用的服务地址，以及首页账号绑定引导。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AdminField(
            label: '音箱推流主机地址',
            hint: app.system.localMode
                ? '留空时使用当前局域网地址和端口。若旧地址已失效，清空并保存即可恢复自动选择。'
                : '小爱音箱需要通过这个地址拉取音频，通常填服务端在家庭局域网中的地址。',
            child: LayoutBuilder(
              builder: (context, constraints) {
                final input = TextField(
                  controller: _hostnameController,
                  focusNode: _hostnameFocus,
                  enabled: !settingsBusy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  onSubmitted: (_) => _saveHostname(),
                  decoration: const InputDecoration(
                    hintText: 'http://192.168.1.10:8090',
                  ),
                );
                final button = OutlinedButton(
                  onPressed: settingsBusy ? null : _saveHostname,
                  child: Text(settingsBusy ? '保存中…' : '保存地址'),
                );
                if (constraints.maxWidth < 460) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      input,
                      const SizedBox(height: 8),
                      button,
                    ],
                  );
                }
                return Row(
                  children: <Widget>[
                    Expanded(child: input),
                    const SizedBox(width: 10),
                    button,
                  ],
                );
              },
            ),
          ),
          if (controller.settingsError != null)
            AdminFieldErrorText(controller.settingsError!),
          if (showPrompt) ...<Widget>[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: dismissBusy ? null : controller.dismissBindingPrompt,
                icon: dismissBusy
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.notifications_off_outlined, size: 17),
                label: Text(dismissBusy ? '正在关闭…' : '关闭首页绑定引导'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QrLoginDialog extends StatefulWidget {
  const _QrLoginDialog({required this.controller, required this.canUse});

  final AdminBindingController controller;
  final bool canUse;

  @override
  State<_QrLoginDialog> createState() => _QrLoginDialogState();
}

class _QrLoginDialogState extends State<_QrLoginDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.controller.startQr();
    });
  }

  @override
  void dispose() {
    widget.controller.cancelQr(notify: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: context.appColors.paperStrong,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: context.appColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 450),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: context.appColors.amberSoft,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      Icons.qr_code_2_rounded,
                      size: 22,
                      color: context.appColors.amberDeep,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '米家 App 扫码登录',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: context.appColors.ink,
                            height: 1.25,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          '打开手机米家 App 扫一扫并确认登录，成功后会自动刷新小爱音箱列表。',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context.appColors.muted,
                            height: 1.65,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) =>
                    _buildQrBody(context, widget.controller),
              ),
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQrBody(BuildContext context, AdminBindingController controller) {
    final canUse = widget.canUse;
    final qr = controller.qr;
    final working = controller.qrStarting || controller.qrBusy;
    if (qr == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (controller.qrStarting)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 22),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                    SizedBox(height: 12),
                    Text(
                      '正在生成登录二维码…',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: context.appColors.muted),
                    ),
                  ],
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
              decoration: BoxDecoration(
                color: context.appColors.fog,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.qr_code_2_rounded,
                    size: 32,
                    color: context.appColors.mutedLight,
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '点击下方按钮生成米家登录二维码，然后用米家 App 扫码确认。',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.appColors.muted,
                        height: 1.55,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (controller.qrError != null) ...<Widget>[
            const SizedBox(height: 12),
            ErrorBanner(
              message: controller.qrError!,
              onRetry: canUse ? controller.startQr : null,
            ),
          ] else if (!controller.qrStarting &&
              controller.qrMessage.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              controller.qrMessage,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: context.appColors.muted,
                height: 1.6,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Center(
            child: OutlinedButton.icon(
              onPressed: !canUse || working ? null : controller.startQr,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(controller.qrStarting ? '生成中…' : '生成登录二维码'),
            ),
          ),
        ],
      );
    }
    final status = controller.qrStatus;
    final statusLabel = switch (status?.status) {
      'authenticated' => '已确认登录',
      'expired' => '二维码已过期',
      'error' => '登录失败',
      _ => '等待扫码',
    };
    final statusTone = switch (status?.status) {
      'authenticated' => AdminTone.success,
      'expired' => AdminTone.warning,
      'error' => AdminTone.error,
      _ => AdminTone.neutral,
    };
    final message = controller.qrMessage.isEmpty
        ? '请打开米家 App，扫一扫并在手机上确认登录'
        : controller.qrMessage;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Center(child: _buildQrFrame(qr)),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            AdminStatusPill(label: statusLabel, tone: statusTone),
            if (controller.qrBusy) ...<Widget>[
              const SizedBox(width: 8),
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: status?.status == 'expired'
                ? context.appColors.amberDeep
                : context.appColors.inkSoft,
            height: 1.6,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '二维码约 ${qr.expiresIn > 0 ? qr.expiresIn : 120} 秒后过期；过期后请刷新或重新生成。',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11.5,
            color: context.appColors.muted,
            height: 1.55,
          ),
        ),
        if (controller.qrError != null) ...<Widget>[
          const SizedBox(height: 12),
          ErrorBanner(message: controller.qrError!),
        ],
        if (controller.qrAuthenticated &&
            controller.qrError != null) ...<Widget>[
          const SizedBox(height: 10),
          Center(
            child: FilledButton.icon(
              onPressed: controller.qrBusy
                  ? null
                  : controller.retryDevicesAfterQr,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(controller.qrBusy ? '读取设备中…' : '重试查找设备'),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            OutlinedButton.icon(
              onPressed: !canUse || working ? null : controller.startQr,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(controller.qrStarting ? '生成中…' : '刷新二维码'),
            ),
            if (controller.qrBusy)
              const OutlinedButton(onPressed: null, child: Text('读取设备中…')),
          ],
        ),
      ],
    );
  }

  Widget _buildQrFrame(QrStartResponse qr) {
    return Container(
      width: 216,
      height: 216,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.appColors.line),
        boxShadow: context.appColors.isFlat
            ? const <BoxShadow>[]
            : <BoxShadow>[
                BoxShadow(
                  color: context.appColors.pine900.withValues(alpha: 0.09),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.network(
          qr.qrUrl,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.qr_code_2_rounded,
                  size: 44,
                  color: context.appColors.mutedLight,
                ),
                SizedBox(height: 8),
                Text(
                  '二维码图片加载失败\n请刷新后重试',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.5, color: context.appColors.muted),
                ),
              ],
            ),
          ),
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return const Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
            );
          },
        ),
      ),
    );
  }
}
