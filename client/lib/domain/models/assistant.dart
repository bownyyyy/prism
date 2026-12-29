import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';

final class ConversationObject extends PrismObject {
  ConversationObject(Json j)
    : super.decoded(j, 'conversation', const {'title', 'status', 'pinned', 'contextId'});
  bool get archived => status == 'archived';
  bool get pinned => data['pinned'] == true;
  String? get contextId => data.string('contextId');
}

final class MessageObject extends PrismObject {
  MessageObject(Json j)
    : super.decoded(j, 'message', const {
        'conversationId',
        'role',
        'text',
        'refs',
        'replyTo',
        'zone',
        'attachments',
        'mode',
        'runId',
        'workId',
        'photo',
        'photos',
        'files',
        'delivery',
        'expressed',
      });
  String? get conversationId => data.string('conversationId');
  String? get role => data.string('role');
  String? get replyTo => data.string('replyTo');
  String? get workId => data.string('workId');
  String? get runId => data.string('runId');
  String get mode => data.string('mode') ?? 'queue';
  Json? get delivery => data.mapAt('delivery');
}

enum WorkAction { pause, resume, cancel, reply, amend }

enum WorkTier { ask, active, condition, history }

final class WorkObject extends PrismObject {
  WorkObject(Json j)
    : super.decoded(j, 'work', const {
        'conversationId',
        'originMessageId',
        'messageId',
        'kind',
        'status',
        'runId',
        'question',
        'wakeAt',
        'expiresAt',
        'eventId',
        'eventVersion',
        'reason',
        'goal',
        'refs',
        'automationId',
        'delivery',
        'receipts',
        'artifacts',
        'missing',
        'pending',
        'pendingRun',
        'stopRequested',
      });
  String? get conversationId => data.string('conversationId');
  String? get originMessageId =>
      data.string('originMessageId') ??
      data.mapAt('resumeFrom')?.string('priorMessageId') ??
      messageId;
  String? get messageId => data.string('messageId');
  String? get kind => data.string('kind');
  String? get runId => data.string('runId');
  String? get question => data.string('question');
  String? get wakeAt => data.string('wakeAt');
  String? get eventId => data.string('eventId');
  String? get reason => data.string('reason');
  String? get goal => data.string('goal');
  Json? get delivery => data.mapAt('delivery');
  List<String> get receipts => data.list<String>('receipts');
  List<Json> get artifacts => data.list<Json>('artifacts');
  DateTime? get expiresAt => DateTime.tryParse(data.string('expiresAt') ?? '');

  bool get asksQuestion => status == 'waiting' && (question?.trim().isNotEmpty ?? false);

  WorkTier tierAt(DateTime now) {
    if (status == 'waiting') {
      if (expiresAt?.isAfter(now) == false) return WorkTier.history;
      return asksQuestion ? WorkTier.ask : WorkTier.condition;
    }
    return const {'queued', 'running', 'reconciling'}.contains(status)
        ? WorkTier.active
        : WorkTier.history;
  }

  Set<WorkAction> actionsAt(DateTime now) {
    if (deleted) return const {};
    final expired = status == 'waiting' && !(expiresAt?.isAfter(now) ?? true);
    final ask =
        !expired &&
        status == 'waiting' &&
        conversationId != null &&
        (question?.trim().isNotEmpty ?? false);
    final active = !expired && const {'queued', 'running', 'waiting'}.contains(status);
    final resume = status == 'paused' || status == 'failed';
    return {
      if (ask) WorkAction.reply,
      if (active && conversationId != null) WorkAction.amend,
      if (active) WorkAction.pause,
      if (resume) WorkAction.resume,
      if (active || resume || status == 'reconciling' && data['stopRequested'] != true)
        WorkAction.cancel,
    };
  }
}

/// Virtual command only. A request never creates a local work revision.
final class ControlObject extends PrismObject {
  ControlObject(Json j)
    : super.decoded(j, 'control', const {'workId', 'action', 'text', 'expected', 'delivery'});
  String? get workId => data.string('workId');
  int? get expected => data.number('expected');
  String? get action => data.string('action');
}

final class ArtifactObject extends PrismObject {
  ArtifactObject(Json j)
    : super.decoded(j, 'artifact', const {
        'conversationId',
        'workId',
        'title',
        'text',
        'kind',
        'slots',
        'viewId',
        'refs',
        'status',
        'origin',
        'occurred',
        'noteSummary',
      });
  String? get kind => data.string('kind');
  bool get isNoteProposal => kind == 'note_proposal';
  String get proposalStatus => status ?? 'draft';
  String? get origin => data.string('origin');
  String? get occurred => data.string('occurred');
  String? get noteSummary => data.string('noteSummary');
  String? get workId => data.string('workId');
  String? get viewId => data.string('viewId');
  String? get conversationId => data.string('conversationId');
  List<PlanSlot> get slots => List.unmodifiable(data.list<Json>('slots').map(PlanSlot.new));
}

final class SoulObject extends PrismObject {
  SoulObject(Json j) : super.decoded(j, 'soul', const {'text', 'name'});
  String? get name => data.string('name');
  static bool validName(String name) =>
      name.runes.length <= 24 && !RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]').hasMatch(name);
}

final class PolicyObject extends PrismObject {
  PolicyObject(Json j)
    : super.decoded(j, 'policy', const {'background', 'disabledTools', 'rules', 'default'});
  bool get background => data['background'] != false;
  List<String> get disabledTools => data.list<String>('disabledTools');
  List<Json> get rules => data.list<Json>('rules');
}

final class AutomationObject extends PrismObject {
  AutomationObject(Json j)
    : super.decoded(j, 'automation', const {
        'title',
        'text',
        'conversationId',
        'enabled',
        'at',
        'zone',
        'repeat',
        'expiresAt',
        'refs',
        'status',
      });
  bool get enabled => data['enabled'] == true;
  String? get at => data.string('at');
  String? get zone => data.string('zone');
  String? get conversationId => data.string('conversationId');
  String get repeat => data.string('repeat') ?? 'once';
  String? get expiresAt => data.string('expiresAt');
}
