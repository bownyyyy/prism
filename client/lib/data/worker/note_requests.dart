part of 'data_worker.dart';

RecordObject _checkedRecord(_Runtime r, String id, int expected) {
  final note = r.dao.visible(id);
  if (note is! RecordObject || note.v != expected || r.dao.hasConflict(id)) {
    throw const StaleRevision();
  }
  return note;
}

final class SoftDeleteObjects extends DataRequest<DeleteResult> {
  const SoftDeleteObjects(this.targets);
  final List<ObjectTarget> targets;

  @override
  Future<DeleteResult> _run(_Runtime r) async {
    final media = <String, Json>{};
    for (final target in targets) {
      if (target.type == 'record' || paperTypes.contains(target.type)) {
        final item = r.dao.visible(target.id);
        if (item == null ||
            item.type != target.type ||
            item.v != target.expected ||
            r.dao.hasConflict(target.id)) {
          throw const StaleRevision();
        }
        if (item.deferred != null) media[item.id] = (await r.media(item.id, item.v)).json;
      }
    }
    for (final target in targets) {
      if (target.type == 'collection' || target.type == 'topic') {
        _CollectionScope(r.dao).checkedCollection(target.id, target.expected);
      }
    }
    return r.local.softDelete(targets, media);
  }
}

final class RestoreDeletedObjects extends DataRequest<List<PrismObject>> {
  const RestoreDeletedObjects(this.targets);
  final List<ObjectTarget> targets;

  @override
  Future<List<PrismObject>> _run(_Runtime r) async {
    final missing = <(String, int)>{};
    for (final target in targets) {
      final head = r.dao.head(target.id);
      if (head == null ||
          head.type != target.type ||
          head.v != target.expected ||
          !head.softDeleted ||
          r.dao.purged(head.id) ||
          r.dao.hasConflict(head.id)) {
        throw const StaleRevision();
      }
      if (_canRetrieve(r, head) && r.local.recovery(head).previous == null) {
        missing.add((head.id, head.v - 1));
      }
    }
    if (missing.isEmpty) return r.local.restoreDeleted(targets);
    final fetched = await r.fullRevisions(missing);
    return r.local.restoreDeleted(targets, fetched: fetched);
  }
}

// A phone that only saw the tombstone can retrieve its previous revision
// on explicit restore. Opening the trash itself remains offline and read-only.
bool _canRetrieve(_Runtime r, PrismObject head) =>
    !head.local && head.v > 1 && r._api != null && !r.dao.rebuilding;

final class RestoreDeletedObject extends DataRequest<PrismObject> {
  const RestoreDeletedObject(this.id, {this.expected});
  final String id;
  final int? expected;

  @override
  Future<PrismObject> _run(_Runtime r) async {
    final head = r.dao.head(id);
    if (head == null) throw const StaleRevision();
    return (await RestoreDeletedObjects([
      (id: id, type: head.type, expected: expected ?? head.v),
    ])._run(r)).single;
  }
}

typedef DeletedNoteRow = ({
  String id,
  int v,
  String title,
  String snippet,
  String deletedAt,
  bool local,
  bool canRestore,
});

final class ListDeletedNotes extends DataRequest<List<DeletedNoteRow>> {
  const ListDeletedNotes({this.limit = 100, this.offset = 0});
  final int limit, offset;

  @override
  List<DeletedNoteRow> _run(_Runtime r) {
    if (limit < 1 || limit > 1000 || offset < 0) throw ArgumentError('Invalid trash page');
    final rows = r.dao.sql.select(
      r'''
      SELECT id FROM objects_head h WHERE type='record' AND deleted=1
        AND coalesce(json_extract(envelope_json,'$.redacted'),0)=0
        AND coalesce(json_extract(envelope_json,'$.purged'),0)=0
        AND NOT EXISTS(SELECT 1 FROM sync_meta WHERE k='purged/'||h.id AND v='true')
      ORDER BY updated DESC,id LIMIT ? OFFSET ?
    ''',
      [limit, offset],
    );
    return [for (final row in rows) _row(r, r.dao.head(row['id']! as String)!)];
  }

  DeletedNoteRow _row(_Runtime r, PrismObject head) {
    final recovery = r.local.recovery(head);
    final old = recovery.previous;
    return (
      id: head.id,
      v: head.v,
      title: old == null ? '已删除的手记' : _title(old),
      snippet: old == null ? '' : _notePreview(old.text),
      deletedAt: recovery.deletedAt,
      local: head.local,
      canRestore:
          !r.dao.hasConflict(head.id) &&
          (old == null
              ? _canRetrieve(r, head)
              : old.evidence.every((ref) => ref.matches(r.dao.head(ref.id)))),
    );
  }
}

final class EmptyTrash extends DataRequest<int> {
  const EmptyTrash();
  @override
  int _run(_Runtime r) => Purge(r.dao).emptyTrash();
}

/// Nullable arguments leave the existing field untouched. Empty attribution
/// strings and an explicitly cleared event date remove those optional fields.
final class UpdateRecordMeta extends DataRequest<RecordObject> {
  const UpdateRecordMeta(
    this.id,
    this.expected, {
    this.pinned,
    this.archived,
    this.widget,
    this.just,
    this.origin,
    this.expressed,
    this.occurred,
    this.clearOccurred = false,
    this.quote,
    this.source,
    this.title,
    this.text,
    this.removeAttachment,
  });
  final String id;
  final int expected;
  final bool? pinned, archived, widget, just;
  final RecordOrigin? origin;
  final String? expressed, quote, source, title, text;
  final Object? occurred;
  final bool clearOccurred;
  final int? removeAttachment;

  @override
  Future<RecordObject> _run(_Runtime r) async {
    final note = _checkedRecord(r, id, expected);
    final event = occurred;
    final start = fieldDate(event is Json ? event['start'] : event);
    final end = event is Json && event['end'] != null ? fieldDate(event['end']) : start;
    if (expressed != null && fieldDate(expressed) == null ||
        event != null && (clearOccurred || start == null || end == null || end.isBefore(start))) {
      throw ArgumentError('Invalid note date');
    }
    final fields = <String, Object?>{
      'pinned': ?pinned,
      'archived': ?archived,
      'widget': ?widget,
      'just': ?just,
      'origin': ?origin?.wire,
      'expressed': ?expressed,
      if (clearOccurred || event != null) 'occurred': event,
      if (quote != null) 'quote': quote!.trim().isEmpty ? null : quote,
      if (source != null) 'source': source!.trim().isEmpty ? null : source,
      'text': ?text,
      'title': ?title?.trim(),
    };
    if (note.deferred != null &&
        removeAttachment == null &&
        fields.isNotEmpty &&
        fields.keys.every(const {'text', 'just'}.contains)) {
      return r.local.save([Edit('record', fields, id: id, expected: expected)]).single
          as RecordObject;
    }
    final media = note.deferred == null ? null : (await r.media(id, expected)).json;
    return r.local.updateRecord(
      id,
      expected,
      fields,
      media: media,
      removeAttachment: removeAttachment,
    );
  }
}

final class RestoreNoteRevision extends DataRequest<RecordObject> {
  const RestoreNoteRevision(this.id, this.targetVersion, this.expectedVersion);
  final String id;
  final int targetVersion, expectedVersion;

  @override
  Future<RecordObject> _run(_Runtime r) async {
    final note = _checkedRecord(r, id, expectedVersion);
    if (targetVersion < 1 || targetVersion >= expectedVersion) throw const StaleRevision();
    final media = note.deferred == null ? null : (await r.media(id, expectedVersion)).json;
    final previous = r.dao.revision(id, targetVersion);
    PrismObject? fetched;
    if (!note.local && (previous == null || previous.deferred != null)) {
      final key = (id, targetVersion);
      fetched = (await r.fullRevisions({key}))[key];
    }
    return r.local.restoreNoteRevision(
      id,
      targetVersion,
      expectedVersion,
      media: media,
      fetched: fetched,
    );
  }
}
