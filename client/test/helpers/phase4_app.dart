import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/view_definition.dart';
import 'package:prism_client/shell/ui.dart';

import 'phase2_app.dart';
import 'phase4_seed.dart';

export 'phase2_app.dart' show PhaseApp, keyOf;
export 'phase3_app.dart' show fieldWithin;
export 'phase4_seed.dart';

Finder menuOption(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is PrismActionList || widget is PopupMenuItem<PrismActionItem>,
  ),
  matching: find.text(label),
);

Finder viewTab(String title) =>
    find.descendant(of: find.byType(Segments), matching: find.text(title));

void phase4Test(
  String name,
  Future<void> Function(PhaseApp, WidgetTester) run, {
  bool mobile = false,
  double scale = 1,
  String kind = 'list',
  Size? size,
  bool guards = false,
  bool links = false,
  int extra = 0,
  String? route,
  bool empty = false,
  bool allowLoopback = false,
}) {
  testWidgets(
    '03 $name',
    (t) async {
      final a = PhaseApp(t, allowLoopback: allowLoopback);
      try {
        await a.start(
          route: route ?? route4(kind),
          scale: scale,
          populated: false,
          size: size ?? (mobile ? const Size(390, 844) : const Size(1280, 800)),
          seed: empty
              ? null
              : (path, key, p) =>
                    seedPhase4(path, key, p, guards: guards, extra: extra, links: links),
        );
        await run(a, t);
      } finally {
        await a.close();
      }
    },
    variant: TargetPlatformVariant.only(mobile ? TargetPlatform.android : TargetPlatform.windows),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

extension Phase4 on PhaseApp {
  Future<void> visit(String kind) async {
    go(route4(kind));
    await settle();
  }

  Future<CollectionData> sheet(String kind) async {
    final uri = Uri.parse(route4(kind));
    return (await request<CollectionData?>(
      LoadCollection((id: uri.pathSegments.last, view: uri.queryParameters['view'])),
    ))!;
  }

  Future<PrismObject> item(String id) async => (await request<PrismObject?>(GetObject(id)))!;
  Future<void> waitFor(Finder finder, {int max = 40}) async {
    for (var i = 0; i < max; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await settle(loops: 2);
    }
    expect(finder, findsWidgets);
  }

  Future<void> checkClean() async {
    expect((await request(const GetStatus())).pending, 0);
    expect(await request(const GetConflicts()), isEmpty);
    expect(projection, anyOf(Projection.android, Projection.desktop));
  }
}
