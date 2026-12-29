part of 'data_worker.dart';

typedef LedgerFilter = ({String? trigger, String? type, String? result});
const LedgerFilter allEvents = (trigger: null, type: null, result: null);
typedef LogItem = ({
  Activity event,
  String? title,
  String? conversationId,
  int? current,
  bool eligible,
  bool matches,
  List<String> fields,
  Map<String, CitedObject> sources,
});
typedef LogGroup = ({String key, String? title, List<LogItem> items});
typedef LedgerPage = ({
  List<LogGroup> groups,
  Set<String> triggers,
  Set<String> types,
  Set<String> results,
  bool more,
});

bool _applicable(ObjectDao dao, Activity e, PrismObject? current) =>
    current != null &&
    e.canUndo(current) &&
    !current.local &&
    !dao.dirty(current.id) &&
    !dao.hasConflict(current.id) &&
    !dao.pendingFor(current.id) &&
    !(current is RelationObject && current.status == 'rejected') &&
    !dao.rebuilding;

LogItem _logItem(ObjectDao dao, Activity e) {
  final id = e.targetId;
  final current = id == null ? null : dao.head(id);
  final visible = current != null && dao.policy.canProject(current);
  final canRestore =
      current != null &&
      (visible ||
          current.deleted && current.toJson()['redacted'] != true && !dao.purged(current.id));
  final fields = <String>[];
  if (visible && e.before != null && e.before! > 0 && e.after == current.v) {
    final old = dao.revision(current.id, e.before!);
    if (old != null) {
      for (final k in {...old.data.keys, ...current.data.keys}) {
        if (jsonEncode(old.data[k]) != jsonEncode(current.data[k])) fields.add(k);
      }
    }
  }
  final sources = <String, CitedObject>{};
  for (final source in e.sources) {
    final ref = SourceRef.fromJson(source);
    final item = _project(dao, ref.id);
    if (item != null && ref.matches(item)) {
      sources[ref.id] = _citation(item);
    }
  }
  return (
    event: e,
    title: visible && (current.title.isNotEmpty || current.text.isNotEmpty)
        ? _title(current)
        : null,
    current: current?.v,
    conversationId: visible && current is MessageObject ? current.conversationId : null,
    eligible:
        e.compensationCandidate &&
        canRestore &&
        current.id != PrismConstants.mainConversationId &&
        !(current is RelationObject && current.status == 'rejected'),
    matches: canRestore && _applicable(dao, e, current),
    fields: fields,
    sources: sources,
  );
}

final class LoadLedger extends DataRequest<LedgerPage> {
  const LoadLedger({this.filter = allEvents, this.limit = 24, this.workId});
  final LedgerFilter filter;
  final int limit;
  final String? workId;

  @override
  LedgerPage _run(_Runtime r) {
    final dao = r.dao;
    final triggers = <String>{}, types = <String>{}, results = <String>{};
    for (final row in dao.sql.select(r'''SELECT DISTINCT
      coalesce(json_extract(payload_json,'$.trigger'),json_extract(payload_json,'$.author')) origin,
      json_extract(payload_json,'$.type') type,json_extract(payload_json,'$.result') result
      FROM activities''')) {
      if (row['origin'] case final String v) triggers.add(v);
      if (row['type'] case final String v) types.add(v);
      if (row['result'] case final String v) results.add(v);
    }
    // Page by group, never by raw log row. Splitting one operation across
    // pages could leave a manual edit out of an undo preview.
    final rows = dao.sql.select(
      r'''
      WITH events AS (
        SELECT CASE WHEN work_id IS NOT NULL THEN 'w:' || work_id
          WHEN op_id IS NOT NULL THEN 'o:' || op_id ELSE 'e:' || id END bucket,
          at,payload_json,rowid seq FROM activities
        WHERE (? IS NULL OR work_id=?)
          AND (? IS NULL OR coalesce(json_extract(payload_json,'$.trigger'),json_extract(payload_json,'$.author'))=?)
          AND (? IS NULL OR json_extract(payload_json,'$.type')=?)
          AND (? IS NULL OR json_extract(payload_json,'$.result')=?)
      ), page AS (SELECT bucket,max(at) recent,max(seq) tie FROM events
          GROUP BY bucket ORDER BY recent DESC,tie DESC LIMIT ?)
      SELECT events.* FROM events JOIN page USING(bucket)
        ORDER BY page.recent DESC,page.tie DESC,at DESC,seq DESC''',
      [
        workId,
        workId,
        filter.trigger,
        filter.trigger,
        filter.type,
        filter.type,
        filter.result,
        filter.result,
        limit + 1,
      ],
    );
    final groups = <String, List<LogItem>>{};
    var more = false;
    for (final row in rows) {
      final key = row['bucket']! as String;
      if (!groups.containsKey(key) && groups.length >= limit) {
        more = true;
        break;
      }
      final e = Activity(decodeObject(row['payload_json']));
      (groups[key] ??= []).add(_logItem(dao, e));
    }
    return (
      groups: [
        for (final entry in groups.entries)
          (
            key: entry.key,
            title: switch (_project(dao, entry.value.first.event.workId)) {
              final WorkObject w => w.goal,
              _ => null,
            },
            items: entry.value,
          ),
      ],
      triggers: triggers,
      types: types,
      results: results,
      more: more,
    );
  }
}

typedef UndoOutcome = ({Set<String> applied, Set<String> skipped});

/// Use only log IDs from the UI. Neither a widget nor a stale preview supplies
/// a replacement body. Re-read our own log and both revisions on the worker.
final class UndoActivities extends DataRequest<UndoOutcome> {
  const UndoActivities(this.ids);
  final List<String> ids;
  @override
  Future<UndoOutcome> _run(_Runtime r) async {
    final dao = r.dao;
    final rows = dao.sql.select(
      '''SELECT payload_json FROM activities
      WHERE id IN (SELECT value FROM json_each(?)) ORDER BY at DESC,rowid DESC''',
      [jsonEncode(ids)],
    );
    final changes = <Activity>[];
    final old = <(String, int), PrismObject>{};
    final missing = <(String, int)>{};
    final seen = <String>{};
    for (final row in rows) {
      final e = Activity(decodeObject(row['payload_json']));
      final id = e.targetId;
      if (id == null || !_logItem(dao, e).matches || !seen.add(id)) continue;
      if (e.before! > 0) {
        final prior = dao.revision(id, e.before!, media: true);
        if (prior == null || prior.deferred != null) {
          missing.add((id, e.before!));
        } else {
          old[(id, e.before!)] = prior;
        }
        // A text-only command would silently keep a newer title, media or
        // other fields. Verify the complete post-image as well as the prior
        // revision before deciding whether that command is sufficient.
        if (dao.head(id)?.deferred != null) missing.add((id, e.after!));
      }
      changes.add(e);
    }
    if (missing.isNotEmpty && r._api != null) {
      // A heads-only phone has no revision history. The existing full sync
      // projection is read on demand without changing its durable cursor,
      // hydrating the mobile database or retaining unrelated private data.
      final client = r.api;
      var cursor = 0;
      var fence = dao.purgeAfter;
      while (missing.isNotEmpty) {
        final page = await client.sync(
          SyncRequest(cursor: cursor, purgeAfter: fence, projection: Projection.desktop),
        );
        if (r._api != client ||
            r._closed ||
            page.purges.isNotEmpty ||
            page.morePurges ||
            page.more && page.cursor <= cursor) {
          throw const StaleRevision();
        }
        for (final row in page.rows) {
          if (!row.key.startsWith('rev/')) continue;
          final key = (row.value['id']! as String, row.value['v']! as int);
          if (missing.remove(key)) old[key] = PrismObject.fromJson(row.value);
        }
        cursor = page.cursor;
        fence = page.purgeAfter;
        if (!page.more) break;
      }
    }
    final applied = r.local.compensate([
      for (final e in changes)
        if (_logItem(dao, e).matches)
          (event: e, previous: old[(e.targetId!, e.before!)], full: old[(e.targetId!, e.after!)]),
    ]);
    return (applied: applied, skipped: ids.toSet().difference(applied));
  }
}
