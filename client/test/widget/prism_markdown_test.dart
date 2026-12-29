import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

import '../helpers/component_pump.dart';
import '../helpers/golden_fonts.dart';

Finder _text(String value) => find.byWidgetPredicate(
  (w) => w is RichText && w.text.toPlainText() == value,
  description: value,
);

Iterable<TextSpan> _leaves(InlineSpan span) sync* {
  if (span is TextSpan) {
    if (span.text != null) yield span;
    for (final child in span.children ?? const <InlineSpan>[]) {
      yield* _leaves(child);
    }
  }
}

TextSpan _run(WidgetTester tester, String text) => tester
    .widgetList<RichText>(
      find.descendant(of: find.byType(PrismMarkdown), matching: find.byType(RichText)),
    )
    .expand((r) => _leaves(r.text))
    .firstWhere((s) => s.text == text);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  testWidgets('selection copies visible text and inline code without hidden destinations', (
    tester,
  ) async {
    String? copied;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (m) async {
      if (m.method == 'Clipboard.setData') {
        copied = (m.arguments as Map<Object?, Object?>)['text']! as String;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pumpComponent(
      tester,
      const PrismMarkdown(text: '我 **喜欢** `a` [散步](https://example.test)'),
    );
    final selection = tester.state<SelectableRegionState>(find.byType(SelectableRegion));
    selection.selectAll();
    await tester.pump();
    selection.contextMenuButtonItems
        .singleWhere((b) => b.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pump();
    expect(copied, '我 喜欢 a 散步');
    expect(tester.takeException(), isNull);
  });

  testWidgets('extreme list gutters, nested quotes and code fit a narrow mobile viewport', (
    tester,
  ) async {
    const text =
        '999999999. 标题\n\n    - 二\n      - 三\n        - 四\n'
        '          - 五\n            > 引用\n            > ~~~dart\n            > a\n            > ~~~';
    await pumpComponent(tester, const PrismMarkdown(text: text), width: 185, textScale: 2.4);
    expect(_text('标题'), findsOneWidget);
    expect(_text('引用'), findsOneWidget);
    expect(_text('a'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('streaming delimiters, nested links and editor offsets remain stable', (
    tester,
  ) async {
    const source = r'**外层 [内层 *斜体* `]`](https://example.test/test_(1)) ~~尾部~~**';
    final controller = PrismMarkdownEditingController();
    addTearDown(controller.dispose);
    await pumpComponent(tester, PrismMarkdown(text: source, onLinkTap: (_) {}));
    expect(_text('外层 内层 斜体 ] 尾部'), findsOneWidget);
    expect(_run(tester, '斜体').style!.fontWeight, FontWeight.w600);
    expect(_run(tester, '斜体').style!.fontStyle, FontStyle.italic);
    expect(_run(tester, ']').recognizer, isNotNull);
    final context = tester.element(find.byType(PrismMarkdown));
    for (var i = 0; i <= source.length; i++) {
      final prefix = source.substring(0, i);
      controller.text = prefix;
      final actual = controller.buildTextSpan(context: context, withComposing: false).toPlainText();
      expect(actual, prefix);
    }
    final brackets = '[' * 5000;
    await pumpComponent(tester, PrismMarkdown(text: '$brackets[]('));
    expect(_text('$brackets[]('), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    final t = PrismTokens.forBrightness(
      dark ? Brightness.dark : Brightness.light,
      accents: PrismAccents.cobalt,
    );
    testWidgets('headings, adjacent rhythm, line breaks, rules and type modes dark=$dark', (
      tester,
    ) async {
      const text =
          '# H1\n## H2\n### H3\n#### H4\n##### H5\n###### H6\n\n'
          'soft\nwrap  \nhard\\\nnext\n\n---\n\nmiddle\n***\nend\n___';
      await pumpComponent(tester, const PrismMarkdown(text: text), dark: dark);
      expect(find.byType(SelectableRegion), findsOneWidget);
      final sizes = [
        PrismSize.title,
        PrismSize.heading,
        PrismSize.section,
        PrismSize.cardTitle,
        PrismSize.body,
        PrismSize.secondary,
      ];
      for (var i = 0; i < sizes.length; i++) {
        final title = 'H${i + 1}';
        expect(_run(tester, title).style!.fontSize, sizes[i].sp);
        if (i > 0) {
          expect(
            tester.getTopLeft(_text(title)).dy - tester.getBottomLeft(_text('H$i')).dy,
            closeTo(7, .01),
          );
        }
      }
      expect(tester.getTopLeft(_text('H1')).dy, tester.getTopLeft(find.byType(PrismMarkdown)).dy);
      expect(_text('soft wrap\nhard\nnext'), findsOneWidget);
      expect(_text('middle'), findsOneWidget);
      expect(_text('end'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PrismMarkdown),
          matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == t.line2),
        ),
        findsNWidgets(3),
      );
      for (final mode in PrismMarkdownMode.values) {
        await pumpComponent(
          tester,
          SelectionArea(
            child: PrismMarkdown(text: '自然段', mode: mode),
          ),
          dark: dark,
        );
        expect(find.byType(SelectableRegion), findsOneWidget);
        final style = _run(tester, '自然段').style!;
        expect(style.color, t.ink1);
        expect(style.fontSize, switch (mode) {
          PrismMarkdownMode.reading || PrismMarkdownMode.proposal => PrismSize.reading.sp,
          PrismMarkdownMode.chat => PrismSize.body.sp,
          PrismMarkdownMode.compact => PrismSize.secondary.sp,
        });
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('nested inline styles, escapes and selectable code dark=$dark', (tester) async {
      const text =
          r'**粗体 *里面 ~~删除~~*** ***两种*** ~~取消~~ `tag` ``a`b`` '
          r'\* \` \# \| my_value_here **未完';
      await pumpComponent(tester, const PrismMarkdown(text: text), dark: dark);
      const visible = '粗体 里面 删除 两种 取消 tag a`b * ` # | my_value_here **未完';
      expect(_text(visible), findsOneWidget);
      final inside = _run(tester, '里面 ').style!;
      expect(inside.fontWeight, FontWeight.w600);
      expect(inside.fontStyle, FontStyle.italic);
      expect(_run(tester, '删除').style!.decoration!.contains(TextDecoration.lineThrough), isTrue);
      expect(_run(tester, '两种').style!.fontStyle, FontStyle.italic);
      expect(_run(tester, '两种').style!.fontWeight, FontWeight.w600);
      expect(_run(tester, 'a`b').style!.fontFamilyFallback, contains('monospace'));
      expect(_run(tester, 'tag').style!.backgroundColor, t.subtle);
      expect(tester.widget<RichText>(_text(visible)).selectionRegistrar, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('list blocks, tasks, quotes and ordered gutter dark=$dark', (tester) async {
      const text =
          '9. 第一段 **重音**\n\n   第二段\n   > 里面\n   > > 二级\n'
          '   - [x] 完成\n   - [ ] 待定\n     + 子项\n       * 末项\n'
          '   ```dart\n   final a = 3;\n   ```\n10. 另一个\n\n'
          '> ### 引文\n> - *清单*\n>   > 嵌套\n>   > ~~~\n>   > 代码行\n>   > ~~~';
      await pumpComponent(tester, const PrismMarkdown(text: text), dark: dark, width: 295);
      for (final value in [
        '第一段 重音',
        '第二段',
        '里面',
        '二级',
        '完成',
        '待定',
        '子项',
        '末项',
        'final a = 3;',
        '另一个',
        '引文',
        '清单',
        '嵌套',
        '代码行',
      ]) {
        expect(_text(value), findsOneWidget, reason: value);
      }
      expect(tester.getTopLeft(_text('第一段 重音')).dx, tester.getTopLeft(_text('另一个')).dx);
      expect(find.text('9.'), findsOneWidget);
      expect(find.text('10.'), findsOneWidget);
      expect(tester.getTopLeft(_text('末项')).dx, greaterThan(tester.getTopLeft(_text('子项')).dx));
      expect(
        find.byWidgetPredicate((w) => w is PrismIcon && w.icon == PrismIcons.check),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate((w) => w is Semantics && w.properties.checked != null),
        findsNWidgets(2),
      );
      expect(_run(tester, '清单').style!.fontStyle, FontStyle.italic);
      expect(_run(tester, '引文').style!.fontSize, PrismSize.section.sp);
      expect(tester.takeException(), isNull);
    });

    testWidgets('GFM alignments, escaped pipes, mixed inline and wide cells dark=$dark', (
      tester,
    ) async {
      final text =
          '| 左 | 中 | 右 |\n| :--- | :---: | ---: |\n'
          '| **加粗** | *居中* | ``a|b`` |\n| a\\|b | ${'宽' * 90} | ~~删除~~ |';
      await pumpComponent(
        tester,
        PrismMarkdown(text: text),
        dark: dark,
        width: 230,
        textScale: 1.6,
      );
      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children, hasLength(3));
      expect((table.children.first.decoration! as BoxDecoration).color, t.subtle);
      expect(table.border!.horizontalInside.color, t.line);
      expect(_run(tester, '中').style!.fontWeight, FontWeight.w600);
      expect(_run(tester, '加粗').style!.fontWeight, FontWeight.w600);
      expect(_run(tester, '居中').style!.fontStyle, FontStyle.italic);
      expect(_text('a|b'), findsNWidgets(2));
      expect(tester.widget<RichText>(_text('左')).textAlign, TextAlign.left);
      expect(tester.widget<RichText>(_text('中')).textAlign, TextAlign.center);
      expect(tester.widget<RichText>(_text('右')).textAlign, TextAlign.right);
      final scroll = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      );
      expect(tester.state<ScrollableState>(scroll).position.maxScrollExtent, greaterThan(0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('streamed and closed fences copy exactly and fit narrow screens dark=$dark', (
      tester,
    ) async {
      final calls = <String>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (m) async {
        if (m.method == 'Clipboard.setData') {
          calls.add((m.arguments as Map<Object?, Object?>)['text']! as String);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final body = '  text **literal** ${'W' * 100}\n第二行';
      Future<void> show(String value) => pumpComponent(
        tester,
        PrismMarkdown(text: value, mode: PrismMarkdownMode.chat),
        dark: dark,
        reduced: dark,
        textScale: 1.6,
        width: 205,
      );
      await show('```dart\n$body');
      expect(find.text('dart'), findsOneWidget);
      expect(_text(body), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('复制'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('已复制'), findsOneWidget);
      expect(calls, [body]);
      expect(
        tester
            .widget<AnimatedSwitcher>(
              find.descendant(
                of: find.byType(PrismMarkdown),
                matching: find.byType(AnimatedSwitcher),
              ),
            )
            .duration,
        dark ? Duration.zero : const Duration(milliseconds: 120),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      await show('```dart\n$body\n```\n\n结尾');
      expect(_text('结尾'), findsOneWidget);
      await show('~~~python\nprint(1)\n~~~');
      expect(_text('print(1)'), findsOneWidget);
      expect(find.text('python'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('only validated destinations reach the host and images stay offline dark=$dark', (
      tester,
    ) async {
      final seen = <Uri>[];
      const source =
          '[**官网**](https://example.test/path_(1)) [HTTP](http://example.test) '
          '[邮件](mailto:test@example.test) [恶意](javascript:alert(1)) [文件](file:///secret) '
          '[本地](data:image/png;base64,AA) [相对](//other.test) [空域](https://) '
          '[换行](mailto:test@example.test%0d%0abcc:x) ![图片说明](https://image.test/track) '
          '![](https://image.test/hidden)';
      await pumpComponent(
        tester,
        PrismMarkdown(text: source, onLinkTap: seen.add),
        dark: dark,
      );
      expect(find.byType(Image), findsNothing);
      expect(find.byType(RawImage), findsNothing);
      expect(seen, isEmpty);
      for (final name in ['官网', 'HTTP', '邮件']) {
        final run = _run(tester, name);
        expect(run.style!.decoration!.contains(TextDecoration.underline), isTrue);
        (run.recognizer! as TapGestureRecognizer).onTap!();
      }
      expect(seen.map((u) => u.scheme), ['https', 'http', 'mailto']);
      expect(seen.first.path, '/path_(1)');
      for (final name in ['恶意', '文件', '本地', '相对', '空域', '换行', '图片说明', '图片']) {
        expect(_run(tester, name).recognizer, isNull);
      }
      expect(_run(tester, '图片说明').style!.backgroundColor, t.subtle);
      expect(_run(tester, '官网').style!.fontWeight, FontWeight.w600);
      expect(tester.takeException(), isNull);
    });

    testWidgets('raw code-point highlight survives markup, CRLF, nesting and scroll dark=$dark', (
      tester,
    ) async {
      const match = '𠮷🌱命中';
      final text = '${'🚆前段文字。\r\n\r\n' * 48}> - [x] **前缀$match** 和 `code`\r\n\r\n${'后文\n\n' * 55}';
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final hit = Passage.locate(text, match)!;
      expect(hit.units(text).start, greaterThan(hit.start));
      await tester.pumpWidget(
        MaterialApp(
          theme: t.themeData(),
          home: Scaffold(
            body: SingleChildScrollView(
              controller: controller,
              child: PrismMarkdown(text: text, highlight: hit, scrollController: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(900));
      expect(tester.getTopLeft(_text('前缀$match 和 code')).dy, inInclusiveRange(0, 550));
      final selected = _run(tester, match);
      expect(
        selected.style!.backgroundColor,
        Color.alphaBlend(t.sigQuote.withValues(alpha: .25), t.pane),
      );
      expect(selected.style!.fontWeight, FontWeight.w600);
      expect(_run(tester, '前缀').style!.backgroundColor, isNull);
      await pumpComponent(
        tester,
        const PrismMarkdown(text: '新版本', highlight: Passage(40, 60)),
        dark: dark,
      );
      expect(_text('新版本'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'editor source, composing range, selection and syntax styles are exact dark=$dark',
      (tester) async {
        const text =
            '# 标题🌱\r\n\r\n> - **拼音pinyin** *强调* ~~删除~~ `内联`\n'
            '  [链接](https://example.test) \\* \\| ![](http://example.test)\n\n'
            '```dart\n  const a = "**";\n```\n\n| A | B |\n|---|---|\n|1|2|';
        final start = text.indexOf('pinyin'), end = start + 6;
        final editing = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: end),
          composing: TextRange(start: start, end: end),
        );
        final controller = PrismMarkdownEditingController.fromValue(editing);
        addTearDown(controller.dispose);
        await pumpComponent(tester, TextField(controller: controller, maxLines: null), dark: dark);
        final context = tester.element(find.byType(TextField));
        for (final composing in [true, false]) {
          final span = controller.buildTextSpan(
            context: context,
            style: PrismTypography.writing,
            withComposing: composing,
          );
          expect(span.toPlainText(), text);
          expect(span.toPlainText().codeUnits, text.codeUnits);
          expect(controller.value, editing);
          final leaves = _leaves(span).toList();
          expect(leaves.first.style!.color, t.ink3);
          expect(leaves.firstWhere((s) => s.text == '标题🌱').style!.fontSize, PrismSize.title.sp);
          expect(leaves.firstWhere((s) => s.text == '强调').style!.fontStyle, FontStyle.italic);
          expect(
            leaves
                .firstWhere((s) => s.text == '删除')
                .style!
                .decoration!
                .contains(TextDecoration.lineThrough),
            isTrue,
          );
          expect(leaves.firstWhere((s) => s.text == '内联').style!.backgroundColor, t.subtle);
          expect(
            leaves.firstWhere((s) => s.text == '  const a = "**";').style!.fontFamilyFallback,
            contains('monospace'),
          );
          if (composing) {
            final ime = leaves.singleWhere((s) => s.text == 'pinyin');
            expect(ime.style!.decoration!.contains(TextDecoration.underline), isTrue);
            expect(ime.style!.fontWeight, FontWeight.w600);
          }
        }
        await tester.showKeyboard(find.byType(TextField));
        tester.testTextInput.updateEditingValue(editing);
        await tester.pump();
        expect(controller.value, editing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
