import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/state/session.dart';

enum NoteViewMode { list, calendar, timeline }

final noteViewProvider = StateProvider<NoteViewMode>((ref) => NoteViewMode.list);
final reviewDayProvider = StateProvider<DateTime>((ref) {
  final now = ref.read(clockProvider).now;
  return DateTime(now.year, now.month, now.day);
});
final calendarProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<NoteCalendarMonth>, AsyncValue<NoteCalendarMonth>, (int, int)>(
      (ref, month) => ProjectionReader(
        ref.watch(libraryProvider),
        () => GetNoteCalendarMonth(month.$1, month.$2),
        projectionTypes,
      ),
    );
final dayReviewProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<DayReview>, AsyncValue<DayReview>, DateTime>(
      (ref, day) =>
          ProjectionReader(ref.watch(libraryProvider), () => GetDayReview(day), projectionTypes),
    );
final timelineProvider = ChangeNotifierProvider<NotesController>(
  (ref) => NotesController(ref.watch(libraryProvider)),
);

final notesProvider = ChangeNotifierProvider<NotesController>(
  (ref) => NotesController(ref.watch(libraryProvider)),
);
final noteEchoProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<NoteEcho?>, AsyncValue<NoteEcho?>, String>(
      (ref, id) => ProjectionReader(ref.watch(libraryProvider), () => GetNoteEcho(id), {
        'record',
        'relation',
        'policy',
        'outbox',
      }, id: id),
    );
final noteAccessProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<bool>, AsyncValue<bool>, String>(
      (ref, id) => ProjectionReader(ref.watch(libraryProvider), () => AssistantAccess(id), {
        'policy',
        'outbox',
        'collection',
        'relation',
      }, id: id),
    );

/// Query text and scroll belong to the library, not a disposable list route.
/// Only submitMeaning can issue a Recall request. A refresh, filter, or back
/// navigation just re-validates the saved anchors in the local worker.
class NotesController extends ChangeNotifier {
  NotesController(this.library) {
    _changes = library.changes.listen((change) {
      if (change.types.any(
        {'record', 'relation', 'topic', 'policy', 'collection', 'media'}.contains,
      )) {
        if (change.types.contains('policy')) {
          _recall = null;
          rows = [];
        }
        unawaited(_load(preserve: true));
      }
    });
    unawaited(_load());
  }
  final Library library;
  late final StreamSubscription<DataChange> _changes;
  bool _disposed = false;
  int _generation = 0;
  int _lookup = 0;
  bool semantic = false, busy = false, more = false, searching = false;
  String query = '';
  NoteSort sort = NoteSort.newest;
  void changeSort(NoteSort value) {
    if (sort == value) return;
    sort = value;
    unawaited(_load());
  }

  bool selecting = false;
  final _selected = <String, NoteRow>{};
  List<NoteRow> get selection => _selected.values.toList();
  bool selected(String id) => _selected.containsKey(id);
  void select([NoteRow? row]) {
    selecting = true;
    if (row != null && _selected.remove(row.id) == null) _selected[row.id] = row;
    _notify();
  }

  void finishSelection() {
    selecting = false;
    _selected.clear();
    _notify();
  }

  NoteFilter filter = NoteFilter.all;
  String dimension = NoteDimension.expressed;
  void changeDimension(String value) {
    if (dimension == value) return;
    dimension = value;
    unawaited(_load());
  }

  double offset = 0;
  List<NoteRow> rows = const [];
  int? total;
  Object? error;
  RecallResult? _recall;
  bool get submitted => _recall != null;
  bool get stale => _recall?.stale ?? false;
  bool get lexical => _recall?.retrieval == Retrieval.lexical;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void changeMode(bool value) {
    if (value == semantic) return;
    semantic = value;
    filter = NoteFilter.all;
    _lookup++;
    _recall = null;
    searching = false;
    unawaited(_load());
  }

  void changeQuery(String value) {
    if (query == value) return;
    query = value;
    _lookup++;
    _recall = null;
    searching = false;
    unawaited(_load());
  }

  void changeFilter(NoteFilter value) {
    if (filter == value) return;
    filter = value;
    unawaited(_load());
  }

  Future<void> submitMeaning() async {
    if (!semantic || query.trim().isEmpty || searching) return;
    final id = ++_lookup;
    _generation++;
    _recall = null;
    busy = false;
    searching = true;
    error = null;
    rows = [];
    more = false;
    offset = 0;
    _notify();
    try {
      final result = await library.request(Recall(query));
      if (_disposed || id != _lookup || !semantic) return;
      _recall = result;
      searching = false;
      await _load();
    } catch (e) {
      if (id != _lookup || _disposed) return;
      searching = false;
      error = e;
      _notify();
    }
  }

  Future<void> moreRows() async {
    if (!more || busy || semantic) return;
    await _load(append: true, preserve: true);
  }

  Future<void> reload() => _load(preserve: true);
  Future<void> _load({bool append = false, bool preserve = false}) async {
    final current = ++_generation;
    if (!preserve) {
      rows = const [];
      offset = 0;
      total = null;
      more = false;
    }
    error = null;
    if (semantic && _recall == null) {
      busy = false;
      _notify();
      return;
    }
    busy = true;
    _notify();
    try {
      final retain = preserve && !append ? rows.length : 0;
      final next = append ? [...rows] : <NoteRow>[];
      NotePage page;
      do {
        page = await library.request(
          GetNotePage(
            query: query,
            filter: filter,
            dimension: dimension,
            sort: sort,
            offset: next.length,
            anchors: semantic ? _recall?.items : null,
          ),
        );
        if (_disposed || current != _generation) return;
        next.addAll(page.rows);
      } while (page.more && next.length < retain);
      rows = List.unmodifiable(next);
      total = page.total;
      more = page.more;
    } catch (e) {
      if (current == _generation) error = e;
    } finally {
      if (current == _generation) {
        busy = false;
        _notify();
      }
    }
  }

  Future<void> reject(NoteEcho echo) async {
    final edge = echo.relation;
    await library.save(Edit('relation', {'status': 'rejected'}, id: edge.id, expected: edge.v));
  }

  /// Lightweight edits keep deferred media offline. The full editor uses
  /// UpdateRecordMeta explicitly when metadata or attachments change.
  Future<void> edit(RecordObject note, String text, String title, bool just) async {
    await library.request(
      UpdateRecordMeta(
        note.id,
        note.v,
        text: text,
        just: just,
        title: note.deferred == null && title != note.title ? title : null,
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_changes.cancel());
    super.dispose();
  }
}
