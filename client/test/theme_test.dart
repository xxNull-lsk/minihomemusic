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
      <String>['极光', '液态玻璃', '暖阳', '暗色', '亮色'],
    );
    expect(
      AppThemes.all.map((spec) => spec.id).toList(growable: false),
      <AppThemeId>[
        AppThemeId.aurora,
        AppThemeId.liquidGlass,
        AppThemeId.warm,
        AppThemeId.dark,
        AppThemeId.light,
      ],
    );
    expect(AppThemes.aurora.brightness, Brightness.dark);
    expect(AppThemes.liquidGlass.brightness, Brightness.light);
    expect(AppThemes.warm.brightness, Brightness.light);
    expect(AppThemes.dark.brightness, Brightness.dark);
    expect(AppThemes.light.brightness, Brightness.light);
    expect(AppThemes.defaultTheme.id, AppThemeId.aurora);
  });

  test('theme storage values parse safely and fall back to aurora', () {
    expect(AppThemeId.fromStorage('aurora'), AppThemeId.aurora);
    expect(AppThemeId.fromStorage('liquid-glass'), AppThemeId.liquidGlass);
    expect(AppThemeId.fromStorage('warm'), AppThemeId.warm);
    expect(AppThemeId.fromStorage('orange'), AppThemeId.warm);
    expect(AppThemeId.fromStorage('dark'), AppThemeId.dark);
    expect(AppThemeId.fromStorage('light'), AppThemeId.light);
    expect(AppThemeId.fromStorage(null), AppThemeId.aurora);
    expect(AppThemeId.fromStorage(''), AppThemeId.aurora);
    expect(AppThemeId.fromStorage('blue'), AppThemeId.aurora);
    expect(AppThemeId.fromStorage('unknown-theme'), AppThemeId.aurora);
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
    for (final id in <AppThemeId>[AppThemeId.dark, AppThemeId.light]) {
      final p = byId[id]!;
      expect(p.surfaceGradient, isNull, reason: '$id solid surface');
      expect(p.buttonGradient, isNull, reason: '$id solid button');
      expect(p.surfaceBlur, 0, reason: '$id no blur');
      expect(p.surfaceOpacity, 1.0, reason: '$id opaque surface');
      expect(p.surfaceShadows, isEmpty, reason: '$id no shadow');
      expect(p.glowOpacity, 0, reason: '$id no ambient glow');
    }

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
    expect(warm.surfaceGradient, isNotNull);
    expect(warm.buttonGradient, isNotNull);
    expect(warm.surfaceBlur, 0);
    expect(warm.shadowBlur, greaterThan(0));
    expect(warm.highlightOpacity, greaterThan(0));

    expect(
      {for (final spec in AppThemes.all) spec.palette.iconStyle}.length,
      greaterThanOrEqualTo(3),
    );
    expect(glass.cardRadius, greaterThan(aurora.cardRadius));
    expect(aurora.cardRadius, greaterThan(warm.cardRadius));
    expect(warm.cardRadius, greaterThan(byId[AppThemeId.light]!.cardRadius));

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
        spec.palette.buttonGradient != null,
        reason: '${spec.label} button gradient',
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

    expect(warm.fontFamily, 'serif');
    expect(warm.fontFamilyFallback, contains('Songti SC'));
    expect(dark.fontFamily, 'sans-serif-condensed');
    expect(dark.fontFamilyFallback, contains('Roboto Condensed'));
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
