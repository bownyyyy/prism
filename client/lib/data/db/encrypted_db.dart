import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/data/db/media_cache.dart';
import 'package:sqlite3/sqlite3.dart';

// Bind to the *same* native asset as sqlite3.open. Never fall back to the
// platform SQLite, even when a host also ships a plaintext implementation.
@Native<Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32)>(
  symbol: 'sqlite3_key',
  assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart',
)
external int _key(Pointer<Void> db, Pointer<Uint8> key, int n);

/// Synchronous by design. Only the persistent data isolate opens this handle.
final class EncryptedDb {
  // The query and its partial index must use the same predicate. Otherwise
  // every foreground minute would scan private notes and message bodies.
  static const widgetFilter = r"""deleted=0 AND local=0 AND (
    (type='action' AND coalesce(json_extract(data_json,'$.widget'),1)!=0)
    OR (type IN ('direction','record') AND author='user' AND json_extract(data_json,'$.widget')=1)
  )""";

  EncryptedDb._(this.handle, this.media, this.cipherVersion);
  final Database handle;
  final MediaCache media;
  final String cipherVersion;

  /// Takes ownership of [key]. The OS bridge must supply 32 random bytes.
  static EncryptedDb open(String path, Uint8List key, {int mediaLimit = 256 * 1024 * 1024}) {
    Database? db;
    MediaCache? cache;
    try {
      if (key.length != 32 || mediaLimit < 0) throw ArgumentError('Invalid vault parameters');
      final folder = File(path).parent..createSync(recursive: true);
      db = sqlite3.open(path);
      final version = db.select('PRAGMA cipher_version').single.values.first as String;
      if (!version.startsWith('4.')) throw StateError('SQLCipher v4 required');
      _installKey(db, key);
      db.execute('PRAGMA busy_timeout=5000');
      // Verify key and schema version before allowing any writes or migration.
      final current = db.userVersion;
      if (current != 0 && current != 2 && current != 3) {
        throw StateError('Unsupported database version');
      }
      final mode = db.select('PRAGMA journal_mode=WAL').single.values.first;
      if (mode != 'wal') throw StateError('WAL unavailable');
      db.execute('''
        PRAGMA secure_delete=ON;
        PRAGMA foreign_keys=ON;
        PRAGMA temp_store=MEMORY;
        PRAGMA synchronous=FULL;
      ''');
      if (db.select('PRAGMA secure_delete').single.values.first != 1) {
        throw StateError('Secure deletion unavailable');
      }
      if (current == 0) db.execute(_schema);
      if (current < 3) {
        try {
          db.execute(_upgradeToV3);
        } catch (_) {
          if (!db.autocommit) db.execute('ROLLBACK');
          rethrow;
        }
      }
      // These optional indexes work on existing v3 vaults as well. They
      // avoid decoding every note for each page and widget refresh.
      db.execute(r'''
        CREATE INDEX IF NOT EXISTS record_pinned_expressed ON objects_head(
          coalesce(json_extract(data_json,'$.archived'),0),
          coalesce(json_extract(data_json,'$.pinned'),0),
          coalesce(json_extract(data_json,'$.expressed'),created))
          WHERE type='record' AND deleted=0;
        DROP INDEX IF EXISTS widget_opt_in;
      ''');
      db.execute(
        'CREATE INDEX IF NOT EXISTS widget_candidates ON objects_head(local,updated DESC,id) WHERE $widgetFilter',
      );
      final mediaKey = Uint8List.fromList(
        Hmac(sha256, key).convert(utf8.encode('Prism.Next/v2/media/aes-gcm')).bytes,
      );
      // A development directory can contain more than one isolated profile.
      // Recovery must never reclaim another database's encrypted files.
      final mediaRoot = p.basename(path) == 'prism_v2.sqlite' ? folder : Directory('$path.assets');
      cache = MediaCache(db, mediaRoot, mediaKey, limit: mediaLimit);
      return EncryptedDb._(db, cache, version);
    } catch (_) {
      cache?.close();
      db?.close();
      rethrow;
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  static void _installKey(Database db, Uint8List key) {
    // SQLCipher's raw key syntax avoids PBKDF2 on a uniformly random key.
    // No interpolated SQL, Dart String or exception ever contains the key.
    const alphabet = '0123456789abcdef';
    final buffer = calloc<Uint8>(68);
    final bytes = buffer.asTypedList(68);
    try {
      bytes[0] = 0x78;
      bytes[1] = 0x27;
      for (var i = 0; i < 32; i++) {
        bytes[2 + 2 * i] = alphabet.codeUnitAt(key[i] >> 4);
        bytes[3 + 2 * i] = alphabet.codeUnitAt(key[i] & 15);
      }
      bytes[66] = 0x27;
      if (_key(db.handle.cast<Void>(), buffer, 67) != 0) throw StateError('Vault key rejected');
    } finally {
      bytes.fillRange(0, bytes.length, 0);
      calloc.free(buffer);
    }
  }

  T transaction<T>(T Function() action) {
    handle.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      if (result is Future<Object?>) throw StateError('Asynchronous write in transaction');
      handle.execute('COMMIT');
      return result;
    } catch (_) {
      if (!handle.autocommit) handle.execute('ROLLBACK');
      rethrow;
    } finally {
      media.afterTransaction();
    }
  }

  void close() {
    media.close();
    handle.close();
  }
}

// Preserve the v2 cipher, FTS rowids, media paths, outbox and immutable history.
// Some v2 clients already retained these fields as unknown wire extensions.
const _upgradeToV3 = r'''
BEGIN IMMEDIATE;
CREATE INDEX IF NOT EXISTS record_expressed ON objects_head(
  coalesce(json_extract(data_json,'$.archived'),0),
  coalesce(json_extract(data_json,'$.expressed'),created) DESC)
  WHERE type='record' AND deleted=0;
CREATE INDEX IF NOT EXISTS record_occurred ON objects_head(
  coalesce(json_extract(data_json,'$.archived'),0),
  coalesce(json_extract(data_json,'$.occurred.start'),json_extract(data_json,'$.occurred'),
           json_extract(data_json,'$.expressed'),created) DESC)
  WHERE type='record' AND deleted=0;
CREATE INDEX IF NOT EXISTS record_created ON objects_head(
  coalesce(json_extract(data_json,'$.archived'),0),created DESC)
  WHERE type='record' AND deleted=0;
CREATE INDEX IF NOT EXISTS conversation_context ON objects_head(
  json_extract(data_json,'$.contextId'),updated DESC)
  WHERE type='conversation' AND deleted=0;
CREATE INDEX IF NOT EXISTS conversation_recent ON objects_head(
  coalesce(json_extract(data_json,'$.status'),'active'),
  coalesce(json_extract(data_json,'$.pinned'),0) DESC,updated DESC)
  WHERE type='conversation' AND deleted=0;
CREATE INDEX IF NOT EXISTS memory_tier ON objects_head(json_extract(data_json,'$.tier'),updated DESC)
  WHERE type='memory' AND deleted=0;
INSERT OR IGNORE INTO object_sources(owner,revision,source)
  SELECT id,0,CASE type WHEN 'record' THEN json_extract(data_json,'$.sourceConversationId')
    WHEN 'conversation' THEN json_extract(data_json,'$.contextId') END
  FROM objects_head WHERE deleted=0 AND type IN ('record','conversation');
INSERT OR IGNORE INTO object_sources(owner,revision,source)
  SELECT id,v,CASE json_extract(envelope_json,'$.type')
    WHEN 'record' THEN json_extract(data_json,'$.sourceConversationId')
    WHEN 'conversation' THEN json_extract(data_json,'$.contextId') END
  FROM objects_history WHERE json_type(data_json,'$.sourceConversationId')='text'
    OR json_type(data_json,'$.contextId')='text';
PRAGMA user_version=3;
COMMIT;
''';

const _schema = r'''
BEGIN IMMEDIATE;
CREATE TABLE objects_head(
  id TEXT PRIMARY KEY, type TEXT NOT NULL, v INTEGER NOT NULL,
  author TEXT NOT NULL, local INTEGER NOT NULL, deleted INTEGER NOT NULL,
  created TEXT NOT NULL, updated TEXT NOT NULL, data_json TEXT NOT NULL,
  refs_json TEXT, deferred_json TEXT, envelope_json TEXT NOT NULL,
  dirty INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX by_type_updated ON objects_head(type,updated DESC);
CREATE INDEX by_local ON objects_head(local);
CREATE INDEX by_source_clause ON objects_head(json_extract(data_json,'$.sourceClause'))
  WHERE type='action' AND deleted=0;
CREATE INDEX relation_from ON objects_head(json_extract(data_json,'$.from'))
  WHERE type='relation' AND deleted=0;
CREATE INDEX relation_to ON objects_head(json_extract(data_json,'$.to'))
  WHERE type='relation' AND deleted=0;
CREATE INDEX by_conversation ON objects_head(type,json_extract(data_json,'$.conversationId'),created DESC)
  WHERE deleted=0;
CREATE TABLE objects_history(
  id TEXT NOT NULL, v INTEGER NOT NULL, author TEXT NOT NULL,
  updated TEXT NOT NULL, data_json TEXT NOT NULL, refs_json TEXT,
  envelope_json TEXT NOT NULL, local INTEGER NOT NULL,
  optimistic INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(id,v)
);
-- Revision 0 indexes the visible head separately from confirmed history.
CREATE TABLE object_sources(
  owner TEXT NOT NULL, revision INTEGER NOT NULL, source TEXT NOT NULL,
  PRIMARY KEY(owner,revision,source)
);
CREATE INDEX by_source ON object_sources(source,owner);
CREATE TRIGGER unlink_head AFTER DELETE ON objects_head BEGIN
  DELETE FROM object_sources WHERE owner=old.id AND revision=0;
END;
CREATE TRIGGER unlink_revision AFTER DELETE ON objects_history BEGIN
  DELETE FROM object_sources WHERE owner=old.id AND revision=old.v;
END;
CREATE VIRTUAL TABLE objects_fts USING fts5(
  id UNINDEXED, type UNINDEXED, title, body, tokenize='trigram'
);
CREATE TRIGGER fts_insert AFTER INSERT ON objects_head WHEN new.deleted=0 BEGIN
  INSERT INTO objects_fts(rowid,id,type,title,body)
  VALUES(new.rowid,new.id,new.type,json_extract(new.data_json,'$.title'),json_extract(new.data_json,'$.text'));
END;
CREATE TRIGGER fts_update AFTER UPDATE OF data_json,deleted ON objects_head BEGIN
  DELETE FROM objects_fts WHERE rowid=old.rowid;
  INSERT INTO objects_fts(rowid,id,type,title,body)
  SELECT new.rowid,new.id,new.type,json_extract(new.data_json,'$.title'),json_extract(new.data_json,'$.text')
  WHERE new.deleted=0;
END;
CREATE TRIGGER fts_delete AFTER DELETE ON objects_head BEGIN
  DELETE FROM objects_fts WHERE rowid=old.rowid;
END;
CREATE TABLE outbox_commands(
  op_id TEXT PRIMARY KEY, target_id TEXT, type TEXT NOT NULL, expected_v INTEGER,
  payload_json TEXT NOT NULL, created_at INTEGER NOT NULL, state TEXT NOT NULL, last_error TEXT
);
CREATE INDEX by_pending ON outbox_commands(state,created_at);
CREATE TABLE outbox_targets(
  op_id TEXT NOT NULL REFERENCES outbox_commands ON DELETE CASCADE, id TEXT NOT NULL,
  PRIMARY KEY(op_id,id)
);
CREATE INDEX by_outbox_target ON outbox_targets(id);
CREATE TABLE local_ops(op_id TEXT PRIMARY KEY,digest TEXT NOT NULL,ids_json TEXT NOT NULL);
CREATE TABLE drafts(key TEXT PRIMARY KEY,content_json TEXT NOT NULL,updated_at INTEGER NOT NULL);
CREATE TABLE activities(
  id TEXT PRIMARY KEY,op_id TEXT,work_id TEXT,run_id TEXT,at TEXT NOT NULL,payload_json TEXT NOT NULL
);
CREATE INDEX by_work ON activities(work_id,at DESC);
CREATE INDEX by_operation ON activities(op_id);
CREATE INDEX by_event_time ON activities(at DESC);
CREATE TABLE conflicts(
  id TEXT PRIMARY KEY,local_json TEXT NOT NULL,remote_json TEXT NOT NULL,detected_at INTEGER NOT NULL,
  reason TEXT, text_only INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE sync_meta(k TEXT PRIMARY KEY, v TEXT NOT NULL);
CREATE TABLE media_blobs(hash TEXT PRIMARY KEY, size INTEGER NOT NULL, touched INTEGER NOT NULL);
CREATE INDEX by_recency ON media_blobs(touched);
CREATE TABLE media_links(
  owner TEXT NOT NULL,path TEXT NOT NULL,hash TEXT NOT NULL REFERENCES media_blobs ON DELETE CASCADE,
  prefix TEXT NOT NULL,pinned INTEGER NOT NULL,PRIMARY KEY(owner,path)
);
CREATE INDEX by_hash ON media_links(hash);
CREATE TABLE media_downloads(owner TEXT PRIMARY KEY,payload_json TEXT NOT NULL);
CREATE TABLE legacy_alarms(id TEXT PRIMARY KEY,at INTEGER NOT NULL,token TEXT NOT NULL,status TEXT NOT NULL);
PRAGMA user_version=2;
COMMIT;
''';
