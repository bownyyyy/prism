import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/features/notes/notes.dart';
import 'package:prism_client/features/today/assistant.dart';
import 'package:prism_client/shell/command_palette.dart';
import 'package:prism_client/shell/ui.dart';

import '../helpers/component_pump.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  testWidgets(
    'both sidebar icons stay mounted and neither tile flashes during selection',
    (t) async {
      final app = PhaseApp(t);
      try {
        await app.start(reduced: false);
        Finder icon(PrismIcons name) => find.descendant(
          of: keyOf('sidebar'),
          matching: find.byWidgetPredicate((w) => w is PrismIcon && w.icon == name),
        );
        final today = icon(PrismIcons.today), notes = icon(PrismIcons.notes);
        final oldIcon = t.element(today), newIcon = t.element(notes);
        final oldLabel = t.element(keyOf('label-/today'));
        final newLabel = t.element(keyOf('label-/notes'));
        final tokens = oldIcon.prism;
        double luminance(Finder finder) {
          final boxes = t.widgetList<DecoratedBox>(
            find.ancestor(of: finder, matching: find.byType(DecoratedBox)),
          );
          final fill = boxes
              .where((box) => box.position == DecorationPosition.background)
              .map((box) => box.decoration)
              .whereType<BoxDecoration>()
              .firstWhere((d) => d.color != null)
              .color!;
          return Color.alphaBlend(fill, tokens.shell).computeLuminance();
        }

        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        final target = t.getCenter(notes);
        await mouse.moveTo(target);
        await app.settle();
        final idle = luminance(notes);
        await mouse.down(target);
        await t.pump(const Duration(milliseconds: 140));
        await t.pump(const Duration(milliseconds: 120));
        final pressed = luminance(notes);
        await mouse.up();
        await t.pump();
        final frames = <double>[];
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 16));
          expect(t.element(today), same(oldIcon));
          expect(t.element(notes), same(newIcon));
          expect(t.element(keyOf('label-/today')), same(oldLabel));
          expect(t.element(keyOf('label-/notes')), same(newLabel));
          if (i == 1) {
            for (final icon in [today, notes]) {
              final color = t.widget<PrismIcon>(icon).color;
              expect(color, isNot(anyOf(tokens.ink1, tokens.ink2)));
            }
          }
          frames.add(luminance(notes));
        }
        expect(app.path, '/notes');
        expect([pressed, ...frames], everyElement(greaterThanOrEqualTo(idle - .005)));
        await app.key(LogicalKeyboardKey.keyB);
        await app.click(keyOf('nav-/today'));
        expect(app.path, '/today');
        expect(t.element(today), same(oldIcon));
        expect(t.element(notes), same(newIcon));
        await app.key(LogicalKeyboardKey.keyB);
        expect(t.element(keyOf('label-/today')), same(oldLabel));
        expect(t.element(keyOf('label-/notes')), same(newLabel));
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final reduced in [false, true]) {
    testWidgets(
      'desktop transitions affect only the page and press release, reduced=$reduced',
      (t) async {
        final app = PhaseApp(t);
        try {
          await app.start(reduced: reduced);
          final side = t.getRect(keyOf('sidebar'));
          final c = find.byTooltip('折叠侧栏');
          final down = await t.startGesture(t.getCenter(c));
          await t.pump(const Duration(milliseconds: 110));
          await t.pump(PrismMotion.press);
          final scale = find.descendant(of: c, matching: find.byType(AnimatedScale)).first;
          expect(t.widget<AnimatedScale>(scale).scale, .985);
          expect(
            t.widget<AnimatedScale>(scale).duration,
            reduced ? Duration.zero : PrismMotion.press,
          );
          await down.cancel();
          await t.pump();
          expect(t.widget<AnimatedScale>(scale).scale, 1);
          app.go('/notes');
          await t.pump();
          // The navigator measures an incoming route offstage on the first frame.
          await t.pump();
          final notes = find.byType(NotesScreen);
          final route = ModalRoute.of(t.element(notes))!;
          expect(route.transitionDuration, reduced ? Duration.zero : PrismMotion.desktopPage);
          if (!reduced) {
            final fade = find.ancestor(of: notes, matching: find.byType(FadeTransition)).first;
            double opacity() => t.widget<FadeTransition>(fade).opacity.value;
            expect(opacity(), closeTo(.92, .001));
            await t.pump(const Duration(milliseconds: 48));
            expect(opacity(), inExclusiveRange(.92, 1.0));
            expect(t.getRect(keyOf('sidebar')), side);
            await t.pump(PrismMotion.desktopPage);
            expect(opacity(), 1);
          }
          expect(t.getRect(keyOf('sidebar')), side);
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('sliding segment thumb follows unequal labels, reduced=$reduced', (t) async {
      var index = 0;
      await pumpComponent(
        t,
        RepaintBoundary(
          key: const ValueKey('segments'),
          child: StatefulBuilder(
            builder: (context, setState) => Segments(
              items: const ['任务', '身份与记忆', '权限与工具'],
              inverse: true,
              index: index,
              onSelect: (i) => setState(() => index = i),
            ),
          ),
        ),
        reduced: reduced,
      );
      final panel = t.renderObject<RenderRepaintBoundary>(keyOf('segments'));
      // Sample above the text so this verifies the painted pill, including
      // its motion between unequal intrinsic widths, independent of glyphs.
      Future<int> left() async => (await t.runAsync(() async {
        final image = await panel.toImage();
        try {
          final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          return List.generate(image.width, (i) => i).firstWhere(
            (x) =>
                pixels.getUint8((image.width * 6 + x) * 4) < 80 &&
                pixels.getUint8((image.width * 6 + x) * 4 + 3) > 200,
          );
        } finally {
          image.dispose();
        }
      }))!;
      final start = await left();
      await t.tap(find.text('权限与工具'));
      await t.pump();
      final first = await left();
      await t.pump(const Duration(milliseconds: 36));
      final moving = await left();
      await t.pump(PrismMotion.selection);
      final end = await left();
      expect(end, greaterThan(start + 90));
      if (reduced) {
        expect(first, end);
        expect(moving, end);
      } else {
        expect(first, start);
        expect(moving, inExclusiveRange(start, end));
      }
    });

    testWidgets(
      'palette drop, arrow selection, dialog and scrim, reduced=$reduced',
      (t) async {
        final app = PhaseApp(t);
        try {
          await app.start(reduced: reduced);
          final root = t.element(keyOf('sidebar'));
          unawaited(openPalette(root));
          await t.pump();
          final palette = keyOf('palette');
          final top = t.getTopLeft(palette).dy;
          Finder scales(Finder target) =>
              find.ancestor(of: target, matching: find.byType(ScaleTransition));
          double opacity(Finder target) => t
              .widget<FadeTransition>(
                find.ancestor(of: target, matching: find.byType(FadeTransition)).first,
              )
              .opacity
              .value;
          if (!reduced) {
            expect(t.widget<ScaleTransition>(scales(palette).first).scale.value, .975);
            expect(opacity(palette), 0);
            await t.pump(const Duration(milliseconds: 45));
            expect(opacity(palette), inExclusiveRange(0, 1));
          } else {
            expect(scales(palette), findsNothing);
          }
          await t.pump(PrismMotion.dialog);
          final settled = t.getTopLeft(palette).dy;
          expect(settled - top, closeTo(reduced ? 0 : 6, .01));
          final highlight = keyOf('palette-selection');
          final y = t.getTopLeft(highlight).dy;
          await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await t.pump();
          await t.pump(const Duration(milliseconds: 32));
          final mid = t.getTopLeft(highlight).dy;
          expect(mid, reduced ? equals(y + 40) : inExclusiveRange(y, y + 40));
          await t.pump(PrismMotion.hover);
          expect(t.getTopLeft(highlight).dy, y + 40);
          await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await app.settle();
          expect(t.getTopLeft(highlight).dy, y);
          await app.key(LogicalKeyboardKey.escape, ctrl: false);
          expect(find.byType(CommandPalette), findsNothing);
          unawaited(sheetDialog<void>(root, const Text('添加日程')));
          await t.pump();
          final dialog = find.byType(Dialog);
          final route = ModalRoute.of(t.element(dialog))!;
          double scrim() => t
              .widgetList<ModalBarrier>(find.byType(ModalBarrier))
              .map((barrier) => barrier.color?.a ?? 0.0)
              .fold<double>(0, (a, b) => a > b ? a : b);
          if (reduced) {
            expect(route.animation!.value, 1);
            expect(scales(dialog), findsNothing);
          } else {
            expect(t.widget<ScaleTransition>(scales(dialog).first).scale.value, .96);
            await t.pump(const Duration(milliseconds: 60));
            expect(opacity(dialog), inExclusiveRange(0, 1));
            expect(scrim(), inExclusiveRange(0, .14));
          }
          await t.pump(PrismMotion.dialog);
          expect(scrim(), closeTo(.14, .005));
          await t.binding.handlePopRoute();
          await app.settle();
          expect(dialog, findsNothing);
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'narrow desktop drawer slides and closes on scrim, reduced=$reduced',
      (t) async {
        final app = PhaseApp(t);
        try {
          await app.start(size: const Size(600, 760), reduced: reduced);
          await t.tap(find.byTooltip('展开侧栏'));
          await t.pump();
          final drawer = keyOf('sidebar-drawer');
          await t.pump(const Duration(milliseconds: 58));
          expect(t.getTopLeft(drawer).dx, reduced ? equals(0) : inExclusiveRange(-216, 0));
          await t.pump(PrismMotion.drawer);
          expect(t.getTopLeft(drawer).dx, 0);
          await t.tapAt(const Offset(468, 280));
          await t.pump();
          if (!reduced) {
            await t.pump(const Duration(milliseconds: 50));
            expect(t.getTopLeft(drawer).dx, inExclusiveRange(-216, 0));
            await t.pump(PrismMotion.drawer);
          }
          expect(drawer, findsNothing);
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'focus and Ask keep content mounted without squeezing a pane, reduced=$reduced',
      (t) async {
        final app = PhaseApp(t);
        try {
          await app.start(reduced: reduced);
          final assistant = find.byType(AssistantPane);
          final before = t.element(assistant);
          final width = t.getSize(assistant).width;
          app.go('/today?focus=1');
          await t.pump();
          await t.pump(const Duration(milliseconds: 55));
          final middle = t.getSize(assistant).width;
          await app.settle();
          final expanded = t.getSize(assistant).width;
          expect(middle, reduced ? equals(expanded) : inExclusiveRange(width, expanded));
          expect(t.element(assistant), same(before));
          app.go('/notes/river');
          await app.settle();
          final paper = keyOf('paper-scroll');
          final reader = t.element(paper);
          final start = t.getSize(paper).width;
          await t.tap(keyOf('ask-note'));
          await t.pump();
          await t.pump(const Duration(milliseconds: 55));
          final midway = t.getSize(paper).width;
          final ask = t.getSize(keyOf('ask-pane')).width;
          await app.settle();
          final end = t.getSize(paper).width;
          expect(midway, reduced ? equals(end) : inExclusiveRange(end, start));
          expect(t.getSize(keyOf('ask-pane')).width, ask);
          expect(t.element(paper), same(reader));
          await t.tap(find.byTooltip('收起问答'));
          await t.pump();
          await t.pump(const Duration(milliseconds: 55));
          if (!reduced) expect(t.getSize(keyOf('ask-pane')).width, ask);
          await app.settle();
          expect(keyOf('ask-pane'), findsNothing);
          expect(t.element(paper), same(reader));
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
