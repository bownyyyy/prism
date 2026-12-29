part of 'data_worker.dart';

typedef LegacyNoteCandidate = ({String id, int v, String title, String reason, String preview});
typedef LegacyNoteScan = ({
  List<LegacyNoteCandidate> highConfidence,
  List<LegacyNoteCandidate> heuristic,
});

/// Classification is deliberately read-only. Formatting alone never authorizes
/// a change, and a personal diary cue vetoes the style heuristic.
final class ScanLegacyNotes extends DataRequest<LegacyNoteScan> {
  const ScanLegacyNotes();

  static final _source = RegExp(r'^(?:Prism|AI)(?![A-Za-z])', caseSensitive: false);
  static final _diary = RegExp(
    r'我|自己|心情|日记|今天|昨天|昨晚|今早|今晨|今夜|刚才|此刻|'
    r'\b(?:I|we|my|our|today|yesterday|diary|journal)\b',
    caseSensitive: false,
  );
  static final _section = RegExp(
    r'^\s*(?:#{1,6}\s+|\*\*[^*\n]+\*\*|[一二三四五六七八九十\d]+[、.．)]\s*)\S*',
    multiLine: true,
  );
  static final _report = RegExp(
    r'总结|建议|概述|背景|分析|结论|方案|步骤|要点|报告|首先|其次|最后|以下是|综上|'
    r'\b(?:overview|summary|analysis|recommendations?|conclusion|steps?)\b',
    caseSensitive: false,
  );

  @override
  LegacyNoteScan _run(_Runtime r) {
    final high = <LegacyNoteCandidate>[], heuristic = <LegacyNoteCandidate>[];
    final rows = r.dao.sql.select(r'''
      SELECT id FROM objects_head WHERE type='record' AND deleted=0
        AND coalesce(json_extract(data_json,'$.archived'),0)=0
        AND coalesce(json_extract(data_json,'$.origin'),'') NOT IN ('personal','ai_saved','conversation_distilled')
      ORDER BY updated DESC,id''');
    for (final row in rows) {
      final note = r.dao.visible(row['id']! as String);
      if (note is! RecordObject) continue;
      final source = note.data['source'];
      final reason = switch (note.originalAuthor) {
        'assistant' || 'bot' => '原作者标注为助手',
        _ when note.author == 'bot' => '由助手写入',
        _ when source is String && _source.hasMatch(source.trimLeft()) => '来源标注为 Prism 或 AI',
        _ => null,
      };
      if (reason == null &&
          (_diary.hasMatch(note.text) ||
              !_report.hasMatch(note.text) ||
              _section.allMatches(note.text).take(3).length < 3)) {
        continue;
      }
      (reason == null ? heuristic : high).add((
        id: note.id,
        v: note.v,
        title: _title(note),
        reason: reason ?? '多段报告结构，未见个人叙述',
        preview: String.fromCharCodes(note.text.trimLeft().runes.take(140)),
      ));
    }
    return (highConfidence: high, heuristic: heuristic);
  }
}

enum NoteTriageChoice { markPersonal, markDistilled, softArchive, restoreArchived }

final class NoteTriageAction {
  const NoteTriageAction(this.id, this.expected, this.choice);
  const NoteTriageAction.markPersonal(String id, int expected)
    : this(id, expected, NoteTriageChoice.markPersonal);
  const NoteTriageAction.markDistilled(String id, int expected)
    : this(id, expected, NoteTriageChoice.markDistilled);
  const NoteTriageAction.softArchive(String id, int expected)
    : this(id, expected, NoteTriageChoice.softArchive);
  const NoteTriageAction.restoreArchived(String id, int expected)
    : this(id, expected, NoteTriageChoice.restoreArchived);

  final String id;
  final int expected;
  final NoteTriageChoice choice;
}

final class ApplyNoteTriage extends DataRequest<int> {
  const ApplyNoteTriage(this.actions);
  final List<NoteTriageAction> actions;

  @override
  Future<int> _run(_Runtime r) async {
    final edits = <Edit>[];
    final media = <String, Json>{};
    final seen = <String>{};
    for (final action in actions) {
      final note = r.dao.visible(action.id);
      if (note is! RecordObject || note.v != action.expected || !seen.add(note.id)) {
        throw const StaleRevision();
      }
      if (note.deferred != null) media[note.id] = (await r.media(note.id, note.v)).json;
      final fields = switch (action.choice) {
        NoteTriageChoice.markPersonal => <String, Object?>{'origin': 'personal'},
        NoteTriageChoice.markDistilled => <String, Object?>{'origin': 'ai_saved', 'just': true},
        NoteTriageChoice.softArchive => <String, Object?>{'archived': true},
        NoteTriageChoice.restoreArchived => <String, Object?>{'archived': false},
      };
      edits.add(Edit('record', fields, id: note.id, expected: note.v));
    }
    r.local.editRecordMetadata(edits, media);
    return edits.length;
  }
}

final class ListArchivedNotes extends DataRequest<List<NoteRow>> {
  const ListArchivedNotes();

  @override
  List<NoteRow> _run(_Runtime r) => [
    for (final row in r.dao.sql.select(r'''
      SELECT id FROM objects_head WHERE type='record' AND deleted=0
        AND coalesce(json_extract(data_json,'$.archived'),0)=1 ORDER BY updated DESC,id'''))
      if (r.dao.visible(row['id']! as String) case final RecordObject note)
        _noteRow(r.dao, note, echo: false),
  ];
}
