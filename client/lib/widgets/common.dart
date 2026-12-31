import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme.dart';

class PillBadge extends StatelessWidget {
  const PillBadge({
    super.key,
    required this.label,
    this.foreground,
    this.background,
    this.icon,
    this.compact = false,
  });

  final String label;
  final Color? foreground;
  final Color? background;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final fg = foreground ?? colors.pine700;
    final bg = background ?? colors.jadeSoft;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 1.5 : 3,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: colors.isLiquidGlass
            ? Border.all(color: Colors.white.withValues(alpha: 0.55))
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: compact ? 11 : 12, color: fg),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: TextStyle(
              color: fg,
              fontSize: compact ? 10.5 : 11.5,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// A reusable frosted-glass panel used by the liquid-glass theme and as a
/// regular themed surface for the other presets.
class GlassContainer extends StatelessWidget {
  const GlassContainer({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius,
    this.blur,
    this.gradient,
    this.color,
    this.border,
    this.boxShadow,
    this.width,
    this.height,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final BorderRadius? borderRadius;
  final double? blur;
  final Gradient? gradient;
  final Color? color;
  final BoxBorder? border;
  final List<BoxShadow>? boxShadow;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final glass = colors.isLiquidGlass;
    final radius = borderRadius ?? BorderRadius.circular(colors.cardRadius);
    final resolvedGradient =
        gradient ??
        (glass
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[Color(0x9EFFFFFF), Color(0x52FFFFFF)],
              )
            : null);
    final resolvedColor =
        color ??
        (resolvedGradient == null
            ? (glass ? Colors.white.withValues(alpha: 0.26) : colors.paper)
            : null);
    final resolvedBorder =
        border ??
        Border.all(
          color: glass ? Colors.white.withValues(alpha: 0.74) : colors.line,
          width: glass ? 1.2 : 1,
        );
    final resolvedShadows =
        boxShadow ?? (glass ? colors.surfaceShadows : const <BoxShadow>[]);
    final innerDecoration = BoxDecoration(
      gradient: resolvedGradient,
      color: resolvedColor,
      borderRadius: radius,
      border: resolvedBorder,
    );
    if (!glass) {
      return Container(
        width: width,
        height: height,
        margin: margin,
        padding: padding,
        decoration: innerDecoration.copyWith(boxShadow: resolvedShadows),
        child: child,
      );
    }
    final sigma = blur ?? colors.surfaceBlur;
    final blurred = Container(
      width: width,
      height: height,
      padding: padding,
      decoration: innerDecoration,
      child: child,
    );
    final framed = Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: resolvedShadows,
      ),
      child: sigma > 0
          ? ClipRRect(
              borderRadius: radius,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: blurred,
              ),
            )
          : ClipRRect(borderRadius: radius, child: blurred),
    );
    return framed;
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    this.title,
    this.subtitle,
    this.icon,
    this.trailing,
    required this.child,
    this.padding,
  });

  final String? title;
  final String? subtitle;

  /// Kept for source compatibility; the web-style section heading does not
  /// render an icon tile.
  final IconData? icon;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 640;
        final colors = context.appColors;
        final cardPadding = colors.cardPadding;
        final resolvedPadding =
            padding ??
            (compact
                ? EdgeInsets.fromLTRB(
                    cardPadding * 0.57,
                    cardPadding * 0.71,
                    cardPadding * 0.57,
                    cardPadding * 0.64,
                  )
                : EdgeInsets.fromLTRB(
                    cardPadding,
                    cardPadding - 2,
                    cardPadding,
                    cardPadding - 4,
                  ));
        final radius = BorderRadius.circular(colors.cardRadius);
        final card = Container(
          decoration: BoxDecoration(
            gradient: colors.surfaceGradient,
            color: colors.surfaceGradient == null ? colors.surfaceFill : null,
            borderRadius: radius,
            border: colors.borderAlpha <= 0
                ? null
                : Border.all(
                    color: colors.isLiquidGlass
                        ? Colors.white.withValues(alpha: 0.74)
                        : colors.surfaceBorder,
                    width: colors.isLiquidGlass ? 1.2 : 1,
                  ),
            boxShadow: colors.surfaceShadows,
          ),
          padding: resolvedPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (title != null) ...<Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            title!,
                            style: pinDisplayStyle(
                              context,
                              size: compact ? 20 : 22,
                              color: colors.ink,
                            ),
                          ),
                          if (subtitle != null &&
                              subtitle!.trim().isNotEmpty) ...<Widget>[
                            const SizedBox(height: 5),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 640),
                              child: Text(
                                subtitle!,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: colors.muted,
                                  height: colors.bodyHeight,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (trailing != null) ...<Widget>[
                      const SizedBox(width: 12),
                      trailing!,
                    ],
                  ],
                ),
                const SizedBox(height: 20),
              ],
              child,
            ],
          ),
        );
        if (colors.surfaceBlur <= 0) return card;
        return ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: colors.surfaceBlur,
              sigmaY: colors.surfaceBlur,
            ),
            child: card,
          ),
        );
      },
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 24,
          vertical: compact ? 28 : 48,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: compact ? 50 : 64,
              height: compact ? 50 : 64,
              decoration: BoxDecoration(
                color: context.appColors.jadeSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: compact ? 24 : 30,
                color: context.appColors.pine700,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: context.appColors.ink,
              ),
            ),
            if (message != null) ...<Widget>[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: context.appColors.muted,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            if (action != null) ...<Widget>[
              const SizedBox(height: 16),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class ErrorBanner extends StatelessWidget {
  const ErrorBanner({
    super.key,
    required this.message,
    this.onRetry,
    this.retryLabel = '重试',
  });

  final String message;
  final VoidCallback? onRetry;
  final String retryLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: context.appColors.claySoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: context.appColors.clay.withValues(alpha: 0.22),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: context.appColors.clay,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: context.appColors.clay,
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ),
          if (onRetry != null) ...<Widget>[
            const SizedBox(width: 8),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: context.appColors.clay,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(retryLabel),
            ),
          ],
        ],
      ),
    );
  }
}

class InfoBanner extends StatelessWidget {
  const InfoBanner({
    super.key,
    required this.message,
    this.icon = Icons.info_outline_rounded,
    this.foreground,
    this.background,
  });

  final String message;
  final IconData icon;
  final Color? foreground;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final fg = foreground ?? colors.pine700;
    final bg = background ?? colors.jadeSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 17, color: fg),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: fg, fontSize: 12.5, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}
