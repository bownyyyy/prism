import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/view_definition.dart';
import 'package:prism_client/shell/navigation.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase4_app.dart';
import '../helpers/phase4_service.dart';

const _fields = <Json>[
  {'id': 'beans', 'label': '豆名', 'type': 'text', 'required': true},
  {'id': 'powder', 'label': '粉量', 'type': 'number', 'unit': 'g', 'required': true},
  {'id': 'water', 'label': '水量', 'type': 'number', 'unit': 'ml', 'required': true},
  {
    'id': 'status',
    'label': '进展',
    'type': 'enum',
    'options': ['新豆', '喝完'],
  },
];
const _install = SaveEdits([
  Edit('schema', {'title': '冲煮', 'fields': _fields}, id: 'recipe'),
  Edit('collection', {
    'title': '冲煮日志',
    'schemaId': 'recipe',
    'defaultViewId': 'table',
  }, id: 'brews'),
  Edit('plugin', ratioPlugin, id: 'brew-ratio'),
  Edit('view', {
    'title': '咖啡表格',
    'collectionId': 'brews',
    'kind': 'table',
    'computed': [ratioBinding],
  }, id: 'table'),
  Edit('view', {
    'title': '进度看板',
    'collectionId': 'brews',
    'kind': 'board',
    'group': 'status',
  }, id: 'board'),
  Edit('view', {'title': '冲煮表单', 'collectionId': 'brews', 'kind': 'form'}, id: 'form'),
  Edit('entry', {
    'schemaId': 'recipe',
    'schemaVersion': 1,
    'title': '山茶',
    'values': {'beans': '山茶', 'powder': 15, 'water': 240, 'status': '新豆'},
    'future': {
      'nested': [1, true, null],
    },
  }, id: 'first'),
]);

const _book = (id: 'brews', view: 'table');
Future<CollectionData> _table(PhaseApp app) async =>
    (await app.request<CollectionData?>(const LoadCollection(_book)))!;

Future<void> _sync(PhaseApp app, CollectionService service) async {
  await app.tester.runAsync(() async {
    await app.worker.send(const SyncLibrary());
    await service.peer.send(const SyncLibrary());
    await app.worker.send(const SyncLibrary());
  });
  await app.settle();
  await app.checkClean();
  await app.tester.runAsync(() async {
    expect((await service.peer.send(const GetStatus())).pending, 0);
    expect(await service.peer.send(const GetConflicts()), isEmpty);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  void live(
    String name,
    Future<void> Function(PhaseApp, WidgetTester, CollectionService) run, {
    bool mobile = false,
    bool seed = true,
  }) {
    phase4Test(
      'core/service.mjs · $name',
      (a, t) async {
        final service = CollectionService();
        try {
          await t.runAsync(() => service.open(a));
          if (seed) {
            await a.request(_install);
            await _sync(a, service);
          }
          await run(a, t, service);
        } finally {
          await t.runAsync(service.close);
        }
      },
      mobile: mobile,
      route: '/collections',
      empty: true,
      allowLoopback: true,
    );
  }

  for (final mobile in [false, true]) {
    live('QuickJS, cell, board, form, disable and rollback converge on two devices', (
      a,
      t,
      s,
    ) async {
      a.go(collectionPath('brews', view: 'table'));
      await a.waitFor(find.text('1 : 16.0'));
      expect(find.text('已验证'), findsOneWidget);
      expect(find.text('15 g'), findsOneWidget);
      final table = await _table(a);
      final first = table.rows.single;
      final report = (await t.runAsync(() => s.message('report')))!;
      final initial = report.list<Json>('calculations').single;
      expect(initial, {
        'id': 'brew-ratio',
        'version': 1,
        'args': {'powder': 15, 'water': 240},
        'method': 'POST',
        'authenticated': true,
      });
      expect(report['leaked'], isFalse);
      await a.click(keyOf('cell-first-powder'));
      await a.text(fieldWithin('input-powder-0'), '16');
      await a.click(keyOf('entry-save'));
      await a.waitFor(find.text('1 : 15.0'));
      expect((await a.item('first')).v, 2);
      await t.runAsync(() async {
        await expectLater(
          a.worker.send(WriteEntry(table.version, {'powder': 123}, entry: first.ref)),
          throwsA(isA<WorkerFailure>().having((e) => e.code, 'status', FailureCode.stale)),
        );
      });
      a.go(collectionPath('brews', view: 'board'));
      await a.settle();
      await a.click(keyOf('move-first'));
      await a.click(menuOption('喝完'));
      expect((await a.item('first')).v, 3);
      await _sync(a, s);
      a.go(collectionPath('brews', view: 'form'));
      await a.settle();
      await a.text(fieldWithin('input-beans-0'), '花溪');
      await a.text(fieldWithin('input-powder-0'), '15');
      await a.text(fieldWithin('input-water-0'), '255');
      if (mobile) await a.click(keyOf('input-status-0'));
      await a.click(mobile ? menuOption('新豆') : find.text('新豆'));
      await a.click(keyOf('entry-save'));
      await _sync(a, s);
      expect((await _table(a)).rows.length, 2);
      a.go(extensionPath('brew-ratio'));
      await a.waitFor(keyOf('extension-toggle'));
      expect(find.text('声明与源码 · 只读'), findsOneWidget);
      expect(find.textContaining('x.water / x.powder'), findsOneWidget);
      await a.click(keyOf('extension-toggle'));
      await _sync(a, s);
      expect((await a.item('brew-ratio')).status, 'disabled');
      expect((await _table(a)).columns, isEmpty);
      await t.runAsync(() async {
        await expectLater(
          a.worker.send(const Compute('brew-ratio', 2, {'powder': 15, 'water': 240})),
          throwsA(isA<WorkerFailure>()),
        );
      });
      await a.click(keyOf('extension-history'));
      await a.waitFor(keyOf('restore-1'));
      await a.click(keyOf('restore-1'));
      await a.click(find.text('取消'));
      expect((await a.item('brew-ratio')).v, 2);
      await a.click(keyOf('restore-1'));
      await a.click(find.text('确认回退'));
      await a.waitFor(find.text('计算插件 · 本人'));
      expect((await a.item('brew-ratio')).v, 3);
      await _sync(a, s);
      expect((await a.item('brew-ratio')).data, ratioPlugin);
      await t.runAsync(() async {
        final other = (await s.peer.send(const LoadCollection(_book)))!;
        final retained = (await s.peer.send(const GetObject('first')))!;
        expect(retained.v, 3);
        expect(retained.data.mapAt('values'), {
          'beans': '山茶',
          'powder': 16,
          'water': 240,
          'status': '喝完',
        });
        expect(retained.data['future'], {
          'nested': [1, true, null],
        });
        expect(other.rows.length, 2);
        expect(other.rows.map((r) => r.title), contains('花溪'));
        final plugin = other.columns.single.plugin;
        expect(plugin.v, 3);
        final second = other.rows.singleWhere((o) => o.title == '花溪');
        expect(await s.peer.send(ComputeCell(other.version, second.ref, 0, plugin)), '1 : 17.0');
        final changes = (await s.message('report')).list<Json>('changes');
        List<Object?> versions(String id) =>
            changes.where((e) => e['id'] == id).map((e) => e['expected']).toList();
        expect(versions('first'), [0, 1, 2]);
        expect(versions('brew-ratio'), [0, 1, 2]);
        expect(changes.where((e) => e['type'] == 'entry' && e['expected'] == 0).length, 2);
      });
    }, mobile: mobile);
  }

  live(
    'same hash deduplicates concurrent reads, revocation blocks cached results, version changes miss',
    (a, t, s) async {
      final data = await _table(a);
      final first = data.rows.single;
      final command = ComputeCell(data.version, first.ref, 0, data.columns.single.plugin);
      await t.runAsync(() async {
        final results = await Future.wait([for (var i = 0; i < 15; i++) a.worker.send(command)]);
        expect(results.toSet(), {'1 : 16.0'});
        expect(await a.worker.send(command), '1 : 16.0');
        expect((await s.message('report')).list<Json>('calculations').length, 1);
        await a.worker.send(
          const SaveEdits([
            Edit('policy', {
              'rules': [
                {'id': 'first', 'field': 'water', 'mode': 'denied'},
              ],
            }),
          ]),
        );
        await expectLater(a.worker.send(command), throwsA(isA<WorkerFailure>()));
        await a.worker.send(const SyncLibrary());
        await expectLater(a.worker.send(command), throwsA(isA<WorkerFailure>()));
        expect((await s.message('report')).list<Json>('calculations').length, 1);
        await a.worker.send(
          const SaveEdits([
            Edit('policy', {'rules': []}, id: 'policy', expected: 1),
            Edit('plugin', {'version': '1.3', 'changedInV2': true}, id: 'brew-ratio', expected: 1),
          ]),
        );
        await a.worker.send(const SyncLibrary());
        await expectLater(a.worker.send(command), throwsA(isA<WorkerFailure>()));
      });
      final now = await _table(a);
      expect(
        await a.request(ComputeCell(now.version, first.ref, 0, now.columns.single.plugin)),
        '1 : 16.0',
      );
      final report = (await t.runAsync(() => s.message('report')))!;
      expect(report.list<Json>('calculations').map((c) => c['version']), [1, 2]);
      await a.request(const ChangeExtension.rollback(SourceRef('brew-ratio', v: 2), 1));
      await _sync(a, s);
      expect((await a.item('brew-ratio')).data.containsKey('changedInV2'), isFalse);
    },
  );

  live('out-of-view and field-denied rows cannot compute or change through a forged command', (
    a,
    t,
    s,
  ) async {
    await a.request(
      const SaveEdits([
        Edit('view', {
          'title': '喝完的咖啡',
          'kind': 'table',
          'collectionId': 'brews',
          'where': {'status': '喝完'},
          'computed': [ratioBinding],
        }, id: 'filtered'),
      ]),
    );
    await _sync(a, s);
    const row = SourceRef('first', v: 1);
    const plugin = SourceRef('brew-ratio', v: 1);
    final narrow = (await a.request(const LoadCollection((id: 'brews', view: 'filtered'))))!;
    expect(narrow.rows, isEmpty);
    Future<void> reject(CollectionData data) async {
      await t.runAsync(() async {
        await expectLater(
          a.worker.send(ComputeCell(data.version, row, 0, plugin)),
          throwsA(isA<WorkerFailure>()),
        );
        await expectLater(
          a.worker.send(WriteEntry(data.version, {'water': 40}, entry: row)),
          throwsA(isA<WorkerFailure>()),
        );
      });
    }

    await reject(narrow);
    for (final (i, rule) in <Json>[
      {'id': 'table', 'field': 'water', 'mode': 'denied'},
      {'id': 'first', 'field': 'values', 'mode': 'no_analysis'},
      {'id': 'first', 'field': 'water', 'mode': 'denied'},
    ].indexed) {
      await a.request(
        SaveEdits([
          Edit(
            'policy',
            {
              'rules': [rule],
            },
            id: 'policy',
            expected: i,
          ),
        ]),
      );
      await _sync(a, s);
      final table = await _table(a);
      expect(table.rows.single.values, isNot(contains('water')));
      await reject(table);
    }
    expect((await a.item('first')).v, 1);
    final report = (await t.runAsync(() => s.message('report')))!;
    expect(report['calculations'], isEmpty);
  });

  live('new table explicitly maps plugin sample keys and remains readable after disable', (
    a,
    t,
    s,
  ) async {
    await a.request(
      const SaveEdits([
        Edit('plugin', {
          'title': '冲煮倍数',
          'code': 'x => x.liquid / x.dry',
          'sample': {'liquid': 240, 'dry': 15},
          'expectedResult': 16,
        }, id: 'cup'),
      ]),
    );
    await _sync(a, s);
    a.go(collectionPath('brews', view: 'board'));
    await a.waitFor(keyOf('new-view'));
    await a.click(keyOf('new-view'));
    await a.text(fieldWithin('view-name'), '我的计算表');
    await a.click(find.text('表格').last);
    await a.waitFor(keyOf('choose-plugin'));
    await a.click(keyOf('choose-plugin'));
    await a.click(menuOption('冲煮倍数'));
    for (final (key, field) in [('liquid', 'water'), ('dry', 'powder')]) {
      await a.click(keyOf('bind-$key'));
      expect(menuOption('豆名'), findsNothing);
      await a.click(menuOption(field == 'water' ? '水量' : '粉量'));
    }
    await a.click(keyOf('save-view'));
    await a.waitFor(keyOf('result-first-0'), max: 70);
    await _sync(a, s);
    expect(find.text('已验证'), findsOneWidget);
    final id = Uri.parse(a.path).queryParameters['view']!;
    final book = LoadCollection((id: 'brews', view: id));
    final paired = await t.runAsync(() => s.peer.send(book));
    expect(paired!.columns.single.inputs, {'liquid': 'water', 'dry': 'powder'});
    final report = (await t.runAsync(() => s.message('report')))!;
    expect(report.list<Json>('calculations').first['args'], {'liquid': 240, 'dry': 15});
    await a.request(const ChangeExtension.toggle(SourceRef('cup', v: 1), false));
    await _sync(a, s);
    expect((await a.request(book))!.columns, isEmpty);
    expect(keyOf('result-first-0'), findsNothing);
    expect(keyOf('data-table'), findsOneWidget);
    expect(find.text('山茶'), findsWidgets);
  });

  live('all seven extension kinds toggle, reject stale pointers and roll back on both devices', (
    a,
    t,
    s,
  ) async {
    await a.request(
      const SaveEdits([
        Edit('schema', {'title': '独立字段', 'fields': _fields}, id: 'independent-schema'),
        Edit('collection', {
          'title': '独立集合',
          'members': ['first'],
        }, id: 'independent-book'),
        Edit('skill', {'title': '整理清单', 'text': '只收录本人选择的记录。'}, id: 'organize'),
        Edit('tool', {
          'title': '千克转克',
          'code': 'x => x * 1000',
          'sample': 1,
          'expectedResult': 1000,
        }, id: 'kg'),
        Edit('automation', {
          'title': '冲煮回顾',
          'text': '周末回顾冲煮记录。',
          'enabled': true,
          'at': '2099-01-01T09:00:00.000Z',
          'repeat': 'weekly',
          'zone': 'Asia/Shanghai',
        }, id: 'review'),
      ]),
    );
    await _sync(a, s);
    const ids = [
      'independent-schema',
      'independent-book',
      'table',
      'organize',
      'kg',
      'brew-ratio',
      'review',
    ];
    final originals = [for (final id in ids) await a.item(id)];
    expect(originals.map((o) => o.type).toSet(), extensionKinds);
    for (final o in originals) {
      await a.request(ChangeExtension.toggle(o.ref, false));
    }
    await _sync(a, s);
    for (final o in originals) {
      final current = await a.item(o.id);
      expect(current.status, 'disabled');
      expect(current.v, 2);
      await t.runAsync(() async {
        await expectLater(
          a.worker.send(ChangeExtension.rollback(o.ref, 1)),
          throwsA(isA<WorkerFailure>()),
        );
      });
      await a.request(ChangeExtension.toggle(current.ref, true));
    }
    await _sync(a, s);
    for (final o in originals) {
      final current = await a.item(o.id);
      expect(current.status, 'active');
      expect(current.v, 3);
      final versions = await a.request(ExtensionHistory(current.ref));
      expect(versions.map((v) => v.v), [2, 1]);
      await a.request(ChangeExtension.rollback(current.ref, 1));
    }
    await _sync(a, s);
    final report = (await t.runAsync(() => s.message('report')))!;
    for (final o in originals) {
      final updated = await a.item(o.id);
      expect(updated.v, 4);
      expect(updated.data, o.data);
      final peer = await t.runAsync(() => s.peer.send(GetObject(o.id)));
      expect(peer!.v, 4);
      expect(peer.data, updated.data);
      expect(
        report
            .list<Json>('changes')
            .where((c) => c['id'] == o.id)
            .map((c) => c['expected'])
            .toSet(),
        {0, 1, 2, 3},
      );
    }
  });

  live('desktop and phone refuse stale version when another device changed entry or extension', (
    a,
    t,
    s,
  ) async {
    final data = await _table(a);
    await t.runAsync(() async {
      await s.peer.send(
        const SaveEdits([
          Edit(
            'entry',
            {
              'values': {'water': 222},
            },
            id: 'first',
            expected: 1,
          ),
          Edit('plugin', {'version': '1.4'}, id: 'brew-ratio', expected: 1),
        ]),
      );
      await s.peer.send(const SyncLibrary());
      await a.worker.send(const SyncLibrary());
      await expectLater(
        a.worker.send(WriteEntry(data.version, {'powder': 3}, entry: data.rows.single.ref)),
        throwsA(isA<WorkerFailure>().having((e) => e.code, 'changed', FailureCode.stale)),
      );
      await expectLater(
        a.worker.send(const ChangeExtension.toggle(SourceRef('brew-ratio', v: 1), false)),
        throwsA(isA<WorkerFailure>().having((e) => e.code, 'changed', FailureCode.stale)),
      );
    });
    expect((await a.item('first')).data.mapAt('values')!['water'], 222);
    await a.checkClean();
  });

  live('schema rollback sets migration and retains later values and versions on both projections', (
    a,
    t,
    s,
  ) async {
    final data = await _table(a);
    await a.request(
      UpdateFields(data.version.book, data.version.schema, [
        ...data.fields,
        const FieldSpec('temp', '温度', FieldKind.number),
      ]),
    );
    await _sync(a, s);
    final revised = await _table(a);
    expect(revised.schema!.version, 2);
    expect(revised.rows.single.title, '山茶');
    await a.request(WriteEntry(revised.version, {'temp': 90}, entry: revised.rows.single.ref));
    await _sync(a, s);
    await a.request(const ChangeExtension.rollback(SourceRef('recipe', v: 2), 1));
    await _sync(a, s);
    final restored = await _table(a);
    expect(restored.schema!.version, 3);
    expect(restored.fields.map((f) => f.id), isNot(contains('temp')));
    expect(restored.rows.single.readOnly, isTrue);
    final report = (await t.runAsync(() => s.message('report')))!;
    expect(report.list<Json>('changes').last['migration'], true);
    expect((await a.item('first')).data.mapAt('values')!['temp'], 90);
    await t.runAsync(() async {
      expect((await s.peer.send(const GetObject('first')))!.data.mapAt('values')!['temp'], 90);
      expect((await s.peer.send(const LoadCollection(_book)))!.rows.single.readOnly, isTrue);
    });
  });

  live(
    'heads-v1 gallery fetches deferred cover once and reuses encrypted bytes offline',
    (a, t, s) async {
      await t.runAsync(() async {
        await s.peer.send(
          const SaveEdits([
            Edit('record', {
              'title': '一束光',
              'text': '正文',
              'photo':
                  'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGOcAAAAASUVORK5CYII=',
            }, id: 'still'),
            Edit('collection', {
              'title': '旅行',
              'members': ['still'],
            }, id: 'trip'),
            Edit('view', {'title': '封面', 'collectionId': 'trip', 'kind': 'gallery'}, id: 'wall'),
          ]),
        );
        await s.peer.send(const SyncLibrary());
        await a.worker.send(const SyncLibrary());
        await s.message('reset');
      });
      expect((await a.item('still')).deferred?.images, 1);
      a.go(collectionPath('trip'));
      await a.waitFor(find.byType(Image));
      expect(
        (await a.request(const CollectionCover(SourceRef('still', v: 1))))!.length,
        greaterThan(60),
      );
      final trace = (await t.runAsync(() => s.message('report')))!.list<String>('trace');
      expect(trace.where((s) => s == '/api/media').length, 1);
      await t.runAsync(s.close);
      expect(
        (await a.request(const CollectionCover(SourceRef('still', v: 1))))!.length,
        greaterThan(60),
      );
    },
    mobile: true,
    seed: false,
  );

  live(
    'newly paired phone fetches missing historical schema on demand without changing sync cursor',
    (a, t, s) async {
      await t.runAsync(() async {
        await s.peer.send(_install);
        await s.peer.send(const SyncLibrary());
        await s.peer.send(
          const SaveEdits([
            Edit(
              'schema',
              {
                'fields': [
                  ..._fields,
                  {'id': 'temp', 'type': 'number', 'label': '温度'},
                ],
              },
              id: 'recipe',
              expected: 1,
            ),
          ]),
        );
        await s.peer.send(const SyncLibrary());
        await a.worker.send(const SyncLibrary());
      });
      final before = await _table(a);
      expect(before.requiresDefinitions, isTrue);
      expect(before.rows, isEmpty);
      final cursor = (await a.request(const GetStatus())).cursor;
      a.go(collectionPath('brews', view: 'board'));
      await a.waitFor(find.text('读取旧版字段'));
      await a.click(find.text('读取旧版字段'));
      await a.waitFor(keyOf('board-first'));
      expect((await a.request(const GetStatus())).cursor, cursor);
      expect((await _table(a)).requiresDefinitions, isFalse);
      expect((await a.request(const GetHistory('first'))), isEmpty);
      await a.click(keyOf('move-first'));
      await a.click(menuOption('喝完'));
      await _sync(a, s);
      expect((await a.item('first')).data['schemaVersion'], 2);
    },
    mobile: true,
    seed: false,
  );

  live('map makes zero HTTP requests, including after point changes and cancelling handoff', (
    a,
    t,
    s,
  ) async {
    await a.request(
      const SaveEdits([
        Edit('schema', {'title': '位置', 'fields': fieldSet}, id: 'location'),
        Edit('collection', {'title': '路线', 'schemaId': 'location'}, id: 'local-map'),
        Edit('view', {'title': '地图', 'kind': 'map', 'collectionId': 'local-map'}, id: 'map'),
        Edit('entry', {
          'schemaId': 'location',
          'schemaVersion': 1,
          'values': {'name': 'A', 'lat': 32.2, 'lng': 118.1},
        }, id: 'A'),
        Edit('entry', {
          'schemaId': 'location',
          'schemaVersion': 1,
          'values': {'name': 'B', 'lat': 31.2, 'lng': 119.1},
        }, id: 'B'),
      ]),
    );
    await _sync(a, s);
    await t.runAsync(() => s.message('reset'));
    var attempted = 0;
    await HttpOverrides.runZoned(
      () async {
        a.go(collectionPath('local-map'));
        await a.waitFor(keyOf('coordinate-canvas'));
        await t.tap(keyOf('coordinate-canvas'));
        await a.settle();
        await a.click(keyOf('open-map'));
        await a.click(find.text('取消'));
      },
      createHttpClient: (context) {
        attempted++;
        throw StateError('No HTTP while mapping');
      },
    );
    expect(attempted, 0);
    expect((await t.runAsync(() => s.message('report')))!.list<String>('trace'), isEmpty);
    expect(a.library.network, 0);
  }, seed: false);
}
