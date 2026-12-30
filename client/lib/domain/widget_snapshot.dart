import 'package:prism_client/core/clock.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';

final class WidgetNote {
  const WidgetNote._(this.title, this.snippet);
  final String title, snippet;
  Json toJson() => {'title': title, 'snippet': snippet};
}

final class WidgetItem {
  const WidgetItem._(this.title, this.time, {this.startMs, this.endMs, this.end});
  final String title, time;
  final String? end;
  final int? startMs, endMs;
  bool get allDay => time.isEmpty;

  Json toJson() => {
    'time': time,
    'title': title,
    'end': ?end,
    'startMs': ?startMs,
    'endMs': ?endMs,
    if (allDay) 'allDay': true,
  };

  // Expired rows are removed first, so sorting by start also puts ongoing
  // appointments ahead of all future starts.
  int compare(WidgetItem other) {
    if (allDay != other.allDay) return allDay ? 1 : -1;
    final startOrder = (startMs ?? 0).compareTo(other.startMs ?? 0);
    if (startOrder != 0) return startOrder;
    final endOrder = (endMs ?? 0).compareTo(other.endMs ?? 0);
    return endOrder != 0 ? endOrder : title.compareTo(other.title);
  }
}

/// A closed display-only transport. There is no object lookup capability.
final class WidgetSnapshot {
  WidgetSnapshot._(this.days, this.direction, this.note, this.theme, this.accent);
  static const defaultTheme = 'system', defaultAccent = '#171716';
  final Map<String, List<WidgetItem>> days;
  String get date => days.keys.first;
  List<WidgetItem> get items => List.unmodifiable(days[date]!.take(4));
  final String direction, theme, accent;
  final WidgetNote? note;
  Json agendaJson({int limit = 4}) => {
    'date': date,
    'items': [for (final item in items.take(limit)) item.toJson()],
    'days': days.map((date, rows) => MapEntry(date, [for (final row in rows) row.toJson()])),
    'direction': direction,
  };
  Json toJson() => {...agendaJson(), 'note': ?note?.toJson(), 'theme': theme, 'accent': accent};

  static final _spacing = RegExp(r'[\s\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]+');
  static final _hex = RegExp(r'^#[a-fA-F0-9]{6}$');
  static String _label(String value, [int limit = 100]) {
    final prefix = String.fromCharCodes(value.trimLeft().runes.take(limit * 4));
    return String.fromCharCodes(
      prefix.replaceAll(_spacing, ' ').trim().runes.take(limit),
    ).trimRight();
  }

  static bool _newer(PrismObject next, PrismObject? current) {
    if (current == null) return true;
    final a = DateTime.tryParse(next.updated), b = DateTime.tryParse(current.updated);
    return a != null && (b == null || a.isAfter(b));
  }

  // UTC here represents a calendar ordinal. Adding a day must not skip or
  // repeat a local date when clocks change.
  static DateTime _day(DateTime wall) => DateTime.utc(wall.year, wall.month, wall.day);
  static String _key(DateTime day) => day.toIso8601String().substring(0, 10);
  static final _dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  factory WidgetSnapshot.today(
    Iterable<PrismObject> objects, {
    required DateTime now,
    String? zone,
    String theme = defaultTheme,
    String accent = defaultAccent,
  }) {
    final clock = PrismClock(zoneId: zone);
    final today = _day(clock.localize(now));
    const windowDays = 7;
    late final windowStart = clock.onDay(today, hour: 0);
    late final windowEnd = clock.onDay(today.add(const Duration(days: windowDays)), hour: 0);
    final days = {
      for (var i = 0; i < windowDays; i++) _key(today.add(Duration(days: i))): <WidgetItem>[],
    };
    void addAction(ActionObject action) {
      if (!action.showOnWidget || action.done || action.skipped) return;
      final title = _label(action.title);
      if (title.isEmpty) return;
      var start = action.start;
      if (start == null) {
        final raw = action.data.string('deadline');
        if (raw == null) return;
        final deadline = _dateOnly.hasMatch(raw) ? raw : null;
        final instant = action.deadline;
        if (instant == null) return;
        final date = deadline ?? _key(_day(clock.localize(instant)));
        days[date]?.add(WidgetItem._(title, ''));
        return;
      }
      var end = action.end;
      if (end != null && end.millisecondsSinceEpoch <= start.millisecondsSinceEpoch) end = null;
      if (!(end ?? start).isAfter(now) || !start.isBefore(windowEnd)) return;
      // Only clip spans beyond the native wire limit. The calendar window
      // itself can cover 169 hours when daylight saving time ends.
      if (end != null && end.difference(start) > const Duration(days: 366)) {
        if (start.isBefore(windowStart)) start = windowStart;
        if (end.isAfter(windowEnd)) end = windowEnd;
      }
      final startMs = start.millisecondsSinceEpoch;
      final endMs = end?.millisecondsSinceEpoch;
      if (startMs < 1000000000000 || (endMs ?? startMs) > 4102444800000) return;
      final wall = clock.localize(start);
      final startDay = _day(wall);
      // Store a single interval, including its true exclusive end. Native
      // readers reproject every cached instant in their current device zone.
      final carry = startDay.isBefore(today);
      days[_key(carry ? today : startDay)]?.add(
        WidgetItem._(
          title,
          carry ? '00:00' : PrismClock.hhmm(wall),
          startMs: startMs,
          endMs: endMs,
          end: end == null ? null : PrismClock.hhmm(clock.localize(end)),
        ),
      );
    }

    DirectionObject? direction;
    RecordObject? record;
    WidgetNote? note;
    for (final o in objects) {
      if (o.deleted || o.local) continue;
      if (o is ActionObject) {
        addAction(o);
        continue;
      }
      if (o.author != 'user' || o.data['widget'] != true) continue;
      if (o is RecordObject) {
        if (o.archived || !_newer(o, record)) continue;
        final title = _label(o.title, 80), snippet = _label(o.text, 140);
        if (title.isEmpty && snippet.isEmpty) continue;
        record = o;
        note = WidgetNote._(title, snippet);
      } else if (o is DirectionObject && _label(o.title).isNotEmpty && _newer(o, direction)) {
        direction = o;
      }
    }
    var remaining = 32;
    final bounded = days.map((date, rows) {
      rows.sort((a, b) => a.compare(b));
      final visible = List<WidgetItem>.unmodifiable(rows.take(12).take(remaining));
      remaining -= visible.length;
      return MapEntry(date, visible);
    });
    return WidgetSnapshot._(
      Map.unmodifiable(bounded),
      _label(direction?.title ?? ''),
      note,
      const {'system', 'light', 'dark'}.contains(theme) ? theme : defaultTheme,
      _hex.hasMatch(accent) ? accent.toUpperCase() : defaultAccent,
    );
  }
}
