part of 'data_worker.dart';

/// Lives for exactly one synchronous projection. No memoized grant survives
/// an await, a policy edit, a purge, or a change of device.
final class _CollectionScope {
  _CollectionScope(this.dao);
  final ObjectDao dao;
  final _cache = <String, PrismObject?>{};
  PrismObject? get(String id) => _cache.putIfAbsent(id, () => dao.head(id));
  late final policy = PolicyEvaluator(get, version: dao.revision, fieldProjection: true);

  Iterable<PrismObject> objects(Iterable<String> types, {String? parent, String? key}) sync* {
    final rows = dao.sql.select(
      '''
      SELECT id FROM objects_head WHERE deleted=0 AND local=0
      AND type IN (SELECT value FROM json_each(?))
      ${parent == null ? '' : 'AND json_extract(data_json,?)=?'}
      ORDER BY updated DESC,id''',
      [
        jsonEncode(types.toList()),
        if (parent != null) ...['\$.$key', parent],
      ],
    );
    for (final row in rows) {
      final o = get(row['id']! as String);
      if (o != null) yield o;
    }
  }

  bool allowed(PrismObject? o, {bool write = false}) {
    if (o == null ||
        o.local ||
        o.deleted ||
        o.toJson()['stale'] == true ||
        o.data['stale'] == true ||
        o.data['status'] == 'stale') {
      return false;
    }
    try {
      return policy.canProject(o) &&
          // A derived text or quote can repeat values verbatim. Project it
          // only if each cited source also passes the whole-object check.
          o.evidence.every((r) => dao.policy.canProject(get(r.id))) &&
          policy.allows(o, write: write) &&
          (!write || !dao.hasConflict(o.id));
    } on TypeError {
      return false;
    } on FormatException {
      return false;
    }
  }

  bool field(PrismObject o, String key, {bool write = false}) {
    final mode = policy.mode(o, field: key);
    return mode == AccessMode.full || !write && mode == AccessMode.readOnly;
  }

  bool active(PrismObject o) => (o.data['status'] ?? 'active') == 'active';
  bool fieldAllowed(PrismObject schema, Json raw, {bool write = false}) {
    final key = raw['id'];
    if (key is! String || !field(schema, key, write: write)) return false;
    final restriction = raw['policy'];
    final mode = restriction is Json
        ? restriction['mode']
        : restriction ?? raw['mode'] ?? raw['access'];
    if (!field(schema, 'fields', write: write)) return false;
    for (final rule in policy.policy?.rules ?? const <Json>[]) {
      if (rule['type'] != 'entry' ||
          rule['id'] != null ||
          rule['from'] != null ||
          rule['to'] != null ||
          rule['collectionId'] != null ||
          rule['schemaId'] != null && rule['schemaId'] != schema.id) {
        continue;
      }
      final selected = rule['field'] ?? rule['fieldId'] ?? rule['fields'] ?? rule['fieldIds'];
      if (selected == null) continue;
      final keys = selected is List<Object?> ? selected : [selected];
      if ((keys.contains(key) || keys.contains('*')) && (rule['mode'] != 'read_only' || write)) {
        return false;
      }
    }
    return raw['hidden'] != true &&
        raw['private'] != true &&
        raw['restricted'] != true &&
        raw['visible'] != false &&
        raw['denied'] != true &&
        !const {'denied', 'no_analysis', 'hidden', 'private', 'restricted'}.contains(mode) &&
        (!write || mode != 'read_only' && raw['readOnly'] != true);
  }

  CatalogItem? catalog(PrismObject o, {bool installed = false}) {
    if (!allowed(o) || !field(o, 'title') || !installed && !active(o)) return null;
    final title = stringValue(o.data['title']);
    return (
      id: o.id,
      type: o.type,
      title: title ?? (o.type == 'automation' ? '定时任务' : '未命名'),
      version: o.v,
      author: o.author,
      created: o.created,
      color: stringValue(o.data['color']),
      status: o.type == 'automation' && o.data['enabled'] != true && active(o)
          ? 'disabled'
          : stringValue(o.data['status']) ?? 'active',
      writable:
          allowed(o, write: true) &&
          (!installed ||
              field(o, 'status', write: true) &&
                  (o is! AutomationObject || field(o, 'enabled', write: true))),
      parent: stringValue(o.data['collectionId']),
    );
  }

  /// Per-field projections do not authorize copying a raw title or summary
  /// derived from a hidden value. When necessary, rebuild from safe scalars.
  String? safeTitle(PrismObject o) {
    if (!allowed(o) || !field(o, 'title')) return null;
    if (o is EntryObject) {
      final schema = get(stringValue(o.data['schemaId']) ?? '');
      if (schema is! SchemaObject || !active(schema)) return null;
      final raw = schema.data['fields'];
      if (raw is! List<Object?>) return null;
      if (!field(o, 'values') ||
          raw.any((f) => f is! Json || !fieldAllowed(schema, f) || !field(o, f['id']! as String))) {
        return '一条记录';
      }
    }
    final title = stringValue(o.data['title']);
    final text = field(o, 'text') ? stringValue(o.data['text']) : null;
    return title ??
        (text == null ? '未命名' : String.fromCharCodes(text.runes.take(100)).split('\n').first);
  }

  List<SourceRef> sources(PrismObject o) => [
    for (final r in o.evidence)
      if (r.matches(get(r.id)) && allowed(get(r.id))) r,
  ];

  ViewRow? row(
    PrismObject o, {
    SchemaObject? schema,
    List<FieldSpec> specs = const [],
    bool writable = false,
    bool concealed = false,
    bool historical = false,
  }) {
    if (!displayTypes.contains(o.type) || !allowed(o)) return null;
    final values = o.data['values'];
    final input = values is Json ? values : const <String, Object?>{};
    final same = o is EntryObject && schema != null && schema.id == o.data['schemaId'];
    final locked = <String>{};
    final denied = <String>{};
    final targets = <String, String>{};
    final visible = <String, Object?>{};
    final links = <String, String>{};
    final media = <String>{};
    late final paths = [
      if (!historical)
        for (final link in dao.sql.select('SELECT path FROM media_links WHERE owner=?', [
          'head/${o.id}',
        ]))
          jsonDecode(link['path']! as String) as List<Object?>,
    ];
    var private = concealed;
    var invalid = false;
    if (same) {
      if (values is! Json) invalid = true;
      for (final f in specs) {
        if (!field(o, f.id) || !field(o, 'values')) {
          locked.add(f.id);
          denied.add(f.id);
          private = true;
          continue;
        }
        if (!field(o, f.id, write: true) || !field(o, 'values', write: true) || f.readOnly) {
          locked.add(f.id);
        }
        final raw = input[f.id];
        if (f.kind == FieldKind.media) {
          final attached = paths.where((p) => p.length >= 2 && p[0] == 'values' && p[1] == f.id);
          if (attached.isNotEmpty) {
            media.add(f.id);
            visible[f.id] = f.multiple
                ? ([
                    for (final p in attached)
                      if (p.length == 3 && p[2] is int) (slot: p[2]! as int),
                  ]..sort((a, b) => a.slot.compareTo(b.slot)))
                : true;
          }
          continue;
        }
        if (raw == null || raw == '') continue;
        if (!f.accepts(raw)) {
          invalid = true;
          continue;
        }
        if (f.kind == FieldKind.ref) {
          for (final id in raw is List<Object?> ? raw : [raw]) {
            final target = get(id! as String);
            if (target == null || f.target != null && target.type != f.target) return null;
            final name = safeTitle(target);
            if (name == null) return null;
            links[target.id] = name;
            targets[target.id] = target.type;
          }
        }
        visible[f.id] = raw;
      }
    }
    final title = field(o, 'title') && !private ? stringValue(o.data['title']) : null;
    final text = field(o, 'text') && !private ? stringValue(o.data['text']) : null;
    final first = specs
        .where((f) => f.kind == FieldKind.text)
        .map((f) => stringValue(visible[f.id]))
        .nonNulls
        .firstOrNull;
    final display =
        title ??
        first ??
        (text == null ? '一条记录' : String.fromCharCodes(text.runes.take(100)).split('\n').first);
    if (!same && o is EntryObject) {
      final safe = safeTitle(o);
      // A manual member may belong to an unrelated schema.
      if (safe == null || safe == '一条记录') return null;
    }
    final refs = sources(o);
    for (final ref in refs) {
      final source = get(ref.id);
      if (source != null) {
        final name = safeTitle(source);
        if (name != null) {
          links[ref.id] = name;
          targets[ref.id] = source.type;
        }
      }
    }
    final photo =
        !historical &&
        field(o, 'photo') &&
        field(o, 'photos') &&
        (o.deferred != null && o.deferred!.images > 0 ||
            paths.any((p) => p.isNotEmpty && (p.first == 'photo' || p.first == 'photos')));
    return ViewRow(
      ref: o.ref,
      type: o.type,
      title: display,
      text: text ?? '',
      created: field(o, 'created') ? o.created : '',
      updated: field(o, 'updated') ? o.updated : '',
      author: o.author,
      values: visible,
      links: links,
      locked: locked,
      hidden: denied,
      targetTypes: targets,
      references: refs,
      photo: photo,
      cover: media.firstOrNull,
      quote: field(o, 'quote') && (o.data['quote'] == true || stringValue(o.data['quote']) != null),
      source: field(o, 'source') ? stringValue(o.data['source']) : null,
      exception: field(o, 'exception') ? stringValue(o.data['exception']) : null,
      time: {
        for (final key in ['start', 'occurred', 'date'])
          if (field(o, key) && o.data[key] is String) key: o.data[key]! as String,
      },
      readOnly:
          !same ||
          !writable ||
          invalid ||
          o.deferred != null ||
          !allowed(o, write: true) ||
          input.keys.any((k) => !specs.any((f) => f.id == k) && !concealed),
    );
  }

  CalculationTemplate? computation(PrismObject? plugin) {
    if (plugin is! PluginObject ||
        !active(plugin) ||
        !allowed(plugin) ||
        !dao.policy.allows(plugin) ||
        !field(plugin, 'title') ||
        !field(plugin, 'sample') ||
        !field(plugin, 'version') ||
        plugin.data['network'] == true ||
        (plugin.data['permissions'] != null &&
            (plugin.data['permissions'] is! List<Object?> ||
                (plugin.data['permissions']! as List<Object?>).isNotEmpty)) ||
        policy.policy?.disabledTools.any({plugin.id, 'prism:calculate', 'calculate'}.contains) ==
            true) {
      return null;
    }
    final sample = plugin.data['sample'];
    if (sample is! Json || sample.isEmpty || sample.length > 128) return null;
    final args = <String, FieldKind>{};
    for (final e in sample.entries) {
      if (!validId(e.key)) return null;
      final kind = switch (e.value) {
        num() => FieldKind.number,
        String() => FieldKind.text,
        bool() => FieldKind.boolean,
        _ => null,
      };
      if (kind == null) return null;
      args[e.key] = kind;
    }
    return CalculationTemplate(plugin.ref, stringValue(plugin.data['title']) ?? '计算插件', args);
  }

  /// Explicit bindings or a declared plugin dependency with matching sample
  /// keys. No global search for a plausible formula and no code inference.
  List<ComputedColumn> bindings(PrismObject? view, PrismObject book, List<FieldSpec> fields) {
    if (view == null || !allowed(view) || !field(view, 'computed') || !field(book, 'computed')) {
      return [];
    }
    final raw = view.data['computed'] ?? book.data['computed'];
    if (raw != null && !ComputedColumn.validDeclaration(raw)) return [];
    final declared = <Json>[
      if (raw is List<Object?>)
        ...raw.whereType<Json>()
      else if (raw is Json)
        raw
      else ...[
        for (final id in {
          if (field(book, 'dependencies')) ...stringList(book.data['dependencies']),
          if (field(view, 'dependencies')) ...stringList(view.data['dependencies']),
          if (field(view, 'pluginId')) ?stringValue(view.data['pluginId']),
          if (field(book, 'pluginId')) ?stringValue(book.data['pluginId']),
        })
          {'pluginId': id},
      ],
    ];
    final entries = <ComputedColumn>[];
    for (final spec in declared.take(16)) {
      final id = stringValue(spec['pluginId']);
      if (id == null) continue;
      final plugin = get(id);
      final template = computation(plugin);
      if (plugin == null || template == null) continue;
      final inputs = spec['inputs'] ?? {for (final key in template.arguments.keys) key: key};
      if (inputs is! Json || !template.permits(inputs, fields)) continue;
      final decimals = spec['decimals'];
      final name = template.title;
      entries.add(
        ComputedColumn(
          plugin: plugin.ref,
          name: name,
          label: stringValue(spec['label']) ?? name,
          release: stringValue(plugin.data['version']) ?? '${plugin.v}',
          inputs: inputs.cast<String, String>(),
          after: stringValue(spec['after']),
          output: stringValue(spec['output']),
          prefix: stringValue(spec['prefix']) ?? '',
          decimals: decimals is int && decimals >= 0 && decimals <= 10 ? decimals : null,
        ),
      );
    }
    return entries;
  }

  CollectionData? load(ViewKey key, {bool headerOnly = false, String? onlyRow}) {
    final book = get(key.id);
    if (book is! CollectionObject && book is! TopicObject) return null;
    final item = catalog(book!);
    if (item == null) return null;
    final topic = book is TopicObject;
    final schemaId = book.data['schemaId'];
    final obj = schemaId is String ? get(schemaId) : null;
    final schema = obj is SchemaObject && active(obj) && allowed(obj) ? obj : null;
    final template = schema == null ? null : catalog(schema);
    final specs = <FieldSpec>[];
    final hidden = <String>{};
    final rawFields = schema?.data['fields'];
    var malformed =
        schemaId != null && (template == null || rawFields is! List<Object?>) ||
        rawFields is List<Object?> && rawFields.length > 128;
    if (schema != null && rawFields is List<Object?>) {
      final seen = <String>{};
      for (final raw in rawFields) {
        if (raw is! Json || !validId(raw['id']) || !seen.add(raw['id']! as String)) {
          malformed = true;
          continue;
        }
        if (!fieldAllowed(schema, raw) || !field(book, raw['id']! as String)) {
          hidden.add(raw['id']! as String);
          continue;
        }
        final f = FieldSpec.parse(
          raw,
          readOnly:
              !fieldAllowed(schema, raw, write: true) ||
              !field(book, raw['id']! as String, write: true),
        );
        if (f == null) {
          malformed = true;
          continue;
        }
        specs.add(f);
      }
    }
    final q = book.data['query'];
    final query = q is Json ? q : const <String, Object?>{};
    final where = query['where'];
    final badQuery =
        q != null && q is! Json ||
        q != null && !field(book, 'query') ||
        where != null && where is! Json ||
        where is Json &&
            where.entries.any(
              (e) => !validId(e.key) || e.value is Json || e.value is List<Object?>,
            ) ||
        query['type'] != null && query['type'] is! String ||
        query['sort'] != null && query['sort'] is! String ||
        query['desc'] != null && query['desc'] is! bool ||
        query.keys.any((k) => !const {'where', 'type', 'sort', 'desc'}.contains(k));
    malformed |= badQuery;
    final defs = <ViewDefinition>[];
    if (!topic) {
      for (final v in objects(['view'], parent: book.id, key: 'collectionId')) {
        if (!active(v) ||
            !allowed(v) ||
            [
              'title',
              'collectionId',
              'fields',
              'group',
              'kind',
              'where',
              'filter',
              'sort',
            ].any((key) => !field(v, key))) {
          continue;
        }
        final suppressed = specs.where((f) => !field(v, f.id)).map((f) => f.id).toSet();
        defs.add(
          ViewDefinition.parse(
            v,
            book.id,
            specs.where((f) => !suppressed.contains(f.id)).toList(),
            malformedSchema: malformed,
            hidden: {...hidden, ...suppressed},
            readOnly: !allowed(v, write: true),
          ),
        );
      }
      defs.sort((a, b) {
        final left = get(a.id)!, right = get(b.id)!;
        final ai = left.data['order'], bi = right.data['order'];
        if (ai is num && bi is num && ai != bi) return ai.compareTo(bi);
        final c = left.created.compareTo(right.created);
        return c == 0 ? a.id.compareTo(b.id) : c;
      });
    }
    final chosen = key.view ?? stringValue(book.data['defaultViewId']);
    final found = defs.where((v) => v.id == chosen).firstOrNull;
    final missing = key.view != null && found == null;
    final view =
        found ??
        (missing ? null : defs.firstOrNull) ??
        ViewDefinition(
          id: '',
          title: topic ? '主题' : '列表',
          collectionId: book.id,
          kind: topic ? ViewKind.document : ViewKind.list,
          readOnly: malformed || missing,
          fallback: malformed || missing,
        );
    final declaration = view.id.isEmpty ? null : get(view.id);
    if (declaration != null) {
      hidden.addAll(specs.where((f) => !field(declaration, f.id)).map((f) => f.id));
      specs.removeWhere((f) => hidden.contains(f.id));
      for (final (i, f) in specs.indexed) {
        if (!field(declaration, f.id, write: true)) {
          specs[i] = FieldSpec.parse(f.toJson(), readOnly: true)!;
        }
      }
    }
    final columns = view.kind == ViewKind.table && !view.fallback
        ? bindings(declaration, book, specs)
        : const <ComputedColumn>[];
    final rows = <ViewRow>[], sections = <ViewRow>[];
    final members = field(book, 'members') ? stringList(book.data['members']) : const <String>[];
    final memberIds = members.toSet();
    final conditions = where is Json ? where : const <String, Object?>{};
    final inaccessible =
        conditions.keys.any(hidden.contains) || view.where.keys.any(hidden.contains);
    var missingDefinitions = false;
    if (!headerOnly) {
      final auto = !topic && !badQuery && (schemaId != null || q != null);
      // A single-cell command goes through precisely the same projection
      // and membership predicates, without materializing the other rows.
      final candidates = <String, PrismObject>{
        if (onlyRow != null && get(onlyRow) != null)
          onlyRow: get(onlyRow)!
        else if (onlyRow == null) ...{
          for (final id in members)
            if (get(id) case final PrismObject o) id: o,
          if (auto)
            for (final o in objects(
              query['type'] is String
                  ? [query['type']! as String]
                  : schema != null
                  ? ['entry']
                  : displayTypes,
              parent: stringValue(schemaId),
              key: 'schemaId',
            ))
              if (displayTypes.contains(o.type)) o.id: o,
        },
      };
      for (final o in candidates.values) {
        if (dao.mobile &&
            schema != null &&
            o is EntryObject &&
            o.data['schemaId'] == schema.id &&
            o.data['schemaVersion'] is int &&
            o.schemaVersion! < schema.v &&
            policy.mode(o).index < AccessMode.noAnalysis.index &&
            dao.revision(schema.id, o.schemaVersion!) == null) {
          missingDefinitions = true;
        }
        if (!allowed(o)) continue;
        final pinned = memberIds.contains(o.id);
        if (!pinned &&
            (!auto ||
                schemaId != null && o.data['schemaId'] != schemaId ||
                query['type'] != null && o.type != query['type'])) {
          continue;
        }
        // A view can only narrow membership. Merging maps would overwrite a
        // collection predicate when the view tests the same field.
        final filters = [if (!pinned) ...conditions.entries, ...view.where.entries];
        if (filters.any(
          (e) =>
              hidden.contains(e.key) || !field(o, e.key) || o is EntryObject && !field(o, 'values'),
        )) {
          continue;
        }
        final rowData = row(
          o,
          schema: schema,
          specs: specs,
          concealed: hidden.isNotEmpty,
          writable: !view.readOnly && item.writable && template?.writable == true,
        );
        if (rowData == null || filters.any((e) => rowData.value(e.key) != e.value)) {
          continue;
        }
        rows.add(rowData);
      }
      if (!topic) {
        final sort = view.sort ?? stringValue(query['sort']) ?? 'updated';
        final desc = view.sort == null ? query['desc'] != false : view.desc;
        rows.sort((a, b) {
          final c = compareValues(a.value(sort), b.value(sort));
          return c == 0
              ? a.id.compareTo(b.id)
              : desc
              ? -c
              : c;
        });
      }
      if (onlyRow == null && (view.kind == ViewKind.document || columns.isNotEmpty)) {
        for (final section in objects(['wiki', 'claim'], parent: book.id, key: 'topicId')) {
          if (!allowed(section) || !dao.policy.canProject(section)) continue;
          final s = row(section);
          if (s != null && (s.author != 'bot' || s.references.isNotEmpty)) sections.add(s);
        }
      }
    }
    final contrast = <String, Set<String>>{};
    if (!headerOnly && onlyRow == null && view.kind == ViewKind.compare) {
      final inView = rows.map((r) => r.id).toSet();
      for (final record in dao.sql.select(
        r"""SELECT DISTINCT json_extract(data_json,'$.from') AS origin
            FROM objects_head WHERE type='relation' AND deleted=0
            AND json_extract(data_json,'$.status')='accepted'
            AND json_extract(data_json,'$.kind')='contradicts'""",
      )) {
        final from = record['origin'];
        if (from is! String || !inView.contains(from)) continue;
        final graph = dao.neighborhood(from, includeList: true);
        for (final edge in graph.list['contradicts'] ?? const <Neighbor>[]) {
          if (!inView.contains(edge.node.id)) continue;
          (contrast[from] ??= {}).add(edge.node.id);
          (contrast[edge.node.id] ??= {}).add(from);
        }
      }
    }
    return CollectionData(
      policyVersion: policy.policy?.v ?? 0,
      requiresDefinitions: missingDefinitions,
      contradictions: contrast,
      item: item,
      schema: template,
      views: defs,
      view: view,
      fields: specs,
      rows: rows,
      sections: sections,
      columns: columns,
      filterUnavailable: inaccessible,
    );
  }
}

typedef CollectionEvent = ({String at, String author, int? after, String? workId});

final class CollectionActivity extends DataRequest<List<CollectionEvent>> {
  const CollectionActivity(this.id);
  final String id;
  @override
  List<CollectionEvent> _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    if (!scope.allowed(scope.get(id))) return [];
    final rows = r.dao.sql.select(
      "SELECT payload_json FROM activities WHERE json_extract(payload_json,'\$.targetId')=? ORDER BY at DESC LIMIT 40",
      [id],
    );
    return [
      for (final e in rows.map((row) => Activity(decodeObject(row['payload_json']))))
        if (e.after != null)
          (at: e.at, author: e.author ?? 'system', after: e.after, workId: e.workId),
    ];
  }
}

final class LoadCollection extends DataRequest<CollectionData?> {
  const LoadCollection(this.key);
  final ViewKey key;
  @override
  CollectionData? _run(_Runtime r) => _CollectionScope(r.dao).load(key);
}

final class LoadCatalog extends DataRequest<CollectionCatalog> {
  const LoadCatalog();
  @override
  CollectionCatalog _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final items = scope
        .objects(['collection', 'topic', 'schema'])
        .map((o) => scope.catalog(o))
        .nonNulls
        .toList();
    List<CatalogItem> of(String type) => items.where((o) => o.type == type).toList();
    return (collections: of('collection'), topics: of('topic'), schemas: of('schema'));
  }
}

/// Owner navigation can name a collection excluded from assistant analysis.
/// Dynamic workspaces use the stricter catalog, including for their sidebar.
final class SidebarGroups extends DataRequest<List<CatalogItem>> {
  const SidebarGroups({required this.projected});
  final bool projected;
  @override
  List<CatalogItem> _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final result = <CatalogItem>[];
    for (final o in scope.objects(['collection'])) {
      final item = scope.catalog(o);
      if (item != null) {
        result.add(item);
      } else if (!projected &&
          scope.active(o) &&
          scope.policy.ownerVisible(o) &&
          scope.policy.mode(o) == AccessMode.noAnalysis &&
          o.author == 'user' &&
          scope.policy.mode(o, field: 'title') == AccessMode.noAnalysis &&
          stringValue(o.data['title']) != null) {
        result.add((
          id: o.id,
          type: o.type,
          title: o.title,
          version: o.v,
          author: o.author,
          created: o.created,
          color: stringValue(o.data['color']),
          status: 'active',
          writable: false,
          parent: null,
        ));
      }
      if (result.length == 12) break;
    }
    return result;
  }
}

final class FindCollections extends DataRequest<List<CatalogItem>> {
  const FindCollections(this.query);
  final String query;
  @override
  List<CatalogItem> _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final results = <CatalogItem>[];
    for (final o in scope.objects(['collection', 'topic', 'view'])) {
      final item = scope.catalog(o);
      if (item == null || !item.title.toLowerCase().contains(query.trim().toLowerCase())) continue;
      if (o is ViewObject) {
        final parent = scope.get(item.parent ?? '');
        if (parent is! CollectionObject || scope.catalog(parent) == null) continue;
      }
      results.add(item);
      if (results.length >= 36) break;
    }
    return results;
  }
}

final class CollectionGraph extends DataRequest<Neighborhood> {
  const CollectionGraph(this.key, this.center);
  final ViewKey key;
  final String center;
  @override
  Neighborhood _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final data = scope.load(key);
    if (data == null || data.view.kind != ViewKind.graph) return Neighborhood(null, {});
    final nodes = {
      for (final row in data.rows)
        row.id: PrismObject.fromJson({
          'id': row.id,
          'v': row.version,
          'type': row.type,
          'created': row.created,
          'updated': row.updated,
          'author': row.author,
          'data': {'title': row.title, 'text': row.text},
        }),
    };
    if (!nodes.containsKey(center)) return Neighborhood(null, {});
    final graph = r.dao.neighborhood(center, includeList: true);
    if (graph.center == null) return Neighborhood(null, {});
    final groups = <String, List<Neighbor>>{};
    for (final group in graph.list.entries) {
      for (final link in group.value) {
        final node = nodes[link.node.id];
        if (node == null || !scope.allowed(link.relation)) continue;
        (groups[group.key] ??= []).add((node: node, relation: link.relation));
      }
    }
    return Neighborhood(nodes[center], groups, includeList: true);
  }
}

final class CollectionChoices extends DataRequest<List<ObjectChoice>> {
  const CollectionChoices(this.query, {this.type, this.exclude, this.limit = 40});
  final String query;
  final String? type, exclude;
  final int limit;
  @override
  List<ObjectChoice> _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final rows = <ObjectChoice>[];
    if (type != null && !referenceTypes.contains(type)) return rows;
    final q = query.trim().toLowerCase();
    for (final o in scope.objects(type == null ? referenceTypes : [type!])) {
      if (o.id == exclude) continue;
      final title = scope.safeTitle(o);
      if (title == null || !title.toLowerCase().contains(q)) continue;
      rows.add((ref: o.ref, title: title, type: o.type));
      if (rows.length >= limit) break;
    }
    return rows;
  }
}

/// Only promoted media slots are resolved. A file path or remote URL in a
/// declaration is never opened. Deferred originals use the existing encrypted
/// download cache, including its id + version checks.
final class CollectionCover extends DataRequest<Uint8List?> {
  const CollectionCover(this.source, {this.field});
  final SourceRef source;
  final String? field;
  @override
  Future<Uint8List?> _run(_Runtime r) async {
    void check() {
      final scope = _CollectionScope(r.dao);
      final o = scope.get(source.id);
      if (o == null ||
          !source.matches(o) ||
          !scope.allowed(o) ||
          !scope.field(o, field ?? 'photo') ||
          field == null && !scope.field(o, 'photos')) {
        throw const StaleRevision();
      }
      if (field != null) {
        final schema = scope.get(stringValue(o.data['schemaId']) ?? '');
        if (schema is! SchemaObject ||
            !scope.field(o, 'values') ||
            !scope.allowed(schema) ||
            !schema.fields.any(
              (f) => f['id'] == field && f['type'] == 'media' && scope.fieldAllowed(schema, f),
            )) {
          throw StateError('附件不可用');
        }
      }
    }

    check();
    if (field == null) {
      final media = await ReadMedia(source.id, source.v!)._run(r);
      check();
      return media.images.firstOrNull;
    }
    final full = r.dao.head(source.id, media: true);
    final value = full?.data.mapAt('values')?[field];
    final url = value is List<Object?> ? value.firstOrNull : value;
    if (url is! String || !url.startsWith('data:image/')) return null;
    return UriData.parse(url).contentAsBytes();
  }
}
