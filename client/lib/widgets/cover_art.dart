import 'package:flutter/material.dart';

import '../state/app_controller.dart';

class CoverArt extends StatelessWidget {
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

  static const List<List<Color>> _tones = <List<Color>>[
    <Color>[Color(0xFF28675F), Color(0xFF0E2B28)],
    <Color>[Color(0xFFE7A83E), Color(0xFFA56210)],
    <Color>[Color(0xFF437B72), Color(0xFF1D514B)],
    <Color>[Color(0xFFC4644C), Color(0xFF87321F)],
    <Color>[Color(0xFF7B9686), Color(0xFF48695F)],
    <Color>[Color(0xFF536B79), Color(0xFF2B3F49)],
  ];

  int _toneIndex() {
    final value = seed.isEmpty ? cover : seed;
    var hash = 0;
    for (final code in value.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return hash % _tones.length;
  }

  @override
  Widget build(BuildContext context) {
    final fallback = _fallback();
    final trimmed = cover.trim();
    if (trimmed.isEmpty) return fallback;

    Uri? uri;
    Map<String, String>? headers;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      uri = Uri.tryParse(trimmed);
    } else if (trimmed.startsWith('/') && controller?.api != null) {
      uri = controller!.api!.absoluteUri(trimmed);
      headers = controller!.api!.authHeaders;
    }
    if (uri == null) return fallback;

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.network(
        uri.toString(),
        width: size,
        height: size,
        fit: fit,
        headers: headers == null || headers.isEmpty ? null : headers,
        errorBuilder: (context, error, stackTrace) => fallback,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) return child;
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: frame == null
                ? SizedBox(width: size, height: size, child: fallback)
                : child,
          );
        },
      ),
    );
  }

  Widget _fallback() {
    final tone = _tones[_toneIndex()];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: tone,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: size.isFinite ? size * 0.44 : 24,
          color: Colors.white.withValues(alpha: 0.86),
        ),
      ),
    );
  }
}
