import 'package:flutter/material.dart';

/// Built-in appearance presets offered by the client.
enum AppThemeId {
  aurora('aurora'),
  liquidGlass('liquid-glass'),
  orange('orange'),
  dark('dark'),
  light('light');

  const AppThemeId(this.storageValue);

  final String storageValue;

  static AppThemeId fromStorage(String? value) {
    for (final id in AppThemeId.values) {
      if (id.storageValue == value) return id;
    }
    return AppThemes.defaultTheme.id;
  }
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

  bool get isLiquidGlass => id == AppThemeId.liquidGlass;

  /// The flat presets favour solid colour blocks, zero elevation and larger
  /// touch targets; surfaces skip shadows and atmospheric glow layers.
  bool get isFlat => id == AppThemeId.light || id == AppThemeId.dark;

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t) ?? b;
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
    );
  }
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
    description: '午夜极光与霓虹流光',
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
    description: '通透玻璃与冰蓝折光',
    palette: AppPalette(
      id: AppThemeId.liquidGlass,
      brightness: Brightness.light,
      pine950: Color(0xFF0B1220),
      pine900: Color(0xFF12213A),
      pine800: Color(0xFF17345A),
      pine700: Color(0xFF0066CC),
      pine600: Color(0xFF1F86E8),
      fog: Color(0xFFE9F1FF),
      fogDeep: Color(0xFFDCE9FD),
      paper: Color(0xDCFFFFFF),
      paperStrong: Color(0xF2FFFFFF),
      ink: Color(0xFF0B1220),
      inkSoft: Color(0xFF253247),
      muted: Color(0xFF48566B),
      mutedLight: Color(0xFF5E6E85),
      line: Color(0xFFD5E1F2),
      lineStrong: Color(0xFFBCCDE6),
      amber: Color(0xFF7C3AED),
      amberDeep: Color(0xFF5B21B6),
      amberSoft: Color(0xFFEDE5FF),
      clay: Color(0xFFB3303F),
      claySoft: Color(0xFFFBE1E4),
      jade: Color(0xFF0A7466),
      jadeSoft: Color(0xFFD8F3EE),
      onAmber: Color(0xFFFFFFFF),
      onDeep: Color(0xFFF4F7FF),
      onDeepMuted: Color(0xFFCBD9F5),
      onDeepSubtle: Color(0xFF9AB2DC),
      selectedTile: Color(0xFF17408A),
      onSelectedTile: Color(0xFFFFFFFF),
      favorite: Color(0xFFE0447A),
      pineGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFF0A2A5E),
          Color(0xFF16409E),
          Color(0xFF4C2BA8),
          Color(0xFF7C3AED),
        ],
        stops: <double>[0.0, 0.32, 0.68, 1.0],
      ),
      amberGradient: LinearGradient(
        colors: <Color>[
          Color(0xFF00C2FF),
          Color(0xFF0071E3),
          Color(0xFF7C3AED),
        ],
      ),
      glowA: Color(0xFF0071E3),
      glowB: Color(0xFF7C3AED),
      coverTones: <List<Color>>[
        <Color>[Color(0xFF2F7BD9), Color(0xFF0E2C63)],
        <Color>[Color(0xFF6C5CE7), Color(0xFF241C55)],
        <Color>[Color(0xFF0FA6C9), Color(0xFF083D5E)],
        <Color>[Color(0xFF8E6BE8), Color(0xFF3A1E63)],
        <Color>[Color(0xFF3D8BF2), Color(0xFF12366B)],
        <Color>[Color(0xFF4BB8E8), Color(0xFF164A72)],
      ],
    ),
  );

  static const AppThemeSpec orange = AppThemeSpec(
    id: AppThemeId.orange,
    label: '橙色',
    description: '暖阳琥珀与复古唱片',
    palette: AppPalette(
      id: AppThemeId.orange,
      brightness: Brightness.light,
      pine950: Color(0xFF1F1008),
      pine900: Color(0xFF2D170C),
      pine800: Color(0xFF492611),
      pine700: Color(0xFFAD4510),
      pine600: Color(0xFFD16428),
      fog: Color(0xFFFBF3EA),
      fogDeep: Color(0xFFF4E6D7),
      paper: Color(0xFFFFFBF5),
      paperStrong: Color(0xFFFFFFFF),
      ink: Color(0xFF2B1A11),
      inkSoft: Color(0xFF4A3324),
      muted: Color(0xFF6E5646),
      mutedLight: Color(0xFF806755),
      line: Color(0xFFEAD9C9),
      lineStrong: Color(0xFFD8BFA9),
      amber: Color(0xFFF2A33A),
      amberDeep: Color(0xFF8A3E0C),
      amberSoft: Color(0xFFFBE3C4),
      clay: Color(0xFFB63B2E),
      claySoft: Color(0xFFF8E2DC),
      jade: Color(0xFF2A735B),
      jadeSoft: Color(0xFFDCEFE7),
      onAmber: Color(0xFF251203),
      onDeep: Color(0xFFFFF8F0),
      onDeepMuted: Color(0xFFEACFBA),
      onDeepSubtle: Color(0xFFB99478),
      selectedTile: Color(0xFF6E3416),
      onSelectedTile: Color(0xFFFFFFFF),
      favorite: Color(0xFFD9573F),
      pineGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFF28130A),
          Color(0xFF3D1D0D),
          Color(0xFF5B2C13),
        ],
      ),
      amberGradient: LinearGradient(
        colors: <Color>[Color(0xFFFFC56A), Color(0xFFF08A2E)],
      ),
      glowA: Color(0xFFFFB357),
      glowB: Color(0xFFFF8A5B),
      coverTones: <List<Color>>[
        <Color>[Color(0xFFC76A2B), Color(0xFF5A2715)],
        <Color>[Color(0xFFE0A04A), Color(0xFF7A4A1C)],
        <Color>[Color(0xFFB34C2E), Color(0xFF4D1E16)],
        <Color>[Color(0xFF8B5A3C), Color(0xFF392117)],
        <Color>[Color(0xFFD98C52), Color(0xFF6E3B22)],
        <Color>[Color(0xFFA65C42), Color(0xFF42201A)],
      ],
    ),
  );

  static const AppThemeSpec dark = AppThemeSpec(
    id: AppThemeId.dark,
    label: '暗色',
    description: '深灰扁平与触控优先',
    palette: AppPalette(
      id: AppThemeId.dark,
      brightness: Brightness.dark,
      pine950: Color(0xFF0B0C10),
      pine900: Color(0xFF111827),
      pine800: Color(0xFF1B1E25),
      pine700: Color(0xFF60A5FA),
      pine600: Color(0xFF93C5FD),
      fog: Color(0xFF0B0C10),
      fogDeep: Color(0xFF101217),
      paper: Color(0xFF14161B),
      paperStrong: Color(0xFF1B1E25),
      ink: Color(0xFFF4F5F7),
      inkSoft: Color(0xFFD2D8E1),
      muted: Color(0xFF9AA3B2),
      mutedLight: Color(0xFF818C9B),
      line: Color(0xFF2A2D35),
      lineStrong: Color(0xFF3A3E48),
      amber: Color(0xFFF59E0B),
      amberDeep: Color(0xFFFCD34D),
      amberSoft: Color(0xFF3A2B12),
      clay: Color(0xFFF87171),
      claySoft: Color(0xFF3B1A1D),
      jade: Color(0xFF34D399),
      jadeSoft: Color(0xFF0E2E24),
      onAmber: Color(0xFF111827),
      onDeep: Color(0xFFF4F5F7),
      onDeepMuted: Color(0xFFCBD5E1),
      onDeepSubtle: Color(0xFF94A3B8),
      selectedTile: Color(0xFF1D4ED8),
      onSelectedTile: Color(0xFFFFFFFF),
      favorite: Color(0xFFFB7185),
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

  static const AppThemeSpec light = AppThemeSpec(
    id: AppThemeId.light,
    label: '亮色',
    description: '明亮扁平与触控优先',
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
    orange,
    dark,
    light,
  ];

  static const AppThemeSpec defaultTheme = aurora;

  static AppThemeSpec of(AppThemeId id) {
    switch (id) {
      case AppThemeId.aurora:
        return aurora;
      case AppThemeId.liquidGlass:
        return liquidGlass;
      case AppThemeId.orange:
        return orange;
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
}

Color readableOnColor(Color background) {
  return ThemeData.estimateBrightnessForColor(background) == Brightness.dark
      ? Colors.white
      : const Color(0xFF101614);
}

ThemeData buildAppTheme(AppThemeSpec spec) {
  final p = spec.palette;
  final glass = p.isLiquidGlass;
  final flat = p.isFlat;
  final controlRadius = glass ? 16.0 : 12.0;
  final inputRadius = glass ? 14.0 : (flat ? 12.0 : 10.0);
  final cardRadius = glass ? 20.0 : (flat ? 14.0 : 16.0);
  final controlHeight = flat ? 48.0 : 44.0;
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
    borderSide: BorderSide(color: p.lineStrong),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: spec.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: glass ? Colors.transparent : p.fog,
    visualDensity: VisualDensity.standard,
    extensions: <ThemeExtension<dynamic>>[p],
    cardTheme: CardThemeData(
      color: p.paper,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(
          color: glass ? Colors.white.withValues(alpha: 0.85) : p.line,
        ),
      ),
    ),
    splashFactory: flat ? NoSplash.splashFactory : InkRipple.splashFactory,
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.paperStrong,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      hintStyle: TextStyle(color: p.mutedLight, fontSize: 13),
      labelStyle: TextStyle(color: p.muted, fontSize: 13),
      helperStyle: TextStyle(color: p.muted, fontSize: 11.5),
      errorStyle: TextStyle(color: p.clay, fontSize: 11.5),
      border: roundedInput,
      enabledBorder: roundedInput,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(inputRadius),
        borderSide: BorderSide(color: p.pine600, width: 1.5),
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
        borderSide: BorderSide(color: p.line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.amber,
        foregroundColor: p.onAmber,
        disabledBackgroundColor: p.line,
        disabledForegroundColor: p.mutedLight,
        minimumSize: Size(controlHeight, controlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(controlRadius),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.inkSoft,
        side: BorderSide(color: p.lineStrong),
        minimumSize: Size(controlHeight, controlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(controlRadius),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.pine700,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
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
      backgroundColor: p.paperStrong,
      selectedColor: p.selectedTile,
      disabledColor: p.fogDeep,
      side: BorderSide(color: p.line),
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
      backgroundColor: glass ? p.paperStrong : p.paper,
      surfaceTintColor: Colors.transparent,
      elevation: flat ? 0 : 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(flat ? 16 : 20),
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
      backgroundColor: p.paper,
      surfaceTintColor: Colors.transparent,
      elevation: flat ? 0 : 16,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 60,
      labelPadding: const EdgeInsets.only(top: 2),
      backgroundColor: p.paperStrong,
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
      color: p.paperStrong,
      surfaceTintColor: Colors.transparent,
      elevation: flat ? 0 : 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
/// which keeps headings legible across light and dark presets.
TextStyle pinDisplayStyle({
  double size = 22,
  FontWeight weight = FontWeight.w800,
  Color? color,
}) {
  return TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color,
    letterSpacing: -0.35,
    height: 1.18,
  );
}
