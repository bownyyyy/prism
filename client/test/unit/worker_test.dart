import 'dart:async';
import 'dart:convert';

import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:test/test.dart';

import '../helpers/vault.dart';

void main() {
  late TestVault vault;
  late DataWorker worker;
  Future<DataWorker> open() async {
    final key = vault.copyKey();
    final result = await DataWorker.open(path: vault.path, key: key, zone: 'Asia/Shanghai');
    expect(key, everyElement(0));
    return result;
  }

  setUp(() async {
    vault = TestVault();
    worker = await open();
  });
  tearDown(() async {
    await worker.close();
    vault.dispose();
  });

  test('worker builds the verified neighborhood lazily and rechecks current permissions', () async {
    await worker.send(
      const SaveEdits([
        Edit('question', {'text': 'question'}, id: 'q'),
        Edit('record', {'text': 'note'}, id: 'n'),
        Edit('relation', {
          'from': 'q',
          'to': 'n',
          'kind': 'answers',
          'status': 'accepted',
          'refs': [
            {'id': 'q', 'v': 1},
            {'id': 'n', 'v': 1},
          ],
        }, id: 'link'),
      ]),
    );
    expect((await worker.send(const GetNeighborhood('q'))).totals, {'answers': 1});
    expect(await worker.send(const AssistantAccess('n')), isTrue);
    await worker.send(
      const SaveEdits([
        Edit('record', {'just': true}, id: 'n', expected: 1),
      ]),
    );
    expect((await worker.send(const GetNeighborhood('q'))).totals, isEmpty);
    expect(await worker.send(const AssistantAccess('n')), isFalse);
  });

  test(
    'trial is read-only and a later manual edit prevents adoption with the old version',
    () async {
      await worker.send(
        const SaveEdits([
          Edit('action', {
            'title': 'fixed',
            'start': '2099-01-01T02:00:00.000Z',
            'end': '2099-01-01T03:00:00.000Z',
            'fixed': true,
            'widget': true,
          }, id: 'fixed'),
          Edit('action', {'title': 'review'}, id: 'floating'),
        ]),
      );
      final now = DateTime.utc(2099, 1, 1, 1, 55);
      final plan = await worker.send(TrialSchedule('2099-01-01', now));
      expect(plan.single.id, 'floating');
      expect(plan.single.start, DateTime.utc(2099, 1, 1, 3));
      expect((await worker.send(const GetObject('floating')))!.data['start'], isNull);
      expect((await worker.send(GetWidgetSnapshot(now))).items.single.title, 'fixed');
      expect((await worker.send(HydrateToday(now))).actions.single.id, 'fixed');
      await worker.send(
        const SaveEdits([
          Edit('action', {'title': 'manual'}, id: 'floating', expected: 1),
        ]),
      );
      await expectLater(worker.send(AdoptSchedule(plan)), throwsA(isA<WorkerFailure>()));
      expect((await worker.send(const GetObject('floating')))!.title, 'manual');
      await worker.send(
        const SaveEdits([
          Edit('action', {'title': 'other'}, id: 'new'),
        ]),
      );
      final revised = await worker.send(TrialSchedule('2099-01-01', now));
      final adopted = await worker.send(AdoptSchedule(revised));
      expect(adopted.single.id, 'new');
      expect(adopted.single.v, 2);
      expect(adopted.single.data['start'], '2099-01-01T03:00:00.000Z');
    },
  );

  test(
    'fast boot omits draft media bytes, autosave keeps the pinned slots until explicit removal',
    () async {
      final photo = 'data:image/png;base64,${base64Encode(utf8.encode('draft-private' * 9000))}';
      await worker.send(
        SaveDraft(DraftKeys.main, {
          'text': 'previous',
          'file': {'name': 'photo', 'url': photo},
        }),
      );
      await worker.close();
      worker = await open();
      expect(worker.boot.draft, {
        'text': 'previous',
        'file': {'name': 'photo', 'url': null},
      });
      await worker.send(SaveDraft(DraftKeys.main, {...worker.boot.draft!, 'text': 'edited'}));
      final full = await worker.send(const GetDraft(DraftKeys.main));
      expect(full!['file'], {'name': 'photo', 'url': photo});
      expect((await worker.send(const GetStatus())).pending, 0);
      await worker.send(const SaveDraft(DraftKeys.main, null));
      expect(vault.folder.listSync(recursive: true).where((e) => e.path.endsWith('.enc')), isEmpty);
    },
  );

  test(
    'boot returns preferences and main draft before explicit hydration with the latest 30 messages',
    () async {
      expect(worker.boot.draft, isNull);
      await worker.send(const SetPreferences({'theme': 'dark', 'collapsed': true}));
      await worker.send(const SaveDraft(DraftKeys.main, {'text': '下次接着写'}));
      await worker.send(const SaveDraft(DraftKeys.composer, {'text': '另一个草稿'}));
      await worker.send(
        SaveEdits([
          for (var i = 0; i < 42; i++)
            Edit('message', {'text': '$i', 'role': 'user', 'conversationId': 'prism:main'}),
        ]),
      );
      await worker.close();
      worker = await open();
      expect(worker.boot.prefs, {'theme': 'dark', 'collapsed': true});
      expect(worker.boot.draft, {'text': '下次接着写'});
      expect(await worker.send(const GetDraft(DraftKeys.composer)), {'text': '另一个草稿'});
      final hydrated = await worker.send(HydrateToday(DateTime.now()));
      expect(hydrated.messages, hasLength(30));
      expect(hydrated.messages.first.text, '12');
      expect(hydrated.messages.last.text, '41');
      expect((await worker.send(const GetStatus())).pending, 1);
    },
  );

  test('optimistic CAS, op-id dedup and atomic draft consumption including rollback', () async {
    const first = SaveEdits([
      Edit('record', {'text': '原文'}, id: 'a'),
    ], opId: 'stable');
    final update = worker.changes.firstWhere((c) => c.entityIds.contains('a'));
    expect((await worker.send(first)).single.v, 1);
    expect((await update).types, contains('record'));
    expect((await worker.send(first)).single.v, 1);
    expect((await worker.send(const GetStatus())).pending, 1);
    await expectLater(
      worker.send(
        const SaveEdits([
          Edit('record', {'text': 'x'}),
        ], opId: 'stable'),
      ),
      throwsA(isA<WorkerFailure>()),
    );
    await worker.send(const SaveDraft(DraftKeys.main, {'text': 'draft'}));
    await expectLater(
      worker.send(
        const SaveEdits([
          Edit('record', {'text': '半条'}, id: 'b'),
          Edit('record', {'text': '过时'}, id: 'a', expected: 3),
        ], consumeDraft: DraftKeys.main),
      ),
      throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', FailureCode.stale)),
    );
    expect(await worker.send(const GetObject('b')), isNull);
    expect(await worker.send(const GetDraft(DraftKeys.main)), isNotNull);
    await worker.send(
      const SaveEdits([
        Edit('record', {'text': '新内容'}, expected: 1, id: 'a'),
      ], consumeDraft: DraftKeys.main),
    );
    expect(await worker.send(const GetDraft(DraftKeys.main)), isNull);
    expect((await worker.send(const FindLocal('新内容'))).single.id, 'a');
    expect(await worker.send(const FindLocal('原文')), isEmpty);
    await worker.close();
    worker = await open();
    await worker.send(first);
    expect((await worker.send(const GetStatus())).pending, 2);
  });

  test(
    'local-only record and derived actions never enter an outbox, drafts remain private',
    () async {
      final items = await worker.send(
        const SaveEdits([
          Edit('record', {'text': '明天下午三点开会'}, local: true, id: 'secret'),
        ]),
      );
      expect(items.map((o) => o.type), ['record', 'action']);
      expect(items.every((o) => o.local), isTrue);
      await expectLater(
        worker.send(
          const SaveEdits([
            Edit('record', {
              'text': 'oops',
              'refs': [
                {'id': 'secret', 'v': 1},
              ],
            }),
          ]),
        ),
        throwsA(isA<WorkerFailure>()),
      );
      await worker.send(const SaveDraft('work:w:v1:reply', {'text': 'unsent'}));
      expect(await worker.send(const GetDraft('work:w:v2:reply')), isNull);
      expect((await worker.send(const GetStatus())).pending, 0);
      await worker.send(const Erase('secret'));
      expect(await worker.send(const GetObject('secret')), isNull);
      expect(await worker.send(const GetHistory('secret')), isEmpty);
      expect(await worker.send(const ListObjects('action')), isEmpty);
      expect((await worker.send(const GetStatus())).pending, 0);
    },
  );

  test(
    'worker drains concurrent RPCs, closes ports and rejects a bad key without exposing secrets',
    () async {
      final jobs = List.generate(80, (i) => worker.send(SaveDraft('composer:$i', {'text': '$i'})));
      final closing = worker.close();
      await Future.wait(jobs);
      await closing;
      await worker.close();
      expect(worker.pendingCalls, 0);
      await expectLater(worker.send(const GetStatus()), throwsA(isA<WorkerFailure>()));
      final wrong = testKey();
      await expectLater(
        DataWorker.open(path: vault.path, key: wrong),
        throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', FailureCode.open)),
      );
      expect(wrong, everyElement(0));
      worker = await open();
      expect(await worker.send(const GetDraft('composer:79')), {'text': '79'});
    },
  );
}
