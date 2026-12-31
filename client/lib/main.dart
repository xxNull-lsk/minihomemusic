import 'dart:async';
import 'dart:ui' show AppExitResponse, PlatformDispatcher;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/connect_screen.dart';
import 'screens/home_shell.dart';
import 'services/client_log.dart';
import 'services/linux_window_controller.dart';
import 'services/weather_background.dart';
import 'state/app_controller.dart';
import 'theme.dart';
import 'utils/screen_orientation.dart';
import 'widgets/brand_mark.dart';
import 'widgets/hero_backdrop.dart';
import 'widgets/linux_window_frame.dart';
import 'widgets/top_tip.dart';
import 'widgets/weather_background.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final log = ClientLogService.instance;
  try {
    await log.initialize();
  } catch (e) {
    // Keep the app usable even when the log directory cannot be created;
    // the service continues to keep entries in memory.
    log.warn(ClientLogCategory.app, '本地日志初始化异常: $e');
  }
  _installClientLogErrorHandlers(log);
  try {
    await LinuxWindowController.instance.initialize();
  } catch (e) {
    log.warn(ClientLogCategory.app, '无边框窗口初始化异常: $e');
  }
  runApp(const MiniHomeMusicApp());
}

void _installClientLogErrorHandlers(ClientLogService log) {
  FlutterError.onError = (FlutterErrorDetails details) {
    log.error(
      ClientLogCategory.ui,
      'Flutter 框架异常: ${details.exceptionAsString()}',
      fields: <String, Object?>{
        'library': details.library,
        if (details.context != null) 'context': details.context.toString(),
        'stack': details.stack?.toString(),
      },
    );
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    log.error(
      ClientLogCategory.app,
      '未捕获异常: $error',
      fields: <String, Object?>{'stack': stack.toString()},
    );
    return true;
  };
}

class MiniHomeMusicApp extends StatefulWidget {
  const MiniHomeMusicApp({
    super.key,
    this.controller,
    this.autoInitialize = true,
  });

  final AppController? controller;
  final bool autoInitialize;

  @override
  State<MiniHomeMusicApp> createState() => _MiniHomeMusicAppState();
}

class _MiniHomeMusicAppState extends State<MiniHomeMusicApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final AppController _controller;
  late final bool _ownsController;
  late final ClientLogService _log;
  StreamSubscription<ToastEvent>? _toastSub;
  late final AppLifecycleListener _lifecycleListener;
  bool? _portraitLocked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncScreenOrientation());
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AppController();
    _log = _controller.clientLogs;
    _toastSub = _controller.toasts.listen(_showToast);
    _lifecycleListener = AppLifecycleListener(
      onResume: () {
        _syncScreenOrientation();
        try {
          _controller.onAppResumed();
        } catch (e) {
          _log.warn(ClientLogCategory.lifecycle, '应用恢复前台处理失败: $e');
        }
      },
      onPause: () {
        _log.info(ClientLogCategory.lifecycle, '应用进入后台');
      },
      onExitRequested: () async {
        _log.info(ClientLogCategory.lifecycle, '应用退出请求');
        try {
          _controller.prepareForExit();
        } catch (e) {
          _log.warn(ClientLogCategory.lifecycle, '退出前清理失败: $e');
        }
        try {
          await _log.flush();
        } catch (_) {}
        return AppExitResponse.exit;
      },
    );
    if (widget.autoInitialize) {
      unawaited(_controller.initialize());
    }
  }

  void _showToast(ToastEvent toast) {
    final overlay = _navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    showTopTipOnOverlay(
      overlay,
      toast.message,
      error: toast.error,
      duration: Duration(seconds: toast.error ? 5 : 3),
    );
  }

  /// Dynamically locks tall phone screens to portrait while keeping landscape
  /// support for tablets, unfolded foldables and other wide/near-square
  /// displays. Re-evaluated whenever display metrics change.
  void _syncScreenOrientation() {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    if (view == null) return;
    final dpr = view.devicePixelRatio > 0 ? view.devicePixelRatio : 1.0;
    final logicalSize = view.physicalSize / dpr;
    if (logicalSize.isEmpty) return;
    final lockPortrait = shouldLockPortraitForSize(logicalSize);
    if (_portraitLocked == lockPortrait) return;
    _portraitLocked = lockPortrait;
    unawaited(
      SystemChrome.setPreferredOrientations(
        preferredOrientationsForSize(logicalSize),
      ),
    );
  }

  @override
  void didChangeMetrics() {
    _syncScreenOrientation();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lifecycleListener.dispose();
    _toastSub?.cancel();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final spec = AppThemes.of(
          _controller.themeId,
          hue: _controller.hueId,
        );
        final palette = spec.palette;
        final isDark = spec.brightness == Brightness.dark;
        return MaterialApp(
          title: '小家音乐台',
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(spec),
          themeAnimationDuration: const Duration(milliseconds: 260),
          themeAnimationCurve: Curves.easeOutCubic,
          navigatorKey: _navigatorKey,
          builder: (context, child) {
            final overlay = SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: isDark
                  ? Brightness.light
                  : Brightness.dark,
              statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
              systemNavigationBarColor: palette.fog,
              systemNavigationBarDividerColor: palette.line,
              systemNavigationBarIconBrightness: isDark
                  ? Brightness.light
                  : Brightness.dark,
            );
            final content = AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlay,
              child: child ?? const SizedBox.shrink(),
            );
            final framed = LinuxWindowController.instance.available
                ? LinuxWindowFrame(child: content)
                : content;
            if (_controller.weatherBackgroundEnabled &&
                _controller.stage == AppStage.ready) {
              final weather = _controller.weather ?? WeatherState.fallback();
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  if (palette.glowOpacity > 0)
                    AmbientBackdrop(palette: palette),
                  framed,
                  WeatherScene(
                    weather: weather,
                    palette: palette,
                    topInset: LinuxWindowController.instance.available
                        ? kLinuxWindowTitleBarHeight
                        : 0,
                  ),
                ],
              );
            }
            if (palette.glowOpacity <= 0) return framed;
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                AmbientBackdrop(palette: palette),
                framed,
              ],
            );
          },
          home: switch (_controller.stage) {
            AppStage.booting => const _BootSplash(),
            AppStage.needServer || AppStage.needAuth => ConnectScreen(
              controller: _controller,
            ),
            AppStage.ready => HomeShell(controller: _controller),
          },
        );
      },
    );
  }
}

class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Scaffold(
      body: HeroBackdrop(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const BrandMark(size: 72),
              const SizedBox(height: 22),
              Text(
                'MiniHomeMusic',
                style: TextStyle(
                  color: colors.onDeep,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                '小家音乐台',
                style: TextStyle(
                  color: colors.onDeepMuted,
                  fontSize: 13,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 30),
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: colors.amber,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '正在准备客户端…',
                style: TextStyle(color: colors.onDeepSubtle, fontSize: 12.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
