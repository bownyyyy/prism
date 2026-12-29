import 'package:prism_client/core/ids.dart';
import 'package:prism_client/domain/models/prism_object.dart';

enum FieldKind {
  text('文本'),
  number('数字'),
  date('日期'),
  boolean('勾选'),
  enumValue('选项'),
  ref('引用'),
  media('附件');

  const FieldKind(this.label);
  final String label;
  String get wire => this == enumValue ? 'enum' : name;
}

enum ViewKind {
  list('列表'),
  table('表格'),
  gallery('画廊'),
  document('文档'),
  form('表单'),
  timeline('时间线'),
  calendar('日历'),
  board('看板'),
  compare('对照'),
  graph('关系图'),
  chart('图表'),
  map('地图');

  const ViewKind(this.label);
  final String label;
}

const extensionKinds = {'schema', 'collection', 'view', 'skill', 'tool', 'plugin', 'automation'};
const displayTypes = {
  'record',
  'experience',
  'question',
  'answer',
  'direction',
  'method',
  'understanding',
  'entry',
  'artifact',
  'action',
  'wiki',
  'claim',
  'stage',
  'attachment',
};

const referenceTypes = {...displayTypes, 'topic', 'collection', 'memory', 'view'};

String? stringValue(Object? value) => value is String && value.trim().isNotEmpty ? value : null;
bool validId(Object? value) => value is String && PrismIds.isValid(value);
List<String> stringList(Object? value) =>
    value is List<Object?> ? value.whereType<String>().toList() : const [];
bool _ids(Object? value) =>
    value is List<Object?> && value.every(validId) && value.toSet().length == value.length;

/// Only use valid calendar dates. DateTime.tryParse alone accepts February 31.
DateTime? fieldDate(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}($|[T ])').hasMatch(value)) return null;
  final d = DateTime.tryParse(value);
  final day = DateTime.tryParse(value.substring(0, 10));
  if (d == null || day == null || !day.toIso8601String().startsWith(value.substring(0, 10))) {
    return null;
  }
  return d.toLocal();
}

final class FieldSpec {
  const FieldSpec(
    this.id,
    this.label,
    this.kind, {
    this.required = false,
    this.multiple = false,
    this.options = const [],
    this.target,
    this.unit,
    this.readOnly = false,
  });
  final String id, label;
  final FieldKind kind;
  final bool required, multiple, readOnly;
  final List<String> options;
  final String? target, unit;

  static FieldSpec? parse(Object? raw, {bool readOnly = false}) {
    if (raw is! Json || !validId(raw['id']) || stringValue(raw['label']) == null) return null;
    final kind = FieldKind.values.where((k) => k.wire == raw['type']).firstOrNull;
    if (kind == null ||
        ['multiple', 'required'].any((k) => raw[k] != null && raw[k] is! bool) ||
        raw['target'] != null && !validId(raw['target'])) {
      return null;
    }
    final options = stringList(raw['options']);
    if (kind == FieldKind.enumValue &&
        (options.isEmpty ||
            options.any((s) => s.trim().isEmpty) ||
            options.length != (raw['options']! as List<Object?>).length)) {
      return null;
    }
    return FieldSpec(
      raw['id']! as String,
      raw['label']! as String,
      kind,
      required: raw['required'] == true,
      multiple: raw['multiple'] == true,
      options: options.toSet().toList(),
      target: stringValue(raw['target']),
      unit: stringValue(raw['unit']),
      readOnly: readOnly || raw['readOnly'] == true,
    );
  }

  bool accepts(Object? value) {
    if (value == null || value == '') return !required;
    final items = multiple ? value : [value];
    if (items is! List<Object?> || items.length > 100 || required && items.isEmpty) return false;
    return items.every(
      (x) => switch (kind) {
        FieldKind.text => x is String && (!required || x.trim().isNotEmpty),
        FieldKind.number => x is num && x.isFinite,
        FieldKind.date => fieldDate(x) != null,
        FieldKind.boolean => x is bool,
        FieldKind.enumValue => options.contains(x),
        FieldKind.ref => validId(x),
        FieldKind.media => x is String && RegExp(r'^data:[^,]+;base64,').hasMatch(x),
      },
    );
  }

  Json toJson() => {
    'id': id,
    'label': label,
    'type': kind.wire,
    if (required) 'required': true,
    if (multiple) 'multiple': true,
    if (options.isNotEmpty) 'options': options,
    'target': ?target,
    'unit': ?unit,
  };
}

/// Only scalar equality, an ordered list of schema keys and a closed set of
/// components have meaning here. Unrecognised operations never become code.
final class ViewDefinition {
  const ViewDefinition({
    required this.id,
    required this.title,
    required this.collectionId,
    required this.kind,
    this.version = 0,
    this.fields = const [],
    this.fieldSelection = false,
    this.group,
    this.color,
    this.sort,
    this.desc = true,
    this.where = const {},
    this.fallback = false,
    this.readOnly = false,
  });
  final String id, title, collectionId;
  final int version;
  final ViewKind kind;
  final List<String> fields;

  /// A non-empty declaration may project to no fields at all. That must
  /// not silently turn into the default of displaying every field.
  final bool fieldSelection;
  final String? group, color, sort;
  final bool desc, fallback, readOnly;
  final Json where;

  static ViewDefinition parse(
    PrismObject o,
    String collectionId,
    List<FieldSpec> schema, {
    bool malformedSchema = false,
    bool readOnly = false,
    Set<String> hidden = const {},
  }) {
    final d = o.data;
    final title = stringValue(d['title']);
    final fields = stringList(d['fields']);
    final group = stringValue(d['group']);
    final sort = stringValue(d['sort']);
    final kind = ViewKind.values.where((k) => k.name == d['kind']).firstOrNull;
    final ids = schema.map((f) => f.id).toSet();
    final filter = d['where'] ?? d['filter'];
    final where = filter is Json ? filter : const <String, Object?>{};
    final actions = d['actions'];
    final computed = d['computed'];
    final validKeys = {
      ...ids,
      ...hidden,
      'created',
      'updated',
      'occurred',
      'start',
      'title',
      'text',
      'type',
      'date',
    };
    final invalid =
        malformedSchema ||
        o.type != 'view' ||
        title == null ||
        d['collectionId'] != collectionId ||
        kind == null ||
        d['fields'] != null && !_ids(d['fields']) ||
        fields.any((id) => !ids.contains(id) && !hidden.contains(id)) ||
        d['group'] != null && d['group'] != '' && (group == null || !validKeys.contains(group)) ||
        d['color'] != null && d['color'] is! String ||
        d['sort'] != null && !validKeys.contains(sort) ||
        d['desc'] != null && d['desc'] is! bool ||
        computed != null && !ComputedColumn.validDeclaration(computed) ||
        d['pluginId'] != null && !validId(d['pluginId']) ||
        filter != null && filter is! Json ||
        where.entries.any(
          (e) => !validKeys.contains(e.key) || e.value is Json || e.value is List<Object?>,
        ) ||
        actions != null &&
            (actions is! List<Object?> ||
                actions.any((a) => !const {'read', 'edit', 'complete'}.contains(a))) ||
        kind == ViewKind.board &&
            group != null &&
            !schema.any(
              (f) =>
                  f.id == group &&
                  !f.multiple &&
                  (f.kind == FieldKind.enumValue || f.kind == FieldKind.text),
            ) ||
        kind == ViewKind.form && schema.isEmpty;
    if (invalid) {
      return ViewDefinition(
        id: o.id,
        title: title ?? '列表',
        collectionId: collectionId,
        version: o.v,
        kind: ViewKind.list,
        fallback: true,
        readOnly: true,
      );
    }
    return ViewDefinition(
      id: o.id,
      title: title,
      collectionId: collectionId,
      kind: kind,
      version: o.v,
      fields: fields.where(ids.contains).toList(),
      fieldSelection: fields.isNotEmpty,
      group: group,
      sort: sort,
      desc: d['desc'] != false,
      where: where,
      color: stringValue(d['color']),
      readOnly: readOnly || actions is List<Object?> && !actions.contains('edit'),
    );
  }
}

/// The editor sees parameter names and types, never sample values or code.
final class CalculationTemplate {
  const CalculationTemplate(this.ref, this.title, this.arguments);
  final SourceRef ref;
  final String title;
  final Map<String, FieldKind> arguments;

  bool compatible(String key, FieldSpec f) =>
      !f.multiple &&
      (arguments[key] == f.kind ||
          arguments[key] == FieldKind.text &&
              (f.kind == FieldKind.date || f.kind == FieldKind.enumValue));

  bool permits(Json inputs, List<FieldSpec> fields) =>
      inputs.length == arguments.length &&
      arguments.keys.every((key) => fields.any((f) => f.id == inputs[key] && compatible(key, f)));
}

/// A binding names a server plugin and a small map from argument to field.
/// No source, credentials or caller-provided argument values are carried to UI.
final class ComputedColumn {
  static bool validDeclaration(Object? raw) {
    final list = raw is List<Object?> ? raw : [raw];
    if (list.length > 16) return false;
    for (final spec in list) {
      if (spec is! Json || !validId(spec['pluginId'])) return false;
      final inputs = spec['inputs'];
      final decimals = spec['decimals'];
      if (inputs != null &&
              (inputs is! Json ||
                  inputs.isEmpty ||
                  inputs.length > 128 ||
                  inputs.entries.any((a) => !validId(a.key) || !validId(a.value))) ||
          decimals != null && (decimals is! int || decimals < 0 || decimals > 10) ||
          ['after', 'output'].any((k) => spec[k] != null && !validId(spec[k])) ||
          ['label', 'prefix'].any((k) => spec[k] != null && spec[k] is! String)) {
        return false;
      }
    }
    return true;
  }

  const ComputedColumn({
    required this.plugin,
    required this.name,
    required this.label,
    required this.inputs,
    required this.release,
    this.after,
    this.output,
    this.prefix = '',
    this.decimals,
  });
  final SourceRef plugin;
  final String name, label, release, prefix;
  final String? after, output;
  final Map<String, String> inputs;
  final int? decimals;

  String? format(Object? result) {
    final value = output == null
        ? result
        : result is Json
        ? result[output]
        : null;
    if (value is num && value.isFinite) {
      return '$prefix${decimals == null ? value : value.toStringAsFixed(decimals!)}';
    }
    if (value is bool) return value ? '是' : '否';
    if (value is String && value.length <= 512) return '$prefix$value';
    return null;
  }
}

/// An opaque position in this revision's own media field. File content and
/// storage identifiers stay with the worker until the owner opens a cover.
typedef RetainedMedia = ({int slot});

/// Materialized on the worker. Fields not granted to a row are absent, so
/// downstream layout, aggregates and accessibility semantics share one scope.
final class ViewRow {
  const ViewRow({
    required this.ref,
    required this.type,
    required this.title,
    required this.created,
    required this.updated,
    required this.author,
    required this.values,
    this.text = '',
    this.source,
    this.quote = false,
    this.photo = false,
    this.cover,
    this.readOnly = true,
    this.locked = const {},
    this.hidden = const {},
    this.targetTypes = const {},
    this.links = const {},
    this.references = const [],
    this.exception,
    this.time = const {},
  });
  final SourceRef ref;
  String get id => ref.id;
  int get version => ref.v!;
  final String type, title, text, created, updated, author;
  final String? source, cover, exception;
  final bool quote, photo, readOnly;
  final Set<String> locked;
  final Set<String> hidden;
  final Map<String, String> targetTypes;
  final Json values;
  final Map<String, String> time;
  final Map<String, String> links;
  final List<SourceRef> references;
  bool writable(FieldSpec f) => !readOnly && !f.readOnly && !locked.contains(f.id);
  Object? value(String id) {
    if (values.containsKey(id)) return values[id];
    return switch (id) {
      'title' => title,
      'text' => text,
      'type' => type,
      'created' => created,
      'updated' => updated,
      _ => time[id],
    };
  }

  String display(FieldSpec f) {
    final raw = values[f.id];
    String one(Object? v) {
      if (v == null) return '';
      return switch (f.kind) {
        FieldKind.ref => links[v] ?? '',
        FieldKind.media => '已添加附件',
        FieldKind.boolean => v == true ? '是' : '否',
        FieldKind.number => '$v${f.unit == null ? '' : ' ${f.unit}'}',
        _ => '$v',
      };
    }

    return (raw is List<Object?> ? raw : [raw]).map(one).where((v) => v.isNotEmpty).join('、');
  }
}

typedef CatalogItem = ({
  String id,
  String type,
  String title,
  int version,
  String? color,
  String author,
  String created,
  bool writable,
  String status,
  String? parent,
});
typedef CollectionCatalog = ({
  List<CatalogItem> collections,
  List<CatalogItem> topics,
  List<CatalogItem> schemas,
});
typedef ViewKey = ({String id, String? view});
typedef ViewVersion = ({SourceRef book, SourceRef? schema, SourceRef? view});

final class CollectionData {
  const CollectionData({
    required this.item,
    required this.views,
    required this.view,
    required this.fields,
    required this.rows,
    this.schema,
    this.sections = const [],
    this.columns = const [],
    this.policyVersion = 0,
    this.requiresDefinitions = false,
    this.contradictions = const {},
    this.filterUnavailable = false,
  });
  final CatalogItem item;
  final CatalogItem? schema;
  final List<ViewDefinition> views;
  final ViewDefinition view;
  final List<FieldSpec> fields;
  final List<ViewRow> rows, sections;
  final List<ComputedColumn> columns;
  final int policyVersion;
  final bool requiresDefinitions;
  final Map<String, Set<String>> contradictions;
  final bool filterUnavailable;
  bool get topic => item.type == 'topic';
  bool get editable => !view.readOnly && item.writable && (schema?.writable ?? true);
  ViewKey get key => (id: item.id, view: view.id.isEmpty ? null : view.id);
  ViewVersion get version => (
    book: SourceRef(item.id, v: item.version),
    schema: schema == null ? null : SourceRef(schema!.id, v: schema!.version),
    view: view.id.isEmpty ? null : SourceRef(view.id, v: view.version),
  );
  List<FieldSpec> get visibleFields => !view.fieldSelection && view.fields.isEmpty
      ? fields
      : [
          for (final id in view.fields)
            for (final f in fields)
              if (f.id == id) f,
        ];
}

int compareValues(Object? a, Object? b) {
  if (a is num && b is num) return a.compareTo(b);
  if (a is bool && b is bool) {
    return a == b
        ? 0
        : a
        ? 1
        : -1;
  }
  return (a?.toString() ?? '').compareTo(b?.toString() ?? '');
}
