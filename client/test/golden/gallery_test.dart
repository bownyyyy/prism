import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/design_system/components/prism_omnibox.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/gallery.dart';

import '../helpers/gallery_pump.dart';
import '../helpers/golden_fonts.dart';
import '../helpers/component_pump.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  void check(
    String name,
    Brightness brightness,
    PrismAccents accents, {
    Size size = const Size(1280, 800),
    double dpr = 1,
    TargetPlatform platform = TargetPlatform.windows,
    bool interact = false,
  }) {
    testWidgets(name, (tester) async {
      // flutter_test replaces blurred shadows with hard offset silhouettes by
      // default. Golden captures need the same shadow rendering as the app.
      final disabled = debugDisableShadows;
      debugDisableShadows = false;
      try {
        await pumpGallery(
          tester,
          size: size,
          brightness: brightness,
          accents: accents,
          dpr: dpr,
          reduced: interact,
        );
        if (interact) {
          await tapText(tester, '采纳排期');
          await tapText(tester, '已查阅 3 条相关笔记 · 已核对日程');
          final local = find.descendant(of: find.byType(PrismOmnibox), matching: find.text('仅本机'));
          await tester.ensureVisible(local);
          await tester.pumpAndSettle();
          await tester.tap(local);
          await tester.pumpAndSettle();
          if (platform == TargetPlatform.android) await tapText(tester, '服务器版本');
          final toggle = find.byType(PrismSwitch);
          await tester.ensureVisible(toggle);
          await tester.pumpAndSettle();
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(find.text('已加入日程'), findsOneWidget);
          expect(find.text('只读日程'), findsOneWidget);
          expect(tester.widget<PrismOmnibox>(find.byType(PrismOmnibox)).localOnly, isTrue);
        }
        final finder = find.byKey(PrismGallery.contentKey);
        final boundary = tester.renderObject<RenderRepaintBoundary>(finder);
        // The specimen sheet scrolls on smaller devices. Capture its full natural
        // height so even the last control is covered at the specified pixel ratio.
        final image = await tester.runAsync(() => boundary.toImage(pixelRatio: dpr));
        expect(image, isNotNull);
        try {
          await expectLater(image!, matchesGoldenFile('baselines/$name.png'));
        } finally {
          image?.dispose();
        }
        expect(tester.takeException(), isNull);
      } finally {
        debugDisableShadows = disabled;
      }
    }, variant: TargetPlatformVariant.only(platform));
  }

  final custom = PrismAccents.custom('#0E7490');
  for (final brightness in [Brightness.light, Brightness.dark]) {
    for (final accent in [...PrismAccents.presets, custom]) {
      check('${brightness.name}_${accent.id}', brightness, accent);
    }
    check(
      'mobile_${brightness.name}_custom',
      brightness,
      custom,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
  }
  check('windows_150_dark_cobalt', Brightness.dark, PrismAccents.cobalt, dpr: 1.5);
  check(
    'windows_narrow_light_pine',
    Brightness.light,
    PrismAccents.pine,
    size: const Size(600, 760),
  );
  check('active_dark_iris', Brightness.dark, PrismAccents.iris, interact: true);
  check(
    'active_mobile_light_terra',
    Brightness.light,
    PrismAccents.terra,
    interact: true,
    size: const Size(390, 844),
    platform: TargetPlatform.android,
  );
}
