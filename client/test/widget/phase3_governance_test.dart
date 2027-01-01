import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/assistant/permissions.dart';
import 'package:prism_client/features/graph/graph.dart';
import 'package:prism_client/shell/ui.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase3_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  const soul = '/assistant?tab=soul',
      perms = '/assistant?tab=perms',
      ledger = '/assistant?tab=ledger';
  Future<PolicyObject> policy(PhaseApp a) async =>
      (await a.request(const GetObject('policy')))! as PolicyObject;
  Finder dialogText(String text) =>
      find.descendant(of: find.byType(Dialog), matching: find.text(text)).last;
  phase3Test('06 soul validates Unicode runes plus controls, saves exactly the local revision', (
    a,
    t,
  ) async {
    final status = keyOf('telemetry');
    expect(find.descendant(of: status, matching: find.text('Prism')), findsOneWidget);
    expect(find.descendant(of: status, matching: find.bySemanticsLabel('在线')), findsOneWidget);
    expect(find.text('索引中 1,284 / 1,310'), findsOneWidget);
    for (final invalid in ['🌙' * 25, '称\n呼', 'a\rb', 'f\u001bg', 'a\u007f', 'z\u0080', '\u2028']) {
      await a.text(fieldWithin('soul-name'), invalid);
      expect(t.widget<PrismButton>(keyOf('save-soul')).onPressed, isNull, reason: invalid);
      expect(find.textContaining('不能包含换行'), findsOneWidget);
    }
    expect((await a.request(const GetStatus())).pending, 0);
    await a.text(fieldWithin('soul-name'), '🌙' * 24);
    await a.text(fieldWithin('soul-text'), '回答时请保留原文。');
    await a.click(keyOf('save-soul'));
    final item = await a.request(const GetObject('soul')) as SoulObject;
    expect(item.name, '🌙' * 24);
    expect(item.v, 5);
    expect(item.text, '回答时请保留原文。');
    await a.restart(route: soul);
    expect(t.widget<TextField>(fieldWithin('soul-name')).controller!.text, '🌙' * 24);
  }, route: soul);
  phase3Test('06 remote soul edit cannot be overwritten with a stale editor', (a, t) async {
    await a.text(fieldWithin('soul-text'), '本机尚未保存');
    await a.request(
      const SaveEdits([
        Edit('soul', {'name': '修改后'}, id: 'soul', expected: 4),
      ]),
    );
    await a.settle();
    expect(find.textContaining('另一端修改'), findsOneWidget);
    expect(t.widget<PrismButton>(keyOf('save-soul')).onPressed, isNull);
    await a.click(find.text('载入最新版本'));
    expect(t.widget<TextField>(fieldWithin('soul-name')).controller!.text, '修改后');
  }, route: soul);

  for (final mode in ['disabled', 'indexing', 'ready', 'partial', 'unavailable']) {
    phase3Test(
      '06 only an active index exposes progress for $mode',
      (a, t) async {
        expect(keyOf('telemetry'), findsOneWidget);
        expect(find.text('索引中 7 / 10'), mode == 'indexing' ? findsOneWidget : findsNothing);
        expect(find.textContaining('E1'), findsNothing);
        expect(find.textContaining('gpt-6.3-astra'), findsNothing);
      },
      route: soul,
      semantic: {
        'state': mode,
        'ready': mode == 'ready' ? 10 : 7,
        'total': 10,
        'partial': mode == 'partial' ? 3 : 0,
      },
    );
  }
  phase3Test(
    '06 memory evidence distinguishes basis, correction, archive and restore update one item',
    (a, t) async {
      final m = keyOf('memory-memory-book');
      Finder here(String text) => find.descendant(of: m, matching: find.textContaining(text));
      await a.click(here('处来源'));
      expect(here('依据 · 读书会的讨论顺序'), findsOneWidget);
      expect(here('来源 · 上次分享提纲'), findsOneWidget);
      await a.click(here('编辑'));
      await a.text(fieldWithin('memory-edit'), '加上版次，保留页码。');
      await a.click(here('保存'));
      expect(here('加上版次'), findsOneWidget);
      await a.click(keyOf('memory-more-memory-book'));
      await a.click(find.text('停用'));
      expect(m, findsNothing);
      await a.click(keyOf('tier-archived'));
      await a.click(keyOf('memory-more-memory-book'));
      await a.click(find.text('恢复'));
      await a.click(keyOf('tier-core'));
      expect(here('加上版次'), findsOneWidget);
      final saved = await a.request(const GetObject('memory-book')) as MemoryObject;
      expect(saved.v, 4);
      expect(saved.enabled, isTrue);
      expect(saved.status, 'active');
      expect(saved.evidence.map((r) => r.id), ['book', 'outline']);
      await a.restart(route: soul);
      expect(here('加上版次'), findsOneWidget);
    },
    route: soul,
  );
  phase3Test('06 automation toggle, schedule validation, weekly edit and explicit stop', (
    a,
    t,
  ) async {
    final tile = keyOf('automation-night');
    await a.click(keyOf('automation-toggle-night'));
    expect((await a.request(const GetObject('night')) as AutomationObject).enabled, isFalse);
    await a.click(keyOf('automation-toggle-night'));
    await a.click(find.descendant(of: tile, matching: find.text('修改周期')));
    await pickDateTime(a, 'automation-at', DateTime(2027, 2, 15, 21, 9));
    await pickDateTime(a, 'automation-expiry', DateTime(2027, 2, 15, 20, 9));
    await a.click(dialogText('保存'));
    expect(find.textContaining('到期时间需晚于首次执行'), findsOneWidget);
    await pickDateTime(a, 'automation-expiry', DateTime(2027, 3, 15, 21, 9));
    await a.click(dialogText('每周'));
    await a.click(dialogText('保存'));
    final changed = await a.request(const GetObject('night')) as AutomationObject;
    expect(changed.repeat, 'weekly');
    expect(wall(changed.at), DateTime(2027, 2, 15, 21, 9));
    expect(changed.enabled, isTrue);
    expect(changed.zone, 'Asia/Shanghai');
    await a.click(find.descendant(of: tile, matching: find.text('停止')));
    await a.click(dialogText('确认停止'));
    expect(tile, findsNothing);
    final off = await a.request(const GetObject('night')) as AutomationObject;
    expect(off.enabled, isFalse);
    expect(off.status, 'archived');
  }, route: soul);
  phase3Test('06 all 15 tools persist on one policy; search shutdown explains both consequences', (
    a,
    t,
  ) async {
    final tools = toolGroups.values.expand((g) => g.keys).toSet();
    expect(tools, hasLength(15));
    expect(toolGroups, hasLength(4));
    final before = await policy(a);
    var v = before.v;
    for (final name in tools) {
      final finder = keyOf('tool-$name');
      final enabled = t.widget<PrismSwitch>(finder).value;
      await a.click(finder);
      if (name == 'search_memory') {
        expect(find.textContaining('将清除语义索引并暂停后台探索，本机文字搜索仍可用'), findsOneWidget);
        await a.click(dialogText('取消'));
        expect((await policy(a)).v, v);
        await a.click(finder);
        await a.click(dialogText('确认关闭'));
      }
      final p = await policy(a);
      expect(p.v, ++v);
      expect(p.disabledTools.contains(name), enabled);
      expect(p.disabledTools, contains('other:extension'));
      expect(p.rules, before.rules);
    }
    await a.click(keyOf('policy-background'));
    expect((await policy(a)).background, isFalse);
    await a.restart(route: perms);
    expect(
      (await policy(a)).disabledTools,
      unorderedEquals({'other:extension', ...tools}..remove('prism:open')),
    );
    expect(find.text('语义搜索已暂停'), findsOneWidget);
    expect(t.widget<PrismSwitch>(keyOf('tool-search_memory')).value, isFalse);
  }, route: perms);

  phase3Test(
    '06 create, edit, remove note rule immediately reprojects graph and memory, leaves owner original',
    (a, t) async {
      const k = (id: 'rest', list: false);
      final graph = a.container.listen(graphProvider(k), (_, _) {}, fireImmediately: true);
      try {
        await a.settle();
        expect(graph.read().requireValue.count, 4);
        await a.click(keyOf('new-exception'));
        await a.click(keyOf('rule-target'));
        await a.text(fieldWithin('object-search'), '沿着河走');
        await a.click(keyOf('pick-river'));
        await a.click(dialogText('保存例外'));
        expect((await policy(a)).rules.last, {'id': 'river', 'mode': 'denied'});
        expect(graph.read().requireValue.count, 3);
        final memories = await a.request(const LoadGovernance());
        expect(memories.memories.map((m) => m.id), isNot(contains('memory-evening')));
        expect((await a.request(const GetObject('river')))!.text, contains('桥洞'));
        await a.click(keyOf('exception-3'));
        await a.click(dialogText('只读'));
        await a.click(dialogText('保存例外'));
        expect((await policy(a)).rules.last['mode'], 'read_only');
        expect(graph.read().requireValue.count, 4);
        await a.click(keyOf('exception-3'));
        await a.click(dialogText('移除例外'));
        await a.click(dialogText('确认移除'));
        expect((await policy(a)).rules, hasLength(3));
        expect(graph.read().requireValue.count, 4);
      } finally {
        graph.close();
      }
    },
    route: perms,
  );
  phase3Test(
    '06 collection, type, and UTC time range rules compose without changing other fields',
    (a, t) async {
      await a.click(keyOf('new-exception'));
      await a.click(dialogText('集合'));
      await a.click(keyOf('rule-target'));
      await a.click(keyOf('pick-movies'));
      await a.click(dialogText('禁止分析'));
      await a.click(dialogText('保存例外'));
      expect((await policy(a)).rules.last, {'collectionId': 'movies', 'mode': 'no_analysis'});
      await a.click(keyOf('new-exception'));
      await a.click(dialogText('对象类型'));
      await a.click(dialogText('经历'));
      await a.click(dialogText('只读'));
      await a.click(dialogText('保存例外'));
      expect((await policy(a)).rules.last, {'type': 'experience', 'mode': 'read_only'});
      await a.click(keyOf('new-exception'));
      await a.click(dialogText('时间段'));
      await pickDateTime(a, 'rule-from', DateTime(2026, 12, 9, 10));
      await pickDateTime(a, 'rule-to', DateTime(2026, 12, 1, 23));
      await a.click(dialogText('保存例外'));
      expect(find.textContaining('结束时间需晚于'), findsOneWidget);
      await pickDateTime(a, 'rule-to', DateTime(2026, 12, 25, 23));
      await a.click(dialogText('保存例外'));
      final p = await policy(a);
      expect(p.rules, hasLength(6));
      expect(wall(p.rules.last.string('from')), DateTime(2026, 12, 9, 10));
      expect(wall(p.rules.last.string('to')), DateTime(2026, 12, 25, 23));
      expect((await a.request(const GetNeighborhood('rest'))).count, 3);
      await a.click(keyOf('policy-mode'));
      await a.click(dialogText('移除例外'));
      expect((await policy(a)).rules, isEmpty);
      expect((await policy(a)).disabledTools, p.disabledTools);
    },
    route: perms,
  );

  phase3Test(
    '06 tightening policy instantly withdraws linked citations, plans and task sources',
    (a, t) async {
      await a.request(
        const SaveEdits([
          Edit('artifact', {
            'title': '计划草稿',
            'kind': 'plan',
            'conversationId': 'prism:main',
            'refs': [
              {'id': 'book', 'v': 3},
            ],
          }, id: 'plan'),
        ]),
      );
      await a.settle();
      expect(find.textContaining('来源 · 读书会的讨论顺序'), findsOneWidget);
      expect((await a.request(LoadDay(DateTime.now()))).plans, hasLength(1));
      expect((await a.request(const LoadTask('asking')))!.request, isNotNull);
      final before = await policy(a);
      await a.request(
        SaveEdits([
          Edit(
            'policy',
            {
              'rules': [
                ...before.rules,
                {'id': 'book', 'mode': 'no_analysis'},
              ],
            },
            id: before.id,
            expected: before.v,
          ),
        ]),
      );
      await a.settle();
      expect(find.textContaining('来源 · 读书会的讨论顺序'), findsNothing);
      expect(find.textContaining('来源 · 上次分享提纲'), findsOneWidget);
      expect(await a.request(const GetProjectedObject('book')), isNull);
      expect((await a.request(const GetObject('book')))!.title, '读书会的讨论顺序');
      expect((await a.request(LoadDay(DateTime.now()))).plans, isEmpty);
      expect((await a.request(const LoadTask('asking')))!.request, isNull);
    },
    route: '/notes/memory-book',
  );
  phase3Test('06 ledger filters, actor, evidence, actual versions and deep links to schedules', (
    a,
    t,
  ) async {
    await a.click(find.text('触发来源'));
    await a.click(keyOf('filter-触发来源-tidy'));
    expect(keyOf('event-w:tidy'), findsOneWidget);
    expect(keyOf('event-w:done'), findsNothing);
    await a.click(find.text('对象类型'));
    await a.click(keyOf('filter-对象类型-record'));
    await a.click(find.text('结果状态'));
    await a.click(keyOf('filter-结果状态-committed'));
    await a.click(keyOf('event-w:tidy'));
    expect(find.text('v1'), findsWidgets);
    expect(find.text('v2'), findsWidgets);
    expect(find.textContaining('触发依据 · 后台整理'), findsWidgets);
    expect(find.textContaining('修改了正文'), findsOneWidget);
    expect(find.textContaining('用量 · '), findsNothing);
    await a.click(find.text('「第一章的提问」 ›'));
    expect(a.path, '/notes/safe');
    a.go(ledger);
    await a.settle();
    await a.click(keyOf('event-o:planned'));
    expect(find.text('v0'), findsNothing);
    expect(find.text('v1'), findsWidgets);
    await a.click(find.text('「校对样稿」 ›'));
    expect(find.text('调整日程'), findsOneWidget);
  }, route: ledger);
  phase3Test('06 partial undo restores only matching v2 and removes newly added fields', (
    a,
    t,
  ) async {
    expect(keyOf('undo-o:change'), findsNothing);
    await a.click(keyOf('undo-w:tidy'));
    expect(find.textContaining('已修改或版本冲突'), findsOneWidget);
    expect(find.textContaining('保留手改的提纲」 · 原为 v2，当前 v3'), findsOneWidget);
    expect(find.text('只撤销匹配的 1 项'), findsOneWidget);
    await a.click(keyOf('confirm-undo'));
    final manual = await a.request(const GetObject('manual'));
    final safe = await a.request(const GetObject('safe'));
    expect(manual!.text, '我的手动修改');
    expect(manual.v, 3);
    expect(safe!.text, '原文内容');
    expect(safe.v, 3);
    expect(safe.data.containsKey('extra'), isFalse);
    expect((await a.request(const GetStatus())).pending, 1);
    await a.restart(route: ledger);
    final replay = await a.request(const UndoActivities(['op-safe', 'op-manual']));
    expect(replay.applied, isEmpty);
    expect(replay.skipped, hasLength(2));
  }, route: ledger);
  phase3Test('06 second version check catches an edit after opening undo preview', (a, t) async {
    await a.click(keyOf('undo-w:tidy'));
    await a.request(
      const SaveEdits([
        Edit('record', {'text': '预览后的手改'}, id: 'safe', expected: 2),
      ]),
    );
    await a.settle();
    await a.click(keyOf('confirm-undo'));
    expect(find.textContaining('以下资料版本变化'), findsOneWidget);
    expect((await a.request(const GetObject('safe')))!.text, '预览后的手改');
    expect((await a.request(const GetStatus())).pending, 1);
  }, route: ledger);
  phase3Test(
    '06 heads-only offline phone never treats missing history as a new object',
    (a, t) async {
      final result = await a.request(const UndoActivities(['op-safe', 'op-manual']));
      expect(result.applied, isEmpty);
      expect(result.skipped, hasLength(2));
      expect((await a.request(const GetObject('safe')))!.v, 2);
      expect((await a.request(const GetStatus())).pending, 0);
    },
    route: ledger,
    mobile: true,
  );
}
