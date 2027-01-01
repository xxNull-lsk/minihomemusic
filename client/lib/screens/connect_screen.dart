import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../widgets/brand_mark.dart';
import '../widgets/common.dart';
import '../widgets/hero_backdrop.dart';
import 'client_log_view.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  late final TextEditingController _serverController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  late final TextEditingController _confirmController;
  final FocusNode _serverFocus = FocusNode();
  final FocusNode _usernameFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();

  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    final defaultUrl = defaultTargetPlatform == TargetPlatform.android
        ? 'http://10.0.2.2:8090'
        : 'http://127.0.0.1:8090';
    _serverController = TextEditingController(
      text: controller.savedServerUrl.isNotEmpty
          ? controller.savedServerUrl
          : defaultUrl,
    );
    final status = controller.authStatus;
    _usernameController = TextEditingController(
      text: controller.lastUsername.isNotEmpty
          ? controller.lastUsername
          : (status != null && !status.configured ? 'admin' : ''),
    );
    _passwordController = TextEditingController();
    _confirmController = TextEditingController();
  }

  @override
  void dispose() {
    _serverController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    _serverFocus.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  Future<void> _connect() async {
    if (_busy) return;
    _clearError();
    setState(() => _busy = true);
    try {
      final status = await widget.controller.connectToServer(
        _serverController.text,
      );
      if (!mounted) return;
      if (!status.configured) {
        _usernameController.text = 'admin';
        _passwordController.clear();
        _confirmController.clear();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _usernameFocus.requestFocus();
        });
      } else {
        if (_usernameController.text.trim().isEmpty &&
            widget.controller.lastUsername.isNotEmpty) {
          _usernameController.text = widget.controller.lastUsername;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_usernameController.text.trim().isEmpty) {
            _usernameFocus.requestFocus();
          } else {
            _passwordFocus.requestFocus();
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitAuth() async {
    if (_busy) return;
    final controller = widget.controller;
    final status = controller.authStatus;
    if (status == null) return;
    _clearError();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (username.isEmpty) {
      setState(() => _error = '请填写用户名');
      return;
    }
    if (!status.configured) {
      if (!status.lan) return;
      if (username.runes.length < 2 || username.runes.length > 32) {
        setState(() => _error = '用户名长度需为 2-32 个字符');
        return;
      }
      if (password.runes.length < 8) {
        setState(() => _error = '密码至少需要 8 个字符');
        return;
      }
      if (password != _confirmController.text) {
        setState(() => _error = '两次输入的密码不一致');
        return;
      }
    } else if (password.isEmpty) {
      setState(() => _error = '请填写密码');
      return;
    }

    setState(() => _busy = true);
    try {
      if (status.configured) {
        await controller.login(username, password);
      } else {
        await controller.setup(username, password);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectLocal() async {
    if (_busy) return;
    _clearError();
    setState(() => _busy = true);
    try {
      await widget.controller.connectLocal();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeServer() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.disconnectServer();
      if (mounted) {
        _passwordController.clear();
        _confirmController.clear();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _serverFocus.requestFocus();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(Object error) {
    if (error is ApiError) return error.message;
    if (error is FormatException) return error.message;
    return error.toString().replaceFirst('Exception: ', '');
  }

  void _openClientLogs() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ClientLogView(log: widget.controller.clientLogs),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final status = controller.authStatus;
        final showAuth =
            controller.stage == AppStage.needAuth && status != null;
        return Scaffold(
          body: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 980;
              if (wide) {
                return Row(
                  children: <Widget>[
                    Expanded(
                      flex: 46,
                      child: _BrandPanel(controller: controller, wide: true),
                    ),
                    Expanded(
                      flex: 54,
                      child: _FormSide(
                        child: showAuth
                            ? _buildAuthCard(status)
                            : _buildServerCard(),
                      ),
                    ),
                  ],
                );
              }
              return Column(
                children: <Widget>[
                  _BrandPanel(controller: controller, wide: false),
                  Expanded(
                    child: _FormSide(
                      child: showAuth
                          ? _buildAuthCard(status)
                          : _buildServerCard(),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildServerCard() {
    final controller = widget.controller;
    final error = _error ?? controller.bootError;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(26, 26, 26, 24),
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              PillBadge(
                label: controller.isLocalMode ? '本机独立模式' : '连接音乐台',
                icon: controller.isLocalMode
                    ? Icons.offline_bolt_rounded
                    : Icons.wifi_tethering_rounded,
              ),
              const SizedBox(height: 14),
              Text(
                controller.isLocalMode ? '启动本机独立服务' : '连接你的 MiniHomeMusic',
                style: pinDisplayStyle(context, size: 24),
              ),
              const SizedBox(height: 8),
              Text(
                '无需单独部署服务器：完整曲库、在线搜歌、插件、语音和 AI 功能都在本机内嵌运行；也可以连接远程服务器。',
                style: TextStyle(
                  fontSize: 13.5,
                  color: context.appColors.muted,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy || controller.localStarting
                    ? null
                    : _connectLocal,
                icon: controller.localStarting
                    ? SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.appColors.ink,
                        ),
                      )
                    : const Icon(Icons.offline_bolt_rounded, size: 19),
                label: Text(
                  controller.localStarting
                      ? '正在启动本机服务…'
                      : (controller.isLocalMode ? '重试启动本机模式' : '使用本机独立模式'),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: <Widget>[
                  Expanded(child: Divider(color: context.appColors.line)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      '或连接远程服务器',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.appColors.mutedLight,
                      ),
                    ),
                  ),
                  Expanded(child: Divider(color: context.appColors.line)),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '连接你的远程 MiniHomeMusic',
                style: pinDisplayStyle(context, size: 21),
              ),
              const SizedBox(height: 6),
              Text(
                '输入运行 MiniHomeMusic 服务的地址。局域网内可直接填 IP 与端口；公网访问请使用 HTTPS 反向代理地址。',
                style: TextStyle(
                  fontSize: 13.5,
                  color: context.appColors.muted,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                '服务器地址',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: context.appColors.inkSoft,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _serverController,
                focusNode: _serverFocus,
                enabled: !_busy,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                autocorrect: false,
                enableSuggestions: false,
                onSubmitted: (_) => _connect(),
                onChanged: (_) => _clearError(),
                decoration: const InputDecoration(
                  hintText: 'http://192.168.1.10:8090',
                  prefixIcon: Icon(Icons.dns_rounded, size: 20),
                  helperText: 'Android 模拟器可访问 10.0.2.2；真机请填服务端局域网 IP 或域名',
                  helperMaxLines: 2,
                ),
              ),
              if (error != null) ...<Widget>[
                const SizedBox(height: 14),
                ErrorBanner(message: error),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _busy ? null : _connect,
                icon: _busy
                    ? SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.appColors.ink,
                        ),
                      )
                    : const Icon(Icons.link_rounded, size: 19),
                label: Text(_busy ? '正在连接…' : '连接服务器'),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.center,
                child: TextButton.icon(
                  onPressed: _openClientLogs,
                  icon: const Icon(Icons.receipt_long_outlined, size: 17),
                  label: const Text('查看客户端日志'),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 15,
                    color: context.appColors.mutedLight,
                  ),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '连接后会使用服务端的管理员账号登录；首次使用需在局域网内创建管理员。',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.appColors.mutedLight,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAuthCard(AuthStatus status) {
    final configured = status.configured;
    final lan = status.lan;
    final error = _error ?? widget.controller.bootError;
    final canSetup = configured || lan;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(26, 26, 26, 24),
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  PillBadge(
                    label: configured ? '管理员登录' : '首次初始化 · 创建管理员',
                    icon: configured
                        ? Icons.login_rounded
                        : Icons.person_add_alt_1_rounded,
                  ),
                  const Spacer(),
                  if (configured)
                    Chip(
                      avatar: Icon(
                        lan ? Icons.lan_rounded : Icons.public_rounded,
                        size: 15,
                        color: lan
                            ? context.appColors.jade
                            : context.appColors.amberDeep,
                      ),
                      label: Text(lan ? '局域网' : '公网'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                configured ? '登录 MiniHomeMusic' : '创建管理员账号',
                style: pinDisplayStyle(context, size: 24),
              ),
              const SizedBox(height: 8),
              Text(
                configured
                    ? '输入管理员用户名和密码。登录后可管理曲库、在线搜歌，并把歌曲缓存到本机播放。'
                    : '首次使用请先创建管理员账号：用户名 2-32 个字符，密码至少 8 个字符。',
                style: TextStyle(
                  fontSize: 13.5,
                  color: context.appColors.muted,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: context.appColors.fog,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.dns_rounded,
                      size: 15,
                      color: context.appColors.muted,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        widget.controller.savedServerUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.appColors.inkSoft,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _changeServer,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        minimumSize: const Size(0, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        '更换服务器',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              if (!configured && !lan) ...<Widget>[
                const SizedBox(height: 12),
                const ErrorBanner(
                  message: '首次初始化账号只能在局域网内完成，请先在本机或家庭局域网内打开客户端。',
                ),
              ],
              const SizedBox(height: 18),
              Text(
                '用户名',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: context.appColors.inkSoft,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _usernameController,
                focusNode: _usernameFocus,
                enabled: !_busy,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: const <String>[AutofillHints.username],
                onChanged: (_) => _clearError(),
                onSubmitted: (_) => _passwordFocus.requestFocus(),
                decoration: InputDecoration(
                  hintText: configured ? '输入管理员用户名' : '2-32 个字符，默认 admin',
                  prefixIcon: const Icon(
                    Icons.person_outline_rounded,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '密码',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: context.appColors.inkSoft,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _passwordController,
                focusNode: _passwordFocus,
                enabled: !_busy,
                obscureText: _obscure,
                textInputAction: configured
                    ? TextInputAction.done
                    : TextInputAction.next,
                autofillHints: <String>[
                  configured
                      ? AutofillHints.password
                      : AutofillHints.newPassword,
                ],
                onChanged: (_) => _clearError(),
                onSubmitted: (_) {
                  if (configured) {
                    _submitAuth();
                  } else {
                    FocusScope.of(context).nextFocus();
                  }
                },
                decoration: InputDecoration(
                  hintText: configured ? '输入密码' : '至少 8 个字符',
                  prefixIcon: const Icon(Icons.lock_outline_rounded, size: 20),
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => _obscure = !_obscure),
                    tooltip: _obscure ? '显示密码' : '隐藏密码',
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 19,
                    ),
                  ),
                ),
              ),
              if (!configured) ...<Widget>[
                const SizedBox(height: 14),
                Text(
                  '确认密码',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: context.appColors.inkSoft,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _confirmController,
                  enabled: !_busy,
                  obscureText: _obscure,
                  textInputAction: TextInputAction.done,
                  autofillHints: const <String>[AutofillHints.newPassword],
                  onChanged: (_) => _clearError(),
                  onSubmitted: (_) => _submitAuth(),
                  decoration: const InputDecoration(
                    hintText: '再次输入密码',
                    prefixIcon: Icon(Icons.verified_user_outlined, size: 20),
                  ),
                ),
              ],
              if (error != null) ...<Widget>[
                const SizedBox(height: 14),
                ErrorBanner(message: error),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _busy || !canSetup ? null : _submitAuth,
                icon: _busy
                    ? SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.appColors.ink,
                        ),
                      )
                    : Icon(
                        configured
                            ? Icons.login_rounded
                            : Icons.check_circle_outline_rounded,
                        size: 19,
                      ),
                label: Text(
                  _busy
                      ? (configured ? '正在登录…' : '正在初始化…')
                      : (configured ? '登录' : '创建管理员并进入'),
                ),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.center,
                child: TextButton.icon(
                  onPressed: _openClientLogs,
                  icon: const Icon(Icons.receipt_long_outlined, size: 17),
                  label: const Text('查看客户端日志'),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.controller.isLocalMode
                    ? '本机独立模式使用内嵌服务账号；可在「后台管理 → 访问与维护」查看本机管理员账号密码或修改密码。'
                    : (configured
                          ? '管理员账号保存在服务端，请妥善保管；连续输错密码可能会被暂时限制登录。'
                          : '首次初始化仅允许局域网访问；完成后即可在多端登录使用。'),
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.appColors.mutedLight,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FormSide extends StatelessWidget {
  const _FormSide({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: context.appColors.isLiquidGlass
          ? Colors.transparent
          : context.appColors.fog,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _BrandPanel extends StatelessWidget {
  const _BrandPanel({required this.controller, required this.wide});

  final AppController controller;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return HeroBackdrop(
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            wide ? 46 : 22,
            wide ? 42 : 24,
            wide ? 46 : 22,
            wide ? 36 : 22,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const BrandMark(size: 46),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'MiniHomeMusic',
                        style: TextStyle(
                          color: colors.onDeep,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      Text(
                        '小家音乐台',
                        style: TextStyle(
                          color: colors.onDeepMuted,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                ],
              ),
              SizedBox(height: wide ? 64 : 26),
              if (wide)
                PillBadge(
                  label: 'Android · iOS · 桌面客户端',
                  icon: Icons.devices_rounded,
                  foreground: colors.isLiquidGlass
                      ? Colors.white
                      : colors.amber,
                  background: colors.isLiquidGlass
                      ? Colors.white.withValues(alpha: 0.18)
                      : colors.amber.withValues(alpha: 0.16),
                ),
              if (wide) const SizedBox(height: 16),
              Text(
                wide ? '把音乐放出来，\n也把音乐留在本机。' : '把音乐留在本机。',
                style: pinDisplayStyle(
                  context,
                  size: wide ? 38 : 25,
                  color: colors.onDeep,
                ),
              ),
              SizedBox(height: wide ? 18 : 10),
              Text(
                '手机和桌面直接连接 MiniHomeMusic，无需打开浏览器。在线歌曲播放一次后自动缓存到本机，再次播放直接读取本地文件，节省带宽。',
                style: TextStyle(
                  color: colors.onDeepMuted,
                  fontSize: wide ? 14.5 : 13,
                  height: 1.65,
                ),
              ),
              if (wide) ...<Widget>[
                const SizedBox(height: 36),
                const _FeatureLine(
                  icon: Icons.offline_pin_rounded,
                  title: '自动本地缓存',
                  subtitle: '已听过的音频保存在设备上，断点续传、不重复下载',
                ),
                _FeatureLine(
                  icon: Icons.headphones_rounded,
                  title: '手机与桌面直接播放',
                  subtitle: '同一份曲库、收藏和播放队列，实时同步',
                ),
                _FeatureLine(
                  icon: Icons.speaker_rounded,
                  title: '局域网控制小爱音箱',
                  subtitle: '在家可切到小爱音箱，公网访问仅本机播放',
                ),
                const SizedBox(height: 36),
              ],
              Row(
                children: <Widget>[
                  Icon(
                    Icons.shield_outlined,
                    size: 15,
                    color: colors.onDeepSubtle,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '账号密码只提交给你的 MiniHomeMusic 服务，客户端不保存密码。',
                      style: TextStyle(
                        color: colors.onDeepSubtle,
                        fontSize: 11.5,
                        height: 1.4,
                      ),
                    ),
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

class _FeatureLine extends StatelessWidget {
  const _FeatureLine({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: colors.onDeep.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              icon,
              size: 19,
              color: colors.isLiquidGlass ? Colors.white : colors.amber,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    color: colors.onDeep,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: colors.onDeepMuted,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
