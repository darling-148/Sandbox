import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:settings/settings.dart';
import 'package:sandbox/core/config/ui_preferences.dart';
import 'package:sandbox/ui/widgets/glass_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('saveGlassStyle persists and feeds GlassMaterial.forStyle', () async {
    final dir = await Directory.systemTemp.createTemp('glass_persist');
    await initSettingStore(dir.path);
    const scheme = ColorScheme.light(primary: Color(0xFF6750A4));

    // default = 7 (crystal)
    expect(UiPreferences.glassStyle, 7);

    // iterate every style like appearance page _applyStyle does
    for (final s in [0, 1, 2, 3, 4, 5, 6, 7]) {
      UiPreferences.saveGlassStyle(s);
      expect(UiPreferences.glassStyle, s, reason: 'style $s not persisted');
      // material must reflect it (no caching of style in GlassMaterial)
      final m = GlassMaterial.forStyle(UiPreferences.glassStyle, scheme);
      expect(m, isNotNull);
    }

    // the 5 reported styles specifically
    for (final s in [0, 2, 5, 6, 7]) {
      UiPreferences.saveGlassStyle(s);
      expect(UiPreferences.glassStyle, s);
    }
  });

  test('setGlassBlurAmount + opacity persist', () async {
    final dir = await Directory.systemTemp.createTemp('glass_persist2');
    await initSettingStore(dir.path);
    UiPreferences.saveCardGlassOpacity(0.56);
    UiPreferences.saveGlassBlurAmount(0.72);
    UiPreferences.saveGlassBorderStrength(0.85);
    expect(UiPreferences.cardGlassOpacity, closeTo(0.56, 1e-9));
    expect(UiPreferences.glassBlurAmount, closeTo(0.72, 1e-9));
    expect(UiPreferences.glassBorderStrength, closeTo(0.85, 1e-9));
  });
}
