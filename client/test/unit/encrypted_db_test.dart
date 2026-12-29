import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/domain/models/activity.dart';

import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../helpers/objects.dart';
import '../helpers/vault.dart';

void main() {
  test('SQLCipher v4, HMAC, encrypted WAL, database and FTS, wrong-key rejection', () {
    final vault = TestVault();
    try {
      final key = vault.copyKey();
      final db = EncryptedDb.open(vault.path, key);
      const secret = 'Private-FTS-Postcard-原文🔑';
      try {
        final store = ObjectDao(db, Projection.desktop);
        expect(key, everyElement(0));
        expect(db.cipherVersion, startsWith('4.'));
        expect(db.handle.select('pragma cipher_settings').toString(), contains('HMAC_SHA512'));
        expect(db.handle.select('pragma journal_mode').single.values.first, 'wal');
        expect(db.handle.select('pragma secure_delete').single.values.first, 1);
        expect(db.handle.userVersion, 3);
        store.write(() {
          store.putHead(object('record', 'note', {'text': secret}));
          store.putDraft(DraftKeys.main, {'text': 'DRAFT-SECRET'});
        });
        expect(DaoSearch(db.handle).find('Postcard').single.id, 'note');
        for (final suffix in ['', '-wal']) {
          final bytes = File(vault.path + suffix).readAsBytesSync();
          expect(bytes.length, greaterThan(0));
          final raw = latin1.decode(bytes);
          expect(raw, isNot(startsWith('SQLite format 3\x00')));
          expect(raw, isNot(contains('Private-FTS-Postcard')));
          expect(raw, isNot(contains(latin1.decode(utf8.encode('原文🔑')))));
          expect(raw, isNot(contains('DRAFT-SECRET')));
        }
      } finally {
        db.close();
      }
      final raw = latin1.decode(File(vault.path).readAsBytesSync());
      expect(raw, isNot(startsWith('SQLite format 3\x00')));
      expect(raw, isNot(contains('Postcard')));
      final wrong = testKey();
      expect(() => EncryptedDb.open(vault.path, wrong), throwsA(isA<SqliteException>()));
      expect(wrong, everyElement(0));
      final again = EncryptedDb.open(vault.path, vault.copyKey());
      try {
        expect(ObjectDao(again, Projection.desktop).head('note')!.text, secret);
      } finally {
        again.close();
      }
    } finally {
      vault.dispose();
    }
  });

  test('FTS5 CJK, literal syntax, short fallback, Unicode passage and transactional triggers', () {
    final vault = TestVault();
    final db = EncryptedDb.open(vault.path, vault.copyKey());
    try {
      final store = ObjectDao(db, Projection.desktop);
      final search = DaoSearch(db.handle);
      final lead = 'İ𠮷🌕中文。' * 8000;
      const query = '桥🌸下的"风"';
      final text = '$lead$query🚲。';
      store.write(
        () => store.putHead(object('record', 'n', {'text': text, 'title': 'Hello WORLD'})),
      );
      final hit = search.find(query).single;
      expect(hit.passage.start, lead.runes.length);
      expect(hit.passage.end, lead.runes.length + query.runes.length);
      expect(hit.passage.extract(text), query);
      expect(hit.snippet, contains(query));
      expect(hit.snippet.runes.length, lessThanOrEqualTo(180));
      expect(hit.passage.units(text).start, lead.length);
      expect(search.find('🌸下').single.passage.extract(text), '🌸下');
      expect(search.find('桥').single.id, 'n');
      expect(search.find('world').single.field, 'title');
      expect(search.find('AND * OR'), isEmpty);
      expect(() => const Passage(0, 4).extract('🌕🌕'), throwsFormatException);
      expect(
        () => store.write(() {
          store.removeHead('n');
          throw StateError('rollback');
        }),
        throwsStateError,
      );
      expect(search.find(query), hasLength(1));
      store.write(() => store.putHead(object('record', 'n', {'text': '新内容'}, v: 2)));
      expect(search.find(query), isEmpty);
      expect(search.find('新内容').single.v, 2);
      store.write(() => store.removeHead('n'));
      expect(search.find('新内容'), isEmpty);
    } finally {
      db.close();
      vault.dispose();
    }
  });

  test('encrypted media de-duplicates, authenticates and evicts only unpinned LRU', () {
    final vault = TestVault();
    final db = EncryptedDb.open(vault.path, vault.copyKey(), mediaLimit: 16);
    try {
      final store = ObjectDao(db, Projection.desktop);
      String url(String s) => 'data:image/png;base64,${base64Encode(utf8.encode(s))}';
      final photo = url('PRIVATE-IMAGE-BYTES' * 500);
      final note = object('record', 'n', {
        'text': 'image',
        'photo': photo,
        'photos': [photo],
        'files': [
          {'name': 'demo', 'url': photo},
        ],
      }, local: true);
      store.write(() {
        store.putHead(note);
        store.putHistory(note);
      });
      expect(store.sql.select('SELECT * FROM media_blobs'), hasLength(1));
      expect(
        store.sql
            .select('SELECT data_json FROM objects_head')
            .single['data_json']
            .toString()
            .length,
        lessThan(200),
      );
      expect(store.head('n', media: true)!.data, note.data);
      final file = db.media.directory.listSync().whereType<File>().single;
      expect(p.basename(file.path), matches(r'^[0-9a-f]{64}\.enc$'));
      expect(latin1.decode(file.readAsBytesSync()), isNot(contains('PRIVATE-IMAGE-BYTES')));
      void remember(String id) =>
          store.write(() => db.media.remember(id, 1, {'photo': url(id * 8)}));
      remember('a');
      remember('b');
      expect(db.media.cached('a', 1)!['photo'], url('a' * 8));
      remember('c');
      expect(db.media.cached('b', 1), isNull);
      expect(db.media.cached('a', 1), isNotNull);
      expect(store.head('n', media: true)!.data, note.data);
      expect(
        () => store.write(() {
          store.removeHead('n');
          throw StateError('rollback');
        }),
        throwsStateError,
      );
      expect(store.head('n', media: true)!.data, note.data);
      final bad = file.readAsBytesSync();
      bad[30] ^= 1;
      file.writeAsBytesSync(bad);
      expect(() => store.head('n', media: true), throwsA(anything));
    } finally {
      db.close();
      vault.dispose();
    }
  });

  test('Android retains all work events plus latest 64 by arrival and isolates work drafts', () {
    final vault = TestVault();
    final db = EncryptedDb.open(vault.path, vault.copyKey());
    try {
      final dao = ObjectDao(db, Projection.android);
      dao.write(() {
        for (var i = 0; i < 100; i++) {
          dao.putActivity(Activity({'id': '$i', 'at': '${100 - i}', if (i < 10) 'workId': 'w'}));
        }
        dao.trimActivities();
        dao.putDraft('work:w:v3:reply', {'text': 'old'});
        dao.putDraft('work:w:v3:amend', {'text': 'different'});
      });
      expect(dao.activities(limit: 120), hasLength(74));
      expect(dao.activities(workId: 'w'), hasLength(10));
      expect(dao.activities(limit: 120).map((a) => a.id), isNot(contains('35')));
      expect(dao.draft('work:w:v3:reply')!['text'], 'old');
      expect(dao.draft('work:w:v4:reply'), isNull);
      expect(dao.draft('work:w:v3:amend')!['text'], 'different');
    } finally {
      db.close();
      vault.dispose();
    }
  });
}
