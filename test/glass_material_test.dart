import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sandbox/ui/widgets/glass_panel.dart';

void main() {
  const scheme = ColorScheme.light(primary: Color(0xFF6750A4));

  test('every glass style maps to a stable material preset', () {
    for (var s = 0; s <= 7; s++) {
      final m = GlassMaterial.forStyle(s, scheme);
      expect(m.opacityScale, greaterThan(0));
      expect(m.blurScale, greaterThanOrEqualTo(0));
      expect(m.tintMix, inInclusiveRange(0, 1));
    }
  });

  test('purple glass (1) uses the theme violet and has no frosting', () {
    final m = GlassMaterial.forStyle(1, scheme);
    final violet = Color.lerp(scheme.primary, const Color(0xFF8B5CF6), 0.5)!;
    expect(m.dark, isFalse);
    expect(m.tintColor, isNotNull);
    // alpha 即浓度：默认 30% 紫 / 70% 通透。
    expect(m.tintColor!.a, closeTo(0.30, 1e-6));
    expect(m.tintColor!.withValues(alpha: 1), violet.withValues(alpha: 1));
    expect(m.tintMix, 1.0);
    // 紫玻璃不做磨砂：模糊必须为 0。
    expect(m.blurScale, 0.0);
  });

  test('purple glass concentration is adjustable from 30% to 70%', () {
    expect(
      GlassMaterial.forStyle(1, scheme, purpleMix: 0.70).tintColor!.a,
      closeTo(0.70, 1e-6),
    );
    expect(
      GlassMaterial.forStyle(1, scheme, purpleMix: 0.30).tintColor!.a,
      closeTo(0.30, 1e-6),
    );
  });

  test('custom (0) keeps neutral glass without a tint', () {
    final custom = GlassMaterial.forStyle(0, scheme);
    expect(custom.dark, isFalse);
    expect(custom.tintColor, isNull);
  });

  test('blue glass (5) is half-transparent blue', () {
    final m = GlassMaterial.forStyle(5, scheme);
    expect(m.tintColor, Colors.blue);
    expect(m.tintMix, closeTo(0.50, 1e-6));
  });

  test('white glass (2) and crystal (7) are tinted white', () {
    expect(GlassMaterial.forStyle(2, scheme).tintColor, Colors.white);
    expect(GlassMaterial.forStyle(7, scheme).tintColor, Colors.white);
  });

  test('acrylic (6) tints with theme primary and keeps frosted blur', () {
    final m = GlassMaterial.forStyle(6, scheme);
    expect(m.tintColor, scheme.primary);
    expect(m.tintMix, greaterThan(0));
    expect(m.frosted, isTrue);
  });

  test('transparent (4) minimizes opacity + border', () {
    final m = GlassMaterial.forStyle(4, scheme);
    expect(m.opacityScale, lessThan(0.5));
    expect(m.borderScale, lessThan(0.75));
  });

  test('beige (3) tints warm', () {
    final m = GlassMaterial.forStyle(3, scheme);
    expect(m.tintColor, const Color(0xFFE8D5B7));
  });
}
