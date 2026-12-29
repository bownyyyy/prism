import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/features/today/schedule.dart';
import 'package:prism_client/shell/desktop_shell.dart';
import 'package:prism_client/shell/mobile_shell.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    final desktop = platform == TargetPlatform.windows;
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets(
        'Prism 2 responsive matrix $scale×',
        (tester) async {
          final app = PhaseApp(tester);
          try {
            await app.start(
              size: Size(desktop ? 1280 : 390, 800),
              scale: scale,
              writing: true,
              ask: true,
            );
            for (final w
                in desktop
                    ? [470, 600, 839, 840, 1179, 1180, 1280, 1440]
                    : [320, 390, 599, 600, 840]) {
              final width = w.toDouble();
              final height = w == 470
                  ? 445.0
                  : w == 320
                  ? 600.0
                  : 760.0;
              tester.view.physicalSize = Size(width, height);
              final phone = !desktop && w < 600;
              app.go('/today');
              await app.settle(loops: 2);
              expect(
                find.byType(phone ? MobileShell : DesktopShell),
                findsOneWidget,
                reason: '$width',
              );
              expect(find.byType(SchedulePane), findsOneWidget);
              expect(tester.widget<SchedulePane>(find.byType(SchedulePane)).summary, w < 840);
              if (!phone) expect(tester.getSize(keyOf('sidebar')).width, w >= 1180 ? 216 : 58);
              for (final route in [
                if (w < 840) '/today?schedule=1' else '/today?focus=1',
                '/notes',
                '/notes/river',
                '/notes/river?ask=1',
                '/notes/write',
                '/settings',
                '/settings?tab=devices',
                '/settings?tab=conflicts',
                '/graph',
                '/assistant',
                '/assistant?tab=chat&chat=prism%3Amain',
                '/settings?tab=triage',
                '/collections/movies',
              ]) {
                app.go(route);
                await app.settle(loops: 2);
                expect(
                  tester.takeException(),
                  isNull,
                  reason: '$width × $height / $scale / $route',
                );
                if (w >= 1180 && route.contains('ask')) {
                  expect(tester.getSize(keyOf('sidebar')).width, 58);
                }
              }
              if (phone) {
                app.go('/today');
                await app.settle();
                await app.click(keyOf('voice-orb'));
                app.host.voice.say('听写预览', db: 6);
                tester.view.viewInsets = const FakeViewPadding(bottom: 296);
                await app.settle(loops: 2);
                await app.click(find.byTooltip('收起听写'));
                expect(keyOf('mobile-dock'), findsNothing);
                await app.settle(loops: 2);
                tester.view.resetViewInsets();
              }
            }
          } finally {
            tester.view.resetViewInsets();
            await app.close();
          }
        },
        variant: TargetPlatformVariant.only(platform),
        timeout: const Timeout(Duration(minutes: 4)),
      );
    }
  }
}
