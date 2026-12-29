import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/components/daylight_axis.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_pane.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/gallery.dart';

import '../helpers/component_pump.dart';
import '../helpers/gallery_pump.dart';
import '../helpers/golden_fonts.dart';

Future<({int width, Uint8List rgba})> pixels(
  WidgetTester tester,
  Finder target, {
  double dpr = 1,
}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(target);
  final output = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: dpr);
    final buffer = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width;
    image.dispose();
    return (width: width, rgba: buffer!.buffer.asUint8List());
  });
  return output!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  testWidgets('dark pane has exactly one physical inset pixel at 100%, 150% and 200%', (
    tester,
  ) async {
    for (final ratio in [1.0, 1.5, 2.0]) {
      final t = PrismTokens.dark();
      const key = ValueKey('surface');
      await pumpComponent(
        tester,
        MediaQuery(
          data: MediaQueryData(devicePixelRatio: ratio),
          child: RepaintBoundary(
            key: key,
            child: ColoredBox(
              color: t.shell,
              child: const PrismPane(child: SizedBox(height: 50)),
            ),
          ),
        ),
        width: 180,
        dark: true,
      );
      final shot = await pixels(tester, find.byKey(key), dpr: ratio);
      int red(int y) => shot.rgba[(y * shot.width + shot.width ~/ 2) * 4];
      expect(red(0), greaterThan(red(1)));
      expect(red(1), closeTo(Color.alphaBlend(t.paneLight, t.pane).r * 255, 1.5));
      expect(red(2), closeTo(t.pane.r * 255, 1));
      expect(red(3), red(2));
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'accent pixel changes stay in swatches, active capsules and now marks in $brightness',
      (tester) async {
        await pumpGallery(tester, size: const Size(1280, 800), brightness: brightness);
        final sheet = find.byKey(PrismGallery.contentKey);
        final baseline = await pixels(tester, sheet);
        await tester.tap(find.byTooltip('#0E7490'));
        await tester.pumpAndSettle();
        final changed = await pixels(tester, sheet);
        expect(
          tester.element(sheet).prism.accent,
          PrismAccents.custom('#0E7490').resolve(brightness).accent,
        );
        expect(changed.rgba.length, baseline.rgba.length);
        final allowed = <Rect>[];
        for (final element in find.byType(PrismPressable).evaluate()) {
          final w = element.widget as PrismPressable;
          if (w.selected == true || w.label == '默认黑') {
            allowed.add(tester.getRect(find.byWidget(w)).inflate(3));
          }
        }
        final axes = find.byType(DaylightAxis);
        final vertical = tester.getRect(axes.first);
        allowed.add(Rect.fromLTWH(vertical.left + 32, vertical.top - 3, vertical.width - 32, 24));
        allowed.add(tester.getRect(axes.last).inflate(2));
        final before = Uint32List.view(baseline.rgba.buffer);
        final after = Uint32List.view(changed.rgba.buffer);
        var differences = 0;
        for (var i = 0; i < before.length; i++) {
          if (before[i] == after[i]) continue;
          final p = Offset((i % baseline.width).toDouble(), (i ~/ baseline.width).toDouble());
          if (!allowed.any((rect) => rect.contains(p))) fail('Accent escaped to $p');
          differences++;
        }
        expect(differences, greaterThan(100));
        expect(differences / before.length, lessThan(.03));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
