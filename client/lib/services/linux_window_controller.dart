import 'dart:async';
import 'dart:ui' show AppExitType, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// Edges of a frameless Linux window that can start a native resize drag.
enum LinuxWindowResizeEdge {
  top,
  left,
  right,
  bottom,
  topLeft,
  bottomLeft,
  topRight,
  bottomRight,
}

/// Native window operations used by the frameless Linux window controls.
///
/// Keeping this behind an interface lets widget tests exercise the controls
/// without the platform plugin or a real desktop window.
abstract class LinuxWindowPlatform {
  Future<void> minimize();
  Future<void> maximize();
  Future<void> unmaximize();
  Future<void> close();
  Future<void> startDragging();
  Future<void> startResizing(LinuxWindowResizeEdge edge);
  Future<bool> isMaximized();
  Future<bool> isFullScreen();
}

class _WindowManagerPlatform implements LinuxWindowPlatform {
  const _WindowManagerPlatform();

  @override
  Future<void> minimize() => windowManager.minimize();

  @override
  Future<void> maximize() => windowManager.maximize();

  @override
  Future<void> unmaximize() => windowManager.unmaximize();

  @override
  Future<void> close() => windowManager.close();

  @override
  Future<void> startDragging() => windowManager.startDragging();

  @override
  Future<void> startResizing(LinuxWindowResizeEdge edge) {
    final resizeEdge = switch (edge) {
      LinuxWindowResizeEdge.top => ResizeEdge.top,
      LinuxWindowResizeEdge.left => ResizeEdge.left,
      LinuxWindowResizeEdge.right => ResizeEdge.right,
      LinuxWindowResizeEdge.bottom => ResizeEdge.bottom,
      LinuxWindowResizeEdge.topLeft => ResizeEdge.topLeft,
      LinuxWindowResizeEdge.bottomLeft => ResizeEdge.bottomLeft,
      LinuxWindowResizeEdge.topRight => ResizeEdge.topRight,
      LinuxWindowResizeEdge.bottomRight => ResizeEdge.bottomRight,
    };
    return windowManager.startResizing(resizeEdge);
  }

  @override
  Future<bool> isMaximized() => windowManager.isMaximized();

  @override
  Future<bool> isFullScreen() => windowManager.isFullScreen();
}

/// Owns frameless-window state for the Linux desktop client.
///
/// On every other platform [initialize] is a no-op so Android and widget tests
/// keep their normal chrome.
class LinuxWindowController extends ChangeNotifier with WindowListener {
  LinuxWindowController({
    LinuxWindowPlatform? platform,
    bool listenToWindowEvents = false,
  }) : _platform = platform ?? const _WindowManagerPlatform(),
       _listenToWindowEvents = listenToWindowEvents;

  static final LinuxWindowController instance = LinuxWindowController(
    listenToWindowEvents: true,
  );

  final LinuxWindowPlatform _platform;
  final bool _listenToWindowEvents;

  bool _initialized = false;
  bool _available = false;
  bool _isMaximized = false;
  bool _isFullScreen = false;
  bool _exitRequested = false;

  /// Whether the frameless Linux window controls should replace system chrome.
  bool get available => _available;

  bool get isMaximized => _isMaximized;

  bool get isFullScreen => _isFullScreen;

  bool get _isLinuxDesktop =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  /// Removes the GTK window decorations and applies the initial desktop
  /// window options. The native runner still shows the window on the first
  /// Flutter frame, so startup does not flash an empty window.
  Future<void> initialize() async {
    if (_initialized || !_isLinuxDesktop) return;
    _initialized = true;

    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 800),
        minimumSize: Size(720, 540),
        title: '小家音乐台 · MiniHomeMusic',
        titleBarStyle: TitleBarStyle.hidden,
      ),
    );

    if (_listenToWindowEvents) {
      windowManager.addListener(this);
      // window_manager replaces Flutter's GTK delete-event handler. Keep the
      // GL surface alive until Flutter has handled the application exit.
      await windowManager.setPreventClose(true);
      await _refreshWindowState();
    }
    _available = true;
    notifyListeners();
  }

  Future<void> _refreshWindowState() async {
    try {
      final states = await Future.wait<bool>(<Future<bool>>[
        _platform.isMaximized(),
        _platform.isFullScreen(),
      ]);
      final changed =
          states[0] != _isMaximized || states[1] != _isFullScreen;
      _isMaximized = states[0];
      _isFullScreen = states[1];
      if (changed) notifyListeners();
    } catch (_) {
      // The window may not be realized yet; native events will update state.
    }
  }

  Future<bool> _run(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (_) {
      // Unsupported platforms and widget tests have no registered plugin.
      // Keep the custom controls inert instead of throwing into the UI.
      return false;
    }
  }

  Future<void> minimize() => _run(_platform.minimize);

  Future<void> maximize() async {
    if (await _run(_platform.maximize)) {
      _setMaximized(true);
    }
  }

  Future<void> unmaximize() async {
    if (await _run(_platform.unmaximize)) {
      _setMaximized(false);
    }
  }

  Future<void> toggleMaximize() =>
      _isMaximized ? unmaximize() : maximize();

  Future<void> close() => _run(_platform.close);

  Future<void> startDragging() => _run(_platform.startDragging);

  Future<void> startResizing(LinuxWindowResizeEdge edge) =>
      _run(() => _platform.startResizing(edge));

  void _setMaximized(bool value) {
    if (_isMaximized == value) return;
    _isMaximized = value;
    notifyListeners();
  }

  void _setFullScreen(bool value) {
    if (_isFullScreen == value) return;
    _isFullScreen = value;
    notifyListeners();
  }

  @override
  Future<void> onWindowClose() async {
    if (_exitRequested) return;
    _exitRequested = true;
    try {
      await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
    } finally {
      _exitRequested = false;
    }
  }

  @override
  void onWindowMaximize() => _setMaximized(true);

  @override
  void onWindowUnmaximize() => _setMaximized(false);

  @override
  void onWindowEnterFullScreen() => _setFullScreen(true);

  @override
  void onWindowLeaveFullScreen() => _setFullScreen(false);

  @override
  void dispose() {
    if (_listenToWindowEvents && _initialized) {
      windowManager.removeListener(this);
    }
    super.dispose();
  }
}
