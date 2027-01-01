import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/dynamic_views/renderers/compare.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/graph/inspector.dart';
import 'package:prism_client/shell/navigation.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase4_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  for (final mobile in [false, true]) {
    phase4Test('list | density, side preview, boolean persists with extra fields', (a, t) async {
      await a.click(find.text('紧凑'));
      expect(find.text('标准'), findsOneWidget);
      if (!mobile) {
        await a.click(keyOf('record-walk1'));
        expect(keyOf('preview-walk1'), findsOneWidget);
      }
      await a.click(keyOf('check-walk0-favorite'));
      final row = await a.item('walk0');
      expect(row.v, 2);
      expect(row.data.mapAt('values')!['favorite'], true);
      expect(row.data.mapAt('extraData')!['retained'], true);
      expect(row.toJson()['futureEnvelope'], 123);
      if (mobile) {
        await a.click(keyOf('record-walk0'));
        expect(find.text('编辑记录'), findsOneWidget);
      }
      await a.restart(route: route4('list'));
      expect((await a.item('walk0')).v, 2);
    }, mobile: mobile);

    phase4Test(
      'table | sort, resize or freeze, edit, aggregates and cards',
      (a, t) async {
        expect(find.text('6 条'), findsNothing);
        final table = keyOf('data-table');
        expect(table, findsOneWidget);
        await a.click(find.text('合计'));
        expect(find.text('239 分钟'), findsOneWidget);
        await a.click(find.text('计数'));
        expect(find.text('6 条'), findsOneWidget);
        if (mobile) {
          final pinned = t.getRect(keyOf('frozen-walk0'));
          final moving = t.getRect(keyOf('cell-walk0-minutes'));
          await t.dragFrom(t.getCenter(table) + const Offset(44, 0), const Offset(-240, 0));
          await a.settle();
          expect(t.getRect(keyOf('frozen-walk0')), pinned);
          expect(t.getRect(keyOf('cell-walk0-minutes')).left, lessThan(moving.left));
          await a.click(find.text('卡片'));
          expect(table, findsNothing);
          expect(find.textContaining('步行时间  ·  42'), findsWidgets);
          await a.click(find.descendant(of: keyOf('renderer-table'), matching: find.text('表格')));
        } else {
          final width = t.getSize(keyOf('cell-walk0-name')).width;
          await t.drag(keyOf('resize-name'), const Offset(55, 0));
          await a.settle();
          expect(t.getSize(keyOf('cell-walk0-name')).width, greaterThan(width));
        }
        await a.click(keyOf('sort-minutes'));
        expect(
          t.getTopLeft(keyOf('cell-walk5-name')).dy,
          lessThan(t.getTopLeft(keyOf('cell-walk0-name')).dy),
        );
        await a.click(keyOf('cell-walk0-minutes'));
        await a.text(fieldWithin('input-minutes-0'), '58');
        await a.click(keyOf('entry-save'));
        final row = await a.item('walk0');
        expect(row.v, 2);
        expect(row.data.mapAt('values')!['minutes'], 58);
      },
      kind: 'table',
      mobile: mobile,
    );

    phase4Test(
      'gallery | posters, source and compare deep links',
      (a, t) async {
        expect(keyOf('poster-movie0'), findsOneWidget);
        final r = t.getRect(keyOf('poster-movie0'));
        expect(t.getRect(keyOf('poster-movie2')).top, mobile ? greaterThan(r.top) : r.top);
        await a.click(keyOf('gallery-open-movie2'));
        expect(find.byType(CompareView), findsOneWidget);
        if (!mobile) {
          await a.click(keyOf('compare-history'));
          expect(find.text('第一次只顾着看海。'), findsOneWidget);
        }
        await a.click(find.text('返回'));
        await a.click(keyOf('gallery-open-movie0'));
        expect(a.path, notePath('source0'));
        expect(find.textContaining('听完了全部片尾曲', findRichText: true), findsWidgets);
      },
      kind: 'films',
      mobile: mobile,
    );

    phase4Test(
      'document | curated originals, assistant, exception, citations, return to notes',
      (a, t) async {
        await a.waitFor(find.byType(Image));
        expect(find.textContaining('AI 助手整理（基于 4 篇原件）'), findsOneWidget);
        expect(find.textContaining('也有例外'), findsOneWidget);
        expect(find.textContaining('本人原件'), findsWidgets);
        await a.click(keyOf('cite-sea'));
        expect(a.path, notePath('sea'));
        await a.visit('topic');
        await a.click(keyOf('original-cloud'));
        expect(a.path, notePath('cloud'));
        await a.visit('topic');
        await a.click(keyOf('ask-topic'));
        expect(keyOf('ask-pane'), findsOneWidget);
        expect(keyOf('ask-input'), findsOneWidget);
        expect(a.path, '${topicPath('light')}?ask=1');
        await a.key(LogicalKeyboardKey.escape, ctrl: false);
        expect(a.path, topicPath('light'));
        await a.click(keyOf('add-record'));
        await a.click(keyOf('reference-source1'));
        expect((await a.item('light')).v, 2);
        final members = (await a.sheet('topic')).rows;
        expect(members, hasLength(4));
        expect(members.map((row) => row.id), contains('source1'));
      },
      kind: 'topic',
      mobile: mobile,
    );

    phase4Test(
      'form | validation and all seven input types through encrypted media cache',
      (a, t) async {
        await a.click(keyOf('entry-save'));
        expect(find.textContaining('请填写「地点名称」'), findsOneWidget);
        await a.text(fieldWithin('input-name-0'), '桥边的树');
        await a.text(fieldWithin('input-date-0'), '2026-02-31');
        await a.click(keyOf('entry-save'));
        expect(find.textContaining('有效日期'), findsOneWidget);
        await a.text(fieldWithin('input-date-0'), '2026-12-29');
        if (mobile) await a.click(keyOf('input-state-0'));
        await a.click(mobile ? menuOption('想去') : find.text('想去'));
        await a.text(fieldWithin('input-minutes-0'), 'NaN');
        await a.click(keyOf('entry-save'));
        expect(find.textContaining('有效数字'), findsOneWidget);
        await a.text(fieldWithin('input-minutes-0'), '27.5');
        await a.click(find.text('是'));
        await a.click(keyOf('input-note-0'));
        await a.click(keyOf('reference-cloud'));
        await a.click(keyOf('input-photoField-0'));
        expect(find.text('river.png'), findsOneWidget);
        await a.click(keyOf('entry-save'));
        final book = await a.sheet('form');
        final saved = book.rows.singleWhere((o) => o.title == '桥边的树');
        expect(saved.values, containsPair('minutes', 27.5));
        expect(saved.values, containsPair('favorite', true));
        expect(saved.values, containsPair('state', '想去'));
        expect(saved.values, containsPair('note', 'cloud'));
        expect(saved.values, containsPair('date', '2026-12-29'));
        expect(saved.values['photoField'], true);
        expect(
          (await a.request(CollectionCover(saved.ref, field: 'photoField')))!.length,
          greaterThan(100),
        );
        await a.click(keyOf('form-choose'));
        await a.click(menuOption(saved.title));
        await a.text(fieldWithin('input-minutes-0'), '30');
        await a.click(keyOf('entry-save'));
        final edited = (await a.sheet('form')).rows.singleWhere((o) => o.id == saved.id);
        expect(edited.version, 2);
        expect(edited.values['minutes'], 30);
        expect(edited.values['photoField'], true);
      },
      kind: 'form',
      mobile: mobile,
    );

    phase4Test(
      'timeline | independent occurred, created and planned dates with detail',
      (a, t) async {
        final original = await a.sheet('timeline');
        expect(original.rows.first.time['start'], isNotNull);
        await a.click(find.text('记录时间'));
        expect(find.textContaining('2026.12.26'), findsWidgets);
        await a.click(find.text('开始时间'));
        expect(find.textContaining('2026.12.27'), findsWidgets);
        await a.click(find.text('发生时间'));
        expect(find.textContaining('2026.12.28'), findsWidgets);
        await a.click(keyOf('time-walk0'));
        expect(find.text('编辑记录'), findsOneWidget);
      },
      kind: 'timeline',
      mobile: mobile,
    );

    phase4Test(
      'calendar | month, week, day list and prefilled date on add',
      (a, t) async {
        await a.click(keyOf('date-2026-12-26'));
        expect(keyOf('day-event-walk1'), findsOneWidget);
        if (!mobile) {
          await a.click(find.text('周'));
          expect(keyOf('date-2026-12-01'), findsNothing);
          await a.click(find.text('月'));
        }
        await a.click(keyOf('date-2026-12-15'));
        await a.click(keyOf('calendar-add'));
        expect(t.widget<TextField>(fieldWithin('input-date-0')).controller!.text, '2026-12-15');
        await a.text(fieldWithin('input-name-0'), '傍晚绕一圈');
        await a.click(keyOf('entry-save'));
        expect(find.text('傍晚绕一圈'), findsNWidgets(mobile ? 1 : 2));
      },
      kind: 'calendar',
      mobile: mobile,
    );

    phase4Test(
      'board | move via menu and paging or desktop drag with revision guard',
      (a, t) async {
        await a.click(keyOf('move-walk2'));
        await a.click(menuOption('在路上'));
        expect((await a.item('walk2')).data.mapAt('values')!['state'], '在路上');
        if (mobile) {
          await t.fling(keyOf('board-pages'), const Offset(-277, 0), 1200);
          await a.settle(loops: 9);
          expect(find.text('在路上 · 2 / 3'), findsOneWidget);
          expect(keyOf('board-walk2').hitTestable(), findsOneWidget);
        } else {
          final source = t.getCenter(keyOf('board-walk3'));
          final target = t.getCenter(keyOf('column-已到访'));
          final drag = await t.startGesture(source, kind: PointerDeviceKind.mouse);
          for (var i = 1; i <= 8; i++) {
            await drag.moveTo(Offset.lerp(source, target, i / 8)!);
            await t.pump(const Duration(milliseconds: 40));
          }
          await drag.up();
          await a.settle();
          expect((await a.item('walk3')).data.mapAt('values')!['state'], '已到访');
        }
      },
      kind: 'board',
      mobile: mobile,
    );

    phase4Test(
      'compare | prioritize accepted contradiction, choose second and read differences',
      (a, t) async {
        if (mobile) {
          await t.tap(find.text('第二条'));
          await a.settle();
        }
        expect(find.textContaining('已确认的反例'), findsWidgets);
        await t.tap(keyOf('compare-1'));
        await a.settle();
        await a.click(menuOption('旧书店的后院'));
        expect(find.text('旧书店的后院'), findsWidgets);
        expect(find.textContaining('处不同'), findsOneWidget);
        expect(find.textContaining('已确认的反例'), findsNothing);
        if (mobile) await a.click(find.text('第一条'));
        expect(find.text('河岸的白墙'), findsWidgets);
      },
      kind: 'compare',
      mobile: mobile,
    );

    phase4Test(
      'graph | confined canvas, inspector, verified neighbours and re-centering',
      (a, t) async {
        await a.waitFor(keyOf('graph-center'));
        final graph = t.widget<GraphCanvas>(find.byType(GraphCanvas)).graph;
        expect(graph.center?.id, 'walk0');
        expect(graph.count, 5);
        expect(graph.groups.values.every((g) => g.length <= 6), isTrue);
        expect(graph.groups.values.expand((g) => g).every((p) => p.relation.accepted), isTrue);
        expect(find.byType(NodeInspector), findsOneWidget);
        expect(keyOf('graph-add'), findsNothing);
        await a.click(keyOf('node-edge2'));
        await a.waitFor(keyOf('graph-center'));
        expect(t.widget<GraphCanvas>(find.byType(GraphCanvas)).graph.center!.id, 'walk3');
        await a.click(keyOf('local-graph-mode'));
        expect(find.byType(GraphList), findsOneWidget);
        expect(keyOf('reject-edge2'), findsNothing);
        await a.click(keyOf('list-edge2'));
        await a.waitFor(keyOf('graph-open'));
        expect(t.widget<NodeInspector>(find.byType(NodeInspector)).graph.center!.id, 'walk0');
        await a.click(keyOf('graph-open'));
        expect(find.text('编辑记录'), findsOneWidget);
      },
      kind: 'graph',
      mobile: mobile,
    );

    phase4Test(
      'chart | exact value, line, bar, distribution and accessible table',
      (a, t) async {
        final plot = keyOf('chart-plot');
        final p = t.getRect(plot);
        await t.tapAt(Offset(p.left + p.width / 12, p.center.dy));
        await a.settle();
        expect(t.widget<Text>(keyOf('chart-value')).data, contains('42 分钟'));
        await a.click(find.text('折线'));
        await a.click(keyOf('value-1'));
        expect(t.widget<Text>(keyOf('chart-value')).data, contains('24 分钟'));
        await a.click(find.text('分布'));
        expect(find.textContaining('按步行时间分布'), findsOneWidget);
        expect(find.text('1 条'), findsWidgets);
        await a.click(find.text('柱状'));
        await a.click(find.text('选择指标'));
        await a.click(menuOption('纬度'));
        expect(find.textContaining('30.309'), findsWidgets);
      },
      kind: 'chart',
      mobile: mobile,
    );

    phase4Test(
      'map | grouped coordinate selection, external consent denied, no requests',
      (a, t) async {
        expect(find.text('桥西 · 3'), findsOneWidget);
        expect(find.text('离线坐标 · 6 个点位'), findsOneWidget);
        await t.tap(keyOf('place-walk1'));
        await a.settle();
        expect(find.textContaining('30.31800'), findsWidgets);
        await a.click(keyOf('open-map'));
        expect(find.textContaining('可能联网'), findsOneWidget);
        await a.click(find.text('取消'));
        expect(a.library.network, 0);
        expect(find.byType(Image), findsNothing);
      },
      kind: 'map',
      mobile: mobile,
    );

    phase4Test(
      'navigation | hub, new collection, field editor, view creation and filtering',
      (a, t) async {
        if (mobile) {
          await a.click(keyOf('mobile-/collections'));
          expect(a.path, '/collections');
          await a.click(find.byTooltip('新建记录本'));
        } else {
          await a.click(find.byTooltip('新建集合'));
        }
        await a.text(fieldWithin('collection-name'), '带回家的书');
        await a.click(find.byTooltip('清晨'));
        await a.click(keyOf('create-book'));
        expect(a.path, startsWith('/collections/'));
        final id = Uri.parse(a.path).pathSegments.last;
        final book = await a.item(id);
        expect(book.data['color'], 'dawn');
        await a.click(keyOf('collection-actions'));
        await a.click(find.text('管理字段'));
        await a.click(keyOf('add-field'));
        await a.text(fieldWithin('field-label'), '作者');
        await a.click(find.text('确定'));
        await a.click(keyOf('save-fields'));
        final schema = await a.item(book.data.string('schemaId')!);
        expect(schema.v, 2);
        expect(schema.data.list<Json>('fields').last['label'], '作者');
        await a.click(keyOf('new-view'));
        await a.text(fieldWithin('view-name'), '新书画廊');
        expect(find.text('关系图'), findsNothing);
        await a.click(find.text('更多视图'));
        await a.click(menuOption('时间线'));
        expect(find.text('时间线'), findsOneWidget);
        await a.click(find.text('画廊').last);
        await a.click(keyOf('save-view'));
        expect(keyOf('renderer-gallery'), findsOneWidget);
        await a.visit('films');
        await a.click(viewTab('表格'));
        expect(a.path, collectionPath('films', view: 'film-table'));
        await a.click(keyOf('collection-actions'));
        await a.click(find.text('排序与筛选'));
        await a.text(fieldWithin('filter-film-table'), '渡轮');
        expect(find.text('共 1 条'), findsOneWidget);
        expect(find.text('红砖房'), findsNothing);
      },
      route: '/notes',
      mobile: mobile,
    );
  }

  phase4Test(
    'table | sticky headings survive vertical scrolling and sort',
    (a, t) async {
      final y = t.getTopLeft(keyOf('sort-name')).dy;
      await t.drag(keyOf('cell-walk0-name'), const Offset(0, -520));
      await a.settle();
      expect(t.getTopLeft(keyOf('sort-name')).dy, y);
      expect(keyOf('cell-walk0-name').hitTestable(), findsNothing);
    },
    kind: 'table',
    extra: 45,
  );

  phase4Test('desktop shortcuts | find views and topics and use explicit deep links', (a, t) async {
    await a.key(LogicalKeyboardKey.keyK);
    final query = fieldWithin('palette');
    await a.text(query, '看板');
    await a.click(find.descendant(of: keyOf('palette'), matching: find.text('看板')).last);
    expect(a.path, route4('board'));
    await a.key(LogicalKeyboardKey.keyK);
    await a.text(query, '那些我喜欢的光');
    await a.click(find.descendant(of: keyOf('palette'), matching: find.text('那些我喜欢的光')).last);
    expect(a.path, topicPath('light'));
    a.go('/views/film-table');
    await a.settle(loops: 10);
    expect(a.path, collectionPath('films', view: 'film-table'));
    await a.key(LogicalKeyboardKey.escape, ctrl: false);
    expect(a.path, '/collections');
  }, kind: 'hub');
}
