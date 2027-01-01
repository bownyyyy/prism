import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase4_app.dart';
import '../helpers/phase4_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  void shot(
    String kind, {
    bool mobile = false,
    bool dark = false,
    bool rail = false,
    bool narrow = false,
    String accent = 'mono',
    double dpr = 1,
    double scale = 1,
    String? name,
    Future<void> Function(PhaseApp, WidgetTester)? prepare,
  }) {
    final id = name ?? '03-$kind-${mobile ? 'mobile-' : ''}${dark ? 'dark' : 'light'}';
    testWidgets(
      'Prism 4 · $id',
      (t) async {
        final old = debugDisableShadows;
        debugDisableShadows = false;
        final a = PhaseApp(t, allowLoopback: kind == 'coffee');
        final service = CollectionService();
        try {
          await a.start(
            route: route4(kind),
            populated: false,
            online: true,
            dpr: dpr,
            scale: scale,
            size: mobile
                ? const Size(390, 844)
                : narrow
                ? const Size(600, 760)
                : const Size(1280, 800),
            preferences: {
              'mode': dark ? 'dark' : 'light',
              'accent': accent,
              'collapsed': rail,
              if (accent == 'custom') 'customHex': '#087C83',
            },
            seed: (path, key, p) => seedPhase4(path, key, p),
          );
          if (kind == 'coffee') {
            await t.runAsync(() => service.open(a, plugin: true, other: false));
            await a.waitFor(find.text('1 : 16.0'));
            await a.waitFor(find.text('1 : 15.7'));
            expect(find.text('已验证'), findsOneWidget);
          }
          if (kind == 'topic') await a.waitFor(find.byType(Image));
          if (kind == 'graph') await a.waitFor(keyOf('graph-center'));
          if (kind == 'extensions') await a.waitFor(find.text('声明与源码 · 只读'));
          if (trailViewNames.containsKey(kind)) expect(keyOf('renderer-$kind'), findsOneWidget);
          if (prepare != null) await prepare(a, t);
          FocusManager.instance.primaryFocus?.unfocus();
          await a.settle(loops: 9);
          await a.waitForImages();
          expect(find.textContaining('暂时无法显示'), findsNothing);
          expect(find.textContaining('操作未完成'), findsNothing);
          final boundary = t.renderObject<RenderRepaintBoundary>(keyOf('phase2-root'));
          final image = await t.runAsync(() => boundary.toImage(pixelRatio: dpr));
          try {
            await expectLater(image!, matchesGoldenFile('phase4/$id.png'));
          } finally {
            image?.dispose();
          }
          expect(t.takeException(), isNull);
        } finally {
          await a.close();
          await t.runAsync(service.close);
          debugDisableShadows = old;
        }
      },
      variant: TargetPlatformVariant.only(mobile ? TargetPlatform.android : TargetPlatform.windows),
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  for (final dark in [false, true]) {
    for (final kind in ['films', 'coffee', 'topic']) {
      shot(kind, dark: dark);
    }
    for (final kind in ['films', 'coffee', 'topic', 'board']) {
      shot(kind, dark: dark, mobile: true);
    }
  }
  for (final kind in [
    'list',
    'form',
    'timeline',
    'calendar',
    'board',
    'compare',
    'graph',
    'chart',
    'map',
    'extensions',
    'hub',
  ]) {
    shot(kind);
  }
  shot('films', rail: true, accent: 'cobalt', name: '03-films-rail-cobalt');
  shot('coffee', rail: true, accent: 'custom', dark: true, name: '03-coffee-rail-custom');
  shot('topic', narrow: true, name: '03-topic-narrow');
  shot('films', dpr: 1.5, name: '03-films-150dpi');
  shot('chart', mobile: true, scale: 1.3, name: '03-chart-mobile-130');
  shot('form', mobile: true, dark: true, name: '03-form-mobile-dark');
  shot('hub', mobile: true);
  shot('extensions', mobile: true, dark: true, name: '03-extensions-mobile-dark');
  shot(
    'coffee',
    mobile: true,
    name: '03-coffee-mobile-computed',
    prepare: (a, t) async {
      final fixed = t.getRect(keyOf('frozen-header'));
      await a.click(keyOf('show-calculation'));
      await a.settle();
      expect(t.getRect(keyOf('frozen-header')), fixed);
      expect(find.text('1 : 16.0').hitTestable(), findsWidgets);
    },
  );
  shot(
    'coffee',
    mobile: true,
    dark: true,
    name: '03-coffee-mobile-cards-dark',
    prepare: (a, t) async {
      await a.click(find.text('卡片'));
      await a.waitFor(find.text('1 : 16.0').hitTestable());
    },
  );
  shot(
    'topic',
    mobile: true,
    name: '03-topic-mobile-citations',
    prepare: (a, t) async {
      await t.drag(keyOf('original-quote'), const Offset(0, -410));
      await a.settle(loops: 10);
      expect(keyOf('cite-cloud').hitTestable(), findsOneWidget);
    },
  );
  shot('board', mobile: true, scale: 2, name: '03-board-mobile-200');
  shot('calendar', mobile: true, name: '03-calendar-mobile-light');
  shot('map', mobile: true, dark: true, name: '03-map-mobile-dark');
}
