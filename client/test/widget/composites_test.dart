import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/design_system/components/daylight_axis.dart';
import 'package:prism_client/design_system/components/diff_view.dart';
import 'package:prism_client/design_system/components/echo_quote_card.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/schedule_proposal.dart';
import 'package:prism_client/design_system/components/tool_run_summary.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

import '../helpers/component_pump.dart';
import '../helpers/golden_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  testWidgets('daylight spines use 5/4 pixels with a 9px dot and double halo', (tester) async {
    await pumpComponent(
      tester,
      const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DaylightAxis(
            now: '15:08',
            labels: ['15:00', '17:00', '19:00'],
            children: [SizedBox(height: 120)],
          ),
          DaylightAxis.ribbon(progress: .63, now: '15:08'),
        ],
      ),
    );
    final rail = find.byType(DaylightAxis).first;
    final ribbon = find.byType(DaylightAxis).last;
    final dot = find.descendant(
      of: rail,
      matching: find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).shape == BoxShape.circle,
      ),
    );
    expect(tester.getSize(dot), const Size.square(9));
    final decoration = tester.widget<Container>(dot).decoration! as BoxDecoration;
    expect(decoration.boxShadow!.map((s) => s.spreadRadius), [4.5, 3]);
    Finder gradients(Finder parent) => find.descendant(
      of: parent,
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).gradient != null,
      ),
    );
    expect(tester.getSize(gradients(rail).first).width, 5);
    expect(tester.getSize(gradients(rail).last).height, 1);
    expect(tester.getSize(gradients(ribbon)).height, 4);
    final gradient =
        (tester.widget<DecoratedBox>(gradients(rail).first).decoration as BoxDecoration).gradient!
            as LinearGradient;
    expect(gradient.stops, [0, .30, .62, 1]);
    expect(gradient.colors.first.a, closeTo(.88, 1e-10));
  });

  testWidgets('echo shows the exact source and only the two permitted actions', (tester) async {
    var opened = 0;
    var dismissed = 0;
    const quote = '怎样才算好好休息？';
    await pumpComponent(
      tester,
      EchoQuoteCard(
        quote: quote,
        sourceDate: '2026.09.14',
        explanation: '你曾记录过一次散步。',
        onOpen: () => opened++,
        onDismiss: () => dismissed++,
      ),
      width: 280,
      textScale: 2,
      dark: true,
    );
    expect(find.text('2026.09.14'), findsOneWidget);
    expect(tester.widget<Text>(find.text(quote)).style!.fontFamily, PrismTypography.serifFamily);
    expect(tester.widget<Text>(find.text(quote)).style!.fontSize, PrismSize.reading.sp);
    expect(find.byType(PrismButton), findsNWidgets(2));
    await tapText(tester, '打开原笔记');
    await tapText(tester, '不再提示此类关联');
    expect((opened, dismissed), (1, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('execution detail is initially quiet and includes name, source and permissions', (
    tester,
  ) async {
    final callbacks = <bool>[];
    var opened = false;
    await pumpComponent(
      tester,
      ToolRunSummary(
        summary: '已查阅 3 条相关笔记',
        elapsed: '1.4s',
        onExpansionChanged: callbacks.add,
        steps: [
          PrismToolStep(
            name: '查找笔记',
            source: '读书会原件',
            permission: '只读笔记',
            onOpen: () => opened = true,
          ),
          const PrismToolStep(name: '查看安排', source: '今天', permission: '只读日程'),
        ],
      ),
      width: 220,
      textScale: 1.3,
    );
    expect(find.text('查找笔记'), findsNothing);
    final summary = tester.renderObject<RenderParagraph>(find.text('已查阅 3 条相关笔记'));
    expect(summary.maxLines, 2);
    expect(summary.didExceedMaxLines, isFalse);
    await tapText(tester, '已查阅 3 条相关笔记');
    for (final label in ['查找笔记', '只读笔记', '查看安排', '今天', '只读日程']) {
      expect(find.text(label), findsOneWidget);
    }
    await tapText(tester, '读书会原件');
    expect(opened, isTrue);
    await tapText(tester, '已查阅 3 条相关笔记');
    expect(find.text('只读日程'), findsNothing);
    expect(callbacks, [true, false]);
  });

  testWidgets('pulse is amber only while running and immediately stops in reduced motion', (
    tester,
  ) async {
    Widget tool(bool running) => ToolRunSummary(summary: '正在查找', running: running, steps: const []);
    final dot = find.descendant(
      of: find.byType(ToolRunSummary),
      matching: find.byType(FadeTransition),
    );
    double opacity() => tester.widget<FadeTransition>(dot).opacity.value;
    Color? color() =>
        (tester
                    .widget<Container>(find.descendant(of: dot, matching: find.byType(Container)))
                    .decoration!
                as BoxDecoration)
            .color;
    await pumpComponent(tester, tool(true));
    expect(color(), PrismTokens.light().sigWork);
    final first = opacity();
    await tester.pump(const Duration(milliseconds: 280));
    expect(opacity(), isNot(first));
    await pumpComponent(tester, tool(true), reduced: true);
    expect(opacity(), 1);
    await tester.pump(const Duration(seconds: 2));
    expect(opacity(), 1);
    await pumpComponent(tester, tool(false));
    expect(opacity(), 1);
    expect(color(), PrismTokens.light().sigOk);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'proposal stays dashed until host confirmation, locks during submission and animates both ways',
    (tester) async {
      var attempts = 0;
      var edits = 0;
      var undos = 0;
      Widget sample({bool adopted = false, bool submitting = false}) => ScheduleProposalCard(
        days: const [
          PrismScheduleDay('一', '4'),
          PrismScheduleDay(
            '二',
            '5',
            entry: PrismScheduleEntry(time: '20:00', title: '挑照片', period: DaylightPeriod.night),
          ),
        ],
        rangeLabel: '1 月 4 日 – 5 日',
        adopted: adopted,
        submitting: submitting,
        onAdopt: () => attempts++,
        onEdit: () => edits++,
        onUndo: () => undos++,
      );
      Future<void> show({bool adopted = false, bool pending = false, bool reduced = false}) =>
          pumpComponent(
            tester,
            sample(adopted: adopted, submitting: pending),
            dark: true,
            reduced: reduced,
          );
      final transform = find
          .descendant(of: find.byType(ScheduleProposalCard), matching: find.byType(Transform))
          .first;
      double currentScale() => tester.widget<Transform>(transform).transform.entry(0, 0);
      await show();
      expect(attempts, 0);
      expect(find.text('日程草案'), findsOneWidget);
      await tapText(tester, '修改');
      expect(edits, 1);
      await tapText(tester, '采纳排期');
      expect(attempts, 1);
      expect(find.text('已加入日程'), findsNothing);
      await show(pending: true);
      await tapText(tester, '正在提交…');
      expect(attempts, 1);
      // A failed submission returns to preview, no optimistic success.
      await show();
      await tapText(tester, '采纳排期');
      expect(attempts, 2);
      await show(adopted: true);
      await tester.pump(const Duration(milliseconds: 90));
      expect(currentScale(), lessThan(1));
      await tester.pump(PrismMotion.adopt);
      expect(currentScale(), closeTo(1, .0001));
      expect(find.text('已加入日程'), findsOneWidget);
      await tapText(tester, '撤回');
      expect(undos, 1);
      await show(reduced: true);
      expect(currentScale(), 1);
      await show(adopted: true, reduced: true);
      expect(currentScale(), 1);
      expect(find.text('已加入日程'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'adopted surface is opaque with at most 8 percent daylight, check remains controlled',
    (tester) async {
      const entry = PrismScheduleEntry(time: '18:30', title: '读书会', period: DaylightPeriod.dusk);
      var done = false;
      await pumpComponent(
        tester,
        StatefulBuilder(
          builder: (context, setState) => PrismScheduleCard(
            entry: entry,
            completed: done,
            onCompleted: (v) => setState(() => done = v),
          ),
        ),
        width: 250,
        dark: true,
      );
      final background = find
          .descendant(of: find.byType(PrismScheduleCard), matching: find.byType(Container))
          .first;
      final decoration = tester.widget<Container>(background).decoration! as BoxDecoration;
      final t = PrismTokens.dark();
      expect(decoration.gradient!.colors, [
        Color.alphaBlend(t.dlDusk.withValues(alpha: .08), t.elevated),
        t.elevated,
      ]);
      expect(decoration.gradient!.colors.first.a, 1);
      await tester.tap(find.byType(PrismPressable));
      await tester.pumpAndSettle();
      expect(done, isTrue);
    },
  );

  for (final narrow in [false, true]) {
    testWidgets(
      'diff ${narrow ? "segmented" : "parallel"} actions remain separate and preserve Unicode',
      (tester) async {
        final choices = <String>[];
        const a = '先看 e\u0301 这段，周二见。';
        const b = '先看 e\u0300 这段，周四见。';
        await pumpComponent(
          tester,
          DiffView(
            local: const PrismDiffVersion(text: a, timestamp: '14:22'),
            server: const PrismDiffVersion(text: b, timestamp: '14:19'),
            onKeepLocal: () => choices.add('local'),
            onUseServer: () => choices.add('server'),
            onMerge: () => choices.add('merge'),
          ),
          width: narrow ? 300 : 700,
          textScale: narrow ? 1.3 : 1,
        );
        expect(find.text(a, findRichText: true), findsOneWidget);
        expect(find.text(b, findRichText: true), narrow ? findsNothing : findsOneWidget);
        await tapText(tester, '保留本机');
        if (narrow) {
          await tapText(tester, '服务器版本');
          expect(find.text(a, findRichText: true), findsNothing);
          expect(find.text(b, findRichText: true), findsOneWidget);
        } else {
          expect(
            tester.getTopLeft(find.text(b, findRichText: true)).dx,
            greaterThan(tester.getTopRight(find.text(a, findRichText: true)).dx),
          );
        }
        await tapText(tester, '采用服务器');
        await tapText(tester, '合并编辑后保存');
        expect(choices, ['local', 'server', 'merge']);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
