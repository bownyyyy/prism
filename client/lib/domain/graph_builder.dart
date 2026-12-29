import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/policy_evaluator.dart';

typedef Neighbor = ({PrismObject node, RelationObject relation});

/// Suggestions are independent of accepted edges and never influence counts
/// or clusters. Both endpoints must still match the cited, visible revisions.
Iterable<RelationObject> _candidates(
  Iterable<RelationObject> edges,
  PolicyEvaluator policy,
  bool Function(String id) visible,
) sync* {
  (String?, String?, String?) pair(RelationObject e) =>
      (e.from ?? '').compareTo(e.to ?? '') <= 0 ? (e.from, e.to, e.kind) : (e.to, e.from, e.kind);
  final seen = {
    for (final edge in edges)
      if (!edge.deleted && (edge.accepted || edge.status == 'rejected')) pair(edge),
  };
  for (final edge in edges) {
    final a = edge.from, b = edge.to;
    if (edge.status != 'candidate' ||
        edge.deleted ||
        edge.data['stale'] == true ||
        edge.toJson()['stale'] == true ||
        edge.kind == null ||
        edge.kind!.trim().isEmpty ||
        a == null ||
        b == null ||
        a == b ||
        seen.contains(pair(edge)) ||
        !visible(a) ||
        !visible(b) ||
        !policy.canProject(edge) ||
        !policy.allows(edge) ||
        edge.evidence.any((ref) => ref.v == null) ||
        !edge.evidence.any((ref) => ref.id == a) ||
        !edge.evidence.any((ref) => ref.id == b)) {
      continue;
    }
    seen.add(pair(edge));
    yield edge;
  }
}

final class Neighborhood {
  Neighborhood(
    this.center,
    Map<String, List<Neighbor>> all, {
    int offset = 0,
    bool includeList = false,
    Iterable<RelationObject> candidates = const [],
  }) : candidates = List.unmodifiable(candidates),
       list = includeList
           ? Map.unmodifiable(
               all.map((key, rows) => MapEntry(key, List<Neighbor>.unmodifiable(rows))),
             )
           : const {},
       groups = Map.unmodifiable(
         all.map(
           (kind, list) => MapEntry(kind, List<Neighbor>.unmodifiable(list.skip(offset).take(6))),
         ),
       ),
       totals = Map.unmodifiable(all.map((kind, list) => MapEntry(kind, list.length)));
  final PrismObject? center;
  final List<RelationObject> candidates;
  final Map<String, List<Neighbor>> groups;

  /// The separate, explicitly requested list never changes the canvas limit.
  final Map<String, List<Neighbor>> list;
  final Map<String, int> totals;
  int get count => totals.values.fold(0, (n, v) => n + v);
}

abstract final class GraphBuilder {
  static Neighborhood build(
    String id,
    Iterable<PrismObject> objects, {
    int offset = 0,
    bool includeList = false,
    bool includeCandidates = false,
    PolicyEvaluator? evaluator,
  }) {
    final rows = <String, PrismObject>{};
    for (final o in objects) {
      if ((rows[o.id]?.v ?? 0) <= o.v) rows[o.id] = o;
    }
    final policy = evaluator ?? PolicyEvaluator((id) => rows[id]);
    bool valid(PrismObject? o, Set<String> path) {
      if (o == null ||
          !policy.canProject(o) ||
          o.type == 'memory' && !policy.allows(o) ||
          o.toJson()['stale'] == true ||
          o.data['stale'] == true ||
          o.status == 'stale' ||
          o is RelationObject && !o.accepted) {
        return false;
      }
      if (!path.add(o.id)) return true;
      return o.evidence.every((r) => r.matches(rows[r.id]) && valid(rows[r.id], path));
    }

    final center = rows[id];
    if (!valid(center, {})) return Neighborhood(null, {});
    final groups = <String, List<Neighbor>>{};
    final edges =
        rows.values.whereType<RelationObject>().where((r) => r.from == id || r.to == id).toList()
          ..sort((a, b) {
            final byTime = b.updated.compareTo(a.updated);
            return byTime == 0 ? a.id.compareTo(b.id) : byTime;
          });
    final refused = {
      for (final r in edges)
        if (!r.deleted && r.status == 'rejected') (r.from == id ? r.to : r.from, r.kind),
    };
    final seen = <(String, String)>{};
    for (final r in edges) {
      final kind = r.kind, other = r.from == id ? r.to : r.from;
      if (kind == null ||
          kind.isEmpty ||
          other == null ||
          other == id ||
          refused.contains((other, kind)) ||
          !r.accepted ||
          !r.evidence.any((e) => e.id == id) ||
          !r.evidence.any((e) => e.id == other) ||
          r.evidence.any((e) => e.v == null) ||
          !valid(r, {}) ||
          !valid(rows[other], {}) ||
          !seen.add((other, kind))) {
        continue;
      }
      (groups[kind] ??= []).add((node: rows[other]!, relation: r));
    }
    return Neighborhood(
      center,
      groups,
      offset: offset,
      includeList: includeList,
      candidates: includeCandidates
          ? _candidates(edges, policy, (key) => valid(rows[key], {}))
          : const [],
    );
  }
}

enum GraphLayer {
  notes({'record'}),
  cognition({'memory', 'claim', 'wiki'}),
  themes({'question', 'answer', 'topic', 'direction', 'experience', 'method', 'understanding'});

  const GraphLayer(this.types);
  final Set<String> types;
  static const all = {notes, cognition, themes};
}

final class GraphOverview {
  GraphOverview(
    Iterable<PrismObject> nodes,
    Iterable<RelationObject> edges, {
    Iterable<RelationObject> candidates = const [],
  }) : nodes = List.unmodifiable(nodes),
       candidates = List.unmodifiable(candidates),
       edges = List.unmodifiable(edges);
  final List<PrismObject> nodes;
  final List<RelationObject> edges;
  final List<RelationObject> candidates;

  /// Connected components, including a singleton for each isolated page.
  List<List<PrismObject>> get clusters {
    final remaining = {for (final node in nodes) node.id: node};
    final adjacent = <String, Set<String>>{};
    for (final edge in edges) {
      (adjacent[edge.from!] ??= {}).add(edge.to!);
      (adjacent[edge.to!] ??= {}).add(edge.from!);
    }
    final groups = <List<PrismObject>>[];
    while (remaining.isNotEmpty) {
      final queue = [remaining.remove(remaining.keys.first)!];
      for (var i = 0; i < queue.length; i++) {
        for (final id in adjacent[queue[i].id] ?? const <String>{}) {
          final next = remaining.remove(id);
          if (next != null) queue.add(next);
        }
      }
      groups.add(List.unmodifiable(queue));
    }
    return List.unmodifiable(groups);
  }
}

/// Edges are accepted, revision-pinned evidence, never text similarity.
/// A hidden endpoint cannot nominate a visible neighbour by association.
abstract final class GraphOverviewBuilder {
  static GraphOverview build(
    Iterable<PrismObject> objects, {
    Set<GraphLayer> layers = GraphLayer.all,
    int limit = 48,
    bool includeIsolated = true,
    bool includeCandidates = false,
    PolicyEvaluator? evaluator,
  }) {
    if (limit < 1) throw ArgumentError('Invalid node limit');
    final rows = <String, PrismObject>{};
    for (final o in objects) {
      if ((rows[o.id]?.v ?? 0) <= o.v) rows[o.id] = o;
    }
    final policy = evaluator ?? PolicyEvaluator((id) => rows[id]);
    final types = layers.expand((layer) => layer.types).toSet();
    bool valid(PrismObject? o, Set<String> seen) {
      if (o == null ||
          o.deleted ||
          o.toJson()['stale'] == true ||
          o.data['stale'] == true ||
          o.status == 'stale' ||
          o is RelationObject && !o.accepted ||
          o.type == 'artifact' && o.data['kind'] == 'note_proposal' && o.status != 'adopted' ||
          !policy.canProject(o) ||
          !policy.allows(o)) {
        return false;
      }
      if (!seen.add(o.id)) return true;
      for (final ref in o.evidence) {
        final source = rows[ref.id] ?? policy.lookup(ref.id);
        if (!ref.matches(source) || !valid(source, seen)) return false;
      }
      return true;
    }

    int recent(PrismObject a, PrismObject b) {
      final order = b.updated.compareTo(a.updated);
      return order == 0 ? a.id.compareTo(b.id) : order;
    }

    final nodes = <String, PrismObject>{
      for (final o in rows.values)
        if (types.contains(o.type) && valid(o, {})) o.id: o,
    };
    final relations = rows.values.whereType<RelationObject>().toList()..sort(recent);
    (String?, String?, String?) pair(RelationObject e) =>
        (e.from ?? '').compareTo(e.to ?? '') <= 0 ? (e.from, e.to, e.kind) : (e.to, e.from, e.kind);
    final seen = {
      for (final e in relations)
        if (!e.deleted && e.status == 'rejected') pair(e),
    };
    final verified = <RelationObject>[];
    for (final e in relations) {
      final a = e.from, b = e.to;
      if (!e.accepted ||
          a == b ||
          !nodes.containsKey(a) ||
          !nodes.containsKey(b) ||
          e.kind == null ||
          e.kind!.trim().isEmpty ||
          !valid(e, {}) ||
          e.evidence.any((ref) => ref.v == null) ||
          !e.evidence.any((ref) => ref.id == a) ||
          !e.evidence.any((ref) => ref.id == b) ||
          !seen.add(pair(e))) {
        continue;
      }
      verified.add(e);
    }

    final selected = <String>{};
    // First give distinct pairs a chance, then fill out their neighbourhoods.
    for (final distinct in [true, false]) {
      for (final edge in verified) {
        final missing = {edge.from!, edge.to!}..removeAll(selected);
        if (distinct && missing.length != 2 || selected.length + missing.length > limit) continue;
        selected.addAll(missing);
        if (selected.length == limit) break;
      }
    }
    if (includeIsolated && selected.length < limit) {
      final remaining = nodes.values.where((node) => !selected.contains(node.id)).toList()
        ..sort((a, b) {
          final locked =
              (b.data['ownerLocked'] == true ? 1 : 0) - (a.data['ownerLocked'] == true ? 1 : 0);
          return locked == 0 ? recent(a, b) : locked;
        });
      for (final layer in layers) {
        final first = remaining.where((node) => layer.types.contains(node.type)).firstOrNull;
        if (first != null && selected.length < limit) selected.add(first.id);
      }
      for (final o in remaining) {
        if (selected.length == limit) break;
        selected.add(o.id);
      }
    }
    return GraphOverview(
      selected.map((id) => nodes[id]!),
      verified.where((e) => selected.contains(e.from) && selected.contains(e.to)),
      candidates: includeCandidates
          ? _candidates(relations, policy, nodes.containsKey).take(limit)
          : const [],
    );
  }
}
