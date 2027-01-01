part of 'data_worker.dart';

final class CreateConversation extends DataRequest<ConversationObject> {
  const CreateConversation({this.title = '', this.contextId, this.draft});
  final String title;
  final String? contextId, draft;

  @override
  ConversationObject _run(_Runtime r) =>
      r.local.createConversation(title, contextId: contextId, draft: draft);
}

final class UpdateConversation extends DataRequest<ConversationObject> {
  const UpdateConversation(this.id, this.expected, {this.title, this.status, this.pinned});
  final String id;
  final int expected;
  final String? title, status;
  final bool? pinned;

  @override
  ConversationObject _run(_Runtime r) {
    if (r.dao.visible(id) is! ConversationObject) throw const StaleRevision();
    return r.local.save([
          Edit(
            'conversation',
            {'title': ?title?.trim(), 'status': ?status, 'pinned': ?pinned},
            id: id,
            expected: expected,
          ),
        ]).single
        as ConversationObject;
  }
}

/// Opening a context preview never creates a row or enqueues an empty chat.
final class FindContextConversation extends DataRequest<ConversationObject?> {
  const FindContextConversation(this.contextId);
  final String contextId;

  @override
  ConversationObject? _run(_Runtime r) {
    final context = r.dao.visible(contextId);
    if (context == null || context.local || !const {'record', 'topic'}.contains(context.type)) {
      return null;
    }
    for (final row in r.dao.sql.select(
      r'''
      SELECT id FROM objects_head WHERE type='conversation' AND deleted=0
        AND json_extract(data_json,'$.contextId')=?
        AND coalesce(json_extract(data_json,'$.status'),'active')='active'
      ORDER BY updated DESC,id''',
      [contextId],
    )) {
      final conversation = r.dao.visible(row['id']! as String);
      if (conversation is ConversationObject && !conversation.local) return conversation;
    }
    return null;
  }
}

final class EnsureContextConversation extends DataRequest<ConversationObject> {
  const EnsureContextConversation(this.contextId, {required this.title});
  final String contextId, title;

  @override
  ConversationObject _run(_Runtime r) {
    // No await between lookup and write on the single database isolate.
    final existing = FindContextConversation(contextId)._run(r);
    if (existing != null) return existing;
    final context = r.dao.visible(contextId);
    if (context == null || context.local || !const {'record', 'topic'}.contains(context.type)) {
      throw StateError('找不到可以引用的手记或主题');
    }
    return CreateConversation(title: title, contextId: contextId)._run(r);
  }
}

final class ConversationSummary {
  const ConversationSummary({
    required this.conversation,
    required this.preview,
    required this.updated,
    required this.messageCount,
    required this.activeWorkCount,
    this.openingLine,
    this.match,
  });
  final ConversationObject conversation;
  final String preview, updated;
  final String? openingLine;
  final int messageCount, activeWorkCount;
  final SearchHit? match;
  String get id => conversation.id;
  String get title => conversation.title;
  bool get pinned => conversation.pinned;
  bool get archived => conversation.archived;
  String? get snippet => match?.snippet;
  String? get matchedMessageId => match?.type == 'message' ? match!.id : null;
}

String? _openingLine(ObjectDao dao, ConversationObject chat) {
  if (chat.id == PrismConstants.mainConversationId || chat.title.trim().isNotEmpty) return null;
  final first = dao.sql
      .select(
        r'''
    SELECT id FROM objects_head WHERE type='message' AND deleted=0
      AND json_extract(data_json,'$.conversationId')=? AND author='user'
      AND trim(json_extract(data_json,'$.text'))<>''
    ORDER BY created,rowid LIMIT 1''',
        [chat.id],
      )
      .firstOrNull;
  if (first == null) return null;
  final text = dao.visible(first['id']! as String)?.text.trim() ?? '';
  if (text.isEmpty) return null;
  return String.fromCharCodes(text.runes.take(30)).split('\n').first.trim();
}

List<WorkObject> _conversationWork(ObjectDao dao, String id, DateTime now) {
  final rows = dao.sql.select(
    r'''
    SELECT id FROM objects_head WHERE type='work' AND deleted=0
      AND json_extract(data_json,'$.conversationId')=?
      AND json_extract(data_json,'$.status') IN ('queued','running','reconciling','waiting')
    ORDER BY updated DESC,rowid DESC''',
    [id],
  );
  return [
    for (final row in rows)
      if (_project(dao, row['id']! as String) case final WorkObject w)
        if (w.tierAt(now) != WorkTier.history) w,
  ];
}

// Mirrors ownerVisible for bot replies against the current reverse index.
// Count and rank only visible turns, without decoding the entire chat history.
const _visibleMessage = r"""m.type='message' AND m.deleted=0 AND
    (m.author<>'bot' OR NOT EXISTS (
      SELECT 1 FROM object_sources s LEFT JOIN objects_head source ON source.id=s.source
      WHERE s.owner=m.id AND s.revision=0 AND (source.id IS NULL OR source.deleted=1)
    ))""";

final class LoadConversations extends DataRequest<List<ConversationSummary>> {
  const LoadConversations({
    this.query = '',
    this.includeArchived = false,
    this.archivedOnly = false,
    this.limit = 60,
  });
  final String query;
  final bool includeArchived, archivedOnly;
  final int limit;

  @override
  List<ConversationSummary> _run(_Runtime r) {
    if (limit < 1 || limit > 1000) throw ArgumentError('Invalid page');
    final dao = r.dao;
    final matches = query.trim().isEmpty
        ? null
        : DaoSearch(dao.sql).findConversations(query, visible: (id) => dao.visible(id) != null);
    final active = archivedOnly
        ? r"AND json_extract(c.data_json,'$.status')='archived'"
        : includeArchived
        ? ''
        : r"AND coalesce(json_extract(c.data_json,'$.status'),'active')='active'";
    final matching = matches == null ? '' : 'AND c.id IN (SELECT value FROM json_each(?))';
    final rows = dao.sql.select(
      '''
      SELECT c.id, max(c.updated,coalesce((SELECT m.created FROM objects_head m
          WHERE $_visibleMessage AND json_extract(m.data_json,'\$.conversationId')=c.id
          ORDER BY m.created DESC LIMIT 1),'')) AS recent
      FROM objects_head c WHERE c.type='conversation' AND c.deleted=0 $active $matching
      ORDER BY coalesce(json_extract(c.data_json,'\$.pinned'),0) DESC,recent DESC,c.rowid DESC''',
      [if (matches != null) jsonEncode(matches.keys.toList())],
    );
    final summaries = <ConversationSummary>[];
    final now = DateTime.now();
    for (final row in rows) {
      final id = row['id']! as String;
      final conversation = dao.visible(id);
      if (conversation is! ConversationObject) continue;
      final count =
          dao.sql.select(
                "SELECT count(*) n FROM objects_head m WHERE $_visibleMessage AND json_extract(m.data_json,'\$.conversationId')=?",
                [id],
              ).single['n']!
              as int;
      final latest = dao.conversationPage(id, limit: 1, offset: 0).firstOrNull;
      summaries.add(
        ConversationSummary(
          conversation: conversation,
          openingLine: count == 0 ? null : _openingLine(dao, conversation),
          preview: String.fromCharCodes((latest?.text ?? '').trim().runes.take(120)),
          updated: row['recent']! as String,
          messageCount: count,
          activeWorkCount: _conversationWork(dao, id, now).length,
          match: matches?[id],
        ),
      );
      if (summaries.length == limit) break;
    }
    return summaries;
  }
}

typedef ConversationDetail = ({
  ConversationObject conversation,
  String? openingLine,
  List<MessageObject> messages,
  List<WorkObject> works,
  Set<String> pendingWork,
  List<ArtifactObject> artifacts,
  List<Activity> activity,
  Set<String> adoptedPlans,
  Set<String> undoablePlans,
  int offset,
  bool more,
});

Activity? _conversationActivity(ObjectDao dao, Activity event) {
  if (event.workId != null && _project(dao, event.workId) == null) return null;
  final target = event.targetId;
  if (target == null) return event;
  if (dao.purged(target)) return null;
  final head = dao.head(target);
  if (head != null) return dao.policy.canProject(head) ? event : null;
  if (!event.failed) return null;
  // A missing target may be a built-in tool or a failed lookup. Retain only
  // safe operation metadata, never a source label, reference or broken link.
  return Activity({
    'id': event.id,
    'at': event.at,
    'workId': event.workId,
    'runId': event.runId,
    'operation': event.operation,
    'result': event.result,
    'reason': event.reason,
  });
}

final class LoadConversationDetail extends DataRequest<ConversationDetail> {
  const LoadConversationDetail(
    this.conversationId, {
    this.limit = 60,
    this.offset = 0,
    this.anchor,
  });
  final String conversationId;
  final String? anchor;
  final int limit, offset;

  @override
  ConversationDetail _run(_Runtime r) {
    if (limit < 1 || limit > 1000 || offset < 0) throw ArgumentError('Invalid page');
    final dao = r.dao;
    final conversation = dao.visible(conversationId);
    if (conversation is! ConversationObject) throw const StaleRevision();
    var start = offset;
    if (anchor != null) {
      // Use the same visibility and tie-breaker as conversationPage. Even
      // a very old search hit needs just one bounded page of message bodies.
      final match = dao.visible(anchor!);
      if (match is MessageObject && match.conversationId == conversationId) {
        final count =
            dao.sql
                    .select(
                      '''
          SELECT count(*) n FROM objects_head m WHERE $_visibleMessage AND
            json_extract(m.data_json,'\$.conversationId')=? AND (m.created,m.rowid) >
            (SELECT created,rowid FROM objects_head WHERE id=?)''',
                      [conversationId, anchor],
                    )
                    .single['n']!
                as int;
        start = (count ~/ limit) * limit;
      }
    }
    final messages = dao.conversationPage(conversationId, limit: limit + 1, offset: start);
    final artifacts = dao.sql.select(
      r'''
      SELECT id FROM objects_head WHERE type='artifact' AND deleted=0
        AND json_extract(data_json,'$.conversationId')=?
        AND json_extract(data_json,'$.kind') IN ('plan','note_proposal')
      ORDER BY created,rowid''',
      [conversationId],
    );
    final events = dao.sql.select(
      r'''
      WITH related AS (SELECT id FROM objects_head WHERE deleted=0
        AND type IN ('work','artifact','message') AND json_extract(data_json,'$.conversationId')=?)
      SELECT payload_json FROM activities WHERE work_id IN related OR
        json_extract(payload_json,'$.targetId') IN related OR json_extract(payload_json,'$.targetId')=?
      ORDER BY at DESC,rowid DESC LIMIT 64''',
      [conversationId, conversationId],
    );
    final projected = [
      for (final row in artifacts)
        if (_project(dao, row['id']! as String) case final ArtifactObject a) a,
    ];
    final works = _conversationWork(dao, conversationId, DateTime.now());
    return (
      offset: start,
      conversation: conversation,
      openingLine: _openingLine(dao, conversation),
      messages: messages.length > limit ? messages.sublist(1) : messages,
      more: messages.length > limit,
      works: works,
      pendingWork: {
        for (final w in works)
          if (dao.pendingFor(w.id)) w.id,
      },
      artifacts: projected,
      adoptedPlans: {
        for (final a in projected)
          if (a.kind == 'plan' &&
              (a.status == 'adopted' || dao.meta<int>('adopted/${a.id}') == a.v))
            a.id,
      },
      undoablePlans: {
        for (final a in projected)
          if (r.local.canUndoPlan(a)) a.id,
      },
      activity: [
        for (final row in events)
          ?_conversationActivity(dao, Activity(decodeObject(row['payload_json']))),
      ],
    );
  }
}

Edit _curatedNote({
  required String conversationId,
  required List<SourceRef> refs,
  required String text,
  required String? title,
  required String? occurred,
  required bool local,
  required bool just,
  required RecordOrigin origin,
}) {
  if (text.trim().isEmpty || occurred != null && DateTime.tryParse(occurred) == null) {
    throw ArgumentError('Invalid note');
  }
  return Edit(
    'record',
    {
      'origin': origin.wire,
      'sourceConversationId': conversationId,
      'text': text,
      'just': just,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      'occurred': ?occurred,
      'refs': [for (final ref in refs) ref.toJson()],
    },
    local: local,
    refs: refs,
  );
}

final class SaveMessagesAsNote extends DataRequest<RecordObject> {
  const SaveMessagesAsNote({
    required this.conversationId,
    required this.messageRefs,
    required this.text,
    this.title,
    this.origin = RecordOrigin.conversationDistilled,
    this.occurred,
    this.local = false,
    this.just = true,
  });
  final String conversationId, text;
  final List<SourceRef> messageRefs;
  final String? title, occurred;
  final RecordOrigin origin;
  final bool local, just;

  @override
  RecordObject _run(_Runtime r) {
    if (r.dao.visible(conversationId) is! ConversationObject || messageRefs.isEmpty) {
      throw const StaleRevision();
    }
    for (final ref in messageRefs) {
      final source = r.dao.visible(ref.id);
      if (source is! MessageObject ||
          source.conversationId != conversationId ||
          ref.v == null ||
          !ref.matches(source)) {
        throw const StaleRevision();
      }
    }
    return r.local.save([
          _curatedNote(
            conversationId: conversationId,
            refs: messageRefs,
            text: text,
            title: title,
            occurred: occurred,
            local: local,
            just: just,
            origin: origin,
          ),
        ]).single
        as RecordObject;
  }
}

ArtifactObject _draftProposal(ObjectDao dao, String id, int expected) {
  final p = _project(dao, id);
  if (p is! ArtifactObject ||
      !p.isNoteProposal ||
      p.v != expected ||
      p.proposalStatus != 'draft' ||
      dao.visible(p.conversationId ?? '') is! ConversationObject) {
    throw const StaleRevision();
  }
  return p;
}

final class AdoptNoteProposal extends DataRequest<RecordObject> {
  const AdoptNoteProposal(
    this.artifactId,
    this.expected, {
    required this.text,
    this.title,
    this.occurred,
    this.local = false,
    this.just = true,
  });
  final String artifactId, text;
  final int expected;
  final String? title, occurred;
  final bool local, just;

  @override
  RecordObject _run(_Runtime r) {
    final p = _draftProposal(r.dao, artifactId, expected);
    final refs = <(String, int?, int?, int?), SourceRef>{};
    for (final ref in p.evidence) {
      final source = r.dao.visible(ref.id);
      if (ref.v == null ||
          !ref.matches(source) ||
          source is MessageObject && source.conversationId != p.conversationId) {
        throw const StaleRevision();
      }
      refs[(ref.id, ref.v, ref.start, ref.end)] = ref;
    }
    // Both heads and one command commit together. LocalStore omits local
    // records entirely. The status carries no edited text or device-local id.
    return r.local.adoptNote(
      _curatedNote(
        conversationId: p.conversationId!,
        refs: refs.values.toList(),
        text: text,
        title: title ?? p.data.string('title'),
        occurred: occurred ?? p.occurred,
        local: local,
        just: just,
        origin: RecordOrigin.conversationDistilled,
      ),
      p,
    );
  }
}

final class GetAdoptedNote extends DataRequest<String?> {
  const GetAdoptedNote(this.artifactId);
  final String artifactId;
  @override
  String? _run(_Runtime r) {
    final p = _project(r.dao, artifactId);
    if (p is! ArtifactObject || !p.isNoteProposal || p.proposalStatus != 'adopted') return null;
    final id = r.dao.meta<String>('adopted-note/$artifactId');
    final note = id == null ? null : r.dao.visible(id);
    return note is RecordObject && note.sourceConversationId == p.conversationId && !note.archived
        ? id
        : null;
  }
}

final class DismissNoteProposal extends DataRequest<ArtifactObject> {
  const DismissNoteProposal(this.artifactId, this.expected);
  final String artifactId;
  final int expected;
  @override
  ArtifactObject _run(_Runtime r) {
    final p = _draftProposal(r.dao, artifactId, expected);
    return r.local.save([
          Edit('artifact', const {'status': 'dismissed'}, id: p.id, expected: expected),
        ]).single
        as ArtifactObject;
  }
}
