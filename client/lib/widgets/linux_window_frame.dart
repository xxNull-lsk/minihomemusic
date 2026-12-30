import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';

import '../services/linux_window_controller.dart';
import '../theme.dart';
import 'brand_mark.dart';

/// Height of the custom title bar that replaces Linux system window chrome.
const double kLinuxWindowTitleBarHeight = 40;

/// Wraps the app content with a frameless-window title bar and resize edges.
///
/// The bar stays above the navigator so it is available on every screen
/// (boot splash, connect screen, home, and dialogs) and keeps the window
/// draggable even while a modal route is open.
class LinuxWindowFrame extends StatefulWidget {
  const LinuxWindowFrame({super.key, required this.child, this.controller});

  final Widget child;
  final LinuxWindowController? controller;

  @override
  State<LinuxWindowFrame> createState() => _LinuxWindowFrameState();
}

class _LinuxWindowFrameState extends State<LinuxWindowFrame> {
  LinuxWindowController get _controller =>
      widget.controller ?? LinuxWindowController.instance;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleWindowStateChanged);
  }

  @override
  void didUpdateWidget(covariant LinuxWindowFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldController =
        oldWidget.controller ?? LinuxWindowController.instance;
    if (oldController != _controller) {
      oldController.removeListener(_handleWindowStateChanged);
      _controller.addListener(_handleWindowStateChanged);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_handleWindowStateChanged);
    super.dispose();
  }

  void _handleWindowStateChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final maximized = controller.isMaximized || controller.isFullScreen;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Column(
          children: <Widget>[
            _LinuxTitleBar(controller: controller),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // The title bar is outside the navigator. Keep MediaQuery
                  // consistent with the reduced content area so layouts that
                  // size themselves from the window height stay accurate.
                  final media = MediaQuery.of(context);
                  return MediaQuery(
                    data: media.copyWith(size: constraints.biggest),
                    child: widget.child,
                  );
                },
              ),
            ),
          ],
        ),
        if (!maximized) ..._buildResizeHandles(controller),
      ],
    );
  }

  List<Widget> _buildResizeHandles(LinuxWindowController controller) {
    const edge = 5.0;
    const corner = 10.0;

    Widget handle({
      required LinuxWindowResizeEdge direction,
      required MouseCursor cursor,
      double? left,
      double? top,
      double? right,
      double? bottom,
      double? width,
      double? height,
    }) {
      return Positioned(
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        width: width,
        height: height,
        child: MouseRegion(
          cursor: cursor,
          child: Listener(
            key: ValueKey<String>('linux-window-resize-${direction.name}'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              if ((event.buttons & kPrimaryButton) == 0) return;
              controller.startResizing(direction);
            },
            child: const SizedBox.expand(),
          ),
        ),
      );
    }

    return <Widget>[
      handle(
        direction: LinuxWindowResizeEdge.topLeft,
        cursor: SystemMouseCursors.resizeUpLeft,
        left: 0,
        top: 0,
        width: corner,
        height: corner,
      ),
      handle(
        direction: LinuxWindowResizeEdge.top,
        cursor: SystemMouseCursors.resizeUpDown,
        left: corner,
        right: corner,
        top: 0,
        height: edge,
      ),
      handle(
        direction: LinuxWindowResizeEdge.topRight,
        cursor: SystemMouseCursors.resizeUpRight,
        right: 0,
        top: 0,
        width: corner,
        height: corner,
      ),
      handle(
        direction: LinuxWindowResizeEdge.left,
        cursor: SystemMouseCursors.resizeLeftRight,
        left: 0,
        top: corner,
        bottom: corner,
        width: edge,
      ),
      handle(
        direction: LinuxWindowResizeEdge.right,
        cursor: SystemMouseCursors.resizeLeftRight,
        right: 0,
        top: corner,
        bottom: corner,
        width: edge,
      ),
      handle(
        direction: LinuxWindowResizeEdge.bottomLeft,
        cursor: SystemMouseCursors.resizeDownLeft,
        left: 0,
        bottom: 0,
        width: corner,
        height: corner,
      ),
      handle(
        direction: LinuxWindowResizeEdge.bottom,
        cursor: SystemMouseCursors.resizeUpDown,
        left: corner,
        right: corner,
        bottom: 0,
        height: edge,
      ),
      handle(
        direction: LinuxWindowResizeEdge.bottomRight,
        cursor: SystemMouseCursors.resizeDownRight,
        right: 0,
        bottom: 0,
        width: corner,
        height: corner,
      ),
    ];
  }
}

class _LinuxTitleBar extends StatelessWidget {
  const _LinuxTitleBar({required this.controller});

  final LinuxWindowController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final glass = colors.id == AppThemeId.liquidGlass;
    final bar = Container(
      key: const ValueKey<String>('linux-window-title-bar'),
      height: kLinuxWindowTitleBarHeight,
      decoration: BoxDecoration(
        color: glass
            ? colors.paperStrong.withValues(alpha: 0.68)
            : colors.fog,
        border: Border(
          bottom: BorderSide(
            color: glass
                ? Colors.white.withValues(alpha: 0.82)
                : colors.line.withValues(alpha: 0.8),
          ),
        ),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: GestureDetector(
              key: const ValueKey<String>('linux-window-drag-area'),
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) => controller.startDragging(),
              onDoubleTap: () => controller.toggleMaximize(),
              child: Row(
                children: <Widget>[
                  const SizedBox(width: 12),
                  const BrandMark(size: 20),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          TextSpan(
                            text: '小家音乐台',
                            style: TextStyle(
                              color: colors.ink,
                              fontSize: 12.5,
                              fontWeight: colors.headingWeight,
                              letterSpacing: 0.2,
                            ),
                          ),
                          TextSpan(
                            text: '  ·  MiniHomeMusic',
                            style: TextStyle(
                              color: colors.mutedLight,
                              fontSize: 11,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                      style: TextStyle(
                        fontFamily: colors.fontFamily,
                        fontFamilyFallback: colors.fontFamilyFallback,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
              ),
            ),
          ),
          _WindowControlButton(
            key: const ValueKey<String>('linux-window-minimize'),
            label: '最小化',
            icon: Icons.minimize_rounded,
            onPressed: controller.minimize,
          ),
          _WindowControlButton(
            key: const ValueKey<String>('linux-window-maximize'),
            label: controller.isMaximized ? '还原' : '最大化',
            icon: controller.isMaximized
                ? Icons.filter_none_rounded
                : Icons.crop_square_rounded,
            onPressed: controller.toggleMaximize,
          ),
          _WindowControlButton(
            key: const ValueKey<String>('linux-window-close'),
            label: '关闭',
            icon: Icons.close_rounded,
            isClose: true,
            onPressed: controller.close,
          ),
        ],
      ),
    );
    if (!glass) return bar;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: bar,
      ),
    );
  }
}

class _WindowControlButton extends StatefulWidget {
  const _WindowControlButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.isClose = false,
  });

  final String label;
  final IconData icon;
  final Future<void> Function() onPressed;
  final bool isClose;

  @override
  State<_WindowControlButton> createState() => _WindowControlButtonState();
}

class _WindowControlButtonState extends State<_WindowControlButton> {
  bool _hovered = false;
  bool _pressed = false;

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final hovered = _hovered;
    final pressed = _pressed;

    Color background = Colors.transparent;
    Color foreground = colors.inkSoft;
    if (widget.isClose && hovered) {
      background = const Color(0xFFC42B1C).withValues(
        alpha: pressed ? 0.86 : 1,
      );
      foreground = Colors.white;
    } else if (hovered) {
      background = colors.ink.withValues(alpha: pressed ? 0.12 : 0.07);
    }

    return Semantics(
      button: true,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => _setHovered(true),
        onExit: (_) {
          _setHovered(false);
          _setPressed(false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            curve: Curves.easeOut,
            width: widget.isClose ? 46 : 44,
            height: kLinuxWindowTitleBarHeight,
            color: background,
            alignment: Alignment.center,
            child: Icon(widget.icon, size: 16, color: foreground),
          ),
        ),
      ),
    );
  }
}
