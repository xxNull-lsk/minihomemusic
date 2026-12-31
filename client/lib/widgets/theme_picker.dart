import 'package:flutter/material.dart';

import '../theme.dart';

/// Grid of the five built-in themes. Used inside settings; each tile previews
/// the target palette itself (combined with the active hue), not the active
/// theme.
class ThemePickerGrid extends StatelessWidget {
  const ThemePickerGrid({
    super.key,
    required this.selected,
    required this.onSelected,
    this.hue = AppHueId.theme,
  });

  final AppThemeId selected;
  final AppHueId hue;
  final ValueChanged<AppThemeId> onSelected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final columns = maxWidth >= 920
            ? 6
            : (maxWidth >= 640 ? 3 : (maxWidth >= 270 ? 2 : 1));
        const spacing = 10.0;
        final tileWidth = (maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: <Widget>[
            for (final spec in AppThemes.all)
              SizedBox(
                width: tileWidth,
                child: _ThemePresetCard(
                  spec: spec,
                  preview: AppThemes.of(spec.id, hue: hue).palette,
                  selected: spec.id == selected,
                  onTap: () => onSelected(spec.id),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Accent hues that can be layered on top of any theme preset.
class HuePicker extends StatelessWidget {
  const HuePicker({
    super.key,
    required this.themeId,
    required this.selected,
    required this.onSelected,
  });

  final AppThemeId themeId;
  final AppHueId selected;
  final ValueChanged<AppHueId> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (final hue in AppHues.all)
          _HueChip(
            hue: hue,
            themeId: themeId,
            palette: AppThemes.of(themeId, hue: hue.id).palette,
            selected: hue.id == selected,
            onTap: () => onSelected(hue.id),
          ),
      ],
    );
  }
}

class _HueChip extends StatelessWidget {
  const _HueChip({
    required this.hue,
    required this.themeId,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final AppHueSpec hue;
  final AppThemeId themeId;
  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final base = AppThemes.of(themeId).palette;
    return Semantics(
      button: true,
      selected: selected,
      label: '${hue.label}色调',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.fromLTRB(7, 5, 11, 5),
            decoration: BoxDecoration(
              color: selected
                  ? colors.amberSoft.withValues(alpha: 0.55)
                  : colors.paperStrong,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected ? colors.pine700 : colors.line,
                width: selected ? 1.6 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: hue.followsTheme
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: base.amberGradient.colors,
                          )
                        : null,
                    color: hue.followsTheme ? null : palette.amber,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.72),
                      width: 1,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  hue.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? colors.ink : colors.inkSoft,
                  ),
                ),
                if (selected) ...<Widget>[
                  const SizedBox(width: 4),
                  Icon(Icons.check_rounded, size: 14, color: colors.pine700),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemePresetCard extends StatelessWidget {
  const _ThemePresetCard({
    required this.spec,
    required this.preview,
    required this.selected,
    required this.onTap,
  });

  final AppThemeSpec spec;
  final AppPalette preview;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Semantics(
      button: true,
      selected: selected,
      label: '${spec.label}主题，${spec.description}',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          hoverColor: colors.pine700.withValues(alpha: 0.05),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: selected
                  ? colors.amberSoft.withValues(alpha: 0.55)
                  : colors.paperStrong,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? colors.pine700 : colors.line,
                width: selected ? 1.6 : 1,
              ),
              boxShadow: selected && !colors.isFlat
                  ? <BoxShadow>[
                      BoxShadow(
                        color: colors.pine700.withValues(alpha: 0.14),
                        blurRadius: 16,
                        offset: const Offset(0, 5),
                      ),
                    ]
                  : const <BoxShadow>[],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: AspectRatio(
                    aspectRatio: 1.62,
                    child: _ThemePreview(palette: preview, selected: selected),
                  ),
                ),
                const SizedBox(height: 9),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        spec.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: colors.ink,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(
                        AppIcons(colors.iconStyle).check(active: true),
                        size: 16,
                        color: colors.pine700,
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  spec.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.mutedLight,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A miniature music-room composition painted with the target palette. It
/// shows each preset's surface gradient, translucency, shadow/glow, corner
/// radius, button fill and icon language.
class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.palette, required this.selected});

  final AppPalette palette;
  final bool selected;

  Widget _glow(Color color, double opacity, {required Alignment alignment}) {
    return Positioned.fill(
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: alignment,
              radius: 0.95,
              colors: <Color>[
                color.withValues(alpha: opacity),
                color.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final glass = palette.isLiquidGlass;
    final icons = AppIcons(palette.iconStyle);
    final panelRadius = BorderRadius.circular(
      (palette.cardRadius * 0.38).clamp(7.0, 12.0),
    );
    final controlRadius = BorderRadius.circular(
      (palette.controlRadius * 0.55).clamp(5.0, 9.0),
    );
    final glowStrength = palette.glowOpacity.clamp(0.0, 1.0);
    final panel = Container(
      decoration: BoxDecoration(
        gradient: palette.surfaceGradient,
        color: palette.surfaceGradient == null ? palette.surfaceFill : null,
        borderRadius: panelRadius,
        border: palette.borderAlpha <= 0
            ? null
            : Border.all(
                color: palette.surfaceBorder,
                width: glass ? 1.1 : 0.8,
              ),
        boxShadow: palette.surfaceShadows.isEmpty
            ? null
            : <BoxShadow>[
                for (final shadow in palette.surfaceShadows)
                  BoxShadow(
                    color: shadow.color,
                    blurRadius: (shadow.blurRadius * 0.18).clamp(2.0, 10.0),
                    offset: Offset(
                      0,
                      (shadow.offset.dy * 0.18).clamp(1.0, 5.0),
                    ),
                  ),
              ],
      ),
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  gradient: palette.buttonGradient,
                  color: palette.buttonGradient == null ? palette.amber : null,
                  borderRadius: controlRadius,
                ),
                child: Icon(
                  icons.library(active: true),
                  size: 11,
                  color: palette.onAmber,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                'Aa',
                style: TextStyle(
                  fontFamily: palette.displayFontFamily,
                  fontFamilyFallback: palette.displayFontFamilyFallback,
                  fontSize: 10,
                  fontWeight: palette.headingWeight,
                  letterSpacing: palette.displayLetterSpacing,
                  color: palette.ink.withValues(alpha: 0.72),
                  height: 1.0,
                ),
              ),
              const Spacer(),
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: selected ? palette.amber : palette.fogDeep,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? palette.onAmber : palette.line,
                    width: selected ? 0 : 1,
                  ),
                ),
                child: selected
                    ? Icon(
                        icons.check(active: true),
                        size: 10,
                        color: palette.onAmber,
                      )
                    : null,
              ),
            ],
          ),
          const Spacer(),
          Container(
            height: 5,
            width: double.infinity,
            decoration: BoxDecoration(
              color: palette.ink.withValues(alpha: 0.84),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          const SizedBox(height: 4),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: 0.58,
            child: Container(
              height: 4,
              decoration: BoxDecoration(
                color: palette.muted.withValues(alpha: 0.62),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  gradient: palette.buttonGradient,
                  color: palette.buttonGradient == null ? palette.amber : null,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icons.play(active: true),
                  size: 11,
                  color: palette.onAmber,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.line,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return Container(
      color: palette.surfaceBlur > 0 || palette.borderAlpha <= 0
          ? palette.fog
          : palette.paper,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (glowStrength > 0) ...<Widget>[
            _glow(
              palette.glowA,
              0.32 * glowStrength,
              alignment: const Alignment(-0.9, -0.85),
            ),
            _glow(
              palette.glowB,
              0.28 * glowStrength,
              alignment: const Alignment(0.95, 0.95),
            ),
          ],
          Row(
            children: <Widget>[
              Container(
                width: 32,
                decoration: BoxDecoration(gradient: palette.pineGradient),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(
                      icons.queue(active: true),
                      size: 13,
                      color: palette.amber,
                    ),
                    const SizedBox(height: 7),
                    Container(
                      width: 14,
                      height: 3,
                      decoration: BoxDecoration(
                        color: palette.onDeep.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Container(
                      width: 14,
                      height: 3,
                      decoration: BoxDecoration(
                        color: palette.onDeep.withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: panel,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
