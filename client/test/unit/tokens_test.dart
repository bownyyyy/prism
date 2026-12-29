import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

List<Color> _neutral(PrismTokens t) => [
  t.shell,
  t.pane,
  t.subtle,
  t.hover,
  t.elevated,
  t.warm,
  t.ink1,
  t.ink2,
  t.ink3,
  t.line,
  t.line2,
  t.primary,
  t.onPrimary,
];

List<Color> _signals(PrismTokens t) => [
  t.sigNeed,
  t.sigNeedBg,
  t.sigNeedBd,
  t.sigWork,
  t.sigWorkBg,
  t.sigOk,
  t.sigOkBg,
  t.sigWait,
  t.sigWaitBg,
  t.sigErr,
  t.sigErrBg,
  t.sigErrBd,
  t.sigQuote,
  ...DaylightPeriod.values.map(t.daylight),
];

// Independent design fixture. Keep exact fractional alpha values so the
// test still detects drift below an eight-bit quantization step.
final _palette =
    jsonDecode(File('test/fixtures/prism_palette.json').readAsStringSync()) as Map<String, Object?>;

List<Color> _expected(String name) => [
  for (final item in _palette[name]! as List<Object?>)
    switch (item) {
      final String argb => Color(int.parse(argb.substring(1), radix: 16)),
      [final int r, final int g, final int b, final double alpha] => Color.fromRGBO(r, g, b, alpha),
      _ => throw const FormatException('Invalid palette fixture'),
    },
];

void main() {
  final daylight = _expected('daylight');
  test('92/5/3 light surfaces and signals are exact', () {
    final t = PrismTokens.light();
    expect(_neutral(t), _expected('light_neutral'));
    expect(_signals(t), [..._expected('light_signals'), ...daylight]);
  });

  test('92/5/3 dark surfaces and signals are exact', () {
    final t = PrismTokens.dark();
    expect(_neutral(t), _expected('dark_neutral'));
    expect(_signals(t), [..._expected('dark_signals'), ...daylight]);
    expect([t.paneLight.a, t.floatLight.a, t.nodeLight.a], [.04, .07, .06]);
    expect(t.floatShadow.single.blurRadius, 32);
    expect(t.nodeShadow.single.blurRadius, 18);
  });

  test('changing the accent leaves every neutral and signal unchanged', () {
    for (final mode in Brightness.values) {
      final actual = PrismTokens.forBrightness(mode);
      expect(actual.accent, PrismAccents.mono.resolve(mode).accent);
      for (final choice in [...PrismAccents.presets, PrismAccents.custom('#ffff00')]) {
        final t = PrismTokens.forBrightness(mode, accents: choice);
        expect(_neutral(t), _neutral(actual));
        expect(_signals(t), _signals(actual));
        expect(t.sigErrBg.a, 1);
        expect(t.elevated.a, 1);
        expect(Color.alphaBlend(t.sigErrBg, t.accent), t.sigErrBg);
        final theme = t.themeData();
        expect(theme.extension<PrismTokens>(), same(t));
        expect(theme.splashFactory, same(NoSplash.splashFactory));
        expect(theme.splashColor, Colors.transparent);
        expect(theme.highlightColor, Colors.transparent);
        expect(theme.colorScheme.primary, t.primary);
        expect(theme.useMaterial3, isFalse);
        expect(theme.textSelectionTheme.cursorColor, t.accent);
      }
    }
  });

  test('copyWith and lerp preserve unrelated fields and opaque node fills', () {
    final a = PrismTokens.light();
    final b = PrismTokens.dark(accents: PrismAccents.iris);
    final copy = a.copyWith(accent: b.accent);
    expect(copy.accent, b.accent);
    expect(_neutral(copy), _neutral(a));
    expect(_signals(copy), _signals(a));
    expect(a.lerp(null, .2), same(a));
    expect(a.lerp(b, 0), same(a));
    expect(a.lerp(b, 1), same(b));
    final mid = a.lerp(b, .5);
    expect(mid.pane, Color.lerp(a.pane, b.pane, .5));
    expect(mid.accent, Color.lerp(a.accent, b.accent, .5));
    expect(mid.sigErrBg.a, 1);
    expect(mid.brightness, Brightness.dark);
  });

  test('typography separates brand, serif titles, prose, and metric voices', () {
    expect(PrismTypography.brand.fontStyle, FontStyle.italic);
    expect(PrismTypography.brand.fontWeight, FontWeight.w400);
    expect(
      [
        PrismTypography.brand.fontSize,
        PrismTypography.mobileBrand.fontSize,
        PrismTypography.launchBrand.fontSize,
      ],
      [21, 20, 38],
    );
    for (final style in [
      PrismTypography.date,
      PrismTypography.title,
      PrismTypography.quote,
      PrismTypography.cardTitle,
      PrismTypography.writingTitle,
    ]) {
      expect(style.fontFamily, 'Noto Serif SC');
      expect(style.fontWeight, isIn([FontWeight.w500, FontWeight.w600]));
    }
    expect(PrismTypography.quote.fontSize, PrismSize.reading.sp);
    expect(PrismTypography.quote.height, 1.75);
    expect(PrismTypography.chat.height, 1.65);
    expect(PrismTypography.reading.height, inInclusiveRange(1.85, 1.90));
    for (final style in [
      PrismTypography.metric(11),
      PrismTypography.body,
      PrismTypography.chat,
      PrismTypography.navigation,
    ]) {
      expect(style.fontFamily, 'Noto Sans SC');
      expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
      expect(style.fontWeight, isIn([FontWeight.w400, FontWeight.w500, FontWeight.w600]));
    }
  });

  test('timing, easing, spring and geometry match the implementation spec', () {
    expect(PrismMotion.sidebar.inMilliseconds, 220);
    expect(PrismMotion.sidebarCurve, const Cubic(.2, .7, .2, 1));
    expect(PrismMotion.hover.inMilliseconds, 120);
    expect(PrismMotion.hoverCurve, Curves.easeOut);
    expect(PrismMotion.adopt.inMilliseconds, 240);
    expect(
      [PrismMotion.sheet.mass, PrismMotion.sheet.stiffness, PrismMotion.sheet.damping],
      [1, 360, 32],
    );
    expect([PrismGeometry.gap, PrismGeometry.pane, PrismGeometry.node], [7, 12, 13]);
  });

  testWidgets('reduced motion suppresses transitions and spring, hairline stays physical', (
    tester,
  ) async {
    final t = PrismTokens.dark();
    for (final reduced in [false, true]) {
      for (final dpr in [1.0, 1.5, 2.0, 3.0]) {
        await tester.pumpWidget(
          Theme(
            data: t.themeData(),
            child: MediaQuery(
              data: MediaQueryData(devicePixelRatio: dpr, disableAnimations: reduced),
              child: Builder(
                builder: (context) {
                  expect(context.prism, same(t));
                  expect(context.hairline * dpr, 1);
                  for (final duration in [
                    PrismMotion.hover,
                    PrismMotion.sidebar,
                    PrismMotion.adopt,
                    PrismMotion.pulse,
                  ]) {
                    expect(
                      PrismMotion.duration(context, duration),
                      reduced ? Duration.zero : duration,
                    );
                  }
                  expect(PrismMotion.sheetFor(context), reduced ? null : PrismMotion.sheet);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
      }
    }
  });

  test('foundation stays independent of features, persistence and Material skins', () {
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final path = file.path.replaceAll('\\', '/');
      final source = file.readAsStringSync();
      if (path.startsWith('lib/core/')) {
        expect(source, isNot(contains('package:flutter/')), reason: path);
      }
      if (!path.startsWith('lib/design_system/')) continue;
      for (final match in RegExp("import '([^']+)'").allMatches(source)) {
        final name = match.group(1)!;
        expect(
          name.startsWith('dart:') ||
              name.startsWith('package:flutter/') ||
              name.startsWith('package:prism_client/design_system/') ||
              name.startsWith('package:prism_client/core/'),
          isTrue,
          reason: '$path -> $name',
        );
      }
      if (!path.endsWith('prism_tokens.dart') && !path.endsWith('prism_accents.dart')) {
        expect(source, isNot(matches(RegExp(r'\bColor(?:\.from\w+)?\('))), reason: path);
      }
      expect(
        source,
        isNot(
          matches(
            RegExp(r'\b(ElevatedButton|Switch|Chip|InkWell|FilterChip|IconButton|FilledButton)\('),
          ),
        ),
        reason: path,
      );
      expect(source, isNot(contains('FontWeight.w300')), reason: path);
    }
  });
}
