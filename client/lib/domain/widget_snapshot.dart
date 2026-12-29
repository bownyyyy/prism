import 'package:prism_client/core/clock.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';

/// A closed, title-only transport. The host cannot request an object by id.
final class WidgetSnapshot {
  WidgetSnapshot._(this.items, this.direction);
  final List<({String time, String title})> items;
  final String direction;
  Json toJson() => {
    'items': [
      for (final item in items) {'time': item.time, 'title': item.title},
    ],
    'direction': direction,
  };

  static String _label(String value) => String.fromCharCodes(
    value.replaceAll(RegExp(r'[\r\n\x00-\x1f]'), ' ').trim().runes.take(100),
  );

  factory WidgetSnapshot.today(
    Iterable<PrismObject> objects, {
    required DateTime now,
    String? zone,
  }) {
    final clock = PrismClock(zoneId: zone);
    final day = clock.localize(now);
    final actions = <ActionObject>[];
    DirectionObject? direction;
    for (final o in objects) {
      if (o.deleted ||
          o.local ||
          o.author != 'user' ||
          o.data['widget'] != true ||
          o.title.trim().isEmpty) {
        continue;
      }
      if (o is ActionObject && !o.done && !o.skipped && (o.start?.isAfter(now) ?? false)) {
        final wall = clock.localize(o.start!);
        if (wall.year == day.year && wall.month == day.month && wall.day == day.day) actions.add(o);
      } else if (o is DirectionObject &&
          (direction == null || o.updated.compareTo(direction.updated) > 0)) {
        direction = o;
      }
    }
    actions.sort((a, b) => a.start!.compareTo(b.start!));
    return WidgetSnapshot._(
      List.unmodifiable([
        for (final a in actions.take(2))
          (time: PrismClock.hhmm(clock.localize(a.start!)), title: _label(a.title)),
      ]),
      _label(direction?.title ?? ''),
    );
  }
}
