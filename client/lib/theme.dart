import 'package:flutter/material.dart';

class AppColors {
  const AppColors._();

  static const Color pine950 = Color(0xFF0A2321);
  static const Color pine900 = Color(0xFF0E2B28);
  static const Color pine800 = Color(0xFF143C37);
  static const Color pine700 = Color(0xFF1D514B);
  static const Color pine600 = Color(0xFF28675F);

  static const Color fog = Color(0xFFEEF1EB);
  static const Color fogDeep = Color(0xFFE3E9E1);
  static const Color paper = Color(0xFFFAFBF7);
  static const Color paperStrong = Color(0xFFFFFFFF);

  static const Color ink = Color(0xFF17231F);
  static const Color inkSoft = Color(0xFF33443E);
  static const Color muted = Color(0xFF56655E);
  static const Color mutedLight = Color(0xFF66756E);
  static const Color line = Color(0xFFD7DFD7);
  static const Color lineStrong = Color(0xFFC2CEC4);

  static const Color amber = Color(0xFFE7A83E);
  static const Color amberDeep = Color(0xFFA56210);
  static const Color amberSoft = Color(0xFFF7E6C5);
  static const Color clay = Color(0xFFB04630);
  static const Color claySoft = Color(0xFFF7E2DC);
  static const Color jade = Color(0xFF336E65);
  static const Color jadeSoft = Color(0xFFDCECE7);

  static const LinearGradient pineGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[pine800, pine900, pine950],
  );

  static const LinearGradient amberGradient = LinearGradient(
    colors: <Color>[Color(0xFFECB24E), Color(0xFFD8932B)],
  );
}

ThemeData buildAppTheme() {
  final base = ColorScheme.fromSeed(
    seedColor: AppColors.pine700,
    brightness: Brightness.light,
  );
  final scheme = base.copyWith(
    primary: AppColors.pine700,
    onPrimary: Colors.white,
    primaryContainer: AppColors.jadeSoft,
    onPrimaryContainer: AppColors.pine900,
    secondary: AppColors.amber,
    onSecondary: AppColors.ink,
    secondaryContainer: AppColors.amberSoft,
    onSecondaryContainer: AppColors.amberDeep,
    tertiary: AppColors.jade,
    onTertiary: Colors.white,
    surface: AppColors.paper,
    onSurface: AppColors.ink,
    surfaceContainerLowest: AppColors.paperStrong,
    surfaceContainerLow: AppColors.paper,
    surfaceContainer: AppColors.fog,
    surfaceContainerHigh: AppColors.fogDeep,
    surfaceContainerHighest: AppColors.fogDeep,
    error: AppColors.clay,
    onError: Colors.white,
    errorContainer: AppColors.claySoft,
    onErrorContainer: AppColors.clay,
    outline: AppColors.lineStrong,
    outlineVariant: AppColors.line,
  );

  final roundedInput = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: AppColors.lineStrong),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.fog,
    visualDensity: VisualDensity.standard,
    splashFactory: InkRipple.splashFactory,
    cardTheme: CardThemeData(
      color: AppColors.paper,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.line),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.line,
      thickness: 1,
      space: 1,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.paperStrong,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      hintStyle: const TextStyle(color: AppColors.mutedLight, fontSize: 13),
      labelStyle: const TextStyle(color: AppColors.muted, fontSize: 13),
      helperStyle: const TextStyle(color: AppColors.muted, fontSize: 11.5),
      errorStyle: const TextStyle(color: AppColors.clay, fontSize: 11.5),
      border: roundedInput,
      enabledBorder: roundedInput,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.pine600, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.clay),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.clay, width: 1.5),
      ),
      disabledBorder: roundedInput.copyWith(
        borderSide: const BorderSide(color: AppColors.line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.amber,
        foregroundColor: AppColors.ink,
        disabledBackgroundColor: AppColors.line,
        disabledForegroundColor: AppColors.mutedLight,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.inkSoft,
        side: const BorderSide(color: AppColors.lineStrong),
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.pine700,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: AppColors.inkSoft,
        highlightColor: AppColors.pine700.withValues(alpha: 0.08),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.paperStrong,
      selectedColor: AppColors.pine700,
      disabledColor: AppColors.fogDeep,
      side: const BorderSide(color: AppColors.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      labelStyle: const TextStyle(
        fontSize: 13,
        color: AppColors.inkSoft,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: const TextStyle(
        fontSize: 13,
        color: Colors.white,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      showCheckmark: false,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: AppColors.amber,
      inactiveTrackColor: AppColors.line,
      thumbColor: AppColors.amber,
      overlayColor: AppColors.amber.withValues(alpha: 0.18),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.pine900,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titleTextStyle: const TextStyle(
        color: AppColors.ink,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: const TextStyle(
        color: AppColors.inkSoft,
        fontSize: 14,
        height: 1.5,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.paperStrong,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.amberSoft,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected)
              ? AppColors.pine800
              : AppColors.muted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? AppColors.pine800
              : AppColors.muted,
          size: 23,
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.paperStrong,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: const TextStyle(color: AppColors.inkSoft, fontSize: 14),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: AppColors.pine950.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 12),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.amber,
      linearTrackColor: AppColors.line,
      circularTrackColor: AppColors.line,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(AppColors.lineStrong),
      radius: const Radius.circular(8),
      thickness: WidgetStateProperty.all(6),
    ),
  );
}

TextStyle pinDisplayStyle({
  double size = 22,
  FontWeight weight = FontWeight.w800,
  Color color = AppColors.ink,
}) {
  return TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color,
    letterSpacing: -0.2,
    height: 1.2,
  );
}
