import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/state/session.dart';

class _Nonlinear extends TextScaler {
  const _Nonlinear();
  @override
  double scale(double fontSize) => fontSize * (fontSize < 20 ? 1.75 : 1.4);
  @override
  double get textScaleFactor => 1.75;
}

void main() {
  test('existing or invalid appearance JSON keeps accessible defaults', () {
    for (final json in [
      <String, Object?>{'themeMode': 'dark'},
      <String, Object?>{'themeMode': 'dark', 'fontPreset': 'invalid', 'followSystemFontSize': 0},
    ]) {
      final p = Preferences.fromJson(json);
      expect(p.mode, ThemeMode.dark);
      expect(p.fontPreset, FontPreset.standard);
      expect(p.followSystemFontSize, isTrue);
    }
  });

  test('all named presets round trip and replace OS scaling', () {
    for (final preset in FontPreset.values) {
      final p = Preferences.fromJson({'fontPreset': preset.name, 'followSystemFontSize': false});
      expect(p.fontPreset, preset);
      final scale = p.fontPreset.resolve(
        followSystem: p.followSystemFontSize,
        system: const _Nonlinear(),
      );
      expect(scale.scale(16), closeTo(16 * preset.percent / 100, .001));
      expect(scale.scale(26), closeTo(26 * preset.percent / 100, .001));
    }
  });

  test('system preserves non-linear type and clamps each size independently', () {
    TextScaler resolve(TextScaler system) =>
        FontPreset.large.resolve(followSystem: true, system: system);
    expect(resolve(const _Nonlinear()).scale(16), 28);
    expect(resolve(const _Nonlinear()).scale(26), closeTo(36.4, .001));
    expect(resolve(const TextScaler.linear(3)).scale(16), 32);
    expect(resolve(const TextScaler.linear(.4)).scale(20), 17);
  });
}
