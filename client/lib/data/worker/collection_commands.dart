part of 'data_worker.dart';

/// Commands have a closed vocabulary. They carry the *displayed* revisions,
/// never a script, SQL, a serialized command, or a version read at tap time.
extension _Checks on _CollectionScope {
  PrismObject checked(SourceRef ref, {bool write = false, bool installed = false}) {
    final o = get(ref.id);
    if (o == null || ref.v == null || !ref.matches(o)) throw const StaleRevision();
    if (!allowed(o, write: write) || !installed && !active(o)) throw StateError('操作不可用');
    return o;
  }

  CollectionData checkedView(ViewVersion revision, {bool write = false, SourceRef? row}) {
    final book = checked(revision.book, write: write);
    if (book.data['schemaId'] != revision.schema?.id) throw const StaleRevision();
    if (revision.schema != null) checked(revision.schema!, write: write);
    if (revision.view != null) checked(revision.view!, write: write);
    final data = load(
      (id: book.id, view: revision.view?.id),
      headerOnly: row == null,
      onlyRow: row?.id,
    );
    if (data == null ||
        data.version.view?.id != revision.view?.id ||
        write && !data.editable ||
        row != null &&
            (data.rows.length != 1 ||
                data.rows.single.version != row.v ||
                write && data.rows.single.readOnly)) {
      throw const StaleRevision();
    }
    return data;
  }

  void unique(String type, String name, {String? except}) {
    if (name.trim().isEmpty || name.length > 200) throw const FormatException('请填写名称');
    if (objects([type]).any(
      (o) => o.id != except && active(o) && stringValue(o.data['title'])?.trim() == name.trim(),
    )) {
      throw ArgumentError('名称已使用');
    }
  }

  void validate(Iterable<FieldSpec> fields) {
    final ids = <String>{};
    for (final f in fields) {
      if (!ids.add(f.id) || FieldSpec.parse(f.toJson()) == null || ids.length > 128) {
        throw const FormatException('请核对字段');
      }
    }
  }
}

final class CreateCollection extends DataRequest<String> {
  const CreateCollection(
    this.title,
    this.color, {
    this.schema,
    this.createSchema = false,
    this.topic = false,
  });
  final String title, color;
  final SourceRef? schema;
  final bool createSchema, topic;
  @override
  String _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final name = title.trim();
    final type = topic ? 'topic' : 'collection';
    scope.unique(type, name);
    if (!const {'dawn', 'noon', 'gold', 'dusk', 'night'}.contains(color) ||
        topic && (schema != null || createSchema)) {
      throw ArgumentError('请核对集合');
    }
    if (schema != null && scope.checked(schema!) is! SchemaObject) throw const StaleRevision();
    final schemaId = createSchema ? PrismIds.operationId() : schema?.id;
    if (createSchema) scope.unique('schema', name);
    final id = PrismIds.operationId();
    return r.local
        .save([
          if (createSchema)
            Edit('schema', {
              'title': name,
              'fields': [const FieldSpec('name', '名称', FieldKind.text, required: true).toJson()],
            }, id: schemaId),
          Edit(type, {
            'title': name,
            'schemaId': ?schemaId,
            'color': color,
            'members': <String>[],
          }, id: id),
        ])
        .last
        .id;
  }
}

final class AddCollectionMember extends DataRequest<void> {
  const AddCollectionMember(this.parent, this.member);
  final SourceRef parent, member;
  @override
  void _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final target = scope.checked(parent, write: true);
    final note = scope.checked(member);
    if (!const {'topic', 'collection'}.contains(target.type) ||
        !displayTypes.contains(note.type) ||
        !scope.field(target, 'members', write: true)) {
      throw StateError('无法收录');
    }
    final members = stringList(target.data['members']);
    if (members.contains(note.id)) return;
    r.local.save([
      Edit(
        target.type,
        {
          'members': [...members, note.id],
        },
        id: target.id,
        expected: target.v,
      ),
    ]);
  }
}

final class CreateView extends DataRequest<String> {
  const CreateView(
    this.parent,
    this.title,
    this.kind, {
    this.group,
    this.fields = const [],
    this.plugin,
    this.schema,
    this.inputs = const {},
  });
  final SourceRef parent;
  final String title;
  final ViewKind kind;
  final String? group;
  final List<String> fields;
  final SourceRef? plugin, schema;
  final Map<String, String> inputs;
  @override
  String _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final target = scope.checked(parent, write: true);
    if (target is! CollectionObject) throw const StaleRevision();
    scope.unique('view', title);
    final sheet = scope.load((id: target.id, view: null), headerOnly: true)!;
    if (schema != null && (schema!.id != sheet.schema?.id || schema!.v != sheet.schema?.version)) {
      throw const StaleRevision();
    }
    final ids = sheet.fields.map((f) => f.id).toSet();
    if (!ids.containsAll(fields) ||
        group != null && !ids.contains(group) ||
        kind == ViewKind.form && sheet.schema == null ||
        kind == ViewKind.board &&
            !sheet.fields.any(
              (f) =>
                  !f.multiple &&
                  (f.id == group && f.kind == FieldKind.text ||
                      f.kind == FieldKind.enumValue && (group == null || group == f.id)),
            )) {
      throw const FormatException('请核对分组字段');
    }
    if (plugin != null) {
      final template = scope.computation(scope.checked(plugin!));
      if (kind != ViewKind.table || template == null || !template.permits(inputs, sheet.fields)) {
        throw const FormatException('请核对计算字段');
      }
    }
    return r.local
        .save([
          Edit('view', {
            'title': title.trim(),
            'kind': kind.name,
            'collectionId': target.id,
            if (fields.isNotEmpty) 'fields': fields,
            'group': ?group,
            // A calculation decorates the table. It can be disabled without
            // taking the rest of this view out of service.
            if (plugin != null)
              'computed': [
                {'pluginId': plugin!.id, 'inputs': inputs},
              ],
          }),
        ])
        .single
        .id;
  }
}

/// In-use fields can be renamed and new optional fields can be added. No
/// dynamic values or unknown field attributes are rewritten on schema edit.
final class UpdateFields extends DataRequest<void> {
  const UpdateFields(this.book, this.schema, this.fields);
  final SourceRef book;
  final SourceRef? schema;
  final List<FieldSpec> fields;
  @override
  void _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final parent = scope.checked(book, write: true);
    if (parent is! CollectionObject || parent.schemaId != schema?.id) throw const StaleRevision();
    scope.validate(fields);
    if (schema == null) {
      final id = PrismIds.operationId();
      scope.unique('schema', parent.title);
      r.local.save([
        Edit('schema', {
          'title': parent.title,
          'fields': fields.map((f) => f.toJson()).toList(),
        }, id: id),
        Edit('collection', {'schemaId': id}, id: parent.id, expected: parent.v),
      ]);
      return;
    }
    final old = scope.checked(schema!, write: true);
    if (old is! SchemaObject) throw const StaleRevision();
    final edits = {for (final f in fields) f.id: f};
    final next = <Json>[];
    for (final raw in old.fields) {
      final f = edits.remove(raw['id']);
      if (f == null) {
        next.add(raw);
        continue;
      }
      if (!scope.fieldAllowed(old, raw, write: true)) {
        next.add(raw);
        continue;
      }
      if (f.kind.wire != raw['type'] ||
          f.multiple != (raw['multiple'] == true) ||
          f.required != (raw['required'] == true) ||
          !f.options.toSet().containsAll(stringList(raw['options']))) {
        throw ArgumentError('字段还在使用');
      }
      next.add({...raw, 'label': f.label, if (f.kind == FieldKind.enumValue) 'options': f.options});
    }
    if (edits.values.any((f) => f.required) &&
        scope.objects(['entry'], parent: old.id, key: 'schemaId').isNotEmpty) {
      throw ArgumentError('请先增加可选字段');
    }
    next.addAll(edits.values.map((f) => f.toJson()));
    if (next.length > 128) throw ArgumentError('字段过多');
    r.local.save([
      Edit('schema', {'fields': next}, id: old.id, expected: old.v),
    ]);
  }
}

final class WriteEntry extends DataRequest<SourceRef> {
  const WriteEntry(this.revision, this.values, {this.entry, this.title});
  final ViewVersion revision;
  final SourceRef? entry;
  final String? title;
  final Json values;

  Object? _convert(Object? value, Object? previous) {
    if (value is List<Object?>) return value.map((v) => _convert(v, previous)).toList();
    if (value is RetainedMedia) {
      if (previous is! List<Object?> || value.slot < 0 || value.slot >= previous.length) {
        throw const StaleRevision();
      }
      return previous[value.slot];
    }
    if (value is! PickedContent) return value;
    if (value.bytes.isEmpty || value.bytes.length > 8 * 1024 * 1024) throw ArgumentError('请核对附件');
    final mime = switch (p.extension(value.name).toLowerCase()) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      '.gif' => 'image/gif',
      '.pdf' => 'application/pdf',
      '.md' || '.txt' => 'text/plain',
      _ => 'application/octet-stream',
    };
    return 'data:$mime;base64,${base64Encode(value.bytes)}';
  }

  @override
  SourceRef _run(_Runtime r) {
    final scope = _CollectionScope(r.dao);
    final data = scope.checkedView(revision, write: true, row: entry);
    final book = scope.get(data.item.id)!;
    final schema = scope.get(data.schema?.id ?? '');
    if (schema is! SchemaObject || book is! CollectionObject) throw const StaleRevision();
    final old = entry == null ? null : scope.checked(entry!, write: true);
    if (old != null &&
        (old is! EntryObject ||
            old.schemaId != schema.id ||
            !scope.field(old, 'values', write: true) ||
            old.deferred != null)) {
      throw const StaleRevision();
    }
    final existing = old == null ? null : r.dao.head(old.id, media: true)!;
    final previous = existing?.data.mapAt('values') ?? const <String, Object?>{};
    final patches = <String, Object?>{};
    for (final edit in values.entries) {
      final f = data.fields.where((f) => f.id == edit.key).firstOrNull;
      if (f == null || f.readOnly || old != null && !scope.field(old, edit.key, write: true)) {
        throw StateError('字段不可编辑');
      }
      final value = f.kind == FieldKind.media
          ? _convert(edit.value, previous[edit.key])
          : edit.value;
      if (!f.accepts(value)) throw ArgumentError('请核对字段');
      if (f.kind == FieldKind.ref && value != null && value != '') {
        for (final id in value is List<Object?> ? value : [value]) {
          final target = scope.get(id! as String);
          if (target == null ||
              scope.safeTitle(target) == null ||
              !referenceTypes.contains(target.type) ||
              f.target != null && f.target != target.type) {
            throw StateError('引用不可用');
          }
        }
      }
      patches[edit.key] = value;
    }
    final next = {...previous, ...patches};
    final all = schema.fields.map((raw) => FieldSpec.parse(raw)).nonNulls.toList();
    if (all.length != schema.fields.length ||
        next.keys.any((key) => !all.any((f) => f.id == key)) ||
        all.any((f) => !f.accepts(next[f.id]))) {
      throw ArgumentError('请核对字段');
    }
    if (title != null && old != null && !scope.field(old, 'title', write: true)) {
      throw StateError('不能修改名称');
    }
    final targetId = old?.id ?? PrismIds.operationId();
    final proposed = PrismObject.fromJson({
      ...?old?.toJson(),
      'id': targetId,
      'type': 'entry',
      'v': (old?.v ?? 0) + 1,
      'created': old?.created ?? DateTime.now().toUtc().toIso8601String(),
      'data': {
        ...?old?.data,
        'schemaId': schema.id,
        'schemaVersion': schema.v,
        'values': next,
        'title': ?title,
      },
    });
    if (!scope.allowed(proposed, write: true) ||
        !scope.field(proposed, 'values', write: true) ||
        patches.keys.any((key) => !scope.field(proposed, key, write: true)) ||
        title != null && !scope.field(proposed, 'title', write: true)) {
      throw StateError('不能修改受限字段');
    }
    final edit = Edit(
      'entry',
      {
        'schemaId': schema.id,
        'schemaVersion': schema.v,
        'values': patches,
        if (title != null) 'title': title!.trim(),
      },
      id: targetId,
      expected: entry?.v ?? 0,
      replaceMedia: true,
    );
    return r.local.save([edit]).single.ref;
  }
}
