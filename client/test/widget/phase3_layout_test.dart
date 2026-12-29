import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/graph/inspector.dart';
import 'package:prism_client/features/collections/collections.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase3_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  for (final mobile in [false, true]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      phase3Test(
        'Phase 3 responsive body, controls and enlarged type $scale×',
        (a, t) async {
          for (final width
              in mobile
                  ? [320, 349, 350, 390, 599, 600, 840]
                  : [470, 600, 718, 839, 840, 940, 1179, 1180, 1280, 1440]) {
            final h = width == 470
                ? 445.0
                : width <= 350
                ? 600.0
                : 800.0;
            t.view.physicalSize = Size(width.toDouble(), h);
            final phone = mobile && width < 600;
            Rect? orb;
            for (final route in [
              '/graph',
              '/graph?id=rest',
              '/assistant',
              '/assistant?tab=tasks',
              '/assistant?work=asking',
              '/assistant?work=later',
              '/assistant?work=done',
              '/assistant?tab=soul',
              '/assistant?tab=perms',
              '/assistant?tab=ledger',
              '/collections/movies',
            ]) {
              a.go(route);
              await a.settle(loops: 4);
              expect(t.takeException(), isNull, reason: '$route $width × $h');
              if (route == '/graph' && scale <= 1.6) {
                expect(find.byType(GraphOverviewCanvas), findsOneWidget);
              }
              if (route == '/graph?id=rest') {
                if (scale >= 1.3) {
                  if (find.byType(GraphList).evaluate().isEmpty) {
                    await t.scrollUntilVisible(
                      find.byType(GraphList),
                      300,
                      scrollable: find
                          .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
                          .first,
                    );
                    await a.settle();
                  }
                  expect(find.byType(GraphList), findsOneWidget);
                  expect(find.byType(GraphCanvas), findsNothing);
                } else {
                  expect(find.byType(GraphCanvas), findsOneWidget);
                }
              }
              if (route.contains('later')) expect(keyOf('work-send'), findsNothing);
              if (route.contains('perms')) expect(find.byType(PrismSwitch), findsNWidgets(17));
              if (route.contains('soul')) expect(keyOf('soul-name'), findsOneWidget);
              if (route.contains('ledger')) {
                expect(keyOf('event-w:done'), findsOneWidget);
                await a.click(keyOf('event-w:done'));
                expect(find.textContaining('执行失败'), findsNothing);
              }
              if (route.contains('collections')) {
                expect(find.byType(CollectionScreen), findsOneWidget);
              }
              if (phone && !Uri.parse(route).showMobileDock) {
                expect(keyOf('voice-orb'), findsNothing);
                expect(keyOf('mobile-dock'), findsNothing);
              } else if (phone) {
                orb ??= t.getRect(keyOf('voice-orb'));
                expect(t.getRect(keyOf('voice-orb')), orb);
                expect(t.getRect(keyOf('mobile-dock')).right + 9, orb.left);
              }
            }
          }
        },
        mobile: mobile,
        scale: scale,
        route: '/graph',
        older: true,
        crowded: true,
      );
    }
  }
  phase3Test(
    'Phase 3 phone IME keeps answer reachable at 200 percent',
    (a, t) async {
      try {
        await a.text(fieldWithin('reply-field'), '检查输入法下方的回答');
        t.view.viewInsets = const FakeViewPadding(bottom: 321);
        await a.settle();
        expect(keyOf('voice-orb'), findsNothing);
        await t.ensureVisible(keyOf('work-send'));
        await a.settle();
        expect(t.getRect(keyOf('work-send')).bottom, lessThanOrEqualTo(844 - 321));
      } finally {
        t.view.resetViewInsets();
      }
    },
    mobile: true,
    route: '/assistant?work=asking',
    scale: 2,
  );
}
