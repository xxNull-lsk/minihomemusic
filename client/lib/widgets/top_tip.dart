import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Shows [message] as a floating tip anchored to the top of the screen.
///
/// Any visible tip is replaced so rapid actions never stack up, matching the
/// single-message behaviour of the previous bottom snackbars.
void showTopTip(
  BuildContext context,
  String message, {
  bool error = false,
  Duration? duration,
}) {
  if (message.isEmpty) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  showTopTipOnOverlay(
    overlay,
    message,
    error: error,
    duration: duration ?? Duration(seconds: error ? 5 : 3),
  );
}

_TopTipHandle? _currentTopTip;

/// Overlay-based entry point used by the app-level toast listener, which does
/// not have a [BuildContext].
void showTopTipOnOverlay(
  OverlayState overlay,
  String message, {
  bool error = false,
  Duration? duration,
}) {
  if (message.isEmpty) return;
  _disposeCurrentTopTip();
  late final _TopTipHandle handle;
  final entry = OverlayEntry(
    builder: (context) => _TopTipCard(
      message: message,
      error: error,
      duration: duration ?? Duration(seconds: error ? 5 : 3),
      onDismissed: () {
        if (identical(_currentTopTip, handle)) {
          _currentTopTip = null;
        }
        handle.dispose();
      },
    ),
  );
  handle = _TopTipHandle(entry);
  _currentTopTip = handle;
  overlay.insert(entry);
}

void _disposeCurrentTopTip() {
  final previous = _currentTopTip;
  _currentTopTip = null;
  previous?.dispose();
}

class _TopTipHandle {
  _TopTipHandle(this.entry);

  final OverlayEntry entry;
  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    entry.remove();
    entry.dispose();
  }
}

class _TopTipCard extends StatefulWidget {
  const _TopTipCard({
    required this.message,
    required this.error,
    required this.duration,
    required this.onDismissed,
  });

  final String message;
  final bool error;
  final Duration duration;
  final VoidCallback onDismissed;

  @override
  State<_TopTipCard> createState() => _TopTipCardState();
}

class _TopTipCardState extends State<_TopTipCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curve;
  late final Animation<Offset> _offset;
  Timer? _timer;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _offset = Tween<Offset>(
      begin: const Offset(0, -0.35),
      end: Offset.zero,
    ).animate(_curve);
    _controller.forward();
    _timer = Timer(widget.duration, _dismiss);
  }

  Future<void> _dismiss() async {
    if (_dismissing || !mounted) return;
    _dismissing = true;
    await _controller.reverse();
    if (!mounted) return;
    widget.onDismissed();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.appColors;
    final background = widget.error ? palette.clay : palette.pine900;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        minimum: const EdgeInsets.only(top: 8),
        child: IgnorePointer(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SlideTransition(
                  position: _offset,
                  child: FadeTransition(
                    opacity: _curve,
                    child: Semantics(
                      liveRegion: true,
                      container: true,
                      child: Material(
                        color: Colors.transparent,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: background,
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.22),
                                blurRadius: 18,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  widget.error
                                      ? Icons.error_outline_rounded
                                      : Icons.check_circle_outline_rounded,
                                  size: 18,
                                  color: palette.onDeep,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    widget.message,
                                    style: TextStyle(
                                      color: palette.onDeep,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
