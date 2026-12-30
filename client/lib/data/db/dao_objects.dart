import 'dart:convert';

import 'package:prism_client/core/clock.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/policy_evaluator.dart';
import 'package:sqlite3/sqlite3.dart';

enum Projection { desktop, android }

enum Resolution { keepLocal, acceptRemote, mergeEdit }

/// All queries share one indexed expression per timeline dimension.
abstract final class NoteDimension {
  static const expressed = 'expressed', occurred = 'occurred', created = 'created';
  static String column(String dimension) => switch (dimension) {
    expressed => r"coalesce(json_extract(data_json,'$.expressed'),created)",
    occurred =>
      r"""coalesce(json_extract(data_json,'$.occurred.start'),json_extract(data_json,'$.occurred'),
       json_extract(data_json,'$.expressed'),created)""",
    created => 'created',
    _ => throw ArgumentError('Unknown note dimension'),
  };
}

final class DataChange {
  DataChange(Iterable<String> ids, Iterable<String> kinds)
    : entityIds = Set.unmodifiable(ids),
      types = Set.unmodifiable(kinds);
  final Set<String> entityIds;
  final Set<String> types;
}

final class BootSnapshot {
  const BootSnapshot(this.prefs, this.draft);
  final Json prefs;
  final Json? draft;
}

typedef Hydration = ({
  List<PrismObject> actions,
  List<MessageObject> messages,
  List<WorkObject> work,
  int questions,
});
typedef Conflict = ({PrismObject local, PrismObject? remote, String? reason, bool textOnly});

abstract final class DraftKeys {
  static const main = 'draft:prism:main';
  static const composer = 'record:new';
  static String chat(String id) => 'chat:$id';
  static String writing(String? day) {
    if (day == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)) return composer;
    final parsed = DateTime.tryParse('${day}T12:00:00Z');
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != day) return composer;
    return '$composer:$day';
  }

  static String work(String id, int v, WorkAction action) {
    if (!PrismIds.isValid(id) ||
        v < 1 ||
        !const {WorkAction.reply, WorkAction.amend}.contains(action)) {
      throw ArgumentError('Invalid work draft');
    }
    return 'work:$id:v$v:${action.name}';
  }
}

Json decodeObject(Object? value) => jsonDecode(value! as String) as Json;

final class ObjectDao {
  ObjectDao(this.db, this.projection, {this.onChange});
  final EncryptedDb db;
  final Projection projection;
  final void Function(DataChange event)? onChange;
  Database get sql => db.handle;
  bool get mobile => projection == Projection.android;
  PolicyEvaluator get policy =>
      PolicyEvaluator((id) => head(id), version: revision, pendingAdoption: _pendingAdoption);

  bool _pendingAdoption(String planId, String? actionId) => sql
      .select(
        r'''SELECT 1 FROM outbox_targets p JOIN outbox_commands c ON c.op_id=p.op_id
      WHERE p.id=? AND json_extract(c.payload_json,'$.adopt')=1
        AND (? IS NULL OR EXISTS (
          SELECT 1 FROM outbox_targets a WHERE a.op_id=p.op_id AND a.id=?))
      LIMIT 1''',
        [planId, actionId, actionId],
      )
      .isNotEmpty;

  final _ids = <String>{}, _types = <String>{};
  void changed(String id, String type) {
    if (onChange == null) return;
    _ids.add(id);
    _types.add(type);
  }

  T write<T>(T Function() action) {
    if (!sql.autocommit) throw StateError('Nested transaction');
    try {
      final result = db.transaction(action);
      if (_types.isNotEmpty) onChange?.call(DataChange(_ids, _types));
      return result;
    } finally {
      _ids.clear();
      _types.clear();
    }
  }

  T? meta<T>(String key) {
    final rows = sql.select('SELECT v FROM sync_meta WHERE k=?', [key]);
    return rows.isEmpty ? null : jsonDecode(rows.single['v']! as String) as T;
  }

  void setMeta(String key, Object? value) {
    if (value == null) {
      sql.execute('DELETE FROM sync_meta WHERE k=?', [key]);
    } else {
      sql.execute('INSERT OR REPLACE INTO sync_meta VALUES(?,?)', [key, jsonEncode(value)]);
    }
  }

  String get deviceId => meta<String>('device_id')!;
  int get cursor => meta<int>('cursor') ?? 0;
  String get purgeAfter => meta<String>('purge_after') ?? '';
  bool purged(String id) => meta<bool>('purged/$id') == true;
  bool get rebuilding => meta<bool>('rebuilding') == true;
  int get pending => sql.select('SELECT count(*) n FROM outbox_commands').single['n']! as int;
  bool get privacyPending =>
      rebuilding ||
      hasConflict('policy') ||
      sql
          .select("SELECT 1 FROM outbox_commands WHERE type IN ('policy','purge') LIMIT 1")
          .isNotEmpty;

  /// No object scan on the fast path.
  BootSnapshot boot() => BootSnapshot(
    frozenJson(meta<Json>('app_prefs') ?? const {}),
    draft(DraftKeys.main, media: false),
  );

  void initialize() {
    final prior = meta<String>('projection_mode');
    if (prior == projection.name && meta<String>('device_id') != null) return;
    write(() {
      if (prior != null && prior != projection.name) {
        clearRemote();
        setMeta('purge_after', '');
      }
      setMeta('projection_mode', projection.name);
      if (meta<String>('device_id') == null) setMeta('device_id', PrismIds.operationId());
    });
  }

  Hydration hydrate(DateTime now, String? zone, {bool includeChat = true}) {
    final clock = PrismClock(zoneId: zone);
    final wall = clock.localize(now);
    final day = DateTime.utc(wall.year, wall.month, wall.day);
    final actions = sql
        .select(
          r'''SELECT * FROM objects_head WHERE type='action' AND deleted=0 AND
      coalesce(json_extract(data_json,'$.start'),json_extract(data_json,'$.deadline'))
        BETWEEN ? AND ? ORDER BY updated DESC''',
          [
            day.subtract(const Duration(days: 1)).toIso8601String(),
            day.add(const Duration(days: 2)).toIso8601String(),
          ],
        )
        .map((r) => _read(r))
        .where((a) {
          final when = DateTime.tryParse(a.data.string('start') ?? a.data.string('deadline') ?? '');
          if (when == null) return false;
          final local = clock.localize(when);
          return local.year == wall.year && local.month == wall.month && local.day == wall.day;
        })
        .where((o) => policy.ownerVisible(o));
    final messages = !includeChat
        ? const <MessageObject>[]
        : sql
              .select(
                r'''SELECT * FROM objects_head WHERE deleted=0 AND type='message'
      AND json_extract(data_json,'$.conversationId')=? ORDER BY created DESC,rowid DESC LIMIT 30''',
                [PrismConstants.mainConversationId],
              )
              .reversed
              .map((r) => _read(r))
              .whereType<MessageObject>()
              .where((m) => policy.ownerVisible(m));
    // Derive the badge and the banner from the same permission-checked set.
    // A page of expired waits must never obscure an older answerable question.
    final questions = sql
        .select(r'''SELECT h.* FROM objects_head h
      WHERE deleted=0 AND type='work' AND json_extract(data_json,'$.status')='waiting'
      AND json_type(data_json,'$.question')='text'
      ORDER BY EXISTS(SELECT 1 FROM outbox_targets t WHERE t.id=h.id),updated DESC,h.rowid DESC''')
        .map((row) => _read(row))
        .whereType<WorkObject>()
        .where((w) => w.actionsAt(now).contains(WorkAction.reply) && policy.canProject(w))
        .toList();
    final active = sql
        .select(r'''SELECT * FROM objects_head WHERE deleted=0 AND type='work'
      AND json_extract(data_json,'$.status') IN ('queued','running','reconciling')
      ORDER BY updated DESC,rowid DESC LIMIT 64''')
        .map((row) => _read(row))
        .whereType<WorkObject>()
        .where((w) => policy.canProject(w));
    return (
      actions: List.unmodifiable(actions),
      messages: List.unmodifiable(messages),
      work: List<WorkObject>.unmodifiable([...questions.take(1), ...active]),
      questions: questions.length,
    );
  }

  PrismObject _read(Row row, {String? mediaOwner}) {
    final value = decodeObject(row['envelope_json']);
    final data = decodeObject(row['data_json']);
    value['data'] = mediaOwner == null ? data : db.media.expand(mediaOwner, data);
    return PrismObject.fromJson(value);
  }

  Iterable<ActionObject> unfinishedActions() => sql
      .select(r"""SELECT * FROM objects_head WHERE type='action' AND deleted=0
        AND coalesce(json_extract(data_json,'$.done'),0)=0""")
      .map((row) => _read(row) as ActionObject);

  List<MessageObject> conversationPage(String id, {required int limit, required int offset}) {
    if (limit < 1 || offset < 0) throw ArgumentError('Invalid page');
    final statement = sql.prepare(r'''SELECT * FROM objects_head WHERE type='message' AND deleted=0
        AND json_extract(data_json,'$.conversationId')=? ORDER BY created DESC,rowid DESC''');
    try {
      final cursor = statement.selectCursor([id]);
      final messages = <MessageObject>[];
      var skip = offset;
      while (messages.length < limit && cursor.moveNext()) {
        final message = _read(cursor.current) as MessageObject;
        if (!policy.ownerVisible(message)) continue;
        if (skip > 0) {
          skip--;
        } else {
          messages.add(message);
        }
      }
      return messages.reversed.toList(growable: false);
    } finally {
      statement.close();
    }
  }

  /// Dates supplied by calendar controls are wall dates. Only instants with
  /// an explicit zone need conversion. Keep a one-day margin in SQL for
  /// offsets, then test each candidate in the requested IANA zone (incl. DST).
  List<({String id, String date, String? conversationId})> datedObjects(
    String type,
    DateTime start,
    DateTime end, {
    required String? zone,
    String dimension = NoteDimension.expressed,
    bool excludeArchived = true,
  }) {
    final stamp = switch (type) {
      'record' => NoteDimension.column(dimension),
      'action' =>
        r"coalesce(json_extract(data_json,'$.start'),json_extract(data_json,'$.deadline'))",
      'message' => NoteDimension.column(NoteDimension.expressed),
      _ => throw ArgumentError('Invalid date source'),
    };
    final active = type == 'record' && excludeArchived
        ? r"AND coalesce(json_extract(data_json,'$.archived'),0)=0"
        : '';
    final chat = type == 'message' ? r"json_extract(data_json,'$.conversationId')" : 'NULL';
    String key(DateTime d) =>
        DateTime.utc(d.year, d.month, d.day).toIso8601String().substring(0, 10);
    final from = key(start), until = key(end);
    final clock = PrismClock(zoneId: zone);
    final absolute = RegExp(r'(?:[zZ]|[+-]\d{2}:?\d{2})$');
    final result = <({String id, String date, String? conversationId})>[];
    final rows = sql.select(
      '''
      SELECT id,author,$stamp AS stamp,$chat AS thread FROM objects_head
      WHERE type='$type' AND deleted=0 $active AND $stamp>=? AND $stamp<?
      ORDER BY stamp DESC,rowid DESC''',
      [
        key(DateTime.utc(start.year, start.month, start.day - 1)),
        key(DateTime.utc(end.year, end.month, end.day + 1)),
      ],
    );
    for (final row in rows) {
      final value = row['stamp'];
      if (value is! String) continue;
      final time = DateTime.tryParse(value);
      if (time == null) continue;
      final date = key(absolute.hasMatch(value) ? clock.localize(time) : time);
      final id = row['id']! as String;
      if (date.compareTo(from) < 0 ||
          date.compareTo(until) >= 0 ||
          row['author'] == 'bot' && visible(id) == null) {
        continue;
      }
      result.add((id: id, date: date, conversationId: row['thread'] as String?));
    }
    return result;
  }

  Iterable<PrismObject> widgetCandidates() => sql
      .select(
        r"""SELECT * FROM objects_head WHERE type IN ('action','direction','record') AND deleted=0 AND local=0
        AND author='user' AND json_extract(data_json,'$.widget')=1 ORDER BY updated DESC,id""",
      )
      .map((row) => _read(row));

  /// Only decode direct relations, their endpoints and the provenance needed
  /// to validate them. No graph hydration or all-note scan at startup.
  Neighborhood neighborhood(
    String id, {
    int offset = 0,
    bool includeList = false,
    bool includeCandidates = false,
  }) {
    final rows = <String, PrismObject>{};
    final needed = <String>{id};
    for (final row in sql.select(
      r"""
      SELECT * FROM objects_head WHERE type='relation' AND deleted=0
      AND (json_extract(data_json,'$.from')=? OR json_extract(data_json,'$.to')=?)""",
      [id, id],
    )) {
      final edge = _read(row);
      rows[edge.id] = edge;
      if (edge.status == 'accepted' || includeCandidates && edge.status == 'candidate') {
        needed.addAll(edge.references().map((r) => r.id));
      }
    }
    final queue = needed.toList();
    for (var i = 0; i < queue.length; i++) {
      final o = head(queue[i]);
      if (o == null || o.deleted) continue;
      rows[o.id] = o;
      for (final ref in o.evidence) {
        if (needed.add(ref.id)) queue.add(ref.id);
      }
    }
    return GraphBuilder.build(
      id,
      rows.values,
      offset: offset,
      includeList: includeList,
      includeCandidates: includeCandidates,
      evaluator: policy,
    );
  }

  PrismObject? head(String id, {bool media = false}) {
    final rows = sql.select('SELECT * FROM objects_head WHERE id=?', [id]);
    return rows.isEmpty ? null : _read(rows.single, mediaOwner: media ? 'head/$id' : null);
  }

  PrismObject? visible(String id) {
    final o = head(id);
    return policy.ownerVisible(o) ? o : null;
  }

  PrismObject? revision(String id, int v, {bool media = false}) {
    final rows = sql.select('SELECT * FROM objects_history WHERE id=? AND v=?', [id, v]);
    return rows.isEmpty ? null : _read(rows.single, mediaOwner: media ? 'rev/$id/$v' : null);
  }

  List<PrismObject> history(String id, {int limit = 50, int offset = 0}) => sql
      .select('SELECT * FROM objects_history WHERE id=? ORDER BY v DESC LIMIT ? OFFSET ?', [
        id,
        limit,
        offset,
      ])
      .map((r) => _read(r))
      .toList(growable: false);

  List<PrismObject> list(String type, {int limit = 64, int offset = 0}) {
    if (limit < 1 || limit > 1000 || offset < 0) throw ArgumentError('Invalid page');
    return sql
        .select(
          '''SELECT * FROM objects_head WHERE type=? AND deleted=0
        ORDER BY updated DESC,id LIMIT ? OFFSET ?''',
          [type, limit, offset],
        )
        .map((r) => _read(r))
        .where((o) => policy.ownerVisible(o))
        .toList(growable: false);
  }

  bool dirty(String id) =>
      sql.select('SELECT 1 FROM objects_head WHERE id=? AND dirty=1', [id]).isNotEmpty;

  void _indexSources(PrismObject o, int revision) {
    sql.execute('DELETE FROM object_sources WHERE owner=? AND revision=?', [o.id, revision]);
    if (o.deleted) return;
    for (final source in o.references().map((r) => r.id).toSet()) {
      sql.execute('INSERT INTO object_sources VALUES(?,?,?)', [o.id, revision, source]);
    }
  }

  void putHead(PrismObject o, {bool dirty = false}) {
    final data = db.media.pack('head/${o.id}', o.data);
    final envelope = {...o.toJson()}..remove('data');
    sql.execute(
      '''INSERT INTO objects_head VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET type=excluded.type,v=excluded.v,author=excluded.author,
      local=excluded.local,deleted=excluded.deleted,created=excluded.created,updated=excluded.updated,
      data_json=excluded.data_json,refs_json=excluded.refs_json,deferred_json=excluded.deferred_json,
      envelope_json=excluded.envelope_json,dirty=excluded.dirty''',
      [
        o.id,
        o.type,
        o.v,
        o.author,
        o.local ? 1 : 0,
        o.deleted ? 1 : 0,
        o.created,
        o.updated,
        jsonEncode(data),
        jsonEncode(envelope['refs']),
        jsonEncode(envelope['deferred']),
        jsonEncode(envelope),
        dirty ? 1 : 0,
      ],
    );
    _indexSources(o, 0);
    changed(o.id, o.type);
  }

  void putHistory(PrismObject o, {bool optimistic = false, bool recovery = false}) {
    // Schema revisions are the reference-field dictionary for existing
    // entries. A deliberate soft delete also retains its one pre-image on
    // heads-v1, without turning normal sync into a full-history projection.
    if (mobile && !o.local && o.type != 'schema' && !recovery) return;
    final data = db.media.pack('rev/${o.id}/${o.v}', o.data);
    final envelope = {...o.toJson()}..remove('data');
    sql.execute('INSERT OR REPLACE INTO objects_history VALUES(?,?,?,?,?,?,?,?,?)', [
      o.id,
      o.v,
      o.author,
      o.updated,
      jsonEncode(data),
      jsonEncode(envelope['refs']),
      jsonEncode(envelope),
      o.local ? 1 : 0,
      optimistic ? 1 : 0,
    ]);
    _indexSources(o, o.v);
  }

  void dropOptimisticHistory(String id) {
    for (final row in sql.select('SELECT v FROM objects_history WHERE id=? AND optimistic=1', [
      id,
    ])) {
      db.media.unlink('rev/$id/${row['v']}');
    }
    sql.execute('DELETE FROM objects_history WHERE id=? AND optimistic=1', [id]);
  }

  void removeHead(String id) {
    final old = head(id);
    if (old == null) return;
    db.media.unlink('head/$id');
    sql.execute('DELETE FROM objects_head WHERE id=?', [id]);
    changed(id, old.type);
  }

  void clearRemote() {
    for (final row in sql.select('SELECT id,type FROM objects_head WHERE local=0 AND dirty=0')) {
      final id = row['id']! as String;
      db.media.unlink('head/$id');
      changed(id, row['type']! as String);
    }
    // The reverse source index of a local recovery copy must survive a
    // heads-v1 rebuild. A later erasure of one of its sources still needs to
    // detach that source from both the pre-image and encrypted backup.
    const disposable = r'''local=0 AND (id,v) NOT IN (
      SELECT substr(k,14),json_extract(v,'$.envelope.v') FROM sync_meta
      WHERE k GLOB 'trash_backup/*' AND json_type(v,'$.envelope.v')='integer')''';
    for (final row in sql.select('SELECT id,v FROM objects_history WHERE $disposable')) {
      db.media.unlink('rev/${row['id']}/${row['v']}');
    }
    db.media.forgetDownloads();
    for (final row in sql.select("SELECT k FROM sync_meta WHERE k GLOB 'shadow/*'")) {
      db.media.unlink(row['k']! as String);
    }
    sql.execute("DELETE FROM sync_meta WHERE k GLOB 'shadow/*'");
    sql.execute('DELETE FROM objects_history WHERE $disposable');
    sql.execute('DELETE FROM objects_head WHERE local=0 AND dirty=0');
    sql.execute('DELETE FROM activities');
    setMeta('cursor', 0);
    setMeta('rebuilding', true);
    changed('projection', 'sync');
  }

  Json? draft(String key, {bool media = true}) {
    final rows = sql.select('SELECT content_json FROM drafts WHERE key=?', [key]);
    if (rows.isEmpty) return null;
    final value = decodeObject(rows.single['content_json']);
    return frozenJson(media ? db.media.expand('draft/$key', value) : value);
  }

  void putDraft(String key, Json? value) {
    if (key.startsWith('work:') &&
        !RegExp(r'^work:[a-zA-Z0-9_:.-]+:v[1-9]\d*:(reply|amend)$').hasMatch(key)) {
      throw ArgumentError('Invalid work draft key');
    }
    if (value == null) {
      db.media.unlink('draft/$key');
      sql.execute('DELETE FROM drafts WHERE key=?', [key]);
    } else {
      final packed = db.media.pack('draft/$key', value, retainPlaceholders: true);
      sql.execute('INSERT OR REPLACE INTO drafts VALUES(?,?,?)', [
        key,
        jsonEncode(packed),
        DateTime.now().millisecondsSinceEpoch,
      ]);
    }
    changed(key, 'draft');
  }

  void putActivity(Activity event) {
    sql.execute('INSERT OR REPLACE INTO activities VALUES(?,?,?,?,?,?)', [
      event.id,
      event.operationId,
      event.workId,
      event.runId,
      event.at,
      jsonEncode(event),
    ]);
    changed(event.id, 'activity');
  }

  void trimActivities() {
    if (mobile) {
      sql.execute('''DELETE FROM activities WHERE work_id IS NULL AND rowid NOT IN
      (SELECT rowid FROM activities WHERE work_id IS NULL ORDER BY rowid DESC LIMIT 64)''');
    }
  }

  List<Activity> activities({String? workId, int limit = 64, int offset = 0}) => sql
      .select(
        '''SELECT payload_json FROM activities WHERE (? IS NULL OR work_id=?)
      ORDER BY at DESC,rowid DESC LIMIT ? OFFSET ?''',
        [workId, workId, limit, offset],
      )
      .map((r) => Activity(decodeObject(r['payload_json'])))
      .toList(growable: false);

  bool hasConflict(String id) => sql.select('SELECT 1 FROM conflicts WHERE id=?', [id]).isNotEmpty;

  Conflict? conflict(String id, {bool media = false}) {
    final rows = sql.select('SELECT * FROM conflicts WHERE id=?', [id]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    final value = <String, Object?>{
      'local': decodeObject(row['local_json']),
      'remote': jsonDecode(row['remote_json']! as String),
    };
    if (media) db.media.expand('conflict/$id', value);
    final remote = value.mapAt('remote');
    return (
      local: PrismObject.fromJson(value.mapAt('local')!),
      remote: remote == null ? null : PrismObject.fromJson(remote),
      reason: row['reason'] as String?,
      textOnly: row['text_only'] == 1,
    );
  }

  void putConflict(
    PrismObject local,
    PrismObject? remote, {
    String? reason,
    bool textOnly = false,
  }) {
    final value = db.media.pack('conflict/${local.id}', {
      'local': local.toJson(),
      'remote': remote?.toJson(),
    });
    sql.execute('INSERT OR REPLACE INTO conflicts VALUES(?,?,?,?,?,?)', [
      local.id,
      jsonEncode(value['local']),
      jsonEncode(value['remote']),
      DateTime.now().millisecondsSinceEpoch,
      reason,
      textOnly ? 1 : 0,
    ]);
    changed(local.id, 'conflict');
  }

  void clearConflict(String id) {
    db.media.unlink('conflict/$id');
    sql.execute('DELETE FROM conflicts WHERE id=?', [id]);
    changed(id, 'conflict');
  }

  // An adoption can reconcile several works, including a later question
  // whose evidence still points to an earlier work's plan or moved action.
  Iterable<String> _adoptionWorkTargets(List<Json> changes) sync* {
    final owners = <String>{};
    final plans = <String, int>{}, moves = <String, int>{};
    for (final change in changes) {
      final previous = change.number('expected') ?? 0;
      if (previous < 1) continue;
      final id = change.string('id')!;
      if (change['type'] == 'action') {
        moves[id] = previous;
      } else if (change['type'] == 'artifact' && change.mapAt('data')?['status'] == 'adopted') {
        plans[id] = previous;
        final owner = head(id)?.data.string('workId') ?? change.mapAt('data')?.string('workId');
        if (owner != null) owners.add(owner);
      }
    }
    if (plans.isEmpty && moves.isEmpty) return;
    final rows = sql.select("SELECT * FROM objects_head WHERE type='work' AND deleted=0");
    for (final row in rows) {
      final work = _read(row) as WorkObject;
      if (owners.contains(work.id) ||
          work.evidence.any((r) => r.v != null && (plans[r.id] == r.v || moves[r.id] == r.v)) ||
          plans.entries.any((p) => work.waitsForPlan(p.key, version: p.value))) {
        yield work.id;
      }
    }
  }

  void enqueue(Json command, {int? order}) {
    final op = command['id']! as String;
    final changes = command.list<Json>('changes');
    final first = changes.firstOrNull;
    final type = command['purge'] != null
        ? 'purge'
        : changes.any((c) => c['type'] == 'policy')
        ? 'policy'
        : first!['type'];
    final target =
        command['purge'] ?? (type == 'control' ? first!.mapAt('data')!['workId'] : first!['id']);
    final packed = db.media.pack('out/$op', command);
    final previous = meta<int>('counter') ?? 0;
    final time = DateTime.now().microsecondsSinceEpoch;
    final next = order ?? (time > previous ? time : previous + 1);
    setMeta('counter', next > previous ? next : previous);
    sql.execute('INSERT INTO outbox_commands VALUES(?,?,?,?,?,?,?,NULL)', [
      op,
      target,
      type,
      first?['expected'],
      jsonEncode(packed),
      next,
      'queued',
    ]);
    final targets = <String>{
      for (final c in changes)
        (c['type'] == 'control' ? c.mapAt('data')!.string('workId') : c.string('id'))!,
    };
    if (command['adopt'] == true) {
      for (final workId in _adoptionWorkTargets(changes)) {
        targets.add(workId);
        changed(workId, 'work');
      }
    }
    for (final id in targets) {
      sql.execute('INSERT OR IGNORE INTO outbox_targets VALUES(?,?)', [op, id]);
    }
    changed(op, 'outbox');
  }

  Json? command(String op, {bool media = true}) {
    final rows = sql.select('SELECT payload_json FROM outbox_commands WHERE op_id=?', [op]);
    if (rows.isEmpty) return null;
    final value = decodeObject(rows.single['payload_json']);
    return media ? db.media.expand('out/$op', value) : value;
  }

  Json? nextCommand() {
    final blocked = hasConflict('policy');
    final rows = sql.select(
      '''SELECT op_id FROM outbox_commands WHERE state='queued'
      AND (?=0 OR type='purge')
      ORDER BY CASE type WHEN 'purge' THEN 0 WHEN 'policy' THEN 1 ELSE 2 END,created_at,rowid LIMIT 1''',
      [blocked ? 1 : 0],
    );
    return rows.isEmpty ? null : command(rows.single['op_id']! as String);
  }

  bool pendingFor(String id) =>
      sql.select('SELECT 1 FROM outbox_targets WHERE id=? LIMIT 1', [id]).isNotEmpty;

  void dequeue(String op) {
    db.media.unlink('out/$op');
    sql.execute('DELETE FROM outbox_commands WHERE op_id=?', [op]);
    changed(op, 'outbox');
  }
}
