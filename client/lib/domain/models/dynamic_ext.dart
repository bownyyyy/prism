import 'package:prism_client/domain/models/prism_object.dart';

abstract base class ExtensionObject extends PrismObject {
  ExtensionObject(Json j, String kind, Set<String> known)
    : super.decoded(j, kind, {'title', 'status', 'dependencies', ...known});
  bool get active => !deleted && (status ?? 'active') == 'active';
  List<String> get dependencies => data.list<String>('dependencies');
}

final class SchemaObject extends ExtensionObject {
  SchemaObject(Json j) : super(j, 'schema', const {'fields', 'relations'});
  List<Json> get fields => data.list<Json>('fields');
  Iterable<String> get referenceFields =>
      fields.where((f) => f['type'] == 'ref').map((f) => f['id']! as String);
}

final class EntryObject extends PrismObject {
  EntryObject(Json j)
    : super.decoded(j, 'entry', const {'schemaId', 'schemaVersion', 'values', 'title', 'photo'});
  String? get schemaId => data.string('schemaId');
  int? get schemaVersion => data.number('schemaVersion');
  Json get values => data.mapAt('values') ?? const {};
}

final class CollectionObject extends ExtensionObject {
  CollectionObject(Json j)
    : super(j, 'collection', const {'members', 'schemaId', 'query', 'color'});
  List<String> get members => data.list<String>('members');
  String? get schemaId => data.string('schemaId');
  Json? get query => data.mapAt('query');
  String? get color => data.string('color');

  bool contains(PrismObject o) {
    if (members.contains(o.id)) return true;
    if (schemaId == null && query == null ||
        schemaId != null && schemaId != o.data['schemaId'] ||
        query?['type'] != null && query?['type'] != o.type) {
      return false;
    }
    final where = query?.mapAt('where') ?? const <String, Object?>{};
    return where.entries.every((e) => (o.data.mapAt('values')?[e.key] ?? o.data[e.key]) == e.value);
  }
}

final class ViewObject extends ExtensionObject {
  ViewObject(Json j) : super(j, 'view', const {'collectionId', 'kind', 'fields', 'group', 'color'});
  String? get collectionId => data.string('collectionId');
  String? get kind => data.string('kind');
  List<String> get fields => data.list<String>('fields');
  String? get group => data.string('group');
  String? get color => data.string('color');
}

final class SkillObject extends ExtensionObject {
  SkillObject(Json j) : super(j, 'skill', const {'text', 'whenToUse'});
}

typedef SkillInfo = ({
  String id,
  int version,
  String title,
  String whenToUse,
  String text,
  String status,
  bool writable,
  bool blocked,
  bool restorable,
});

abstract base class CalculationObject extends ExtensionObject {
  CalculationObject(Json j, String kind)
    : super(j, kind, const {'code', 'sample', 'network', 'permissions'});
  String? get code => data.string('code');
  Object? get sample => data['sample'];
  bool get network => data['network'] == true;
  List<String> get permissions => data.list<String>('permissions');
}

final class ToolObject extends CalculationObject {
  ToolObject(Json j) : super(j, 'tool');
}

final class PluginObject extends CalculationObject {
  PluginObject(Json j) : super(j, 'plugin');
}
