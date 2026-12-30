import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/db/purge.dart';
import 'package:prism_client/data/network/api_client.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/network/sync_engine.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:test/test.dart';

import '../helpers/objects.dart';
import '../helpers/vault.dart';

final class _Transport implements SyncTransport {
  _Transport(this.answer);
  final FutureOr<SyncPage> Function(SyncRequest request) answer;
  final calls = <SyncRequest>[];
  @override
  Future<SyncPage> sync(SyncRequest request) async {
    calls.add(request);
    return answer(request);
  }
}

SyncRow _row(PrismObject o) => (key: 'rev/${o.id}/${o.v}', value: o.toJson());
SyncPage _ok(SyncRequest r) => SyncPage(
  cursor: r.cursor,
  receipt: r.command == null ? null : const {'status': 'committed'},
  purgeAfter: r.purgeAfter,
);

void main() {
  late TestVault vault;
  late ObjectDao dao;
  late LocalStore local;

  void open([Projection projection = Projection.desktop]) {
    dao = ObjectDao(EncryptedDb.open(vault.path, vault.copyKey()), projection);
    dao.initialize();
    local = LocalStore(dao, zone: 'UTC');
  }

  setUp(() {
    vault = TestVault();
    open();
  });
  tearDown(() {
    dao.db.close();
    vault.dispose();
  });

  test('incoming drafts and conflict resolution invalidate optimistic adoption markers', () async {
    final revised = object('artifact', 'plan', {'kind': 'plan', 'status': 'draft'}, v: 2);
    dao.write(() {
      dao.putHead(object('artifact', 'plan', {'kind': 'plan'}));
      dao.setMeta('adopted/plan', 2);
    });
    await SyncEngine(dao, _Transport((_) => SyncPage(cursor: 1, rows: [_row(revised)]))).sync();
    expect(dao.meta<int>('adopted/plan'), isNull);
    dao.write(() {
      dao.setMeta('adopted/plan', 2);
      dao.putConflict(revised.withData({'status': 'adopted'}), revised);
    });
    expect(local.resolve('plan', Resolution.acceptRemote, expectedRemote: 2)!.status, 'draft');
    expect(dao.meta<int>('adopted/plan'), isNull);
  });

  test('a mobile remote deletion keeps only a complete immediately preceding revision', () async {
    dao.db.close();
    open(Projection.android);
    dao.write(() {
      dao.putHead(object('record', 'exact', {'text': 'v1'}));
      dao.putHead(object('record', 'different', {'text': 'obsolete'}));
      dao.putHead(
        object(
          'record',
          'thin',
          {'text': 'incomplete'},
          other: {
            'deferred': {'images': 1, 'files': 0},
          },
        ),
      );
    });
    final transport = _Transport(
      (r) => SyncPage(
        cursor: 1,
        rows: [
          for (final id in ['exact', 'different', 'thin'])
            _row(object('record', id, {}, v: id == 'different' ? 4 : 2, deleted: true)),
        ],
      ),
    );
    await SyncEngine(dao, transport).sync();
    expect(dao.history('exact').single.text, 'v1');
    expect(dao.history('different'), isEmpty);
    expect(dao.history('thin'), isEmpty);
    final saved = local.restoreDeleted([(id: 'exact', type: 'record', expected: 2)]).single;
    expect(saved.v, 3);
    expect(saved.text, 'v1');
  });

  test('wire projections, origin validation, bad anchors and UTF-16 recall limits', () async {
    for (final origin in [
      'http://prism.invalid',
      'https://x:y@host',
      'https://host/other',
      'https://host?x=1',
      'https://host#x',
      'http://127.0.0.1:8080',
    ]) {
      expect(() => ApiClient.validateOrigin(origin), throwsFormatException, reason: origin);
    }
    expect(ApiClient.validateOrigin('https://prism.invalid/').origin, 'https://prism.invalid');
    expect(ApiClient.validateOrigin('http://127.0.0.1:8080', allowLoopback: true).port, 8080);
    final api = ApiClient('https://prism.invalid');
    try {
      await expectLater(api.recall('🌑' * 601), throwsArgumentError);
      await expectLater(api.recall('  '), throwsArgumentError);
    } finally {
      api.close();
    }
    expect(const SyncRequest(cursor: 0, purgeAfter: '', projection: Projection.desktop).toJson(), {
      'cursor': 0,
      'purgeAfter': '',
    });
    expect(
      const SyncRequest(cursor: 7, purgeAfter: 'prefix', projection: Projection.android).toJson(),
      {'cursor': 7, 'purgeAfter': 'prefix', 'projection': 'heads-v1', 'activity': 'work-recent-v1'},
    );
    expect(
      () => SyncPage.fromJson({
        'cursor': 2,
        'rows': [
          [
            'rev/o/2',
            {'id': 'o', 'v': 1},
          ],
        ],
        'more': false,
        'purges': <Json>[],
      }),
      throwsFormatException,
    );
  });

  test(
    'Android durable purge prefix and rebuild survive restart between pages before sending',
    () async {
      dao.db.close();
      open(Projection.android);
      dao.write(() {
        dao.setMeta('cursor', 91);
        dao.putHead(object('record', 'erased', {'text': 'erase'}));
        dao.putHead(object('record', 'old', {'text': 'old projection'}));
        dao.putDraft(DraftKeys.main, {'text': 'draft'});
      });
      local.save(const [
        Edit('record', {'text': 'local'}, local: true, id: 'private'),
      ]);
      local.save(const [
        Edit('record', {'text': 'send last'}, id: 'upload'),
      ]);
      final interrupted = _Transport((r) {
        if (r.purgeAfter == '') {
          return SyncPage(
            cursor: 91,
            more: true,
            purges: ['erased'],
            purgeAfter: 'a',
            morePurges: true,
          );
        }
        throw const ApiException(503);
      });
      await expectLater(SyncEngine(dao, interrupted).sync(), throwsA(isA<ApiException>()));
      expect(interrupted.calls.every((r) => r.command == null), isTrue);
      dao.db.close();
      open(Projection.android);
      expect(dao.purged('erased'), isTrue);
      expect(dao.head('old'), isNull);
      expect(dao.rebuilding, isTrue);
      expect(dao.cursor, 0);
      expect(dao.purgeAfter, 'a');
      expect(dao.pending, 1);
      final server = _Transport(
        (r) => switch (r.purgeAfter) {
          'a' => SyncPage(
            cursor: 0,
            more: true,
            morePurges: true,
            purges: ['two'],
            purgeAfter: 'b',
          ),
          'b' => SyncPage(
            cursor: 100,
            more: true,
            purgeAfter: 'c',
            rows: [
              _row(object('record', 'old', {'text': 'new projection'})),
            ],
          ),
          'c' when r.command == null => SyncPage(cursor: 101, purgeAfter: 'c'),
          _ => _ok(r),
        },
      );
      await SyncEngine(dao, server).sync();
      expect(server.calls.map((r) => r.command != null), [false, false, false, true]);
      expect(server.calls.map((r) => r.cursor), [0, 0, 100, 101]);
      expect(dao.head('old')!.text, 'new projection');
      expect(dao.head('private')!.text, 'local');
      expect(dao.draft(DraftKeys.main)!['text'], 'draft');
      expect(dao.pending, 0);
      expect(dao.rebuilding, isFalse);
    },
  );

  test(
    'transaction rollback restores tombstone, FTS, outbox and cursors together on malformed page',
    () async {
      local.save(const [
        Edit('record', {'text': 'uncommitted'}, id: 'x'),
      ]);
      dao.setMeta('purge_after', 'old');
      final api = _Transport(
        (r) => SyncPage(
          cursor: 3,
          purges: ['x'],
          purgeAfter: 'new',
          rows: [(key: 'unknown', value: const {})],
        ),
      );
      await expectLater(SyncEngine(dao, api).sync(), throwsFormatException);
      expect(dao.purgeAfter, 'old');
      expect(dao.cursor, 0);
      expect(dao.purged('x'), isFalse);
      expect(dao.pending, 1);
      expect(DaoSearch(dao.sql).find('committed').single.id, 'x');
    },
  );

  test(
    'replayed legacy markers reset progress, purge takes precedence over stale rows and outbox',
    () async {
      local.save(const [
        Edit('record', {'text': 'lost offline edits'}, id: 'x'),
      ]);
      dao.setMeta('purge_after', 'prefix');
      final api = _Transport(
        (r) => SyncPage(
          cursor: 8,
          purges: ['x'],
          rows: [
            _row(object('record', 'x', {'text': 'old'})),
          ],
        ),
      );
      await SyncEngine(dao, api).sync();
      expect(api.calls, hasLength(1));
      expect(dao.head('x'), isNull);
      expect(dao.history('x'), isEmpty);
      expect(dao.pending, 0);
      expect(dao.purgeAfter, '');
      expect(
        () => local.save(const [
          Edit('record', {'text': 'reuse'}, id: 'x'),
        ]),
        throwsStateError,
      );
    },
  );

  test(
    'lost receipt retries the identical operation after a read, shadow wins without a duplicate revision',
    () async {
      local.save(const [
        Edit('record', {'text': 'saved'}, id: 'n'),
      ], opId: 'stable');
      var sent = false;
      final api = _Transport((r) {
        if (r.command != null && !sent) {
          sent = true;
          throw const SocketException('lost response');
        }
        if (r.command == null && sent) {
          return SyncPage(
            cursor: 2,
            rows: [
              _row(object('record', 'n', {'text': 'saved', 'server': true})),
            ],
          );
        }
        return _ok(r);
      });
      await SyncEngine(dao, api).sync();
      expect(api.calls.map((r) => r.command != null), [false, true, false, true]);
      expect(jsonEncode(api.calls[1].command), jsonEncode(api.calls.last.command));
      expect(dao.head('n')!.data['server'], isTrue);
      expect(dao.history('n'), hasLength(1));
      expect(dao.pending, 0);
    },
  );

  for (final resolution in Resolution.values) {
    test(
      'concurrent fork retains the newest offline branch and resolves once with ${resolution.name}',
      () async {
        final initial = object('record', 'note', {
          'text': 'initial',
          'extension': {'mine': 1},
        });
        dao.write(() {
          dao.putHead(initial);
          dao.putHistory(initial);
        });
        local.save(const [
          Edit('record', {'text': 'first'}, id: 'note', expected: 1),
        ]);
        local.save(const [
          Edit('record', {'text': 'last'}, id: 'note', expected: 2),
        ]);
        final remote = object('record', 'note', {
          'text': 'remote',
          'extension': {'theirs': 2},
        }, v: 2);
        final api = _Transport(
          (r) => r.command == null
              ? SyncPage(cursor: 3, rows: [_row(remote)])
              : SyncPage(cursor: 4, reason: 'changed', conflict: [(id: 'note', remote: remote)]),
        );
        await SyncEngine(dao, api).sync();
        expect(dao.pending, 0);
        expect(dao.conflict('note')!.local.text, 'last');
        expect(dao.conflict('note')!.remote!.text, 'remote');
        expect(dao.head('note')!.text, 'remote');
        expect(
          () => local.resolve('note', resolution, expectedRemote: 1),
          throwsA(isA<StaleRevision>()),
        );
        final result = local.resolve(
          'note',
          resolution,
          expectedRemote: 2,
          merged: {'text': 'merged'},
        )!;
        expect(dao.hasConflict('note'), isFalse);
        expect(result.text, switch (resolution) {
          Resolution.keepLocal => 'last',
          Resolution.acceptRemote => 'remote',
          Resolution.mergeEdit => 'merged',
        });
        if (resolution == Resolution.acceptRemote) {
          expect(dao.pending, 0);
        } else {
          expect(result.data['extension'], {'mine': 1, 'theirs': 2});
          expect(dao.nextCommand()!.list<Json>('changes').single['expected'], 2);
          expect(result.v, 3);
        }
        expect(() => local.resolve('note', resolution), throwsA(isA<StaleRevision>()));
      },
    );
  }

  test(
    'edit_record_text rejection and retry never downgrade to a replacement, including a changed projection',
    () async {
      final note = object(
        'record',
        'thin',
        {'text': 'server', 'custom': true},
        other: {
          'deferred': {'images': 1, 'files': 1},
        },
      );
      dao.putHead(note);
      expect(
        () => local.save(const [
          Edit('record', {'title': 'overwrite'}, id: 'thin', expected: 1),
        ]),
        throwsStateError,
      );
      local.save(const [
        Edit('record', {'text': 'mine', 'just': true}, id: 'thin', expected: 1),
      ]);
      final api = _Transport(
        (r) => r.command == null
            ? _ok(r)
            : SyncPage(cursor: 0, conflict: [(id: 'thin', remote: note)], reason: 'not supported'),
      );
      await SyncEngine(dao, api).sync();
      final change = api.calls.last.command!.list<Json>('changes').single;
      expect(change['type'], 'edit_record_text');
      expect(change['data'], {'text': 'mine', 'just': true});
      expect(change['expected'], 1);
      expect(dao.head('thin')!.text, 'server');
      expect(dao.conflict('thin')!.local.text, 'mine');
      expect(dao.pending, 0);
      final full = object('record', 'thin', {
        'text': 'server',
        'photo': 'data:image/png;base64,SGVsbG8=',
      });
      dao.putHead(full);
      local.resolve('thin', Resolution.keepLocal);
      expect(dao.nextCommand()!.list<Json>('changes').single['type'], 'edit_record_text');
      await SyncEngine(dao, api).sync();
      expect(api.calls.where((r) => r.command != null), hasLength(2));
      expect(dao.pending, 0);
    },
  );

  test(
    'outbound privacy checks block imported private objects, nested drafts, refs and just prompts',
    () async {
      local.save(const [
        Edit('record', {'text': 'sensitive'}, id: 'local', local: true),
      ]);
      dao.putHead(object('record', 'just', {'text': 'owner', 'just': true}));
      for (final fields in [
        {'local': true},
        {
          'draft': {'text': 'draft'},
        },
        {
          'refs': [
            {'id': 'local', 'v': 1},
          ],
        },
        {
          'refs': [
            {'id': 'just', 'v': 1},
          ],
        },
      ]) {
        expect(
          () => local.save([
            Edit('message', {
              'role': 'user',
              'conversationId': 'prism:main',
              'text': 'inspect',
              ...fields,
            }),
          ]),
          throwsStateError,
        );
      }
      dao.enqueue({
        'id': 'imported',
        'changes': [
          {
            'type': 'record',
            'id': 'local',
            'operationId': 'x',
            'data': {'text': 'must not leave'},
            'expected': 0,
          },
        ],
      });
      final api = _Transport(_ok);
      await expectLater(SyncEngine(dao, api).sync(), throwsStateError);
      expect(api.calls.single.command, isNull);
      expect(dao.pending, 1);
    },
  );

  test(
    'work controls bind the exact expected revision, prevent duplicates and recover stale answers',
    () async {
      dao.putHead(
        object('work', 'w', {
          'question': 'question',
          'status': 'waiting',
          'conversationId': 'prism:main',
        }, v: 3),
      );
      dao.putDraft('work:w:v3:reply', {'text': 'my reply'});
      expect(
        () => local.control('w', 2, WorkAction.reply, text: 'old'),
        throwsA(isA<StaleRevision>()),
      );
      local.control('w', 3, WorkAction.reply, text: 'my reply');
      expect(() => local.control('w', 3, WorkAction.reply, text: 'again'), throwsStateError);
      final c = dao.nextCommand()!.list<Json>('changes').single;
      expect(c.mapAt('data')!['expected'], 3);
      expect(dao.draft('work:w:v3:reply'), isNull);
      final api = _Transport(
        (r) => r.command == null
            ? _ok(r)
            : SyncPage(
                cursor: 0,
                conflict: [(id: c['id']! as String, remote: null)],
                reason: 'changed',
              ),
      );
      await SyncEngine(dao, api).sync();
      expect(dao.draft('work-recovery:w')!['text'], 'my reply');
      expect(dao.draft('work:w:v4:reply'), isNull);
      expect(dao.pending, 0);
    },
  );

  test('policy conflict blocks pending uploads, resolving it reopens the queue', () async {
    local.save(const [
      Edit('record', {'text': 'private until resolved'}, id: 'n'),
    ]);
    local.save(const [
      Edit('policy', {'background': false}),
    ]);
    final api = _Transport(
      (r) => r.command == null
          ? _ok(r)
          : SyncPage(
              cursor: 3,
              conflict: [
                (id: 'policy', remote: object('policy', 'policy', {'background': true})),
              ],
            ),
    );
    await SyncEngine(dao, api).sync();
    expect(api.calls.last.command!.list<Json>('changes').single['type'], 'policy');
    expect(dao.pending, 1);
    expect(dao.nextCommand(), isNull);
    local.resolve('policy', Resolution.acceptRemote);
    expect(dao.nextCommand()!.list<Json>('changes').single['id'], 'n');
  });

  test(
    'simultaneous changed notices coalesce, and an old pairing cannot commit a late response',
    () async {
      final first = Completer<SyncPage>();
      final api = _Transport((r) => first.isCompleted ? _ok(r) : first.future);
      final engine = SyncEngine(dao, api);
      final jobs = [for (var i = 0; i < 10; i++) engine.sync()];
      first.complete(SyncPage(cursor: 4));
      await Future.wait(jobs);
      expect(api.calls, hasLength(2));
      final late = Completer<SyncPage>();
      final old = SyncEngine(dao, _Transport((_) => late.future));
      final prior = old.sync();
      old.stop();
      late.complete(SyncPage(cursor: 8, purges: ['now-invalid']));
      await prior;
      expect(dao.cursor, 4);
      expect(dao.purged('now-invalid'), isFalse);
    },
  );

  test('purge removes derived revisions and attachments, keeps independent manual edits', () {
    final note = object('record', 's', {
      'text': 'secret',
      'photo': 'data:image/png;base64,SGVsbG8=',
    });
    final derived = object('wiki', 'wiki', {
      'text': 'copied',
      'refs': [note.ref.toJson()],
    }, author: 'bot');
    final manual = object('action', 'a', {
      'title': 'changed',
      'manual': true,
      'sourceClause': 's:1:0:6',
      'sourceId': 's',
    });
    dao.write(() {
      for (final item in [note, derived, manual]) {
        dao.putHead(item);
        dao.putHistory(item);
      }
    });
    Purge(dao).erase('s');
    expect(dao.history('s'), isEmpty);
    expect(dao.history('wiki'), isEmpty);
    expect(dao.head('a')!.data, {'title': 'changed', 'manual': true});
    expect(dao.db.media.directory.listSync(), isEmpty);
    expect(dao.nextCommand()!['purge'], 's');
  });
}
