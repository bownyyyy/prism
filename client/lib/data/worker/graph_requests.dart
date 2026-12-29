part of 'data_worker.dart';

const _graphTypes = {
  'record',
  'question',
  'answer',
  'wiki',
  'topic',
  'claim',
  'experience',
  'method',
  'understanding',
  'artifact',
  'action',
  'direction',
  'memory',
};

/// Lightweight choices avoid sending bodies, private notes or attachment data
/// through the isolate for every keystroke. The owner can always manage an
/// existing restriction, including on an object the assistant cannot read.
typedef ObjectChoice = ({SourceRef ref, String title, String type});

final class FindChoices extends DataRequest<List<ObjectChoice>> {
  const FindChoices(this.query, {this.scope, this.exclude, this.limit = 40});
  final String query;
  final String? scope, exclude;
  final int limit;
  @override
  List<ObjectChoice> _run(_Runtime r) {
    final dao = r.dao;
    final owner = scope == 'record' || scope == 'collection';
    final types = owner ? [scope] : _graphTypes.toList();
    final rows = dao.sql.select(
      r'''
      SELECT id FROM objects_head WHERE deleted=0 AND local=0
        AND type IN (SELECT value FROM json_each(?)) AND id<>?
        AND (?='' OR instr(lower(coalesce(json_extract(data_json,'$.title'),'') || char(10) ||
              coalesce(json_extract(data_json,'$.text'),'')),lower(?))>0)
        ORDER BY updated DESC,id''',
      [jsonEncode(types), exclude ?? '', query.trim(), query.trim()],
    );
    final result = <ObjectChoice>[];
    for (final row in rows) {
      final o = dao.visible(row['id']! as String);
      if (o == null ||
          o is ArtifactObject && o.isNoteProposal ||
          !owner &&
              (!dao.policy.allows(o) ||
                  o.status == 'stale' ||
                  o.data['stale'] == true ||
                  o.toJson()['stale'] == true)) {
        continue;
      }
      result.add((ref: o.ref, type: o.type, title: _title(o)));
      if (result.length >= limit) break;
    }
    return result;
  }
}

final class LoadGraphOverview extends DataRequest<GraphOverview> {
  const LoadGraphOverview({
    this.layers = GraphLayer.all,
    this.limit = 48,
    this.includeCandidates = false,
  });
  final bool includeCandidates;
  final Set<GraphLayer> layers;
  final int limit;

  @override
  GraphOverview _run(_Runtime r) {
    if (limit < 1 || limit > 1000) throw ArgumentError('Invalid graph limit');
    final dao = r.dao;
    final cache = <String, PrismObject?>{};
    PrismObject? lookup(String id) => cache.putIfAbsent(id, () => dao.head(id));
    final policy = PolicyEvaluator(lookup, version: dao.revision);
    final graph = <PrismObject>[];
    final endpoints = <String>{};
    for (final row in dao.sql.select(
      r'''
      SELECT id FROM objects_head WHERE type='relation' AND deleted=0
        AND json_extract(data_json,'$.status') IN ('accepted','rejected',?)''',
      [includeCandidates ? 'candidate' : null],
    )) {
      final edge = lookup(row['id']! as String);
      if (edge is! RelationObject) continue;
      graph.add(edge);
      if (edge.accepted || edge.status == 'candidate') endpoints.addAll([?edge.from, ?edge.to]);
    }
    final types = layers.expand((layer) => layer.types).toSet();
    for (final id in endpoints) {
      final node = lookup(id);
      if (node != null && types.contains(node.type)) graph.add(node);
    }
    // Only decode enough isolated pages to fill the canvas. Large notes,
    // media and unrelated chat history never need an unbounded hydration.
    for (final layer in layers) {
      final rows = dao.sql.select(
        r'''
        SELECT id FROM objects_head WHERE deleted=0 AND local=0
          AND type IN (SELECT value FROM json_each(?))
          AND coalesce(json_extract(data_json,'$.archived'),0)=0
          AND coalesce(json_extract(data_json,'$.just'),0)=0
        ORDER BY coalesce(json_extract(data_json,'$.ownerLocked'),0) DESC,updated DESC,id''',
        [jsonEncode(layer.types.toList())],
      );
      var added = 0;
      for (final row in rows) {
        final id = row['id']! as String;
        if (endpoints.contains(id)) continue;
        final o = lookup(id);
        if (o == null ||
            o.data['stale'] == true ||
            o.toJson()['stale'] == true ||
            o.status == 'stale' ||
            !policy.canProject(o) ||
            !policy.allows(o)) {
          continue;
        }
        graph.add(o);
        if (++added == limit) break;
      }
    }
    return GraphOverviewBuilder.build(
      graph,
      layers: layers,
      limit: limit,
      evaluator: policy,
      includeCandidates: includeCandidates,
    );
  }
}

final class LoadGraph extends DataRequest<Neighborhood> {
  const LoadGraph(this.id, {this.includeList = false, this.includeCandidates = false});
  final String? id;
  final bool includeList, includeCandidates;
  @override
  Neighborhood _run(_Runtime r) {
    final dao = r.dao;
    Neighborhood read(String id) =>
        dao.neighborhood(id, includeList: includeList, includeCandidates: includeCandidates);
    if (id != null) return read(id!);
    // Prefer real, connected questions. A stale edge cannot nominate a
    // fabricated neighbour; GraphBuilder validates the full provenance.
    final rows = dao.sql.select(
      r'''
      WITH edges AS (SELECT json_extract(data_json,'$.from') a, json_extract(data_json,'$.to') b
        FROM objects_head WHERE type='relation' AND deleted=0 AND json_extract(data_json,'$.status') IN ('accepted',?)),
      endpoints AS (SELECT a id FROM edges UNION SELECT b FROM edges)
      SELECT h.id,e.id connected FROM objects_head h LEFT JOIN endpoints e ON e.id=h.id
      WHERE h.deleted=0 AND h.local=0 AND h.type IN (SELECT value FROM json_each(?))
      ORDER BY e.id IS NULL, CASE h.type WHEN 'question' THEN 0 WHEN 'wiki' THEN 1 WHEN 'record' THEN 2 ELSE 3 END,
        h.updated DESC,h.id''',
      [includeCandidates ? 'candidate' : null, jsonEncode(_graphTypes.toList())],
    );
    Neighborhood? fallback;
    for (final row in rows) {
      if (row['connected'] == null && fallback != null) break;
      final graph = read(row['id']! as String);
      if (graph.center == null) continue;
      fallback ??= graph;
      if (fallback.candidates.isEmpty && graph.candidates.isNotEmpty) fallback = graph;
      if (graph.groups.isNotEmpty) return graph;
    }
    return fallback ?? Neighborhood(null, {});
  }
}

final class ReviewGraphCandidate extends DataRequest<RelationObject> {
  const ReviewGraphCandidate(this.id, this.expected, {required this.accept});
  final String id;
  final int expected;
  final bool accept;

  @override
  RelationObject _run(_Runtime r) {
    final edge = r.dao.visible(id);
    if (edge is! RelationObject ||
        edge.v != expected ||
        edge.from == null ||
        !r.dao.policy.allows(edge, write: true) ||
        !r.dao
            .neighborhood(edge.from!, includeCandidates: true)
            .candidates
            .any((e) => e.id == id)) {
      throw const StaleRevision();
    }
    return r.local.save([
          Edit(
            'relation',
            {'status': accept ? 'accepted' : 'rejected'},
            id: id,
            expected: expected,
          ),
        ]).single
        as RelationObject;
  }
}

final class LinkObjects extends DataRequest<PrismObject> {
  const LinkObjects(this.from, this.to, this.kind, {this.reason = ''});
  final SourceRef from, to;
  final String kind, reason;
  @override
  PrismObject _run(_Runtime r) {
    if (!const {'related_to', 'supports', 'references', 'answers', 'contradicts'}.contains(kind)) {
      throw ArgumentError('Unknown relation');
    }
    for (final ref in [from, to]) {
      final o = r.dao.visible(ref.id);
      if (ref.v == null ||
          !ref.matches(o) ||
          !r.dao.policy.allows(o) ||
          o!.data['stale'] == true ||
          o.toJson()['stale'] == true ||
          o.status == 'stale') {
        throw const StaleRevision();
      }
    }
    // Reuse an existing suggestion, without re-opening a rejected pair.
    final rows = r.dao.sql.select(
      r'''SELECT id, v, json_extract(data_json,'$.status') status
      FROM objects_head WHERE type='relation' AND deleted=0
        AND json_extract(data_json,'$.kind')=?
        AND json_extract(data_json,'$.from') IN (?,?) AND json_extract(data_json,'$.to') IN (?,?)''',
      [kind, from.id, to.id, from.id, to.id],
    );
    if (rows.any((row) => row['status'] != 'candidate')) throw StateError('已处理此联系');
    final candidate = rows.firstOrNull;
    return r.local.save([
      Edit(
        'relation',
        {
          'from': from.id,
          'to': to.id,
          'kind': kind,
          'status': 'accepted',
          'refs': [from.toJson(), to.toJson()],
          if (reason.trim().isNotEmpty) 'reason': reason.trim(),
        },
        id: candidate?['id'] as String?,
        expected: candidate?['v'] as int? ?? 0,
        refs: const [],
      ),
    ]).single;
  }
}
