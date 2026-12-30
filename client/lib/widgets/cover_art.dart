import 'dart:io';

import 'package:flutter/material.dart';

import '../state/app_controller.dart';
import '../theme.dart';

class CoverArt extends StatefulWidget {
  const CoverArt({
    super.key,
    required this.cover,
    required this.seed,
    this.controller,
    this.size = 44,
    this.radius = 10,
    this.fit = BoxFit.cover,
  });

  final String cover;
  final String seed;
  final AppController? controller;
  final double size;
  final double radius;
  final BoxFit fit;

  @override
  State<CoverArt> createState() => _CoverArtState();
}

class _CoverArtState extends State<CoverArt> {
  String? _cachedPath;
  String _requestedCover = '';

  int _toneIndex(int count) {
    final value = widget.seed.isEmpty ? widget.cover : widget.seed;
    var hash = 0;
    for (final code in value.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return hash % count;
  }

  @override
  void initState() {
    super.initState();
    _resolveCover();
  }

  @override
  void didUpdateWidget(covariant CoverArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cover != widget.cover ||
        oldWidget.controller != widget.controller) {
      _resolveCover();
    }
  }

  void _resolveCover() {
    final cover = widget.cover.trim();
    _requestedCover = cover;
    _cachedPath = null;
    if (cover.isEmpty) return;
    final controller = widget.controller;
    if (controller == null) return;
    final existing = controller.cachedCoverPath(cover);
    if (existing != null) {
      _cachedPath = existing;
      return;
    }
    final requested = cover;
    controller.ensureCoverCached(cover).then((path) {
      if (!mounted || _requestedCover != requested) return;
      if (path == null) return;
      setState(() => _cachedPath = path);
    }).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final fallback = _fallback(context);
    final trimmed = widget.cover.trim();
    if (trimmed.isEmpty) return fallback;

    final cachedPath = _cachedPath;
    if (cachedPath != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: Image.file(
          File(cachedPath),
          width: widget.size,
          height: widget.size,
          fit: widget.fit,
          errorBuilder: (context, error, stackTrace) => fallback,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded) return child;
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: frame == null
                  ? SizedBox(
                      width: widget.size,
                      height: widget.size,
                      child: fallback,
                    )
                  : child,
            );
          },
        ),
      );
    }

    final controller = widget.controller;
    if (controller == null) {
      if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
        return fallback;
      }
      final uri = Uri.tryParse(trimmed);
      if (uri == null) return fallback;
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: Image.network(
          uri.toString(),
          width: widget.size,
          height: widget.size,
          fit: widget.fit,
          errorBuilder: (context, error, stackTrace) => fallback,
        ),
      );
    }
    return fallback;
  }

  Widget _fallback(BuildContext context) {
    final colors = context.appColors;
    final tones = colors.coverTones;
    final tone = tones[_toneIndex(tones.length)];
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: tone,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: widget.size.isFinite ? widget.size * 0.44 : 24,
          color: Colors.white.withValues(alpha: 0.86),
        ),
      ),
    );
  }
}
