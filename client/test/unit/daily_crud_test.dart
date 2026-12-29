import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/purge.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/objects.dart';
import '../helpers/vault.dart';

const _image = 'data:image/png;base64,AQID';
const _file = {'name': 'page.txt', 'url': 'data:text/plain;base64,BAUG'};

void main() {
  late TestVault vault;
  setUp(() {
    vault = TestVault();
    addTearDown(vault.dispose);
  });
  ObjectDao open(Projection projection) =>
      ObjectDao(EncryptedDb.open(vault.path, vault.copyKey()), projection)..initialize();

  Future<DataWorker> start({
    Projection projection = Projection.desktop,
    List<PrismObject> seed = const [],
    void Function(ObjectDao dao)? prepare,
  }) async {
    final dao = open(projection);
    try {
      dao.write(() {
        for (final o in seed) {
          dao.putHead(o);
          dao.putHistory(o);
        }
        prepare?.call(dao);
      });
    } finally {
      dao.db.close();
    }
    final worker = await DataWorker.open(
      path: vault.path,
      key: vault.copyKey(),
      projection: projection,
    );
    addTearDown(worker.close);
    return worker;
  }

  final failure = throwsA(isA<WorkerFailure>());
  test(
    'pinning a legacy note keeps its original date and single erase checks the tombstone',
    () async {
      final w = await start(
        seed: [
          object('record', 'legacy', {'text': 'time capsule'}),
        ],
      );
      await w.send(const UpdateRecordMeta('legacy', 1, pinned: true));
      expect((await w.send(const GetNotePage())).rows.single.date, sampleTime);
      await w.send(const SoftDeleteObjects([(id: 'legacy', type: 'record', expected: 2)]));
      await expectLater(w.send(const Erase('legacy', expected: 2)), failure);
      expect((await w.send(const ListDeletedNotes())).single.v, 3);
      await w.send(const Erase('legacy', expected: 3));
      expect(await w.send(const ListDeletedNotes()), isEmpty);
      await expectLater(w.send(const RestoreDeletedObject('legacy')), failure);
    },
  );

  test('Memory and linked papers retain locks, references and media across guarded Undo', () async {
    final w = await start(
      projection: Projection.android,
      seed: [
        object('record', 'source', {'text': 'original'}),
        object('memory', 'legacy', {'text': 'unlocked'}, author: 'bot'),
        object('memory', 'locked', {'text': 'principle', 'ownerLocked': true}),
        object(
          'wiki',
          'page',
          {'text': 'summary'},
          other: {
            'refs': [
              {'id': 'source', 'v': 1},
            ],
          },
        ),
        object(
          'artifact',
          'doc',
          {'text': 'illustration'},
          other: {
            'deferred': {'images': 1, 'files': 0},
          },
        ),
      ],
      prepare: (dao) => dao.db.media.remember('doc', 1, {'id': 'doc', 'v': 1, 'photo': _image}),
    );
    const targets = [
      (id: 'legacy', type: 'memory', expected: 1),
      (id: 'locked', type: 'memory', expected: 1),
      (id: 'page', type: 'wiki', expected: 1),
      (id: 'doc', type: 'artifact', expected: 1),
    ];
    final deleted = await w.send(const SoftDeleteObjects(targets));
    expect(deleted.count, targets.length);
    expect(await w.send(const ListDeletedNotes()), isEmpty);
    for (final target in targets) {
      expect(await w.send(GetObject(target.id)), isNull);
    }
    final restored = await w.send(RestoreDeletedObjects(deleted.undo));
    expect(restored.map((o) => o.v), everyElement(3));
    expect(restored[0].data['ownerLocked'], isFalse);
    expect(restored[1].data['ownerLocked'], isTrue);
    expect(restored[2].refs.single.toJson(), {'id': 'source', 'v': 1});
    expect((await w.send(const ReadMedia('doc', 3))).images.single, [1, 2, 3]);
    await expectLater(w.send(const SoftDeleteObjects(targets)), failure);
    await w.send(const SoftDeleteObjects([(id: 'legacy', type: 'memory', expected: 3)]));
    await expectLater(w.send(RestoreDeletedObjects([deleted.undo.first])), failure);
    expect(await w.send(const GetObject('legacy')), isNull);
  });

  test('Android rebuild keeps erasure dependencies for the recoverable revision only', () async {
    final w = await start(
      projection: Projection.android,
      seed: [
        object('conversation', 'origin', {'title': 'source'}),
        object('record', 'saved', {'text': 'saved', 'sourceConversationId': 'origin'}, v: 2),
      ],
    );
    await w.send(const SoftDeleteObjects([(id: 'saved', type: 'record', expected: 2)]));
    await w.close();
    final dao = open(Projection.android);
    try {
      dao.write(() {
        dao.putHistory(object('record', 'saved', {'text': 'older'}), recovery: true);
        dao.clearRemote();
        expect(dao.history('saved').single.v, 2);
        Purge(dao).install(['origin']);
      });
      final backup = dao.meta<Json>('trash_backup/saved')!;
      expect(backup.mapAt('envelope')!.mapAt('data')!.containsKey('sourceConversationId'), isFalse);
      expect(dao.revision('saved', 2)!.references(), isEmpty);
    } finally {
      dao.db.close();
    }
  });

  test('a selection over 128 items stays atomic and respects the wire batch limit', () async {
    final w = await start(
      seed: [
        for (var i = 0; i < 130; i++) object('record', 'doc-$i', {'text': 'entry $i'}),
      ],
    );
    final targets = [for (var i = 0; i < 130; i++) (id: 'doc-$i', type: 'record', expected: 1)];
    await expectLater(w.send(SoftDeleteObjects([...targets, targets.last])), failure);
    expect((await w.send(const GetNotePage())).total, 130);
    expect((await w.send(const GetStatus())).pending, 0);
    expect(await w.send(const ListDeletedNotes()), isEmpty);
    final deleted = await w.send(SoftDeleteObjects(targets));
    expect(deleted.count, 130);
    expect((await w.send(const GetStatus())).pending, 2);
    expect(await w.send(const ListDeletedNotes()), hasLength(100));
    expect(await w.send(const ListDeletedNotes(offset: 100)), hasLength(30));
    expect(await w.send(const EmptyTrash()), 130);
    expect(await w.send(const ListDeletedNotes()), isEmpty);
    await w.close();
    final dao = open(Projection.desktop);
    try {
      expect(dao.sql.select("SELECT 1 FROM sync_meta WHERE k GLOB 'trash_backup/*'"), isEmpty);
      expect(dao.pending, 130);
    } finally {
      dao.db.close();
    }
  });

  test('Android never substitutes an old pre-image for a different deletion', () async {
    final older = object('record', 'doc', {'text': 'obsolete'});
    final w = await start(
      projection: Projection.android,
      seed: [object('record', 'doc', {}, v: 5, deleted: true)],
      prepare: (dao) {
        dao.putHistory(older, recovery: true);
        dao.setMeta('trash_backup/doc', {'envelope': older.toJson(), 'deletedAt': sampleTime});
      },
    );
    final item = (await w.send(const ListDeletedNotes())).single;
    expect(item.canRestore, isFalse);
    expect(item.snippet, isEmpty);
    await expectLater(w.send(const RestoreDeletedObject('doc')), failure);
    expect(await w.send(const GetObject('doc')), isNull);
  });

  test('offline Android text and privacy edits never replace unloaded media', () async {
    final w = await start(
      projection: Projection.android,
      seed: [
        object(
          'record',
          'thin',
          {'text': 'before'},
          other: {
            'deferred': {'images': 2, 'files': 1},
          },
        ),
      ],
    );
    final edited = await w.send(const UpdateRecordMeta('thin', 1, text: 'after', just: true));
    expect(edited.deferred!.images, 2);
    expect(edited.deferred!.files, 1);
    expect(edited.just, isTrue);
    await w.close();
    final dao = open(Projection.android);
    try {
      final command = dao.nextCommand()!.list<Json>('changes').single;
      expect(command['type'], 'edit_record_text');
      expect(command['data'], {'text': 'after', 'just': true});
    } finally {
      dao.db.close();
    }
  });

  for (final projection in Projection.values) {
    test(
      '$projection encrypted trash survives restart and undo restores only this deletion',
      () async {
        final worker = await start(
          projection: projection,
          seed: [
            object('record', 'source', {'text': 'source'}),
            for (final local in [false, true])
              object(
                'record',
                local ? 'private' : 'synced',
                {
                  'text': 'recovery-body-$local\nsecond\nthird',
                  'title': 'title-$local',
                  'custom': 42,
                  'photo': _image,
                  'files': [_file],
                },
                local: local,
                other: {
                  'refs': [
                    {'id': 'source', 'v': 1},
                  ],
                },
              ),
          ],
        );
        const targets = [
          (id: 'private', type: 'record', expected: 1),
          (id: 'synced', type: 'record', expected: 1),
        ];
        final removed = await worker.send(const SoftDeleteObjects(targets));
        expect(removed.count, 2);
        expect(removed.undo.map((t) => t.expected), [2, 2]);
        expect(await worker.send(const GetObject('private')), isNull);
        expect((await worker.send(const GetNotePage(query: 'recovery-body'))).rows, isEmpty);
        final trash = await worker.send(const ListDeletedNotes());
        expect(trash, hasLength(2));
        for (final item in trash) {
          expect(item.v, 2);
          expect(item.canRestore, isTrue);
          expect(item.title, 'title-${item.local}');
          expect(item.snippet, 'recovery-body-${item.local}\nsecond');
          expect(DateTime.tryParse(item.deletedAt), isNotNull);
        }
        await worker.close();
        expect(latin1.decode(File(vault.path).readAsBytesSync()), isNot(contains('recovery-body')));
        final dao = open(projection);
        try {
          for (final target in targets) {
            final backup = dao.meta<Json>('trash_backup/${target.id}')!;
            expect(backup.mapAt('envelope')!.mapAt('data')!['photo'], _image);
            expect(dao.revision(target.id, 1, media: true)!.data['photo'], _image);
            expect(dao.head(target.id)!.data, isEmpty);
          }
          expect(dao.pending, 1);
          final command = dao.nextCommand()!;
          final change = command.list<Json>('changes').single;
          expect(change['deleted'], isTrue);
          expect(change['data'], isEmpty);
          expect(change['id'], 'synced');
          expect(jsonEncode(command), isNot(contains('private')));
          expect(jsonEncode(command), isNot(contains('recovery-body')));
        } finally {
          dao.db.close();
        }
        final reopened = await start(projection: projection);
        final restored = await reopened.send(RestoreDeletedObjects(removed.undo));
        expect(restored.map((o) => o.local), [true, false]);
        for (final note in restored) {
          expect(note.v, 3);
          expect(note.refs.single.id, 'source');
          expect(note.data['custom'], 42);
          expect(note.text, contains('recovery-body-${note.local}'));
          final media = await reopened.send(ReadMedia(note.id, note.v));
          expect(media.images.single, [1, 2, 3]);
          expect(media.files.single.bytes, [4, 5, 6]);
        }
        expect(await reopened.send(const ListDeletedNotes()), isEmpty);
        expect((await reopened.send(const GetStatus())).pending, 2);
        await reopened.send(
          const SoftDeleteObjects([(id: 'private', type: 'record', expected: 3)]),
        );
        await expectLater(reopened.send(RestoreDeletedObjects(removed.undo)), failure);
        expect((await reopened.send(const ListDeletedNotes())).single.v, 4);
        final single = await reopened.send(const RestoreDeletedObject('private', expected: 4));
        expect(single.v, 5);
        await reopened.close();
        final after = open(projection);
        try {
          for (final id in ['private', 'synced']) {
            expect(after.meta<Json>('trash_backup/$id'), isNull);
          }
        } finally {
          after.db.close();
        }
      },
    );

    test('$projection empty trash purges all pages and never sends a private ID', () async {
      final worker = await start(
        projection: projection,
        seed: [
          object('record', 'still-here', {'text': 'active'}),
          object('record', 'mine', {'text': 'saved'}, local: true),
          object('record', 'shared', {'text': 'shared'}),
          object('record', 'redacted', {}, other: {'redacted': true}),
        ],
      );
      await worker.send(
        const SoftDeleteObjects([
          (id: 'mine', type: 'record', expected: 1),
          (id: 'shared', type: 'record', expected: 1),
        ]),
      );
      expect(await worker.send(const ListDeletedNotes(limit: 1)), hasLength(1));
      expect(await worker.send(const EmptyTrash()), 2);
      expect(await worker.send(const EmptyTrash()), 0);
      expect(await worker.send(const ListDeletedNotes()), isEmpty);
      expect((await worker.send(const GetObject('still-here')))!.text, 'active');
      await expectLater(worker.send(const RestoreDeletedObject('shared')), failure);
      await worker.close();
      final dao = open(projection);
      try {
        for (final id in ['mine', 'shared']) {
          expect(dao.purged(id), isTrue);
          expect(dao.history(id), isEmpty);
          expect(dao.meta<Json>('trash_backup/$id'), isNull);
        }
        expect(dao.pending, 1);
        expect(dao.nextCommand()!['purge'], 'shared');
        expect(dao.purged('redacted'), isFalse);
      } finally {
        dao.db.close();
      }
    });
  }

  test(
    'a remote tombstone falls back to history and permanent erasure detaches trash provenance',
    () async {
      final worker = await start(
        seed: [
          object('conversation', 'chat', {'title': 'original'}),
          object('record', 'remote', {'text': 'hello', 'photo': _image}),
          object('record', 'remote', {}, v: 2, deleted: true),
          object('record', 'missing', {}, v: 1, deleted: true),
          object('record', 'saved', {'text': 'saved', 'sourceConversationId': 'chat'}),
        ],
      );
      final trash = await worker.send(const ListDeletedNotes());
      expect(trash.firstWhere((r) => r.id == 'remote').canRestore, isTrue);
      expect(trash.firstWhere((r) => r.id == 'missing').canRestore, isFalse);
      await expectLater(worker.send(const RestoreDeletedObject('missing')), failure);
      expect((await worker.send(const RestoreDeletedObject('remote'))).text, 'hello');
      expect((await worker.send(const ReadMedia('remote', 3))).images.single, [1, 2, 3]);
      await worker.send(const SoftDeleteObjects([(id: 'saved', type: 'record', expected: 1)]));
      await worker.send(const Erase('chat'));
      final restored = await worker.send(const RestoreDeletedObject('saved'));
      expect(restored.data.containsKey('sourceConversationId'), isFalse);
      await worker.send(const SoftDeleteObjects([(id: 'saved', type: 'record', expected: 3)]));
      await worker.close();
      final dao = open(Projection.desktop);
      try {
        dao.write(() => Purge(dao).install(['saved']));
        expect(dao.meta<Json>('trash_backup/saved'), isNull);
      } finally {
        dao.db.close();
      }
    },
  );

  test(
    'stale multi-delete rolls back snapshots and action delete cancels only this device',
    () async {
      final worker = await start(
        seed: [
          object('action', 'meeting', {'title': 'appointment'}),
          object('record', 'page', {'text': 'page'}),
        ],
        prepare: (dao) {
          for (final id in ['mine', 'other', 'delivered']) {
            dao.putHead(
              object('reminder', id, {
                'targetId': 'meeting',
                'at': sampleTime,
                'status': id == 'delivered' ? 'delivered' : 'pending',
                'deviceId': id == 'other' ? 'remote' : dao.deviceId,
              }),
            );
          }
        },
      );
      await expectLater(
        worker.send(
          const SoftDeleteObjects([
            (id: 'meeting', type: 'action', expected: 1),
            (id: 'page', type: 'action', expected: 4),
          ]),
        ),
        failure,
      );
      expect((await worker.send(const GetObject('meeting')))!.v, 1);
      expect((await worker.send(const GetStatus())).pending, 0);
      await worker.close();
      final dao = open(Projection.desktop);
      try {
        expect(dao.meta<Json>('trash_backup/meeting'), isNull);
      } finally {
        dao.db.close();
      }
      final w = await start();
      final deleted = await w.send(
        const SoftDeleteObjects([(id: 'meeting', type: 'action', expected: 1)]),
      );
      expect((await w.send(const GetObject('mine')))!.status, 'cancelled');
      expect((await w.send(const GetObject('other')))!.status, 'pending');
      expect((await w.send(const GetObject('delivered')))!.status, 'delivered');
      expect((await w.send(const GetStatus())).pending, 1);
      final restored = (await w.send(RestoreDeletedObjects(deleted.undo))).single;
      expect(restored.title, 'appointment');
      expect((await w.send(const GetObject('mine')))!.status, 'pending');
      expect((await w.send(const GetStatus())).pending, 2);
    },
  );

  test('pinning, filtering, text search, sort and timeline previews share a projection', () async {
    final w = await start(
      seed: [
        for (final day in [1, 2, 3])
          object(
            'record',
            'n$day',
            {
              'text': '  first   line 🌱\n \n second line\nthird',
              'expressed': '2026-01-0${day}T00:00:00Z',
            },
            other: {'updated': '2026-01-0${4 - day}T00:00:00Z'},
          ),
      ],
    );
    final saved = await w.send(const UpdateRecordMeta('n1', 1, pinned: true, widget: true));
    expect(saved.pinned && saved.widget, isTrue);
    for (final q in ['', 'first']) {
      final rows = (await w.send(GetNotePage(query: q))).rows;
      expect(rows.map((n) => n.id), ['n1', 'n3', 'n2']);
      expect(rows.first.pinned && rows.first.widget, isTrue);
      expect(rows.last.pinned || rows.last.widget, isFalse);
      if (q.isEmpty) expect(rows.first.snippet, 'first line 🌱\nsecond line');
      final pinned = await w.send(GetNotePage(filter: NoteFilter.pinned, query: q));
      expect(pinned.rows.single.id, 'n1');
      final oldest = await w.send(
        GetNotePage(sort: NoteSort.oldest, query: q, offset: 1, limit: 1),
      );
      expect(oldest.rows.single.id, 'n2');
      expect(oldest.more, isTrue);
      final updated = await w.send(GetNotePage(sort: NoteSort.updated, query: q));
      expect(updated.rows.map((n) => n.id), ['n1', 'n2', 'n3']);
    }
    expect(NoteFilter.allValues, contains(NoteFilter.pinned));
    expect(
      (await w.send(const GetNotePage(dimension: NoteDimension.occurred))).rows.first.id,
      'n3',
    );
    await w.send(const UpdateRecordMeta('n1', 2, archived: true));
    expect((await w.send(const GetNotePage(filter: NoteFilter.pinned))).rows, isEmpty);
    expect((await w.send(const ListArchivedNotes())).single.pinned, isTrue);
  });

  test('full edit and revision restore preserve the exact old record and attachments', () async {
    final original = object('record', 'n', {
      'title': 'title',
      'text': 'v1',
      'extra': {'value': 42},
      'photo': _image,
      'photos': ['data:image/png;base64,BwgJ'],
      'files': [_file],
    });
    final w = await start(seed: [original]);
    final edited = await w.send(
      const UpdateRecordMeta(
        'n',
        1,
        title: 'new',
        text: 'v2',
        just: true,
        source: 'attribution',
        quote: 'quote',
        occurred: '2026-02-01',
        expressed: sampleTime,
        removeAttachment: 0,
      ),
    );
    expect(edited.title, 'new');
    expect(edited.just, isTrue);
    expect(edited.occurred, '2026-02-01');
    expect(edited.data['extra'], original.data['extra']);
    final media = await w.send(const ReadMedia('n', 2));
    expect(media.images.single, [7, 8, 9]);
    expect(media.files.single.bytes, [4, 5, 6]);
    await expectLater(w.send(const UpdateRecordMeta('n', 2, removeAttachment: 2)), failure);
    await expectLater(w.send(const UpdateRecordMeta('n', 2, expressed: 'not a date')), failure);
    await expectLater(w.send(const UpdateRecordMeta('n', 2, occurred: '2026-02-31')), failure);
    await expectLater(
      w.send(
        const UpdateRecordMeta('n', 2, occurred: {'start': '2026-03-01', 'end': '2026-02-28'}),
      ),
      failure,
    );
    await expectLater(w.send(const RestoreNoteRevision('n', 1, 1)), failure);
    await w.send(
      const UpdateRecordMeta('n', 2, clearOccurred: true, source: '', quote: '', pinned: true),
    );
    final restored = await w.send(const RestoreNoteRevision('n', 1, 3));
    expect(restored.v, 4);
    expect(restored.data.keys, unorderedEquals(original.data.keys));
    expect(restored.text, 'v1');
    expect(restored.pinned, isFalse);
    expect((await w.send(const ReadMedia('n', 4))).images, [
      [1, 2, 3],
      [7, 8, 9],
    ]);
  });

  test('Android validates deferred counts, pinning and trash without losing bytes', () async {
    const deferred = {
      'deferred': {'images': 1, 'files': 1},
    };
    final w = await start(
      projection: Projection.android,
      seed: [
        for (final id in ['meta', 'trash', 'partial'])
          object('record', id, {'text': 'hello'}, other: deferred),
      ],
      prepare: (dao) {
        for (final id in ['meta', 'trash', 'partial']) {
          dao.db.media.remember(id, 1, {
            'id': id,
            'v': 1,
            'photo': _image,
            if (id != 'partial') 'files': [_file],
          });
        }
      },
    );
    final changed = await w.send(
      const UpdateRecordMeta('meta', 1, pinned: true, widget: true, archived: true),
    );
    expect(changed.archived && changed.pinned && changed.widget, isTrue);
    expect(changed.deferred, isNull);
    final media = await w.send(const ReadMedia('meta', 2));
    expect(media.images.single, [1, 2, 3]);
    expect(media.files.single.bytes, [4, 5, 6]);
    await w.send(const SoftDeleteObjects([(id: 'trash', type: 'record', expected: 1)]));
    await w.send(const RestoreDeletedObject('trash'));
    expect((await w.send(const ReadMedia('trash', 3))).files.single.bytes, [4, 5, 6]);
    await expectLater(w.send(const UpdateRecordMeta('partial', 1, widget: true)), failure);
    await expectLater(
      w.send(const SoftDeleteObjects([(id: 'partial', type: 'record', expected: 1)])),
      failure,
    );
    expect((await w.send(const GetObject('partial')))!.deferred!.files, 1);
  });

  test('draft attachment removal respects mixed picker order and header-only saves', () async {
    final w = await start();
    await w.send(
      AppendDraftMedia(DraftKeys.main, [
        (name: 'a.txt', bytes: Uint8List.fromList([1])),
        (name: 'b.png', bytes: Uint8List.fromList([2])),
        (name: 'c.png', bytes: Uint8List.fromList([3])),
        (name: 'd.txt', bytes: Uint8List.fromList([4])),
      ]),
    );
    await w.close();
    final reopened = await start();
    final draft = CaptureController(DraftKeys.main, Library(reopened), const FileAccess());
    addTearDown(draft.dispose);
    draft.update({'text': 'header'});
    await draft.removeAttachment(1);
    expect(draft.fields['mediaNames'], ['a.txt', 'c.png', 'd.txt']);
    expect(draft.fields.list<Object?>('photos'), [null]);
    await draft.removeAttachment(0);
    await expectLater(draft.removeAttachment(4), failure);
    final note = (await draft.submit(send: false))!;
    expect(note.text, 'header');
    final media = await reopened.send(ReadMedia(note.id, note.v));
    expect(media.images.single, [3]);
    expect(media.files.single.bytes, [4]);
  });

  for (final topic in [false, true]) {
    test('topic=$topic rename, membership removal, deletion and restore check versions', () async {
      final w = await start(
        seed: [
          object('record', 'note', {'text': 'member'}),
        ],
      );
      final id = await w.send(CreateCollection('group', 'dawn', topic: topic));
      await w.send(AddCollectionMember(SourceRef(id, v: 1), const SourceRef('note', v: 1)));
      await expectLater(w.send(RenameCollection(id, 1, title: 'stale')), failure);
      await expectLater(w.send(RenameCollection(id, 2, title: 'bad', color: 'unknown')), failure);
      await w.send(RenameCollection(id, 2, title: '  renamed  ', color: 'night'));
      final renamed = (await w.send(GetObject(id)))!;
      expect(renamed.title, 'renamed');
      expect(renamed.data['color'], 'night');
      expect(renamed.data['members'], ['note']);
      await w.send(RemoveCollectionMember(id, 3, 'note'));
      expect((await w.send(GetObject(id)))!.data['members'], isEmpty);
      await expectLater(w.send(DeleteCollection(id, 3)), failure);
      await w.send(DeleteCollection(id, 4));
      expect(await w.send(GetObject(id)), isNull);
      expect((await w.send(const GetObject('note')))!.text, 'member');
      expect((await w.send(RestoreDeletedObject(id))).title, 'renamed');
    });
  }

  test(
    'only reviewable candidate relations are returned and they are never counted as edges',
    () async {
      PrismObject edge(String id, String to, {int version = 1, bool deleted = false}) => object(
        'relation',
        id,
        {
          'from': 'a',
          'to': to,
          'kind': 'related_to',
          'status': 'candidate',
          'refs': [
            {'id': 'a', 'v': version},
            {'id': to, 'v': 1},
          ],
        },
        author: 'bot',
        deleted: deleted,
      );
      final w = await start(
        seed: [
          for (final id in ['a', 'b', 'c', 'd', 'e', 'f'])
            object('record', id, {'text': id, if (id == 'f') 'just': true}),
          edge('ok', 'b'),
          edge('dismiss', 'c'),
          edge('gone', 'd', deleted: true),
          edge('old', 'e', version: 2),
          edge('hidden', 'f'),
        ],
      );
      expect((await w.send(const LoadGraphOverview())).candidates, isEmpty);
      const overview = LoadGraphOverview(includeCandidates: true);
      const neighborhood = LoadGraph('a', includeCandidates: true);
      final graph = await w.send(overview);
      expect(graph.edges, isEmpty);
      expect(graph.candidates.map((e) => e.id), unorderedEquals(['ok', 'dismiss']));
      expect(
        (await w.send(
          const LoadGraphOverview(layers: {GraphLayer.themes}, includeCandidates: true),
        )).candidates,
        isEmpty,
      );
      final near = await w.send(neighborhood);
      expect(near.count, 0);
      expect(near.candidates.map((e) => e.id), unorderedEquals(['ok', 'dismiss']));
      await expectLater(w.send(const ReviewGraphCandidate('hidden', 1, accept: true)), failure);
      await w.send(const ReviewGraphCandidate('ok', 1, accept: true));
      await w.send(const ReviewGraphCandidate('dismiss', 1, accept: false));
      await expectLater(w.send(const ReviewGraphCandidate('dismiss', 2, accept: true)), failure);
      expect((await w.send(overview)).edges.single.id, 'ok');
      expect((await w.send(neighborhood)).count, 1);
      expect((await w.send(neighborhood)).candidates, isEmpty);
      expect((await w.send(const GetObject('dismiss')))!.status, 'rejected');
    },
  );

  test('context lookup is read-only and does not reuse archived or private threads', () async {
    final w = await start(
      seed: [
        object('record', 'note', {'text': 'original'}),
        object('record', 'private', {'text': 'private'}, local: true),
      ],
    );
    for (final id in ['note', 'private', 'missing']) {
      expect(await w.send(FindContextConversation(id)), isNull);
    }
    expect(await w.send(const ListObjects('conversation')), isEmpty);
    expect((await w.send(const GetStatus())).pending, 0);
    const ensure = EnsureContextConversation('note', title: 'thread');
    final thread = await w.send(ensure);
    expect((await w.send(const FindContextConversation('note')))!.id, thread.id);
    expect((await w.send(ensure)).id, thread.id);
    await w.send(UpdateConversation(thread.id, 1, status: 'archived'));
    expect(await w.send(const FindContextConversation('note')), isNull);
    expect((await w.send(const GetStatus())).pending, 2);
    await expectLater(
      w.send(const EnsureContextConversation('private', title: 'invalid')),
      failure,
    );
  });
}
