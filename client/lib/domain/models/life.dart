import 'package:prism_client/domain/models/prism_object.dart';

final class ActionObject extends PrismObject {
  ActionObject(Json j)
    : super.decoded(j, 'action', const {
        'title',
        'start',
        'end',
        'deadline',
        'zone',
        'done',
        'completed',
        'skipped',
        'status',
        'fixed',
        'manual',
        'directionId',
        'preparationFor',
        'widget',
        'sourceId',
        'sourceClause',
      });
  DateTime? get start => DateTime.tryParse(data.string('start') ?? '');
  DateTime? get end => DateTime.tryParse(data.string('end') ?? '');
  DateTime? get deadline => DateTime.tryParse(data.string('deadline') ?? '');
  String? get zone => data.string('zone');
  bool get done => data['done'] == true;
  bool get skipped => status == 'skipped' || data['skipped'] == true;
  bool get fixed => data['fixed'] != false;
  bool get manual => data['manual'] == true;
  bool get widget => data['widget'] == true;
  bool get showOnWidget => !local && data['widget'] != false;
  String? get directionId => data.string('directionId');
  String? get preparationFor => data.string('preparationFor');
  String? get sourceClause => data.string('sourceClause');
  String? get sourceId => data.string('sourceId');
}

final class DirectionObject extends PrismObject {
  DirectionObject(Json j)
    : super.decoded(j, 'direction', const {'title', 'text', 'photo', 'widget'});
  bool get widget => data['widget'] == true;
  String? get photo => data.string('photo');
}

final class StageObject extends PrismObject {
  StageObject(Json j)
    : super.decoded(j, 'stage', const {'title', 'text', 'start', 'end', 'directionId'});
  String? get directionId => data.string('directionId');
  String? get start => data.string('start');
  String? get end => data.string('end');
}

final class ReminderObject extends PrismObject {
  ReminderObject(Json j)
    : super.decoded(j, 'reminder', const {'targetId', 'deviceId', 'at', 'status'});
  String? get targetId => data.string('targetId');
  String? get deviceId => data.string('deviceId');
  String? get at => data.string('at');
}

final class PreparationObject extends PrismObject {
  PreparationObject(Json j)
    : super.decoded(j, 'preparation', const {'title', 'preparationFor', 'done'});
  String? get preparationFor => data.string('preparationFor');
  bool get done => data['done'] == true;
}

final class DelegationObject extends PrismObject {
  DelegationObject(Json j)
    : super.decoded(j, 'delegation', const {'title', 'text', 'status', 'expiresAt'});
  String? get expiresAt => data.string('expiresAt');
}

/// A plan may suggest a new item, or refer to a specific existing revision.
final class PlanSlot {
  PlanSlot(Json value) : _json = frozenJson(value);
  final Json _json;
  String? get id => _json.string('id');
  int? get v => _json.number('v');
  String get title => _json['title']! as String;
  DateTime get start => DateTime.parse(_json['start']! as String);
  DateTime get end => DateTime.parse(_json['end']! as String);
  Json toJson() => _json;
}

final class PlanSlotObject extends PrismObject {
  PlanSlotObject(Json j) : super.decoded(j, 'planSlot', const {'id', 'v', 'title', 'start', 'end'});
  PlanSlot get slot => PlanSlot(data);
}
