import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/purge.dart';
import 'package:prism_client/data/network/api_client.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/platform/vault_key_bridge.dart';
import 'package:sqlite3/sqlite3.dart';

enum LegacyKind { windows, android }

typedef LegacySource = ({LegacyKind kind, String path});
typedef LegacyEntry = ({String scope, String id, Object? value});

/// Unwrap only the two-element envelope. The inner serialized value is parsed
/// *after* its row id has been authenticated against the supplied digest.
LegacyEntry decodeLegacy(String scope, Uint8List clear, bool Function(String id) valid) {
  try {
    final pair = jsonDecode(utf8.decode(clear));
    if (pair case [final String id, final String wire] when valid(id)) {
      return (scope: scope, id: id, value: jsonDecode(wire) as Object?);
    }
    throw const FormatException('Legacy row integrity check failed');
  } finally {
    clear.fillRange(0, clear.length, 0);
  }
}

abstract base class LegacyVaultImporter {
  const LegacyVaultImporter(this.keys);
  final VaultKeyBridge keys;
  Stream<LegacyEntry> read(Database snapshot);

  /// Called during boot before the RPC port becomes available. A failure
  /// leaves no partial rows or migration marker. Retrying an interrupted first
  /// boot is safe even if the empty v2 schema already exists.
  Future<bool> importOnce(
    ObjectDao dao,
    String source, {
    required Directory scratch,
    DateTime? now,
  }) async {
    if (dao.meta<String>('legacy_migrated_at') != null ||
        dao.meta<String>('projection_mode') != null ||
        !File(source).existsSync()) {
      return false;
    }
    if (dao.sql.select('SELECT 1 FROM objects_head LIMIT 1').isNotEmpty ||
        dao.sql.select('SELECT 1 FROM drafts LIMIT 1').isNotEmpty ||
        dao.pending != 0) {
      throw StateError('Import requires a fresh database');
    }
    final copy = scratch.createTempSync('legacy-');
    Database? snapshot;
    try {
      // Never open the original with SQLite. Even a read-only connection can
      // write a -shm sidecar. Copy a consistent encrypted snapshot including
      // the WAL, reject a hot rollback journal or a writer racing the copy.
      final main = File(source), wal = File('$source-wal'), journal = File('$source-journal');
      if (journal.existsSync() && journal.lengthSync() != 0) {
        throw StateError('Legacy vault is busy');
      }
      final original = main.statSync(), walBefore = wal.statSync();
      final path = p.join(copy.path, 'prism.sqlite');
      main.copySync(path);
      if (wal.existsSync()) wal.copySync('$path-wal');
      bool same(FileStat a, FileStat b) =>
          a.type == b.type && a.size == b.size && a.modified == b.modified;
      if (!same(original, main.statSync()) ||
          !same(walBefore, wal.statSync()) ||
          journal.existsSync() && journal.lengthSync() != 0) {
        throw StateError('Legacy vault changed');
      }
      snapshot = sqlite3.open(path, mode: OpenMode.readOnly);
      snapshot.execute(
        'PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY;',
      );
      if (snapshot.select('PRAGMA quick_check').single.values.first != 'ok') {
        throw const FormatException('Legacy database integrity check failed');
      }
      final stamp = (now ?? DateTime.now()).toUtc();
      final sink = _ImportSink(dao, stamp);
      dao.sql.execute('BEGIN IMMEDIATE');
      try {
        await for (final entry in read(snapshot)) {
          sink.put(entry);
        }
        sink.finish();
        dao.setMeta('legacy_migrated_at', stamp.toIso8601String());
        dao.sql.execute('COMMIT');
        return true;
      } catch (_) {
        if (!dao.sql.autocommit) dao.sql.execute('ROLLBACK');
        rethrow;
      } finally {
        dao.db.media.afterTransaction();
      }
    } finally {
      snapshot?.close();
      copy.deleteSync(recursive: true);
    }
  }
}

final class _ImportSink {
  _ImportSink(this.dao, this.stamp);
  final ObjectDao dao;
  final DateTime stamp;
  final _purges = <String>{};
  final _sources = <String>{};
  String? _device;
  String? _authId;
  int _counter = 0;
  Json? _main;
  String? _mainKey;

  void put(LegacyEntry entry) {
    final (:scope, :id, :value) = entry;
    if (scope == 'alarms') {
      final alarm = value! as Json;
      if (alarm['id'] != id) throw const FormatException('Mismatched alarm id');
      final at = alarm['at']! as int;
      if (alarm['status'] == 'scheduled' && at > stamp.millisecondsSinceEpoch) {
        dao.sql.execute('INSERT INTO legacy_alarms VALUES(?,?,?,?)', [
          id,
          at,
          alarm['token'],
          'scheduled',
        ]);
      } else {
        dao.setMeta('legacy/alarms/$id', value);
      }
      return;
    }
    if (!const {'library', 'native'}.contains(scope)) {
      dao.setMeta('legacy/$scope/$id', value);
      return;
    }
    _sources.add(scope);
    if (_sources.length > 1) {
      // These are independent 1.3 applications and might represent different
      // vaults. They must never share credentials or pending commands.
      throw StateError('Ambiguous legacy vault');
    }
    if (id == 'auth') {
      final j = value! as Json;
      final auth = Pairing.fromJson(j);
      _authId = auth.id;
      final url = ApiClient.validateOrigin(j['url']! as String, allowLoopback: true);
      dao.setMeta('server_url', url.origin);
      dao.setMeta('device_token', auth.token);
      dao.setMeta('vault', auth.vault);
    } else if (id == 'device') {
      _device = wireId(value is Json ? value['id'] : value);
    } else if (id == 'purgeAfter') {
      dao.setMeta('purge_after', (value is Json ? value['mark'] : value) as String);
    } else if (id == 'cursor') {
      dao.setMeta('cursor', wireInt(value is Json ? value['n'] : value));
    } else if (id == 'counter') {
      _counter = wireInt(value is Json ? value['n'] : value);
    } else if (id == 'rebuilding') {
      dao.setMeta('rebuilding', true);
    } else if (id.startsWith('rev/') || id.startsWith('head/') || id.startsWith('local/')) {
      final o = PrismObject.fromJson(value! as Json);
      if (id != 'rev/${o.id}/${o.v}' && id != 'head/${o.id}' && id != 'local/${o.id}' ||
          id.startsWith('local/') && !o.local) {
        throw const FormatException('Mismatched object id');
      }
      if (o.toJson()['purged'] == true) {
        _purges.add(o.id);
        return;
      }
      if (id.startsWith('rev/') || o.local) dao.putHistory(o);
      final prior = dao.head(o.id);
      if (prior == null || prior.v < o.v) dao.putHead(o);
    } else if (id.startsWith('log/')) {
      final event = Activity(value! as Json);
      if (event.id != id.substring(4)) throw const FormatException('Mismatched log id');
      dao.putActivity(event);
    } else if (id.startsWith('draft/')) {
      _draft(id.substring(6), value);
    } else if (id.startsWith('pending/')) {
      final j = value! as Json;
      final order = j.number('order') ?? int.parse(id.substring(8));
      final cmd = j.mapAt('command')!;
      dao.enqueue(cmd, order: order);
      final queued = j.mapAt('object');
      if (queued != null) {
        final o = PrismObject.fromJson(queued);
        if ((dao.head(o.id)?.v ?? 0) <= o.v) dao.putHead(o, dirty: true);
      }
    } else if (id.startsWith('conflict/')) {
      final j = value! as Json;
      final local = PrismObject.fromJson(j.mapAt('local')!);
      final remote = j.mapAt('remote');
      if (local.id != id.substring(9)) throw const FormatException('Mismatched conflict id');
      dao.putConflict(
        local,
        remote == null ? null : PrismObject.fromJson(remote),
        reason: j.string('reason'),
        textOnly: local.deferred != null,
      );
    } else if (id.startsWith('purge/')) {
      _purges.add(wireId(id.substring(6)));
    } else {
      // Preserve future settings, rejection flags and extension state.
      dao.setMeta('legacy/$scope/$id', value);
    }
  }

  void _draft(String raw, Object? value) {
    final draft = value is Json ? value : <String, Object?>{'value': value};
    if (raw == 'native:home' || raw == 'chat:prism:main' || raw == DraftKeys.main) {
      if (_main != null && raw != 'native:home') {
        dao.putDraft('legacy:$raw', draft);
      } else {
        if (_main != null) dao.putDraft('legacy:$_mainKey', _main);
        _main = draft;
        _mainKey = raw;
      }
      return;
    }
    final match = RegExp(r'^work[:/](.+)[:/](\d+)[:/](reply|amend)$').firstMatch(raw);
    final key = match != null
        ? 'work:${match[1]}:v${match[2]}:${match[3]}'
        : raw.startsWith('recover/')
        ? 'work-recovery:${raw.substring(8)}'
        : raw;
    dao.putDraft(key, draft);
    if (raw == 'display' || raw == 'native:collapsed') {
      dao.setMeta('app_prefs', {
        ...?dao.meta<Json>('app_prefs'),
        if (raw == 'display') ...draft else 'collapsed': value,
      });
    }
  }

  void finish() {
    if (_main != null) dao.putDraft(DraftKeys.main, _main);
    dao.setMeta('device_id', _authId ?? _device ?? PrismIds.operationId());
    if (_device != null) dao.setMeta('legacy_device', _device);
    if (_counter > (dao.meta<int>('counter') ?? 0)) dao.setMeta('counter', _counter);
    dao.sql.execute('''UPDATE objects_head SET dirty=1 WHERE local=0 AND id IN
      (SELECT id FROM outbox_targets JOIN outbox_commands USING(op_id) WHERE type!='control')''');
    Purge(dao).install(_purges);
    if (!dao.mobile) {
      dao.sql.execute(r"""UPDATE objects_history SET optimistic=1
        WHERE (id,v) IN (
          SELECT json_extract(c.value,'$.id'),json_extract(c.value,'$.expected')+1
          FROM outbox_commands q,json_each(q.payload_json,'$.changes') c
          WHERE json_extract(c.value,'$.type')!='control')""");
    }
    if (dao.mobile) {
      // 1.3 has no persisted insertion cursor for old logs.
      dao.sql.execute('''DELETE FROM activities WHERE work_id IS NULL AND id NOT IN
        (SELECT id FROM activities WHERE work_id IS NULL ORDER BY at DESC LIMIT 64)''');
    }
    if (!dao.mobile) {
      // 1.3 masked taskbar previews. Keep that protection unless an explicit
      // stored preference already describes the user's choice.
      dao.setMeta('app_prefs', {'thumbnailMask': true, ...?dao.meta<Json>('app_prefs')});
    }
    if (_sources.contains('native') && !dao.mobile) dao.setMeta('cursor', 0);
    dao.setMeta('projection_mode', dao.projection.name);
  }
}
