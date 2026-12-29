import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/dynamic_views/view_registry.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase4_app.dart';

Future<void> _edit(PhaseApp app, String type, String id, Json patch) async {
  final item = await app.request(GetObject(id));
  await app.request(SaveEdits([Edit(type, patch, id: id, expected: item?.v ?? 0)]));
  await app.settle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  for (final mobile in [false, true]) {
    phase4Test(
      'privacy | every renderer, reference choices and aggregates exclude protected rows and fields',
      (a, t) async {
        const denied = [
          '绝密记录标题',
          '绝密集合',
          '绝密地点',
          '受限的笔记',
          '仅记录的原文',
          '不可见的引用',
          '99999999',
          '98765',
          '123456',
          '隐藏值',
        ];
        for (final kind in trailViewNames.keys) {
          await a.visit(kind);
          final state = await a.sheet(kind);
          expect(state.rows.length, 7);
          final projected = state.rows.singleWhere((r) => r.id == 'field-protected');
          expect(projected.values.containsKey('minutes'), isFalse);
          expect(projected.title, '还可以看到名称');
          expect(projected.locked, contains('minutes'));
          expect(state.rows.singleWhere((r) => r.id == 'walk5').readOnly, isTrue);
          for (final token in denied) {
            expect(
              find.textContaining(token, findRichText: true),
              findsNothing,
              reason: '$kind projected $token',
            );
            expect(
              jsonEncode([
                for (final r in state.rows) [r.title, r.text, r.values, r.links],
              ]),
              isNot(contains(token)),
            );
          }
          if (kind == 'table') {
            expect(find.text('共 7 条'), findsOneWidget);
            await a.click(find.text('合计'));
            expect(find.text('239 分钟'), findsOneWidget);
            await a.click(find.text('平均'));
            expect(find.text('39.83 分钟'), findsOneWidget);
            await a.click(find.text('计数'));
            expect(find.text('6 条'), findsOneWidget);
          }
          if (kind == 'chart') {
            expect(find.text('6 项'), findsOneWidget);
            await a.click(find.text('分布'));
            expect(find.text('6 项'), findsOneWidget);
          }
          if (kind == 'form') {
            await a.click(keyOf('input-note-0'));
            await a.text(fieldWithin('reference-search'), '受限');
            expect(find.text('没有可选的资料'), findsOneWidget);
            await a.text(fieldWithin('reference-search'), '仅记录');
            expect(find.text('没有可选的资料'), findsOneWidget);
            await a.text(fieldWithin('reference-search'), '云缝');
            await a.click(keyOf('reference-cloud'));
          }
        }
        expect((await a.request(const FindCollections('绝密'))), isEmpty);
        a.go(collectionPath('secret-book'));
        await a.settle();
        expect(find.text('绝密集合'), findsNothing);
        expect(find.text('这页暂时无法查看'), findsOneWidget);
      },
      mobile: mobile,
      guards: true,
    );

    phase4Test(
      'malformed | unknown component, bad field, invalid action and query are read only',
      (a, t) async {
        for (final (i, patch) in <Json>[
          {'kind': 'future-script', 'script': 'PRIVATE_CANARY'},
          {
            'fields': ['not-present'],
          },
          {
            'kind': {'op': 'script'},
          },
          {
            'fields': [7, 'name'],
          },
          {'fields': 'name'},
          {
            'actions': ['execute'],
          },
          {'group': 12},
          {
            'filter': [1, 2, 3],
          },
          {'desc': 'no'},
          {'sort': 'not-a-key'},
          {'computed': 'PRIVATE_CANARY'},
          {
            'computed': [
              {
                'pluginId': 'brew-ratio',
                'inputs': {'water': 10},
              },
            ],
          },
          {
            'computed': [
              {'pluginId': 'brew-ratio', 'decimals': 100},
            ],
          },
        ].indexed) {
          await _edit(a, 'view', 'bad$i', {
            'title': '兼容模式 $i',
            'kind': 'table',
            'collectionId': 'walks',
            ...patch,
          });
          a.go(collectionPath('walks', view: 'bad$i'));
          await a.settle();
          expect(keyOf('renderer-list'), findsOneWidget);
          expect(find.textContaining('只读列表'), findsOneWidget);
          expect(keyOf('add-record'), findsNothing);
          expect(keyOf('new-view'), findsNothing);
          expect(find.textContaining('PRIVATE_CANARY'), findsNothing);
          expect(find.text('河岸的白墙'), findsWidgets);
          final data = await a.request(LoadCollection((id: 'walks', view: 'bad$i')));
          expect(data!.editable, isFalse);
          expect(data.rows.every((r) => r.readOnly), isTrue);
          expect(t.takeException(), isNull);
        }
        await _edit(a, 'collection', 'walks', {
          'query': {'where': 'bad'},
        });
        await a.visit('table');
        expect(find.textContaining('只读列表'), findsOneWidget);
        expect(find.byType(ErrorWidget), findsNothing);
        expect(a.library.network, 0);
      },
      mobile: mobile,
    );

    phase4Test(
      'malformed | missing type, corrupt enumeration and unknown type do not discard originals',
      (a, t) async {
        for (final broken in <Object?>[
          {'id': 'bad', 'label': '不认识'},
          {'id': 'state', 'type': 'enum', 'label': '进展', 'options': 'string'},
          {'id': 'amount', 'type': 'formula', 'label': '数量'},
          {'id': 'name', 'type': 'text', 'label': 3},
          {'id': 1, 'type': 'text', 'label': '错号'},
          null,
        ]) {
          await _edit(a, 'schema', 'walk-schema', {
            'fields': [...fieldSet, broken],
          });
          await a.settle();
          expect(keyOf('renderer-list'), findsOneWidget);
          expect(find.textContaining('只读列表'), findsOneWidget);
          expect(keyOf('add-record'), findsNothing);
          expect((await a.item('walk0')).data.mapAt('values')!['name'], '河岸的白墙');
          expect(t.takeException(), isNull);
        }
      },
      kind: 'gallery',
      mobile: mobile,
    );

    phase4Test(
      'revocation | gallery, wiki, sidebar, ref choices and open form immediately invalidate',
      (a, t) async {
        await a.waitFor(find.byType(Image));
        expect(find.textContaining('快要消失'), findsOneWidget);
        await _edit(a, 'policy', 'policy', {
          'rules': [
            {'id': 'cloud', 'mode': 'denied'},
            {'id': 'films', 'mode': 'denied'},
          ],
        });
        expect(find.textContaining('快要消失'), findsNothing);
        expect(keyOf('original-cloud'), findsNothing);
        final members = (await a.sheet('topic')).rows;
        expect(members, hasLength(2));
        expect(members.map((row) => row.id), isNot(contains('cloud')));
        expect(find.text('看过的电影'), findsNothing);
        expect(await a.request(const FindCollections('电影')), isEmpty);
        await a.visit('form');
        await a.click(keyOf('input-note-0'));
        expect(keyOf('reference-cloud'), findsNothing);
        await a.click(keyOf('reference-tunnel'));
        await _edit(a, 'policy', 'policy', {
          'rules': [
            {'type': 'entry', 'mode': 'denied'},
            {'id': 'tunnel', 'mode': 'no_analysis'},
            {'id': 'walks', 'mode': 'denied'},
          ],
        });
        expect(find.textContaining('蓝座椅'), findsNothing);
        expect(keyOf('entry-save'), findsNothing);
        expect(find.text('散步地图'), findsNothing);
        expect((await a.item('cloud')).title, '云缝里漏下来的那一束');
      },
      kind: 'topic',
      mobile: mobile,
    );
  }

  phase4Test('privacy | declaration cannot repeat restricted filters, bindings or controls', (
    a,
    t,
  ) async {
    await _edit(a, 'collection', 'coffee', {
      'query': {
        'where': {'water': 'PRIVATE_CANARY'},
        'sort': 'water',
      },
    });
    await _edit(a, 'view', 'coffee-table', {
      'group': 'water',
      'where': {'water': 240},
      'sort': 'water',
      'fields': ['water', 'powder'],
    });
    await _edit(a, 'plugin', 'brew-ratio', {'version': '1.3'});
    await _edit(a, 'policy', 'policy', {
      'rules': [
        {'id': 'brew', 'field': 'water', 'mode': 'denied'},
        {'type': 'entry', 'field': 'water', 'mode': 'no_analysis'},
        {'id': 'brew-ratio', 'field': 'status', 'mode': 'read_only'},
      ],
    });
    for (final id in ['coffee', 'coffee-table']) {
      final details = await a.request(InspectExtension((await a.item(id)).ref));
      expect(details.source, isNot(contains('water')));
      expect(details.source, isNot(contains('PRIVATE_CANARY')));
    }
    final protected = await a.item('brew-ratio');
    final status = await a.request(InspectExtension(protected.ref));
    expect(status.item.writable, isFalse);
    expect(status.restorable, isFalse);
    await t.runAsync(() async {
      await expectLater(
        a.worker.send(ChangeExtension.toggle(protected.ref, false)),
        throwsA(isA<WorkerFailure>()),
      );
      await expectLater(
        a.worker.send(ChangeExtension.rollback(protected.ref, 1)),
        throwsA(isA<WorkerFailure>()),
      );
    });
    expect((await a.item('brew-ratio')).v, 2);
  });

  phase4Test('privacy | a fully hidden field selection never expands to other columns', (
    a,
    t,
  ) async {
    await _edit(a, 'view', 'walk-table', {
      'fields': ['minutes'],
    });
    await _edit(a, 'policy', 'policy', {
      'rules': [
        {'id': 'walk-table', 'field': 'minutes', 'mode': 'denied'},
      ],
    });
    final table = await a.sheet('table');
    expect(table.visibleFields, isEmpty);
    expect(table.rows.every((r) => !r.values.containsKey('minutes')), isTrue);
    expect(keyOf('sort-minutes'), findsNothing);
    expect(keyOf('sort-lat'), findsNothing);
    expect(keyOf('sort-@title'), findsOneWidget);
    expect(find.text('239 分钟'), findsNothing);
  }, kind: 'table');

  phase4Test('privacy | a restricted graph center can be replaced with a permitted one', (
    a,
    t,
  ) async {
    await _edit(a, 'policy', 'policy', {
      'rules': [
        {'id': 'walk0', 'field': 'minutes', 'mode': 'denied'},
      ],
    });
    await a.visit('graph');
    await a.waitFor(keyOf('choose-center'));
    await a.click(keyOf('choose-center'));
    await a.click(menuOption('旧书店的后院'));
    await a.waitFor(keyOf('graph-center'));
    expect(t.widget<GraphCanvas>(find.byType(GraphCanvas)).graph.center!.id, 'walk1');
  });

  for (final mobile in [false, true]) {
    phase4Test('media | multiple attachments retain exact bytes after removing a sibling', (
      a,
      t,
    ) async {
      await _edit(a, 'schema', 'walk-schema', {
        'fields': [
          ...fieldSet,
          {'id': 'album', 'label': '照片', 'type': 'media', 'multiple': true},
        ],
      });
      final data = await a.sheet('form');
      final first = File('test/fixtures/phase4/cloud.png').readAsBytesSync();
      final next = File('test/fixtures/phase4/tunnel.png').readAsBytesSync();
      final created = await a.request(
        WriteEntry(data.version, {
          'name': '两张照片',
          'album': [(name: 'a.png', bytes: first), (name: 'b.png', bytes: next)],
        }),
      );
      await a.settle();
      expect(await a.request(CollectionCover(created, field: 'album')), first);
      final item = (await a.sheet('form')).rows.singleWhere((o) => o.id == created.id);
      expect(item.values['album'], [(slot: 0), (slot: 1)]);
      await a.visit('form');
      await a.click(keyOf('form-choose'));
      await a.click(menuOption(item.title));
      expect(find.text('保留原附件 2'), findsOneWidget);
      await a.click(find.byTooltip('移除这一项').first);
      await a.click(keyOf('entry-save'));
      final edited = (await a.sheet('form')).rows.singleWhere((o) => o.id == created.id);
      expect(edited.version, 2);
      expect(edited.values['album'], [(slot: 0)]);
      expect(await a.request(CollectionCover(edited.ref, field: 'album')), next);
      await t.runAsync(() async {
        await expectLater(
          a.worker.send(
            WriteEntry(data.version, {
              'album': [(slot: 1)],
            }, entry: edited.ref),
          ),
          throwsA(isA<WorkerFailure>()),
        );
      });
    }, mobile: mobile);
  }

  phase4Test(
    'privacy | schema flags, per-field rules, hidden metrics and collection intersection',
    (a, t) async {
      final fields = [
        for (final f in fieldSet)
          if (f['id'] == 'minutes') {...f, 'hidden': true} else f,
      ];
      await _edit(a, 'schema', 'walk-schema', {'fields': fields});
      final table = await a.sheet('table');
      expect(table.fields.map((f) => f.id), isNot(contains('minutes')));
      expect(table.rows.expand((r) => r.values.keys), isNot(contains('minutes')));
      expect(find.text('步行时间'), findsNothing);
      final declaration = await a.request(const InspectExtension(SourceRef('walk-schema', v: 2)));
      expect(declaration.source, isNot(contains('步行时间')));
      await _edit(a, 'collection', 'other', {
        'title': '另一个集合',
        'members': ['walk1', 'walk3'],
      });
      await _edit(a, 'policy', 'policy', {
        'rules': [
          {'collectionId': 'other', 'mode': 'no_analysis'},
          {'collectionId': 'walks', 'fieldId': 'lat', 'mode': 'denied'},
        ],
      });
      final map = await a.sheet('map');
      expect(map.rows.length, 4);
      expect(map.rows.any((r) => r.values.containsKey('lat')), isFalse);
      await a.visit('map');
      expect(keyOf('coordinate-canvas'), findsNothing);
      expect(find.textContaining('先按地点查看'), findsOneWidget);
    },
    kind: 'table',
  );

  phase4Test('privacy | compare and graph reject unconfirmed, stale and unrelated endpoints', (
    a,
    t,
  ) async {
    await _edit(a, 'relation', 'edge2', {'status': 'rejected'});
    await _edit(a, 'relation', 'edge3', {'status': 'candidate'});
    await _edit(a, 'entry', 'walk1', {'title': '变更后'});
    await _edit(a, 'relation', 'outside', {
      'from': 'walk0',
      'to': 'source0',
      'kind': 'references',
      'status': 'accepted',
      'refs': [
        {'id': 'walk0', 'v': 1},
        {'id': 'source0', 'v': 1},
      ],
    });
    await a.visit('graph');
    await a.waitFor(keyOf('graph-center'));
    final graph = t.widget<GraphCanvas>(find.byType(GraphCanvas)).graph;
    expect(graph.count, 2);
    expect(
      graph.list.values.expand((e) => e).map((r) => r.node.id),
      unorderedEquals(['walk2', 'walk5']),
    );
    expect((await a.sheet('compare')).contradictions, isEmpty);
  }, kind: 'hub');

  phase4Test('privacy | controls cannot overwrite read-only, stale or denied fields', (a, t) async {
    final data = await a.sheet('list');
    final stale = data.rows.firstWhere((r) => r.id == 'walk0');
    final restricted = data.rows.firstWhere((r) => r.id == 'field-protected');
    final locked = data.rows.firstWhere((r) => r.id == 'walk5');
    await t.runAsync(() async {
      for (final row in [restricted, locked]) {
        await expectLater(
          a.worker.send(WriteEntry(data.version, {'minutes': 1}, entry: row.ref)),
          throwsA(isA<WorkerFailure>()),
        );
      }
      await expectLater(
        a.worker.send(WriteEntry(data.version, {'note': 'forbidden'}, entry: stale.ref)),
        throwsA(isA<WorkerFailure>()),
      );
      await expectLater(
        a.worker.send(WriteEntry(data.version, {'notDeclared': 'x'}, entry: stale.ref)),
        throwsA(isA<WorkerFailure>()),
      );
      await a.worker.send(WriteEntry(data.version, {'favorite': false}, entry: restricted.ref));
      await a.worker.send(WriteEntry(data.version, {'minutes': 12}, entry: stale.ref));
      await expectLater(
        a.worker.send(WriteEntry(data.version, {'minutes': 13}, entry: stale.ref)),
        throwsA(isA<WorkerFailure>().having((f) => f.code, 'code', FailureCode.stale)),
      );
    });
    expect((await a.item('field-protected')).data.mapAt('values')!['minutes'], 123456);
    expect((await a.item('walk0')).data.mapAt('values')!['minutes'], 12);
    expect((await a.item('walk5')).v, 1);
  }, guards: true);

  phase4Test(
    'query | pinned member, equality, numeric ordering, visible-field order and local filter',
    (a, t) async {
      await _edit(a, 'collection', 'walks', {
        'members': ['walk0'],
        'query': {
          'where': {'state': '想去'},
          'sort': 'minutes',
          'desc': false,
        },
      });
      await _edit(a, 'view', 'walk-table', {
        'fields': ['minutes', 'name'],
        'sort': 'minutes',
        'desc': true,
      });
      final data = await a.sheet('table');
      expect(data.rows.map((r) => r.values['minutes']), [65, 42, 38]);
      expect(data.visibleFields.map((f) => f.id), ['minutes', 'name']);
      expect(ViewRegistry.query(data, text: '河岸').single.id, 'walk0');
      expect(ViewRegistry.query(data, sort: 'minutes').first.id, 'walk3');
      await _edit(a, 'view', 'walk-table', {
        'where': {'state': '已到访'},
      });
      expect((await a.sheet('table')).rows.single.id, 'walk0');
      expect(a.library.network, 0);
    },
    kind: 'table',
  );

  phase4Test('offline compute | regular table fields remain readable, no invented verification', (
    a,
    t,
  ) async {
    await a.waitFor(find.text('重试计算'));
    expect(find.text('已验证'), findsNothing);
    expect(find.text('15 g'), findsNWidgets(3));
    expect(find.textContaining('16.0'), findsNothing);
    await a.click(find.text('重试计算').first);
    expect(find.text('茉莉花香干净，尾韵很甜'), findsOneWidget);
    await a.click(find.text('查看插件源码'));
    expect(a.path, extensionPath('brew-ratio'));
    expect(find.textContaining('x.water / x.powder'), findsOneWidget);
  }, kind: 'coffee');

  phase4Test(
    'extensions | inspect all seven types, dependency locks and versioned automation toggle',
    (a, t) async {
      final items = await a.request(const ListExtensions());
      expect(items.map((o) => o.type).toSet(), extensionKinds);
      for (final type in extensionKinds) {
        final item = items.firstWhere((o) => o.type == type);
        final inspection = await a.request(InspectExtension(SourceRef(item.id, v: item.version)));
        expect(inspection.source, contains('title'));
      }
      a.go(extensionPath('walk-schema'));
      await a.settle();
      await a.waitFor(keyOf('extension-toggle'));
      expect(t.widget<PrismSwitch>(keyOf('extension-toggle')).onChanged, isNull);
      await t.runAsync(() async {
        await expectLater(
          a.worker.send(const ChangeExtension.toggle(SourceRef('walk-schema', v: 1), false)),
          throwsA(isA<WorkerFailure>()),
        );
      });
      a.go(extensionPath('routine'));
      await a.settle();
      await a.waitFor(find.text('自动化 · 本人'));
      expect(find.text('每周路线回顾'), findsWidgets);
      await a.click(keyOf('extension-toggle'));
      expect((await a.item('routine')).data['enabled'], true);
      expect((await a.item('routine')).status, 'active');
      await a.click(keyOf('extension-toggle'));
      expect((await a.item('routine')).v, 3);
      expect((await a.item('routine')).data['enabled'], false);
    },
    kind: 'extensions',
  );
}
