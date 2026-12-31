import 'package:prism_client/core/clock.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:test/test.dart';

import '../helpers/objects.dart';
import '../helpers/vault.dart';

const _main = PrismConstants.mainConversationId;
const _slot = {'title': '整理照片', 'start': '2099-01-02T06:45:00Z', 'end': '2099-01-02T07:15:00Z'};

void main() {
  test('IANA names, Windows keys and inverted whole-hour offsets resolve to usable zones', () {
    for (final entry in const {
      ' Asia/Shanghai ': 'Asia/Shanghai',
      'America/New_York': 'America/New_York',
      'UTC': 'UTC',
      'Etc/UTC': 'Etc/UTC',
      'China Standard Time': 'Asia/Shanghai',
      'Taipei Standard Time': 'Asia/Taipei',
      'Tokyo Standard Time': 'Asia/Tokyo',
      'Korea Standard Time': 'Asia/Seoul',
      'Singapore Standard Time': 'Asia/Singapore',
      'GMT Standard Time': 'Europe/London',
      'W. Europe Standard Time': 'Europe/Berlin',
      'Romance Standard Time': 'Europe/Paris',
      'Central European Standard Time': 'Europe/Warsaw',
      'Eastern Standard Time': 'America/New_York',
      'Central Standard Time': 'America/Chicago',
      'Mountain Standard Time': 'America/Denver',
      'Pacific Standard Time': 'America/Los_Angeles',
      'AUS Eastern Standard Time': 'Australia/Sydney',
      'India Standard Time': 'Asia/Kolkata',
    }.entries) {
      final id = PrismClock.resolveZoneId(entry.key, fallbackOffset: Duration.zero);
      expect(id, entry.value, reason: entry.key);
      expect(PrismClock(zoneId: id).localize(sampleNow).toUtc(), sampleNow);
    }
    for (final (name, hours, expected) in <(String?, int, String)>[
      ('Bad/Name', 8, 'Etc/GMT-8'),
      ('CST', 8, 'Asia/Shanghai'),
      (null, -5, 'Etc/GMT+5'),
      (' ', 0, 'UTC'),
      ('Not/AZone', 14, 'Etc/GMT-14'),
    ]) {
      final offset = Duration(hours: hours);
      final zone = PrismClock.resolveZoneId(name, fallbackOffset: offset);
      expect(zone, expected);
      expect(PrismClock(zoneId: zone).localize(sampleNow).timeZoneOffset, offset);
    }
    expect(PrismClock.resolveZoneId('?', fallbackOffset: const Duration(minutes: 330)), isNull);
    expect(PrismClock.resolveZoneId(null, fallbackOffset: const Duration(hours: 29)), isNull);
  });

  test('work and persisted assistant message share an immutable, defensive form schema', () {
    const choice = {
      'id': 'when',
      'label': '时间',
      'kind': 'single',
      'default': 'pm',
      'options': [
        {'value': 'pm', 'label': '下午'},
      ],
    };
    const form = {
      'fields': [choice],
    };
    final work = object('work', 'asking', {'form': form}) as WorkObject;
    final message =
        object('message', 'question', {
              'waitForm': form,
              'answers': {'when': 'pm'},
            })
            as MessageObject;
    expect(work.form!.fields.single.kind, WaitFieldKind.single);
    expect(message.waitForm!.fields.single.display('pm'), '下午');
    expect(message.answers, {'when': 'pm'});
    expect(() => work.form!.fields.clear(), throwsUnsupportedError);
    expect(() => message.waitForm!.fields.single.options.clear(), throwsUnsupportedError);
    for (final bad in <Object?>[
      null,
      [],
      {},
      {'fields': <Object?>[]},
      {'fields': 'broken'},
      {
        'fields': [null],
      },
      {
        'fields': [choice, choice],
      },
      {...form, 'allowDefaultSubmit': 'yes'},
      for (final patch in <Json>[
        {'id': ''},
        {'id': '   '},
        for (final name in ['draft', 'drafts', 'local', 'type', 'a' * 81]) {'id': name},
        {'kind': 'unsupported'},
        {'label': 2},
        {'default': 'am'},
        {'options': []},
        {
          'options': [42],
        },
        {'kind': 'toggle', 'default': 'true'},
        {
          'kind': 'multi',
          'default': ['am'],
        },
        {
          'kind': 'multi',
          'default': [true],
        },
      ])
        {
          'fields': [
            {...choice, ...patch},
          ],
        },
    ]) {
      expect(WaitForm.tryParse(bad), isNull, reason: '$bad');
    }
  });

  test('answer limits count Unicode code points per field and UTF-8 bytes for the full JSON', () {
    final atLimit = {'a': '中' * 2048, 'b': 'x' * 2033};
    expect(WaitForm.answerError(atLimit), isNull);
    expect(WaitForm.answerError({...atLimit, 'b': 'x' * 2034}), contains('8192'));
    expect(WaitForm.answerError({'🌱' * 80: 'a' * 2048}), isNull);
    expect(
      WaitForm.answerError({'n': 2.5, 'nil': null, 'ok': false, 'list': List.filled(64, '好')}),
      isNull,
    );
    expect(WaitForm.answerError({for (var i = 0; i < 64; i++) 'q$i': i}), isNull);
    for (final invalid in <Json>[
      {'': 'value'},
      {'   ': true},
      {' ${'a' * 80}': true},
      {'🌱' * 81: true},
      {'q': double.nan},
      {'q': double.infinity},
      {
        'q': ['a' * 2049],
      },
      {
        'q': [true],
      },
      {'q': List.filled(65, 'a')},
      {
        'q': {'bad': 'nested'},
      },
      {for (var i = 0; i < 65; i++) 'q$i': i},
    ]) {
      expect(WaitForm.answerError(invalid), isNotNull);
    }
  });

  test('invalid or ambiguous receipts never supply a partial undo list', () {
    const one = {'id': 'a', 'v': 1};
    for (final invalid in <Object?>[
      null,
      {'actions': <Json>[]},
      {
        'actions': [one, one],
      },
      for (final bad in [
        {'id': 'a b', 'v': 1},
        {'id': 'b', 'v': 0},
        {'id': 'b', 'v': 2},
        {
          'id': 'b',
          'v': 2,
          'previous': {'v': 2},
        },
        {
          'id': 'b',
          'v': 2,
          'previous': {'v': 1, 'fixed': 'no'},
        },
        {
          'id': 'b',
          'v': 1,
          'previous': {'v': 0},
        },
      ])
        {
          'actions': [one, bad],
        },
    ]) {
      expect(AdoptionReceipt.tryParse(invalid), isNull);
    }
  });

  group('synthetic encrypted store', () {
    late TestVault vault;
    late ObjectDao dao;
    late LocalStore store;

    setUp(() {
      vault = TestVault();
      addTearDown(vault.dispose);
      dao = ObjectDao(EncryptedDb.open(vault.path, vault.copyKey()), Projection.desktop)
        ..initialize();
      addTearDown(dao.db.close);
      store = LocalStore(dao, zone: PrismClock.resolveZoneId('China Standard Time'));
    });

    test('a resolved device zone is stamped on messages and notes, including the wire data', () {
      final saved = store.save(const [
        Edit('message', {'conversationId': _main, 'role': 'user', 'text': '开始'}),
        Edit('record', {'text': '一段记录'}),
      ]);
      expect(saved.map((o) => o.data['zone']), ['Asia/Shanghai', 'Asia/Shanghai']);
      final changes = dao.nextCommand()!.list<Json>('changes');
      expect(changes.map((c) => c.mapAt('data')!['zone']), ['Asia/Shanghai', 'Asia/Shanghai']);
    });

    ArtifactObject seedPlan({bool adopted = false}) {
      final plan =
          object(
                'artifact',
                'plan',
                {
                  'kind': 'plan',
                  'conversationId': _main,
                  'workId': 'schedule',
                  'slots': [_slot],
                  'title': '草案',
                  if (adopted) 'status': 'adopted',
                },
                v: 4,
                author: 'bot',
              )
              as ArtifactObject;
      dao.write(() {
        dao.putHead(object('conversation', _main, {'title': '对话'}));
        dao.putHead(object('work', 'schedule', {'conversationId': _main, 'status': 'completed'}));
        dao.putHead(plan);
      });
      return plan;
    }

    test('plan status and actions commit once while only actions are returned to undo', () {
      final plan = seedPlan();
      final result = store.adopt(plan.slots, proposal: plan.ref);
      expect(result.single, isA<ActionObject>());
      expect(dao.pending, 1);
      final command = dao.nextCommand()!;
      expect(command['adopt'], isTrue);
      final changes = command.list<Json>('changes');
      expect(changes.map((c) => c['type']), ['action', 'artifact']);
      expect(changes.first['id'], result.single.id);
      expect(changes.last['id'], plan.id);
      expect(changes.last['expected'], 4);
      final update = {
        'status': 'adopted',
        'adoption': {
          'actions': [result.single.ref.toJson()],
        },
      };
      expect(changes.last['data'], update);
      final stored = dao.head(plan.id)! as ArtifactObject;
      expect(stored.v, 5);
      expect(stored.data, {...plan.data, ...update});
      expect(stored.adoption!.actions.single.id, result.single.id);
      expect(() => stored.adoption!.actions.clear(), throwsUnsupportedError);
      expect(dao.pendingFor('schedule'), isTrue);
      expect(dao.meta<int>('adopted/plan'), isNull);
      expect(() => store.adopt(plan.slots, proposal: stored.ref), throwsA(isA<StaleRevision>()));
      expect(dao.pending, 1);
    });

    test(
      'synced adopted status alone prevents another adoption and marks both projections',
      () async {
        final plan = seedPlan(adopted: true);
        expect(dao.meta<int>('adopted/plan'), isNull);
        expect(() => store.adopt(plan.slots, proposal: plan.ref), throwsA(isA<StaleRevision>()));
        expect(dao.pending, 0);
        final worker = await DataWorker.open(path: vault.path, key: vault.copyKey());
        addTearDown(worker.close);
        expect((await worker.send(const LoadConversationDetail(_main))).adoptedPlans, {'plan'});
        expect((await worker.send(LoadDay(sampleNow))).plans.single.adopted, isTrue);
      },
    );

    test('legacy adoption marker and missing proposal version both guard against replays', () {
      final plan = seedPlan();
      expect(
        () => store.adopt(plan.slots, proposal: SourceRef(plan.id)),
        throwsA(isA<StaleRevision>()),
      );
      dao.write(() => dao.setMeta('adopted/plan', plan.v));
      expect(() => store.adopt(plan.slots, proposal: plan.ref), throwsA(isA<StaleRevision>()));
      expect(dao.pending, 0);
    });

    test('a confirmation-only work is notified and blocked until its adoption dequeues', () {
      final plan = seedPlan();
      dao.write(() {
        dao.putHead(
          object('work', 'confirmation', {
            'status': 'waiting',
            'question': '采纳吗？',
            'waitPlanTargets': [plan.ref.toJson()],
          }),
        );
        dao.putHead(
          object('work', 'old', {
            'waitPlanTargets': [
              {'id': plan.id, 'v': plan.v - 1},
            ],
          }),
        );
      });
      final changes = <DataChange>[];
      final writer = ObjectDao(dao.db, dao.projection, onChange: changes.add);
      LocalStore(writer).adopt(plan.slots, proposal: plan.ref);
      expect(changes.single.entityIds, containsAll(['schedule', 'confirmation']));
      expect(changes.single.types, contains('work'));
      expect(dao.pendingFor('confirmation'), isTrue);
      expect(dao.pendingFor('old'), isFalse);
      dao.write(() => dao.dequeue(dao.nextCommand()!.string('id')!));
      expect(dao.pendingFor('confirmation'), isFalse);
    });

    test('synced proposals cannot disclose the pre-image of a local-only action', () {
      final plan = seedPlan();
      store.save(const [
        Edit('action', {'title': '仅本机', 'fixed': false}, id: 'private', local: true),
      ]);
      final slot = PlanSlot({..._slot, 'id': 'private', 'v': 1});
      expect(() => store.adopt([slot], proposal: plan.ref), throwsA(isA<StaleRevision>()));
      expect(dao.head('private')!.v, 1);
      expect(dao.head(plan.id)!.v, plan.v);
      expect(dao.pending, 0);
    });

    test('pre-existing stale evidence cannot be repaired by the adoption itself', () {
      final plan = seedPlan();
      final edited = object('artifact', plan.id, {
        ...plan.data,
        'refs': [
          {'id': 'source', 'v': 1},
        ],
      }, v: plan.v);
      dao.write(() {
        dao.putHead(object('record', 'source', {'text': '已更新'}, v: 2));
        dao.putHead(edited);
      });
      expect(() => store.adopt(plan.slots, proposal: plan.ref), throwsA(isA<StaleRevision>()));
      expect(dao.pending, 0);
      expect(dao.head(plan.id)!.v, plan.v);
      expect(dao.list('action'), isEmpty);
    });

    test('pending work projects only the linked adoption and still checks every dependency', () {
      final plan = seedPlan();
      final work = object('work', 'schedule', {
        'conversationId': _main,
        'status': 'waiting',
        'question': '采纳吗？',
        'refs': [
          plan.ref.toJson(),
          {'id': 'source', 'v': 1},
        ],
      }, author: 'bot');
      final source = object('record', 'source', {'text': '依据'});
      dao.write(() {
        dao.putHead(source);
        dao.putHead(work);
      });
      store.adopt(plan.slots, proposal: plan.ref);
      final adopted = dao.head(plan.id)!;
      expect(dao.pendingFor(work.id), isTrue);
      expect(
        () => store.control(work.id, work.v, WorkAction.reply, text: '继续'),
        throwsA(isA<StateError>().having((e) => e.message, 'message', '操作正在同步')),
      );
      expect(dao.policy.canProject(work), isTrue);
      expect(dao.policy.canProject(adopted), isTrue);
      expect(dao.policy.allows(work), isFalse);
      dao.write(() {
        dao.putHead(source.withData({'just': true}));
        expect(dao.policy.canProject(adopted), isFalse);
        dao.putHead(object('record', source.id, source.data, v: 2));
        expect(dao.policy.canProject(adopted), isFalse);
        dao.putHead(source);
        dao.putHead(adopted.withData({'workId': 'different', 'conversationId': 'elsewhere'}));
        expect(dao.policy.canProject(work), isFalse);
        dao.putHead(adopted);
        dao.putHead(
          object('policy', 'policy', {
            'rules': [
              {'id': plan.id, 'mode': 'denied'},
            ],
          }),
        );
        expect(dao.policy.canProject(work), isFalse);
        dao.putHead(object('policy', 'policy', {'rules': <Json>[]}));
        expect(dao.policy.canProject(work), isTrue);
        dao.dequeue(dao.nextCommand()!.string('id')!);
        expect(dao.pendingFor(work.id), isFalse);
        expect(dao.policy.canProject(work), isFalse);
      });
    });

    test('only a matching moved slot can advance a waiting work action reference', () {
      final plan =
          seedPlan().withData({
                'slots': [
                  {..._slot, 'id': 'move', 'v': 1},
                ],
                'refs': [
                  {'id': 'move', 'v': 1},
                ],
              })
              as ArtifactObject;
      final work = object('work', 'schedule', {
        'conversationId': _main,
        'status': 'waiting',
        'question': '调整吗？',
        'refs': [
          plan.ref.toJson(),
          {'id': 'move', 'v': 1},
        ],
        'artifacts': [plan.ref.toJson()],
      });
      dao.write(() {
        dao.putHead(object('action', 'move', {'title': '原安排', 'fixed': false}));
        dao.putHead(work);
        dao.putHead(plan);
      });
      store.adopt(plan.slots, proposal: plan.ref);
      expect(dao.policy.canProject(work), isTrue);
      final later = work.withData({'artifacts': <Json>[]});
      expect(dao.policy.canProject(later), isTrue);
      expect(
        dao.policy.canProject(
          later.withData({
            'refs': [
              {'id': 'move', 'v': 1},
            ],
          }),
        ),
        isFalse,
      );
      final receipt = (dao.head(plan.id)! as ArtifactObject).adoption!;
      final moved = receipt.actions.single;
      expect(moved.id, 'move');
      expect(moved.v, 2);
      expect(moved.previous, {'v': 1, 'title': '原安排', 'fixed': false});
      expect(moved.restoreFields, {'title': '原安排', 'fixed': false});
      expect(() => moved.previous!.clear(), throwsUnsupportedError);
      dao.write(() {
        dao.putHead(
          dao.head(plan.id)!.withData({
            'slots': [_slot],
          }),
        );
        expect(dao.policy.canProject(work), isFalse);
      });
    });

    test(
      'the pending batch indexes exact cross-work pins and limits projection to linked plans',
      () {
        final plan = seedPlan();
        const action = {'id': 'move', 'v': 1};
        final slot = {..._slot, ...action};
        final both = [plan.ref.toJson(), action];
        final second = object('work', 'second', {
          'conversationId': _main,
          'status': 'waiting',
          'question': 'Which notebook?',
          'refs': both,
        }, author: 'bot');
        dao.write(() {
          dao.putHead(
            plan.withData({
              'slots': [slot],
            }),
          );
          dao.putHead(object('action', 'move', {'title': '原安排', 'fixed': false}));
          dao.putHead(second);
          dao.putHead(
            object(
              'work',
              'planOnly',
              {'conversationId': _main},
              other: {
                'refs': [plan.ref.toJson()],
              },
            ),
          );
          dao.putHead(
            object('work', 'actionOnly', {
              'conversationId': _main,
              'refs': [action],
            }),
          );
          dao.putHead(
            object('work', 'old', {
              'refs': [
                {'id': plan.id, 'v': plan.v - 1},
                {'id': 'move', 'v': 2},
              ],
            }),
          );
          dao.putHead(
            object('work', 'unversioned', {
              'refs': [
                {'id': plan.id},
                {'id': 'move'},
              ],
            }),
          );
          dao.putHead(object('work', 'deleted', {'refs': both}, deleted: true));
          dao.putHead(object('conversation', 'elsewhere', {'title': '其他'}));
        });
        final changes = <DataChange>[];
        final writer = ObjectDao(dao.db, dao.projection, onChange: changes.add);
        LocalStore(writer).adopt([PlanSlot(slot)], proposal: plan.ref);
        for (final id in ['schedule', 'second', 'planOnly', 'actionOnly']) {
          expect(dao.pendingFor(id), isTrue, reason: id);
          expect(changes.single.entityIds, contains(id));
        }
        for (final id in ['old', 'unversioned', 'deleted']) {
          expect(dao.pendingFor(id), isFalse, reason: id);
        }
        expect(dao.policy.canProject(second), isTrue);
        expect(dao.policy.canProject(dao.head('planOnly')), isTrue);
        expect(dao.policy.canProject(dao.head('actionOnly')), isFalse);
        expect(dao.policy.canProject(second.withData({'conversationId': 'elsewhere'})), isFalse);
        expect(dao.policy.canProject(second.withData({'conversationId': null})), isFalse);
        expect(
          dao.policy.canProject(
            second.withData({
              'refs': [action],
              'artifacts': [
                {'id': plan.id, 'v': plan.v - 1},
              ],
            }),
          ),
          isFalse,
        );
        expect(
          () => store.control(second.id, second.v, WorkAction.reply, text: 'A'),
          throwsA(isA<StateError>().having((e) => e.message, 'message', '操作正在同步')),
        );
        dao.write(() {
          dao.putHead(
            object('policy', 'policy', {
              'rules': [
                {'id': 'move', 'mode': 'no_analysis'},
              ],
            }),
          );
          expect(dao.policy.canProject(second), isFalse);
          dao.putHead(object('policy', 'policy', {'rules': <Json>[]}));
          dao.dequeue(dao.nextCommand()!.string('id')!);
        });
        expect(dao.pendingFor(second.id), isFalse);
        expect(dao.policy.canProject(second), isFalse);
      },
    );

    for (final sourced in [false, true]) {
      test('mixed undo replaces exact data and preserves refs and alarms, sourced=$sourced', () {
        final plan = seedPlan();
        final prior = {
          'title': 'before',
          'fixed': false,
          'end': null,
          'notes': 'keep',
          if (sourced) ...{'sourceId': 'origin', 'sourceClause': 'origin:1:0:3'},
        };
        const refs = [
          {'id': 'origin', 'v': 1},
        ];
        dao.write(() {
          dao.putHead(object('record', 'origin', {'text': '原始记录'}));
          dao.putHead(object('action', 'move', prior, other: {'refs': refs}));
        });
        final written = store.adopt([
          PlanSlot({..._slot, 'id': 'move', 'v': 1}),
          PlanSlot({
            'title': 'new',
            'start': '2099-01-03T06:45:00Z',
            'end': '2099-01-03T07:15:00Z',
          }),
        ], proposal: plan.ref);
        final created = written.last;
        final adopted = dao.head(plan.id)! as ArtifactObject;
        final receipt = adopted.adoption!;
        expect(receipt.actions.first.previous, {'v': 1, ...prior}..remove('notes'));
        final alarm = {
          'targetId': created.id,
          'deviceId': dao.deviceId,
          'status': 'pending',
          'at': sampleTime,
        };
        dao.write(() {
          dao.dequeue(dao.nextCommand()!.string('id')!);
          // The chat decision paths can replace an existing action's provenance.
          dao.putHead(dao.head('move')!.withData({'sourceId': 'chat', 'sourceClause': 'new'}));
          dao.putHead(object('reminder', 'alarm', alarm));
        });
        store.undoSchedule(receipt, proposal: adopted.ref);
        final restored = dao.head('move')!;
        expect(restored.data, prior);
        expect(restored.toJson()['refs'], refs);
        expect(dao.head(created.id)!.softDeleted, isTrue);
        expect(dao.head('alarm')!.data, {...alarm, 'status': 'cancelled'});
        expect(dao.pending, 1);
        final changes = dao.nextCommand()!.list<Json>('changes');
        final move = changes.singleWhere((c) => c['id'] == 'move');
        expect(move['data'], prior);
        expect(move['refs'], refs);
        expect(move['expected'], 2);
        expect(changes.map((c) => c['id']), unorderedEquals(['move', created.id, 'alarm']));
      });
    }

    test(
      'failure metadata survives a missing tool target, never a restricted or purged one',
      () async {
        seedPlan();
        dao.write(() {
          dao.putHead(object('record', 'private', {'text': '不可见', 'just': true}));
          dao.putHead(object('record', 'local', {'text': '本机'}, local: true));
          dao.setMeta('purged/erased', true);
          for (final id in ['prism:decision', 'missing', 'private', 'local', 'erased', 'success']) {
            dao.putActivity(
              Activity({
                'id': id,
                'at': sampleTime,
                'workId': 'schedule',
                'operation': 'invoke',
                'targetId': id,
                'source': '不应显示',
                'result': id == 'success' ? 'ok' : 'not_found',
              }),
            );
          }
        });
        final worker = await DataWorker.open(path: vault.path, key: vault.copyKey());
        addTearDown(worker.close);
        final events = (await worker.send(const LoadConversationDetail(_main))).activity;
        expect(events.map((e) => e.id), unorderedEquals(['prism:decision', 'missing']));
        for (final event in events) {
          expect(event.result, 'not_found');
          expect(event.targetId, isNull);
          expect(event.toJson().containsKey('source'), isFalse);
        }
      },
    );

    test('control accepts answers alone for reply, while amend and empty replies require text', () {
      dao.write(
        () => dao.putHead(
          object('work', 'ask', {'status': 'waiting', 'conversationId': _main, 'question': '何时？'}),
        ),
      );
      const answers = {
        'now': false,
        'days': ['a', 'b'],
      };
      expect(
        () => store.control('ask', 1, WorkAction.reply, text: ' ', answers: {}),
        throwsStateError,
      );
      expect(() => store.control('ask', 1, WorkAction.amend, answers: answers), throwsStateError);
      store.control('ask', 1, WorkAction.reply, answers: answers);
      expect(dao.nextCommand()!.list<Json>('changes').single['data'], {
        'workId': 'ask',
        'expected': 1,
        'action': 'reply',
        'text': '',
        'answers': answers,
      });
    });

    test(
      'adopting or dismissing a note proposal keeps active work visible while gating dismissed drafts and revoked sources',
      () {
        final msg = object('message', 'origin-msg', {
          'conversationId': _main,
          'role': 'user',
          'text': '我喜欢小米',
        });
        final proposal = object('artifact', 'note-draft', {
          'kind': 'note_proposal',
          'status': 'draft',
          'conversationId': _main,
          'workId': 'chat-turn',
          'text': '整理后的笔记',
          'refs': [msg.ref.toJson()],
        }, author: 'bot');
        final work = object('work', 'chat-turn', {
          'conversationId': _main,
          'status': 'running',
          'refs': [msg.ref.toJson(), proposal.ref.toJson()],
        });
        dao.write(() {
          dao.putHead(object('conversation', _main, const {'title': '主对话'}));
          dao.putHead(msg);
          dao.putHead(proposal);
          dao.putHead(work);
        });
        expect(dao.policy.canProject(work), isTrue);
        dao.write(
          () => dao.putHead(
            object('artifact', proposal.id, {...proposal.data, 'status': 'adopted'}, v: 2),
          ),
        );
        expect(dao.policy.canProject(work), isTrue);
        dao.write(
          () => dao.putHead(
            object('artifact', proposal.id, {...proposal.data, 'status': 'dismissed'}, v: 2),
          ),
        );
        expect(dao.policy.canProject(dao.head(proposal.id)), isFalse);
        expect(dao.policy.canProject(work), isTrue);
        dao.write(
          () => dao.putHead(
            object('policy', 'policy', {
              'rules': [
                {'id': msg.id, 'mode': 'denied'},
              ],
            }),
          ),
        );
        expect(dao.policy.canProject(work), isFalse);
      },
    );
  });
}
