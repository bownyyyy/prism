import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/dynamic_views/renderers/form.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase4_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  phase4Test(
    'mobile records | open a saved table from the dock, then find the graph under notes',
    (a, t) async {
      expect(find.text('图谱'), findsNothing);
      await a.click(find.text('记录本'));
      expect(a.path, '/collections');
      expect(keyOf('mobile-/collections').hitTestable(), findsOneWidget);
      await a.click(find.text('手冲咖啡日志'));
      expect(a.path, route4('coffee'));
      expect(keyOf('data-table'), findsOneWidget);
      expect(keyOf('mobile-dock'), findsNothing);
      await t.binding.handlePopRoute();
      await a.settle();
      expect(a.path, '/collections');
      await a.click(find.text('看过的电影'));
      await a.click(viewTab('表格'));
      expect(a.path, collectionPath('films', view: 'film-table'));
      expect(
        find.descendant(of: keyOf('cell-movie0-film'), matching: find.text('末班渡轮')).hitTestable(),
        findsOneWidget,
      );
      await a.click(find.byTooltip('返回记录本'));
      await a.click(find.byTooltip('更多操作'));
      expect(menuOption('新建主题'), findsOneWidget);
      expect(menuOption('扩展管理'), findsOneWidget);
      await t.binding.handlePopRoute();
      await a.settle();
      expect(a.path, '/collections');
      await t.binding.handlePopRoute();
      await a.settle();
      expect(a.path, '/today');
      await a.click(keyOf('mobile-/notes'));
      await a.click(keyOf('notes-actions'));
      await a.click(menuOption('知识图谱'));
      expect(a.path, '/graph');
      await t.binding.handlePopRoute();
      await a.settle();
      expect(a.path, '/notes');
    },
    mobile: true,
    route: '/today',
  );
  for (final phone in [false, true]) {
    phase4Test(
      'navigation | open collection, topic, view and delivered view from chat',
      (a, t) async {
        for (final (id, target) in [
          ('walk-board', route4('board')),
          ('light', route4('topic')),
          ('coffee', route4('coffee')),
          ('collection-card', collectionPath('films', view: 'film-table')),
        ]) {
          a.go(chatPath('prism:main'));
          await a.waitFor(keyOf('citation-$id'));
          await a.click(keyOf('citation-$id'));
          await a.settle(loops: 6);
          expect(a.path, target);
        }
        for (final id in ['orphan', 'malformed-status', 'deleted-view']) {
          a.go('/views/$id');
          await a.settle();
          expect(find.text('这个视图暂不可用'), findsOneWidget);
          await a.click(find.text('查看全部集合'));
          expect(a.path, route4('hub'));
        }
      },
      mobile: phone,
      links: true,
      route: chatPath('prism:main'),
    );

    phase4Test('navigation | all tabs remain reachable and selected view is visible', (a, t) async {
      if (!phone) {
        await a.click(find.text('常用集合'));
        expect(a.path, route4('hub'));
        await a.click(keyOf('hub-walks'));
      }
      for (final kind in ['document', 'timeline', 'graph', 'list']) {
        final tab = viewTab(trailViewNames[kind]!);
        await a.click(tab);
        expect(a.path, route4(kind));
        final segments = t.widget<Segments>(
          find.ancestor(of: tab, matching: find.byType(Segments)),
        );
        expect(segments.scrollable, isTrue);
        expect(segments.items[segments.index], trailViewNames[kind]);
        expect(tab.hitTestable(), findsOneWidget);
        expect(keyOf('new-view').hitTestable(), findsOneWidget);
      }
    }, mobile: phone);
  }

  phase4Test('table | edit in place, cancel, validate, commit and close a stale cell', (
    a,
    t,
  ) async {
    const key = 'cell-walk0-minutes';
    final box = fieldWithin('input-minutes-0');
    await a.click(keyOf(key));
    expect(find.byType(EntryEditor), findsNothing);
    expect(t.getRect(keyOf('data-table')).contains(t.getCenter(box)), isTrue);
    await a.text(box, '67');
    await a.key(LogicalKeyboardKey.escape, ctrl: false);
    expect(box, findsNothing);
    expect(a.path, route4('table'));
    expect((await a.item('walk0')).v, 1);
    await a.click(keyOf(key));
    await a.text(box, 'NaN');
    await a.click(keyOf('entry-save'));
    expect(find.text('请填写有效数字。'), findsOneWidget);
    expect((await a.item('walk0')).v, 1);
    await a.text(box, '76.25');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await a.settle();
    expect((await a.item('walk0')).data.mapAt('values')!['minutes'], 76.25);
    await a.click(keyOf(key));
    await a.text(box, '2');
    final data = await a.sheet('table');
    await a.request(
      WriteEntry(data.version, const {'minutes': 50}, entry: const SourceRef('walk0', v: 2)),
    );
    await a.settle();
    expect(box, findsNothing);
    expect(find.text('50 分钟'), findsOneWidget);
    expect((await a.item('walk0')).v, 3);
  }, kind: 'table');

  phase4Test(
    'table | fit desktop remarks at scaled Windows width and scroll when truly narrow',
    (a, t) async {
      final right = keyOf('cell-cup0-remark');
      await a.waitFor(right);
      final bounds = t.getRect(keyOf('data-table'));
      expect(t.getRect(right).right, lessThanOrEqualTo(bounds.right));
      expect(keyOf('table-scrollbar'), findsNothing);
      final add = t.getRect(keyOf('add-record'));
      final newView = t.getRect(keyOf('new-view'));
      expect(newView.top, greaterThanOrEqualTo(add.bottom));
      expect(keyOf('add-record').hitTestable(), findsOneWidget);
      expect(keyOf('new-view').hitTestable(), findsOneWidget);
      t.view.physicalSize = const Size(700, 740);
      await a.settle();
      expect(keyOf('table-scrollbar'), findsOneWidget);
      await t.drag(keyOf('table-scrollbar'), const Offset(240, 0));
      await a.settle();
      expect(right.hitTestable(), findsOneWidget);
    },
    kind: 'coffee',
    size: const Size(1210, 795),
    scale: 1.06,
  );

  phase4Test(
    'board | long press and drop on adjacent column without a second finger',
    (a, t) async {
      final origin = t.getCenter(keyOf('board-walk2'));
      final drag = await t.startGesture(origin);
      await t.pump(const Duration(milliseconds: 650));
      await t.pump();
      expect(find.text('移到在路上'), findsOneWidget);
      final target = t.getCenter(keyOf('board-next'));
      for (var i = 1; i <= 8; i++) {
        await drag.moveTo(Offset.lerp(origin, target, i / 8)!);
        await t.pump(const Duration(milliseconds: 30));
      }
      await drag.up();
      await a.settle(loops: 10);
      final entry = await a.item('walk2');
      expect(entry.v, 2);
      expect(entry.data.mapAt('values')!['state'], '在路上');
      expect(find.text('在路上 · 2 / 3'), findsOneWidget);
      expect(keyOf('board-walk2').hitTestable(), findsOneWidget);
    },
    kind: 'board',
    mobile: true,
  );

  phase4Test('board | Alt+M moves the focused card with its original revision', (a, t) async {
    final label = find.descendant(of: keyOf('board-walk2'), matching: find.text('山脚下的茶园'));
    Focus.of(t.element(label)).requestFocus();
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyM);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await a.settle();
    await a.click(menuOption('已到访'));
    final entry = await a.item('walk2');
    expect(entry.v, 2);
    expect(entry.data.mapAt('values')!['state'], '已到访');
  }, kind: 'board');
}
