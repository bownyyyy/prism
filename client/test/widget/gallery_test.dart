import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/components/daylight_axis.dart';
import 'package:prism_client/design_system/components/diff_view.dart';
import 'package:prism_client/design_system/components/echo_quote_card.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/design_system/components/prism_omnibox.dart';
import 'package:prism_client/design_system/components/prism_pane.dart';
import 'package:prism_client/design_system/components/schedule_proposal.dart';
import 'package:prism_client/design_system/components/tool_run_summary.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/gallery.dart';

import '../helpers/component_pump.dart';
import '../helpers/gallery_pump.dart';
import '../helpers/golden_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    final widths = platform == TargetPlatform.windows
        ? [470, 600, 760, 774, 840, 960, 1130, 1144, 1180, 1220, 1280, 1440, 1920]
        : [320, 360, 390, 412, 600, 840];
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets(
        'no overflow at ${scale}x across ${widths.join(",")} dp',
        (tester) async {
          await pumpGallery(tester, size: Size(widths.first.toDouble(), 760), scale: scale);
          for (final width in widths) {
            tester.view.physicalSize = Size(width.toDouble(), width == 470 ? 445 : 844);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$width at $scale');
            for (final type in [
              PrismPane,
              PrismButton,
              PrismSwitch,
              PrismOmnibox,
              DaylightAxis,
              EchoQuoteCard,
              ToolRunSummary,
              ScheduleProposalCard,
              DiffView,
            ]) {
              expect(find.byType(type), findsWidgets, reason: '$type at $width');
            }
            expect(tester.getSize(find.byKey(PrismGallery.contentKey)).width, width);
          }
        },
        variant: TargetPlatformVariant.only(platform),
      );
    }
  }

  testWidgets(
    'desktop panes stay aligned with 7px gutters; 390px preview wraps naturally',
    (tester) async {
      await pumpGallery(tester, size: const Size(1280, 800));
      final panes = find.byType(PrismPane);
      Rect rect(int i) => tester.getRect(panes.at(i));
      for (final i in [1, 2]) {
        expect(rect(i).top, rect(0).top);
        expect(rect(i).bottom, rect(0).bottom);
        expect(rect(i).left - rect(i - 1).right, closeTo(7, .01));
      }
      expect(rect(3).top - rect(0).bottom, closeTo(7, .01));
      expect(rect(4).bottom, rect(3).bottom);
      expect(rect(4).bottom, lessThanOrEqualTo(800));
      expect(tester.getSize(find.byType(PrismSwitch)), const Size(32, 18));
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(rect(1).top - rect(0).bottom, closeTo(7, .01));
      expect(find.text('采用服务器'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'swatches, theme and valid Hex update every pane without dropping edited input',
    (tester) async {
      await pumpGallery(tester, size: const Size(1280, 800));
      PrismTokens tokens() => tester.element(find.byType(PrismGallery)).prism;
      final composer = find.descendant(
        of: find.byType(PrismOmnibox),
        matching: find.byType(TextField),
      );
      await tester.enterText(composer, '临时输入');
      await tester.tap(find.byTooltip('松绿'));
      await tester.pumpAndSettle();
      expect(tokens().accent, PrismAccents.pine.light.accent);
      await tapText(tester, '深色');
      expect(tokens().accent, PrismAccents.pine.dark.accent);
      final field = find.byType(TextField).first;
      await tester.enterText(field, '#FFFF00');
      await tester.pumpAndSettle();
      expect(tokens().accent, PrismAccents.custom('#FFFF00').dark.accent);
      await tester.enterText(field, '#ZZZZZZ');
      await tester.pumpAndSettle();
      expect(tokens().accent, PrismAccents.custom('#FFFF00').dark.accent);
      expect(tester.widget<TextField>(composer).controller!.text, '临时输入');
      await tapText(tester, '语音');
      expect(tester.widget<TextField>(composer).controller!.text, '临时输入周四晚一点开始也可以。');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'expansion, typing six lines and adding an attachment resize the complete desktop row',
    (tester) async {
      await pumpGallery(tester, size: const Size(1280, 800));
      final panes = find.byType(PrismPane);
      final initial = tester.getSize(panes.at(1)).height;
      await tapText(tester, '已查阅 3 条相关笔记 · 已核对日程');
      expect(tester.getSize(panes.at(1)).height, greaterThan(initial));
      final input = find.descendant(
        of: find.byType(PrismOmnibox),
        matching: find.byType(TextField),
      );
      await tester.enterText(input, '第一行\n第二行\n第三行\n第四行\n第五行\n第六行');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加附件或照片'));
      await tester.pumpAndSettle();
      expect(find.text('读书会提纲.txt'), findsOneWidget);
      final expanded = tester.getSize(panes.at(1)).height;
      expect(expanded, greaterThan(initial + 140));
      for (final i in [0, 2]) {
        expect(tester.getSize(panes.at(i)).height, closeTo(expanded, .01));
      }
      await tester.enterText(input, '一行');
      await tester.tap(find.byTooltip('移除附件'));
      await tester.pumpAndSettle();
      await tapText(tester, '已查阅 3 条相关笔记 · 已核对日程');
      expect(tester.getSize(panes.at(1)).height, closeTo(initial, .01));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'gallery controls preview effects and reset only the fixtures',
    (tester) async {
      await pumpGallery(tester, size: const Size(1280, 800), reduced: true);
      await tapText(tester, '修改');
      expect(find.textContaining('20:30\n挑开篇照片'), findsOneWidget);
      await tapText(tester, '采纳排期');
      expect(find.text('已加入日程'), findsOneWidget);
      await tapText(tester, '打开原笔记');
      expect(find.text('返回笔记'), findsOneWidget);
      await tapText(tester, '合并编辑后保存');
      expect(find.text('保存预览'), findsOneWidget);
      await tapText(tester, '保存预览');
      expect(find.text('已预览合并结果'), findsOneWidget);
      await tester.tap(find.byTooltip('重置示例'));
      await tester.pumpAndSettle();
      expect(find.text('采纳排期'), findsOneWidget);
      expect(find.byType(EchoQuoteCard), findsOneWidget);
      expect(find.byType(DiffView), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
