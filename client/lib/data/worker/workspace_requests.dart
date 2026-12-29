part of 'data_worker.dart';

/// These projections never ship large attachment bodies to the UI isolate.
final class GetConversationPage extends DataRequest<List<MessageObject>> {
  const GetConversationPage(this.id, {this.offset = 0, this.limit = 30});
  final String id;
  final int offset, limit;

  @override
  List<MessageObject> _run(_Runtime r) {
    final rows = r.dao.sql.select(
      r'''SELECT id FROM objects_head WHERE type='message' AND deleted=0
       AND json_extract(data_json,'$.conversationId')=?
       ORDER BY created DESC, rowid DESC LIMIT ? OFFSET ?''',
      [id, limit, offset],
    );
    return [
      for (final row in rows.reversed)
        if (r.dao.visible(row['id']! as String) case final MessageObject m) m,
    ];
  }
}

typedef PlanPreview = ({ArtifactObject artifact, bool adopted});
typedef DayDetails = ({
  Hydration day,
  DirectionObject? direction,
  List<ReminderObject> reminders,
  List<PlanPreview> plans,
  List<Activity> activity,
  Set<String> pendingWork,
});

final class LoadDay extends DataRequest<DayDetails> {
  const LoadDay(this.now);
  final DateTime now;

  @override
  DayDetails _run(_Runtime r) {
    final dao = r.dao;
    final day = dao.hydrate(now, r.zone);
    final ledger = dao.meta<Json>(_alarmLedger) ?? const {};
    final reminders = dao.sql.select(
      r'''SELECT id FROM objects_head WHERE type='reminder' AND deleted=0
          AND json_extract(data_json,'$.deviceId')=?
          AND json_extract(data_json,'$.status') IN ('pending','scheduled','approximate')
          AND json_extract(data_json,'$.targetId') IN (SELECT value FROM json_each(?))
          ORDER BY updated DESC''',
      [
        dao.deviceId,
        jsonEncode([for (final a in day.actions) a.id]),
      ],
    );
    final plans = dao.sql.select(
      r'''SELECT id FROM objects_head WHERE type='artifact' AND deleted=0
          AND json_extract(data_json,'$.kind')='plan'
          AND json_extract(data_json,'$.conversationId')=?
          ORDER BY updated DESC LIMIT 30''',
      [PrismConstants.mainConversationId],
    );
    return (
      day: day,
      pendingWork: {
        for (final w in day.work)
          if (dao.pendingFor(w.id)) w.id,
      },
      direction: dao.list('direction', limit: 1).whereType<DirectionObject>().firstOrNull,
      reminders: [
        for (final row in reminders)
          if (dao.visible(row['id']! as String) case final ReminderObject m)
            if (_onDevice(m, ledger) case final ReminderObject onDevice) onDevice,
      ],
      plans: [
        for (final row in plans)
          if (_project(dao, row['id']! as String) case final ArtifactObject a)
            (artifact: a, adopted: dao.meta<int>('adopted/${a.id}') == a.v),
      ],
      activity: dao.activities(),
    );
  }
}

enum NoteFilter { all, photo, quote, topic, local }

typedef NoteRow = ({
  String id,
  int v,
  String title,
  String date,
  bool local,
  bool quote,
  bool photo,
  bool cached,
  bool echo,
  Passage? passage,
  bool inTitle,
  String snippet,
  int snippetAt,
  MatchKind? match,
});
typedef NotePage = ({List<NoteRow> rows, int? total, bool more});
typedef NoteEcho = ({RelationObject relation, PrismObject source, String quote});

bool _photo(PrismObject o) =>
    o.data.containsKey('photo') ||
    (o.deferred?.images ?? 0) > 0 ||
    o.data.list<Object?>('photos').isNotEmpty;
bool _quoted(PrismObject o) =>
    !const <Object?>{null, false, ''}.contains(o.data['quote']) ||
    !const <Object?>{null, false, ''}.contains(o.data['source']);

bool _matches(ObjectDao dao, RecordObject o, NoteFilter filter) => switch (filter) {
  NoteFilter.all => true,
  NoteFilter.photo => _photo(o),
  NoteFilter.quote => _quoted(o),
  NoteFilter.local => o.local,
  NoteFilter.topic =>
    o.data['topicId'] != null ||
        dao.sql
            .select(
              """SELECT 1 FROM object_sources x JOIN objects_head h ON x.owner=h.id
    WHERE x.source=? AND x.revision=0 AND h.type='topic' AND h.deleted=0 LIMIT 1""",
              [o.id],
            )
            .isNotEmpty,
};

String _title(PrismObject o) {
  final name = o.title.trim();
  if (name.isNotEmpty) return name;
  final first = String.fromCharCodes(o.text.trimLeft().runes.take(110)).split('\n').first.trim();
  return first.isNotEmpty ? first : (_photo(o) ? '照片' : '附件');
}

/// Only a real, current, sourced related_to edge can appear as an echo.
/// In particular, semantic recall results never manufacture relationships.
NoteEcho? _echo(ObjectDao dao, String id) {
  final rows = dao.sql.select(
    r"""SELECT id FROM objects_head WHERE type='relation' AND deleted=0
    AND (json_extract(data_json,'$.from')=? OR json_extract(data_json,'$.to')=?)
    AND json_extract(data_json,'$.kind')='related_to'
    AND json_extract(data_json,'$.status') IN ('accepted','candidate')
    ORDER BY updated DESC""",
    [id, id],
  );
  for (final row in rows) {
    final edge = dao.visible(row['id']! as String);
    if (edge is! RelationObject || edge.data['stale'] == true || edge.toJson()['stale'] == true) {
      continue;
    }
    final other = edge.from == id ? edge.to : edge.from;
    if (other == null) continue;
    final source = dao.visible(other);
    if (source == null || source.text.trim().isEmpty || !dao.policy.allows(edge)) continue;
    final evidence = edge.evidence.toList();
    if (![other, id].every((k) => evidence.any((e) => e.id == k && e.v != null))) continue;
    final ref = evidence.firstWhere((s) => s.id == other);
    final text = ref.start != null && ref.end != null
        ? Passage(ref.start!, ref.end!).extract(source.text)
        : source.text;
    final quote = String.fromCharCodes(text.runes.take(160)).trim();
    if (quote.isNotEmpty) return (relation: edge, source: source, quote: quote);
  }
  return null;
}

final class GetNoteEcho extends DataRequest<NoteEcho?> {
  const GetNoteEcho(this.id);
  final String id;
  @override
  NoteEcho? _run(_Runtime r) => r.dao.privacyPending ? null : _echo(r.dao, id);
}

/// Local FTS queries and already-authorized anchors share the same list
/// projection. This request deliberately has no transport access.
final class GetNotePage extends DataRequest<NotePage> {
  const GetNotePage({
    this.query = '',
    this.filter = NoteFilter.all,
    this.offset = 0,
    this.limit = 40,
    this.anchors,
  });
  final String query;
  final NoteFilter filter;
  final int offset, limit;
  final List<RecallAnchor>? anchors;

  @override
  NotePage _run(_Runtime r) {
    if (offset < 0 || limit < 1 || limit > 200) throw ArgumentError('Invalid page');
    final dao = r.dao;
    final rows = <NoteRow>[];
    int? count;
    void add(RecordObject note, {Passage? passage, bool title = false, MatchKind? match}) {
      final sample = passage?.snippet(title ? note.title : note.text);
      rows.add((
        id: note.id,
        v: note.v,
        title: _title(note),
        date: note.expressed ?? note.created,
        local: note.local,
        quote: _quoted(note),
        photo: _photo(note),
        cached: note.deferred == null || dao.db.media.hasDownload(note.id, note.v),
        echo: !dao.privacyPending && _echo(dao, note.id) != null,
        passage: passage,
        inTitle: title,
        snippet: sample?.text ?? '',
        snippetAt: sample?.start ?? 0,
        match: match,
      ));
    }

    final hits = anchors;
    if (hits != null) {
      if (dao.privacyPending) return (rows: rows, total: 0, more: false);
      for (final hit in hits) {
        final note = dao.visible(hit.id);
        if (note is! RecordObject ||
            note.v != hit.v ||
            dao.dirty(note.id) ||
            !dao.policy.allows(note, tool: 'search_memory') ||
            !_matches(dao, note, filter)) {
          continue;
        }
        hit.passage?.units(note.text);
        add(note, passage: hit.passage, match: hit.match);
      }
      count = rows.length;
    } else if (query.trim().isNotEmpty) {
      final found = DaoSearch(dao.sql).find(
        query,
        limit: limit + 1,
        offset: offset,
        visible: (id) {
          final entry = dao.visible(id);
          return entry is RecordObject && _matches(dao, entry, filter);
        },
      );
      for (final hit in found) {
        final o = dao.visible(hit.id);
        if (o is RecordObject) add(o, passage: hit.passage, title: hit.field == 'title');
      }
    } else {
      final where = switch (filter) {
        NoteFilter.all => '1',
        NoteFilter.local => 'h.local=1',
        NoteFilter.photo =>
          r"""(json_type(h.data_json,'$.photo') IS NOT NULL OR json_array_length(h.data_json,'$.photos')>0 OR json_extract(h.deferred_json,'$.images')>0)""",
        NoteFilter.quote =>
          r"""(json_extract(h.data_json,'$.quote') NOT IN ('',0) OR json_extract(h.data_json,'$.source') NOT IN ('',0))""",
        NoteFilter.topic =>
          r"""(json_extract(h.data_json,'$.topicId') IS NOT NULL OR EXISTS(SELECT 1 FROM object_sources x JOIN objects_head t ON x.owner=t.id WHERE x.source=h.id AND x.revision=0 AND t.type='topic' AND t.deleted=0))""",
      };
      final from = "FROM objects_head h WHERE h.type='record' AND h.deleted=0 AND $where";
      count = dao.sql.select('SELECT count(*) n $from').single['n']! as int;
      final page = dao.sql.select(
        "SELECT h.id $from ORDER BY coalesce(json_extract(h.data_json,'\$.expressed'),h.created) DESC,h.rowid DESC LIMIT ? OFFSET ?",
        [limit + 1, offset],
      );
      for (final row in page) {
        final o = dao.visible(row['id']! as String);
        if (o is RecordObject) add(o);
      }
    }
    return (
      rows: rows.take(limit).toList(growable: false),
      total: count,
      more: rows.length > limit,
    );
  }
}
