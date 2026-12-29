import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/design_system/components/prism_pane.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_tokens.dart';

import '../helpers/component_pump.dart';
import '../helpers/golden_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  testWidgets(
    'neutral buttons support hover, focus, Enter, Space and disabled states',
    (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      var presses = 0;
      Widget button(bool enabled) =>
          PrismButton(label: '保存', onPressed: enabled ? () => presses++ : null, focusNode: node);
      await pumpComponent(tester, button(true));
      final root = find.byType(PrismButton);
      final fill = find.descendant(of: root, matching: find.byType(AnimatedContainer));
      Color? color() => (tester.widget<AnimatedContainer>(fill).decoration! as BoxDecoration).color;
      final t = PrismTokens.light(accents: PrismAccents.cobalt);
      expect(color(), t.primary);
      expect(tester.widget<Text>(find.text('保存')).style!.color, t.onPrimary);
      expect(find.byType(InkWell), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(root));
      await tester.pumpAndSettle();
      expect(color(), isNot(t.primary));
      expect(color(), isNot(t.accent));
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(color(), t.primary);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(node.hasPrimaryFocus, isTrue);
      final focusBox = tester
          .widgetList<DecoratedBox>(find.descendant(of: root, matching: find.byType(DecoratedBox)))
          .where((box) => box.position == DecorationPosition.foreground);
      expect((focusBox.first.decoration as BoxDecoration).border, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.tap(root);
      expect(presses, 3);
      await pumpComponent(tester, button(false));
      await tester.pumpAndSettle();
      await tester.tap(root);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(presses, 3);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('ghost, capsule and icon-only controls keep distinct visual and semantic roles', (
    tester,
  ) async {
    var count = 0;
    await pumpComponent(
      tester,
      Wrap(
        children: [
          PrismButton(label: '修改', onPressed: () => count++, style: PrismButtonStyle.ghost),
          PrismButton(
            label: '已选',
            onPressed: () => count++,
            style: PrismButtonStyle.capsule,
            selected: true,
          ),
          PrismIconButton(icon: PrismIcons.attachment, label: '添加附件', onPressed: () => count++),
        ],
      ),
    );
    final t = PrismTokens.light(accents: PrismAccents.cobalt);
    expect(tester.widget<Text>(find.text('修改')).style!.color, t.ink2);
    expect(tester.widget<Text>(find.text('已选')).style!.color, t.accentInk);
    await tester.tap(find.byTooltip('添加附件'));
    await tapText(tester, '修改');
    await tapText(tester, '已选');
    expect(count, 3);
  });

  testWidgets('switch is a controlled 32x18 track with a 14px thumb and exposes semantics', (
    tester,
  ) async {
    var value = false;
    await pumpComponent(
      tester,
      StatefulBuilder(
        builder: (context, setState) => PrismSwitch(
          value: value,
          label: '只读',
          onChanged: (next) => setState(() => value = next),
        ),
      ),
    );
    final control = find.byType(PrismSwitch);
    final thumb = find.descendant(of: control, matching: find.byType(AnimatedContainer)).last;
    expect(tester.getSize(control), const Size(32, 18));
    expect(tester.getSize(thumb), const Size(14, 14));
    final start = tester.getCenter(thumb);
    final semantics = tester.getSemantics(control);
    expect(semantics.label, '只读');
    expect(semantics.flagsCollection.isToggled, isNot(Tristate.isTrue));
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(tester.getCenter(thumb) - start, const Offset(14, 0));
    expect(tester.getSemantics(control).flagsCollection.isToggled, Tristate.isTrue);
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(value, isFalse);
  });

  testWidgets('selected filters toggle without changing status colors', (tester) async {
    var selected = false;
    await pumpComponent(
      tester,
      StatefulBuilder(
        builder: (context, setState) => Wrap(
          children: [
            PrismFilterChip(
              label: '照片',
              selected: selected,
              onSelected: (v) => setState(() => selected = v),
            ),
            for (final status in PrismStatus.values)
              PrismStatusPill(status: status, label: status.name),
          ],
        ),
      ),
    );
    final t = PrismTokens.light(accents: PrismAccents.cobalt);
    await tapText(tester, '照片');
    expect(selected, isTrue);
    expect(tester.widget<Text>(find.text('照片')).style!.color, t.accentInk);
    expect(tester.widget<Text>(find.text('need')).style!.color, t.sigNeed);
    await tapText(tester, '照片');
    expect(selected, isFalse);
  });

  testWidgets('pane bar shares a 40px baseline and switches on its dark inner light', (
    tester,
  ) async {
    for (final dark in [false, true]) {
      await pumpComponent(
        tester,
        const PrismPane(title: '日程安排', child: SizedBox(height: 80)),
        dark: dark,
      );
      final pane = find.byType(PrismPane);
      final child = find.descendant(
        of: pane,
        matching: find.byWidgetPredicate((w) => w is SizedBox && w.height == 80),
      );
      expect(tester.getTopLeft(child).dy - tester.getTopLeft(pane).dy, 41);
      final paint = tester.widget<CustomPaint>(
        find.descendant(of: pane, matching: find.byType(CustomPaint)).first,
      );
      expect(paint.foregroundPainter != null, dark);
    }
  });

  testWidgets('all vector paths paint at both icon sizes in each appearance', (tester) async {
    for (final dark in [false, true]) {
      await pumpComponent(
        tester,
        Wrap(
          children: [
            const PrismWordmark(),
            for (final size in [PrismIcon.regular, PrismIcon.small])
              for (final icon in PrismIcons.values) PrismIcon(icon, size: size),
          ],
        ),
        dark: dark,
      );
      expect(find.byType(PrismIcon), findsNWidgets(PrismIcons.values.length * 2));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(PrismIcon).first), const Size.square(16));
      expect(tester.getSize(find.byType(PrismIcon).last), const Size.square(13.5));
    }
  });
}
