import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/update/update_controller.dart';
import 'package:prism_client/data/update/update_manifest.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/graph/graph.dart';
import 'package:prism_client/features/graph/inspector.dart';
import 'package:prism_client/features/settings/appearance.dart';
import 'package:prism_client/features/settings/note_triage.dart';
import 'package:prism_client/features/settings/settings.dart';
import 'package:prism_client/features/settings/update_section.dart';
import 'package:prism_client/features/settings/voice_settings.dart';
import 'package:prism_client/platform/update_bridge.dart';
import 'package:prism_client/shell/ui.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase3_app.dart';
import '../unit/ota_fixture.dart';

Finder _header(Type screen) =>
    find.descendant(of: find.byType(screen), matching: find.byType(PrismPageHeader));
Finder _tabs(Type screen) => find.descendant(of: _header(screen), matching: find.byType(Segments));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  for (final (width, scale) in [(390.0, 1.0), (320.0, 2.0)]) {
    phase3Test(
      'All settings tabs share a scrollable track at $width / $scale',
      (app, t) async {
        app.container.read(updateProvider)
          ..capabilities = UpdateCapabilities(updates: Directory('updates'))
          ..availableUpdate = ReleaseManifest.parse(jsonEncode(releaseData()));
        app.go('/settings');
        await app.settle();
        final tabs = _tabs(SettingsScreen);
        expect(tabs, findsOneWidget);
        expect(t.widget<PrismPageHeader>(_header(SettingsScreen)).compact, isTrue);
        final segments = t.widget<Segments>(tabs);
        expect(segments.scrollable, isTrue);
        expect(segments.items, ['外观', '设备', '冲突', '语音', '整理', '技能', '更新']);
        expect(find.byType(AppearancePage), findsOneWidget);
        expect(find.text('色彩比例'), findsNothing);
        expect(find.text('中性表面层级与语义色'), findsNothing);
        expect(find.text('数据整理'), findsNothing);
        final update = find.descendant(of: tabs, matching: find.text('更新'));
        expect(update, findsOneWidget);
        await app.click(update);
        expect(app.path, '/settings?tab=update');
        expect(t.widget<Segments>(tabs).index, 6);
        expect(t.getRect(tabs).contains(t.getCenter(update)), isTrue);
        final badge = find.descendant(
          of: _header(SettingsScreen),
          matching: find.bySemanticsLabel('有可用更新'),
        );
        expect(badge, findsOneWidget);
        expect(t.getRect(tabs).contains(t.getCenter(badge)), isTrue);
        expect(t.getCenter(badge).dx - t.getRect(update).right, inInclusiveRange(0, 10));
        expect(find.byType(UpdateSection), findsOneWidget);
        expect(find.text('更新镜像（可选）'), findsOneWidget);
        expect(find.textContaining('静默检查'), findsNothing);
        await app.click(find.descendant(of: tabs, matching: find.text('整理')));
        expect(app.path, '/settings?tab=triage');
        expect(t.widget<Segments>(tabs).index, 4);
        expect(find.byType(NoteTriage), findsOneWidget);
        expect(find.textContaining('待核对'), findsWidgets);
        await app.click(find.descendant(of: tabs, matching: find.text('语音')));
        expect(find.byType(VoiceSettings), findsOneWidget);
        expect(find.text('语音听写'), findsOneWidget);
        expect(find.textContaining('讯飞流式'), findsNothing);
        expect(t.takeException(), isNull);
      },
      route: '/graph',
      mobile: true,
      size: Size(width, 844),
      scale: scale,
    );
  }

  phase3Test(
    'An unsupported update deep link falls back to appearance',
    (app, t) async {
      final segments = t.widget<Segments>(_tabs(SettingsScreen));
      expect(segments.items, ['外观', '设备', '冲突', '语音', '整理', '技能']);
      expect(segments.index, 0);
      expect(find.byType(AppearancePage), findsOneWidget);
    },
    route: '/settings?tab=update',
    mobile: true,
  );

  for (final accept in [true, false]) {
    phase3Test(
      'Mobile graph reviews a suggestion in one tap ($accept)',
      (app, t) async {
        final tabs = _tabs(GraphScreen);
        expect(tabs, findsOneWidget);
        expect(t.widget<Segments>(tabs).items, ['全景', '聚焦']);
        expect(t.widget<Segments>(tabs).expand, isTrue);
        for (final action in ['列表', '搜索', '新建', '设置']) {
          expect(
            find.descendant(of: _header(GraphScreen), matching: find.byTooltip(action)),
            findsOneWidget,
          );
        }
        final viewer = keyOf(accept ? 'graph-viewer' : 'overview-viewer');
        expect(viewer, findsOneWidget);
        expect(t.getSize(viewer).height, greaterThan(400));
        expect(
          find.ancestor(of: viewer, matching: find.byType(SingleChildScrollView)),
          findsNothing,
        );
        final camera = t.widget<InteractiveViewer>(viewer).transformationController!;
        final before = camera.value.getTranslation().y;
        await t.drag(viewer, const Offset(0, 65));
        await app.settle();
        expect(camera.value.getTranslation().y, greaterThan(before));
        await app.click(find.byTooltip('放大'));
        final zoom = camera.value.getMaxScaleOnAxis();
        t.view.physicalSize = const Size(390, 820);
        await app.settle();
        expect(t.widget<InteractiveViewer>(viewer).transformationController, same(camera));
        expect(camera.value.getMaxScaleOnAxis(), closeTo(zoom, .001));
        if (accept) {
          expect(keyOf('node-candidate'), findsOneWidget);
          expect(find.text('回答'), findsNWidgets(2));
          expect(find.text('反例'), findsNWidgets(2));
        }
        expect(find.text('AI 发现 1'), findsOneWidget);
        await app.click(keyOf('graph-preview'));
        expect(find.byType(PrismSheetBody), findsOneWidget);
        expect(find.byType(NodeInspector), findsOneWidget);
        expect(find.text('问 AI'), findsOneWidget);
        expect(find.text('AI 发现的关联'), findsOneWidget);
        expect(find.text('确认'), findsOneWidget);
        expect(find.text('忽略'), findsOneWidget);
        await app.click(find.text(accept ? '确认' : '忽略'));
        expect(find.text('AI 发现的关联'), findsNothing);
        expect(find.byType(NodeInspector), findsOneWidget);
        final edge = await app.request(const GetObject('candidate'));
        expect(edge?.status, accept ? 'accepted' : 'rejected');
        expect(edge?.v, 2);
        final graph = await app.request(const LoadGraph('rest', includeCandidates: true));
        expect(graph.candidates, isEmpty);
        expect(graph.count, accept ? 5 : 4);
        expect(keyOf('inspect-candidate'), accept ? findsOneWidget : findsNothing);
        expect(t.takeException(), isNull);
      },
      mobile: true,
      route: accept ? '/graph?id=rest' : '/graph',
    );
  }

  phase3Test(
    'Ask AI on a question creates a draft without an unsupported context',
    (app, t) async {
      await app.click(keyOf('graph-preview'));
      await app.click(find.text('问 AI'));
      expect(find.byType(NodeInspector), findsNothing);
      final uri = Uri.parse(app.path);
      expect(uri.path, '/assistant');
      final id = uri.queryParameters['chat']!;
      final chat = await app.request(GetObject(id));
      expect(chat?.title, questionTitle);
      expect(chat?.data.containsKey('contextId'), isFalse);
      final draft = await app.request(GetDraft(DraftKeys.chat(id)));
      expect(draft?['text'], '关于「$questionTitle」，帮我梳理相关笔记与思路：');
    },
    mobile: true,
    route: '/graph?id=rest',
  );

  phase3Test(
    'A record opens its own ask route and the graph search uses PrismSearchBar',
    (app, t) async {
      await app.click(find.descendant(of: _header(GraphScreen), matching: find.byTooltip('搜索')));
      expect(find.byType(PrismSearchBar), findsOneWidget);
      await app.click(keyOf('pick-river'));
      await app.click(keyOf('graph-preview'));
      await app.click(find.text('问 AI'));
      expect(app.path, '/notes/river?ask=1');
    },
    route: '/graph',
    mobile: true,
  );

  phase3Test(
    'An existing link can only be removed through its menu and confirmation',
    (app, t) async {
      await app.click(keyOf('graph-list-toggle'));
      final link = keyOf('list-river-edge');
      expect(find.byTooltip('拒绝联系'), findsNothing);
      expect(
        find.descendant(of: link, matching: find.textContaining(RegExp(r'v\d+'))),
        findsNothing,
      );
      await t.ensureVisible(link);
      await t.longPress(link);
      await app.settle();
      expect(find.byType(PrismActionList), findsOneWidget);
      await app.click(find.text('移除联系'));
      expect((await app.request(const GetObject('river-edge')))?.status, 'accepted');
      await app.click(find.text('确认移除'));
      expect(link, findsNothing);
      expect((await app.request(const GetObject('river-edge')))?.status, 'rejected');
    },
    route: '/graph?id=rest',
    mobile: true,
  );

  phase3Test('Desktop keeps one graph header, an inline inspector and full settings tab names', (
    app,
    t,
  ) async {
    expect(_header(GraphScreen), findsOneWidget);
    expect(t.widget<PrismPageHeader>(_header(GraphScreen)).window, isTrue);
    expect(find.byType(NodeInspector), findsOneWidget);
    expect(find.text('AI 发现的关联'), findsOneWidget);
    await app.click(find.descendant(of: _tabs(GraphScreen), matching: find.text('聚焦')));
    expect(app.path, '/graph?id=rest');
    expect(find.byType(NodeInspector), findsOneWidget);
    expect(find.text('问 AI'), findsOneWidget);
    app.container.read(updateProvider).capabilities = UpdateCapabilities(
      updates: Directory('updates'),
    );
    app.go('/settings?tab=update');
    await app.settle();
    final segments = t.widget<Segments>(_tabs(SettingsScreen));
    expect(segments.items, ['外观', '设备与同步', '冲突', '语音', '笔记整理', '技能', '关于与更新']);
    expect(segments.index, 6);
  }, route: '/graph');

  phase3Test(
    'Archiving from triage offers a version-checked undo',
    (app, t) async {
      final note = (await app.request(
        const SaveEdits([
          Edit('record', {'title': '旧笔记', 'source': 'AI', 'text': '待整理的笔记'}),
        ]),
      )).single;
      await app.settle();
      await app.click(keyOf('${note.id}-softArchive'));
      expect((await app.request(GetObject(note.id)))?.data['archived'], isTrue);
      await app.click(find.text('撤销'));
      expect((await app.request(GetObject(note.id)))?.data['archived'], isFalse);
      expect(keyOf('triage-${note.id}'), findsOneWidget);
    },
    route: '/settings?tab=triage',
    mobile: true,
  );

  phase3Test(
    'Short handsets reserve space for the zoom controls and let users refocus',
    (app, t) async {
      final controls = t.getRect(find.byTooltip('回到中心'));
      final lastNode = t.getRect(keyOf('node-counter-edge'));
      expect(lastNode.bottom, lessThan(controls.top));
      await app.click(keyOf('node-counter-edge'));
      expect(app.path, '/graph?id=dinner&trail=rest');
      await app.click(find.byTooltip('返回上个节点'));
      expect(app.path, '/graph?id=rest');
    },
    mobile: true,
    size: const Size(320, 568),
    route: '/graph?id=rest',
  );
}
