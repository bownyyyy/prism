import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/policy_evaluator.dart';

typedef Neighbor = ({PrismObject node, RelationObject relation});

final class Neighborhood {
  Neighborhood(
    this.center,
    Map<String, List<Neighbor>> all, {
    int offset = 0,
    bool includeList = false,
  }) : list = includeList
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
    return Neighborhood(center, groups, offset: offset, includeList: includeList);
  }
}
