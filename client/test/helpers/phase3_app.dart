import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/components/prism_pickers.dart';
import 'package:prism_client/domain/models/prism_object.dart';

import 'phase2_app.dart';
import 'phase3_seed.dart';

export 'phase2_app.dart';
export 'phase3_seed.dart';

void phase3Test(
  String name,
  Future<void> Function(PhaseApp app, WidgetTester tester) verify, {
  String route = '/assistant?tab=tasks',
  bool mobile = false,
  bool dark = false,
  bool crowded = false,
  bool older = false,
  bool noQuestions = false,
  bool future = false,
  bool reduced = true,
  double scale = 1,
  Size? size,
  String? mismatch,
  Json? semantic,
}) {
  testWidgets(
    name,
    (t) async {
      final app = PhaseApp(t);
      try {
        await app.start(
          route: route,
          online: true,
          populated: false,
          scale: scale,
          reduced: reduced,
          size: size ?? (mobile ? const Size(390, 844) : const Size(1280, 800)),
          preferences: {'mode': dark ? 'dark' : 'light'},
          seed: (path, key, p) => seedPhase3(
            path,
            key,
            p,
            crowded: crowded,
            older: older,
            noQuestions: noQuestions,
            mismatch: mismatch,
            semantic: semantic,
            time: future ? DateTime.now().add(const Duration(days: 2)) : null,
          ),
        );
        await app.settle(loops: 4);
        await verify(app, t);
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(mobile ? TargetPlatform.android : TargetPlatform.windows),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Finder fieldWithin(String id) => find.descendant(of: keyOf(id), matching: find.byType(TextField));

Future<void> pickDateTime(PhaseApp app, String key, DateTime value) async {
  final t = app.tester;
  await app.click(keyOf(key));
  for (final time in [false, true]) {
    final wheel = find.byType(PrismDateTimePicker);
    expect(t.widget<PrismDateTimePicker>(wheel).time, time);
    t.widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker)).onDateTimeChanged(value);
    await t.pump();
    final ok = MaterialLocalizations.of(t.element(wheel)).okButtonLabel;
    await app.click(find.descendant(of: wheel, matching: find.text(ok)));
  }
}
