part of 'data_worker.dart';

typedef TaskQueue = Map<WorkTier, ({List<WorkObject> rows, int total})>;

/// Search is local. Do not load every finished conversation into the UI, or
/// let a page full of recent background work displace an older question.
final class LoadQueue extends DataRequest<TaskQueue> {
  const LoadQueue(this.now, {this.query = '', this.limit = 30});
  final DateTime now;
  final String query;
  final int limit;
  @override
  TaskQueue _run(_Runtime r) {
    final groups = {for (final tier in WorkTier.values) tier: <WorkObject>[]};
    final totals = {for (final tier in WorkTier.values) tier: 0};
    final q = query.trim();
    final rows = r.dao.sql.select(
      r'''
      SELECT id FROM objects_head h WHERE deleted=0 AND type='work'
        AND (?='' OR instr(lower(coalesce(json_extract(data_json,'$.goal'),'') || char(10) ||
          coalesce(json_extract(data_json,'$.question'),'') || char(10) ||
          coalesce(json_extract(data_json,'$.reason'),'')), lower(?))>0)
      ORDER BY EXISTS(SELECT 1 FROM outbox_targets t WHERE t.id=h.id),updated DESC,h.rowid DESC''',
      [q, q],
    );
    final policy = r.dao.policy;
    for (final row in rows) {
      final w = r.dao.head(row['id']! as String);
      if (w is! WorkObject || !policy.canProject(w)) continue;
      final tier = w.tierAt(now);
      totals[tier] = totals[tier]! + 1;
      if (groups[tier]!.length < limit) groups[tier]!.add(w);
    }
    return {for (final tier in WorkTier.values) tier: (rows: groups[tier]!, total: totals[tier]!)};
  }
}

typedef SavedReply = ({String key, String text, int version, String action});
typedef Delivery = ({PrismObject? item, int? version, String? operation, bool verified});
typedef TaskDetails = ({
  WorkObject work,
  bool pending,
  PrismObject? request,
  List<PrismObject> sources,
  List<PrismObject> updates,
  List<Delivery> deliveries,
  List<Activity> events,
  List<SavedReply> older,
});

List<SavedReply> _olderReplies(ObjectDao dao, WorkObject work) {
  // IDs may contain colons, dots and underscores. Never use an unescaped
  // SQL LIKE prefix or split an id at its first colon.
  final prefix = 'work:${work.id}:v';
  final recovered = 'work-recovery:${work.id}';
  final rows = dao.sql.select(
    '''SELECT key,content_json FROM drafts
      WHERE substr(key,1,?)=? OR key=? ORDER BY updated_at DESC''',
    [prefix.length, prefix, recovered],
  );
  final result = <SavedReply>[];
  for (final row in rows) {
    final key = row['key']! as String;
    final data = decodeObject(row['content_json']);
    final note = data.string('text') ?? '';
    final summary = data.string('summary') ?? '';
    final text = summary.isEmpty
        ? note
        : [summary, if (note.trim().isNotEmpty) note.trim()].join('；');
    if (text.trim().isEmpty) continue;
    final match = key == recovered
        ? null
        : RegExp(r'^([1-9]\d*):(reply|amend)$').firstMatch(key.substring(prefix.length));
    final version = key == recovered ? data.number('expected') : int.tryParse(match?[1] ?? '');
    final action = key == recovered ? data.string('action') : match?[2];
    if (version == null || action == null || key != recovered && version >= work.v) continue;
    result.add((key: key, text: text, version: version, action: action));
  }
  return result;
}

PrismObject? _project(ObjectDao dao, String? id) {
  if (id == null || id.isEmpty) return null;
  final o = dao.head(id);
  return dao.policy.canProject(o) ? o : null;
}

/// Only derived previews use this gate. The owner's Notes route reads
/// GetObject directly, including while they are managing a restriction.
final class GetProjectedObject extends DataRequest<PrismObject?> {
  const GetProjectedObject(this.id);
  final String id;
  @override
  PrismObject? _run(_Runtime r) => _project(r.dao, id);
}

final class LoadTask extends DataRequest<TaskDetails?> {
  const LoadTask(this.id);
  final String id;
  @override
  TaskDetails? _run(_Runtime r) {
    final dao = r.dao;
    final w = _project(dao, id);
    if (w is! WorkObject) return null;
    final origin = _project(
      dao,
      w.originMessageId ?? w.data.string('sourceId') ?? w.data.string('automationId'),
    );
    final events = dao.activities(workId: w.id, limit: -1);
    final updates = <PrismObject>[];
    final delivered = <Delivery>[];
    final seen = <String?>{w.id, w.conversationId, origin?.id};
    for (final d in w.artifacts) {
      final op = d.string('operationId') ?? d.string('opId');
      final target = d.string('id');
      final v = d.number('v');
      final item = _project(dao, target);
      seen.add(target);
      final verified =
          op != null &&
          op.isNotEmpty &&
          w.receipts.contains(op) &&
          item != null &&
          item.v == v &&
          !item.local &&
          !dao.pendingFor(item.id) &&
          !dao.dirty(item.id) &&
          !dao.hasConflict(item.id) &&
          !dao.rebuilding &&
          (item.data['workId'] == null || item.data['workId'] == w.id) &&
          events.any(
            (e) =>
                e.id == op &&
                e.operationId == op &&
                e.workId == w.id &&
                e.targetId == target &&
                e.after == v &&
                e.result == 'committed' &&
                e.type == item.type &&
                e.author == item.author &&
                const {'bot', 'system'}.contains(e.author) &&
                e.toJson()['sourceRemoved'] != true,
          );
      delivered.add((item: item, version: v, operation: op, verified: verified));
    }
    final sources = <PrismObject>[];
    for (final ref in [
      ...?origin?.evidence,
      ...w.evidence,
      for (final e in events) ...e.sources.map(SourceRef.fromJson),
    ]) {
      if (seen.contains(ref.id)) continue;
      final o = _project(dao, ref.id);
      if (o != null && ref.matches(o) && _graphTypes.contains(o.type)) {
        sources.add(o);
        seen.add(ref.id);
      }
    }
    for (final event in events.reversed) {
      if (event.type == 'message' &&
          event.author == 'user' &&
          event.targetId != null &&
          seen.add(event.targetId)) {
        final change = _project(dao, event.targetId);
        if (change != null) updates.add(change);
      }
    }
    return (
      work: w,
      pending: dao.pendingFor(id),
      request: origin,
      sources: sources,
      updates: updates,
      deliveries: delivered,
      events: events,
      older: _olderReplies(dao, w),
    );
  }
}

/// Refresh this separately from the task trace. Model and time come from an
/// actual measured run, never from the configured model or the wall clock.
final class LastModel extends DataRequest<Activity?> {
  const LastModel();
  @override
  Activity? _run(_Runtime r) {
    final rows = r.dao.sql.select(r'''SELECT payload_json FROM activities
      WHERE length(trim(json_extract(payload_json,'$.usage.model')))>0
      ORDER BY at DESC,rowid DESC LIMIT 1''');
    return rows.isEmpty ? null : Activity(decodeObject(rows.single['payload_json']));
  }
}

typedef CitedObject = ({String title, String type, String? conversationId});

CitedObject _citation(PrismObject source) => (
  title: _title(source),
  type: source.type,
  conversationId: source is MessageObject ? source.conversationId : null,
);
typedef Governance = ({
  SoulObject? soul,
  PolicyObject? policy,
  List<MemoryObject> memories,
  int coreCount,
  int topicCount,
  int clueCount,
  int archivedCount,
  List<AutomationObject> automations,
  Map<String, CitedObject> citations,
  bool more,
});

final class LoadGovernance extends DataRequest<Governance> {
  const LoadGovernance({this.limit = 24, this.retired = false, this.tier});
  final MemoryTier? tier;
  final int limit;
  final bool retired;
  @override
  Governance _run(_Runtime r) {
    final dao = r.dao;
    final memories = <MemoryObject>[];
    final counts = {for (final level in MemoryTier.values) level: 0};
    var archived = 0;
    final automations = <AutomationObject>[];
    final citations = <String, CitedObject>{};
    final rows = dao.sql.select("""SELECT id FROM objects_head
        WHERE deleted=0 AND type IN ('memory','automation') ORDER BY updated DESC,id""");
    for (final row in rows) {
      final item = _project(dao, row['id']! as String);
      if (item is AutomationObject && item.status != 'archived') automations.add(item);
      if (item is! MemoryObject) continue;
      final off = !item.enabled || !const <String?>{null, 'active', 'topic'}.contains(item.status);
      if (off) {
        archived++;
      } else {
        counts[item.tier] = counts[item.tier]! + 1;
      }
      if (off != retired || tier != null && item.tier != tier || memories.length > limit) continue;
      memories.add(item);
      for (final ref in item.evidence) {
        final source = _project(dao, ref.id);
        if (source != null && ref.matches(source)) {
          citations[ref.id] = _citation(source);
        }
      }
    }
    return (
      soul: dao.visible('soul') as SoulObject?,
      policy: dao.visible('policy') as PolicyObject?,
      memories: memories.take(limit).toList(),
      coreCount: counts[MemoryTier.core]!,
      topicCount: counts[MemoryTier.topic]!,
      clueCount: counts[MemoryTier.clue]!,
      archivedCount: archived,
      automations: automations,
      citations: citations,
      more: memories.length > limit,
    );
  }
}
