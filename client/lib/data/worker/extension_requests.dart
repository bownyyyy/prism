part of 'data_worker.dart';

final class ListComputations extends DataRequest<List<CalculationTemplate>> {
  const ListComputations();
  @override
  List<CalculationTemplate> _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    return scope.objects(['plugin']).map(scope.computation).nonNulls.toList();
  }
}

final class ListExtensions extends DataRequest<List<CatalogItem>> {
  const ListExtensions();
  @override
  List<CatalogItem> _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    return [
      for (final o in scope.objects(extensionKinds))
        if (scope.catalog(o, installed: true) case final CatalogItem item) item,
    ];
  }
}

typedef ExtensionDetails = ({
  CatalogItem item,
  String source,
  bool blocked,
  bool verified,
  bool restorable,
});

bool _restorable(_CollectionScope scope, PrismObject o) {
  if (o is SkillObject) {
    return _personalSkill(scope, o, write: true) &&
        _editableSkillStates.contains(o.status ?? 'active');
  }
  if (o.data['status'] == 'quarantined' || !scope.dao.policy.allows(o, write: true)) return false;
  if (o is! SchemaObject) return true;
  final fields = o.data['fields'];
  return fields is List<Object?> &&
      fields.every((f) => f is Json && scope.fieldAllowed(o, f, write: true));
}

Set<String> _depends(PrismObject o) => {
  ...stringList(o.data['dependencies']),
  ?stringValue(o.data['schemaId']),
  ?stringValue(o.data['collectionId']),
};

bool _inUse(_CollectionScope scope, String id) => scope
    .objects(extensionKinds)
    .any((o) => o.id != id && scope.active(o) && _depends(o).contains(id));

final class InspectExtension extends DataRequest<ExtensionDetails> {
  const InspectExtension(this.source);
  final SourceRef source;
  @override
  ExtensionDetails _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final o = scope.checked(source, installed: true);
    final item = scope.catalog(o, installed: true);
    if (item == null || !extensionKinds.contains(o.type)) throw StateError('扩展不可用');
    // A field id can also occur in sort keys, filters and plugin bindings.
    // Do not print the protected name or its predicate in the source pane.
    final parent = o is ViewObject ? scope.get(item.parent ?? '') : o;
    final template = parent is CollectionObject
        ? scope.get(stringValue(parent.data['schemaId']) ?? '')
        : o;
    final hidden = <String>{};
    if (template is SchemaObject && template.data['fields'] is List<Object?>) {
      for (final f in (template.data['fields']! as List<Object?>).whereType<Json>()) {
        final id = stringValue(f['id']);
        if (id != null &&
            (!scope.fieldAllowed(template, f) ||
                !scope.field(o, id) ||
                parent != null && !scope.field(parent, id))) {
          hidden.add(id);
        }
      }
    }
    bool visible(String key, Object? v) {
      if (!scope.field(o, key) ||
          const {'members', 'refs', 'dependencies', 'fields'}.contains(key)) {
        return false;
      }
      if (o is! ViewObject && o is! CollectionObject) return true;
      if (key == 'pluginId') return v is String && scope.allowed(scope.get(v));
      if (key == 'computed') {
        final bindings = v is List<Object?> ? v : [v];
        return bindings.every((b) {
          if (b is! Json || !validId(b['pluginId'])) return false;
          final p = scope.get(b['pluginId']! as String);
          final args = b['inputs'] ?? p?.data['sample'];
          return p is PluginObject &&
              scope.allowed(p) &&
              !hidden.contains(b['after']) &&
              args is Json &&
              args.keys.every((k) => !hidden.contains(k)) &&
              args.values.every((id) => !hidden.contains(id));
        });
      }
      if (key == 'sort' || key == 'group') return !hidden.contains(v);
      if ((key == 'where' || key == 'filter') && v is Json) return !v.keys.any(hidden.contains);
      if (key == 'query' && v is Json) {
        return !hidden.contains(v['sort']) &&
            (v['where'] is! Json || !(v['where']! as Json).keys.any(hidden.contains));
      }
      return true;
    }

    final data = <String, Object?>{
      for (final e in o.data.entries)
        if (visible(e.key, e.value)) e.key: e.value,
      if (o is SchemaObject && scope.field(o, 'fields') && o.data['fields'] is List<Object?>)
        'fields': [
          for (final raw in (o.data['fields']! as List<Object?>).whereType<Json>())
            if (scope.fieldAllowed(o, raw)) raw,
        ],
      if (o is ViewObject &&
          o.data['fields'] is List<Object?> &&
          o.data['collectionId'] is String &&
          scope.field(o, 'fields'))
        'fields': [
          for (final key in stringList(o.data['fields']))
            if (!hidden.contains(key)) key,
        ],
      if (o.data['members'] != null && scope.field(o, 'members'))
        'members': [
          for (final id in stringList(o.data['members']))
            if (scope.allowed(scope.get(id))) id,
        ],
      if (o.data['dependencies'] != null && scope.field(o, 'dependencies'))
        'dependencies': stringList(o.data['dependencies']),
    };
    return (
      item: item,
      source: const JsonEncoder.withIndent('  ').convert(data),
      blocked: scope.active(o) && _inUse(scope, o.id),
      restorable: item.writable && _restorable(scope, o),
      verified:
          o is CalculationObject &&
          scope.active(o) &&
          o.data.containsKey('sample') &&
          o.data.containsKey('expectedResult') &&
          !r.dao.dirty(o.id) &&
          !r.dao.hasConflict(o.id) &&
          r.dao.meta<String>('vault') != null,
    );
  }
}

/// Mobile only requests full history after explicit user intent. Inspecting
/// it never mutates the durable heads cursor or caches unrelated revisions.
Future<List<PrismObject>> _priorRevisions(_Runtime r, SourceRef current, {int? version}) async {
  final initial = _CollectionScope(r.dao);
  final now = initial.checked(current, installed: true);
  if (now is SkillObject && !_personalSkill(initial, now)) throw StateError('技能不可用');
  final result = <PrismObject>[];
  bool matches(PrismObject o) =>
      o.id == now.id &&
      o.type == now.type &&
      o.v < now.v &&
      (version == null || version == o.v) &&
      !o.deleted &&
      o.deferred == null &&
      !o.local;
  if (!r.dao.mobile) {
    if (version != null) {
      final prior = r.dao.revision(now.id, version, media: true);
      if (prior != null && matches(prior)) result.add(prior);
    } else {
      for (var offset = 0; offset < now.v; offset += 100) {
        final rows = r.dao.history(now.id, limit: 100, offset: offset);
        result.addAll(rows.where(matches));
        if (rows.length < 100) break;
      }
    }
  } else if (now.v > 1) {
    final client = r.api;
    var cursor = 0, fence = r.dao.purgeAfter;
    do {
      final page = await client.sync(
        SyncRequest(cursor: cursor, purgeAfter: fence, projection: Projection.desktop),
      );
      if (r._closed ||
          client != r._api ||
          page.purges.isNotEmpty ||
          page.morePurges ||
          page.more && page.cursor <= cursor) {
        throw const StaleRevision();
      }
      for (final row in page.rows) {
        if (!row.key.startsWith('rev/') || row.value['id'] != current.id) continue;
        final value = PrismObject.fromJson(row.value);
        if (matches(value)) result.add(value);
      }
      cursor = page.cursor;
      fence = page.purgeAfter;
      if (!page.more || version != null && result.isNotEmpty) break;
    } while (true);
  }
  final scope = _CollectionScope(r.dao);
  scope.checked(current, installed: true);
  if (now is SkillObject && !_personalSkill(scope, now)) throw StateError('技能不可用');
  result.removeWhere((o) => o is SkillObject ? !_personalSkill(scope, o) : !scope.allowed(o));
  return result..sort((a, b) => b.v.compareTo(a.v));
}

typedef ExtensionRevision = ({int v, String updated, String status});

final class ExtensionHistory extends DataRequest<List<ExtensionRevision>> {
  const ExtensionHistory(this.current);
  final SourceRef current;
  @override
  Future<List<ExtensionRevision>> _run(_Runtime r) async {
    if (!extensionKinds.contains(_CollectionScope(r.dao).checked(current, installed: true).type)) {
      throw StateError('不是扩展');
    }
    final rows = await _priorRevisions(r, current);
    return [
      for (final o in rows)
        (
          v: o.v,
          updated: o.updated,
          status: o is AutomationObject && !o.enabled ? 'disabled' : o.status ?? 'active',
        ),
    ];
  }
}

void _checkLifecycle(_CollectionScope scope, PrismObject next) {
  if (!extensionKinds.contains(next.type)) throw StateError('请核对扩展');
  if (next is SkillObject && next.status != 'archived') _checkSkillName(scope, next);
  if (!scope.active(next)) {
    if (_inUse(scope, next.id)) throw StateError('仍有其他功能在用');
    return;
  }
  if (next is! SkillObject && next.type != 'automation') {
    scope.unique(next.type, next.title, except: next.id);
  }
  final seen = <String>{};
  void visit(PrismObject o) {
    for (final id in _depends(o)) {
      if (id == next.id) throw StateError('不能循环依赖');
      if (!seen.add(id)) continue;
      final dep = scope.get(id);
      if (dep == null ||
          !scope.active(dep) ||
          !extensionKinds.contains(dep.type) ||
          !scope.allowed(dep)) {
        throw StateError('需要先启用依赖');
      }
      visit(dep);
    }
  }

  visit(next);
  if (next is SchemaObject) {
    final fields = next.fields.map((f) => FieldSpec.parse(f)).nonNulls.toList();
    if (fields.length != next.fields.length) throw ArgumentError('请核对字段定义');
    scope.validate(fields);
  }
  if (next is CalculationObject &&
      (next.network ||
          next.permissions.isNotEmpty ||
          !next.data.containsKey('sample') ||
          next.code == null)) {
    throw StateError('插件声明不可用');
  }
  if (next is ViewObject) {
    final c = scope.get(next.collectionId ?? '');
    final s = c is CollectionObject ? scope.get(c.schemaId ?? '') : null;
    if (c is! CollectionObject ||
        !ViewKind.values.any((k) => k.name == next.kind) ||
        s is SchemaObject && next.fields.any((key) => !s.fields.any((f) => f['id'] == key))) {
      throw ArgumentError('视图和字段不匹配');
    }
  }
}

final class ChangeExtension extends DataRequest<SourceRef> {
  const ChangeExtension.toggle(this.current, this.enabled) : restore = null;
  const ChangeExtension.rollback(this.current, this.restore) : enabled = null;
  final SourceRef current;
  final bool? enabled;
  final int? restore;
  @override
  Future<SourceRef> _run(_Runtime r) async {
    final prior = restore == null
        ? null
        : (await _priorRevisions(r, current, version: restore)).firstOrNull;
    final scope = _CollectionScope(r.dao);
    final old = scope.checked(current, write: true, installed: true);
    if (old.data['status'] == 'quarantined' ||
        old is SkillObject && (!_restorable(scope, old) || _inUse(scope, old.id)) ||
        !scope.field(old, 'status', write: true) ||
        old is AutomationObject && !scope.field(old, 'enabled', write: true)) {
      throw StateError('扩展不可修改');
    }
    if (restore != null) {
      if (prior == null || !scope.allowed(prior)) throw const StaleRevision();
      if (!_restorable(scope, old) || !_restorable(scope, prior)) throw StateError('扩展不可回退');
      _checkLifecycle(scope, prior);
      return r.local.rollbackExtension(old, prior).ref;
    }
    if (enabled == null) throw const StaleRevision();
    final patch = <String, Object?>{
      'status': enabled! ? 'active' : 'disabled',
      if (old is AutomationObject) 'enabled': enabled,
    };
    _checkLifecycle(scope, old.withData(patch));
    return r.local.save([Edit(old.type, patch, id: old.id, expected: old.v)]).single.ref;
  }
}

final class EntryHistory extends DataRequest<List<ViewRow>> {
  const EntryHistory(this.revision, this.entry);
  final ViewVersion revision;
  final SourceRef entry;
  @override
  Future<List<ViewRow>> _run(_Runtime r) async {
    final old = await _priorRevisions(r, entry);
    final scope = _CollectionScope(r.dao);
    final data = scope.checkedView(revision, row: entry);
    final schema = scope.get(data.schema?.id ?? '');
    final book = scope.get(data.item.id);
    if (schema is! SchemaObject ||
        book is! CollectionObject ||
        scope.checked(entry) is! EntryObject) {
      throw StateError('资料不可用');
    }
    return [
      for (final o in old)
        if (o is EntryObject && o.schemaId == schema.id)
          if (scope.row(
                o,
                schema: schema,
                specs: data.fields,
                historical: true,
                concealed: schema.fields.length != data.fields.length,
              )
              case final ViewRow row)
            row,
    ];
  }
}

/// Resolve inputs strictly from current, permitted fields. Re-evaluate the
/// binding, row and plugin after network waits, including on a cache hit.
final class ComputeCell extends DataRequest<String?> {
  const ComputeCell(this.sheet, this.row, this.index, this.plugin);
  final ViewVersion sheet;
  final SourceRef row, plugin;
  final int index;
  @override
  Future<String?> _run(_Runtime r) async {
    (ComputedColumn, Json) bind() {
      final scope = _CollectionScope(r.dao);
      final data = scope.checkedView(sheet, row: row);
      final entry = scope.checked(row);
      final book = scope.get(sheet.book.id);
      if (entry is! EntryObject ||
          book is! CollectionObject ||
          !scope.field(entry, 'values') ||
          entry.schemaId != data.schema?.id ||
          index < 0 ||
          index >= data.columns.length ||
          r.dao.hasConflict(entry.id) ||
          r.dao.privacyPending) {
        throw const StaleRevision();
      }
      final column = data.columns[index];
      if (column.plugin.id != plugin.id ||
          column.plugin.v != plugin.v ||
          scope.checked(plugin) is! PluginObject) {
        throw const StaleRevision();
      }
      final input = <String, Object?>{};
      for (final key in column.inputs.keys.toList()..sort()) {
        final id = column.inputs[key]!;
        final f = data.fields.where((f) => f.id == id).firstOrNull;
        final v = data.rows.single.values[id];
        if (f == null ||
            !scope.field(entry, id) ||
            v == null ||
            !f.accepts(v) ||
            v is String && v.startsWith('data:')) {
          throw StateError('计算字段不可用');
        }
        input[key] = v;
      }
      return (column, input);
    }

    final (column, args) = bind();
    final hash = sha256.convert(utf8.encode(jsonEncode(args))).toString();
    final key = (plugin.id, plugin.v!, hash);
    final cached = r._computed[key];
    if (cached != null) {
      final result = await cached;
      bind();
      return column.format(result);
    }
    final job = r.compute(
      plugin.id,
      plugin.v!,
      args,
      verify: () {
        final (_, latest) = bind();
        if (jsonEncode(latest) != jsonEncode(args)) throw const StaleRevision();
      },
    );
    if (r._computed.length >= 256) {
      final _ = r._computed.remove(r._computed.keys.first);
    }
    r._computed[key] = job;
    try {
      final result = await job;
      bind();
      return column.format(result);
    } catch (_) {
      if (identical(r._computed[key], job)) {
        final _ = r._computed.remove(key);
      }
      rethrow;
    }
  }
}

/// A newly paired heads-only device may not yet know which fields in an
/// earlier schema were references. Until the owner requests those definitions,
/// such entries are not eligible for projection, editing or aggregation.
final class LoadPriorDefinitions extends DataRequest<int> {
  const LoadPriorDefinitions(this.current);
  final SourceRef current;
  @override
  Future<int> _run(_Runtime r) async {
    final scope = _CollectionScope(r.dao);
    if (scope.checked(current) is! SchemaObject || !r.dao.mobile) return 0;
    final wanted = <int>{
      for (final entry in scope.objects(['entry'], parent: current.id, key: 'schemaId'))
        if (entry.data['schemaVersion'] case final int v
            when v > 0 && v < current.v! && r.dao.revision(current.id, v) == null)
          v,
    };
    if (wanted.isEmpty) return 0;
    final old = await _priorRevisions(r, current);
    _CollectionScope(r.dao).checked(current);
    return r.dao.write(() {
      var count = 0;
      for (final o in old.whereType<SchemaObject>()) {
        if (wanted.remove(o.v)) {
          r.dao.putHistory(o);
          count++;
        }
      }
      if (count > 0) r.dao.changed(current.id, 'schema');
      return count;
    });
  }
}
