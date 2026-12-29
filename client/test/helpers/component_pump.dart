import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_tokens.dart';

Future<void> pumpComponent(
  WidgetTester tester,
  Widget child, {
  double width = 520,
  double textScale = 1,
  bool reduced = false,
  bool dark = false,
  PrismAccents accent = PrismAccents.cobalt,
}) async {
  final t = PrismTokens.forBrightness(dark ? Brightness.dark : Brightness.light, accents: accent);
  await tester.pumpWidget(
    MaterialApp(
      theme: t.themeData().copyWith(platform: TargetPlatform.windows),
      themeAnimationDuration: Duration.zero,
      home: MediaQuery(
        data: MediaQueryData(
          disableAnimations: reduced,
          textScaler: TextScaler.linear(textScale),
          size: const Size(800, 600),
        ),
        child: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: width,
              child: Align(alignment: Alignment.topLeft, child: child),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> tapText(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pumpAndSettle();
}
