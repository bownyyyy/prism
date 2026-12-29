import 'package:prism_client/core/clock.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';

final class WidgetNote {
  const WidgetNote._(this.title, this.snippet);
  final String title, snippet;
  Json toJson() => {'title': title, 'snippet': snippet};
}

/// A closed display-only transport. There is no object lookup capability.
final class WidgetSnapshot {
  WidgetSnapshot._(this.items, this.direction, this.note, this.theme, this.accent);
  static const defaultTheme = 'system', defaultAccent = '#171716';
  final List<({String time, String title})> items;
  final String direction, theme, accent;
  final WidgetNote? note;
  Json toJson() => {
    'items': [
      for (final item in items) {'time': item.time, 'title': item.title},
    ],
    'direction': direction,
    'note': ?note?.toJson(),
    'theme': theme,
    'accent': accent,
  };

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

  factory WidgetSnapshot.today(
    Iterable<PrismObject> objects, {
    required DateTime now,
    String? zone,
    String theme = defaultTheme,
    String accent = defaultAccent,
  }) {
    final clock = PrismClock(zoneId: zone);
    final day = clock.localize(now);
    final actions = <ActionObject>[];
    DirectionObject? direction;
    RecordObject? record;
    WidgetNote? note;
    for (final o in objects) {
      if (o.deleted || o.local || o.author != 'user' || o.data['widget'] != true) continue;
      if (o is RecordObject) {
        if (o.archived || !_newer(o, record)) continue;
        final title = _label(o.title, 80), snippet = _label(o.text, 140);
        if (title.isEmpty && snippet.isEmpty) continue;
        record = o;
        note = WidgetNote._(title, snippet);
      } else if (o is ActionObject &&
          !o.done &&
          !o.skipped &&
          (o.start?.isAfter(now) ?? false) &&
          _label(o.title).isNotEmpty) {
        final wall = clock.localize(o.start!);
        if (wall.year == day.year && wall.month == day.month && wall.day == day.day) actions.add(o);
      } else if (o is DirectionObject && _label(o.title).isNotEmpty && _newer(o, direction)) {
        direction = o;
      }
    }
    actions.sort((a, b) => a.start!.compareTo(b.start!));
    return WidgetSnapshot._(
      List.unmodifiable([
        for (final a in actions.take(4))
          (time: PrismClock.hhmm(clock.localize(a.start!)), title: _label(a.title)),
      ]),
      _label(direction?.title ?? ''),
      note,
      const {'system', 'light', 'dark'}.contains(theme) ? theme : defaultTheme,
      _hex.hasMatch(accent) ? accent.toUpperCase() : defaultAccent,
    );
  }
}
