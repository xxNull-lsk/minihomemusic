import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_info.dart';
import '../models/models.dart';
import '../services/client_log.dart';
import '../state/app_controller.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import '../widgets/theme_picker.dart';
import '../widgets/top_tip.dart';
import 'client_log_view.dart';

String _cacheLimitLabel(int bytes) {
  if (bytes < 0) return '无限制';
  const mib = AppController.mib;
  final mb = bytes ~/ mib;
  if (bytes % mib == 0) {
    if (mb >= 1024 && mb % 1024 == 0) {
      return '${mb ~/ 1024} GB';
    }
    return '$mb MB';
  }
  return formatBytes(bytes);
}

class SettingsView extends StatelessWidget {
  const SettingsView({super.key, required this.controller});

  final AppController controller;

  Future<void> _confirmClearCache(BuildContext context) async {
    if (!controller.hasLocalCache) return;
    final entries = controller.cacheEntries;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清理本机缓存？'),
        content: Text(
          '将删除本机缓存的 ${entries.length} 首音频、${controller.cachedCoverCount} 张封面、'
          '${controller.cachedLyricCount} 首歌词和 ${controller.cachedPlaylistCount} 个歌单信息。'
          '正在播放的歌曲不受影响，但下次播放已删除的歌曲时需要重新下载。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: solidFilledButtonStyle(
              background: context.appColors.clay,
              foreground: readableOnColor(context.appColors.clay),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清理缓存'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.clearCache();
    }
  }

  Future<void> _editCustomCacheLimit(BuildContext context) async {
    final currentMb = controller.cacheLimitUnlimited
        ? 100
        : (controller.cacheLimitBytes / AppController.mib).round().clamp(
            100,
            1 << 30,
          );
    final mb = await showDialog<int>(
      context: context,
      builder: (_) => _CacheLimitDialog(initialMb: currentMb),
    );
    if (mb == null) return;
    await controller.setCacheLimit(mb * AppController.mib);
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('退出当前账号？'),
        content: const Text('退出后需要重新登录才能继续使用。本机已缓存的音频会保留，下次登录后仍可直接播放。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.logout();
    }
  }

  Future<void> _confirmChangeServer(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('更换服务器？'),
        content: const Text('将退出当前登录并返回连接页面，本机音频缓存会保留。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('更换服务器'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.disconnectServer();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 840;
        final horizontalPadding = wide ? 24.0 : 14.0;
        final gap = context.appColors.sectionGap;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            18,
            horizontalPadding,
            28,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildAppearanceCard(context),
                  SizedBox(height: gap),
                  _buildCacheCard(context, wide),
                  if (controller.isLan) ...<Widget>[
                    SizedBox(height: gap),
                    _buildPlaybackCard(context),
                  ],
                  SizedBox(height: gap),
                  _buildAccountCard(context),
                  SizedBox(height: gap),
                  _buildClientLogCard(context),
                  SizedBox(height: gap),
                  _buildAboutCard(context),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildAppearanceCard(BuildContext context) {
    final current = AppThemes.of(controller.themeId, hue: controller.hueId);
    final hue = AppHues.of(controller.hueId);
    final colors = context.appColors;
    final comboLabel = hue.followsTheme
        ? current.label
        : '${current.label} · ${hue.label}';
    return SectionCard(
      icon: Icons.palette_outlined,
      title: '外观主题',
      subtitle: '选择界面主题与色调，组合成完整的外观配色，立即生效并保存在这台设备上。',
      trailing: PillBadge(
        label: comboLabel,
        icon: context.appIcons.palette(active: true),
        compact: true,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ThemePickerGrid(
            selected: controller.themeId,
            hue: controller.hueId,
            onSelected: (id) {
              controller.setTheme(id);
            },
          ),
          const SizedBox(height: 18),
          Container(height: 1, color: colors.line),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  context.appIcons.tonality(),
                  size: 17,
                  color: colors.pine700,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '色调',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      hue.followsTheme
                          ? '保留当前主题的原始配色，也可以挑选喜欢的色调搭配主题。'
                          : '已选${hue.label}，将应用到主色、按钮、选中态与高光。',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.muted,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          HuePicker(
            themeId: controller.themeId,
            selected: controller.hueId,
            onSelected: (id) {
              controller.setHue(id);
            },
          ),
          const SizedBox(height: 18),
          Container(height: 1, color: colors.line),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Icon(Icons.wb_cloudy_rounded, size: 18, color: colors.pine700),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '天气动画背景',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _weatherBackgroundSubtitle(),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.muted,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              if (controller.weatherBackgroundEnabled)
                IconButton(
                  onPressed: () => controller.refreshWeather(force: true),
                  tooltip: '刷新天气',
                  icon: Icon(context.appIcons.refresh(active: true), size: 18),
                ),
              Switch(
                value: controller.weatherBackgroundEnabled,
                onChanged: (value) {
                  controller.setWeatherBackgroundEnabled(value);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _weatherBackgroundSubtitle() {
    if (!controller.weatherBackgroundEnabled) {
      return '已关闭，首页与正在播放页面使用主题默认背景。';
    }
    final weather = controller.weather;
    if (weather == null) {
      return '根据当前设备 IP 定位所在区域并获取实时天气，在首页与正在播放页面播放对应动画。';
    }
    final location = weather.location.isEmpty ? '' : '${weather.location} · ';
    final temp = weather.temperatureC == null
        ? ''
        : ' ${weather.temperatureC!.round()}°C';
    return '根据设备 IP 定位播放实时天气：$location${weather.label}$temp';
  }

  Widget _buildCacheCard(BuildContext context, bool wide) {
    final entries = controller.cacheEntries;
    final total = controller.cacheTotalBytes;
    final limit = controller.cacheLimitBytes;
    final unlimited = controller.cacheLimitUnlimited;
    final ratio = !unlimited && limit > 0
        ? (total / limit).clamp(0.0, 1.0)
        : 0.0;
    final limits = <int>{
      ...AppController.cacheLimitChoicesBytes,
      if (!unlimited && limit > 0) limit,
    }.toList()..sort();
    final coverCount = controller.cachedCoverCount;
    final coverBytes = controller.cachedCoverBytes;
    final lyricCount = controller.cachedLyricCount;
    final lyricBytes = controller.cachedLyricBytes;
    final playlistCount = controller.cachedPlaylistCount;
    final playlistBytes = controller.cachedPlaylistBytes;
    final hasCache = controller.hasLocalCache;

    return SectionCard(
      icon: Icons.offline_pin_rounded,
      title: '本机缓存',
      subtitle: '音频、封面、歌词和歌单信息会保存在当前设备，断网时也能继续播放已缓存的歌曲。',
      trailing: IconButton(
        onPressed: controller.refreshBootstrap,
        tooltip: '刷新状态',
        icon: Icon(context.appIcons.refresh(active: true), size: 20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (controller.cacheError != null) ...<Widget>[
            ErrorBanner(message: controller.cacheError!),
            const SizedBox(height: 12),
          ],
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: context.appColors.fog,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '已用音频缓存',
                            style: TextStyle(
                              fontSize: 12,
                              color: context.appColors.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${formatBytes(total)} / ${_cacheLimitLabel(limit)}',
                            style: pinDisplayStyle(
                              context,
                              size: wide ? 24 : 21,
                            ),
                          ),
                        ],
                      ),
                    ),
                    PillBadge(
                      label: '${entries.length} 首已缓存',
                      icon: context.appIcons.musicNote(active: true),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (!unlimited) ...<Widget>[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 8,
                      backgroundColor: context.appColors.line,
                      color: ratio >= 1
                          ? context.appColors.clay
                          : context.appColors.amber,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  unlimited
                      ? '当前音频缓存空间为无限制，不会因空间上限自动清理已缓存歌曲。'
                      : hasCache
                      ? '音频缓存达到上限后会按最近使用时间清理较旧的歌曲；当前正在播放的歌曲不会被立刻删除。'
                      : '暂无缓存。播放歌曲时会自动缓存音频、封面、歌词和歌单信息。',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.appColors.muted,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: context.appColors.fog,
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: <Widget>[
                _CacheStatRow(
                  icon: context.appIcons.musicNote(active: true),
                  label: '音频',
                  value: '${entries.length} 首',
                  size: formatBytes(total),
                ),
                const Divider(height: 1, indent: 48),
                _CacheStatRow(
                  icon: context.appIcons.image(),
                  label: '封面',
                  value: '$coverCount 张',
                  size: formatBytes(coverBytes),
                ),
                const Divider(height: 1, indent: 48),
                _CacheStatRow(
                  icon: context.appIcons.lyrics(),
                  label: '歌词',
                  value: '$lyricCount 首',
                  size: formatBytes(lyricBytes),
                ),
                const Divider(height: 1, indent: 48),
                _CacheStatRow(
                  icon: context.appIcons.queue(),
                  label: '歌单与收藏',
                  value: '$playlistCount 个歌单',
                  size: formatBytes(playlistBytes),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '音频缓存空间上限',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: context.appColors.inkSoft,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              ...limits.map(
                (bytes) => ChoiceChip(
                  label: Text(_cacheLimitLabel(bytes)),
                  selected: !unlimited && controller.cacheLimitBytes == bytes,
                  onSelected: (_) => controller.setCacheLimit(bytes),
                ),
              ),
              ChoiceChip(
                label: const Text('无限制'),
                selected: unlimited,
                onSelected: (_) => controller.setCacheLimit(
                  AppController.unlimitedCacheLimitBytes,
                ),
              ),
              ActionChip(
                avatar: Icon(context.appIcons.settings(), size: 16),
                label: const Text('自定义上限'),
                onPressed: () => _editCustomCacheLimit(context),
              ),
            ],
          ),
          if (controller.cacheDirectoryPath.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(
                    context.appIcons.folder(),
                    size: 15,
                    color: context.appColors.mutedLight,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SelectableText(
                    controller.cacheDirectoryPath,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.appColors.mutedLight,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: !hasCache || controller.cacheClearing
                    ? null
                    : () => _confirmClearCache(context),
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.appColors.clay,
                  side: BorderSide(
                    color: context.appColors.clay.withValues(
                      alpha: !hasCache ? 0.15 : 0.35,
                    ),
                  ),
                ),
                icon: Icon(context.appIcons.deleteSweep(), size: 18),
                label: Text(controller.cacheClearing ? '正在清理…' : '清理全部缓存'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPlaybackCard(BuildContext context) {
    final devices = controller.devices.devices;
    final active = controller.activeTarget;
    final configuredHost = controller.settings.hostname.trim();
    final hostname = configuredHost.isEmpty && controller.system.localMode
        ? controller.system.lanUrls.firstOrNull ?? ''
        : configuredHost;
    return SectionCard(
      icon: context.appIcons.speaker(),
      title: '播放与输出',
      subtitle: '本机播放会播放并缓存音频；局域网内也可以把播放目标切到小爱音箱。',
      trailing: controller.isLan
          ? TextButton.icon(
              onPressed: controller.refreshDevices,
              icon: Icon(context.appIcons.refresh(active: true), size: 16),
              label: const Text('刷新设备'),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (controller.isLocalMode && !controller.localLanEnabled)
            InfoBanner(
              message:
                  '本机独立模式当前仅监听 127.0.0.1。需要小爱音箱或局域网网页端时，请到「后台管理 → 访问与维护 → 本机独立模式」开启局域网访问。',
              icon: context.appIcons.info(active: true),
            )
          else if (!controller.isLan)
            const InfoBanner(
              message: '当前为公网访问：仅支持本机播放和本地音频缓存，小爱音箱控制只在家庭局域网内可用。',
            )
          else if (!controller.bound)
            InfoBanner(
              message: '尚未在服务端绑定小米账号。绑定并刷新设备后，才能切换到小爱音箱；本机播放和缓存不受影响。',
              icon: context.appIcons.info(active: true),
            )
          else if (hostname.isEmpty)
            InfoBanner(
              message: '服务端尚未配置音箱可访问的“主机地址”。请先在服务端系统设置中设置局域网地址，否则小爱音箱无法拉取音频。',
              icon: context.appIcons.warning(active: true),
              foreground: context.appColors.amberDeep,
              background: context.appColors.amberSoft,
            ),
          if ((controller.isLocalMode && !controller.localLanEnabled) ||
              !controller.isLan ||
              !controller.bound)
            const SizedBox(height: 10),
          _TargetOption(
            icon: context.appIcons.headphones(),
            title: '本机播放',
            subtitle: '在手机 / 电脑上播放，首次播放后自动缓存，不重复下载',
            selected: active == OutputTarget.local,
            onTap: () => controller.setTarget(OutputTarget.local),
          ),
          if (controller.canUseSpeaker) ...<Widget>[
            if (devices.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  controller.devices.error?.isNotEmpty == true
                      ? '设备刷新失败：${controller.devices.error}'
                      : '暂未发现小爱音箱，确认设备与小爱音箱在同一局域网、账号已绑定后重试。',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.appColors.muted,
                    height: 1.45,
                  ),
                ),
              )
            else
              ...devices.map(
                (device) => _TargetOption(
                  icon: context.appIcons.speaker(),
                  title: device.name,
                  subtitle: device.online ? '在线 · 局域网音箱' : '离线 · 请检查音箱电源与网络',
                  selected:
                      active == OutputTarget.speaker &&
                      controller.player.deviceDid == device.did,
                  onTap: () => controller.setTarget(
                    OutputTarget.speaker,
                    deviceDid: device.did,
                  ),
                  trailing: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: device.online
                          ? context.appColors.jade
                          : context.appColors.lineStrong,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
          ],
          if (controller.canUseSpeaker && hostname.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Icon(
                  context.appIcons.link(),
                  size: 15,
                  color: context.appColors.mutedLight,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '音箱推流地址：$hostname',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.appColors.mutedLight,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAccountCard(BuildContext context) {
    final auth = controller.authStatus;
    final expiresAt = auth?.expiresAt;
    return SectionCard(
      icon: Icons.dns_rounded,
      title: '服务器与账号',
      subtitle: '登录状态与本地缓存相互独立：退出登录或服务重启后，缓存歌曲仍会保留。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            decoration: BoxDecoration(
              color: context.appColors.fog,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: <Widget>[
                _InfoRow(label: '服务器地址', value: controller.savedServerUrl),
                const Divider(height: 1, indent: 14, endIndent: 14),
                _InfoRow(
                  label: '当前账号',
                  value: auth?.username.isNotEmpty == true
                      ? auth!.username
                      : '—',
                ),
                const Divider(height: 1, indent: 14, endIndent: 14),
                _InfoRow(
                  label: '访问方式',
                  value: controller.isLan ? '局域网访问' : '公网 / 远程访问',
                ),
                const Divider(height: 1, indent: 14, endIndent: 14),
                _InfoRow(
                  label: '实时同步',
                  value: controller.offlineMode
                      ? '离线（仅播放已缓存歌曲）'
                      : controller.realtimeConnected
                      ? '已连接（SSE）'
                      : '重连中…',
                ),
                if (expiresAt != null) ...<Widget>[
                  const Divider(height: 1, indent: 14, endIndent: 14),
                  _InfoRow(
                    label: '登录有效期至',
                    value: formatDateTime(expiresAt.toIso8601String()),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: controller.refreshBootstrap,
                icon: Icon(context.appIcons.sync(active: true), size: 18),
                label: const Text('刷新服务端状态'),
              ),
              OutlinedButton.icon(
                onPressed: () => _confirmChangeServer(context),
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                label: const Text('更换服务器'),
              ),
              OutlinedButton.icon(
                onPressed: () => _confirmLogout(context),
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.appColors.clay,
                  side: BorderSide(
                    color: context.appColors.clay.withValues(alpha: 0.35),
                  ),
                ),
                icon: Icon(context.appIcons.logout(), size: 18),
                label: const Text('退出登录'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openClientLogs(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ClientLogView(log: controller.clientLogs),
      ),
    );
  }

  Future<void> _exportClientLogs(BuildContext context) async {
    ClientLogExportResult? result;
    String? thrown;
    try {
      result = await controller.clientLogs.exportToFile(
        format: ClientLogExportFormat.text,
      );
    } catch (e) {
      thrown = '$e';
    }
    if (!context.mounted) return;
    if (result == null) {
      showTopTip(context, '导出客户端日志失败：${thrown ?? '未知错误'}', error: true);
      return;
    }
    if (result.cancelled) return;
    if (result.succeeded) {
      showTopTip(context, '已导出客户端日志：${result.savedPath}');
      return;
    }
    showTopTip(context, '导出客户端日志失败：${result.error ?? '未知错误'}', error: true);
  }

  Future<void> _confirmClearClientLogs(BuildContext context) async {
    final count = controller.clientLogs.count;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = dialogContext.appColors;
        return AlertDialog(
          title: const Text('清空客户端日志？'),
          content: Text('将删除这台设备上保存的全部客户端日志（共 $count 条），此操作无法撤销。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: solidFilledButtonStyle(
                background: colors.clay,
                foreground: readableOnColor(colors.clay),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('清空'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;
    try {
      await controller.clientLogs.clear();
    } catch (e) {
      if (!context.mounted) return;
      showTopTip(context, '清空客户端日志失败：$e', error: true);
      return;
    }
    if (!context.mounted) return;
    showTopTip(context, '已清空客户端日志');
  }

  Widget _buildClientLogCard(BuildContext context) {
    return ListenableBuilder(
      listenable: controller.clientLogs,
      builder: (context, _) {
        final logs = controller.clientLogs;
        final colors = context.appColors;
        final entries = logs.entries;
        final recent = entries.length <= 3
            ? entries.reversed.toList(growable: false)
            : entries
                  .sublist(entries.length - 3)
                  .reversed
                  .toList(growable: false);
        final hasErrors = logs.errorCount > 0;
        final hasLogs = logs.count > 0;
        return SectionCard(
          icon: context.appIcons.receipt(active: true),
          title: '客户端日志',
          subtitle: '记录本机的连接、播放、缓存与错误信息，仅保存在当前设备，便于排查和反馈问题。',
          trailing: PillBadge(
            label: hasErrors
                ? '${logs.count} 条 · ${logs.errorCount} 个错误'
                : '${logs.count} 条',
            icon: context.appIcons.receipt(active: true),
            foreground: hasErrors ? colors.clay : null,
            background: hasErrors ? colors.claySoft : null,
            compact: true,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (logs.writeError != null) ...<Widget>[
                ErrorBanner(message: logs.writeError!),
                const SizedBox(height: 12),
              ],
              if (logs.directoryPath.isNotEmpty) ...<Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        context.appIcons.folder(),
                        size: 15,
                        color: colors.mutedLight,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SelectableText(
                        logs.directoryPath,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: colors.mutedLight,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              if (recent.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 16,
                  ),
                  decoration: BoxDecoration(
                    color: colors.fog,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.inbox_outlined,
                        size: 20,
                        color: colors.mutedLight,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '暂无客户端日志。连接、播放、缓存和后台播放等操作产生的记录会显示在这里。',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colors.muted,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  decoration: BoxDecoration(
                    color: colors.fog,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: <Widget>[
                      for (var i = 0; i < recent.length; i++) ...<Widget>[
                        _ClientLogPreviewRow(entry: recent[i]),
                        if (i != recent.length - 1)
                          const Divider(height: 1, indent: 12, endIndent: 12),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton.icon(
                    onPressed: () => _openClientLogs(context),
                    icon: const Icon(Icons.article_outlined, size: 18),
                    label: const Text('查看全部日志'),
                  ),
                  OutlinedButton.icon(
                    onPressed: hasLogs
                        ? () => _exportClientLogs(context)
                        : null,
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                    label: const Text('导出日志'),
                  ),
                  OutlinedButton.icon(
                    onPressed: hasLogs
                        ? () => _confirmClearClientLogs(context)
                        : null,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.clay,
                      side: BorderSide(
                        color: colors.clay.withValues(
                          alpha: hasLogs ? 0.35 : 0.15,
                        ),
                      ),
                    ),
                    icon: Icon(context.appIcons.deleteSweep(), size: 18),
                    label: const Text('清空'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAboutCard(BuildContext context) {
    return SectionCard(
      icon: Icons.info_outline_rounded,
      title: '关于客户端',
      subtitle: controller.isLocalMode
          ? 'MiniHomeMusic Android / 桌面客户端，本机独立模式内嵌完整服务，无需单独部署服务器。'
          : 'MiniHomeMusic Android / 桌面客户端，直接连接你的个人音乐服务。',
      child: Container(
        decoration: BoxDecoration(
          color: context.appColors.fog,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: <Widget>[
            const _InfoRow(label: '客户端版本', value: kClientVersion),
            const Divider(height: 1, indent: 14, endIndent: 14),
            _InfoRow(
              label: '服务端版本',
              value: controller.version.isEmpty ? '—' : controller.version,
            ),
            const Divider(height: 1, indent: 14, endIndent: 14),
            _InfoRow(
              label: '运行模式',
              value: controller.isLocalMode ? '本机独立模式' : '远程服务器',
            ),
          ],
        ),
      ),
    );
  }
}

class _CacheLimitDialog extends StatefulWidget {
  const _CacheLimitDialog({required this.initialMb});

  final int initialMb;

  @override
  State<_CacheLimitDialog> createState() => _CacheLimitDialogState();
}

class _CacheLimitDialogState extends State<_CacheLimitDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.initialMb}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    final mb = int.tryParse(text);
    if (mb == null) {
      setState(() => _error = '请输入整数 MB 数值');
      return;
    }
    if (mb < 100) {
      setState(() => _error = '缓存上限不能小于 100 MB');
      return;
    }
    Navigator.of(context).pop(mb);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('自定义缓存上限'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
              ],
              decoration: InputDecoration(
                labelText: '音频缓存上限',
                suffixText: 'MB',
                hintText: '至少 100 MB',
                helperText: '可填写任意不小于 100 的整数 MB',
                errorText: _error,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 8),
            Text(
              '如需不限制缓存空间，请选择“无限制”。',
              style: TextStyle(fontSize: 12, color: context.appColors.muted),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('应用')),
      ],
    );
  }
}

class _CacheStatRow extends StatelessWidget {
  const _CacheStatRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.size,
  });

  final IconData icon;
  final String label;
  final String value;
  final String size;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
      child: Row(
        children: <Widget>[
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: context.appColors.amberSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 17, color: context.appColors.amberDeep),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: context.appColors.inkSoft,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: context.appColors.ink,
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 64,
            child: Text(
              size,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 11.5, color: context.appColors.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _TargetOption extends StatelessWidget {
  const _TargetOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: selected ? context.appColors.jadeSoft : context.appColors.fog,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: <Widget>[
                Icon(
                  icon,
                  size: 20,
                  color: selected
                      ? context.appColors.pine700
                      : context.appColors.muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: selected
                              ? context.appColors.pine700
                              : context.appColors.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.appColors.muted,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailing != null) ...<Widget>[
                  trailing!,
                  const SizedBox(width: 8),
                ],
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 20,
                  color: selected
                      ? context.appColors.pine700
                      : context.appColors.lineStrong,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ClientLogPreviewRow extends StatelessWidget {
  const _ClientLogPreviewRow({required this.entry});

  final ClientLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final (Color levelFg, Color levelBg) = switch (entry.level) {
      ClientLogLevel.debug => (colors.muted, colors.fogDeep),
      ClientLogLevel.info => (colors.pine700, colors.jadeSoft),
      ClientLogLevel.warn => (colors.amberDeep, colors.amberSoft),
      ClientLogLevel.error => (colors.clay, colors.claySoft),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                entry.formattedTime,
                style: TextStyle(
                  fontSize: 10.5,
                  color: colors.muted,
                  fontFamily: 'monospace',
                ),
              ),
              PillBadge(
                label: entry.level.label,
                foreground: levelFg,
                background: levelBg,
                compact: true,
              ),
              PillBadge(
                label: entry.category.label,
                foreground: colors.muted,
                background: colors.fogDeep,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            entry.message.isEmpty ? '（无消息内容）' : entry.message,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              color: colors.inkSoft,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, color: context.appColors.muted),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 12.5,
                color: context.appColors.inkSoft,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
