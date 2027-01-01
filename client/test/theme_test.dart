import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

double _channel(double value) {
  return value <= 0.03928
      ? value / 12.92
      : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
}

double _contrast(Color a, Color b) {
  final la =
      0.2126 * _channel(a.r) + 0.7152 * _channel(a.g) + 0.0722 * _channel(a.b);
  final lb =
      0.2126 * _channel(b.r) + 0.7152 * _channel(b.g) + 0.0722 * _channel(b.b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('built-in themes expose the five required labels and brightness', () {
    expect(
      AppThemes.all.map((spec) => spec.label).toList(growable: false),
      <String>['极光', '液态玻璃', '暖阳', '柔风', '暗色', '亮色'],
    );
    expect(
      AppThemes.all.map((spec) => spec.id).toList(growable: false),
      <AppThemeId>[
        AppThemeId.aurora,
        AppThemeId.liquidGlass,
        AppThemeId.warm,
        AppThemeId.softBreeze,
        AppThemeId.dark,
        AppThemeId.light,
      ],
    );
    expect(AppThemes.aurora.brightness, Brightness.dark);
    expect(AppThemes.liquidGlass.brightness, Brightness.light);
    expect(AppThemes.warm.brightness, Brightness.light);
    expect(AppThemes.softBreeze.brightness, Brightness.light);
    expect(AppThemes.dark.brightness, Brightness.dark);
    expect(AppThemes.light.brightness, Brightness.light);
    expect(AppThemes.defaultTheme.id, AppThemeId.liquidGlass);
  });

  test('theme storage values parse safely and fall back to liquid glass', () {
    expect(AppThemeId.fromStorage('aurora'), AppThemeId.aurora);
    expect(AppThemeId.fromStorage('liquid-glass'), AppThemeId.liquidGlass);
    expect(AppThemeId.fromStorage('warm'), AppThemeId.warm);
    expect(AppThemeId.fromStorage('soft-breeze'), AppThemeId.softBreeze);
    expect(AppThemeId.fromStorage('orange'), AppThemeId.warm);
    expect(AppThemeId.fromStorage('dark'), AppThemeId.dark);
    expect(AppThemeId.fromStorage('light'), AppThemeId.light);
    expect(AppThemeId.fromStorage(null), AppThemeId.liquidGlass);
    expect(AppThemeId.fromStorage(''), AppThemeId.liquidGlass);
    expect(AppThemeId.fromStorage('blue'), AppThemeId.liquidGlass);
    expect(AppThemeId.fromStorage('unknown-theme'), AppThemeId.liquidGlass);
  });

  test('hue options expose the expected labels and parse safely', () {
    expect(
      AppHues.all.map((spec) => spec.label).toList(growable: false),
      <String>['跟随主题', '蓝色', '青色', '绿色', '橙色', '粉色', '紫色', '红色'],
    );
    expect(
      AppHues.all.map((spec) => spec.id).toList(growable: false),
      <AppHueId>[
        AppHueId.theme,
        AppHueId.blue,
        AppHueId.cyan,
        AppHueId.green,
        AppHueId.orange,
        AppHueId.pink,
        AppHueId.purple,
        AppHueId.red,
      ],
    );
    expect(AppHues.all.first.followsTheme, isTrue);
    expect(AppHues.all.skip(1).every((spec) => !spec.followsTheme), isTrue);
    expect(AppHueId.fromStorage('blue'), AppHueId.blue);
    expect(AppHueId.fromStorage('pink'), AppHueId.pink);
    expect(AppHueId.fromStorage(null), AppHueId.theme);
    expect(AppHueId.fromStorage('unknown-hue'), AppHueId.theme);
    expect(
      AppThemes.of(AppThemeId.aurora, hue: AppHueId.theme).palette,
      same(AppThemes.aurora.palette),
    );
  });

  test('every palette is readable and builds matching ThemeData', () {
    for (final spec in AppThemes.all) {
      final p = spec.palette;
      final paper = Color.alphaBlend(p.paper, p.fog);
      expect(
        _contrast(p.ink, paper),
        greaterThanOrEqualTo(7.0),
        reason: '${spec.label} primary text contrast',
      );
      expect(
        _contrast(p.muted, paper),
        greaterThanOrEqualTo(4.5),
        reason: '${spec.label} muted text contrast',
      );
      expect(
        _contrast(p.mutedLight, paper),
        greaterThanOrEqualTo(4.5),
        reason: '${spec.label} subtle text contrast',
      );
      expect(
        _contrast(p.onAmber, p.amber),
        greaterThanOrEqualTo(4.5),
        reason: '${spec.label} accent button contrast',
      );
      expect(
        _contrast(p.pine700, Color.alphaBlend(p.jadeSoft, p.fog)),
        greaterThanOrEqualTo(4.5),
        reason: '${spec.label} primary on soft container contrast',
      );
      expect(
        _contrast(p.onSelectedTile, p.selectedTile),
        greaterThanOrEqualTo(4.5),
        reason: '${spec.label} selected tile contrast',
      );

      final theme = buildAppTheme(spec);
      expect(theme.brightness, spec.brightness, reason: spec.label);
      expect(theme.extension<AppPalette>(), same(p), reason: spec.label);
      expect(theme.colorScheme.surface, p.paper, reason: spec.label);
      expect(theme.colorScheme.onSurface, p.ink, reason: spec.label);
      if (p.glowOpacity > 0) {
        expect(
          theme.scaffoldBackgroundColor,
          Colors.transparent,
          reason: spec.label,
        );
      } else {
        expect(theme.scaffoldBackgroundColor, p.fog, reason: spec.label);
      }
    }
  });

  test('themes vary lighting, gradients, transparency and icon style', () {
    final byId = <AppThemeId, AppPalette>{
      for (final spec in AppThemes.all) spec.id: spec.palette,
    };
    for (final id in <AppThemeId>[AppThemeId.light]) {
      final p = byId[id]!;
      expect(p.surfaceGradient, isNull, reason: '$id solid surface');
      expect(p.buttonGradient, isNull, reason: '$id solid button');
      expect(p.surfaceBlur, 0, reason: '$id no blur');
      expect(p.surfaceOpacity, 1.0, reason: '$id opaque surface');
      expect(p.surfaceShadows, isEmpty, reason: '$id no shadow');
      expect(p.glowOpacity, 0, reason: '$id no ambient glow');
    }
    final dark = byId[AppThemeId.dark]!;
    expect(dark.surfaceGradient, isNull);
    expect(dark.buttonGradient, isNull);
    expect(dark.surfaceBlur, 0);
    expect(dark.surfaceOpacity, 0.5);
    expect(dark.surfaceShadows, isEmpty);
    expect(dark.glowOpacity, greaterThan(0));

    final aurora = byId[AppThemeId.aurora]!;
    final glass = byId[AppThemeId.liquidGlass]!;
    final warm = byId[AppThemeId.warm]!;
    expect(aurora.surfaceBlur, greaterThan(0));
    expect(aurora.surfaceOpacity, lessThan(1));
    expect(aurora.surfaceGradient, isNotNull);
    expect(aurora.buttonGradient, isNotNull);
    expect(aurora.glowShadowOpacity, greaterThan(0));
    expect(aurora.surfaceShadows, isNotEmpty);
    expect(glass.surfaceBlur, greaterThan(aurora.surfaceBlur));
    expect(glass.surfaceOpacity, lessThan(aurora.surfaceOpacity));
    expect(glass.surfaceGradient, isNotNull);
    expect(glass.buttonGradient, isNotNull);
    expect(glass.surfaceShadows, isNotEmpty);
    expect(glass.highlightOpacity, greaterThan(aurora.highlightOpacity));
    expect(warm.surfaceGradient, isNull);
    expect(warm.buttonGradient, isNull);
    expect(warm.surfaceBlur, 0);
    expect(warm.surfaceOpacity, 1.0);
    expect(warm.shadowBlur, greaterThan(0));
    expect(warm.shadowOffsetY, greaterThan(0));
    expect(warm.highlightOpacity, 0);
    expect(warm.borderAlpha, 0);
    expect(warm.borderlessInput, isFalse);

    final soft = byId[AppThemeId.softBreeze]!;
    expect(
      {for (final spec in AppThemes.all) spec.palette.iconStyle}.length,
      greaterThanOrEqualTo(3),
    );
    expect(glass.cardRadius, greaterThan(soft.cardRadius));
    expect(soft.cardRadius, greaterThan(aurora.cardRadius));
    expect(aurora.cardRadius, greaterThan(byId[AppThemeId.light]!.cardRadius));
    expect(byId[AppThemeId.light]!.cardRadius, greaterThan(dark.cardRadius));
    expect(dark.cardRadius, greaterThan(warm.cardRadius));

    expect(
      const AppIcons(AppIconStyle.rounded).pause(),
      Icons.pause_rounded,
    );
    expect(
      const AppIcons(AppIconStyle.outlined).pause(),
      Icons.pause_outlined,
    );
    expect(const AppIcons(AppIconStyle.sharp).pause(), Icons.pause_sharp);
    expect(
      const AppIcons(AppIconStyle.outlined).pause(active: true),
      Icons.pause_rounded,
    );

    for (final spec in AppThemes.all) {
      final theme = buildAppTheme(spec);
      expect(
        theme.filledButtonTheme.style!.backgroundBuilder != null,
        spec.palette.buttonGradient != null ||
            spec.palette.buttonHighlightOpacity > 0,
        reason: '${spec.label} button background layer',
      );
      expect(
        theme.cardTheme.shadowColor,
        spec.palette.shadowColor,
        reason: '${spec.label} shadow colour',
      );
      expect(
        theme.cardTheme.shape,
        isA<RoundedRectangleBorder>().having(
          (shape) => shape.borderRadius,
          'radius',
          BorderRadius.circular(spec.palette.cardRadius),
        ),
        reason: '${spec.label} card radius',
      );
    }
  });

  test('themes define distinct typography and icon languages', () {
    final byId = <AppThemeId, AppPalette>{
      for (final spec in AppThemes.all) spec.id: spec.palette,
    };
    final warm = byId[AppThemeId.warm]!;
    final dark = byId[AppThemeId.dark]!;
    final glass = byId[AppThemeId.liquidGlass]!;
    final aurora = byId[AppThemeId.aurora]!;
    final light = byId[AppThemeId.light]!;

    expect(warm.fontFamily, 'Inter');
    expect(warm.fontFamilyFallback, contains('PingFang SC'));
    expect(warm.displayFontFamily, 'Lora');
    expect(warm.displayFontFamilyFallback, contains('Georgia'));
    expect(warm.displayFontFamilyFallback, contains('Songti SC'));
    expect(dark.fontFamily, 'Inter');
    expect(dark.fontFamilyFallback, contains('Segoe UI'));
    expect(glass.fontFamily, isNull);
    expect(light.fontFamily, 'sans-serif');

    expect(
      <FontWeight>{
        for (final spec in AppThemes.all) spec.palette.headingWeight,
      }.length,
      greaterThanOrEqualTo(3),
    );
    expect(
      <double>{
        for (final spec in AppThemes.all) spec.palette.displayLetterSpacing,
      }.length,
      AppThemes.all.length,
    );
    expect(
      <double>{
        for (final spec in AppThemes.all) spec.palette.bodyLetterSpacing,
      }.length,
      AppThemes.all.length,
    );
    expect(
      <double>{for (final spec in AppThemes.all) spec.palette.bodyHeight}.length,
      AppThemes.all.length,
    );
    expect(glass.bodyLetterSpacing, greaterThan(aurora.bodyLetterSpacing));
    expect(dark.displayLetterSpacing, lessThan(aurora.displayLetterSpacing));

    for (final spec in AppThemes.all) {
      final p = spec.palette;
      final theme = buildAppTheme(spec);
      final appliedFont = theme.textTheme.bodyMedium?.fontFamily;
      if (p.fontFamily != null) {
        expect(appliedFont, p.fontFamily, reason: '${spec.label} body font');
      } else {
        expect(appliedFont, isNotNull, reason: '${spec.label} system body font');
      }
      expect(
        theme.textTheme.bodyMedium?.letterSpacing,
        p.bodyLetterSpacing,
        reason: '${spec.label} body spacing',
      );
      expect(
        theme.textTheme.bodyMedium?.height,
        p.bodyHeight,
        reason: '${spec.label} body height',
      );
      expect(
        theme.textTheme.titleLarge?.fontWeight,
        p.headingWeight,
        reason: '${spec.label} display weight',
      );
      expect(
        theme.textTheme.titleLarge?.letterSpacing,
        p.displayLetterSpacing,
        reason: '${spec.label} display spacing',
      );
    }

    final icons = const AppIcons(AppIconStyle.sharp);
    expect(icons.musicNote(), Icons.music_note_sharp);
    expect(icons.folder(), Icons.folder_sharp);
    expect(
      const AppIcons(AppIconStyle.outlined).musicNote(),
      Icons.music_note_outlined,
    );
    expect(
      const AppIcons(AppIconStyle.rounded).musicNote(),
      Icons.music_note_rounded,
    );
  });

  test('every theme and hue combination stays readable and preserves surfaces', () {
    for (final theme in AppThemes.all) {
      final base = theme.palette;
      for (final hue in AppHues.all) {
        final resolved = AppThemes.of(theme.id, hue: hue.id);
        final p = resolved.palette;
        final label = '${theme.label}/${hue.label}';
        expect(resolved.id, theme.id, reason: label);
        expect(p.id, theme.id, reason: label);
        expect(p.brightness, theme.brightness, reason: label);
        expect(p.fog, base.fog, reason: '$label keeps fog');
        expect(p.paper, base.paper, reason: '$label keeps paper');
        expect(p.ink, base.ink, reason: '$label keeps ink');
        expect(p.clay, base.clay, reason: '$label keeps error colour');
        expect(p.jade, base.jade, reason: '$label keeps success colour');
        expect(p.iconStyle, base.iconStyle, reason: '$label keeps icon style');
        expect(p.fontFamily, base.fontFamily, reason: '$label keeps font');
        expect(
          p.displayFontFamily,
          base.displayFontFamily,
          reason: '$label keeps display font',
        );
        expect(
          p.borderlessInput,
          base.borderlessInput,
          reason: '$label keeps input border mode',
        );
        expect(
          p.fontFamilyFallback,
          base.fontFamilyFallback,
          reason: '$label keeps font fallback',
        );
        expect(
          p.headingWeight,
          base.headingWeight,
          reason: '$label keeps heading weight',
        );
        expect(
          p.displayLetterSpacing,
          base.displayLetterSpacing,
          reason: '$label keeps display spacing',
        );
        expect(
          p.bodyLetterSpacing,
          base.bodyLetterSpacing,
          reason: '$label keeps body spacing',
        );
        expect(p.bodyHeight, base.bodyHeight, reason: '$label keeps body height');
        expect(p.surfaceBlur, base.surfaceBlur, reason: '$label keeps blur');
        expect(
          p.surfaceOpacity,
          base.surfaceOpacity,
          reason: '$label keeps opacity',
        );
        expect(p.cardRadius, base.cardRadius, reason: '$label keeps radius');
        expect(
          p.inputFillColor,
          base.inputFillColor,
          reason: '$label keeps input fill',
        );
        expect(
          p.buttonHighlightOpacity,
          base.buttonHighlightOpacity,
          reason: '$label keeps button highlight',
        );
        expect(
          p.surfaceGradient == null,
          base.surfaceGradient == null,
          reason: '$label keeps gradient presence',
        );
        expect(
          p.buttonGradient == null,
          base.buttonGradient == null,
          reason: '$label keeps button gradient presence',
        );

        final paper = Color.alphaBlend(p.paper, p.fog);
        expect(
          _contrast(p.ink, paper),
          greaterThanOrEqualTo(7.0),
          reason: '$label primary text contrast',
        );
        expect(
          _contrast(p.muted, paper),
          greaterThanOrEqualTo(4.5),
          reason: '$label muted text contrast',
        );
        expect(
          _contrast(p.mutedLight, paper),
          greaterThanOrEqualTo(4.5),
          reason: '$label subtle text contrast',
        );
        expect(
          _contrast(p.onAmber, p.amber),
          greaterThanOrEqualTo(4.5),
          reason: '$label accent button contrast',
        );
        expect(
          _contrast(p.amberDeep, Color.alphaBlend(p.amberSoft, p.fog)),
          greaterThanOrEqualTo(4.5),
          reason: '$label accent text on soft surface contrast',
        );
        expect(
          _contrast(p.pine700, Color.alphaBlend(p.jadeSoft, p.fog)),
          greaterThanOrEqualTo(4.5),
          reason: '$label primary on soft container contrast',
        );
        expect(
          _contrast(p.onSelectedTile, p.selectedTile),
          greaterThanOrEqualTo(4.5),
          reason: '$label selected tile contrast',
        );
        expect(p.coverTones, isNotEmpty, reason: label);
        expect(p.amberGradient.colors, isNotEmpty, reason: label);
        if (p.buttonGradient != null) {
          for (final stop in p.buttonGradient!.colors) {
            expect(
              _contrast(p.onAmber, stop),
              greaterThanOrEqualTo(4.5),
              reason: '$label gradient button contrast',
            );
          }
        }
        expect(buildAppTheme(resolved).extension<AppPalette>(), same(p));
      }

      final blue = AppThemes.of(theme.id, hue: AppHueId.blue).palette;
      final orange = AppThemes.of(theme.id, hue: AppHueId.orange).palette;
      final pink = AppThemes.of(theme.id, hue: AppHueId.pink).palette;
      expect(blue.amber, isNot(base.amber), reason: '${theme.label} blue accent');
      expect(
        orange.amber,
        isNot(blue.amber),
        reason: '${theme.label} orange accent',
      );
      expect(
        pink.amber,
        isNot(blue.amber),
        reason: '${theme.label} pink accent',
      );
      expect(
        blue.amber,
        isNot(orange.amber),
        reason: '${theme.label} hue distinction',
      );
    }
  });

  test('liquid glass keeps the bright blue safe palette', () {
    final p = AppThemes.liquidGlass.palette;
    double hueOf(Color color) => HSLColor.fromColor(color).hue;
    void expectBlue(Color color, String label) {
      expect(
        hueOf(color),
        inInclusiveRange(205, 220),
        reason: '$label stays in the true-blue family',
      );
    }

    // 明亮正经蓝安全色系：主色、强调、成功与光晕都使用同一蓝色域。
    for (final entry in <String, Color>{
      'pine700': p.pine700,
      'pine600': p.pine600,
      'amber': p.amber,
      'amberDeep': p.amberDeep,
      'jade': p.jade,
      'glowA': p.glowA,
      'glowB': p.glowB,
    }.entries) {
      expectBlue(entry.value, entry.key);
    }
    for (final entry in <String, LinearGradient>{
      'buttonGradient': p.buttonGradient!,
      'amberGradient': p.amberGradient,
      'pineGradient': p.pineGradient,
    }.entries) {
      for (final color in entry.value.colors) {
        expectBlue(color, entry.key);
      }
    }
    for (final tone in p.coverTones) {
      for (final color in tone) {
        expectBlue(color, 'coverTone');
      }
    }
    for (final color in <Color>[p.amberSoft, p.jadeSoft]) {
      expectBlue(color, 'soft container');
    }

    // 只保留一种功能红，用于错误/危险操作与收藏。
    final clayHue = hueOf(p.clay);
    expect(clayHue, inInclusiveRange(340, 360));
    expect(p.favorite, p.clay);
    expect(hueOf(p.claySoft), inInclusiveRange(340, 360));

    // 深色沉浸面板（播放页/黑胶/可视化）必须使用亮蓝强调色，而不是浅底主色。
    expect(p.onDarkAccent, p.pine600);
    expect(
      _contrast(p.onDarkAccent, p.pine950),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrast(p.onDarkAccent, const Color(0xFF050507)),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('warm theme follows the warm organic design tokens', () {
    final warm = AppThemes.warm.palette;
    expect(warm.brightness, Brightness.light);
    expect(warm.fog, const Color(0xFFF5F0EB));
    expect(warm.paper, const Color(0xFFE8DED1));
    expect(warm.paperStrong, const Color(0x99FFFFFF));
    expect(warm.ink, const Color(0xFF2D2A24));
    expect(warm.muted, const Color(0xFF5F4D3E));
    expect(warm.mutedLight, const Color(0xFF6E5B49));
    expect(warm.line, const Color(0x99D4BFA5));
    expect(warm.lineStrong, const Color(0xFFD4BFA5));
    expect(warm.amber, const Color(0xFFB25C3E));
    expect(warm.onAmber, const Color(0xFFFFFCF8));
    expect(warm.amberDeep, const Color(0xFF8E3F2A));
    expect(warm.pine700, const Color(0xFF97462E));
    expect(warm.pine600, const Color(0xFFC86A4A));
    expect(warm.jade, const Color(0xFF7A8B5E));
    expect(warm.jadeSoft, const Color(0x267A8B5E));
    expect(warm.favorite, const Color(0xFFC86A4A));
    expect(warm.cardRadius, 8);
    expect(warm.controlRadius, 8);
    expect(warm.inputRadius, 8);
    expect(warm.cardPadding, 28);
    expect(warm.sectionGap, 24);
    expect(warm.borderAlpha, 0);
    expect(warm.borderlessInput, isFalse);
    expect(warm.surfaceBlur, 0);
    expect(warm.surfaceGradient, isNull);
    expect(warm.buttonGradient, isNull);
    expect(warm.shadowColor, const Color(0x0F2D2A24));
    expect(warm.shadowBlur, 20);
    expect(warm.shadowOffsetY, 6);
    expect(warm.buttonShadowColor, const Color(0x0F2D2A24));
    expect(warm.buttonPadding, const EdgeInsets.symmetric(horizontal: 28, vertical: 12));
    expect(warm.inputContentPadding, const EdgeInsets.symmetric(horizontal: 16, vertical: 12));
    expect(warm.inputFillColor, const Color(0x66E8DED1));
    expect(warm.buttonFontSize, 15);
    expect(warm.buttonFontWeight, FontWeight.w500);
    expect(warm.fontFamily, 'Inter');
    expect(warm.displayFontFamily, 'Lora');
    expect(warm.headingWeight, FontWeight.w500);
    expect(warm.displayWeight, FontWeight.w500);
    expect(warm.displayLetterSpacing, 0);
    expect(warm.bodyLetterSpacing, 0);
    expect(warm.bodyHeight, 1.75);
    expect(warm.iconStyle, AppIconStyle.rounded);
    expect(warm.glowOpacity, lessThanOrEqualTo(0.3));

    final theme = buildAppTheme(AppThemes.warm);
    expect(theme.inputDecorationTheme.fillColor, warm.inputFillColor);
    expect(theme.inputDecorationTheme.contentPadding, warm.inputContentPadding);
    final enabledBorder =
        theme.inputDecorationTheme.enabledBorder as OutlineInputBorder;
    expect(enabledBorder.borderSide.color, warm.lineStrong);
    expect(enabledBorder.borderRadius, BorderRadius.circular(8));
    final focusedBorder =
        theme.inputDecorationTheme.focusedBorder as OutlineInputBorder;
    expect(focusedBorder.borderSide.color, warm.pine600);
    expect(
      theme.filledButtonTheme.style?.backgroundColor?.resolve(<WidgetState>{}),
      warm.amber,
    );
    expect(
      theme.filledButtonTheme.style?.textStyle?.resolve(<WidgetState>{})?.fontSize,
      15,
    );
    expect(
      theme.filledButtonTheme.style?.textStyle?.resolve(<WidgetState>{})?.fontWeight,
      FontWeight.w500,
    );
    final shape = theme.filledButtonTheme.style?.shape?.resolve(<WidgetState>{});
    expect(shape, RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)));
    expect(
      theme.textTheme.bodyMedium?.fontFamily,
      'Inter',
    );
    expect(theme.textTheme.titleLarge?.fontFamily, 'Lora');
    expect(theme.textTheme.bodyMedium?.height, 1.75);
  });

  test('dark theme follows the dark mode design tokens', () {
    final dark = AppThemes.dark.palette;
    expect(AppThemes.dark.label, '暗色');
    expect(dark.brightness, Brightness.dark);
    expect(dark.fog, const Color(0xFF0F172A));
    expect(dark.paper, const Color(0xFF1E293B));
    expect(dark.paperStrong, const Color(0xFF334155));
    expect(dark.ink, const Color(0xFFE2E8F0));
    expect(dark.muted, const Color(0xFF94A3B8));
    expect(dark.line, const Color(0x14FFFFFF));
    expect(dark.lineStrong, const Color(0xFF334155));
    expect(dark.pine700, const Color(0xFF3B82F6));
    expect(dark.amberDeep, const Color(0xFFF59E0B));
    expect(dark.jade, const Color(0xFF22C55E));
    expect(dark.clay, const Color(0xFFEF4444));
    expect(dark.surfaceOpacity, 0.5);
    expect(dark.surfaceShadows, isEmpty);
    expect(dark.cardRadius, 12);
    expect(dark.controlRadius, 8);
    expect(dark.inputRadius, 8);
    expect(dark.cardPadding, 24);
    expect(dark.sectionGap, 16);
    expect(dark.buttonPadding, const EdgeInsets.symmetric(horizontal: 16, vertical: 8));
    expect(dark.inputContentPadding, const EdgeInsets.symmetric(horizontal: 12, vertical: 8));
    expect(dark.buttonFontSize, 14);
    expect(dark.buttonFontWeight, FontWeight.w500);
    expect(dark.buttonHighlightOpacity, 0.15);
    expect(dark.inputFillColor, const Color(0xFF1E293B));
    expect(dark.fontFamily, 'Inter');
    expect(dark.headingWeight, FontWeight.w600);
    expect(dark.displayWeight, FontWeight.w700);
    expect(dark.bodyHeight, 1.6);
    expect(dark.displayLetterSpacing, lessThan(0));
    expect(dark.iconStyle, AppIconStyle.outlined);
    expect(dark.glowOpacity, lessThanOrEqualTo(0.3));

    final theme = buildAppTheme(AppThemes.dark);
    expect(theme.inputDecorationTheme.fillColor, dark.inputFillColor);
    expect(theme.inputDecorationTheme.contentPadding, dark.inputContentPadding);
    expect(
      theme.filledButtonTheme.style?.backgroundColor?.resolve(<WidgetState>{}),
      dark.amber,
    );
    expect(
      theme.filledButtonTheme.style?.textStyle?.resolve(<WidgetState>{})?.fontSize,
      14,
    );
    expect(
      theme.filledButtonTheme.style?.textStyle?.resolve(<WidgetState>{})?.fontWeight,
      FontWeight.w500,
    );
    expect(
      theme.filledButtonTheme.style?.backgroundBuilder,
      isNotNull,
      reason: 'dark button draws its top inset highlight',
    );
    final inputBorder = theme.inputDecorationTheme.enabledBorder as OutlineInputBorder;
    expect(inputBorder.borderSide.color, dark.lineStrong);
    final focusedBorder =
        theme.inputDecorationTheme.focusedBorder as OutlineInputBorder;
    expect(focusedBorder.borderSide.color, dark.pine700);
    expect(focusedBorder.borderSide.width, 2);
    expect(theme.cardTheme.elevation, 0);
  });

  test('softBreeze follows the soft UI design tokens', () {
    final soft = AppThemes.softBreeze.palette;
    expect(AppThemes.softBreeze.label, '柔风');
    expect(soft.brightness, Brightness.light);
    expect(soft.fog, const Color(0xFFF1F5F9));
    expect(soft.paper, const Color(0xFFFFFFFF));
    expect(soft.ink, const Color(0xFF1F2937));
    expect(soft.mutedLight, const Color(0xFF64748B));
    expect(soft.favorite, const Color(0xFFEC4899));
    expect(soft.jade, const Color(0xFF10B981));
    expect(soft.cardRadius, 24);
    expect(soft.controlRadius, 16);
    expect(soft.inputRadius, 16);
    expect(soft.cardPadding, 32);
    expect(soft.sectionGap, 24);
    expect(soft.borderAlpha, 0);
    expect(soft.surfaceBorder, Colors.transparent);
    expect(soft.surfaceBlur, 0);
    expect(soft.shadowBlur, 32);
    expect(soft.shadowOffsetY, 12);
    expect(soft.shadowColor, const Color(0x4094A3B8));
    expect(soft.glowShadowOpacity, 0);
    expect(soft.buttonShadowColor, const Color(0x406366F1));
    expect(soft.buttonGradient, isNull);
    expect(soft.glowOpacity, greaterThan(0));
    expect(soft.fontFamily, 'Inter');
    expect(soft.fontFamilyFallback, contains('Nunito'));
    expect(soft.fontFamilyFallback, contains('sans-serif'));
    expect(soft.headingWeight, FontWeight.w600);
    expect(soft.displayWeight, FontWeight.w700);
    expect(soft.bodyHeight, 1.65);
    expect(soft.displayLetterSpacing, lessThan(0));
    expect(soft.iconStyle, AppIconStyle.rounded);
    expect(soft.buttonPadding, const EdgeInsets.symmetric(horizontal: 24, vertical: 12));
    expect(soft.inputContentPadding, const EdgeInsets.symmetric(horizontal: 20, vertical: 14));
    expect(soft.buttonFontSize, 16);
    expect(soft.buttonFontWeight, FontWeight.w500);
    expect(soft.surfaceShadows, isNotEmpty);
    expect(soft.surfaceShadows.first.blurRadius, 32);
    expect(soft.surfaceShadows.first.offset, const Offset(0, 12));
    expect(soft.surfaceShadows.first.color, const Color(0x4094A3B8));

    final theme = buildAppTheme(AppThemes.softBreeze);
    expect(theme.inputDecorationTheme.fillColor, soft.fog);
    expect(theme.inputDecorationTheme.contentPadding, soft.inputContentPadding);
    expect(
      theme.filledButtonTheme.style?.backgroundColor?.resolve(<WidgetState>{}),
      soft.amber,
    );
    expect(
      theme.filledButtonTheme.style?.textStyle?.resolve(<WidgetState>{})?.fontSize,
      16,
    );
    expect(
      theme.filledButtonTheme.style?.textStyle?.resolve(<WidgetState>{})?.fontWeight,
      FontWeight.w500,
    );
    final shape = theme.filledButtonTheme.style?.shape?.resolve(
      <WidgetState>{},
    );
    expect(shape, RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)));
    expect(theme.scaffoldBackgroundColor, Colors.transparent);
  });

  test('controller loads, switches and persists the selected theme', () async {
    final harness = await TestHarness.create(
      extraPreferences: const <String, Object>{'mhm_ui_theme': 'orange'},
    );
    addTearDown(harness.disposeSync);
    expect(harness.controller.themeId, AppThemeId.warm);

    await harness.controller.setTheme(AppThemeId.liquidGlass);
    expect(harness.controller.themeId, AppThemeId.liquidGlass);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('mhm_ui_theme'), 'liquid-glass');

    await harness.controller.setTheme(AppThemeId.dark);
    expect(harness.controller.themeId, AppThemeId.dark);
    expect(prefs.getString('mhm_ui_theme'), 'dark');
  });

  test('controller loads, switches and persists the selected hue', () async {
    final harness = await TestHarness.create(
      extraPreferences: const <String, Object>{
        'mhm_ui_theme': 'warm',
        'mhm_ui_hue': 'pink',
      },
    );
    addTearDown(harness.disposeSync);
    expect(harness.controller.themeId, AppThemeId.warm);
    expect(harness.controller.hueId, AppHueId.pink);

    await harness.controller.setHue(AppHueId.blue);
    expect(harness.controller.hueId, AppHueId.blue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('mhm_ui_hue'), 'blue');

    await harness.controller.setTheme(AppThemeId.aurora);
    expect(harness.controller.hueId, AppHueId.blue);
    expect(
      AppThemes.of(
        harness.controller.themeId,
        hue: harness.controller.hueId,
      ).palette.id,
      AppThemeId.aurora,
    );

    await harness.controller.setHue(AppHueId.theme);
    expect(harness.controller.hueId, AppHueId.theme);
    expect(prefs.getString('mhm_ui_hue'), 'theme');
  });
}
