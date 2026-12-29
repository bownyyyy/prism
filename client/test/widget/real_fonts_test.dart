import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/prism_typography.dart';

import '../helpers/golden_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  double width(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final result = painter.width;
    painter.dispose();
    return result;
  }

  testWidgets('all Sans weights give equal-width digits and proportional Latin', (tester) async {
    for (final weight in [FontWeight.w400, FontWeight.w500, FontWeight.w600]) {
      final style = PrismTypography.metric(32, weight: weight);
      final figure = width('0', style);
      for (var d = 1; d <= 9; d++) {
        expect(width('$d', style), closeTo(figure, .01));
      }
      expect(figure, lessThan(24));
      expect(width('11:11', style), closeTo(width('20:08', style), .01));
      expect(width('ii', style), lessThan(width('WW', style)));
      expect(width('日', style), closeTo(32, .1));
    }
    expect(width('Prism', PrismTypography.brand), inInclusiveRange(48, 65));
  });

  testWidgets(
    'rasterized Chinese glyphs are distinct with internal whitespace and real weight changes',
    (tester) async {
      Future<List<int>> ink(TextStyle style, String value) async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final text = TextPainter(
          text: TextSpan(
            text: value,
            style: style.copyWith(color: Colors.black),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        text.paint(canvas, const Offset(3, 3));
        text.dispose();
        final picture = recorder.endRecording();
        final result = await tester.runAsync(() async {
          final image = await picture.toImage(60, 82);
          final bytes = await image.toByteData();
          image.dispose();
          return [for (var i = 3; i < bytes!.lengthInBytes; i += 4) bytes.getUint8(i)];
        });
        picture.dispose();
        return result!;
      }

      int area(List<int> pixels) => pixels.reduce((a, b) => a + b);
      final medium = await ink(PrismTypography.serif(52, weight: FontWeight.w500), '今');
      final bold = await ink(PrismTypography.serif(52), '今');
      final date = await ink(PrismTypography.serif(52), '日');
      final sans = await ink(PrismTypography.ui(52), '今');
      final sansMedium = await ink(PrismTypography.ui(52, weight: FontWeight.w500), '今');
      final sansBold = await ink(PrismTypography.ui(52, weight: FontWeight.w600), '今');
      for (final sample in [medium, bold, date, sans, sansMedium, sansBold]) {
        expect(area(sample), inInclusiveRange(100 * 255, 1550 * 255));
      }
      expect(date, isNot(orderedEquals(bold)));
      expect(sans, isNot(orderedEquals(medium)));
      expect(area(bold), greaterThan(area(medium)));
      expect(area(sansMedium), greaterThan(area(sans)));
      expect(area(sansBold), greaterThan(area(sansMedium)));
    },
  );

  testWidgets('each bundled family also ships its OFL text', (tester) async {
    for (final file in ['noto-sans-sc-OFL.txt', 'noto-serif-sc-OFL.txt', 'OFL-gelasio.txt']) {
      final license = await rootBundle.loadString('assets/fonts/LICENSES/$file');
      expect(license, contains('SIL OPEN FONT LICENSE Version 1.1'));
    }
  });
}
