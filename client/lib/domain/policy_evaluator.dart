import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/dynamic_ext.dart';
import 'package:prism_client/domain/models/prism_object.dart';

typedef ObjectLookup = PrismObject? Function(String id);
typedef VersionLookup = PrismObject? Function(String id, int v);

enum AccessMode { full, readOnly, noAnalysis, denied }

/// The owner can still read private notes. These restrictions govern assistant
/// access and derived projections, not an owner's ability to edit their notes.
final class PolicyEvaluator {
  const PolicyEvaluator(this.lookup, {this.version, this.fieldProjection = false});
  final ObjectLookup lookup;
  final VersionLookup? version;

  /// Only a projection that checks individual fields may keep the rest of
  /// a restricted row. Other readers conservatively suppress the whole row.
  final bool fieldProjection;
  static const internal = {'botstate', 'device', 'invite', 'server', 'receipt'};
  PolicyObject? get policy => lookup('policy') as PolicyObject?;

  bool ownerVisible(PrismObject? o, [Set<String>? path]) {
    if (o == null || o.deleted || internal.contains(o.type)) return false;
    final seen = path ?? <String>{};
    if (!seen.add(o.id)) return true;
    if (o.type == 'relation' && o.status == 'rejected') return true;
    if (o is MessageObject && o.author == 'bot') {
      return o.references().every((r) => lookup(r.id)?.deleted == false);
    }
    if (o.author != 'bot' && o.type != 'relation') return true;
    return o.evidence.every((r) {
      final source = lookup(r.id);
      return r.matches(source) && ownerVisible(source, seen);
    });
  }

  AccessMode mode(PrismObject o, {bool background = false, String? field}) {
    final settings = policy;
    if (o.deleted ||
        o.local ||
        o is ArtifactObject && o.isNoteProposal && o.proposalStatus == 'dismissed' ||
        o.type == 'record' && o.data['archived'] == true ||
        internal.contains(o.type) ||
        o.type == 'policy' ||
        background && settings?.background == false) {
      return AccessMode.denied;
    }
    var mode = _mode(settings?.data.string('default'));
    if (o.type == 'record' && o.data['just'] == true && mode.index < AccessMode.noAnalysis.index) {
      mode = AccessMode.noAnalysis;
    }
    for (final r in settings?.rules ?? const <Json>[]) {
      if (r['id'] != null && r['id'] != o.id || r['type'] != null && r['type'] != o.type) continue;
      final schema = r['schemaId'];
      if (schema != null && schema != o.id && schema != o.data['schemaId']) continue;
      final selection = r['fieldId'] ?? r['field'] ?? r['fields'] ?? r['fieldIds'];
      if (fieldProjection && selection != null) {
        final fields = selection is List<Object?> ? selection : [selection];
        if (fields.isNotEmpty &&
            fields.every((f) => f is String && f.isNotEmpty) &&
            (field == null || !fields.contains(field) && !fields.contains('*'))) {
          continue;
        }
      }
      final created = DateTime.tryParse(o.created);
      final from = DateTime.tryParse(r.string('from') ?? '');
      final to = DateTime.tryParse(r.string('to') ?? '');
      if (created != null &&
          (from != null && created.isBefore(from) || to != null && created.isAfter(to))) {
        continue;
      }
      final collectionId = r.string('collectionId');
      if (collectionId != null && collectionId != o.id) {
        final c = lookup(collectionId);
        // Missing collection during projection rebuild must fail closed.
        if (c is CollectionObject && !c.deleted && !c.contains(o)) continue;
      }
      final restriction = _mode(r.string('mode') ?? 'denied');
      if (restriction.index > mode.index) mode = restriction;
    }
    return mode;
  }

  static AccessMode _mode(String? name) => switch (name) {
    null || 'full' || 'allow' => AccessMode.full,
    'read_only' => AccessMode.readOnly,
    'no_analysis' => AccessMode.noAnalysis,
    _ => AccessMode.denied,
  };

  /// Derived previews must honor the current policy, including a local
  /// tightening still waiting for sync. Personal originals stay readable.
  /// Unlike allows(), archived memories may be inspected here for recovery.
  bool canProject(PrismObject? root) {
    final seen = <String>{};
    bool visit(PrismObject? o) {
      if (o == null || !ownerVisible(o) || mode(o).index >= AccessMode.noAnalysis.index) {
        return false;
      }
      if (!seen.add(o.id)) return true;
      return dependencies(o, includeMembers: o.type != 'collection', includeOrigin: false).every((
        r,
      ) {
        final source = lookup(r.id);
        // Routing keys can arrive after a work row or proposal on a
        // heads-only client. An explicit evidence ref still has to match.
        if ((o is WorkObject && r.id == o.conversationId ||
                o is ArtifactObject && o.isNoteProposal && r.id == o.workId) &&
            r.v == null &&
            source == null &&
            !o.evidence.any((e) => e.id == r.id)) {
          return true;
        }
        return r.matches(source) && visit(source);
      });
    }

    try {
      return visit(root);
    } on FormatException {
      return false;
    } on TypeError {
      return false;
    }
  }

  /// Historical schemas define which entry fields carry object ids.
  Iterable<SourceRef> dependencies(
    PrismObject o, {
    bool includeMembers = true,
    bool includeOrigin = true,
  }) sync* {
    // A curated topic has independent members just like a collection.
    // The dynamic projection checks each one before counting or displaying.
    yield* o.references(
      includeMembers: includeMembers && !(fieldProjection && o.type == 'topic'),
      includeOrigin: includeOrigin,
    );
    if (o is EntryObject) {
      final id = o.schemaId, v = o.schemaVersion;
      if (id == null || v == null) throw const FormatException('Missing schema');
      final current = lookup(id);
      final schema = current?.v == v ? current : version?.call(id, v);
      if (schema is! SchemaObject || schema.deleted || schema.v != v) {
        throw const FormatException('Missing schema version');
      }
      for (final field in schema.referenceFields) {
        final value = o.values[field];
        for (final item in value is List<Object?> ? value : [value]) {
          if (item == null || item == '') continue;
          if (item is! String) throw const FormatException('Invalid reference field');
          yield SourceRef(item);
        }
      }
    }
  }

  bool allows(PrismObject? root, {bool write = false, bool background = false, String? tool}) {
    if (tool != null && (policy?.disabledTools.contains(tool) ?? false)) return false;
    final visited = <String>{};
    bool walk(PrismObject? o) {
      if (o == null || o.deleted) return false;
      if (!visited.add(o.id)) return true;
      final access = mode(o, background: background);
      if (access.index >= AccessMode.noAnalysis.index ||
          write && root == o && access == AccessMode.readOnly) {
        return false;
      }
      if (const {'memory', 'claim', 'wiki', 'relation'}.contains(o.type) &&
          (o.data['enabled'] == false ||
              const {'disabled', 'rejected', 'archived', 'revoked'}.contains(o.status))) {
        return false;
      }
      if (o.type == 'memory' && !const <String?>{null, 'active', 'topic'}.contains(o.status)) {
        return false;
      }
      for (final r in dependencies(
        o,
        includeMembers: o.type != 'collection',
        includeOrigin: false,
      )) {
        final source = lookup(r.id);
        if (!r.matches(source) || !walk(source)) return false;
      }
      return true;
    }

    try {
      return walk(root);
    } on FormatException {
      return false;
    } on TypeError {
      return false;
    }
  }
}
