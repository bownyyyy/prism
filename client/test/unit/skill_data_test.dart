import 'dart:convert';
import 'dart:io';

import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/network/api_client.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:test/test.dart';

import '../helpers/objects.dart';
import '../helpers/vault.dart';

void main() {
  late TestVault vault;
  setUp(() {
    vault = TestVault();
    addTearDown(vault.dispose);
  });

  Future<DataWorker> open({
    Projection projection = Projection.desktop,
    List<PrismObject> seed = const [],
    PrismObject? conflict,
  }) async {
    if (seed.isNotEmpty) {
      final dao = ObjectDao(EncryptedDb.open(vault.path, vault.copyKey()), projection)
        ..initialize();
      try {
        dao.write(() {
          for (final item in seed) {
            dao.putHead(item);
            dao.putHistory(item);
          }
          if (conflict != null) dao.putConflict(conflict, null);
        });
      } finally {
        dao.db.close();
      }
    }
    final worker = await DataWorker.open(
      path: vault.path,
      key: vault.copyKey(),
      projection: projection,
    );
    addTearDown(worker.close);
    return worker;
  }

  const create = SaveSkill(title: '  训练 ', whenToUse: ' 运动后 ', text: ' 记下部位。 ');
  SaveSkill edit(SourceRef ref) =>
      SaveSkill(title: '训练', whenToUse: '运动后', text: '记录部位和组数。', current: ref);
  Matcher fails(FailureCode code) =>
      throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', code));

  test('the server catalog cannot pass through personal IDs or confer edit permissions', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final api = ApiClient(
      'http://${server.address.host}:${server.port}',
      token: 'test',
      allowLoopback: true,
    );
    addTearDown(api.close);
    const skill = {
      'id': 'prism:skill:record-design',
      'version': 1,
      'title': '记录本设计',
      'whenToUse': '设计字段',
      'text': '复用已有记录本。',
      'writable': true,
    };
    var items = <Json>[skill];
    server.listen((request) async {
      expect(request.method, 'POST');
      expect(request.uri.path, '/api/skills');
      expect(await utf8.decoder.bind(request).join(), '{}');
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'items': items}));
      await request.response.close();
    });
    final item = (await api.builtinSkills()).single;
    expect(item.writable, isFalse);
    expect(item.restorable, isFalse);
    expect(item.title, skill['title']);
    for (final patch in [
      {'id': 'personal'},
      {'version': 0},
      {'whenToUse': ''},
      {'text': false},
    ]) {
      items = [
        {...skill, ...patch},
      ];
      await expectLater(api.builtinSkills(), throwsFormatException);
    }
    items = [skill, skill];
    await expectLater(api.builtinSkills(), throwsFormatException);
  });

  for (final projection in [Projection.desktop, Projection.android]) {
    test(
      'personal skills persist offline, restore disabled and queue edits on $projection',
      () async {
        final worker = await open(projection: projection);
        await expectLater(worker.send(const ListBuiltinSkills()), fails(FailureCode.denied));
        final first = await worker.send(create);
        final saved = (await worker.send(GetObject(first.id)))!;
        expect(saved.author, 'user');
        expect(saved.data, {
          'title': '训练',
          'whenToUse': '运动后',
          'text': '记下部位。',
          'status': 'disabled',
        });
        final enabled = await worker.send(ChangeExtension.toggle(first, true));
        await expectLater(worker.send(edit(first)), fails(FailureCode.stale));
        final changed = await worker.send(edit(enabled));
        expect((await worker.send(const ListSkills())).single.status, 'active');
        final archived = await worker.send(ArchiveSkill(changed, archived: true));
        expect((await worker.send(const ListSkills())).single.status, 'archived');
        await expectLater(worker.send(create), fails(FailureCode.invalid));
        await expectLater(worker.send(edit(archived)), fails(FailureCode.denied));
        await expectLater(
          worker.send(ChangeExtension.toggle(archived, true)),
          fails(FailureCode.denied),
        );
        await worker.send(ArchiveSkill(archived, archived: false));
        await worker.close();
        final reopened = await open(projection: projection);
        final item = (await reopened.send(const ListSkills())).single;
        expect(item.id, first.id);
        expect(item.version, 5);
        expect(item.text, '记录部位和组数。');
        expect(item.status, 'disabled');
        expect((await reopened.send(const GetStatus())).pending, 5);
      },
    );
  }

  test('previewing history is read-only and restoring creates a fresh version', () async {
    final worker = await open();
    final first = await worker.send(create);
    final changed = await worker.send(edit(first));
    expect((await worker.send(ExtensionHistory(changed))).single.v, 1);
    final prior = await worker.send(SkillRevision(changed, 1));
    expect(prior.text, '记下部位。');
    expect(prior.writable, isFalse);
    expect((await worker.send(const ListSkills())).single.text, '记录部位和组数。');
    final restored = await worker.send(ChangeExtension.rollback(changed, prior.version));
    expect(restored.v, 3);
    expect((await worker.send(const ListSkills())).single.text, prior.text);
    await expectLater(worker.send(SkillRevision(changed, 1)), fails(FailureCode.stale));
  });

  test('imports require complete bounded text and distinct names', () async {
    final worker = await open();
    for (final request in [
      const SaveSkill(title: ' ', whenToUse: 'x', text: 'y'),
      const SaveSkill(title: 'x', whenToUse: '', text: 'y'),
      const SaveSkill(title: 'x', whenToUse: 'y', text: ' '),
      SaveSkill(title: '🌱' * 61, whenToUse: 'x', text: 'y'),
      SaveSkill(title: 'x', whenToUse: 'y' * 501, text: 'z'),
      SaveSkill(title: 'x', whenToUse: 'y', text: 'z' * 12001),
    ]) {
      await expectLater(worker.send(request), fails(FailureCode.invalid));
    }
    await worker.send(const SaveSkill(title: 'Training', whenToUse: '运动后', text: '记录。'));
    await expectLater(
      worker.send(const SaveSkill(title: ' TRAINING ', whenToUse: 'x', text: 'y')),
      fails(FailureCode.invalid),
    );
    expect((await worker.send(const GetStatus())).pending, 1);
  });

  test('history follows current visibility and cannot reintroduce a reused title', () async {
    final worker = await open();
    final first = await worker.send(create);
    final renamed = await worker.send(
      SaveSkill(title: '周末训练', whenToUse: '周末', text: '记下部位。', current: first),
    );
    await worker.send(create);
    await expectLater(
      worker.send(ChangeExtension.rollback(renamed, 1)),
      fails(FailureCode.invalid),
    );
    await worker.send(
      SaveEdits([
        Edit('policy', {
          'rules': [
            {'id': first.id, 'field': 'text', 'mode': 'denied'},
          ],
        }),
      ]),
    );
    await expectLater(worker.send(ExtensionHistory(renamed)), fails(FailureCode.denied));
    await expectLater(worker.send(SkillRevision(renamed, 1)), fails(FailureCode.denied));
    await expectLater(worker.send(ChangeExtension.rollback(renamed, 1)), fails(FailureCode.denied));
    expect((await worker.send(const ListSkills())).single.title, '训练');
  });

  test('only available personal skills can be viewed and writable ones changed', () async {
    PrismObject skill(String id) => object('skill', id, {'title': id, 'text': '内容'});
    final conflict = skill('conflict');
    final worker = await open(
      seed: [
        skill('prism:skill:record-design'),
        skill('hidden'),
        skill('locked'),
        conflict,
        object('skill', 'isolated', {'title': '隔离', 'status': 'quarantined', 'text': '内容'}),
        object('policy', 'policy', {
          'rules': [
            {'type': 'skill', 'id': 'hidden', 'field': 'text', 'mode': 'denied'},
            {'type': 'skill', 'id': 'locked', 'field': 'whenToUse', 'mode': 'read_only'},
          ],
        }),
      ],
      conflict: conflict,
    );
    final skills = await worker.send(const ListSkills());
    expect(skills.map((s) => s.id), unorderedEquals(['locked', 'conflict', 'isolated']));
    expect(skills.every((s) => !s.writable && !s.restorable), isTrue);
    for (final id in ['hidden', 'locked', 'conflict', 'isolated', 'prism:skill:record-design']) {
      final ref = SourceRef(id, v: 1);
      await expectLater(worker.send(edit(ref)), fails(FailureCode.denied));
      await expectLater(worker.send(ArchiveSkill(ref, archived: true)), fails(FailureCode.denied));
      await expectLater(worker.send(ChangeExtension.toggle(ref, false)), fails(FailureCode.denied));
    }
    expect((await worker.send(const GetStatus())).pending, 0);
  });

  test('legacy assistant skills retain unknown fields and honor live dependents', () async {
    final worker = await open(
      seed: [
        object('skill', 'base', {'title': '基础', 'text': '内容', 'tag': '保留'}, author: 'bot'),
        object('skill', 'other', {
          'title': '扩展',
          'text': '更多',
          'dependencies': ['base'],
        }),
      ],
    );
    final original = (await worker.send(const ListSkills())).singleWhere((s) => s.id == 'base');
    expect(original.whenToUse, isEmpty);
    expect(original.blocked, isTrue);
    final changed = await worker.send(edit(SourceRef(original.id, v: original.version)));
    final saved = (await worker.send(GetObject(changed.id)))!;
    expect(saved.data['tag'], '保留');
    expect(saved.author, 'user');
    await expectLater(
      worker.send(ArchiveSkill(changed, archived: true)),
      fails(FailureCode.denied),
    );
    await expectLater(
      worker.send(ChangeExtension.toggle(changed, false)),
      fails(FailureCode.denied),
    );
    await worker.send(const ChangeExtension.toggle(SourceRef('other', v: 1), false));
    await worker.send(ArchiveSkill(changed, archived: true));
    expect((await worker.send(GetObject(changed.id)))!.status, 'archived');
  });

  test('create applies field rules and edits cannot convert other extension kinds', () async {
    final worker = await open(
      seed: [
        object('policy', 'policy', {
          'rules': [
            {'type': 'skill', 'field': 'text', 'mode': 'read_only'},
          ],
        }),
      ],
    );
    await expectLater(worker.send(create), fails(FailureCode.denied));
    final schema = (await worker.send(
      const SaveEdits([
        Edit('schema', {'title': '运动', 'fields': []}),
      ]),
    )).single;
    await expectLater(worker.send(edit(schema.ref)), fails(FailureCode.denied));
    await expectLater(
      worker.send(ArchiveSkill(schema.ref, archived: true)),
      fails(FailureCode.denied),
    );
    expect(await worker.send(const ListSkills()), isEmpty);
  });
}
