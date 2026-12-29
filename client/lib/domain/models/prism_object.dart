import 'package:prism_client/core/ids.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/dynamic_ext.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/record.dart';

const paperTypes = {
  'question',
  'answer',
  'wiki',
  'experience',
  'claim',
  'method',
  'understanding',
  'topic',
  'memory',
  'artifact',
  'direction',
  'stage',
  'attachment',
  'entry',
};

typedef Json = Map<String, Object?>;

Object? freeze(Object? value) => switch (value) {
  final Json map => Json.unmodifiable(map.map((k, v) => MapEntry(k, freeze(v)))),
  final List<Object?> items => List<Object?>.unmodifiable(items.map(freeze)),
  null || String() || bool() || int() => value,
  final double n when n.isFinite => n,
  _ => throw const FormatException('Invalid JSON value'),
};

Json frozenJson(Json json) => freeze(json)! as Json;

extension TypedFields on Json {
  String? string(String key) => this[key] as String?;
  int? number(String key) => this[key] as int?;
  Json? mapAt(String key) => this[key] as Json?;
  List<T> list<T>(String key) => (this[key] as List<Object?>? ?? const <Object?>[]).cast<T>();
}

/// All offsets on the wire count Unicode code points, never UTF-16 code units.
final class SourceRef {
  const SourceRef(this.id, {this.v, this.start, this.end});
  factory SourceRef.fromJson(Json j) => SourceRef(
    j['id']! as String,
    v: j.number('v'),
    start: j.number('start'),
    end: j.number('end'),
  );
  final String id;
  final int? v;
  final int? start;
  final int? end;
  Json toJson() => {'id': id, 'v': ?v, 'start': ?start, 'end': ?end};

  bool matches(PrismObject? source) {
    if (source == null || source.deleted || source.id != id || v != null && source.v != v) {
      return false;
    }
    if (start == null && end == null) return true;
    final length = source.text.runes.length;
    final a = start ?? 0;
    final b = end ?? length;
    return a >= 0 && a < b && b <= length;
  }
}

/// The frozen envelope is authoritative. In particular, absent, null and false
/// stay distinct, including inside a revision from a newer server.
abstract base class PrismObject {
  PrismObject.decoded(Json wire, String kind, Set<String> known) : _json = frozenJson(wire) {
    if (type != kind || !PrismIds.isValid(id) || v < 1 || _json['data'] is! Json) {
      throw const FormatException('Invalid revision');
    }
    extra = Json.unmodifiable({
      for (final e in _json.entries)
        if (!_envelope.contains(e.key)) e.key: e.value,
      'data': Json.unmodifiable({
        for (final e in data.entries)
          if (!known.contains(e.key)) e.key: e.value,
      }),
    });
  }

  static const _envelope = {
    'id',
    'type',
    'v',
    'author',
    'created',
    'updated',
    'local',
    'deleted',
    'data',
    'refs',
    'deferred',
  };

  factory PrismObject.fromJson(Json json) => switch (json['type']) {
    'record' => RecordObject(json),
    'attachment' => AttachmentObject(json),
    'action' => ActionObject(json),
    'direction' => DirectionObject(json),
    'stage' => StageObject(json),
    'reminder' => ReminderObject(json),
    'preparation' => PreparationObject(json),
    'delegation' => DelegationObject(json),
    'relation' => RelationObject(json),
    'topic' => TopicObject(json),
    'wiki' => WikiObject(json),
    'claim' => ClaimObject(json),
    'memory' => MemoryObject(json),
    'question' => QuestionObject(json),
    'answer' => AnswerObject(json),
    'experience' => ExperienceObject(json),
    'method' => MethodObject(json),
    'understanding' => UnderstandingObject(json),
    'echo' => EchoObject(json),
    'conversation' => ConversationObject(json),
    'message' => MessageObject(json),
    'work' => WorkObject(json),
    'control' => ControlObject(json),
    'artifact' => ArtifactObject(json),
    'soul' => SoulObject(json),
    'policy' => PolicyObject(json),
    'automation' => AutomationObject(json),
    'schema' => SchemaObject(json),
    'entry' => EntryObject(json),
    'collection' => CollectionObject(json),
    'view' => ViewObject(json),
    'skill' => SkillObject(json),
    'tool' => ToolObject(json),
    'plugin' => PluginObject(json),
    'activity' => ActivityObject(json),
    'usage' => UsageObject(json),
    'undoPlan' => UndoPlanObject(json),
    'planSlot' => PlanSlotObject(json),
    'media' => MediaObject(json),
    'deferred' => DeferredObject(json),
    _ => UnknownObject(json),
  };

  final Json _json;
  late final Json extra;
  String get id => _json['id']! as String;
  String get type => _json['type']! as String;
  int get v => _json['v']! as int;
  Json get data => _json['data']! as Json;
  String get created => _json.string('created') ?? '';
  String get updated => _json.string('updated') ?? created;
  String get author => _json.string('author') ?? 'user';
  bool get local => _json['local'] == true;
  bool get deleted =>
      _json['deleted'] == true || _json['purged'] == true || _json['redacted'] == true;
  bool get softDeleted =>
      _json['deleted'] == true && _json['purged'] != true && _json['redacted'] != true;
  String get text => data.string('text') ?? '';
  String get title => data.string('title') ?? '';
  String? get status => data.string('status');
  DeferredMedia? get deferred => switch (_json['deferred']) {
    final Json fields => DeferredMedia(fields),
    _ => null,
  };
  SourceRef get ref => SourceRef(id, v: v);
  List<SourceRef> get refs => List.unmodifiable(_json.list<Json>('refs').map(SourceRef.fromJson));
  Iterable<SourceRef> get evidence sync* {
    yield* refs;
    yield* data.list<Json>('refs').map(SourceRef.fromJson);
  }

  /// Include structural dependencies when evaluating privacy or deleting data.
  /// Membership alone does not give the assistant access to a member.
  Iterable<SourceRef> references({bool includeMembers = true, bool includeOrigin = true}) sync* {
    final seen = <String>{};
    for (final r in evidence) {
      seen.add(r.id);
      yield r;
    }
    if (type == 'message') {
      for (final slot in data.list<Object?>('attachments')) {
        final ref = switch (slot) {
          final String id => SourceRef(id),
          final Json j when j['id'] is String => SourceRef.fromJson(j),
          final Json j when j['ref'] is Json => SourceRef.fromJson(j.mapAt('ref')!),
          _ => null,
        };
        if (ref != null) {
          seen.add(ref.id);
          yield ref;
        }
      }
    }
    final links = <Object?>[
      if (type == 'relation') ...[data['from'], data['to']],
      if (type == 'conversation') data['contextId'],
      if (includeOrigin && type == 'record') data['sourceConversationId'],
      for (final key in const [
        'questionId',
        'topicId',
        'schemaId',
        'collectionId',
        'viewId',
        'directionId',
        'preparationFor',
        'conversationId',
        'replyTo',
        'targetId',
        'sourceId',
        'workId',
      ])
        data[key],
      ...data.list<Object?>('dependencies'),
      if (includeMembers) ...data.list<Object?>('members'),
    ];
    for (final id in links.whereType<String>()) {
      if (id.isNotEmpty && seen.add(id)) yield SourceRef(id);
    }
  }

  Json toJson() => _json;
  PrismObject withData(Json patch) =>
      PrismObject.fromJson({..._json, 'data': mergeFields(data, patch)});
}

/// Map edits are recursive. Lists replace whole lists, and explicit null is a
/// value. A deletion is always a separate versioned operation.
Json mergeFields(Json old, Json patch) => {
  ...old,
  for (final e in patch.entries)
    e.key: switch ((old[e.key], e.value)) {
      (final Json before, final Json after) => mergeFields(before, after),
      _ => e.value,
    },
};

final class UnknownObject extends PrismObject {
  UnknownObject(Json j) : super.decoded(j, j['type']! as String, const {});
}
