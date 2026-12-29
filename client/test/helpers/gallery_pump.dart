import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/gallery_app.dart';
import 'package:prism_client/design_system/prism_accents.dart';

void configureView(
  WidgetTester tester,
  Size size, {
  double dpr = 1,
  double scale = 1,
  bool reduced = false,
}) {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = size * dpr;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
    disableAnimations: reduced,
  );
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });
}

Future<void> pumpGallery(
  WidgetTester tester, {
  required Size size,
  double dpr = 1,
  double scale = 1,
  bool reduced = false,
  Brightness brightness = Brightness.light,
  PrismAccents accents = PrismAccents.mono,
}) async {
  configureView(tester, size, dpr: dpr, scale: scale, reduced: reduced);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        modeProvider.overrideWith(
          (ref) => brightness == Brightness.light ? ThemeMode.light : ThemeMode.dark,
        ),
        accentProvider.overrideWith((ref) => accents),
      ],
      child: const PrismGalleryApp(),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}
