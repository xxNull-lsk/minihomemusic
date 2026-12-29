import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';

import 'screens/connect_screen.dart';
import 'screens/home_shell.dart';
import 'state/app_controller.dart';
import 'theme.dart';
import 'widgets/brand_mark.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MiniHomeMusicApp());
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

class _MiniHomeMusicAppState extends State<MiniHomeMusicApp> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  late final AppController _controller;
  late final bool _ownsController;
  StreamSubscription<ToastEvent>? _toastSub;
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AppController();
    _toastSub = _controller.toasts.listen(_showToast);
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: () async {
        try {
          _controller.prepareForExit();
        } catch (_) {}
        return AppExitResponse.exit;
      },
    );
    if (widget.autoInitialize) {
      unawaited(_controller.initialize());
    }
  }

  void _showToast(ToastEvent toast) {
    final messenger = _messengerKey.currentState;
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Row(
          children: <Widget>[
            Icon(
              toast.error
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: 18,
              color: Colors.white,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(toast.message)),
          ],
        ),
        backgroundColor: toast.error ? AppColors.clay : AppColors.pine900,
        duration: Duration(seconds: toast.error ? 5 : 3),
      ),
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _toastSub?.cancel();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '小家音乐台',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      scaffoldMessengerKey: _messengerKey,
      home: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          switch (_controller.stage) {
            case AppStage.booting:
              return const _BootSplash();
            case AppStage.needServer:
            case AppStage.needAuth:
              return ConnectScreen(controller: _controller);
            case AppStage.ready:
              return HomeShell(controller: _controller);
          }
        },
      ),
    );
  }
}

class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.pineGradient),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const BrandMark(size: 72),
              const SizedBox(height: 22),
              const Text(
                'MiniHomeMusic',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                '小家音乐台',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.62),
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 30),
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: AppColors.amber,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '正在准备客户端…',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
