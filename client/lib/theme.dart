import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

/// Built-in appearance presets offered by the client.
enum AppThemeId {
  aurora('aurora'),
  liquidGlass('liquid-glass'),
  warm('warm'),
  softBreeze('soft-breeze'),
  dark('dark'),
  light('light');

  const AppThemeId(this.storageValue);

  final String storageValue;

  static AppThemeId fromStorage(String? value) {
    // "orange" was the old storage value of the warm preset; migrate it
    // transparently so existing devices keep their selected appearance.
    if (value == 'orange') return AppThemeId.warm;
    for (final id in AppThemeId.values) {
      if (id.storageValue == value) return id;
    }
    return AppThemes.defaultTheme.id;
  }
}

/// User-selectable accent hue layered on top of any appearance preset.
enum AppHueId {
  theme('theme', '跟随主题'),
  blue('blue', '蓝色'),
  cyan('cyan', '青色'),
  green('green', '绿色'),
  orange('orange', '橙色'),
  pink('pink', '粉色'),
  purple('purple', '紫色'),
  red('red', '红色');

  const AppHueId(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static AppHueId fromStorage(String? value) {
    for (final id in AppHueId.values) {
      if (id.storageValue == value) return id;
    }
    return AppHueId.theme;
  }
}

/// A hue option and its seed colour. A null [seed] keeps the theme's own
/// signature colours unchanged.
@immutable
class AppHueSpec {
  const AppHueSpec({required this.id, required this.label, this.seed});

  final AppHueId id;
  final String label;
  final Color? seed;

  bool get followsTheme => seed == null;
}

class AppHues {
  const AppHues._();

  static const List<AppHueSpec> all = <AppHueSpec>[
    AppHueSpec(id: AppHueId.theme, label: '跟随主题'),
    AppHueSpec(id: AppHueId.blue, label: '蓝色', seed: Color(0xFF3B82F6)),
    AppHueSpec(id: AppHueId.cyan, label: '青色', seed: Color(0xFF06B6D4)),
    AppHueSpec(id: AppHueId.green, label: '绿色', seed: Color(0xFF10B981)),
    AppHueSpec(id: AppHueId.orange, label: '橙色', seed: Color(0xFFF97316)),
    AppHueSpec(id: AppHueId.pink, label: '粉色', seed: Color(0xFFEC4899)),
    AppHueSpec(id: AppHueId.purple, label: '紫色', seed: Color(0xFF8B5CF6)),
    AppHueSpec(id: AppHueId.red, label: '红色', seed: Color(0xFFEF4444)),
  ];

  static AppHueSpec of(AppHueId id) {
    for (final spec in all) {
      if (spec.id == id) return spec;
    }
    return all.first;
  }
}

/// Icon treatment baked into each appearance preset.
enum AppIconStyle { rounded, outlined, sharp }

/// Resolves the small set of prominent app icons into the shape language of
/// the active appearance preset.
class AppIcons {
  const AppIcons(this.style);

  final AppIconStyle style;

  /// Picks the variant matching the active icon language from an explicit
  /// outlined/rounded/sharp triplet.
  IconData pick({
    required IconData outlined,
    required IconData rounded,
    required IconData sharp,
    bool active = false,
  }) => _pick(outlined, rounded, sharp, active: active);

  IconData _pick(
    IconData outlined,
    IconData rounded,
    IconData sharp, {
    bool active = false,
  }) {
    switch (style) {
      case AppIconStyle.rounded:
        return rounded;
      case AppIconStyle.outlined:
        return active ? rounded : outlined;
      case AppIconStyle.sharp:
        return sharp;
    }
  }

  IconData library({bool active = false}) => _pick(
    Icons.library_music_outlined,
    Icons.library_music_rounded,
    Icons.library_music_sharp,
    active: active,
  );

  IconData search({bool active = false}) => _pick(
    Icons.travel_explore_outlined,
    Icons.travel_explore_rounded,
    Icons.travel_explore_sharp,
    active: active,
  );

  IconData queue({bool active = false}) => _pick(
    Icons.queue_music_outlined,
    Icons.queue_music_rounded,
    Icons.queue_music_sharp,
    active: active,
  );

  IconData settings({bool active = false}) => _pick(
    Icons.tune_outlined,
    Icons.tune_rounded,
    Icons.tune_sharp,
    active: active,
  );

  IconData admin({bool active = false}) => _pick(
    Icons.admin_panel_settings_outlined,
    Icons.admin_panel_settings_rounded,
    Icons.admin_panel_settings_sharp,
    active: active,
  );

  IconData play({bool active = false}) => _pick(
    Icons.play_arrow_outlined,
    Icons.play_arrow_rounded,
    Icons.play_arrow_sharp,
    active: active,
  );

  IconData pause({bool active = false}) => _pick(
    Icons.pause_outlined,
    Icons.pause_rounded,
    Icons.pause_sharp,
    active: active,
  );

  IconData playCircle({required bool playing, bool active = false}) => playing
      ? _pick(
          Icons.pause_circle_filled_outlined,
          Icons.pause_circle_filled_rounded,
          Icons.pause_circle_filled_sharp,
          active: active,
        )
      : _pick(
          Icons.play_circle_filled_outlined,
          Icons.play_circle_filled_rounded,
          Icons.play_circle_filled_sharp,
          active: active,
        );

  IconData expandMore({bool active = false}) => _pick(
    Icons.expand_more_outlined,
    Icons.expand_more_rounded,
    Icons.expand_more_sharp,
    active: active,
  );

  IconData skipPrevious({bool active = false}) => _pick(
    Icons.skip_previous_outlined,
    Icons.skip_previous_rounded,
    Icons.skip_previous_sharp,
    active: active,
  );

  IconData skipNext({bool active = false}) => _pick(
    Icons.skip_next_outlined,
    Icons.skip_next_rounded,
    Icons.skip_next_sharp,
    active: active,
  );

  IconData stop({bool active = false}) => _pick(
    Icons.stop_outlined,
    Icons.stop_rounded,
    Icons.stop_sharp,
    active: active,
  );

  IconData shuffle({bool active = false}) => _pick(
    Icons.shuffle_outlined,
    Icons.shuffle_rounded,
    Icons.shuffle_sharp,
    active: active,
  );

  IconData repeat({bool one = false, bool active = false}) => one
      ? _pick(
          Icons.repeat_one_outlined,
          Icons.repeat_one_rounded,
          Icons.repeat_one_sharp,
          active: active,
        )
      : _pick(
          Icons.repeat_outlined,
          Icons.repeat_rounded,
          Icons.repeat_sharp,
          active: active,
        );

  IconData playlistPlay({bool active = false}) => _pick(
    Icons.playlist_play_outlined,
    Icons.playlist_play_rounded,
    Icons.playlist_play_sharp,
    active: active,
  );

  IconData favorite({bool active = false}) => _pick(
    active ? Icons.favorite_outlined : Icons.favorite_border_outlined,
    active ? Icons.favorite_rounded : Icons.favorite_border_rounded,
    active ? Icons.favorite_sharp : Icons.favorite_border_sharp,
  );

  IconData volume({required int level, bool muted = false}) {
    if (muted || level <= 0) {
      return _pick(
        Icons.volume_off_outlined,
        Icons.volume_off_rounded,
        Icons.volume_off_sharp,
      );
    }
    if (level < 45) {
      return _pick(
        Icons.volume_down_outlined,
        Icons.volume_down_rounded,
        Icons.volume_down_sharp,
      );
    }
    return _pick(
      Icons.volume_up_outlined,
      Icons.volume_up_rounded,
      Icons.volume_up_sharp,
    );
  }

  IconData headphones({bool active = false}) => _pick(
    Icons.headphones_outlined,
    Icons.headphones_rounded,
    Icons.headphones_sharp,
    active: active,
  );

  IconData speaker({bool active = false}) => _pick(
    Icons.speaker_outlined,
    Icons.speaker_rounded,
    Icons.speaker_sharp,
    active: active,
  );

  IconData check({bool active = false}) => _pick(
    Icons.check_outlined,
    Icons.check_rounded,
    Icons.check_sharp,
    active: active,
  );

  IconData palette({bool active = false}) => _pick(
    Icons.palette_outlined,
    Icons.palette_rounded,
    Icons.palette_sharp,
    active: active,
  );

  IconData tonality({bool active = false}) => _pick(
    Icons.tonality_outlined,
    Icons.tonality_rounded,
    Icons.tonality_sharp,
    active: active,
  );

  IconData refresh({bool active = false}) => _pick(
    Icons.refresh_outlined,
    Icons.refresh_rounded,
    Icons.refresh_sharp,
    active: active,
  );

  IconData musicNote({bool active = false}) => _pick(
    Icons.music_note_outlined,
    Icons.music_note_rounded,
    Icons.music_note_sharp,
    active: active,
  );

  IconData image({bool active = false}) => _pick(
    Icons.image_outlined,
    Icons.image_rounded,
    Icons.image_sharp,
    active: active,
  );

  IconData lyrics({bool active = false}) => _pick(
    Icons.lyrics_outlined,
    Icons.lyrics_rounded,
    Icons.lyrics_sharp,
    active: active,
  );

  IconData folder({bool active = false}) => _pick(
    Icons.folder_outlined,
    Icons.folder_rounded,
    Icons.folder_sharp,
    active: active,
  );

  IconData deleteSweep({bool active = false}) => _pick(
    Icons.delete_sweep_outlined,
    Icons.delete_sweep_rounded,
    Icons.delete_sweep_sharp,
    active: active,
  );

  IconData info({bool active = false}) => _pick(
    Icons.info_outline,
    Icons.info_outline_rounded,
    Icons.info_outline_sharp,
    active: active,
  );

  IconData warning({bool active = false}) => _pick(
    Icons.warning_amber_outlined,
    Icons.warning_amber_rounded,
    Icons.warning_amber_sharp,
    active: active,
  );

  IconData link({bool active = false}) => _pick(
    Icons.link_outlined,
    Icons.link_rounded,
    Icons.link_sharp,
    active: active,
  );

  IconData dns({bool active = false}) => _pick(
    Icons.dns_outlined,
    Icons.dns_rounded,
    Icons.dns_sharp,
    active: active,
  );

  IconData logout({bool active = false}) => _pick(
    Icons.logout_outlined,
    Icons.logout_rounded,
    Icons.logout_sharp,
    active: active,
  );

  IconData receipt({bool active = false}) => _pick(
    Icons.receipt_long_outlined,
    Icons.receipt_long_rounded,
    Icons.receipt_long_sharp,
    active: active,
  );

  IconData sync({bool active = false}) => _pick(
    Icons.sync_outlined,
    Icons.sync_rounded,
    Icons.sync_sharp,
    active: active,
  );
}

/// Every colour token used by the client, resolved for one appearance preset.
///
/// Widgets should read the active palette with `context.appColors` so a theme
/// change rebuilds them automatically (including dialogs and sheets).
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.id,
    required this.brightness,
    required this.pine950,
    required this.pine900,
    required this.pine800,
    required this.pine700,
    required this.pine600,
    required this.fog,
    required this.fogDeep,
    required this.paper,
    required this.paperStrong,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.mutedLight,
    required this.line,
    required this.lineStrong,
    required this.amber,
    required this.amberDeep,
    required this.amberSoft,
    required this.clay,
    required this.claySoft,
    required this.jade,
    required this.jadeSoft,
    required this.onAmber,
    required this.onDeep,
    required this.onDeepMuted,
    required this.onDeepSubtle,
    required this.selectedTile,
    required this.onSelectedTile,
    required this.favorite,
    required this.pineGradient,
    required this.amberGradient,
    required this.glowA,
    required this.glowB,
    required this.coverTones,
    required this.surfaceOpacity,
    required this.surfaceBlur,
    required this.surfaceGradient,
    required this.buttonGradient,
    required this.shadowColor,
    required this.shadowBlur,
    required this.shadowOffsetY,
    required this.glowShadowOpacity,
    required this.highlightOpacity,
    required this.glowOpacity,
    required this.cardRadius,
    required this.controlRadius,
    required this.iconStyle,
    required this.fontFamily,
    required this.fontFamilyFallback,
    required this.displayFontFamily,
    required this.displayFontFamilyFallback,
    required this.headingWeight,
    required this.displayWeight,
    required this.displayLetterSpacing,
    required this.bodyLetterSpacing,
    required this.bodyHeight,
    required this.inputRadius,
    required this.cardPadding,
    required this.sectionGap,
    required this.borderAlpha,
    required this.borderlessInput,
    required this.buttonShadowColor,
    required this.buttonHighlightOpacity,
    required this.inputFillColor,
    required this.buttonPadding,
    required this.inputContentPadding,
    required this.buttonFontSize,
    required this.buttonFontWeight,
  });

  final AppThemeId id;
  final Brightness brightness;

  // Deep brand surfaces (used by the sidebar, dock, hero panels).
  final Color pine950;
  final Color pine900;
  final Color pine800;
  final Color pine700;
  final Color pine600;

  // Surfaces and ink.
  final Color fog;
  final Color fogDeep;
  final Color paper;
  final Color paperStrong;
  final Color ink;
  final Color inkSoft;
  final Color muted;
  final Color mutedLight;
  final Color line;
  final Color lineStrong;

  // Accent and status colours.
  final Color amber;
  final Color amberDeep;
  final Color amberSoft;
  final Color clay;
  final Color claySoft;
  final Color jade;
  final Color jadeSoft;

  // Foregrounds for accent/deep surfaces and selected rows.
  final Color onAmber;
  final Color onDeep;
  final Color onDeepMuted;
  final Color onDeepSubtle;
  final Color selectedTile;
  final Color onSelectedTile;
  final Color favorite;

  // Signature gradients and hero glow colours.
  final LinearGradient pineGradient;
  final LinearGradient amberGradient;
  final Color glowA;
  final Color glowB;

  // Fallback artwork gradients used when a track has no cover image.
  final List<List<Color>> coverTones;

  // Surface character baked into the preset: depth, translucency, gradients,
  // glossy highlights and the icon family.
  final double surfaceOpacity;
  final double surfaceBlur;
  final LinearGradient? surfaceGradient;
  final LinearGradient? buttonGradient;
  final Color shadowColor;
  final double shadowBlur;
  final double shadowOffsetY;
  final double glowShadowOpacity;
  final double highlightOpacity;
  final double glowOpacity;
  final double cardRadius;
  final double controlRadius;
  final AppIconStyle iconStyle;

  // Typography scale baked into the preset.
  final String? fontFamily;
  final List<String> fontFamilyFallback;
  final String? displayFontFamily;
  final List<String> displayFontFamilyFallback;
  final FontWeight headingWeight;
  final FontWeight displayWeight;
  final double displayLetterSpacing;
  final double bodyLetterSpacing;
  final double bodyHeight;

  // Layout and action presentation baked into the preset.
  final double inputRadius;
  final double cardPadding;
  final double sectionGap;
  final double borderAlpha;
  final bool borderlessInput;
  final Color buttonShadowColor;
  final double buttonHighlightOpacity;
  final Color inputFillColor;
  final EdgeInsets buttonPadding;
  final EdgeInsets inputContentPadding;
  final double buttonFontSize;
  final FontWeight buttonFontWeight;

  bool get isLiquidGlass => id == AppThemeId.liquidGlass;

  /// Accent for bright-on-dark surfaces (now playing, vinyl, visualizer) where
  /// [amber] is a light-surface colour and would be too dark to read.
  Color get onDarkAccent => isLiquidGlass ? pine600 : amber;

  /// Softer companion to [onDarkAccent] for dark-surface gradients.
  Color get onDarkAccentSoft => isLiquidGlass ? glowB : amberDeep;

  Color get surfaceFill =>
      paper.withValues(alpha: (paper.a * surfaceOpacity).clamp(0.0, 1.0));

  Color get surfaceBorder {
    if (borderAlpha <= 0) return Colors.transparent;
    final base = highlightOpacity <= 0
        ? line
        : (Color.lerp(line, Colors.white, highlightOpacity) ?? line);
    return base.withValues(alpha: (base.a * borderAlpha).clamp(0.0, 1.0));
  }

  List<BoxShadow> get surfaceShadows => <BoxShadow>[
    if (shadowColor.a > 0 && shadowBlur > 0)
      BoxShadow(
        color: shadowColor,
        blurRadius: shadowBlur,
        offset: Offset(0, shadowOffsetY),
      ),
    if (glowShadowOpacity > 0)
      BoxShadow(
        color: glowA.withValues(alpha: glowShadowOpacity),
        blurRadius: shadowBlur * 1.4,
        offset: Offset(0, shadowOffsetY * 0.7),
      ),
  ];

  /// The flat presets favour solid colour blocks, zero elevation and larger
  /// touch targets; surfaces skip shadows and atmospheric glow layers.
  bool get isFlat => id == AppThemeId.light || id == AppThemeId.dark;

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t) ?? b;
    double mixDouble(double a, double b) => a + (b - a) * t;
    LinearGradient? lerpGradient(LinearGradient? a, LinearGradient? b) {
      if (a == null || b == null) return t < 0.5 ? a : b;
      return LinearGradient.lerp(a, b, t) ?? b;
    }

    return AppPalette(
      id: t < 0.5 ? id : other.id,
      brightness: t < 0.5 ? brightness : other.brightness,
      pine950: mix(pine950, other.pine950),
      pine900: mix(pine900, other.pine900),
      pine800: mix(pine800, other.pine800),
      pine700: mix(pine700, other.pine700),
      pine600: mix(pine600, other.pine600),
      fog: mix(fog, other.fog),
      fogDeep: mix(fogDeep, other.fogDeep),
      paper: mix(paper, other.paper),
      paperStrong: mix(paperStrong, other.paperStrong),
      ink: mix(ink, other.ink),
      inkSoft: mix(inkSoft, other.inkSoft),
      muted: mix(muted, other.muted),
      mutedLight: mix(mutedLight, other.mutedLight),
      line: mix(line, other.line),
      lineStrong: mix(lineStrong, other.lineStrong),
      amber: mix(amber, other.amber),
      amberDeep: mix(amberDeep, other.amberDeep),
      amberSoft: mix(amberSoft, other.amberSoft),
      clay: mix(clay, other.clay),
      claySoft: mix(claySoft, other.claySoft),
      jade: mix(jade, other.jade),
      jadeSoft: mix(jadeSoft, other.jadeSoft),
      onAmber: mix(onAmber, other.onAmber),
      onDeep: mix(onDeep, other.onDeep),
      onDeepMuted: mix(onDeepMuted, other.onDeepMuted),
      onDeepSubtle: mix(onDeepSubtle, other.onDeepSubtle),
      selectedTile: mix(selectedTile, other.selectedTile),
      onSelectedTile: mix(onSelectedTile, other.onSelectedTile),
      favorite: mix(favorite, other.favorite),
      pineGradient:
          LinearGradient.lerp(pineGradient, other.pineGradient, t) ??
          other.pineGradient,
      amberGradient:
          LinearGradient.lerp(amberGradient, other.amberGradient, t) ??
          other.amberGradient,
      glowA: mix(glowA, other.glowA),
      glowB: mix(glowB, other.glowB),
      coverTones: t < 0.5 ? coverTones : other.coverTones,
      surfaceOpacity: mixDouble(surfaceOpacity, other.surfaceOpacity),
      surfaceBlur: mixDouble(surfaceBlur, other.surfaceBlur),
      surfaceGradient: lerpGradient(surfaceGradient, other.surfaceGradient),
      buttonGradient: lerpGradient(buttonGradient, other.buttonGradient),
      shadowColor: mix(shadowColor, other.shadowColor),
      shadowBlur: mixDouble(shadowBlur, other.shadowBlur),
      shadowOffsetY: mixDouble(shadowOffsetY, other.shadowOffsetY),
      glowShadowOpacity: mixDouble(glowShadowOpacity, other.glowShadowOpacity),
      highlightOpacity: mixDouble(highlightOpacity, other.highlightOpacity),
      glowOpacity: mixDouble(glowOpacity, other.glowOpacity),
      cardRadius: mixDouble(cardRadius, other.cardRadius),
      controlRadius: mixDouble(controlRadius, other.controlRadius),
      iconStyle: t < 0.5 ? iconStyle : other.iconStyle,
      fontFamily: t < 0.5 ? fontFamily : other.fontFamily,
      fontFamilyFallback: t < 0.5
          ? fontFamilyFallback
          : other.fontFamilyFallback,
      displayFontFamily: t < 0.5
          ? displayFontFamily
          : other.displayFontFamily,
      displayFontFamilyFallback: t < 0.5
          ? displayFontFamilyFallback
          : other.displayFontFamilyFallback,
      headingWeight: t < 0.5 ? headingWeight : other.headingWeight,
      displayWeight: t < 0.5 ? displayWeight : other.displayWeight,
      displayLetterSpacing: mixDouble(
        displayLetterSpacing,
        other.displayLetterSpacing,
      ),
      bodyLetterSpacing: mixDouble(bodyLetterSpacing, other.bodyLetterSpacing),
      bodyHeight: mixDouble(bodyHeight, other.bodyHeight),
      inputRadius: mixDouble(inputRadius, other.inputRadius),
      cardPadding: mixDouble(cardPadding, other.cardPadding),
      sectionGap: mixDouble(sectionGap, other.sectionGap),
      borderAlpha: mixDouble(borderAlpha, other.borderAlpha),
      borderlessInput: t < 0.5 ? borderlessInput : other.borderlessInput,
      buttonShadowColor: mix(buttonShadowColor, other.buttonShadowColor),
      buttonHighlightOpacity: mixDouble(
        buttonHighlightOpacity,
        other.buttonHighlightOpacity,
      ),
      inputFillColor: mix(inputFillColor, other.inputFillColor),
      buttonPadding:
          EdgeInsets.lerp(buttonPadding, other.buttonPadding, t) ??
          other.buttonPadding,
      inputContentPadding:
          EdgeInsets.lerp(inputContentPadding, other.inputContentPadding, t) ??
          other.inputContentPadding,
      buttonFontSize: mixDouble(buttonFontSize, other.buttonFontSize),
      buttonFontWeight: t < 0.5
          ? buttonFontWeight
          : other.buttonFontWeight,
    );
  }
}

const Color _darkGlyph = Color(0xFF101614);

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

double _normalizeHue(double hue) => ((hue % 360) + 360) % 360;

Color _hueColor(
  double hue,
  double saturation,
  double lightness, {
  double alpha = 1.0,
}) {
  return HSLColor.fromAHSL(
    alpha.clamp(0.0, 1.0),
    _normalizeHue(hue),
    saturation.clamp(0.0, 1.0),
    lightness.clamp(0.0, 1.0),
  ).toColor();
}

/// Re-tints [source] to [hue] while keeping its lightness and alpha. That
/// makes generated hue palettes inherit the original theme's contrast and
/// surface hierarchy.
Color _recolorKeepingLightness(
  Color source, {
  required double hue,
  double? saturation,
  double saturationScale = 1.0,
  double hueOffset = 0.0,
}) {
  final hsl = HSLColor.fromColor(source);
  final resolvedSaturation = (saturation ?? hsl.saturation * saturationScale)
      .clamp(0.0, 1.0);
  return HSLColor.fromAHSL(
    source.a,
    _normalizeHue(hue + hueOffset),
    resolvedSaturation,
    hsl.lightness,
  ).toColor();
}

Color _closestContrastingColor(
  Color color,
  Iterable<Color> backgrounds, {
  double minContrast = 4.5,
}) {
  final list = backgrounds.toList(growable: false);
  bool passes(Color candidate) =>
      list.every((bg) => _contrastRatio(candidate, bg) >= minContrast);
  if (passes(color)) return color;
  final hsl = HSLColor.fromColor(color);
  Color best = color;
  double bestDistance = double.infinity;
  for (var step = 0; step <= 100; step++) {
    final lightness = step / 100.0;
    final candidate = hsl.withLightness(lightness).toColor();
    if (!passes(candidate)) continue;
    final distance = (lightness - hsl.lightness).abs();
    if (distance < bestDistance) {
      bestDistance = distance;
      best = candidate;
    }
  }
  return best;
}

/// Picks a readable foreground for [background] and nudges the background's
/// lightness only when neither white nor dark ink reaches the contrast floor.
({Color background, Color foreground}) _accessiblePair(
  Color background, {
  bool preferLightText = false,
}) {
  const light = Color(0xFFFFFFFF);
  const dark = _darkGlyph;
  final lightContrast = _contrastRatio(light, background);
  final darkContrast = _contrastRatio(dark, background);
  final preferred = preferLightText ? light : dark;
  final fallback = preferLightText ? dark : light;
  final preferredContrast = preferLightText ? lightContrast : darkContrast;
  final fallbackContrast = preferLightText ? darkContrast : lightContrast;
  if (preferredContrast >= 4.5) {
    return (background: background, foreground: preferred);
  }
  final adjusted = _closestContrastingColor(background, <Color>[preferred]);
  final delta =
      (HSLColor.fromColor(adjusted).lightness -
              HSLColor.fromColor(background).lightness)
          .abs();
  if (delta <= 0.16) {
    return (background: adjusted, foreground: preferred);
  }
  if (fallbackContrast >= 4.5) {
    return (background: background, foreground: fallback);
  }
  return (background: adjusted, foreground: preferred);
}

LinearGradient _recolorGradient(
  LinearGradient base, {
  required double hue,
  double? saturation,
  double saturationScale = 1.0,
  double hueSpread = 10.0,
  bool keepSolid = false,
}) {
  final colors = base.colors;
  final solid =
      keepSolid && colors.isNotEmpty && colors.every((c) => c == colors.first);
  final count = colors.length;
  final recolored = <Color>[
    for (var i = 0; i < count; i++)
      _recolorKeepingLightness(
        colors[i],
        hue: hue,
        saturation: saturation,
        saturationScale: saturationScale,
        hueOffset: solid || count <= 1
            ? 0.0
            : (i - (count - 1) / 2) * hueSpread,
      ),
  ];
  return LinearGradient(
    begin: base.begin,
    end: base.end,
    colors: recolored,
    stops: base.stops,
  );
}

LinearGradient _recolorButtonGradient(
  LinearGradient base, {
  required double hue,
  required double saturation,
  required Color onAmber,
}) {
  final recolored = _recolorGradient(
    base,
    hue: hue,
    saturation: saturation,
    hueSpread: 20,
  );
  return LinearGradient(
    begin: recolored.begin,
    end: recolored.end,
    colors: <Color>[
      for (final color in recolored.colors)
        _closestContrastingColor(color, <Color>[onAmber], minContrast: 4.5),
    ],
    stops: recolored.stops,
  );
}

/// Applies an accent hue to a theme palette while keeping the theme's
/// brightness, surfaces, typography and semantic status colours intact.
AppPalette _applyHue(AppPalette base, AppHueSpec hue) {
  final seed = hue.seed;
  if (seed == null) return base;
  final seedHsl = HSLColor.fromColor(seed);
  final h = seedHsl.hue;
  final s = seedHsl.saturation.clamp(0.55, 0.95);
  final darkTheme = base.brightness == Brightness.dark;

  // Deep brand surfaces keep their tonal steps but pick up the chosen hue so
  // sidebars, docks and hero panels blend with the accents.
  final pine950 = _recolorKeepingLightness(
    base.pine950,
    hue: h,
    saturationScale: 1.0,
  );
  final pine900 = _recolorKeepingLightness(
    base.pine900,
    hue: h,
    saturationScale: 1.0,
  );
  final pine800 = _recolorKeepingLightness(
    base.pine800,
    hue: h,
    saturationScale: 1.0,
  );

  final accentBase = _hueColor(
    h,
    s,
    HSLColor.fromColor(base.amber).lightness,
    alpha: base.amber.a,
  );
  final accentPair = _accessiblePair(
    accentBase,
    preferLightText: base.onAmber.computeLuminance() > 0.5,
  );
  final amber = accentPair.background;
  final onAmber = accentPair.foreground;

  final amberSoft = _hueColor(
    h,
    darkTheme ? math.min(s * 0.55, 0.55) : (s * 0.82).clamp(0.35, 0.85),
    HSLColor.fromColor(base.amberSoft).lightness,
    alpha: base.amberSoft.a,
  );

  final amberDeepBase = _hueColor(
    h,
    darkTheme ? s * 0.9 : (s * 0.85).clamp(0.5, 0.9),
    HSLColor.fromColor(base.amberDeep).lightness,
    alpha: base.amberDeep.a,
  );
  final amberDeep = _closestContrastingColor(amberDeepBase, <Color>[
    Color.alphaBlend(amberSoft, base.fog),
    base.fog,
    base.paper,
  ]);

  final primaryBg = <Color>[
    Color.alphaBlend(base.jadeSoft, base.fog),
    base.fog,
    base.paper,
  ];
  final pine700 = _closestContrastingColor(
    _hueColor(
      h,
      (s * 0.92).clamp(0.5, 0.92),
      HSLColor.fromColor(base.pine700).lightness,
    ),
    primaryBg,
  );
  final pine600 = _hueColor(
    h,
    (s * 0.9).clamp(0.5, 0.92),
    HSLColor.fromColor(base.pine600).lightness,
  );

  final tilePair = _accessiblePair(
    _hueColor(
      h,
      (s * 0.8).clamp(0.45, 0.85),
      HSLColor.fromColor(base.selectedTile).lightness,
      alpha: base.selectedTile.a,
    ),
    preferLightText: base.onSelectedTile.computeLuminance() > 0.5,
  );

  final favorite = _hueColor(
    h,
    s,
    HSLColor.fromColor(base.favorite).lightness,
    alpha: base.favorite.a,
  );

  final pineGradient = _recolorGradient(
    base.pineGradient,
    hue: h,
    hueSpread: 6,
    keepSolid: true,
  );
  final amberGradient = _recolorGradient(
    base.amberGradient,
    hue: h,
    saturation: s * 0.9,
    hueSpread: 18,
  );
  final glowA = _recolorKeepingLightness(base.glowA, hue: h, saturation: s);
  final glowB = _recolorKeepingLightness(
    base.glowB,
    hue: h,
    saturation: s,
    hueOffset: 26,
  );

  final coverTones = <List<Color>>[
    for (var i = 0; i < base.coverTones.length; i++)
      <Color>[
        for (var j = 0; j < base.coverTones[i].length; j++)
          _recolorKeepingLightness(
            base.coverTones[i][j],
            hue: h,
            saturation: (s * (0.72 + 0.08 * j)).clamp(0.35, 0.95),
            hueOffset:
                (i - (base.coverTones.length - 1) / 2) * 12.0 +
                (j == 0 ? -8.0 : 8.0),
          ),
      ],
  ];

  return AppPalette(
    id: base.id,
    brightness: base.brightness,
    pine950: pine950,
    pine900: pine900,
    pine800: pine800,
    pine700: pine700,
    pine600: pine600,
    fog: base.fog,
    fogDeep: base.fogDeep,
    paper: base.paper,
    paperStrong: base.paperStrong,
    ink: base.ink,
    inkSoft: base.inkSoft,
    muted: base.muted,
    mutedLight: base.mutedLight,
    line: base.line,
    lineStrong: base.lineStrong,
    amber: amber,
    amberDeep: amberDeep,
    amberSoft: amberSoft,
    clay: base.clay,
    claySoft: base.claySoft,
    jade: base.jade,
    jadeSoft: base.jadeSoft,
    onAmber: onAmber,
    onDeep: base.onDeep,
    onDeepMuted: base.onDeepMuted,
    onDeepSubtle: base.onDeepSubtle,
    selectedTile: tilePair.background,
    onSelectedTile: tilePair.foreground,
    favorite: favorite,
    pineGradient: pineGradient,
    amberGradient: amberGradient,
    glowA: glowA,
    glowB: glowB,
    coverTones: coverTones,
    surfaceOpacity: base.surfaceOpacity,
    surfaceBlur: base.surfaceBlur,
    surfaceGradient: base.surfaceGradient == null
        ? null
        : _recolorGradient(base.surfaceGradient!, hue: h, hueSpread: 8),
    buttonGradient: base.buttonGradient == null
        ? null
        : _recolorButtonGradient(
            base.buttonGradient!,
            hue: h,
            saturation: s * 0.9,
            onAmber: onAmber,
          ),
    shadowColor: base.shadowColor.a <= 0
        ? base.shadowColor
        : _recolorKeepingLightness(
            base.shadowColor,
            hue: h,
            saturationScale: 0.9,
          ),
    shadowBlur: base.shadowBlur,
    shadowOffsetY: base.shadowOffsetY,
    glowShadowOpacity: base.glowShadowOpacity,
    highlightOpacity: base.highlightOpacity,
    glowOpacity: base.glowOpacity,
    cardRadius: base.cardRadius,
    controlRadius: base.controlRadius,
    iconStyle: base.iconStyle,
    fontFamily: base.fontFamily,
    fontFamilyFallback: base.fontFamilyFallback,
    displayFontFamily: base.displayFontFamily,
    displayFontFamilyFallback: base.displayFontFamilyFallback,
    headingWeight: base.headingWeight,
    displayWeight: base.displayWeight,
    displayLetterSpacing: base.displayLetterSpacing,
    bodyLetterSpacing: base.bodyLetterSpacing,
    bodyHeight: base.bodyHeight,
    inputRadius: base.inputRadius,
    cardPadding: base.cardPadding,
    sectionGap: base.sectionGap,
    borderAlpha: base.borderAlpha,
    borderlessInput: base.borderlessInput,
    buttonShadowColor: base.buttonShadowColor.a <= 0
        ? base.buttonShadowColor
        : _recolorKeepingLightness(
            base.buttonShadowColor,
            hue: h,
            saturationScale: 0.9,
          ),
    buttonHighlightOpacity: base.buttonHighlightOpacity,
    inputFillColor: base.inputFillColor,
    buttonPadding: base.buttonPadding,
    inputContentPadding: base.inputContentPadding,
    buttonFontSize: base.buttonFontSize,
    buttonFontWeight: base.buttonFontWeight,
  );
}

/// A user-selectable appearance with copy shown in the theme picker.
@immutable
class AppThemeSpec {
  const AppThemeSpec({
    required this.id,
    required this.label,
    required this.description,
    required this.palette,
  });

  final AppThemeId id;
  final String label;
  final String description;
  final AppPalette palette;

  Brightness get brightness => palette.brightness;
}

class AppThemes {
  const AppThemes._();

  static const AppThemeSpec aurora = AppThemeSpec(
    id: AppThemeId.aurora,
    label: '极光',
    description: '霓虹渐变 · 磨砂光晕 · 线性图标',
    palette: AppPalette(
      id: AppThemeId.aurora,
      brightness: Brightness.dark,
      pine950: Color(0xFF050817),
      pine900: Color(0xFF0B1026),
      pine800: Color(0xFF131B44),
      pine700: Color(0xFF5CD6FF),
      pine600: Color(0xFF8AEBFF),
      fog: Color(0xFF080C20),
      fogDeep: Color(0xFF0B1026),
      paper: Color(0xFF0F1530),
      paperStrong: Color(0xFF141C3D),
      ink: Color(0xFFF2F6FF),
      inkSoft: Color(0xFFCBD5F2),
      muted: Color(0xFFA9B4D8),
      mutedLight: Color(0xFF8795C2),
      line: Color(0xFF1F2A54),
      lineStrong: Color(0xFF2D3B70),
      amber: Color(0xFFFF3DA5),
      amberDeep: Color(0xFFFF9BD1),
      amberSoft: Color(0xFF35133A),
      clay: Color(0xFFFF7A8A),
      claySoft: Color(0xFF3A1622),
      jade: Color(0xFF5CE6D0),
      jadeSoft: Color(0xFF0E3247),
      onAmber: Color(0xFF170312),
      onDeep: Color(0xFFF2F6FF),
      onDeepMuted: Color(0xFFC3CFF2),
      onDeepSubtle: Color(0xFF91A2D1),
      selectedTile: Color(0xFF1A2452),
      onSelectedTile: Color(0xFFF2F6FF),
      favorite: Color(0xFFFF5CA8),
      pineGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFF060A1C),
          Color(0xFF0B1026),
          Color(0xFF13184A),
          Color(0xFF0A2440),
        ],
        stops: <double>[0.0, 0.38, 0.72, 1.0],
      ),
      amberGradient: LinearGradient(
        colors: <Color>[
          Color(0xFF00D9FF),
          Color(0xFF7B6CFF),
          Color(0xFFFF3DA5),
        ],
      ),
      glowA: Color(0xFF0080FF),
      glowB: Color(0xFF7B2FFF),
      surfaceOpacity: 0.86,
      surfaceBlur: 16,
      surfaceGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[Color(0xE0161D44), Color(0xD10F1530)],
      ),
      buttonGradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: <Color>[Color(0xFFFF3DA5), Color(0xFF7B6CFF)],
      ),
      shadowColor: Color(0x99000000),
      shadowBlur: 28,
      shadowOffsetY: 14,
      glowShadowOpacity: 0.28,
      highlightOpacity: 0.22,
      glowOpacity: 1.0,
      cardRadius: 22,
      controlRadius: 12,
      iconStyle: AppIconStyle.outlined,
      fontFamily: null,
      fontFamilyFallback: <String>[],
      displayFontFamily: null,
      displayFontFamilyFallback: <String>[],
      headingWeight: FontWeight.w800,
      displayWeight: FontWeight.w800,
      displayLetterSpacing: 0.6,
      bodyLetterSpacing: 0.25,
      bodyHeight: 1.35,
      inputRadius: 10,
      cardPadding: 28,
      sectionGap: 14,
      borderAlpha: 1,
      borderlessInput: false,
      buttonShadowColor: Color(0x00000000),
      buttonHighlightOpacity: 0,
      inputFillColor: Color(0xFF141C3D),
      buttonPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      inputContentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      buttonFontSize: 14,
      buttonFontWeight: FontWeight.w700,
      coverTones: <List<Color>>[
        <Color>[Color(0xFF0066CC), Color(0xFF0A1B4D)],
        <Color>[Color(0xFF7B2FFF), Color(0xFF1B1046)],
        <Color>[Color(0xFFFF3DA5), Color(0xFF4A1235)],
        <Color>[Color(0xFF00C8FF), Color(0xFF082B52)],
        <Color>[Color(0xFF5C6BFF), Color(0xFF161B4D)],
        <Color>[Color(0xFFB84DFF), Color(0xFF2A1140)],
      ],
    ),
  );

  static const AppThemeSpec liquidGlass = AppThemeSpec(
    id: AppThemeId.liquidGlass,
    label: '液态玻璃',
    description: '通透玻璃 · 明亮蓝渐变 · 轻盈字距',
    palette: AppPalette(
      id: AppThemeId.liquidGlass,
      brightness: Brightness.light,
      pine950: Color(0xFF0A1728),
      pine900: Color(0xFF162B46),
      pine800: Color(0xFF23415F),
      pine700: Color(0xFF1565C0),
      pine600: Color(0xFF42A5F5),
      fog: Color(0xFFF4F9FF),
      fogDeep: Color(0xFFE3F0FF),
      paper: Color(0xD9FFFFFF),
      paperStrong: Color(0xF2FFFFFF),
      ink: Color(0xFF0A1728),
      inkSoft: Color(0xFF24374C),
      muted: Color(0xFF425B75),
      mutedLight: Color(0xFF54708C),
      line: Color(0x70FFFFFF),
      lineStrong: Color(0xA6FFFFFF),
      // 明亮正经蓝安全色系：主强调、成功状态统一为同一蓝系，只保留一种功能红。
      amber: Color(0xFF1976D2),
      amberDeep: Color(0xFF0D5BAF),
      amberSoft: Color(0xFFE3F0FF),
      clay: Color(0xFFC43A4A),
      claySoft: Color(0xFFFFE9EC),
      jade: Color(0xFF1565C0),
      jadeSoft: Color(0xFFE3F0FF),
      onAmber: Color(0xFFFFFFFF),
      onDeep: Color(0xFFF6F9FF),
      onDeepMuted: Color(0xFFD6E2F6),
      onDeepSubtle: Color(0xFFA9BBD6),
      selectedTile: Color(0xFF1565C0),
      onSelectedTile: Color(0xFFFFFFFF),
      favorite: Color(0xFFC43A4A),
      pineGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xCC1A6BB5),
          Color(0xC61C73C7),
          Color(0xBE1F7ACE),
        ],
        stops: <double>[0.0, 0.52, 1.0],
      ),
      amberGradient: LinearGradient(
        colors: <Color>[
          Color(0xFFCDE4FF),
          Color(0xFF6AAEF5),
          Color(0xFF1976D2),
        ],
      ),
      glowA: Color(0xFF4FA3FF),
      glowB: Color(0xFF8FC4FF),
      surfaceOpacity: 0.50,
      surfaceBlur: 32,
      surfaceGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[Color(0xC4FFFFFF), Color(0x70EEF6FF)],
      ),
      buttonGradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: <Color>[
          Color(0xFF1565C0),
          Color(0xFF1670C8),
          Color(0xFF1976D2),
        ],
      ),
      shadowColor: Color(0x1F2F6E9E),
      shadowBlur: 30,
      shadowOffsetY: 14,
      glowShadowOpacity: 0.20,
      highlightOpacity: 0.86,
      glowOpacity: 1.0,
      cardRadius: 28,
      controlRadius: 20,
      iconStyle: AppIconStyle.rounded,
      fontFamily: null,
      fontFamilyFallback: <String>[],
      displayFontFamily: null,
      displayFontFamilyFallback: <String>[],
      headingWeight: FontWeight.w600,
      displayWeight: FontWeight.w600,
      displayLetterSpacing: 1.4,
      bodyLetterSpacing: 0.4,
      bodyHeight: 1.45,
      inputRadius: 18,
      cardPadding: 28,
      sectionGap: 14,
      borderAlpha: 1,
      borderlessInput: false,
      buttonShadowColor: Color(0x00000000),
      buttonHighlightOpacity: 0,
      inputFillColor: Color(0xF2FFFFFF),
      buttonPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      inputContentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      buttonFontSize: 14,
      buttonFontWeight: FontWeight.w700,
      coverTones: <List<Color>>[
        <Color>[Color(0xFF3F8FD8), Color(0xFF1A5699)],
        <Color>[Color(0xFF4F9BE0), Color(0xFF235E9E)],
        <Color>[Color(0xFF5CA8E8), Color(0xFF2A68AA)],
        <Color>[Color(0xFF4594E0), Color(0xFF1F5CA8)],
        <Color>[Color(0xFF6BB5EC), Color(0xFF2E70B3)],
        <Color>[Color(0xFF529FE6), Color(0xFF2662A8)],
      ],
    ),
  );

  static const AppThemeSpec warm = AppThemeSpec(
    id: AppThemeId.warm,
    label: '暖阳',
    description: '暖白纸底 · 陶土橄榄 · 衬线标题',
    palette: AppPalette(
      id: AppThemeId.warm,
      brightness: Brightness.light,
      pine950: Color(0xFF2D2A24),
      pine900: Color(0xFF3B3329),
      pine800: Color(0xFF4C3F32),
      pine700: Color(0xFF97462E),
      pine600: Color(0xFFC86A4A),
      fog: Color(0xFFF5F0EB),
      fogDeep: Color(0xFFEFE6DC),
      paper: Color(0xFFE8DED1),
      paperStrong: Color(0x99FFFFFF),
      ink: Color(0xFF2D2A24),
      inkSoft: Color(0xFF4A4238),
      muted: Color(0xFF5F4D3E),
      mutedLight: Color(0xFF6E5B49),
      line: Color(0x99D4BFA5),
      lineStrong: Color(0xFFD4BFA5),
      amber: Color(0xFFB25C3E),
      amberDeep: Color(0xFF8E3F2A),
      amberSoft: Color(0x26C86A4A),
      clay: Color(0xFFA84432),
      claySoft: Color(0xFFF3DDD6),
      jade: Color(0xFF7A8B5E),
      jadeSoft: Color(0x267A8B5E),
      onAmber: Color(0xFFFFFCF8),
      onDeep: Color(0xFFFBF6F0),
      onDeepMuted: Color(0xFFD9C9B8),
      onDeepSubtle: Color(0xFFB7A18C),
      selectedTile: Color(0xFF97462E),
      onSelectedTile: Color(0xFFFFFCF8),
      favorite: Color(0xFFC86A4A),
      pineGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFF2D2A24),
          Color(0xFF3B3329),
          Color(0xFF4C3F32),
        ],
        stops: <double>[0.0, 0.55, 1.0],
      ),
      amberGradient: LinearGradient(
        colors: <Color>[Color(0xFFC86A4A), Color(0xFFB25C3E)],
      ),
      glowA: Color(0xFFC86A4A),
      glowB: Color(0xFF7A8B5E),
      surfaceOpacity: 1.0,
      surfaceBlur: 0,
      surfaceGradient: null,
      buttonGradient: null,
      shadowColor: Color(0x0F2D2A24),
      shadowBlur: 20,
      shadowOffsetY: 6,
      glowShadowOpacity: 0,
      highlightOpacity: 0,
      glowOpacity: 0.22,
      cardRadius: 8,
      controlRadius: 8,
      iconStyle: AppIconStyle.rounded,
      fontFamily: 'Inter',
      fontFamilyFallback: <String>[
        'PingFang SC',
        'Segoe UI',
        'Roboto',
        'Noto Sans CJK SC',
        'sans-serif',
      ],
      displayFontFamily: 'Lora',
      displayFontFamilyFallback: <String>[
        'Lora',
        'Georgia',
        'Songti SC',
        'Noto Serif CJK SC',
        'Times New Roman',
        'serif',
      ],
      headingWeight: FontWeight.w500,
      displayWeight: FontWeight.w500,
      displayLetterSpacing: 0,
      bodyLetterSpacing: 0,
      bodyHeight: 1.75,
      inputRadius: 8,
      cardPadding: 28,
      sectionGap: 24,
      borderAlpha: 0,
      borderlessInput: false,
      buttonShadowColor: Color(0x0F2D2A24),
      buttonHighlightOpacity: 0,
      inputFillColor: Color(0x66E8DED1),
      buttonPadding: EdgeInsets.symmetric(horizontal: 28, vertical: 12),
      inputContentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      buttonFontSize: 15,
      buttonFontWeight: FontWeight.w500,
      coverTones: <List<Color>>[
        <Color>[Color(0xFFC86A4A), Color(0xFF8B4A36)],
        <Color>[Color(0xFF7A8B5E), Color(0xFF4F5C3A)],
        <Color>[Color(0xFFD4BFA5), Color(0xFF9E8266)],
        <Color>[Color(0xFFB25C3E), Color(0xFF6E3A2A)],
        <Color>[Color(0xFFA8947A), Color(0xFF6B5A48)],
        <Color>[Color(0xFF8E9A6E), Color(0xFF596645)],
      ],
    ),
  );

  static const AppThemeSpec softBreeze = AppThemeSpec(
    id: AppThemeId.softBreeze,
    label: '柔风',
    description: '大圆角 · 彩影柔光 · 低饱和',
    palette: AppPalette(
      id: AppThemeId.softBreeze,
      brightness: Brightness.light,
      pine950: Color(0xFF25274F),
      pine900: Color(0xFF31346A),
      pine800: Color(0xFF3F4487),
      pine700: Color(0xFF5558EE),
      pine600: Color(0xFF818CF8),
      fog: Color(0xFFF1F5F9),
      fogDeep: Color(0xFFE2E8F0),
      paper: Color(0xFFFFFFFF),
      paperStrong: Color(0xFFFFFFFF),
      ink: Color(0xFF1F2937),
      inkSoft: Color(0xFF334155),
      muted: Color(0xFF5B6B80),
      mutedLight: Color(0xFF64748B),
      line: Color(0xFFE2E8F0),
      lineStrong: Color(0xFFCBD5E1),
      amber: Color(0xFF5F62F0),
      amberDeep: Color(0xFF4338CA),
      amberSoft: Color(0xFFEEF0FF),
      clay: Color(0xFFD95D6E),
      claySoft: Color(0xFFFCEBED),
      jade: Color(0xFF10B981),
      jadeSoft: Color(0xFFE7F9F1),
      onAmber: Color(0xFFFFFFFF),
      onDeep: Color(0xFFF8FAFC),
      onDeepMuted: Color(0xFFDADEF5),
      onDeepSubtle: Color(0xFFAFB6DE),
      selectedTile: Color(0xFF5F62F0),
      onSelectedTile: Color(0xFFFFFFFF),
      favorite: Color(0xFFEC4899),
      pineGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFF34386B),
          Color(0xFF4A4F9E),
          Color(0xFF6366F1),
        ],
        stops: <double>[0.0, 0.55, 1.0],
      ),
      amberGradient: LinearGradient(
        colors: <Color>[
          Color(0xFF818CF8),
          Color(0xFF6366F1),
          Color(0xFFF472B6),
        ],
      ),
      glowA: Color(0xFF6366F1),
      glowB: Color(0xFFF9A8D4),
      surfaceOpacity: 1.0,
      surfaceBlur: 0,
      surfaceGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[Color(0xFFFFFFFF), Color(0xFFFAFBFE)],
      ),
      buttonGradient: null,
      shadowColor: Color(0x4094A3B8),
      shadowBlur: 32,
      shadowOffsetY: 12,
      glowShadowOpacity: 0,
      highlightOpacity: 0,
      glowOpacity: 0.35,
      cardRadius: 24,
      controlRadius: 16,
      iconStyle: AppIconStyle.rounded,
      fontFamily: 'Inter',
      fontFamilyFallback: <String>[
        'Nunito',
        'Segoe UI',
        'Roboto',
        'Noto Sans CJK SC',
        'sans-serif',
      ],
      displayFontFamily: 'Inter',
      displayFontFamilyFallback: <String>[
        'Nunito',
        'Segoe UI',
        'Roboto',
        'Noto Sans CJK SC',
        'sans-serif',
      ],
      headingWeight: FontWeight.w600,
      displayWeight: FontWeight.w700,
      displayLetterSpacing: -0.35,
      bodyLetterSpacing: 0.03,
      bodyHeight: 1.65,
      inputRadius: 16,
      cardPadding: 32,
      sectionGap: 24,
      borderAlpha: 0,
      borderlessInput: true,
      buttonShadowColor: Color(0x406366F1),
      buttonHighlightOpacity: 0,
      inputFillColor: Color(0xFFF1F5F9),
      buttonPadding: EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      inputContentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      buttonFontSize: 16,
      buttonFontWeight: FontWeight.w500,
      coverTones: <List<Color>>[
        <Color>[Color(0xFFA5B4FC), Color(0xFF6366F1)],
        <Color>[Color(0xFFF9A8D4), Color(0xFFEC4899)],
        <Color>[Color(0xFF6EE7B7), Color(0xFF10B981)],
        <Color>[Color(0xFFFCD34D), Color(0xFFF59E0B)],
        <Color>[Color(0xFFC7D2FE), Color(0xFF818CF8)],
        <Color>[Color(0xFFFBCFE8), Color(0xFFF472B6)],
      ],
    ),
  );

  static const AppThemeSpec dark = AppThemeSpec(
    id: AppThemeId.dark,
    label: '暗色',
    description: '深板岩底 · 蓝色主调 · 内发光',
    palette: AppPalette(
      id: AppThemeId.dark,
      brightness: Brightness.dark,
      pine950: Color(0xFF0B1220),
      pine900: Color(0xFF1E293B),
      pine800: Color(0xFF334155),
      pine700: Color(0xFF3B82F6),
      pine600: Color(0xFF3B82F6),
      fog: Color(0xFF0F172A),
      fogDeep: Color(0xFF131C30),
      paper: Color(0xFF1E293B),
      paperStrong: Color(0xFF334155),
      ink: Color(0xFFE2E8F0),
      inkSoft: Color(0xFFCBD5E1),
      muted: Color(0xFF94A3B8),
      mutedLight: Color(0xFF94A3B8),
      line: Color(0x14FFFFFF),
      lineStrong: Color(0xFF334155),
      amber: Color(0xFF2F6FE8),
      amberDeep: Color(0xFFF59E0B),
      amberSoft: Color(0x26F59E0B),
      clay: Color(0xFFEF4444),
      claySoft: Color(0x26EF4444),
      jade: Color(0xFF22C55E),
      jadeSoft: Color(0xFF12201C),
      onAmber: Color(0xFFFFFFFF),
      onDeep: Color(0xFFE2E8F0),
      onDeepMuted: Color(0xFFCBD5E1),
      onDeepSubtle: Color(0xFF94A3B8),
      selectedTile: Color(0xFF2F6FE8),
      onSelectedTile: Color(0xFFFFFFFF),
      favorite: Color(0xFF60A5FA),
      pineGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[Color(0xFF1E293B), Color(0xFF0F172A)],
      ),
      amberGradient: LinearGradient(
        colors: <Color>[Color(0xFF60A5FA), Color(0xFF3B82F6)],
      ),
      glowA: Color(0xFF3B82F6),
      glowB: Color(0xFF1D4ED8),
      surfaceOpacity: 0.5,
      surfaceBlur: 0,
      surfaceGradient: null,
      buttonGradient: null,
      shadowColor: Color(0x00000000),
      shadowBlur: 0,
      shadowOffsetY: 0,
      glowShadowOpacity: 0,
      highlightOpacity: 0,
      glowOpacity: 0.22,
      cardRadius: 12,
      controlRadius: 8,
      iconStyle: AppIconStyle.outlined,
      fontFamily: 'Inter',
      fontFamilyFallback: <String>[
        'Segoe UI',
        'Roboto',
        'Noto Sans CJK SC',
        'sans-serif',
      ],
      displayFontFamily: 'Inter',
      displayFontFamilyFallback: <String>[
        'Segoe UI',
        'Roboto',
        'Noto Sans CJK SC',
        'sans-serif',
      ],
      headingWeight: FontWeight.w600,
      displayWeight: FontWeight.w700,
      displayLetterSpacing: -0.45,
      bodyLetterSpacing: 0.04,
      bodyHeight: 1.6,
      inputRadius: 8,
      cardPadding: 24,
      sectionGap: 16,
      borderAlpha: 1,
      borderlessInput: false,
      buttonShadowColor: Color(0x4D3B82F6),
      buttonHighlightOpacity: 0.15,
      inputFillColor: Color(0xFF1E293B),
      buttonPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      inputContentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      buttonFontSize: 14,
      buttonFontWeight: FontWeight.w500,
      coverTones: <List<Color>>[
        <Color>[Color(0xFF3B82F6), Color(0xFF1E3A8A)],
        <Color>[Color(0xFF60A5FA), Color(0xFF1D4ED8)],
        <Color>[Color(0xFF93C5FD), Color(0xFF1E40AF)],
        <Color>[Color(0xFF38BDF8), Color(0xFF0C4A6E)],
        <Color>[Color(0xFF818CF8), Color(0xFF312E81)],
        <Color>[Color(0xFF334155), Color(0xFF0F172A)],
      ],
    ),
  );

  static const AppThemeSpec light = AppThemeSpec(
    id: AppThemeId.light,
    label: '亮色',
    description: '明亮扁平 · 清爽无衬线 · 硬朗图标',
    palette: AppPalette(
      id: AppThemeId.light,
      brightness: Brightness.light,
      pine950: Color(0xFF0B1220),
      pine900: Color(0xFF111827),
      pine800: Color(0xFF1F2937),
      pine700: Color(0xFF2563EB),
      pine600: Color(0xFF3B82F6),
      fog: Color(0xFFFFFFFF),
      fogDeep: Color(0xFFE9EDF2),
      paper: Color(0xFFF3F4F6),
      paperStrong: Color(0xFFFFFFFF),
      ink: Color(0xFF111827),
      inkSoft: Color(0xFF374151),
      muted: Color(0xFF5B6472),
      mutedLight: Color(0xFF63707E),
      line: Color(0xFFE5E7EB),
      lineStrong: Color(0xFFD1D5DB),
      amber: Color(0xFFF59E0B),
      amberDeep: Color(0xFFA64B08),
      amberSoft: Color(0xFFFEF3C7),
      clay: Color(0xFFB91C1C),
      claySoft: Color(0xFFFEE2E2),
      jade: Color(0xFF047857),
      jadeSoft: Color(0xFFD1FAE5),
      onAmber: Color(0xFF111827),
      onDeep: Color(0xFFFFFFFF),
      onDeepMuted: Color(0xFFCBD5E1),
      onDeepSubtle: Color(0xFF94A3B8),
      selectedTile: Color(0xFF1D4ED8),
      onSelectedTile: Color(0xFFFFFFFF),
      favorite: Color(0xFFE11D48),
      pineGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[Color(0xFF111827), Color(0xFF111827)],
      ),
      amberGradient: LinearGradient(
        colors: <Color>[Color(0xFF3B82F6), Color(0xFF10B981)],
      ),
      glowA: Color(0xFF3B82F6),
      glowB: Color(0xFF10B981),
      surfaceOpacity: 1.0,
      surfaceBlur: 0,
      surfaceGradient: null,
      buttonGradient: null,
      shadowColor: Color(0x00000000),
      shadowBlur: 0,
      shadowOffsetY: 0,
      glowShadowOpacity: 0,
      highlightOpacity: 0,
      glowOpacity: 0,
      cardRadius: 14,
      controlRadius: 10,
      iconStyle: AppIconStyle.sharp,
      fontFamily: 'sans-serif',
      fontFamilyFallback: <String>[
        'Roboto',
        'Arial',
        'Helvetica Neue',
        'sans-serif',
      ],
      displayFontFamily: 'sans-serif',
      displayFontFamilyFallback: <String>['Roboto', 'Arial', 'Helvetica Neue', 'sans-serif'],
      headingWeight: FontWeight.w700,
      displayWeight: FontWeight.w700,
      displayLetterSpacing: -0.05,
      bodyLetterSpacing: 0.05,
      bodyHeight: 1.38,
      inputRadius: 12,
      cardPadding: 28,
      sectionGap: 14,
      borderAlpha: 1,
      borderlessInput: false,
      buttonShadowColor: Color(0x00000000),
      buttonHighlightOpacity: 0,
      inputFillColor: Color(0xFFFFFFFF),
      buttonPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      inputContentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      buttonFontSize: 14,
      buttonFontWeight: FontWeight.w700,
      coverTones: <List<Color>>[
        <Color>[Color(0xFF3B82F6), Color(0xFF1D4ED8)],
        <Color>[Color(0xFF10B981), Color(0xFF047857)],
        <Color>[Color(0xFFF59E0B), Color(0xFFB45309)],
        <Color>[Color(0xFF6366F1), Color(0xFF3730A3)],
        <Color>[Color(0xFFEC4899), Color(0xFF9D174D)],
        <Color>[Color(0xFF0EA5E9), Color(0xFF0369A1)],
      ],
    ),
  );

  static const List<AppThemeSpec> all = <AppThemeSpec>[
    aurora,
    liquidGlass,
    warm,
    softBreeze,
    dark,
    light,
  ];

  static const AppThemeSpec defaultTheme = liquidGlass;

  static final Map<String, AppThemeSpec> _hueCache = <String, AppThemeSpec>{};

  static AppThemeSpec of(AppThemeId id, {AppHueId hue = AppHueId.theme}) {
    final base = _baseOf(id);
    if (hue == AppHueId.theme) return base;
    final key = '${id.storageValue}:${hue.storageValue}';
    return _hueCache.putIfAbsent(
      key,
      () => AppThemeSpec(
        id: base.id,
        label: base.label,
        description: base.description,
        palette: _applyHue(base.palette, AppHues.of(hue)),
      ),
    );
  }

  static AppThemeSpec _baseOf(AppThemeId id) {
    switch (id) {
      case AppThemeId.aurora:
        return aurora;
      case AppThemeId.liquidGlass:
        return liquidGlass;
      case AppThemeId.warm:
        return warm;
      case AppThemeId.softBreeze:
        return softBreeze;
      case AppThemeId.dark:
        return dark;
      case AppThemeId.light:
        return light;
    }
  }
}

extension AppThemeContext on BuildContext {
  AppPalette get appColors =>
      Theme.of(this).extension<AppPalette>() ?? AppThemes.defaultTheme.palette;

  AppIcons get appIcons => AppIcons(appColors.iconStyle);
}

Color readableOnColor(Color background) {
  return ThemeData.estimateBrightnessForColor(background) == Brightness.dark
      ? Colors.white
      : const Color(0xFF101614);
}

/// Style for a solid-colour action (for example destructive buttons) that
/// opts out of the theme's gradient button fill.
ButtonStyle solidFilledButtonStyle({
  required Color background,
  required Color foreground,
}) {
  return FilledButton.styleFrom(
    backgroundColor: background,
    foregroundColor: foreground,
  ).copyWith(
    backgroundBuilder:
        (BuildContext context, Set<WidgetState> states, Widget? child) =>
            child ?? const SizedBox.shrink(),
  );
}

TextTheme _buildTextTheme(AppPalette p, Brightness brightness) {
  final typography = Typography.material2021(platform: defaultTargetPlatform);
  final base =
      (brightness == Brightness.dark ? typography.white : typography.black)
          .apply(
            fontFamily: p.fontFamily,
            fontFamilyFallback: p.fontFamilyFallback,
            bodyColor: p.ink,
            displayColor: p.ink,
          );
  TextStyle? styled(
    TextStyle? style, {
    FontWeight? weight,
    double? letterSpacing,
    double? height,
  }) {
    if (style == null) return null;
    return style.copyWith(
      fontWeight: weight ?? style.fontWeight,
      letterSpacing: letterSpacing ?? style.letterSpacing,
      height: height ?? style.height,
    );
  }

  TextStyle? withDisplayFont(TextStyle? style) => style?.copyWith(
    fontFamily: p.displayFontFamily,
    fontFamilyFallback: p.displayFontFamilyFallback,
  );
  TextStyle? display(TextStyle? style) => styled(
    withDisplayFont(style),
    weight: p.displayWeight,
    letterSpacing: p.displayLetterSpacing,
    height: 1.2,
  );
  TextStyle? heading(TextStyle? style) => styled(
    withDisplayFont(style),
    weight: p.headingWeight,
    letterSpacing: p.displayLetterSpacing,
    height: 1.3,
  );
  TextStyle? body(TextStyle? style) => styled(
    style,
    letterSpacing: p.bodyLetterSpacing,
    height: p.bodyHeight,
  );

  return base.copyWith(
    displayLarge: display(base.displayLarge),
    displayMedium: display(base.displayMedium),
    displaySmall: display(base.displaySmall),
    headlineLarge: heading(base.headlineLarge),
    headlineMedium: heading(base.headlineMedium),
    headlineSmall: heading(base.headlineSmall),
    titleLarge: heading(base.titleLarge),
    titleMedium: body(base.titleMedium),
    titleSmall: body(base.titleSmall),
    bodyLarge: body(base.bodyLarge),
    bodyMedium: body(base.bodyMedium),
    bodySmall: body(base.bodySmall),
    labelLarge: body(base.labelLarge),
    labelMedium: body(base.labelMedium),
    labelSmall: body(base.labelSmall),
  );
}

ThemeData buildAppTheme(AppThemeSpec spec) {
  final p = spec.palette;
  final glass = p.isLiquidGlass;
  final flat = p.isFlat;
  final controlRadius = p.controlRadius;
  final inputRadius = p.inputRadius;
  final cardRadius = p.cardRadius;
  final soft = p.borderlessInput;
  final darkRefined =
      spec.brightness == Brightness.dark &&
      p.surfaceOpacity <= 0.6 &&
      !glass;
  final controlHeight = flat ? 48.0 : 44.0;
  final glassInputFill = Colors.white.withValues(alpha: 0.36);
  final glassControlFill = Colors.white.withValues(alpha: 0.42);
  final glassBorder = Colors.white.withValues(alpha: 0.80);
  final base = ColorScheme.fromSeed(
    seedColor: p.pine700,
    brightness: spec.brightness,
  );
  final scheme = base.copyWith(
    primary: p.pine700,
    onPrimary: readableOnColor(p.pine700),
    primaryContainer: p.jadeSoft,
    onPrimaryContainer: p.ink,
    secondary: p.amber,
    onSecondary: p.onAmber,
    secondaryContainer: p.amberSoft,
    onSecondaryContainer: p.amberDeep,
    tertiary: p.jade,
    onTertiary: readableOnColor(p.jade),
    surface: p.paper,
    onSurface: p.ink,
    surfaceContainerLowest: p.paperStrong,
    surfaceContainerLow: p.paper,
    surfaceContainer: p.fog,
    surfaceContainerHigh: p.fogDeep,
    surfaceContainerHighest: p.fogDeep,
    error: p.clay,
    onError: readableOnColor(p.clay),
    errorContainer: p.claySoft,
    onErrorContainer: p.clay,
    outline: p.lineStrong,
    outlineVariant: p.line,
  );

  final roundedInput = OutlineInputBorder(
    borderRadius: BorderRadius.circular(inputRadius),
    borderSide: BorderSide(
      color: soft
          ? Colors.transparent
          : (glass ? glassBorder : p.lineStrong),
      width: glass ? 1.2 : 1,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: spec.brightness,
    colorScheme: scheme,
    fontFamily: p.fontFamily,
    fontFamilyFallback: p.fontFamilyFallback,
    textTheme: _buildTextTheme(p, spec.brightness),
    scaffoldBackgroundColor: p.glowOpacity > 0 ? Colors.transparent : p.fog,
    visualDensity: VisualDensity.standard,
    extensions: <ThemeExtension<dynamic>>[p],
    iconTheme: IconThemeData(color: p.inkSoft),
    cardTheme: CardThemeData(
      color: p.surfaceFill,
      elevation: p.shadowBlur > 0
          ? (glass ? 0 : (p.glowOpacity > 0.8 ? 4 : 2))
          : 0,
      shadowColor: p.shadowColor,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(
          color: glass ? Colors.white.withValues(alpha: 0.86) : p.surfaceBorder,
          width: glass ? 1.2 : 1,
        ),
      ),
    ),
    splashFactory: flat ? NoSplash.splashFactory : InkRipple.splashFactory,
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: glass ? glassInputFill : p.inputFillColor,
      isDense: true,
      contentPadding: p.inputContentPadding,
      hintStyle: TextStyle(
        color: soft ? p.muted : (glass ? p.muted : p.mutedLight),
        fontSize: soft ? 14 : 13,
      ),
      labelStyle: TextStyle(color: p.muted, fontSize: 13),
      helperStyle: TextStyle(color: p.muted, fontSize: 11.5),
      errorStyle: TextStyle(color: p.clay, fontSize: 11.5),
      border: roundedInput,
      enabledBorder: roundedInput,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(inputRadius),
        borderSide: soft
            ? BorderSide(
                color: p.amber.withValues(alpha: 0.2),
                width: 4,
              )
            : BorderSide(
                color: darkRefined
                    ? p.pine700
                    : (glass
                        ? Colors.white.withValues(alpha: 0.96)
                        : p.pine600),
                width: darkRefined ? 2 : (glass ? 1.6 : 1.5),
              ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(inputRadius),
        borderSide: BorderSide(color: p.clay),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(inputRadius),
        borderSide: BorderSide(color: p.clay, width: 1.5),
      ),
      disabledBorder: roundedInput.copyWith(
        borderSide: BorderSide(
          color: soft ? Colors.transparent : p.line,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            backgroundColor: p.amber,
            foregroundColor: p.onAmber,
            disabledBackgroundColor: glass
                ? Colors.white.withValues(alpha: 0.32)
                : p.line,
            disabledForegroundColor: p.mutedLight,
            minimumSize: Size(controlHeight, controlHeight),
            elevation: glass ? 4 : (p.buttonShadowColor.a > 0 ? 6 : 0),
            shadowColor: glass
                ? p.amber.withValues(alpha: 0.34)
                : p.buttonShadowColor,
            padding: p.buttonPadding,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(glass ? 999 : controlRadius),
            ),
            textStyle: TextStyle(
              fontWeight: p.buttonFontWeight,
              fontSize: p.buttonFontSize,
            ),
          ).copyWith(
            elevation: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) return 0.0;
              if (p.buttonShadowColor.a > 0) {
                if (p.brightness == Brightness.dark) {
                  if (states.contains(WidgetState.hovered) &&
                      !states.contains(WidgetState.pressed)) {
                    return 4.0;
                  }
                  return 0.0;
                }
                if (states.contains(WidgetState.pressed)) return 2.0;
                if (states.contains(WidgetState.hovered)) return 8.0;
                return 4.0;
              }
              return glass ? 4.0 : 0.0;
            }),
            shadowColor: WidgetStateProperty.resolveWith((states) {
              if (p.buttonShadowColor.a > 0) {
                if (p.brightness == Brightness.dark) {
                  return states.contains(WidgetState.hovered)
                      ? p.buttonShadowColor
                      : Colors.transparent;
                }
                return states.contains(WidgetState.hovered)
                    ? p.amber.withValues(alpha: 0.35)
                    : p.buttonShadowColor;
              }
              return glass
                  ? p.amber.withValues(alpha: 0.34)
                  : Colors.transparent;
            }),
            backgroundBuilder:
                p.buttonGradient == null && p.buttonHighlightOpacity <= 0
                ? null
                : (context, states, child) {
                    if (states.contains(WidgetState.disabled)) {
                      return child ?? const SizedBox.shrink();
                    }
                    final radius = BorderRadius.circular(
                      glass ? 999 : controlRadius,
                    );
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: p.buttonGradient,
                        color: p.buttonGradient == null ? p.amber : null,
                        borderRadius: radius,
                        border: glass
                            ? Border.all(
                                color: Colors.white.withValues(alpha: 0.42),
                              )
                            : null,
                        boxShadow: glass
                            ? <BoxShadow>[
                                BoxShadow(
                                  color: p.glowA.withValues(alpha: 0.26),
                                  blurRadius: 16,
                                  offset: const Offset(0, 6),
                                ),
                              ]
                            : null,
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          gradient: p.buttonHighlightOpacity > 0
                              ? LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: <Color>[
                                    Colors.white.withValues(
                                      alpha: p.buttonHighlightOpacity,
                                    ),
                                    Colors.transparent,
                                  ],
                                  stops: const <double>[0.0, 0.22],
                                )
                              : null,
                        ),
                        child: child,
                      ),
                    );
                  },
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: glass ? p.ink : p.inkSoft,
        backgroundColor: glass ? glassControlFill : Colors.transparent,
        side: BorderSide(
          color: glass ? glassBorder : p.lineStrong,
          width: glass ? 1.2 : 1,
        ),
        minimumSize: Size(controlHeight, controlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(glass ? 999 : controlRadius),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.pine700,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(controlRadius),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: p.inkSoft,
        highlightColor: p.pine700.withValues(alpha: 0.08),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: glass
          ? Colors.white.withValues(alpha: 0.30)
          : p.paperStrong,
      selectedColor: p.selectedTile,
      disabledColor: p.fogDeep,
      side: BorderSide(
        color: glass ? glassBorder : p.line,
        width: glass ? 1.2 : 1,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      labelStyle: TextStyle(
        fontSize: 13,
        color: p.inkSoft,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: TextStyle(
        fontSize: 13,
        color: p.onSelectedTile,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      showCheckmark: false,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: p.amber,
      inactiveTrackColor: p.line,
      thumbColor: p.amber,
      overlayColor: p.amber.withValues(alpha: 0.18),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? p.pine700
            : Colors.transparent,
      ),
      checkColor: WidgetStateProperty.all(readableOnColor(p.pine700)),
      side: BorderSide(color: p.lineStrong, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.pine900,
      contentTextStyle: TextStyle(color: p.onDeep, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: glass ? const Color(0xF2F7FBFF) : p.paper,
      surfaceTintColor: Colors.transparent,
      elevation: flat ? 0 : (glass ? 12 : (p.glowOpacity > 0.8 ? 8 : 5)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          flat ? 16 : math.max(16, p.cardRadius * 0.8),
        ),
        side: glass
            ? BorderSide(
                color: Colors.white.withValues(alpha: 0.82),
                width: 1.2,
              )
            : BorderSide.none,
      ),
      titleTextStyle: TextStyle(
        color: p.ink,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: TextStyle(color: p.inkSoft, fontSize: 14, height: 1.5),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: glass ? const Color(0xE8F2F8FF) : p.paper,
      surfaceTintColor: Colors.transparent,
      elevation: flat ? 0 : 16,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 60,
      labelPadding: const EdgeInsets.only(top: 2),
      backgroundColor: glass
          ? Colors.white.withValues(alpha: 0.48)
          : p.surfaceFill,
      surfaceTintColor: Colors.transparent,
      elevation: flat ? 0 : 3,
      indicatorColor: flat ? p.amber : p.amberSoft,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: flat
              ? (states.contains(WidgetState.selected) ? p.ink : p.muted)
              : (states.contains(WidgetState.selected) ? p.pine700 : p.muted),
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: flat
              ? (states.contains(WidgetState.selected) ? p.onAmber : p.muted)
              : (states.contains(WidgetState.selected) ? p.pine700 : p.muted),
          size: 23,
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: glass ? const Color(0xF2F7FBFF) : p.paperStrong,
      surfaceTintColor: Colors.transparent,
      elevation: flat ? 0 : 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: glass
            ? BorderSide(
                color: Colors.white.withValues(alpha: 0.82),
                width: 1.2,
              )
            : BorderSide.none,
      ),
      textStyle: TextStyle(color: p.inkSoft, fontSize: 14),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: p.pine950.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: TextStyle(color: p.onDeep, fontSize: 12),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.amber,
      linearTrackColor: p.line,
      circularTrackColor: p.line,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(p.lineStrong),
      radius: const Radius.circular(8),
      thickness: WidgetStateProperty.all(6),
    ),
  );
}

/// Display style for titles. A null [color] inherits the ambient text colour,
/// which keeps headings legible across light and dark presets. Typography
/// (family, weight and tracking) comes from the active theme preset.
TextStyle pinDisplayStyle(
  BuildContext context, {
  double size = 22,
  FontWeight? weight,
  Color? color,
}) {
  final colors = context.appColors;
  return TextStyle(
    fontFamily: colors.displayFontFamily,
    fontFamilyFallback: colors.displayFontFamilyFallback,
    fontSize: size,
    fontWeight:
        weight ?? (size >= 30 ? colors.displayWeight : colors.headingWeight),
    color: color,
    letterSpacing: colors.displayLetterSpacing,
    height: 1.18,
  );
}
