import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_tokens.dart';

void main() {
  test('all five v3 preset triples including white translucent mono in dark mode', () {
    const expected = <String, List<int>>{
      'mono': [0xff18181b, 0x1318181b, 0xff18181b, 0xffe4e4e7, 0x1affffff, 0xfff4f4f5],
      'cobalt': [0xff2563eb, 0x1a2563eb, 0xff1d4ed8, 0xff60a5fa, 0x2960a5fa, 0xff93c5fd],
      'pine': [0xff235c47, 0x1a235c47, 0xff1d4d3b, 0xff6fc2a0, 0x296fc2a0, 0xff96d7bc],
      'terra': [0xffb85436, 0x1ab85436, 0xff9a4127, 0xffe68a6e, 0x29e68a6e, 0xfff0a892],
      'iris': [0xff6d4fc2, 0x1a6d4fc2, 0xff5b3eb0, 0xffa98ef0, 0x29a98ef0, 0xffc4b0f7],
    };
    expect(PrismAccents.presets.map((choice) => choice.id), orderedEquals(expected.keys));
    for (final preset in PrismAccents.presets) {
      expect(
        [
          for (final a in [preset.light, preset.dark]) ...[
            a.accent.toARGB32(),
            a.accentSoft.toARGB32(),
            a.accentInk.toARGB32(),
          ],
        ],
        expected[preset.id],
        reason: preset.id,
      );
      expect(preset.light.accentSoft.a, closeTo(preset == PrismAccents.mono ? .075 : .10, 1e-9));
      expect(preset.dark.accentSoft.a, closeTo(preset == PrismAccents.mono ? .10 : .16, 1e-9));
      for (final brightness in Brightness.values) {
        final tokens = PrismTokens.forBrightness(brightness, accents: preset);
        final resolved = preset.resolve(brightness);
        expect(tokens.accent, resolved.accent);
        expect(tokens.accentSoft, resolved.accentSoft);
        expect(tokens.accentInk, resolved.accentInk);
      }
    }
  });
  test('custom input accepts CSS shorthand, normalizes case and excludes alpha', () {
    expect(PrismAccents.custom(' 0af ').label, '#00AAFF');
    expect(PrismAccents.custom('#0e7490').label, '#0E7490');
    for (final invalid in [
      '',
      '#',
      'G00112',
      '1234',
      '#ffff0000',
      'rgb(1,1,1)',
      '##123',
      '123\nABC',
    ]) {
      expect(() => PrismAccents.custom(invalid), throwsFormatException, reason: invalid);
    }
    expect(PrismAccents.contrast(Colors.white, Colors.black), closeTo(21, 1e-10));
  });
  void check(String input) {
    final choice = PrismAccents.custom(input);
    for (final brightness in Brightness.values) {
      final dark = brightness == Brightness.dark;
      final a = choice.resolve(brightness);
      final pane = PrismTokens.forBrightness(brightness).pane;
      final l = HSLColor.fromColor(a.accent).lightness;
      expect(l, inInclusiveRange(dark ? .66 : .32, dark ? .76 : .46), reason: input);
      expect(a.accentSoft, a.accent.withValues(alpha: dark ? .16 : .10));
      expect(a.accent.a, 1);
      expect(a.accentInk.a, 1);
      for (final surface in [pane, Color.alphaBlend(a.accentSoft, pane)]) {
        final inkL = a.accentInk.computeLuminance();
        final backgroundL = surface.computeLuminance();
        final ratio = (max(inkL, backgroundL) + .05) / (min(inkL, backgroundL) + .05);
        expect(ratio, greaterThanOrEqualTo(4.5), reason: '$input $brightness');
      }
    }
  }

  for (final hex in [
    '#FFFF00',
    '#000000',
    '#FFFFFF',
    '#00FF00',
    '#FF00FF',
    '#0E7490',
    '#0000FF',
    '#00FFFF',
    '#FF0000',
  ]) {
    test('WCAG AA for $hex on both panes and selected capsules', () => check(hex));
  }
  test('all 4096 RGB shorthand combinations maintain bounds and contrast', () {
    for (var i = 0; i < 4096; i++) {
      check(i.toRadixString(16).padLeft(3, '0'));
    }
  });
  test('continuous lightness boundaries also hold for 4096 seeded RGB24 inputs', () {
    final random = Random(921);
    for (var i = 0; i < 4096; i++) {
      check(random.nextInt(1 << 24).toRadixString(16).padLeft(6, '0'));
    }
  });
}
