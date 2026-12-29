import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase3_seed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  void shot(
    String name,
    String route, {
    bool mobile = false,
    bool dark = false,
    bool rail = false,
    bool narrow = false,
    String accent = 'mono',
    double scale = 1,
    double dpr = 1,
    String? click,
    bool stale = false,
  }) {
    testWidgets(
      'Prism 3 · $name',
      (tester) async {
        final shadows = debugDisableShadows;
        debugDisableShadows = false;
        final app = PhaseApp(tester);
        try {
          await app.start(
            route: route,
            populated: false,
            online: true,
            scale: scale,
            dpr: dpr,
            size: mobile
                ? const Size(390, 844)
                : narrow
                ? const Size(600, 760)
                : const Size(1280, 800),
            preferences: {
              'mode': dark ? 'dark' : 'light',
              'collapsed': rail,
              'accent': accent,
              if (accent == 'custom') 'customHex': '#097C83',
            },
            seed: (path, key, p) => seedPhase3(path, key, p, older: stale),
          );
          await app.settle(loops: 7);
          if (click != null) await app.click(keyOf(click));
          FocusManager.instance.primaryFocus?.unfocus();
          await app.settle(loops: 7);
          await app.waitForImages();
          expect(find.textContaining('暂时无法显示'), findsNothing);
          expect(find.textContaining('操作未完成'), findsNothing);
          if (route.startsWith('/graph')) expect(find.text(questionTitle), findsWidgets);
          if (route == '/assistant?tab=tasks') {
            expect(keyOf(narrow ? 'queue-asking' : 'reply-card'), findsOneWidget);
          }
          if (route.contains('later')) expect(keyOf('reply-field'), findsNothing);
          if (route.contains('done')) expect(find.text('已核对 · v1'), findsOneWidget);
          if (route.contains('soul')) expect(keyOf('telemetry'), findsOneWidget);
          if (route.contains('perms')) expect(keyOf('tool-search_memory'), findsOneWidget);
          if (route.contains('ledger')) expect(keyOf('event-w:tidy'), findsOneWidget);
          final boundary = tester.renderObject<RenderRepaintBoundary>(keyOf('phase2-root'));
          final image = await tester.runAsync(() => boundary.toImage(pixelRatio: dpr));
          try {
            await expectLater(image!, matchesGoldenFile('phase3/$name.png'));
          } finally {
            image?.dispose();
          }
          expect(tester.takeException(), isNull);
        } finally {
          await app.close();
          debugDisableShadows = shadows;
        }
      },
      variant: TargetPlatformVariant.only(mobile ? TargetPlatform.android : TargetPlatform.windows),
    );
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    shot('04-overview-$theme', '/graph', dark: dark);
    shot('04-overview-mobile-$theme', '/graph', dark: dark, mobile: true);
    shot('04-graph-$theme', '/graph?id=rest', dark: dark);
    shot('04-mobile-$theme', '/graph?id=rest', dark: dark, mobile: true);
    shot('05-ask-$theme', '/assistant?tab=tasks', dark: dark);
    shot('05-mobile-$theme', '/assistant?tab=tasks', dark: dark, mobile: true);
    shot('06-soul-$theme', '/assistant?tab=soul', dark: dark);
    shot('06-perms-$theme', '/assistant?tab=perms', dark: dark);
    shot('06-ledger-$theme', '/assistant?tab=ledger', dark: dark);
  }
  shot('04-cobalt', '/graph?id=rest', accent: 'cobalt');
  shot('04-custom', '/graph?id=rest', accent: 'custom', dark: true, rail: true);
  shot('04-list', '/graph?id=rest', click: 'graph-list-toggle');
  shot('04-narrow', '/graph?id=rest', narrow: true);
  shot('04-mobile-130', '/graph?id=rest', mobile: true, scale: 1.3);
  shot('04-150dpi', '/graph?id=rest', dpr: 1.5);
  shot('05-done', '/assistant?work=done');
  shot('05-condition', '/assistant?work=later');
  shot('05-older', '/assistant?tab=tasks', stale: true, click: 'older-drafts');
  shot('05-mobile-detail', '/assistant?work=asking', mobile: true);
  shot('05-narrow', '/assistant?tab=tasks', narrow: true);
  shot('06-soul-cobalt', '/assistant?tab=soul', accent: 'cobalt', rail: true);
  shot('06-perms-custom', '/assistant?tab=perms', accent: 'custom');
  shot('06-undo', '/assistant?tab=ledger', click: 'undo-w:tidy');
  shot('06-mobile-soul', '/assistant?tab=soul', mobile: true);
  shot('06-mobile-perms', '/assistant?tab=perms', mobile: true);
  shot('06-mobile-ledger', '/assistant?tab=ledger', mobile: true);
}
