import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/domain/schedule_parser.dart';
import 'package:prism_client/domain/schedule_planner.dart';

part 'record_store.dart';

final class Edit {
  const Edit(
    this.type,
    this.fields, {
    this.id,
    this.expected = 0,
    this.local,
    this.deleted = false,
    this.refs,
    this.operationId,
    this.replaceMedia = false,
  });
  final String type;
  final Json fields;
  final String? id;
  final int expected;
  final bool? local;
  final bool deleted;
  final List<SourceRef>? refs;
  final String? operationId;

  /// Explicitly allow removing an offloaded attachment. Header-only projections
  /// use null placeholders, which must not imply removal during a text edit.
  final bool replaceMedia;

  Json toJson() => {
    'type': type,
    'data': fields,
    'id': id,
    'expected': expected,
    'local': local,
    'deleted': deleted,
    'refs': refs,
    'operationId': operationId,
    'replaceMedia': replaceMedia,
  };
}

final class StaleRevision implements Exception {
  const StaleRevision();
  @override
  String toString() => '内容已经变化，请重新核对';
}

const _ownerTypes = {
  'record',
  'action',
  'direction',
  'stage',
  'reminder',
  'topic',
  'relation',
  'claim',
  'memory',
  'experience',
  'answer',
  'question',
  'method',
  'understanding',
  'wiki',
  'entry',
  'artifact',
  'message',
  'conversation',
  'policy',
  'soul',
  'attachment',
  'delegation',
  'preparation',
  'schema',
  'collection',
  'view',
  'skill',
  'tool',
  'plugin',
  'automation',
};

bool containsPrivateData(Object? value) => switch (value) {
  final Json j =>
    j['local'] == true ||
        j['type'] == 'draft' ||
        j.containsKey('draft') ||
        j.containsKey('drafts') ||
        j.values.any(containsPrivateData),
  final List<Object?> a => a.any(containsPrivateData),
  _ => false,
};

/// Re-check the serialized command immediately before network dispatch. This
/// second boundary also applies to 1.3 queues, retries and imported commands.
void checkOutbound(ObjectDao dao, Json command) {
  if (!PrismIds.isValid(command['id']! as String) || containsPrivateData(command)) {
    throw StateError('仅本机资料和未发送草稿不能同步');
  }
  final purge = command.string('purge');
  if (purge != null) {
    if (command.containsKey('changes') ||
        !PrismIds.isValid(purge) ||
        dao.head(purge)?.local == true ||
        dao.meta<bool>('private/$purge') == true) {
      throw StateError('仅本机资料不能同步');
    }
    return;
  }
  final changes = command.list<Json>('changes');
  if (changes.isEmpty || changes.length > 128) throw StateError('请核对操作数量');
  for (final c in changes) {
    final data = c.mapAt('data')!;
    final type = c['type']! as String;
    final id = c['id']! as String;
    if (!PrismIds.isValid(id) ||
        !PrismIds.isValid(c['operationId']! as String) ||
        !(_ownerTypes.contains(type) || type == 'edit_record_text' || type == 'control') ||
        dao.head(id)?.local == true ||
        dao.purged(id) ||
        id.startsWith('draft:')) {
      throw StateError('无法同步这项操作');
    }
    if (type == 'edit_record_text') {
      if (c['deleted'] == true ||
          data.length != 2 ||
          data['text'] is! String ||
          data['just'] is! bool ||
          (c.number('expected') ?? 0) < 1) {
        throw StateError('仅能更新正文与读取范围');
      }
    } else if (type == 'record' && c['deleted'] != true && dao.head(id)?.deferred != null) {
      throw StateError('不能覆盖尚未载入的附件');
    }
    final o = PrismObject.fromJson({...c, 'v': (c.number('expected') ?? 0) + 1});
    for (final ref in dao.policy.dependencies(o)) {
      final source = dao.head(ref.id);
      if (source?.local == true ||
          dao.purged(ref.id) ||
          type == 'message' &&
              ref.id != PrismConstants.mainConversationId &&
              (!ref.matches(source) || !dao.policy.allows(source))) {
        throw StateError('请移除不允许发送的引用');
      }
    }
  }
}

final class LocalStore {
  const LocalStore(this.dao, {this.zone});
  final ObjectDao dao;
  final String? zone;

  List<PrismObject> save(List<Edit> edits, {String? opId, String? consumeDraft, DateTime? at}) =>
      dao.write(
        () => _save(edits, opId: opId, consumeDraft: consumeDraft, now: at ?? DateTime.now()),
      );

  /// A continuation starts with a reviewed, private draft. Only the empty
  /// thread metadata is eligible to sync before the owner presses Send.
  ConversationObject createConversation(String title, {String? contextId, String? draft}) =>
      dao.write(() {
        final conversation =
            _save([
                  Edit('conversation', {
                    'title': title.trim(),
                    'status': 'active',
                    'contextId': ?contextId,
                  }),
                ], now: DateTime.now()).single
                as ConversationObject;
        if (draft != null && draft.trim().isNotEmpty) {
          dao.putDraft(DraftKeys.chat(conversation.id), {'text': draft});
        }
        return conversation;
      });

  /// Store the link for this device inside the same transaction. The artifact
  /// command must never carry a local note id, or its edited contents.
  RecordObject adoptNote(Edit note, ArtifactObject proposal) => dao.write(() {
    final saved =
        _save([
              note,
              Edit('artifact', const {'status': 'adopted'}, id: proposal.id, expected: proposal.v),
            ], now: DateTime.now()).first
            as RecordObject;
    dao.setMeta('adopted-note/${proposal.id}', saved.id);
    return saved;
  });

  /// A heads-only client must materialize the exact revision before changing
  /// metadata. Preserve the media and all unknown fields in the same writer
  /// transaction, even if another device edited the note during the download.
  void editRecordMetadata(List<Edit> edits, Map<String, Json> media) => dao.write(() {
    for (final edit in edits) {
      final current = dao.visible(edit.id!);
      if (current is! RecordObject ||
          current.v != edit.expected ||
          edit.type != 'record' ||
          edit.deleted ||
          edit.fields.keys.any((k) => !_recordMetadata.contains(k))) {
        throw const StaleRevision();
      }
      _materializeMedia(current, media[current.id]);
      // Separate commands keep media-rich batches below the wire size limit.
      _save([edit], now: DateTime.now());
    }
  });

  List<PrismObject> _save(
    List<Edit> edits, {
    required DateTime now,
    String? opId,
    String? consumeDraft,
    bool adopt = false,
    bool textOnly = false,
    String? compensates,
    bool restoreExact = false,
  }) {
    if (edits.isEmpty) throw ArgumentError('Empty batch');
    final op = opId ?? PrismIds.operationId();
    if (!PrismIds.isValid(op)) throw ArgumentError('Invalid operation id');
    final digest = sha256.convert(utf8.encode(jsonEncode([edits, adopt, consumeDraft]))).toString();
    final prior = dao.sql.select('SELECT digest,ids_json FROM local_ops WHERE op_id=?', [op]);
    if (prior.isNotEmpty) {
      if (prior.single['digest'] != digest) throw StateError('操作编号已使用');
      final ids = jsonDecode(prior.single['ids_json']! as String) as List<Object?>;
      return [
        for (final id in ids)
          if (dao.head(id! as String) case final PrismObject o) o,
      ];
    }
    final at = now.toUtc().toIso8601String();
    final changes = <Json>[], out = <PrismObject>[];
    final pending = [...edits];
    final ids = <String>{};
    for (var i = 0; i < pending.length; i++) {
      final e = pending[i];
      final id =
          e.id ?? (const {'soul', 'policy'}.contains(e.type) ? e.type : PrismIds.operationId());
      final operation = e.operationId ?? PrismIds.operationId();
      if (!PrismIds.isValid(id) ||
          !PrismIds.isValid(operation) ||
          !ids.add(id) ||
          id == PrismConstants.mainConversationId ||
          dao.purged(id) ||
          dao.hasConflict(id) ||
          !_ownerTypes.contains(e.type)) {
        throw StateError('不能写入这项资料');
      }
      final old = dao.head(id, media: true);
      if ((old?.v ?? 0) != e.expected || old != null && old.type != e.type) {
        throw const StaleRevision();
      }
      if (old != null && e.local != null && e.local != old.local) throw StateError('不能更换保存位置');
      if (e.deleted && old == null) throw const StaleRevision();
      final local = old?.local ?? e.local ?? false;
      final thin = (old?.deferred != null || textOnly) && !e.deleted;
      if (thin &&
          (e.type != 'record' ||
              old == null ||
              old.deleted ||
              e.fields.keys.any((k) => k != 'text' && k != 'just') ||
              e.refs != null)) {
        throw StateError('请先载入附件，或只编辑正文');
      }
      // A compensation restores the exact previous revision. Merging it
      // would retain fields introduced by the operation being undone.
      final data = (compensates != null || restoreExact) && !thin
          ? <String, Object?>{...e.fields}
          : mergeFields(old?.data ?? const {}, e.fields);
      if (old != null && !e.replaceMedia) {
        dao.db.media.restorePlaceholders('head/$id', old.data, data);
      }
      // Older notes without an explicit expressed date use their creation
      // day. Pinning or archiving must not move them to today.
      if (old == null && (e.type == 'record' || e.type == 'message')) {
        if (zone != null) data['zone'] ??= zone;
        data['expressed'] ??= at;
      }
      if (compensates == null && !restoreExact && e.type == 'action') {
        if (data['done'] == true) {
          data['completed'] ??= at;
        } else {
          data.remove('completed');
        }
        if (old != null && !adopt) data['manual'] = true;
      }
      if (e.type == 'memory' && !e.deleted && compensates == null) {
        if (!e.fields.containsKey('ownerLocked') && (old == null || data['text'] != old.text)) {
          data['ownerLocked'] = true;
        }
        if (!data.containsKey('tier')) {
          data['tier'] = MemoryObject.tierOf(data).name;
        }
      }
      final wire = <String, Object?>{
        ...?old?.toJson(),
        'id': id,
        'type': e.type,
        'v': e.expected + 1,
        'created': old?.created ?? at,
        'updated': at,
        'author': 'user',
        'data': e.deleted ? const <String, Object?>{} : data,
        if (local) 'local': true,
        if (e.refs != null) 'refs': [for (final r in e.refs!) r.toJson()],
      };
      if (e.deleted) {
        wire['deleted'] = true;
        wire.remove('refs');
        wire.remove('deferred');
      } else {
        wire.remove('deleted');
      }
      final o = PrismObject.fromJson(wire);
      _validate(o, old);
      if (o is MessageObject &&
          o.conversationId == PrismConstants.mainConversationId &&
          dao.head(PrismConstants.mainConversationId) == null) {
        dao.putHead(
          PrismObject.fromJson({
            'id': PrismConstants.mainConversationId,
            'type': 'conversation',
            'v': 1,
            'created': at,
            'updated': at,
            'author': 'system',
            'data': {'title': '主对话'},
          }),
        );
      }
      if (!local) {
        changes.add({
          'id': id,
          'type': thin ? 'edit_record_text' : o.type,
          'expected': e.expected,
          'operationId': operation,
          'compensates': ?compensates,
          if (restoreExact && e.type == 'schema') 'migration': true,
          'at': at,
          'deleted': e.deleted,
          'data': thin
              ? {'text': o.text, 'just': data['just'] == true}
              : adopt && e.type == 'artifact'
              ? e.fields
              : o.data,
          if (wire['refs'] != null && !thin) 'refs': wire['refs'],
        });
      }
      dao.putHistory(o, optimistic: !local);
      dao.putHead(o, dirty: !local);
      out.add(dao.head(o.id)!);
      if (compensates == null && old == null && o is RecordObject && !o.deleted) {
        for (final clause in ScheduleParser.parse(o, now: now, zone: zone)) {
          if (!_hasClause(clause.id)) pending.add(Edit('action', clause.toAction(), local: local));
        }
      }
    }
    if (changes.isNotEmpty) {
      final command = <String, Object?>{'id': op, 'changes': changes, if (adopt) 'adopt': true};
      checkOutbound(dao, command);
      if (utf8.encode(jsonEncode(command)).length >= 31 * 1024 * 1024) throw StateError('请分批保存');
      dao.enqueue(command);
    }
    if (consumeDraft != null) dao.putDraft(consumeDraft, null);
    dao.sql.execute('INSERT INTO local_ops VALUES(?,?,?)', [op, digest, jsonEncode(ids.toList())]);
    return List.unmodifiable(out);
  }

  /// The worker resolves and verifies the actual prior revision. Preserve
  /// its exact declaration, including fields absent from the current one.
  PrismObject rollbackExtension(PrismObject current, PrismObject prior) => dao.write(() {
    if (current.id != prior.id ||
        current.type != prior.type ||
        prior.v >= current.v ||
        prior.deleted ||
        current.deleted ||
        !const {
          'schema',
          'view',
          'collection',
          'plugin',
          'tool',
          'skill',
          'automation',
        }.contains(current.type)) {
      throw const StaleRevision();
    }
    return _save(
      [
        Edit(
          current.type,
          prior.data,
          id: current.id,
          expected: current.v,
          refs: prior.refs,
          replaceMedia: true,
        ),
      ],
      now: DateTime.now(),
      restoreExact: true,
    ).single;
  });

  /// Recheck inside the writer transaction, even if the preview was current
  /// when the user opened it. One command per target means a later remote edit
  /// cannot prevent the remaining compatible targets from being restored.
  Set<String> compensate(
    List<({Activity event, PrismObject? previous, PrismObject? full})> changes,
  ) => dao.write(() {
    final applied = <String>{};
    for (final change in changes) {
      final event = change.event, prior = change.previous;
      final id = event.targetId!;
      final current = dao.head(id);
      if (current == null ||
          !event.canUndo(current) ||
          !_ownerTypes.contains(current.type) ||
          current.local ||
          dao.dirty(id) ||
          dao.hasConflict(id) ||
          dao.pendingFor(id) ||
          dao.purged(id) ||
          current is RelationObject && current.status == 'rejected' ||
          event.before! > 0 &&
              (prior == null ||
                  prior.id != id ||
                  prior.v != event.before ||
                  prior.type != current.type ||
                  prior.deferred != null ||
                  prior.toJson()['redacted'] == true ||
                  prior.toJson()['purged'] == true ||
                  prior.evidence.any((ref) => !ref.matches(dao.head(ref.id))))) {
        continue;
      }
      final remove = prior == null || prior.deleted;
      var thin = false;
      if (current.deferred != null && !remove) {
        final full = change.full;
        if (full == null ||
            full.id != id ||
            full.v != current.v ||
            full.type != current.type ||
            full.deleted ||
            full.local ||
            full.deferred != null ||
            (full.data['photo'] == null ? 0 : 1) + full.data.list<Object?>('photos').length !=
                current.deferred!.images ||
            full.data.list<Object?>('files').length != current.deferred!.files) {
          continue;
        }
        Json remaining(PrismObject o) => {...o.data}
          ..remove('text')
          ..remove('just');
        thin =
            current is RecordObject &&
            jsonEncode(remaining(full)) == jsonEncode(remaining(prior)) &&
            jsonEncode(full.refs) == jsonEncode(prior.refs);
        // Never overwrite an unloaded attachment. A non-text compensation
        // is possible only after materializing the exact, verified revision
        // in this transaction. Ordinary deferred edits remain text-only.
        if (!thin) dao.putHead(full);
      }
      final data = thin
          ? <String, Object?>{'text': prior!.text, 'just': prior.data['just'] == true}
          : prior?.data ?? const <String, Object?>{};
      _save(
        [
          Edit(
            current.type,
            data,
            id: id,
            expected: current.v,
            deleted: remove,
            replaceMedia: !thin,
            refs: thin ? null : prior?.refs ?? const [],
          ),
        ],
        now: DateTime.now(),
        compensates: event.operationId,
      );
      applied.add(event.id);
    }
    return applied;
  });

  bool _hasClause(String clause, {String? except}) => dao.sql
      .select(
        r'''
    SELECT 1 FROM objects_head WHERE type='action' AND deleted=0
    AND json_extract(data_json,'$.sourceClause')=? AND id<>? LIMIT 1''',
        [clause, except ?? ''],
      )
      .isNotEmpty;

  void _validate(PrismObject o, PrismObject? old) {
    if (o is MessageObject &&
        (old != null ||
            o.deleted ||
            o.data['text'] is! String ||
            o.role != 'user' ||
            o.local ||
            o.data['conversationId'] is! String ||
            o.conversationId != PrismConstants.mainConversationId &&
                dao.visible(o.conversationId ?? '') is! ConversationObject)) {
      throw StateError('不能改写或伪造消息');
    }
    if (o is ReminderObject &&
        (o.deleted ||
            o.deviceId != dao.deviceId ||
            old != null && old.data['deviceId'] != dao.deviceId)) {
      throw StateError('提醒设备不匹配');
    }
    if (const {'policy', 'soul'}.contains(o.type) && o.id != o.type ||
        const {'policy', 'soul'}.contains(o.id) && o.id != o.type) {
      throw StateError('设置编号不正确');
    }
    if (o.deleted) return;
    final d = o.data;
    bool validId(Object? id) => id is String && PrismIds.isValid(id);
    if (d['title'] != null && d['title'] is! String || d['text'] != null && d['text'] is! String) {
      throw ArgumentError('Invalid title or text');
    }
    if (o is RecordObject) {
      final source = d['sourceConversationId'];
      if (d['origin'] != null && RecordOrigin.parse(d['origin']) == null ||
          const ['archived', 'pinned', 'widget'].any((key) => d[key] != null && d[key] is! bool) ||
          source != null &&
              (!validId(source) ||
                  source == o.id ||
                  !const <String?>{
                    null,
                    'conversation',
                  }.contains(dao.visible(source as String)?.type))) {
        throw ArgumentError('Invalid record metadata');
      }
    }
    if (o is ConversationObject) {
      final context = d['contextId'];
      if (!const <Object?>{null, 'active', 'archived'}.contains(d['status']) ||
          d['pinned'] != null && d['pinned'] is! bool ||
          context != null &&
              (!validId(context) ||
                  !const {'record', 'topic'}.contains(dao.visible(context as String)?.type))) {
        throw ArgumentError('Invalid conversation metadata');
      }
    }
    if (o is MemoryObject &&
        (d.containsKey('tier') && !MemoryTier.values.any((tier) => tier.name == d['tier']) ||
            d.containsKey('ownerLocked') && d['ownerLocked'] is! bool ||
            d['topic'] != null && d['topic'] is! String)) {
      throw ArgumentError('Invalid memory metadata');
    }
    if (o is ArtifactObject &&
        (d['kind'] == 'note_proposal' || old?.data['kind'] == 'note_proposal')) {
      if (old != null &&
          (['kind', 'conversationId', 'workId'].any((k) => d[k] != old.data[k]) ||
              old.status != 'draft' && old.status != d['status'])) {
        throw StateError('不能更改提案来源或已确认的状态');
      }
      if (o.text.trim().isEmpty ||
          !const {'draft', 'adopted', 'dismissed'}.contains(d['status']) ||
          !const <Object?>{
            null,
            'conversation_distilled',
            'personal_polish',
          }.contains(d['origin']) ||
          d['occurred'] != null &&
              (d['occurred'] is! String || DateTime.tryParse(o.occurred!) == null) ||
          !validId(d['conversationId']) ||
          dao.visible(o.conversationId!) is! ConversationObject ||
          !validId(d['workId']) ||
          d['refs'] is! List<Object?> ||
          !d
              .list<Object?>('refs')
              .every(
                (ref) =>
                    ref is Json && validId(ref['id']) && ref['v'] is int && ref.number('v')! > 0,
              )) {
        throw ArgumentError('Invalid note proposal');
      }
    }
    if (utf8.encode(jsonEncode(o.data)).length > 12 * 1024 * 1024) throw StateError('单条内容超过 12 MB');
    if (o is SoulObject && !SoulObject.validName(o.name ?? '')) throw StateError('助手名称不正确');
    if (o is RecordObject &&
        (o.data['text'] is! String ||
            o.text.trim().isEmpty &&
                o.data['photo'] == null &&
                o.media.photos.isEmpty &&
                o.media.files.isEmpty &&
                o.deferred == null)) {
      throw StateError('还没有写下内容');
    }
    if (o is ActionObject &&
        (o.title.trim().isEmpty ||
            o.data['start'] != null && o.start == null ||
            o.data['end'] != null &&
                (o.start == null || o.end == null || !o.end!.isAfter(o.start!)) ||
            o.sourceClause != null && _hasClause(o.sourceClause!, except: o.id))) {
      throw StateError('请核对事项、时间和来源');
    }
    if (o is RelationObject) {
      if (o.from == o.to ||
          dao.visible(o.from ?? '') == null ||
          dao.visible(o.to ?? '') == null ||
          !PrismIds.isValid(o.kind ?? '')) {
        throw StateError('找不到关联的两页');
      }
      if (o.kind == 'related_to' || o.accepted) {
        final links = dao.sql.select(
          r'''SELECT id, data_json FROM objects_head WHERE type='relation'
          AND deleted=0 AND json_extract(data_json,'$.kind')=?
          AND json_extract(data_json,'$.from') IN (?,?) AND json_extract(data_json,'$.to') IN (?,?)''',
          [o.kind, o.from, o.to, o.from, o.to],
        );
        for (final row in links) {
          final link = decodeObject(row['data_json']);
          if ({link['from'], link['to']}.containsAll([o.from, o.to]) &&
              (row['id'] != o.id && (o.kind == 'related_to' || link['status'] == 'accepted') ||
                  link['status'] == 'rejected' && o.status != 'rejected')) {
            throw StateError('这两页已经处理过了');
          }
        }
      }
    }
    for (final r in o.evidence) {
      if (r.id == o.id || !r.matches(dao.head(r.id))) throw const StaleRevision();
    }
  }

  void control(
    String workId,
    int expected,
    WorkAction action, {
    String? text,
    Json? answers,
    bool fromChat = false,
  }) {
    final error = WaitForm.answerError(answers);
    if (error != null) throw ArgumentError(error);
    dao.write(() {
      if (dao.pendingFor(workId)) throw StateError('操作正在同步');
      final w = dao.visible(workId);
      final now = DateTime.now().toUtc();
      if (w is! WorkObject || w.v != expected || !w.actionsAt(now).contains(action)) {
        throw const StaleRevision();
      }
      final reply = action == WorkAction.reply;
      final needsText = action == WorkAction.amend || reply && (answers == null || answers.isEmpty);
      if (needsText && (text == null || text.trim().isEmpty)) throw StateError('请先输入内容');
      final command = <String, Object?>{
        'id': PrismIds.operationId(),
        'changes': [
          {
            'id': PrismIds.operationId(),
            'operationId': PrismIds.operationId(),
            'type': 'control',
            'at': now.toIso8601String(),
            'expected': expected,
            'data': {
              'workId': workId,
              'expected': expected,
              'action': action.name,
              if (reply || action == WorkAction.amend) 'text': text ?? '',
              if (reply && answers != null && answers.isNotEmpty) 'answers': answers,
            },
          },
        ],
      };
      checkOutbound(dao, command);
      dao.enqueue(command);
      if (reply && fromChat) {
        dao.putDraft(DraftKeys.chat(w.conversationId!), null);
      } else if (reply || action == WorkAction.amend) {
        dao.putDraft(DraftKeys.work(workId, expected, action), null);
      }
      dao.changed(workId, 'work');
    });
  }

  List<PrismObject> adopt(List<PlanSlot> slots, {SourceRef? proposal}) => dao.write(() {
    if (slots.isEmpty) throw ArgumentError('Empty schedule');
    final ids = [for (final slot in slots) slot.id ?? PrismIds.operationId()];
    Edit? adoption;
    if (proposal != null) {
      final artifact = dao.visible(proposal.id);
      if (artifact is! ArtifactObject ||
          !artifact.isPlan ||
          proposal.v == null ||
          !proposal.matches(artifact) ||
          artifact.status == 'adopted' ||
          dao.meta<int>('adopted/${proposal.id}') == proposal.v) {
        throw const StaleRevision();
      }
      // Check the exact pre-image before any action head changes. Only a
      // revision advanced by this batch may move forward with the plan.
      for (final ref in artifact.evidence) {
        if (!ref.matches(dao.head(ref.id))) throw const StaleRevision();
      }
      final moved = <String, ActionObject>{};
      for (final slot in slots) {
        if (slot.id == null) continue;
        final prior = dao.head(slot.id!);
        if (prior is! ActionObject || prior.deleted || prior.local || prior.v != slot.v) {
          throw const StaleRevision();
        }
        moved[prior.id] = prior;
      }
      final receipt = AdoptionReceipt([for (final id in ids) AdoptedAction.capture(id, moved[id])]);
      SourceRef advance(SourceRef ref) {
        final prior = moved[ref.id];
        if (prior == null || ref.v != prior.v) return ref;
        return SourceRef(ref.id, v: prior.v + 1, start: ref.start, end: ref.end);
      }

      adoption = Edit(
        'artifact',
        {
          'status': 'adopted',
          'adoption': receipt.toJson(),
          if (artifact.data['refs'] != null)
            'refs': [
              for (final ref in artifact.data.list<Json>('refs'))
                {...ref, ...advance(SourceRef.fromJson(ref)).toJson()},
            ],
        },
        id: artifact.id,
        expected: artifact.v,
        refs: artifact.refs.map(advance).toList(),
      );
    }
    final actions = dao.unfinishedActions();
    SchedulePlanner.verify(slots, actions);
    final written = _save(
      [
        for (final (i, s) in slots.indexed)
          Edit(
            'action',
            {
              'title': s.title,
              'start': s.start.toUtc().toIso8601String(),
              'end': s.end.toUtc().toIso8601String(),
              'zone': ?zone,
              'fixed': false,
            },
            id: ids[i],
            expected: s.v ?? 0,
          ),
        ?adoption,
      ],
      now: DateTime.now(),
      adopt: true,
    );
    if (proposal != null) {
      dao.changed(proposal.id, 'artifact');
      // The caller builds its undo list from these action revisions.
      return List<PrismObject>.unmodifiable(written.whereType<ActionObject>());
    }
    return written;
  });

  // A single stale target disables the whole undo. Deleting just the new
  // actions when the moves can no longer be restored would lose user edits.
  bool canUndoPlan(ArtifactObject plan) =>
      plan.adoption != null && !dao.hasConflict(plan.id) && _canUndoSchedule(plan.adoption!);

  bool _canUndoSchedule(AdoptionReceipt receipt, {bool trial = false}) =>
      receipt.actions.isNotEmpty &&
      receipt.actions.every((target) {
        final action = dao.head(target.id);
        return action is ActionObject &&
            !action.deleted &&
            (trial || !action.local) &&
            action.v == target.v &&
            !dao.hasConflict(action.id);
      });

  void undoSchedule(AdoptionReceipt receipt, {SourceRef? proposal}) => dao.write(() {
    if (proposal != null) {
      final plan = dao.head(proposal.id);
      if (plan is! ArtifactObject ||
          plan.v != proposal.v ||
          !dao.policy.canProject(plan) ||
          dao.hasConflict(plan.id) ||
          jsonEncode(plan.adoption) != jsonEncode(receipt)) {
        throw const StaleRevision();
      }
    }
    if (!_canUndoSchedule(receipt, trial: proposal == null)) throw const StaleRevision();
    final created = <ObjectTarget>[];
    final moved = <Edit>[];
    for (final action in receipt.actions) {
      final previous = action.restoreFields;
      if (previous == null) {
        created.add((id: action.id, type: 'action', expected: action.v));
      } else {
        // All targets were version-checked above in this transaction. Restore
        // only adoption's fields and preserve any unrelated data and refs.
        final current = dao.head(action.id, media: true)! as ActionObject;
        final restored = {...current.data}
          ..removeWhere((key, _) => adoptedActionKeys.contains(key))
          ..addAll(previous);
        moved.add(Edit('action', restored, id: action.id, expected: action.v, refs: current.refs));
      }
    }
    _softDelete(created, const {}, restoreMoves: moved);
  });

  PrismObject? resolve(String id, Resolution choice, {Json? merged, int? expectedRemote}) =>
      dao.write(() {
        final c = dao.conflict(id, media: true);
        if (c == null) throw const StaleRevision();
        final remote = dao.head(id, media: true);
        if ((remote?.v ?? 0) != (expectedRemote ?? c.remote?.v ?? 0)) throw const StaleRevision();
        dao.clearConflict(id);
        if (c.local is ArtifactObject) dao.setMeta('adopted/$id', null);
        if (choice == Resolution.acceptRemote) return dao.visible(id);
        if (choice == Resolution.mergeEdit && merged == null) {
          throw ArgumentError('Missing merge data');
        }
        final deleted = choice == Resolution.keepLocal && c.local.deleted;
        final thin = c.textOnly || c.local.deferred != null || remote?.deferred != null;
        if (thin && (remote == null || remote.deleted)) throw const StaleRevision();
        final fields = choice == Resolution.mergeEdit
            ? mergeFields(c.local.data, merged!)
            : c.local.data;
        return _save(
          [
            Edit(
              c.local.type,
              thin ? {'text': fields['text'], 'just': fields['just'] == true} : fields,
              id: id,
              expected: remote?.v ?? 0,
              deleted: deleted,
              refs: thin ? null : c.local.refs,
            ),
          ],
          now: DateTime.now(),
          textOnly: thin,
        ).first;
      });
}
