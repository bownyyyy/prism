import 'package:prism_client/domain/models/prism_object.dart';

/// Log rows are flat on the wire. Keep them separate from revision envelopes.
final class Activity {
  Activity(Json j) : _json = frozenJson(j);
  final Json _json;
  String get id => _json['id']! as String;
  String get at => _json.string('at') ?? '';
  String? get operationId => _json.string('operationId');
  String? get operation => _json.string('operation');
  String? get result => _json.string('result');
  String? get reason => _json['reason'] is String ? _json.string('reason') : null;
  bool get failed => const {
    'not_found',
    'invalid',
    'conflict',
    'expired',
    'extension',
    'unavailable',
    'failed',
    'precondition_failed',
    'denied',
  }.contains(result);
  bool get pending => const {'unknown', 'running', 'queued', 'pending'}.contains(result);
  String? get author => _json.string('author');
  String? get workId => _json.string('workId');
  String? get runId => _json.string('runId');
  String? get targetId => _json.string('targetId');
  String? get type => _json.string('type');
  int? get before => _json.number('before');
  int? get after => _json.number('after');
  String? get trigger => _json.string('trigger');
  String? get compensates => _json.string('compensates');
  String? get basis => _json['basis'] is String ? _json.string('basis') : null;
  String? get diff => _json['diff'] is String ? _json.string('diff') : null;
  List<Json> get sources => (_json['refs'] as List<Object?>? ?? const [])
      .whereType<Json>()
      .where((r) => r['id'] is String)
      .toList();
  Usage? get usage => switch (_json['usage']) {
    final Json value => Usage(value),
    _ => null,
  };
  Json toJson() => _json;

  /// The server emits immutable log rows. Some projections also provide
  /// undoable=false. A positive value still requires a current-version check.
  bool get compensationCandidate =>
      _json['undoable'] != false &&
      result == 'committed' &&
      operationId != null &&
      targetId != null &&
      after != null &&
      before != null &&
      before! >= 0 &&
      before! + 1 == after &&
      compensates == null &&
      _json['sourceRemoved'] != true &&
      !const {'policy', 'reminder', 'message', 'automation', 'work', 'control'}.contains(type);

  bool canUndo(PrismObject? current) =>
      compensationCandidate &&
      current != null &&
      current.id == targetId &&
      (type == null || current.type == type) &&
      current.v == after &&
      current.id != 'prism:main' &&
      current.toJson()['purged'] != true &&
      current.toJson()['redacted'] != true &&
      !const {
        'policy',
        'reminder',
        'message',
        'automation',
        'work',
        'control',
      }.contains(current.type) &&
      current is! UnknownObject;
}

final class Usage {
  Usage(Json j) : _json = frozenJson(j);
  final Json _json;
  String? get model => _json.string('model');
  int? get total => _json['measurement'] == 'unknown'
      ? null
      : _json.number('totalTokens') ?? _json.number('total');
  int? get input => _json.number('inputTokens') ?? _json.number('input');
  int? get cachedInput => _json.number('cachedInputTokens');
  int? get output => _json.number('outputTokens') ?? _json.number('output');
  Json toJson() => _json;
}

final class UndoPlan {
  UndoPlan(Iterable<Activity> receipts, PrismObject? Function(String id) lookup) {
    final yes = <Activity>[], no = <Activity>[];
    for (final a in receipts) {
      (a.targetId != null && a.canUndo(lookup(a.targetId!)) ? yes : no).add(a);
    }
    applicable = List.unmodifiable(yes);
    skipped = List.unmodifiable(no);
  }
  late final List<Activity> applicable;
  late final List<Activity> skipped;
}

final class ActivityObject extends PrismObject {
  ActivityObject(Json j)
    : super.decoded(j, 'activity', const {'operationId', 'workId', 'runId', 'at', 'usage'});
  Activity get event => Activity({'id': id, ...data});
}

final class UsageObject extends PrismObject {
  UsageObject(Json j)
    : super.decoded(j, 'usage', const {
        'total',
        'input',
        'output',
        'model',
        'totalTokens',
        'inputTokens',
        'outputTokens',
        'cachedInputTokens',
      });
  Usage get usage => Usage(data);
}

final class UndoPlanObject extends PrismObject {
  UndoPlanObject(Json j) : super.decoded(j, 'undoPlan', const {'applicable', 'skipped'});
  List<Json> get applicable => data.list<Json>('applicable');
  List<Json> get skipped => data.list<Json>('skipped');
}
