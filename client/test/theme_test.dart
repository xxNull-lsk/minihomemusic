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
      <String>['极光', '液态玻璃', '橙色', '暗色', '亮色'],
    );
    expect(
      AppThemes.all.map((spec) => spec.id).toList(growable: false),
      <AppThemeId>[
        AppThemeId.aurora,
        AppThemeId.liquidGlass,
        AppThemeId.orange,
        AppThemeId.dark,
        AppThemeId.light,
      ],
    );
    expect(AppThemes.aurora.brightness, Brightness.dark);
    expect(AppThemes.liquidGlass.brightness, Brightness.light);
    expect(AppThemes.orange.brightness, Brightness.light);
    expect(AppThemes.dark.brightness, Brightness.dark);
    expect(AppThemes.light.brightness, Brightness.light);
    expect(AppThemes.defaultTheme.id, AppThemeId.aurora);
  });

  test('theme storage values parse safely and fall back to aurora', () {
    expect(AppThemeId.fromStorage('aurora'), AppThemeId.aurora);
    expect(AppThemeId.fromStorage('liquid-glass'), AppThemeId.liquidGlass);
    expect(AppThemeId.fromStorage('orange'), AppThemeId.orange);
    expect(AppThemeId.fromStorage('dark'), AppThemeId.dark);
    expect(AppThemeId.fromStorage('light'), AppThemeId.light);
    expect(AppThemeId.fromStorage(null), AppThemeId.aurora);
    expect(AppThemeId.fromStorage(''), AppThemeId.aurora);
    expect(AppThemeId.fromStorage('blue'), AppThemeId.aurora);
    expect(AppThemeId.fromStorage('unknown-theme'), AppThemeId.aurora);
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
      if (spec.id == AppThemeId.liquidGlass) {
        expect(theme.scaffoldBackgroundColor, Colors.transparent);
      } else {
        expect(theme.scaffoldBackgroundColor, p.fog, reason: spec.label);
      }
    }
  });

  test('controller loads, switches and persists the selected theme', () async {
    final harness = await TestHarness.create(
      extraPreferences: const <String, Object>{'mhm_ui_theme': 'orange'},
    );
    addTearDown(harness.disposeSync);
    expect(harness.controller.themeId, AppThemeId.orange);

    await harness.controller.setTheme(AppThemeId.liquidGlass);
    expect(harness.controller.themeId, AppThemeId.liquidGlass);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('mhm_ui_theme'), 'liquid-glass');

    await harness.controller.setTheme(AppThemeId.dark);
    expect(harness.controller.themeId, AppThemeId.dark);
    expect(prefs.getString('mhm_ui_theme'), 'dark');
  });
}
