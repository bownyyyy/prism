import 'dart:convert';

import 'package:prism_client/core/ids.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';

enum WaitFieldKind { single, multi, toggle, text }

// These names have privacy semantics anywhere in an outbound command.
const _reservedFormKeys = {'draft', 'drafts', 'local', 'type'};

bool _validFormKey(String key) =>
    key.trim().isNotEmpty && key.runes.length <= 80 && !_reservedFormKeys.contains(key);

final class WaitOption {
  const WaitOption._(this.value, this.label, this.description);
  final String value, label;
  final String? description;
}

final class WaitField {
  const WaitField._({
    required this.id,
    required this.label,
    required this.kind,
    required this.required,
    required this.defaultValue,
    required this.options,
    required this.allowCustom,
    required this.placeholder,
  });
  final String id, label;
  final WaitFieldKind kind;
  final bool required, allowCustom;
  final Object? defaultValue;
  final List<WaitOption> options;
  final String? placeholder;

  String display(String value) =>
      options.where((option) => option.value == value).firstOrNull?.label ?? value;

  static WaitField? _parse(Object? raw) {
    if (raw is! Json) return null;
    final id = raw.string('id')?.trim(), label = raw.string('label')?.trim();
    final kind = WaitFieldKind.values.where((k) => k.name == raw['kind']).firstOrNull;
    if (id == null || !_validFormKey(id) || label == null || label.isEmpty || kind == null) {
      return null;
    }
    final custom = raw['allowCustom'] as bool? ?? false;
    final options = <WaitOption>[];
    final values = <String>{};
    for (final entry in raw.list<Json>('options')) {
      final value = entry.string('value'), name = entry.string('label')?.trim();
      if (value == null ||
          value.trim().isEmpty ||
          !values.add(value) ||
          name == null ||
          name.isEmpty) {
        return null;
      }
      options.add(WaitOption._(value, name, entry.string('description')?.trim()));
    }
    final choice = kind == WaitFieldKind.single || kind == WaitFieldKind.multi;
    if (choice && options.isEmpty && !custom) return null;
    if (!choice && options.isNotEmpty) return null;
    bool valid(String value) => values.contains(value) || custom && value.trim().isNotEmpty;
    final initial = raw['default'];
    final validDefault = switch (kind) {
      WaitFieldKind.toggle => initial is bool,
      WaitFieldKind.text => initial is String,
      WaitFieldKind.single => initial is String && valid(initial),
      WaitFieldKind.multi =>
        initial is List<Object?> && initial.every((v) => v is String && valid(v)),
    };
    if (initial != null && !validDefault) return null;
    return WaitField._(
      id: id,
      label: label,
      kind: kind,
      required: raw['required'] as bool? ?? true,
      defaultValue: initial is List<Object?>
          ? List<String>.unmodifiable(initial.cast<String>().toSet())
          : initial,
      options: List.unmodifiable(options),
      allowCustom: choice && custom,
      placeholder: raw.string('placeholder'),
    );
  }
}

final class WaitForm {
  const WaitForm._(this.fields, this.submitLabel, this.allowDefaultSubmit);
  final List<WaitField> fields;
  final String? submitLabel;
  final bool allowDefaultSubmit;

  /// Used both for inline feedback and at the writer boundary before enqueue.
  static String? answerError(Json? answers) {
    if (answers == null) return null;
    if (answers.length > 64) return '一次最多提交 64 项回答。';
    for (final entry in answers.entries) {
      if (!_validFormKey(entry.key)) return '回答字段名称无效，请改用文字回答。';
      final value = entry.value;
      if (value == null || value is bool || value is num && value.isFinite) continue;
      if (value is String) {
        if (value.runes.length > 2048) return '每项回答最多 2048 个字符，请缩短后再提交。';
      } else if (value is List<Object?>) {
        if (value.length > 64) return '每项回答最多选择 64 个选项。';
        for (final item in value) {
          if (item is! String) return '多选回答只能包含文字。';
          if (item.runes.length > 2048) return '每个选项最多 2048 个字符。';
        }
      } else {
        return '回答格式无效，请重新填写。';
      }
    }
    if (utf8.encode(jsonEncode(answers)).length > 8192) {
      return '回答总长度超过 8192 字节，请缩短后再提交。';
    }
    return null;
  }

  /// Generated labels are display text only. The typed note is kept separate
  /// until rendering a saved draft or constructing the chat reply.
  String summary(Json answers) {
    final pieces = <String>[];
    for (final field in fields) {
      final display = switch (answers[field.id]) {
        final bool enabled => enabled ? '是' : '否',
        final List<Object?> selected => selected.whereType<String>().map(field.display).join('、'),
        final String text => field.display(text),
        _ => null,
      };
      if (display != null && display.isNotEmpty) pieces.add('${field.label}：$display');
    }
    return pieces.join('；');
  }

  String replyText(Json answers, {String note = ''}) =>
      [summary(answers), note.trim()].where((part) => part.isNotEmpty).join('；');

  /// Reject the whole form on schema errors so the question can still be
  /// answered as text, without silently dropping a required field.
  static WaitForm? tryParse(Object? raw) {
    if (raw is! Json) return null;
    try {
      final fields = <WaitField>[];
      final ids = <String>{};
      for (final item in raw.list<Object?>('fields')) {
        final field = WaitField._parse(item);
        if (field == null || !ids.add(field.id)) return null;
        fields.add(field);
      }
      if (fields.isEmpty) return null;
      final label = raw.string('submitLabel')?.trim();
      return WaitForm._(
        List.unmodifiable(fields),
        label == null || label.isEmpty ? null : label,
        raw['allowDefaultSubmit'] as bool? ?? true,
      );
    } on TypeError {
      return null;
    }
  }
}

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
        'answers',
        'waitForm',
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
  Json? get answers => switch (data['answers']) {
    final Json answers => answers,
    _ => null,
  };
  WaitForm? get waitForm => WaitForm.tryParse(data['waitForm']);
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
        'form',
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
        'waitPlanTargets',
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
  WaitForm? get form => WaitForm.tryParse(data['form']);
  String? get wakeAt => data.string('wakeAt');
  String? get eventId => data.string('eventId');
  String? get reason => data.string('reason');
  String? get goal => data.string('goal');
  Json? get delivery => data.mapAt('delivery');
  List<String> get receipts => data.list<String>('receipts');
  List<Json> get artifacts => data.list<Json>('artifacts');
  bool waitsForPlan(String id, {int? version}) => data
      .list<Object?>('waitPlanTargets')
      .any(
        (target) => target is Json
            ? target['id'] == id && (version == null || target['v'] == version)
            : version == null && target == id,
      );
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
    : super.decoded(j, 'control', const {
        'workId',
        'action',
        'text',
        'answers',
        'expected',
        'delivery',
      });
  String? get workId => data.string('workId');
  int? get expected => data.number('expected');
  String? get action => data.string('action');
}

/// Schedule and provenance fields that adoption may replace or introduce.
const adoptedActionKeys = ['title', 'start', 'end', 'fixed', 'zone', 'sourceId', 'sourceClause'];

/// A created action can only be removed at v1. For a move we retain just
/// the fields that adoption can overwrite, even on heads-only peers.
final class AdoptedAction {
  const AdoptedAction._(this.id, this.v, this.previous);

  // A legacy action may omit zone or times. The server compares this
  // pre-image exactly, including absent versus explicitly null keys.
  static Json _snapshot(int v, Json data) => frozenJson({
    'v': v,
    for (final field in adoptedActionKeys)
      if (data.containsKey(field)) field: data[field],
  });

  factory AdoptedAction.capture(String id, ActionObject? prior) => AdoptedAction._(
    id,
    (prior?.v ?? 0) + 1,
    prior == null ? null : _snapshot(prior.v, prior.data),
  );

  final String id;
  final int v;
  final Json? previous;
  Json? get restoreFields => previous == null ? null : ({...previous!}..remove('v'));
  Json toJson() => {'id': id, 'v': v, 'previous': ?previous};

  static AdoptedAction? _parse(Object? raw) {
    if (raw is! Json) return null;
    final id = raw['id'], v = raw['v'], previous = raw['previous'];
    if (id is! String || !PrismIds.isValid(id) || v is! int || v < 1) return null;
    if (v == 1) return previous == null ? AdoptedAction._(id, v, null) : null;
    if (previous is! Json || previous['v'] is! int || previous['v'] != v - 1) return null;
    for (final field in adoptedActionKeys) {
      final value = previous[field];
      if (value != null && (field == 'fixed' ? value is! bool : value is! String)) return null;
    }
    return AdoptedAction._(id, v, _snapshot(v - 1, previous));
  }
}

final class AdoptionReceipt {
  AdoptionReceipt(Iterable<AdoptedAction> actions) : actions = List.unmodifiable(actions);
  final List<AdoptedAction> actions;
  Json toJson() => {
    'actions': [for (final action in actions) action.toJson()],
  };

  static AdoptionReceipt? tryParse(Object? raw) {
    if (raw is! Json) return null;
    final items = raw['actions'];
    if (items is! List<Object?> || items.isEmpty) return null;
    final actions = <AdoptedAction>[];
    final ids = <String>{};
    for (final item in items) {
      final action = AdoptedAction._parse(item);
      if (action == null || !ids.add(action.id)) return null;
      actions.add(action);
    }
    return AdoptionReceipt(actions);
  }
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
        'adoption',
        'viewId',
        'refs',
        'status',
        'origin',
        'occurred',
        'noteSummary',
      });
  String? get kind => data.string('kind');
  bool get isNoteProposal => kind == 'note_proposal';
  bool get isPlan => kind == 'plan';
  late final AdoptionReceipt? adoption = isPlan && status == 'adopted'
      ? AdoptionReceipt.tryParse(data['adoption'])
      : null;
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
