import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/echo_quote_card.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_sheets.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/notes/reading.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase2_seed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  void verify(
    String name,
    Future<void> Function(PhaseApp, WidgetTester) test, {
    bool mobile = false,
  }) {
    testWidgets(
      name,
      (t) async {
        final app = PhaseApp(t);
        try {
          await test(app, t);
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(mobile ? TargetPlatform.android : TargetPlatform.windows),
    );
  }

  for (final local in [true, false]) {
    verify(
      'Offline writing commits to SQLCipher and consumes draft without network, local=$local',
      (app, t) async {
        await app.start(route: '/notes/write', populated: false);
        await app.text(keyOf('write-title'), '离线记录');
        await app.text(keyOf('write-body'), '我把🌱和书放在窗边。');
        if (local) await app.click(find.text('仅本机'));
        await app.click(find.text('仅记录不分析'));
        await app.click(find.text('添加照片 / 附件'));
        // SQLCipher appends the media on a real isolate, outside the widget clock.
        final draft = app.container.read(captureProvider(DraftKeys.composer));
        for (var i = 0; draft.busy && i < 40; i++) {
          await app.settle(loops: 1);
        }
        expect(draft.busy, isFalse);
        expect(find.text('river.png'), findsOneWidget);
        await app.restart(route: '/notes/write');
        expect(find.text('我把🌱和书放在窗边。'), findsOneWidget);
        expect(find.text('river.png'), findsOneWidget);
        await app.click(keyOf('save-note'));
        final note = (await app.request(const ListObjects('record'))).single as RecordObject;
        expect(note.title, '离线记录');
        expect(note.local, local);
        expect(note.just, isTrue);
        expect((await app.request(const GetStatus())).pending, local ? 0 : 1);
        expect(await app.request(const GetDraft(DraftKeys.composer)), isNull);
        expect(
          (await app.request(ReadMedia(note.id, note.v))).images.single,
          File('test/fixtures/phase2/river.png').readAsBytesSync(),
        );
        expect(Uri.parse(app.path).pathSegments, ['notes', note.id]);
        expect(keyOf('ask-note'), findsNothing);
        expect(app.library.network, 0);
        await app.restart(route: app.path);
        expect(
          find.descendant(
            of: keyOf('paper-scroll'),
            matching: find.text('我把🌱和书放在窗边。', findRichText: true),
          ),
          findsOneWidget,
        );
        expect((await app.request(const GetStatus())).pending, local ? 0 : 1);
      },
    );
  }

  verify(
    'Desktop context menu anchors at the cursor and Escape returns from inline edit to the same note',
    (app, t) async {
      await app.start(route: '/notes/river');
      final position = t.getCenter(keyOf('note-river'));
      await t.tapAt(position, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await app.settle();
      final menu = find.byType(PopupMenuItem<PrismActionItem>);
      expect(t.widgetList<PopupMenuItem<PrismActionItem>>(menu).map((item) => item.value!.label), [
        '编辑',
        '问 AI',
        '置顶',
        '桌面小组件显示',
        '加入集合或主题',
        '复制全文',
        '归档',
        '删除',
      ]);
      final hit = t.getRect(menu.first);
      expect((hit.left - position.dx).abs(), lessThan(30));
      expect((hit.top - position.dy).abs(), lessThan(30));
      await app.click(find.descendant(of: menu, matching: find.text('编辑')));
      expect(app.path, '/notes/river?edit=1');
      expect(keyOf('edit-body'), findsOneWidget);
      await app.key(LogicalKeyboardKey.escape, ctrl: false);
      expect(app.path, '/notes/river');
      expect(keyOf('edit-body'), findsNothing);
    },
  );

  verify(
    'Three-pane ask temporarily collapses the global rail and sends a versioned note reference',
    (app, t) async {
      await app.start(route: '/notes/river', reduced: false);
      expect(t.getSize(keyOf('sidebar')).width, 216);
      expect(t.getSize(find.byType(ReadingPaper)).width, greaterThan(560));
      await app.click(keyOf('ask-note'));
      expect(keyOf('ask-pane'), findsOneWidget);
      expect(t.getSize(keyOf('sidebar')).width, 58);
      expect(t.getSize(keyOf('ask-pane')).width, inInclusiveRange(264, 312));
      expect(app.container.read(preferencesProvider).collapsed, isFalse);
      await app.text(keyOf('ask-input'), '那天记下了什么？');
      await app.click(find.byTooltip('发送问题'));
      final m = (await app.request(const ListObjects('message'))).first as MessageObject;
      expect(m.conversationId, isNot('prism:main'));
      final context = await app.request(GetObject(m.conversationId!)) as ConversationObject;
      expect(context.contextId, 'river');
      expect(m.refs.single.toJson(), {'id': 'river', 'v': 1});
      await app.key(LogicalKeyboardKey.escape, ctrl: false);
      expect(app.path, '/notes/river');
      expect(t.getSize(keyOf('sidebar')).width, 216);
      expect(keyOf('ask-pane'), findsNothing);
      app.go('/notes/train?ask=1');
      await app.settle();
      expect(keyOf('ask-input'), findsNothing);
    },
  );

  verify(
    'Local search and filters stay offline, explicit semantic submit is isolated; rejected echoes stay gone',
    (app, t) async {
      await app.start(route: '/notes/river');
      final state = app.container.read(notesProvider);
      expect(find.byType(EchoQuoteCard), findsOneWidget);
      await app.click(find.text('不再提示此类关联'));
      expect(find.byType(EchoQuoteCard), findsNothing);
      expect((await app.request(const GetObject('echo')))!.status, 'rejected');
      await app.restart(route: '/notes/river');
      expect(find.byType(EchoQuoteCard), findsNothing);
      expect(app.container.read(notesProvider), isNot(same(state)));
      for (final (name, id) in [
        ('照片', 'river'),
        ('摘录', 'excerpt'),
        ('主题', 'river'),
        ('仅本机', 'train'),
      ]) {
        final chips = find.text(name);
        await app.click(chips.first);
        expect(keyOf('note-$id'), findsOneWidget);
      }
      await app.click(find.text('全部').first);
      await app.text(notesQuery, 'PRIVATE_CANARY');
      expect(keyOf('note-train'), findsOneWidget);
      expect(app.library.network, 0);
      await app.text(notesQuery, '怎样的休息');
      await app.click(find.text('语义'));
      expect(app.library.recalls, 0);
      await app.click(find.byTooltip('提交搜索'));
      expect(app.library.recalls, 1);
      final search = app.container.read(notesProvider);
      expect(search.semantic && search.submitted, isTrue);
      expect(search.rows.first.id, 'river');
      expect(search.rows.first.passage, isNotNull);
      await app.click(find.text('语义'));
      expect(search.semantic, isFalse);
      expect(app.library.network, 1);
    },
  );

  verify(
    'Unicode recall opens a late selected passage in view and returns to the exact query and scroll position',
    (app, t) async {
      await app.start(size: const Size(390, 844), route: '/notes', longNote: true, extra: 22);
      final note = await app.request(const GetObject('long'));
      final phrase = Passage.locate(note!.text, '🌇 尽头的灯塔')!;
      final range = phrase.units(note.text);
      expect(range.start, greaterThan(phrase.start));
      final matches = <RecallAnchor>[
        for (var i = 0; i < 22; i++)
          (id: 'extra$i', v: 1, match: MatchKind.lexical, passage: const Passage(0, 2)),
      ]..insert(11, (id: 'long', v: 1, match: MatchKind.semantic, passage: phrase));
      app.library.result = RecallResult(matches, false, Retrieval.hybrid, const {});
      await app.click(find.text('语义'));
      await app.text(notesQuery, '灯塔那一段');
      expect(app.library.network, 0);
      await t.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(app.library.recalls, 1);
      await t.scrollUntilVisible(
        keyOf('note-long'),
        320,
        scrollable: find
            .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
            .first,
      );
      await app.settle();
      await t.ensureVisible(keyOf('note-long'));
      await app.settle();
      final offset = app.container.read(notesProvider).offset;
      expect(offset, greaterThan(200));
      await t.tap(keyOf('note-long'));
      await app.settle();
      expect(app.path, '/notes/long');
      final paper = keyOf('paper-scroll');
      final scroll = t.widget<SingleChildScrollView>(paper).controller!;
      expect(scroll.offset, greaterThan(1200));
      final highlight = find.descendant(
        of: paper,
        matching: find.byWidgetPredicate(
          (w) =>
              w is RichText &&
              w.text is TextSpan &&
              ((w.text as TextSpan).children ?? []).whereType<TextSpan>().any(
                (s) => s.text == '🌇 尽头的灯塔' && s.style?.backgroundColor != null,
              ),
        ),
      );
      expect(highlight, findsOneWidget);
      final render = t.renderObject<RenderParagraph>(highlight);
      final paragraph = render.text.toPlainText();
      final relative = paragraph.indexOf('🌇 尽头的灯塔');
      // Markdown soft breaks collapse to spaces in a rendered paragraph.
      // Match the entire prefix before this range in the original text.
      final prefix = paragraph.substring(0, relative);
      expect(note.text.substring(range.start - prefix.length, range.start), prefix);
      expect(note.text.indexOf('$prefix🌇 尽头的灯塔') + relative, range.start);
      final boxes = render.getBoxesForSelection(
        TextSelection(baseOffset: relative, extentOffset: relative + range.end - range.start),
      );
      expect(t.getRect(paper).contains(render.localToGlobal(boxes.first.toRect().center)), isTrue);
      await t.binding.handlePopRoute();
      await app.settle();
      expect(app.path, '/notes');
      expect(find.text('灯塔那一段'), findsOneWidget);
      expect(app.container.read(notesProvider).offset, closeTo(offset, 1));
      expect(app.library.recalls, 1);
    },
    mobile: true,
  );

  verify('A cross-paragraph recall keeps reading line breaks and the echo in the same place', (
    app,
    t,
  ) async {
    await app.start(route: '/notes/river');
    final position = t.getTopLeft(find.byType(EchoQuoteCard));
    final phrase = Passage.locate(riverBody, '反光。\n\n一路上')!;
    app.library.result = RecallResult(
      [(id: 'river', v: 1, match: MatchKind.semantic, passage: phrase)],
      false,
      Retrieval.hybrid,
      const {},
    );
    await app.click(find.text('语义'));
    await app.text(notesQuery, '路上');
    await app.click(find.byTooltip('提交搜索'));
    final spans = t
        .widgetList<RichText>(
          find.descendant(of: keyOf('paper-scroll'), matching: find.byType(RichText)),
        )
        .map((r) => r.text)
        .whereType<TextSpan>()
        .expand((s) => s.children ?? const <InlineSpan>[])
        .whereType<TextSpan>()
        .where((s) => s.style?.backgroundColor != null)
        .map((s) => s.text);
    expect(spans, containsAllInOrder(['反光。', '一路上']));
    expect(t.getTopLeft(find.byType(EchoQuoteCard)), position);
    expect(app.library.recalls, 1);
  });

  verify(
    'Reading opens full image, edits the current revision and browses history without dropping media',
    (app, t) async {
      await app.start(route: '/notes/river');
      final target = find.byWidgetPredicate((w) => w is PrismPressable && w.label == '查看照片 1');
      await app.click(target);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await app.click(find.byTooltip('关闭预览'));
      await app.click(find.text('编辑'));
      await app.text(keyOf('edit-body'), '新版正文');
      await app.click(find.text('保存修改'));
      expect((await app.request(const GetObject('river')))!.v, 2);
      expect((await app.request(const ReadMedia('river', 2))).images.single, isNotEmpty);
      await app.click(keyOf('reading-actions'));
      await app.click(find.text('修订历史'));
      expect(find.text(riverBody), findsOneWidget);
      expect(find.text('新版正文'), findsWidgets);
    },
  );

  verify('Backup picker receives personal JSON without drafts and credentials', (app, t) async {
    await app.start(route: '/settings?tab=devices', draft: {'text': 'DRAFT_CANARY'});
    await app.click(find.text('导出'));
    await app.click(find.text('选择保存位置'));
    final raw = utf8.decode(app.files.backup!);
    expect(raw, contains('PRIVATE_CANARY'));
    expect(raw, isNot(contains('DRAFT_CANARY')));
    expect(raw, isNot(contains('device_token')));
    expect(raw, isNot(contains('app_prefs')));
    expect((jsonDecode(raw) as Map<String, Object?>)['objects'], isA<List<Object?>>());
  });
}
