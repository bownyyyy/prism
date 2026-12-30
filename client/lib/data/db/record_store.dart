part of 'local_store.dart';

const _softDeleteTypes = {'record', 'action', 'collection', ...paperTypes};
const _recordMetadata = {'origin', 'just', 'archived', 'pinned', 'widget'};

typedef ObjectTarget = ({String id, String type, int expected});

/// Only revision tokens leave the worker. Undo cannot supply an arbitrary
/// previous body or accidentally restore a newer deletion of the same note.
typedef DeleteResult = ({int count, List<ObjectTarget> undo});

extension RecordStore on LocalStore {
  /// Downloads occur before entering the transaction. Verify the exact head
  /// and counts again before writing a full revision or a recovery snapshot.
  PrismObject _materializeMedia(PrismObject current, Json? payload) {
    final deferred = current.deferred;
    if (deferred == null) return current;
    if (payload == null ||
        payload['id'] != current.id ||
        payload['v'] != current.v ||
        dao.dirty(current.id) ||
        (payload['photo'] == null ? 0 : 1) + payload.list<String>('photos').length !=
            deferred.images ||
        payload.list<Json>('files').length != deferred.files ||
        payload.list<Json>('files').any((f) => f['url'] is! String)) {
      throw const StaleRevision();
    }
    final wire = {...current.toJson()}..remove('deferred');
    wire['data'] = {
      ...current.data,
      for (final key in ['photo', 'photos', 'files'])
        if (payload[key] != null) key: payload[key],
    };
    final full = PrismObject.fromJson(wire);
    dao.putHead(full);
    return full;
  }

  RecordObject updateRecord(
    String id,
    int expected,
    Json fields, {
    Json? media,
    int? removeAttachment,
  }) {
    if (fields.isEmpty && removeAttachment == null ||
        fields.keys.any(
          (k) =>
              !_recordMetadata.contains(k) &&
              !const {'text', 'title', 'occurred', 'expressed', 'quote', 'source'}.contains(k),
        )) {
      throw ArgumentError('Invalid note edit');
    }
    if (removeAttachment == null && fields.keys.every(_recordMetadata.contains)) {
      editRecordMetadata([Edit('record', fields, id: id, expected: expected)], {id: ?media});
      return dao.head(id)! as RecordObject;
    }
    return dao.write(() {
      final head = dao.head(id, media: true);
      if (head is! RecordObject || head.v != expected || !dao.policy.ownerVisible(head)) {
        throw const StaleRevision();
      }
      final full = _materializeMedia(head, media);
      final next = {...full.data, ...fields};
      if (removeAttachment != null) removeAttachmentAt(next, removeAttachment);
      return _save(
            [Edit('record', next, id: id, expected: expected, replaceMedia: true)],
            now: DateTime.now(),
            restoreExact: true,
          ).single
          as RecordObject;
    });
  }

  RecordObject restoreNoteRevision(
    String id,
    int target,
    int expected, {
    Json? media,
    PrismObject? fetched,
  }) => dao.write(() {
    final head = dao.visible(id);
    final previous = dao.revision(id, target, media: true);
    final old = previous == null || previous.deferred != null ? fetched : previous;
    if (head is! RecordObject ||
        head.v != expected ||
        target >= expected ||
        old is! RecordObject ||
        old.id != id ||
        old.v != target ||
        old.local != head.local ||
        old.deleted ||
        old.deferred != null ||
        !dao.policy.ownerVisible(old)) {
      throw const StaleRevision();
    }
    _materializeMedia(head, media);
    return _save([_restoreEdit(head, old)], now: DateTime.now(), restoreExact: true).single
        as RecordObject;
  });

  Edit _restoreEdit(PrismObject head, PrismObject old) => Edit(
    head.type,
    // Explicitly restore the implicit unlocked state of legacy memories.
    // Otherwise the server interprets the restored text as an owner correction.
    old is MemoryObject ? {...old.data, 'ownerLocked': old.ownerLocked} : old.data,
    id: head.id,
    expected: head.v,
    local: head.local,
    refs: old.refs,
    replaceMedia: true,
  );

  DeleteResult softDelete(List<ObjectTarget> targets, Map<String, Json> media) =>
      dao.write(() => _softDelete(targets, media));

  // Schedule undo uses the same trash backups and alarm cancellation inside
  // the transaction that restores moved actions.
  DeleteResult _softDelete(
    List<ObjectTarget> targets,
    Map<String, Json> media, {
    List<Edit> restoreMoves = const [],
  }) {
    final now = DateTime.now().toUtc();
    final undo = <ObjectTarget>[];
    final edits = [...restoreMoves];
    final restoreExact = restoreMoves.isNotEmpty;
    final seen = <String>{};
    void flush() {
      if (edits.isEmpty) return;
      _save(edits, now: now, restoreExact: restoreExact);
      edits.clear();
    }

    for (final target in targets) {
      final id = target.id;
      var current = dao.head(id, media: true);
      if (current == null ||
          !seen.add(id) ||
          !_softDeleteTypes.contains(current.type) ||
          current.type != target.type ||
          current.v != target.expected ||
          !dao.policy.ownerVisible(current) ||
          dao.hasConflict(id) ||
          dao.purged(id)) {
        throw const StaleRevision();
      }
      current = _materializeMedia(current, media[id]);
      final previous = dao.revision(id, current.v);
      if (previous == null || previous.deferred != null) {
        dao.putHistory(current, recovery: true, optimistic: dao.dirty(id));
      }
      final group = [Edit(current.type, const {}, id: id, expected: current.v, deleted: true)];
      final reminders = <Json>[];
      if (current is ActionObject) {
        // The protocol permits only the device that owns the alarm to edit it.
        for (final row in dao.sql.select(
          r'''
          SELECT id FROM objects_head WHERE type='reminder' AND deleted=0
            AND json_extract(data_json,'$.deviceId')=?
            AND json_extract(data_json,'$.targetId')=?
            AND json_extract(data_json,'$.status') IN ('pending','scheduled','approximate')
        ''',
          [dao.deviceId, id],
        )) {
          final alarm = dao.head(row['id']! as String)! as ReminderObject;
          reminders.add({'id': alarm.id, 'v': alarm.v + 1, 'status': alarm.status});
          group.add(
            Edit(
              'reminder',
              {if (restoreExact) ...alarm.data, 'status': 'cancelled'},
              id: alarm.id,
              expected: alarm.v,
            ),
          );
        }
      }
      // Never split an action from its reminders. An arbitrarily long
      // selection still commits atomically in one local transaction.
      if (edits.length + group.length > 128) flush();
      edits.addAll(group);
      dao.setMeta('trash_backup/$id', {
        'envelope': current.toJson(),
        'deletedAt': now.toIso8601String(),
        if (reminders.isNotEmpty) 'reminders': reminders,
      });
      undo.add((id: id, type: current.type, expected: current.v + 1));
    }
    flush();
    return (count: undo.length, undo: List<ObjectTarget>.unmodifiable(undo));
  }

  /// Ignore backups from a different deletion, location or redacted branch.
  /// Desktop can also recover a tombstone received from another device.
  ({PrismObject? previous, String deletedAt, List<Json> reminders}) recovery(
    PrismObject head, {
    bool media = false,
  }) {
    if (!head.softDeleted || dao.purged(head.id)) throw const StaleRevision();
    bool valid(PrismObject o) =>
        o.id == head.id &&
        o.type == head.type &&
        o.local == head.local &&
        o.v < head.v &&
        // A heads-only phone may still have a *different* deletion's
        // pre-image, with intermediate edits only present on the server.
        (!dao.mobile || head.local || o.v == head.v - 1) &&
        !o.deleted &&
        o.deferred == null &&
        dao.policy.ownerVisible(o);
    if (!media) {
      // A header is enough for the trash list. Avoid decoding up to 12 MB
      // of embedded image/file data per row when the pre-image is indexed.
      final prior = dao.revision(head.id, head.v - 1);
      if (prior != null && valid(prior)) {
        return (previous: prior, deletedAt: head.updated, reminders: const <Json>[]);
      }
    }
    final backup = dao.meta<Json>('trash_backup/${head.id}');
    final envelope = backup?.mapAt('envelope');
    if (envelope != null && envelope['v'] == head.v - 1) {
      final saved = PrismObject.fromJson(envelope);
      if (valid(saved)) {
        return (
          previous: saved,
          deletedAt: backup!.string('deletedAt') ?? head.updated,
          reminders: backup.list<Json>('reminders'),
        );
      }
    }
    for (final row in dao.sql.select(
      r'''
      SELECT v FROM objects_history WHERE id=? AND v<? AND local=?
        AND coalesce(json_extract(envelope_json,'$.deleted'),0)=0
        AND coalesce(json_extract(envelope_json,'$.purged'),0)=0
        AND coalesce(json_extract(envelope_json,'$.redacted'),0)=0
      ORDER BY v DESC
    ''',
      [head.id, head.v, head.local ? 1 : 0],
    )) {
      final old = dao.revision(head.id, row['v']! as int, media: media);
      if (old != null && valid(old)) {
        return (previous: old, deletedAt: head.updated, reminders: const <Json>[]);
      }
    }
    return (previous: null, deletedAt: head.updated, reminders: const <Json>[]);
  }

  List<PrismObject> restoreDeleted(
    List<ObjectTarget> targets, {
    Map<(String, int), PrismObject> fetched = const {},
  }) => dao.write(() {
    final result = <PrismObject>[];
    for (final target in targets) {
      final head = dao.head(target.id);
      if (head == null ||
          head.v != target.expected ||
          head.type != target.type ||
          !_softDeleteTypes.contains(head.type)) {
        throw const StaleRevision();
      }
      final backup = recovery(head, media: true);
      final old = backup.previous ?? fetched[(head.id, head.v - 1)];
      if (old == null ||
          old.id != head.id ||
          old.type != head.type ||
          old.local != head.local ||
          old.deferred != null ||
          backup.previous == null && old.v != head.v - 1 ||
          !dao.policy.ownerVisible(old)) {
        throw const StaleRevision();
      }
      // Restore each object and its own alarms together. Separate commands
      // avoid merging several media-heavy notes above the wire size limit.
      final edits = [_restoreEdit(head, old)];
      for (final prior in backup.reminders) {
        final alarm = dao.head(prior['id']! as String);
        if (alarm is ReminderObject &&
            !alarm.deleted &&
            alarm.v == prior['v'] &&
            alarm.targetId == head.id &&
            alarm.deviceId == dao.deviceId &&
            alarm.status == 'cancelled' &&
            !dao.hasConflict(alarm.id)) {
          edits.add(
            Edit(
              'reminder',
              {...alarm.data, 'status': prior['status']},
              id: alarm.id,
              expected: alarm.v,
            ),
          );
        }
      }
      result.add(_save(edits, now: DateTime.now(), restoreExact: true).first);
      dao.setMeta('trash_backup/${head.id}', null);
    }
    return result;
  });
}
