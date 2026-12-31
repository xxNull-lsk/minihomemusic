import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';

import '../services/linux_window_controller.dart';
import '../theme.dart';

/// Height of the floating window control buttons shown in the top-right corner.
const double kLinuxWindowControlsHeight = 30;

/// Width of the three floating window control buttons.
const double kLinuxWindowControlsWidth = 106;

/// Horizontal space reserved in app top bars for the window controls overlay.
const double kLinuxWindowControlsReserve = kLinuxWindowControlsWidth + 18;

/// Space app top bars should leave free while the Linux window controls overlay
/// is active. Returns zero on other platforms and in widget tests.
double get linuxWindowControlsInset =>
    LinuxWindowController.instance.available ? kLinuxWindowControlsReserve : 0;

/// Wraps the app content with frameless-window controls and resize edges.
///
/// Window controls float in the top-right corner above the navigator so they
/// remain available on every screen, while dragging any non-interactive blank
/// area moves the window.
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
        GestureDetector(
          key: const ValueKey<String>('linux-window-drag-area'),
          behavior: HitTestBehavior.translucent,
          onPanStart: (_) => controller.startDragging(),
          child: widget.child,
        ),
        Positioned(
          top: 7,
          right: 8,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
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
      background = const Color(
        0xFFC42B1C,
      ).withValues(alpha: pressed ? 0.86 : 1);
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
            width: widget.isClose ? 38 : 34,
            height: kLinuxWindowControlsHeight,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Icon(widget.icon, size: 15, color: foreground),
          ),
        ),
      ),
    );
  }
}
