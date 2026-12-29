import 'dart:convert';
import 'dart:io';

import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/db/purge.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/network/sync_engine.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:test/test.dart';

import '../helpers/objects.dart';
import '../helpers/vault.dart';

final class _FailurePeer implements SyncTransport {
  int attempts = 0;
  @override
  Future<SyncPage> sync(SyncRequest request) async {
    if (request.command == null) return SyncPage(cursor: 0);
    // A third attempt would prove the round is spinning indefinitely on a
    // peer whose reads succeed but whose uploads always drop the connection.
    if (++attempts <= 2) throw const SocketException('dropped');
    return SyncPage(cursor: 1, receipt: {'status': 'committed'});
  }
}

final class _ConflictingPeer implements SyncTransport {
  @override
  Future<SyncPage> sync(SyncRequest request) async {
    final remote = object('record', 'n', {'text': 'authoritative'}, v: 2);
    if (request.command == null) {
      return SyncPage(cursor: 3, rows: [(key: 'rev/n/2', value: remote.toJson())]);
    }
    return SyncPage(cursor: 4, conflict: [(id: 'n', remote: remote)]);
  }
}

void main() {
  late TestVault vault;
  late ObjectDao dao;
  late LocalStore local;
  void open() {
    dao = ObjectDao(EncryptedDb.open(vault.path, vault.copyKey()), Projection.desktop);
    dao.initialize();
    local = LocalStore(dao);
  }

  setUp(() {
    vault = TestVault();
    open();
  });
  tearDown(() {
    dao.db.close();
    vault.dispose();
  });

  test(
    'audit: repeated upload socket errors stop after a single retry without retiring the op',
    () async {
      local.save(const [
        Edit('record', {'text': 'unsent'}, id: 'a'),
      ], opId: 'stable-op');
      final peer = _FailurePeer();
      await expectLater(SyncEngine(dao, peer).sync(), throwsA(isA<SocketException>()));
      expect(peer.attempts, 2);
      expect(dao.nextCommand()!['id'], 'stable-op');
    },
  );

  test(
    'audit: desktop offline history survives a reboot but rejected optimistic revisions do not survive a fork',
    () async {
      final before = object('record', 'n', {'text': 'v1'});
      dao.write(() {
        dao.putHead(before);
        dao.putHistory(before);
      });
      local.save(const [
        Edit('record', {'text': 'v2'}, id: 'n', expected: 1),
      ]);
      local.save(const [
        Edit('record', {'text': 'v3'}, id: 'n', expected: 2),
      ]);
      dao.db.close();
      open();
      expect(dao.history('n').map((e) => e.text), ['v3', 'v2', 'v1']);
      await SyncEngine(dao, _ConflictingPeer()).sync();
      expect(dao.history('n').map((e) => e.text), ['authoritative', 'v1']);
      expect(dao.conflict('n')!.local.text, 'v3');
    },
  );

  test(
    'audit: re-downloading one authenticated blob repairs a corrupt shared file for all owners',
    () {
      final cache = dao.db.media;
      final photo = 'data:image/png;base64,${base64Encode(utf8.encode('test content'))}';
      void save(String owner) => dao.write(() => cache.remember(owner, 1, {'photo': photo}));
      save('one');
      save('two');
      final file = cache.directory.listSync().single as File;
      final bytes = file.readAsBytesSync();
      bytes[12] ^= 1;
      file.writeAsBytesSync(bytes);
      expect(dao.write(() => cache.cached('one', 1)), isNull);
      save('one');
      expect(dao.write(() => cache.cached('two', 1))?['photo'], photo);
      expect(dao.write(() => cache.cached('one', 1))?['photo'], photo);
    },
  );

  test('erasing a conversation releases exclusive attachments but preserves shared media', () {
    const photo = 'data:image/png;base64,SGVsbG8=';
    final original = object('attachment', 'exclusive', {'photo': photo});
    final shared = object('attachment', 'shared', {'photo': photo});
    final chat = object('conversation', 'old-chat', {'title': 'past'});
    final message = object('message', 'msg', {
      'conversationId': chat.id,
      'role': 'user',
      'text': 'earlier',
      'refs': [original.ref.toJson(), shared.ref.toJson()],
    });
    final note = object('record', 'note', {
      'text': 'independent',
      'refs': [shared.ref.toJson()],
    });
    dao.write(() {
      for (final o in [original, shared, chat, message, note]) {
        dao.putHistory(o);
        dao.putHead(o);
      }
    });
    Purge(dao).erase(chat.id);
    expect(dao.head(message.id), isNull);
    expect(dao.head(original.id), isNull);
    expect(dao.head(shared.id, media: true)!.data['photo'], photo);
    expect(dao.history(shared.id), hasLength(1));
    expect(dao.db.media.directory.listSync(), hasLength(1));
    expect(dao.sql.select("SELECT 1 FROM object_sources WHERE owner='msg'"), isEmpty);
  });

  test('transitive purge removes stale generated history and retains the independent rewrite', () {
    final source = object('record', 's', {'text': 'secret'});
    final wiki = object('wiki', 'w', {
      'text': 'derivative',
      'refs': [source.ref.toJson()],
    }, author: 'bot');
    final first = object('claim', 'c', {
      'title': 'inherited',
      'text': 'copied',
      'refs': [wiki.ref.toJson()],
    }, author: 'bot');
    final mine = object('claim', 'c', {'title': 'inherited', 'text': 'rewritten'}, v: 2);
    final later = object('topic', 't', {
      'text': 'different',
      'refs': [mine.ref.toJson()],
    });
    dao.write(() {
      for (final o in [source, wiki, first, mine, later]) {
        dao.putHistory(o);
        dao.putHead(o);
      }
    });
    Purge(dao).erase('s');
    expect(dao.history('w'), isEmpty);
    expect(dao.history('c').single.v, 2);
    expect(dao.head('c')!.data, {'text': 'rewritten'});
    expect(dao.head('t')!.data, later.data);
    expect(DaoSearch(dao.sql).find('inherited', type: null), isEmpty);
  });

  test('audit: short Unicode case folding locates offsets on the original string', () {
    dao.putHead(object('record', 'n', {'text': '🌱İCAFÉ🍵'}));
    final hit = DaoSearch(dao.sql).find('fé').single;
    expect(hit.passage.start, 4);
    expect(hit.passage.end, 6);
    expect(hit.passage.extract('🌱İCAFÉ🍵'), 'FÉ');
  });

  test('audit: a header-only record edit cannot replace media with projection nulls', () {
    final photo = 'data:image/png;base64,${base64Encode(utf8.encode('abc'))}';
    final original = object('record', 'n', {
      'text': 'before',
      'photo': photo,
      'photos': [photo],
      'files': [
        {'name': 'keep', 'url': photo},
      ],
    });
    dao.write(() {
      dao.putHead(original);
      dao.putHistory(original);
    });
    final header = dao.head('n')!;
    local.save([
      Edit('record', {...header.data, 'text': 'after'}, id: 'n', expected: 1),
    ]);
    expect(dao.head('n', media: true)!.data['photo'], photo);
    expect(dao.head('n', media: true)!.data['files'], original.data['files']);
    expect(dao.nextCommand()!.list<Json>('changes').single.mapAt('data')!['photos'], [photo]);
  });

  test('audit: malformed imported privacy links cannot reveal local note ids to a message', () {
    local.save(const [
      Edit('record', {'text': 'private'}, id: 'private', local: true),
    ]);
    final command = <String, Object?>{
      'id': 'cmd',
      'changes': [
        {
          'id': 'msg',
          'expected': 0,
          'type': 'message',
          'operationId': 'op1',
          'data': {
            'role': 'user',
            'text': 'read',
            'conversationId': 'prism:main',
            'attachments': [
              {'id': 'private', 'v': 1},
            ],
          },
        },
      ],
    };
    expect(() => checkOutbound(dao, command), throwsStateError);
  });
}
