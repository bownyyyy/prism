import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/graph/inspector.dart';
import 'package:prism_client/features/notes/reading.dart';
import 'package:prism_client/shell/ui.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase3_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  for (final dark in [false, true]) {
    phase3Test(
      '04 opaque node interiors on actual painted edges · ${dark ? 'dark' : 'light'}',
      (app, t) async {
        final tkn = t.element(keyOf('graph-center')).prism;
        final frame = t.renderObject<RenderRepaintBoundary>(keyOf('phase2-root'));
        final bytes = await t.runAsync(() async {
          final shot = await frame.toImage();
          try {
            return await shot.toByteData(format: ui.ImageByteFormat.rawRgba);
          } finally {
            shot.dispose();
          }
        });
        for (final (key, color) in [
          ('graph-face-rest-center', tkn.elevated),
          ('graph-face-river-answers', tkn.elevated),
          ('graph-face-quote-references', tkn.elevated),
          ('graph-face-dinner-contradicts', tkn.elevated),
        ]) {
          final c = t.widget<Container>(keyOf(key));
          final surface = c.decoration! as BoxDecoration;
          expect(surface.color?.a, 1.0);
          expect(surface.color, color);
          final rect = t.getRect(keyOf(key));
          final x = rect.center.dx.round(), y = rect.top.round() + 5;
          final offset = (1280 * y + x) * 4;
          final value = color.toARGB32();
          expect(bytes!.buffer.asUint8List(offset, 4), [
            (value >> 16) & 255,
            (value >> 8) & 255,
            value & 255,
            255,
          ], reason: key);
        }
        expect(keyOf('node-candidate'), findsOneWidget);
        expect(find.text('AI 发现的关联'), findsOneWidget);
        expect(keyOf('node-refused'), findsNothing);
        expect(keyOf('node-stale'), findsNothing);
        expect(find.byType(GraphNode), findsNWidgets(6));
      },
      route: '/graph?id=rest',
      dark: dark,
    );
  }

  phase3Test(
    '04 accepted only, six per kind and complete overflow via list',
    (app, t) async {
      final graph = await app.request(const GetNeighborhood('rest'));
      expect(graph.totals, {'answers': 10, 'supports': 1, 'references': 1, 'contradicts': 1});
      expect(graph.groups['answers'], hasLength(6));
      expect(graph.list, isEmpty);
      expect(find.byType(GraphNode), findsNWidgets(7));
      final rects = find
          .byType(GraphNode)
          .evaluate()
          .map((e) => t.getRect(find.byWidget(e.widget)))
          .toList();
      for (final (i, rect) in rects.indexed) {
        for (final other in rects.skip(i + 1)) {
          expect(rect.overlaps(other), isFalse);
        }
      }
      await app.click(keyOf('graph-list-toggle'));
      expect(find.byType(GraphList), findsOneWidget);
      expect(find.text('回答 · 10'), findsOneWidget);
      expect(keyOf('list-more-edge-8'), findsOneWidget);
      expect(keyOf('list-deleted-edge'), findsNothing);
      expect(keyOf('list-candidate'), findsNothing);
      expect(keyOf('list-stale'), findsNothing);
    },
    route: '/graph?id=rest',
    crowded: true,
  );

  phase3Test(
    '04 keyboard pan, zoom, re-center, Escape and Home, graph to reading paper',
    (app, t) async {
      final camera = t.widget<InteractiveViewer>(keyOf('graph-viewer')).transformationController!;
      await app.key(LogicalKeyboardKey.arrowRight, ctrl: false);
      expect(camera.value.getTranslation().x, 36);
      await app.key(LogicalKeyboardKey.arrowUp, ctrl: false);
      expect(camera.value.getTranslation().y, -36);
      await app.key(LogicalKeyboardKey.equal, ctrl: false, shift: true);
      expect(camera.value.getMaxScaleOnAxis(), closeTo(1.2, .001));
      await app.key(LogicalKeyboardKey.minus, ctrl: false);
      expect(camera.value.getMaxScaleOnAxis(), closeTo(1, .001));
      await app.key(LogicalKeyboardKey.home, ctrl: false);
      expect(camera.value.isIdentity(), isTrue);
      await app.click(keyOf('node-river-edge'));
      expect(keyOf('graph-face-river-center'), findsOneWidget);
      expect(app.path, contains('trail=rest'));
      await app.key(LogicalKeyboardKey.escape, ctrl: false);
      expect(keyOf('graph-face-rest-center'), findsOneWidget);
      await app.click(keyOf('node-quote-edge'));
      await app.click(keyOf('node-quote-edge'));
      await app.key(LogicalKeyboardKey.home, ctrl: false);
      expect(app.path, '/graph?id=rest');
      await app.click(keyOf('graph-center'));
      await app.click(keyOf('inspect-river-edge'));
      await app.click(keyOf('graph-open'));
      expect(app.path, '/notes/river');
      expect(find.byType(ReadingPaper), findsOneWidget);
      expect(
        find.descendant(
          of: keyOf('paper-scroll'),
          matching: find.textContaining('桥洞底下', findRichText: true),
        ),
        findsOneWidget,
      );
    },
    route: '/graph?id=rest',
    reduced: false,
  );

  phase3Test(
    '04 version-pinned link, reject persists and cannot reappear in reverse after reopen',
    (app, t) async {
      await app.click(keyOf('graph-add'));
      await app.click(keyOf('choose-link'));
      await app.text(fieldWithin('object-search'), '七月正午');
      await app.click(keyOf('pick-sea'));
      await app.click(find.text('确认添加'));
      final graph = await app.request(const GetNeighborhood('rest'));
      final link = graph.groups['related_to']!.single.relation;
      expect(link.evidence.map((r) => r.id), containsAll(['sea', 'rest']));
      expect(link.evidence.map((r) => r.v), everyElement(1));
      expect(link.status, 'accepted');
      await t.ensureVisible(keyOf('inspect-${link.id}'));
      await app.settle();
      await t.longPress(keyOf('inspect-${link.id}'));
      await app.settle();
      await app.click(find.text('移除联系'));
      await app.click(find.text('确认移除'));
      expect(keyOf('node-${link.id}'), findsNothing);
      await app.restart(route: '/graph?id=rest');
      expect((await app.request(GetObject(link.id)))?.status, 'rejected');
      expect((await app.request(const GetNeighborhood('sea'))).count, 0);
      await t.runAsync(() async {
        await expectLater(
          app.worker.send(
            const LinkObjects(SourceRef('sea', v: 1), SourceRef('rest', v: 1), 'related_to'),
          ),
          throwsA(isA<WorkerFailure>()),
        );
      });
      expect((await app.request(const GetNeighborhood('rest'))).count, 4);
    },
    route: '/graph?id=rest',
  );

  phase3Test('04 create a real question, search and open Wiki in notes', (app, t) async {
    for (final name in ['问题', 'Wiki']) {
      await app.click(find.text('新建'));
      if (name == 'Wiki') await app.click(find.text('Wiki'));
      await app.text(fieldWithin('knowledge-title'), '我的$name');
      await app.click(find.text('创建'));
      final id = Uri.parse(app.path).queryParameters['id']!;
      expect((await app.request(GetObject(id)))?.type, name == '问题' ? 'question' : 'wiki');
      expect(find.text('我的$name'), findsWidgets);
    }
    await app.click(find.text('搜索'));
    await app.text(fieldWithin('object-search'), '我的Wiki');
    await app.click(keyOf('pick-${Uri.parse(app.path).queryParameters['id']}'));
    expect(find.byType(Dialog), findsNothing);
    await app.click(keyOf('graph-open'));
    expect(app.path, startsWith('/notes/'));
    expect(find.text('我的Wiki'), findsWidgets);
  }, route: '/graph?id=rest');

  phase3Test(
    '04 handset zoom and return via bottom preview',
    (app, t) async {
      final viewer = keyOf('graph-viewer');
      expect(keyOf('graph-preview'), findsOneWidget);
      final controller = t.widget<InteractiveViewer>(viewer).transformationController!;
      final center = t.getCenter(viewer);
      final p1 = await t.startGesture(center - const Offset(36, 0));
      final p2 = await t.startGesture(center + const Offset(36, 0));
      await p1.moveBy(const Offset(-35, 2));
      await p2.moveBy(const Offset(35, -2));
      await t.pump();
      await p1.moveBy(const Offset(-15, 0));
      await p2.moveBy(const Offset(15, 0));
      await p1.up();
      await p2.up();
      await app.settle();
      expect(controller.value.getMaxScaleOnAxis(), greaterThan(1));
      await app.click(find.byTooltip('回到中心'));
      expect(controller.value.isIdentity(), isTrue);
      await app.click(keyOf('node-counter-edge'));
      expect(keyOf('graph-face-dinner-center'), findsOneWidget);
      await t.binding.handlePopRoute();
      await app.settle();
      expect(keyOf('graph-face-rest-center'), findsOneWidget);
      await app.click(keyOf('graph-list-toggle'));
      expect(find.byType(GraphList), findsOneWidget);
    },
    route: '/graph?id=rest',
    mobile: true,
  );

  for (final scale in [1.3, 2.0]) {
    phase3Test(
      '04 large type $scale automatically selects grouped readable list',
      (app, t) async {
        expect(keyOf('graph-viewer'), findsNothing);
        await t.scrollUntilVisible(
          keyOf('list-counter-edge'),
          300,
          scrollable: find
              .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
              .first,
        );
        await app.settle();
        expect(find.byType(GraphList), findsOneWidget);
        expect(keyOf('list-counter-edge'), findsOneWidget);
        expect(find.text(contradictionTitle), findsOneWidget);
        expect(t.widget<Text>(find.text(contradictionTitle)).maxLines, isNull);
      },
      route: '/graph?id=rest',
      scale: scale,
      mobile: true,
    );
  }
}
