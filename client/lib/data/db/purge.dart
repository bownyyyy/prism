import 'dart:convert';

import 'package:prism_client/core/constants.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/domain/models/prism_object.dart';

/// Local fences carry no content. A reverse dependency index finds the affected
/// revision closure without decoding every note or attachment in the vault.
final class Purge {
  const Purge(this.dao);
  final ObjectDao dao;

  void erase(String id) => dao.write(() {
    final old = dao.head(id);
    if (old == null || const {PrismConstants.mainConversationId, 'policy', 'soul'}.contains(id)) {
      throw StateError('不能删除这份资料');
    }
    _erase([old]);
  });

  /// Erase the entire current trash in one transaction, independent of paging.
  int emptyTrash() => dao.write(() {
    final notes = [
      for (final row in dao.sql.select(
        "SELECT id FROM objects_head WHERE type='record' AND deleted=1",
      ))
        if (dao.head(row['id']! as String) case final PrismObject note)
          if (note.softDeleted && !dao.purged(note.id)) note,
    ];
    if (notes.any((note) => dao.hasConflict(note.id))) throw StateError('请先处理冲突');
    _erase(notes);
    return notes.length;
  });

  void _erase(List<PrismObject> objects) {
    for (final o in objects) {
      if (o.local) dao.setMeta('private/${o.id}', true);
    }
    install(objects.map((o) => o.id), localRequest: true);
    for (final o in objects) {
      if (!o.local) dao.enqueue({'id': PrismIds.operationId(), 'purge': o.id});
    }
  }

  /// Caller commits this and both cursors in one transaction. Local-only rows
  /// survive a remote projection reset even in the event of an id collision.
  Set<String> install(Iterable<String> markers, {bool localRequest = false}) {
    final roots = <String>{};
    for (final id in markers) {
      if (!PrismIds.isValid(id) || id == PrismConstants.mainConversationId) {
        throw const FormatException('Invalid erasure marker');
      }
      if (dao.purged(id)) continue;
      if (!localRequest && dao.head(id)?.local == true) continue;
      dao.setMeta('purged/$id', true);
      roots.add(id);
    }
    if (roots.isEmpty) return const {};
    final removed = {...roots};
    removed.addAll(_orphanedAttachments(roots));
    final blocked = <(String, int)>{};
    final revisions = <(String, int), PrismObject>{};
    final heads = <String, int>{};
    final dependents = <String, List<(SourceRef, PrismObject)>>{};
    void collect(PrismObject o) {
      // A device-private saved note survives a remote chat purge, but its
      // stale source pointers must disappear from both head and history.
      final saved =
          o.type == 'record' && o.author == 'user' && o.data['sourceConversationId'] != null;
      if (o.deleted || roots.contains(o.id) || !localRequest && o.local && !saved) return;
      revisions[(o.id, o.v)] = o;
      for (final r in o.references()) {
        (dependents[r.id] ??= []).add((r, o));
      }
    }

    final rootJson = jsonEncode(removed.toList());
    for (final table in ['objects_history', 'objects_head']) {
      for (final row in dao.sql.select(
        '''
        WITH RECURSIVE affected(id) AS (
          SELECT value FROM json_each(?) UNION
          SELECT s.owner FROM object_sources s JOIN affected a ON s.source=a.id
        )
        SELECT envelope_json,data_json FROM $table WHERE id IN affected
          AND id NOT IN (SELECT value FROM json_each(?))''',
        [rootJson, rootJson],
      )) {
        final wire = decodeObject(row['envelope_json']);
        if (table == 'objects_head') heads[wire['id']! as String] = wire['v']! as int;
        if (roots.contains(wire['id'])) continue;
        collect(PrismObject.fromJson({...wire, 'data': decodeObject(row['data_json'])}));
      }
    }
    bool missing(SourceRef r) => removed.contains(r.id) || blocked.contains((r.id, r.v));
    final queue = removed.toList();
    for (var i = 0; i < queue.length; i++) {
      for (final (r, o) in dependents[queue[i]] ?? const <(SourceRef, PrismObject)>[]) {
        if (!missing(r) || blocked.contains((o.id, o.v))) continue;
        final derived =
            o.author != 'user' ||
            const {'work', 'relation'}.contains(o.type) ||
            o.type == 'message' && roots.contains(o.data['conversationId']) ||
            o.type == 'artifact' &&
                o.data['kind'] == 'note_proposal' &&
                roots.contains(o.data['conversationId']) ||
            o.type == 'action' && o.data['sourceClause'] != null && o.data['manual'] != true;
        if (!derived) continue;
        blocked.add((o.id, o.v));
        if (heads[o.id] == o.v) removed.add(o.id);
        queue.add(o.id);
      }
    }

    for (final id in removed) {
      dao.removeHead(id);
      dao.clearConflict(id);
      dao.db.media.forgetDownloads(id);
      dao.db.media.unlink('shadow/$id');
      dao.setMeta('shadow/$id', null);
      dao.setMeta('trash_backup/$id', null);
      dao.setMeta('adopted-note/$id', null);
      if (dao.draft(DraftKeys.chat(id), media: false) != null) {
        dao.putDraft(DraftKeys.chat(id), null);
      }
      dao.sql.execute('DELETE FROM legacy_alarms WHERE id=? OR id=?', [id, 'action:$id']);
      for (final row in dao.sql.select('SELECT v FROM objects_history WHERE id=?', [id])) {
        dao.db.media.unlink('rev/$id/${row['v']}');
      }
      dao.sql.execute('DELETE FROM objects_history WHERE id=?', [id]);
    }
    final inherited = <String, PrismObject>{};
    for (final key in blocked) {
      final (id, v) = key;
      final o = revisions[key]!;
      if (dao.meta<Json>('trash_backup/$id')?.mapAt('envelope')?['v'] == v) {
        dao.setMeta('trash_backup/$id', null);
      }
      if (o.author == 'bot' && (inherited[id]?.v ?? 0) < v) inherited[id] = o;
      dao.db.media.unlink('rev/$id/$v');
      dao.sql.execute('DELETE FROM objects_history WHERE id=? AND v=?', [id, v]);
    }
    // A person's later independent rewrite remains theirs. Do not retain
    // unchanged text copied from a redacted assistant revision.
    for (final o in revisions.values) {
      if (removed.contains(o.id) || blocked.contains((o.id, o.v)) || o.author != 'user') continue;
      final inheritedRow = inherited[o.id];
      if (!o.references().any(missing) && inheritedRow == null) continue;
      PrismObject stripped(PrismObject value) => _detach(
        value,
        missing,
        inheritedRow != null && inheritedRow.v < value.v ? inheritedRow : null,
      );
      if (heads[o.id] == o.v) {
        dao.putHead(stripped(dao.head(o.id, media: true)!), dirty: dao.dirty(o.id));
      }
      final historical = dao.revision(o.id, o.v, media: true);
      if (historical != null) {
        final optimistic =
            dao.sql.select('SELECT optimistic FROM objects_history WHERE id=? AND v=?', [
              o.id,
              o.v,
            ]).single['optimistic'] ==
            1;
        final clean = stripped(historical);
        dao.putHistory(clean, optimistic: optimistic, recovery: true);
        final backup = dao.meta<Json>('trash_backup/${o.id}');
        if (backup != null && backup.mapAt('envelope')?['v'] == o.v) {
          dao.setMeta('trash_backup/${o.id}', {...backup, 'envelope': clean.toJson()});
        }
      }
    }
    for (final row in dao.sql.select('SELECT id,payload_json FROM activities')) {
      final event = decodeObject(row['payload_json']);
      if (removed.contains(event['targetId']) ||
          removed.contains(event['workId']) ||
          blocked.contains((event['targetId'], event['after'])) ||
          event.list<Json>('refs').map(SourceRef.fromJson).any(missing)) {
        dao.sql.execute('DELETE FROM activities WHERE id=?', [row['id']]);
        dao.changed(row['id']! as String, 'activity');
      }
    }
    _cleanPending(removed, missing, inherited);
    for (final row in dao.sql.select('SELECT id FROM conflicts')) {
      final id = row['id']! as String;
      final c = dao.conflict(id, media: true)!;
      if (c.local.references().any(missing) || (c.remote?.references().any(missing) ?? false)) {
        if (c.local.author != 'user' || c.local.type == 'relation') {
          dao.clearConflict(id);
        } else {
          dao.putConflict(
            _detach(c.local, missing, null),
            dao.head(id, media: true),
            reason: c.reason,
            textOnly: c.textOnly,
          );
        }
      }
    }
    // Draft text is private. Detach removed sources without dropping unrelated
    // or in-progress writing when the phone clears its projection.
    for (final row in dao.sql.select('SELECT key,content_json FROM drafts')) {
      final key = row['key']! as String;
      final d = decodeObject(row['content_json']);
      var altered = false;
      for (final field in ['replyTo', 'source', 'file']) {
        final v = d[field];
        final id = v is Json ? (v['id'] ?? v.mapAt('ref')?['id']) : v;
        if (removed.contains(id)) {
          d.remove(field);
          altered = true;
        }
      }
      if (altered) dao.putDraft(key, d);
    }
    return removed;
  }

  Set<String> _orphanedAttachments(Set<String> roots) {
    final messages = dao.sql
        .select(
          r'''
      SELECT id FROM objects_head WHERE type='message' AND deleted=0
        AND (id IN (SELECT value FROM json_each(?)) OR
         json_extract(data_json,'$.conversationId') IN (SELECT value FROM json_each(?)))''',
          [jsonEncode(roots.toList()), jsonEncode(roots.toList())],
        )
        .map((r) => r['id']! as String)
        .toSet();
    if (messages.isEmpty) return {};
    final candidates = dao.sql.select(
      '''SELECT DISTINCT source FROM object_sources s
      JOIN objects_head h ON h.id=s.source AND h.type='attachment' AND h.deleted=0 AND h.local=0
      WHERE s.owner IN (SELECT value FROM json_each(?))''',
      [jsonEncode(messages.toList())],
    );
    return {
      for (final c in candidates)
        if (dao.sql
            .select(
              '''SELECT 1 FROM object_sources s
          JOIN objects_head h ON h.id=s.owner WHERE s.source=? AND h.author='user'
          AND s.owner NOT IN (SELECT value FROM json_each(?)) LIMIT 1''',
              [c['source'], jsonEncode(messages.toList())],
            )
            .isEmpty)
          c['source']! as String,
    };
  }

  void _cleanPending(
    Set<String> removed,
    bool Function(SourceRef) missing,
    Map<String, PrismObject> inherited,
  ) {
    for (final row in dao.sql.select('SELECT op_id,created_at FROM outbox_commands')) {
      final op = row['op_id']! as String;
      final projected = dao.command(op, media: false)!;
      if (projected['purge'] != null ||
          !projected.list<Json>('changes').any((c) {
            if (removed.contains(c['id']) ||
                inherited.containsKey(c['id']) ||
                removed.contains(c.mapAt('data')?['workId'])) {
              return true;
            }
            return PrismObject.fromJson({
              ...c,
              'v': (c.number('expected') ?? 0) + 1,
            }).references().any(missing);
          })) {
        continue;
      }
      final command = dao.command(op)!;
      var changed = false;
      final surviving = <Json>[];
      for (final c in command.list<Json>('changes')) {
        final data = c.mapAt('data')!;
        if (removed.contains(c['id']) || removed.contains(data['workId'])) {
          changed = true;
          continue;
        }
        final obj = PrismObject.fromJson({...c, 'v': (c.number('expected') ?? 0) + 1});
        final prior = inherited[obj.id];
        if (!obj.references().any(missing) && (prior == null || prior.v >= obj.v)) {
          surviving.add(c);
          continue;
        }
        changed = true;
        final detached = _detach(obj, missing, prior != null && prior.v < obj.v ? prior : null);
        surviving.add({
          ...c,
          'data': detached.data,
          'refs': detached.toJson()['refs'],
          'operationId': PrismIds.operationId(),
        });
      }
      if (!changed) continue;
      dao.dequeue(op);
      if (surviving.isNotEmpty) {
        dao.enqueue({
          ...command,
          'changes': surviving,
          'id': PrismIds.operationId(),
        }, order: row['created_at']! as int);
      }
    }
  }

  static PrismObject _detach(
    PrismObject o,
    bool Function(SourceRef) missing,
    PrismObject? inherited,
  ) {
    final data = {...o.data};
    final wire = {...o.toJson(), 'data': data};
    for (final fields in [wire, data]) {
      if (fields['refs'] != null) {
        fields['refs'] = [
          for (final r in fields.list<Json>('refs'))
            if (!missing(SourceRef.fromJson(r))) r,
        ];
      }
    }
    if (o.type == 'message' && data['attachments'] != null) {
      bool kept(Object? slot) {
        final id = slot is Json ? (slot['id'] ?? slot.mapAt('ref')?['id']) : slot;
        return id is! String || !missing(SourceRef(id));
      }

      data['attachments'] = data.list<Object?>('attachments').where(kept).toList();
    }
    if (data['members'] != null) {
      data['members'] = [
        for (final id in data.list<String>('members'))
          if (!missing(SourceRef(id))) id,
      ];
    }
    for (final k in [
      'sourceId',
      'sourceConversationId',
      'contextId',
      'topicId',
      'questionId',
      'directionId',
      'preparationFor',
      'replyTo',
      'viewId',
      'targetId',
      'workId',
      'conversationId',
    ]) {
      if (data[k] is String && missing(SourceRef(data[k]! as String))) {
        data.remove(k);
        if (k == 'sourceId') data.remove('sourceClause');
      }
    }
    if (inherited != null) {
      for (final k in [
        'title',
        'text',
        'exception',
        'reason',
        'slots',
        'photo',
        'photos',
        'files',
        'quote',
        'source',
      ]) {
        if (data[k] != null && jsonEncode(data[k]) == jsonEncode(inherited.data[k])) data.remove(k);
      }
    }
    return PrismObject.fromJson(wire);
  }
}
