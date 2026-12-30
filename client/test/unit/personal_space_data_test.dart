import 'dart:convert';

import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/domain/policy_evaluator.dart';
import 'package:test/test.dart';

import '../helpers/objects.dart';
import '../helpers/vault.dart';

void main() {
  late TestVault vault;
  setUp(() {
    vault = TestVault();
    addTearDown(vault.dispose);
  });
  ObjectDao open() {
    final db = EncryptedDb.open(vault.path, vault.copyKey());
    return ObjectDao(db, Projection.desktop)..initialize();
  }

  Future<DataWorker> worker({
    List<PrismObject> seed = const [],
    String zone = 'Asia/Shanghai',
  }) async {
    if (seed.isNotEmpty) {
      final dao = open();
      try {
        dao.write(() {
          for (final o in seed) {
            dao.putHead(o);
            dao.putHistory(o);
          }
        });
      } finally {
        dao.db.close();
      }
    }
    final w = await DataWorker.open(path: vault.path, key: vault.copyKey(), zone: zone);
    addTearDown(w.close);
    return w;
  }

  final failed = throwsA(isA<WorkerFailure>());

  test('hidden replies do not affect rank, counts, previews, snippets or paging', () async {
    final w = await worker(
      seed: [
        object('conversation', 'one', {'title': '一'}),
        object('conversation', 'two', {'title': '二'}),
        object('message', 'owner', {'conversationId': 'one', 'role': 'user', 'text': '原话'}),
        object('message', 'reply', {
          'conversationId': 'one',
          'role': 'assistant',
          'text': '可见回答',
          'refs': [
            {'id': 'owner', 'v': 1},
          ],
        }, author: 'bot'),
        object(
          'message',
          'later',
          {'conversationId': 'two', 'role': 'user', 'text': '最近的对话'},
          other: {'created': '2026-12-22T00:00:00Z'},
        ),
        object(
          'message',
          'orphan',
          {
            'conversationId': 'one',
            'role': 'assistant',
            'text': '不可见内容',
            'refs': [
              {'id': 'missing', 'v': 1},
            ],
          },
          author: 'bot',
          other: {'created': '2026-12-23T00:00:00Z'},
        ),
      ],
    );
    final rooms = await w.send(const LoadConversations());
    expect(rooms.map((r) => r.id), ['two', 'one']);
    expect(rooms.last.preview, '可见回答');
    expect(rooms.last.messageCount, 2);
    expect(await w.send(const LoadConversations(query: '不可见内容')), isEmpty);
    final messages = await w.send(const LoadConversationDetail('one', limit: 1));
    expect(messages.messages.single.id, 'reply');
    expect(messages.more, isTrue);
  });

  test('passage patterns anchor the exact occurrence in Unicode source text', () {
    const text = '星🌱同一句。星🌱同一句';
    const passage = Passage(8, 11);
    final match = passage.allMatches(text).single;
    expect(match[0], '同一句');
    expect(match.start, text.lastIndexOf('同一句'));
    expect(match.groups([0]), ['同一句']);
    expect(passage.matchAsPrefix(text, match.start)?.end, text.length);
    expect(passage.matchAsPrefix(text, text.indexOf('同一句')), isNull);
    expect(passage.allMatches(text, match.start + 1), isEmpty);
    expect(() => match.group(1), throwsRangeError);
  });

  test('wire metadata is lossless and explicit origin and tier override legacy inference', () {
    RecordObject note(Json data) => object('record', 'n', data) as RecordObject;
    for (final origin in RecordOrigin.values) {
      final data = {
        'origin': origin.wire,
        'source': 'AI',
        'originalAuthor': 'assistant',
        'archived': true,
        'sourceConversationId': 'chat',
        'future': 7,
      };
      final n = note(data);
      expect(n.origin, origin);
      expect(n.data, data);
      expect(n.extra['data'], {'future': 7});
      expect(n.archived, isTrue);
      expect(n.originalAuthor, 'assistant');
      expect(n.sourceConversationId, 'chat');
    }
    expect(note({}).origin, RecordOrigin.personal);
    expect(note({'quote': false, 'source': '  '}).origin, RecordOrigin.personal);
    expect(note({'source': '书'}).origin, RecordOrigin.quote);
    expect(note({'quote': '句子'}).origin, RecordOrigin.quote);
    expect(note({'originalAuthor': 'bot', 'quote': '句子'}).origin, RecordOrigin.aiSaved);
    expect(note({'originalAuthor': 'assistant'}).origin, RecordOrigin.aiSaved);
    MemoryObject memory(Json data) => object('memory', 'm', data) as MemoryObject;
    expect(memory({}).tier, MemoryTier.core);
    expect(memory({'title': '线索', 'status': 'topic'}).tier, MemoryTier.clue);
    expect(memory({'kind': 'clue'}).tier, MemoryTier.clue);
    expect(memory({'status': 'topic'}).tier, MemoryTier.topic);
    final m = memory({'kind': 'clue', 'tier': 'topic', 'topic': '散步', 'ownerLocked': true});
    expect(m.tier, MemoryTier.topic);
    expect(m.ownerLocked, isTrue);
    expect(m.topic, '散步');
    expect(m.extra['data'], isEmpty);
    final c =
        object('conversation', 'chat', {'status': 'archived', 'pinned': true, 'contextId': 'n'})
            as ConversationObject;
    expect(c.archived && c.pinned, isTrue);
    expect(c.contextId, 'n');
    final proposal =
        object('artifact', 'p', {
              'kind': 'note_proposal',
              'origin': 'personal_polish',
              'occurred': '2026-12-25',
              'noteSummary': '摘要',
            })
            as ArtifactObject;
    expect(proposal.isNoteProposal, isTrue);
    expect(proposal.proposalStatus, 'draft');
    expect(proposal.origin, 'personal_polish');
    expect(proposal.occurred, '2026-12-25');
    expect(proposal.noteSummary, '摘要');
  });

  test(
    'chat provenance survives policy restrictions while explicit evidence and dismissed drafts are gated',
    () {
      final items = {
        'n': object('record', 'n', {'text': '原文', 'sourceConversationId': 'c'}),
        'c': object('conversation', 'c', {}),
        'policy': object('policy', 'policy', {
          'rules': [
            {'id': 'c', 'mode': 'denied'},
          ],
        }),
        'p': object('artifact', 'p', {'kind': 'note_proposal', 'status': 'dismissed'}),
      };
      final policy = PolicyEvaluator((id) => items[id]);
      expect(policy.allows(items['c']), isFalse);
      expect(policy.canProject(items['n']), isTrue);
      expect(policy.allows(items['n']), isTrue);
      expect(items['n']!.references().single.id, 'c');
      expect(policy.canProject(items['p']), isFalse);
      expect(policy.allows(items['p']), isFalse);
      expect(policy.ownerVisible(items['p']), isTrue);
      expect(
        policy.canProject(
          items['n']!.withData({
            'refs': [
              {'id': 'c', 'v': 1},
            ],
          }),
        ),
        isFalse,
      );
      items.remove('c');
      expect(policy.canProject(items['n']), isTrue);
    },
  );

  test(
    'SQLCipher v2 upgrade preserves rows, FTS, outbox, media, history and backfills source links',
    () {
      final dao = open();
      const names = [
        'record_expressed',
        'record_pinned_expressed',
        'widget_candidates',
        'record_occurred',
        'record_created',
        'conversation_context',
        'conversation_recent',
        'memory_tier',
      ];
      try {
        const media = 'data:image/png;base64,AQID';
        LocalStore(dao).save(const [
          Edit('record', {
            'text': '原文🌱开端',
            'photo': media,
            'custom': {'a': 3},
          }, id: 'base'),
          Edit('conversation', {'title': '轨迹', 'contextId': 'base'}, id: 'thread'),
          Edit('record', {'text': '沉淀', 'sourceConversationId': 'thread'}, id: 'copy'),
        ], opId: 'before-v3');
        dao.write(() {
          dao.putDraft('draft-test', {'text': '未发送'});
          // Reproduce the exact v2 schema and the pre-v3 reverse index.
          for (final index in names) {
            dao.sql.execute('DROP INDEX $index');
          }
          dao.sql.execute("DELETE FROM object_sources WHERE owner IN ('thread','copy')");
          dao.sql.userVersion = 2;
        });
      } finally {
        dao.db.close();
      }
      for (var attempt = 0; attempt < 2; attempt++) {
        final key = vault.copyKey();
        final db = EncryptedDb.open(vault.path, key);
        try {
          expect(key, everyElement(0));
          final upgraded = ObjectDao(db, Projection.desktop);
          expect(db.handle.userVersion, 3);
          expect(
            db.handle.select("PRAGMA index_list('objects_head')").map((r) => r['name']),
            containsAll(names),
          );
          expect(upgraded.head('base', media: true)!.data['photo'], 'data:image/png;base64,AQID');
          expect(upgraded.revision('base', 1)!.data['custom'], {'a': 3});
          expect(upgraded.command('before-v3')!.list<Json>('changes'), hasLength(3));
          expect(upgraded.draft('draft-test')!['text'], '未发送');
          expect(DaoSearch(upgraded.sql).find('🌱开端').single.id, 'base');
          expect(
            upgraded.sql.select("SELECT * FROM object_sources WHERE owner IN ('thread','copy')"),
            hasLength(4),
          );
          expect(upgraded.sql.select('PRAGMA integrity_check').single.values.first, 'ok');
        } finally {
          db.close();
        }
      }
    },
  );

  test('metadata rejects malformed writes, owner text edits lock except an explicit unlock', () {
    final dao = open();
    addTearDown(dao.db.close);
    final store = LocalStore(dao);
    for (final e in const [
      Edit('record', {'text': 'x', 'origin': 'other'}),
      Edit('record', {'text': 'x', 'sourceConversationId': 'bad id'}),
      Edit('record', {'text': 'x', 'archived': 1}),
      Edit('record', {'text': 'x', 'pinned': 'yes'}),
      Edit('record', {'text': 'x', 'widget': 1}),
      Edit('conversation', {'status': 'hidden'}),
      Edit('conversation', {'pinned': 'yes'}),
      Edit('conversation', {'contextId': 'missing'}),
      Edit('memory', {'tier': 'draft'}),
      Edit('memory', {'tier': null}),
      Edit('memory', {'ownerLocked': 'yes'}),
      Edit('memory', {'topic': true}),
      Edit('artifact', {'kind': 'note_proposal', 'status': 'adopted', 'text': '无来源'}),
    ]) {
      expect(() => store.save([e]), throwsArgumentError);
    }
    expect(dao.pending, 0);
    MemoryObject edit(Json patch, int v) =>
        store.save([Edit('memory', patch, id: 'm', expected: v)]).single as MemoryObject;
    expect(edit({'text': '题目', 'status': 'topic'}, 0).ownerLocked, isTrue);
    expect(edit({'ownerLocked': false}, 1).tier, MemoryTier.topic);
    expect(edit({'title': '重命名'}, 2).ownerLocked, isFalse);
    expect(edit({'text': '改写'}, 3).ownerLocked, isTrue);
    expect(edit({'text': '再次改写', 'ownerLocked': false}, 4).ownerLocked, isFalse);
    store.save(const [
      Edit('record', {'text': '本机'}, id: 'private', local: true),
    ]);
    expect(
      () => store.save(const [
        Edit('conversation', {'contextId': 'private'}),
      ]),
      throwsStateError,
    );
    expect(
      () => store.save(const [
        Edit('record', {'text': 'x', 'sourceConversationId': 'private'}),
      ]),
      throwsArgumentError,
    );
  });

  test(
    'independent chats, pinned ordering, filtered pagination, context reuse and Unicode search',
    () async {
      final w = await worker();
      final first = await w.send(const CreateConversation(title: '小城手账'));
      final second = await w.send(const CreateConversation(title: '河岸'));
      final pin = await w.send(UpdateConversation(first.id, 1, pinned: true, title: '车站'));
      expect(pin.pinned, isTrue);
      final message = await w.send(
        SubmitCapture('key', const {'text': '𠮷🍁记忆月台🌱'}, send: true, conversationId: first.id),
      );
      await w.send(
        SubmitCapture('key', const {'text': '再来一条'}, send: true, conversationId: first.id),
      );
      await w.send(
        SubmitCapture('key', const {'text': '另一篇'}, send: true, conversationId: second.id),
      );
      final rooms = await w.send(const LoadConversations());
      expect(rooms.map((e) => e.id), [first.id, second.id]);
      expect(rooms.first.messageCount, 2);
      expect(rooms.first.preview, '再来一条');
      final match = (await w.send(const LoadConversations(query: '记忆月台'))).single;
      expect(match.match!.passage.start, 2);
      expect(match.matchedMessageId, message.id);
      expect(match.snippet, contains('记忆月台'));
      expect((await w.send(const LoadConversations(query: '车站'))).single.matchedMessageId, isNull);
      expect((await w.send(const GetNotePage(query: '记忆月台'))).rows, isEmpty);
      final page = await w.send(LoadConversationDetail(first.id, limit: 1));
      expect(page.more, isTrue);
      expect(page.messages.single.text, '再来一条');
      expect(
        (await w.send(LoadConversationDetail(first.id, limit: 1, offset: 1))).messages.single.id,
        message.id,
      );
      final note =
          await w.send(
                SubmitCapture(
                  'record',
                  const {'text': '仅笔记专有词'},
                  send: false,
                  origin: RecordOrigin.personal,
                  sourceConversationId: second.id,
                ),
              )
              as RecordObject;
      expect(note.sourceConversationId, second.id);
      expect(await w.send(const LoadConversations(query: '仅笔记专有词')), isEmpty);
      final ensure = EnsureContextConversation(note.id, title: '相关问题');
      final duplicates = await Future.wait([w.send(ensure), w.send(ensure)]);
      expect(duplicates.first.id, duplicates.last.id);
      final old = duplicates.first;
      await w.send(UpdateConversation(old.id, 1, status: 'archived'));
      expect((await w.send(const LoadConversations())).any((e) => e.id == old.id), isFalse);
      expect(
        (await w.send(const LoadConversations(includeArchived: true))).any((e) => e.id == old.id),
        isTrue,
      );
      expect((await w.send(ensure)).id, isNot(old.id));
      await expectLater(w.send(UpdateConversation(first.id, 1, title: '过期修订')), failed);
      await w.send(const SubmitCapture('main', {'text': '保留主会话'}, send: true));
      await expectLater(
        w.send(const UpdateConversation(PrismConstants.mainConversationId, 1, status: 'archived')),
        failed,
      );
      await expectLater(w.send(const Erase(PrismConstants.mainConversationId)), failed);
      await w.send(Erase(first.id));
      expect(await w.send(GetObject(message.id)), isNull);
      expect((await w.send(LoadConversationDetail(second.id))).messages.single.text, '另一篇');
      await expectLater(
        w.send(SubmitCapture('key', const {'text': '失效'}, send: true, conversationId: first.id)),
        failed,
      );
    },
  );

  test(
    'proposal review is atomic, revision checked, routed and private on local adoption',
    () async {
      final dao = open();
      try {
        dao.write(
          () => dao.putActivity(
            Activity({
              'id': 'event',
              'workId': 'work',
              'targetId': 'a',
              'type': 'artifact',
              'at': sampleTime,
            }),
          ),
        );
      } finally {
        dao.db.close();
      }
      final w = await worker(
        seed: [
          object('conversation', 'chat', {'title': '原对话'}),
          object('conversation', 'other', {'title': '另一段'}),
          object('message', 'msg', {'text': '🌱月台见', 'conversationId': 'chat', 'role': 'user'}),
          object('message', 'elsewhere', {'text': '别处', 'conversationId': 'other', 'role': 'user'}),
          object('work', 'work', {
            'status': 'waiting',
            'question': '要保留吗',
            'conversationId': 'chat',
          }),
          object('artifact', 'plan', {'kind': 'plan', 'conversationId': 'chat', 'workId': 'work'}),
          for (final id in ['a', 'b', 'c', 'cross'])
            object('artifact', id, {
              'kind': 'note_proposal',
              'status': 'draft',
              'conversationId': 'chat',
              'workId': 'work',
              'text': '这是原草案',
              'title': '提案',
              'occurred': '2026-03-01',
              'refs': [
                {'id': id == 'cross' ? 'elsewhere' : 'msg', 'v': 1},
              ],
            }, author: 'bot'),
        ],
      );
      final detail = await w.send(const LoadConversationDetail('chat'));
      expect(detail.works.single.asksQuestion, isTrue);
      expect(detail.activity.single.id, 'event');
      expect(detail.artifacts.any((a) => a.kind == 'plan'), isTrue);
      expect((await w.send(const LoadConversations(query: '原对话'))).single.activeWorkCount, 1);
      for (final change in const [
        {'kind': 'document'},
        {'workId': 'wrong'},
        {'conversationId': 'other'},
        {'status': 'unknown'},
      ]) {
        await expectLater(
          w.send(SaveEdits([Edit('artifact', change, id: 'a', expected: 1)])),
          failed,
        );
      }
      await expectLater(w.send(const AdoptNoteProposal('a', 2, text: '过期')), failed);
      await expectLater(w.send(const AdoptNoteProposal('a', 1, text: '  ')), failed);
      await expectLater(w.send(const AdoptNoteProposal('cross', 1, text: '错引')), failed);
      expect(await w.send(const ListObjects('record')), isEmpty);
      final local = await w.send(
        const AdoptNoteProposal('a', 1, text: 'PRIVATE_CANARY', local: true),
      );
      expect(local.local && local.just, isTrue);
      expect(local.origin, RecordOrigin.conversationDistilled);
      expect(local.sourceConversationId, 'chat');
      expect(local.refs.single.id, 'msg');
      expect(local.title, '提案');
      expect(local.occurred, '2026-03-01');
      final remote = await w.send(
        const AdoptNoteProposal('b', 1, text: '我自己改过的', title: '终稿', just: false),
      );
      expect(remote.just, isFalse);
      expect(remote.local, isFalse);
      expect((await w.send(const DismissNoteProposal('c', 1))).proposalStatus, 'dismissed');
      expect(
        (await w.send(const LoadConversationDetail('chat'))).artifacts.any((a) => a.id == 'c'),
        isFalse,
      );
      await expectLater(w.send(const AdoptNoteProposal('a', 2, text: '重复')), failed);
      await expectLater(w.send(const DismissNoteProposal('b', 2)), failed);
      await expectLater(w.send(const AdoptNoteProposal('c', 2, text: '已忽略')), failed);
      await expectLater(
        w.send(
          const SaveMessagesAsNote(
            conversationId: 'chat',
            messageRefs: [SourceRef('elsewhere', v: 1)],
            text: '不能串话',
          ),
        ),
        failed,
      );
      await expectLater(
        w.send(
          const SaveMessagesAsNote(
            conversationId: 'chat',
            messageRefs: [SourceRef('msg', v: 1, start: 6, end: 8)],
            text: '错误片段',
          ),
        ),
        failed,
      );
      final selection = await w.send(
        const SaveMessagesAsNote(
          conversationId: 'chat',
          messageRefs: [SourceRef('msg', v: 1, start: 1, end: 3)],
          text: '明天下午三点开会',
          just: false,
          origin: RecordOrigin.quote,
        ),
      );
      expect(selection.origin, RecordOrigin.quote);
      expect(selection.refs.single.start, 1);
      expect(await w.send(const ListObjects('action')), isEmpty);
      await w.close();
      final check = open();
      try {
        final commands = check.sql.select('SELECT payload_json FROM outbox_commands');
        final raw = commands.map((c) => c['payload_json']).join();
        expect(raw, isNot(contains(local.id)));
        expect(raw, isNot(contains('PRIVATE_CANARY')));
        expect(commands, hasLength(4));
        final batch = commands
            .map((c) => decodeObject(c['payload_json']))
            .singleWhere((c) => c.list<Json>('changes').length == 2);
        expect(batch.list<Json>('changes').map((change) => change['id']), [remote.id, 'b']);
      } finally {
        check.db.close();
      }
    },
  );

  test(
    'local wall days, occurred ranges, origin filters, action counts and distinct chats',
    () async {
      const before = '2026-01-31T15:59:59.000Z', after = '2026-01-31T16:00:00.000Z';
      final w = await worker(
        seed: [
          object('record', 'personal', {
            'text': '开篇🌱',
            'origin': 'personal',
            'source': 'AI',
            'expressed': before,
            'occurred': after,
          }),
          object('record', 'distilled', {
            'text': '开篇🌱',
            'origin': 'conversation_distilled',
            'expressed': after,
            'sourceConversationId': 'chat',
          }),
          object('record', 'legacy', {
            'text': '开篇🌱',
            'originalAuthor': 'assistant',
            'expressed': after,
            'occurred': {'start': '2026-02-03', 'end': '2026-02-05'},
          }),
          object('record', 'quote', {
            'text': '开篇🌱',
            'source': '书',
            'expressed': after,
          }, local: true),
          object('record', 'archived', {'text': '开篇🌱', 'expressed': after, 'archived': true}),
          object('action', 'a', {'title': '已完成', 'start': after, 'done': true}),
          object('action', 'b', {'title': '本地日期', 'deadline': '2026-02-01'}),
          object('action', 'z', {'title': '前一天', 'start': before}),
          for (final id in ['chat', 'side']) object('conversation', id, {}),
          for (final id in ['m1', 'm2', 'm3'])
            object('message', id, {
              'conversationId': id == 'm3' ? 'side' : 'chat',
              'role': 'user',
              'text': '开篇🌱',
              'expressed': after,
            }),
        ],
      );
      final calendar = await w.send(const GetNoteCalendarMonth(2026, 2));
      expect(calendar.noteCounts, hasLength(28));
      expect(calendar.noteCounts['2026-02-01'], 3);
      expect(calendar.actionCounts['2026-02-01'], 2);
      final review = await w.send(GetDayReview(DateTime(2026, 2, 1)));
      expect(review.conversationCount, 2);
      expect(review.actions.map((a) => a.id), unorderedEquals(['a', 'b']));
      expect(review.notes.map((n) => n.id), unorderedEquals(['legacy', 'distilled', 'quote']));
      expect((await w.send(LoadDay(DateTime.parse(after)))).todayNotes, hasLength(3));
      final occurred = await w.send(const GetNotePage(date: '2026-02-03', dimension: 'occurred'));
      expect(occurred.rows.single.occurred, '2026-02-03');
      expect(
        (await w.send(const GetNotePage(date: '2026-12-21', dimension: 'created'))).rows,
        hasLength(4),
      );
      for (final q in ['', '开篇🌱']) {
        final filtered = await w.send(
          GetNotePage(query: q, filter: NoteFilter.distilled, date: '2026-02-01'),
        );
        expect(filtered.rows.map((n) => n.id), unorderedEquals(['legacy', 'distilled']));
        expect(
          (await w.send(GetNotePage(query: q, filter: NoteFilter.personal))).rows.single.id,
          'personal',
        );
        expect(
          (await w.send(GetNotePage(query: q, filter: NoteFilter.quote))).rows.single.id,
          'quote',
        );
        expect(
          (await w.send(GetNotePage(query: q, filter: NoteFilter.local))).rows.single.id,
          'quote',
        );
        expect((await w.send(GetNotePage(query: q, excludeArchived: false))).rows, hasLength(5));
      }
      expect(await w.send(const FindLocal('开篇🌱')), hasLength(4));
      expect(await w.send(const FindLocal('开篇🌱', excludeArchived: false)), hasLength(5));
      await expectLater(w.send(const GetNotePage(date: '2026-02-30')), failed);
      await expectLater(w.send(const GetNotePage(dimension: 'unknown')), failed);
    },
  );

  test(
    'governance tier counts include the full eligible set independent of filter and page',
    () async {
      final w = await worker(
        seed: [
          object('memory', 'one', {'text': '1'}),
          object('memory', 'two', {'title': '线索', 'text': '2'}),
          object('memory', 'three', {'status': 'topic', 'text': '3'}),
          object('memory', 'four', {'tier': 'topic', 'text': '4', 'topic': '书'}),
          object('memory', 'five', {'status': 'archived', 'text': '5'}),
          object('memory', 'six', {'enabled': false, 'text': '6'}),
        ],
      );
      final result = await w.send(const LoadGovernance(tier: MemoryTier.topic, limit: 1));
      expect(result.memories.single.tier, MemoryTier.topic);
      expect(result.more, isTrue);
      expect(
        [result.coreCount, result.clueCount, result.topicCount, result.archivedCount],
        [1, 1, 2, 2],
      );
      expect((await w.send(const LoadGovernance(retired: true))).memories, hasLength(2));
    },
  );

  test(
    'overview preserves disjoint evidence clusters and never invents similarity edges',
    () async {
      PrismObject edge(
        String id,
        String from,
        String to, {
        String kind = 'related_to',
        String status = 'accepted',
        int? v = 1,
        bool missing = false,
        bool stale = false,
      }) => object('relation', id, {
        'kind': kind,
        'status': status,
        'from': from,
        'to': to,
        'stale': stale,
        'refs': [
          {'id': from, 'v': ?v},
          if (!missing) {'id': to, 'v': 1},
        ],
      });
      final items = [
        object('record', 'a', {'text': '相同文本'}),
        object('memory', 'b', {'text': '相同文本'}),
        object('question', 'q', {'text': '为什么'}),
        object('wiki', 'w', {'text': '答案'}),
        object('record', 'isolated', {'text': '相同文本'}),
        object('record', 'hidden', {'text': '不公开'}),
        object('record', 'archived', {'text': '旧资料', 'archived': true}),
        object('record', 'local', {'text': '仅本机'}, local: true),
        object('memory', 'disabled', {'enabled': false}),
        object('policy', 'policy', {
          'rules': [
            {'id': 'hidden', 'mode': 'denied'},
          ],
        }),
        object('conversation', 'chat', {}),
        object('message', 'msg', {'conversationId': 'chat'}),
        object('artifact', 'draft', {'kind': 'note_proposal', 'status': 'draft'}),
        edge('e1', 'a', 'b'),
        edge('e2', 'q', 'w'),
        edge('mismatch', 'a', 'q', v: 2),
        edge('absent', 'a', 'w', missing: true),
        edge('stale', 'isolated', 'b', stale: true),
        edge('missing-version', 'b', 'w', v: null),
        edge('rejected', 'b', 'q', status: 'rejected'),
        edge('revived', 'q', 'b'),
        edge('candidate', 'a', 'isolated', status: 'candidate'),
        edge('policy-block', 'a', 'hidden'),
        edge('wrong-type', 'a', 'msg'),
        edge('proposal', 'b', 'draft'),
      ];
      void check(GraphOverview graph) {
        expect(graph.edges.map((e) => e.id), unorderedEquals(['e1', 'e2']));
        expect(graph.nodes.map((o) => o.id), unorderedEquals(['a', 'b', 'q', 'w', 'isolated']));
        expect(graph.clusters.map((c) => c.length), unorderedEquals([2, 2, 1]));
      }

      check(GraphOverviewBuilder.build(items));
      expect(GraphOverviewBuilder.build(items, includeIsolated: false).nodes, hasLength(4));
      expect(GraphOverviewBuilder.build(items, limit: 2).edges, hasLength(1));
      final w = await worker(seed: items);
      check(await w.send(const LoadGraphOverview()));
      final notes = await w.send(const LoadGraphOverview(layers: {GraphLayer.notes}));
      expect(notes.edges, isEmpty);
      expect(notes.nodes.map((o) => o.id), unorderedEquals(['a', 'isolated']));
      expect((await w.send(const LoadGraph('a'))).center!.id, 'a');
    },
  );

  test(
    'legacy scan is read-only and triage preserves originals, attachments and versions',
    () async {
      const report = '# 背景\n观察主题。\n## 分析\n列出细节。\n## 建议\n总结。';
      final w = await worker(
        seed: [
          object('record', 'a', {
            'text': '🌱原文',
            'originalAuthor': 'assistant',
            'custom': 42,
            'photo': 'data:image/png;base64,AQID',
          }),
          object('record', 'b', {'text': '旧文章', 'source': 'Prism 草稿'}),
          object('record', 'c', {'text': '助手原文'}, author: 'bot'),
          object('record', 'd', {'text': '旧文章', 'source': 'AI summary'}, local: true),
          object('record', 'report', {'text': report}),
          object('record', 'personal', {
            'text': report,
            'origin': 'personal',
            'originalAuthor': 'bot',
          }),
          object('record', 'diary', {'text': '今天我走得很远。\n$report'}),
          object('record', 'old', {'text': '旧稿', 'archived': true, 'originalAuthor': 'bot'}),
          object('record', 'gone', {'text': report}, deleted: true),
        ],
      );
      final before = await w.send(const GetStatus());
      final scan = await w.send(const ScanLegacyNotes());
      expect(scan.highConfidence.map((item) => item.id), unorderedEquals(['a', 'b', 'c', 'd']));
      expect(scan.heuristic.single.id, 'report');
      expect(
        scan.highConfidence.every((item) => item.reason.isNotEmpty && item.preview.isNotEmpty),
        isTrue,
      );
      expect((await w.send(const GetStatus())).pending, before.pending);
      expect((await w.send(const GetHistory('a'))).single.v, 1);
      await expectLater(
        w.send(
          const ApplyNoteTriage([
            NoteTriageAction.softArchive('a', 1),
            NoteTriageAction.markDistilled('b', 0),
          ]),
        ),
        failed,
      );
      expect((await w.send(const GetObject('a')))!.v, 1);
      expect(
        await w.send(
          const ApplyNoteTriage([
            NoteTriageAction.softArchive('a', 1),
            NoteTriageAction.markDistilled('b', 1),
            NoteTriageAction.markPersonal('c', 1),
            NoteTriageAction.softArchive('d', 1),
          ]),
        ),
        4,
      );
      final list = await w.send(const ListArchivedNotes());
      expect(list.map((n) => n.id), unorderedEquals(['a', 'd', 'old']));
      expect(list.every((n) => n.archived), isTrue);
      expect((await w.send(const GetNotePage(query: '🌱原文'))).rows, isEmpty);
      final distilled = await w.send(const GetObject('b')) as RecordObject;
      expect(distilled.just, isTrue);
      expect(distilled.origin, RecordOrigin.aiSaved);
      expect((await w.send(const GetObject('c')) as RecordObject).origin, RecordOrigin.personal);
      await w.send(const ApplyNoteTriage([NoteTriageAction.restoreArchived('a', 2)]));
      final restored = await w.send(const GetObject('a')) as RecordObject;
      expect(restored.text, '🌱原文');
      expect(restored.data['custom'], 42);
      expect(restored.archived, isFalse);
      expect((await w.send(const ReadMedia('a', 3))).images.single, [1, 2, 3]);
      expect((await w.send(const GetHistory('a'))).map((e) => e.v), [3, 2, 1]);
      await w.close();
      final dao = open();
      try {
        final commands = dao.sql.select('SELECT payload_json FROM outbox_commands');
        expect(commands, hasLength(4));
        for (final command in commands) {
          final wire = jsonDecode(command['payload_json']! as String) as Json;
          expect(wire.containsKey('purge'), isFalse);
          expect(wire.list<Json>('changes').every((e) => e['deleted'] == false), isTrue);
        }
      } finally {
        dao.db.close();
      }
    },
  );
}
