part of 'data_worker.dart';

/// These projections never ship large attachment bodies to the UI isolate.
final class GetConversationPage extends DataRequest<List<MessageObject>> {
  const GetConversationPage(this.id, {this.offset = 0, this.limit = 30});
  final String id;
  final int offset, limit;

  @override
  List<MessageObject> _run(_Runtime r) => r.dao.conversationPage(id, limit: limit, offset: offset);
}

typedef PlanPreview = ({ArtifactObject artifact, bool adopted, bool canUndo});
typedef DayDetails = ({
  Hydration day,
  List<NoteRow> todayNotes,
  DirectionObject? direction,
  List<ReminderObject> reminders,
  List<PlanPreview> plans,
  List<Activity> activity,
  Set<String> pendingWork,
});

final class LoadDay extends DataRequest<DayDetails> {
  const LoadDay(this.now, {this.includeChat = true});
  final DateTime now;
  // Legacy consumers may still request the main-thread projection.
  final bool includeChat;

  @override
  DayDetails _run(_Runtime r) {
    final dao = r.dao;
    final day = dao.hydrate(now, r.zone, includeChat: includeChat);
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
    final plans = !includeChat
        ? null
        : dao.sql.select(
            r'''SELECT id FROM objects_head WHERE type='artifact' AND deleted=0
          AND json_extract(data_json,'$.kind')='plan'
          AND json_extract(data_json,'$.conversationId')=?
          ORDER BY updated DESC LIMIT 30''',
            [PrismConstants.mainConversationId],
          );
    return (
      day: day,
      todayNotes: _dayNotes(r, PrismClock(zoneId: r.zone).localize(now)),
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
        if (plans != null)
          for (final row in plans)
            if (_project(dao, row['id']! as String) case final ArtifactObject a)
              (
                artifact: a,
                adopted: a.status == 'adopted' || dao.meta<int>('adopted/${a.id}') == a.v,
                canUndo: r.local.canUndoPlan(a),
              ),
      ],
      activity: includeChat ? dao.activities() : const [],
    );
  }
}

/// The existing five-chip view indexes [values] with its localized labels.
/// New pickers use [allValues], which also includes the origin and pin filters.
final class NoteFilter {
  const NoteFilter._(this.index, this.name);
  final int index;
  final String name;
  static const all = NoteFilter._(0, 'all');
  static const photo = NoteFilter._(1, 'photo');
  static const quote = NoteFilter._(2, 'quote');
  static const topic = NoteFilter._(3, 'topic');
  static const local = NoteFilter._(4, 'local');
  static const personal = NoteFilter._(5, 'personal');
  static const distilled = NoteFilter._(6, 'distilled');
  static const pinned = NoteFilter._(7, 'pinned');
  static const values = [all, photo, quote, topic, local];
  static const allValues = [all, personal, distilled, photo, quote, topic, local, pinned];
}

typedef NoteRow = ({
  String id,
  int v,
  String title,
  String date,
  bool local,
  RecordOrigin origin,
  String? sourceConversationId,
  String? occurred,
  bool archived,
  bool pinned,
  bool widget,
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
String? _occurred(RecordObject note) => switch (note.occurred) {
  final String value => value,
  final Json range => range.string('start'),
  _ => null,
};

bool _matches(ObjectDao dao, RecordObject o, NoteFilter filter) => switch (filter) {
  NoteFilter.all => true,
  NoteFilter.photo => _photo(o),
  NoteFilter.quote => o.origin == RecordOrigin.quote,
  NoteFilter.personal => o.origin == RecordOrigin.personal,
  NoteFilter.distilled =>
    o.origin == RecordOrigin.conversationDistilled || o.origin == RecordOrigin.aiSaved,
  NoteFilter.local => o.local,
  NoteFilter.pinned => o.pinned,
  NoteFilter.topic =>
    o.data['topicId'] != null ||
        dao.sql
            .select(
              """SELECT 1 FROM object_sources x JOIN objects_head h ON x.owner=h.id
    WHERE x.source=? AND x.revision=0 AND h.type='topic' AND h.deleted=0 LIMIT 1""",
              [o.id],
            )
            .isNotEmpty,
  _ => throw ArgumentError('Unknown filter'),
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

String _notePreview(String text) => const LineSplitter()
    .convert(String.fromCharCodes(text.trimLeft().runes.take(120)))
    .map((line) => line.trim().replaceAll(RegExp(r'\s+'), ' '))
    .where((line) => line.isNotEmpty)
    .take(2)
    .join('\n');

NoteRow _noteRow(
  ObjectDao dao,
  RecordObject note, {
  String dimension = NoteDimension.expressed,
  Passage? passage,
  bool title = false,
  MatchKind? match,
  bool echo = true,
}) {
  final sample = passage?.snippet(title ? note.title : note.text);
  final occurred = _occurred(note);
  return (
    id: note.id,
    v: note.v,
    title: _title(note),
    date: switch (dimension) {
      NoteDimension.created => note.created,
      NoteDimension.occurred => occurred ?? note.expressed ?? note.created,
      _ => note.expressed ?? note.created,
    },
    origin: note.origin,
    archived: note.archived,
    pinned: note.pinned,
    widget: note.widget,
    sourceConversationId: note.sourceConversationId,
    occurred: occurred,
    local: note.local,
    quote: note.origin == RecordOrigin.quote,
    photo: _photo(note),
    cached: note.deferred == null || dao.db.media.hasDownload(note.id, note.v),
    echo: echo && !note.archived && !dao.privacyPending && _echo(dao, note.id) != null,
    passage: passage,
    inTitle: title,
    snippet: sample == null || sample.text.isEmpty ? _notePreview(note.text) : sample.text,
    snippetAt: sample?.start ?? 0,
    match: match,
  );
}

String _dayKey(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day).toIso8601String().substring(0, 10);
DateTime _nextDay(DateTime d) => DateTime.utc(d.year, d.month, d.day + 1);

List<NoteRow> _dayNotes(_Runtime r, DateTime date, {String dimension = NoteDimension.expressed}) =>
    [
      for (final item in r.dao.datedObjects(
        'record',
        date,
        _nextDay(date),
        zone: r.zone,
        dimension: dimension,
      ))
        if (r.dao.visible(item.id) case final RecordObject o)
          _noteRow(r.dao, o, dimension: dimension, echo: false),
    ];

typedef NoteCalendarMonth = ({Map<String, int> noteCounts, Map<String, int> actionCounts});

final class GetNoteCalendarMonth extends DataRequest<NoteCalendarMonth> {
  const GetNoteCalendarMonth(this.year, this.month, {this.dimension = NoteDimension.expressed});
  final int year, month;
  final String dimension;

  @override
  NoteCalendarMonth _run(_Runtime r) {
    if (month < 1 || month > 12 || year < 1 || year > 9999) throw ArgumentError('Invalid month');
    final start = DateTime.utc(year, month), end = DateTime.utc(year, month + 1);
    Map<String, int> counts(String type) {
      final days = {for (var d = start; d.isBefore(end); d = _nextDay(d)) _dayKey(d): 0};
      for (final item in r.dao.datedObjects(type, start, end, zone: r.zone, dimension: dimension)) {
        days[item.date] = days[item.date]! + 1;
      }
      return days;
    }

    return (noteCounts: counts('record'), actionCounts: counts('action'));
  }
}

typedef DayReview = ({List<NoteRow> notes, List<ActionObject> actions, int conversationCount});

final class GetDayReview extends DataRequest<DayReview> {
  const GetDayReview(this.date, {this.dimension = NoteDimension.expressed});
  final DateTime date;
  final String dimension;

  @override
  DayReview _run(_Runtime r) {
    final next = _nextDay(date);
    final chats = <String>{
      for (final item in r.dao.datedObjects('message', date, next, zone: r.zone))
        ?item.conversationId,
    };
    return (
      notes: _dayNotes(r, date, dimension: dimension),
      actions: [
        for (final item in r.dao.datedObjects('action', date, next, zone: r.zone).reversed)
          if (r.dao.visible(item.id) case final ActionObject a) a,
      ],
      conversationCount: chats.where((id) => r.dao.visible(id) is ConversationObject).length,
    );
  }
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
    this.excludeArchived = true,
    this.date,
    this.dimension = NoteDimension.expressed,
    this.sort = NoteSort.newest,
  });
  final String query, dimension;
  final String? date;
  final NoteFilter filter;
  final NoteSort sort;
  final int offset, limit;
  final bool excludeArchived;
  final List<RecallAnchor>? anchors;

  @override
  NotePage _run(_Runtime r) {
    if (offset < 0 || limit < 1 || limit > 200) throw ArgumentError('Invalid page');
    final dao = r.dao;
    final order = sort.orderBy(dimension);
    final rows = <NoteRow>[];
    int? count;
    Set<String>? day;
    if (date != null) {
      final parsed = DateTime.tryParse('${date}T00:00:00Z');
      if (parsed == null || _dayKey(parsed) != date) throw ArgumentError('Invalid date');
      day = {
        for (final item in dao.datedObjects(
          'record',
          parsed,
          _nextDay(parsed),
          dimension: dimension,
          zone: r.zone,
          excludeArchived: excludeArchived,
        ))
          item.id,
      };
    }
    bool include(RecordObject note) =>
        (!excludeArchived || !note.archived) &&
        (day == null || day.contains(note.id)) &&
        _matches(dao, note, filter);

    final hits = anchors;
    if (hits != null) {
      if (dao.privacyPending) return (rows: rows, total: 0, more: false);
      for (final hit in hits) {
        final note = dao.visible(hit.id);
        if (note is! RecordObject ||
            note.v != hit.v ||
            dao.dirty(note.id) ||
            !dao.policy.allows(note, tool: 'search_memory') ||
            !include(note)) {
          continue;
        }
        hit.passage?.units(note.text);
        rows.add(_noteRow(dao, note, dimension: dimension, passage: hit.passage, match: hit.match));
      }
      count = rows.length;
      rows.removeRange(0, offset.clamp(0, rows.length));
    } else if (query.trim().isNotEmpty) {
      final found = DaoSearch(dao.sql).find(
        query,
        sort: sort,
        dimension: dimension,
        limit: limit + 1,
        offset: offset,
        excludeArchived: excludeArchived,
        visible: (id) {
          final entry = dao.visible(id);
          return entry is RecordObject && include(entry);
        },
      );
      for (final hit in found) {
        final o = dao.visible(hit.id);
        if (o is RecordObject) {
          rows.add(
            _noteRow(
              dao,
              o,
              dimension: dimension,
              passage: hit.passage,
              title: hit.field == 'title',
            ),
          );
        }
      }
    } else {
      final origin = r"""coalesce(json_extract(h.data_json,'$.origin'),CASE
        WHEN json_extract(h.data_json,'$.originalAuthor') IN ('assistant','bot') THEN 'ai_saved'
        WHEN trim(json_extract(h.data_json,'$.quote')) NOT IN ('','0')
          OR trim(json_extract(h.data_json,'$.source')) NOT IN ('','0') THEN 'quote'
        ELSE 'personal' END)""";
      final where = switch (filter) {
        NoteFilter.all => '1',
        NoteFilter.local => 'h.local=1',
        NoteFilter.pinned => r"json_type(h.data_json,'$.pinned')='true'",
        NoteFilter.personal => "$origin='personal'",
        NoteFilter.distilled => "$origin IN ('conversation_distilled','ai_saved')",
        NoteFilter.quote => "$origin='quote'",
        NoteFilter.photo =>
          r"""(json_type(h.data_json,'$.photo') IS NOT NULL OR json_array_length(h.data_json,'$.photos')>0 OR json_extract(h.deferred_json,'$.images')>0)""",
        NoteFilter.topic =>
          r"""(json_extract(h.data_json,'$.topicId') IS NOT NULL OR EXISTS(SELECT 1 FROM object_sources x JOIN objects_head t ON x.owner=t.id WHERE x.source=h.id AND x.revision=0 AND t.type='topic' AND t.deleted=0))""",
        _ => throw ArgumentError('Unknown filter'),
      };
      final active = excludeArchived
          ? r"AND coalesce(json_extract(h.data_json,'$.archived'),0)=0"
          : '';
      final dated = day == null ? '' : 'AND h.id IN (SELECT value FROM json_each(?))';
      final args = <Object?>[if (day != null) jsonEncode(day.toList())];
      final from =
          "FROM objects_head h WHERE h.type='record' AND h.deleted=0 $active $dated AND $where";
      count = dao.sql.select('SELECT count(*) n $from', args).single['n']! as int;
      final page = dao.sql.select('SELECT h.id $from ORDER BY $order LIMIT ? OFFSET ?', [
        ...args,
        limit + 1,
        offset,
      ]);
      for (final row in page) {
        final o = dao.visible(row['id']! as String);
        if (o is RecordObject) rows.add(_noteRow(dao, o, dimension: dimension));
      }
    }
    return (
      rows: rows.take(limit).toList(growable: false),
      total: count,
      more: rows.length > limit,
    );
  }
}
