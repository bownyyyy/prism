import 'package:prism_client/core/clock.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/schedule_parser.dart';

abstract final class SchedulePlanner {
  static bool overlaps(DateTime a, DateTime b, DateTime c, DateTime d) =>
      a.isBefore(d) && c.isBefore(b);

  static DateTime occupiedUntil(ActionObject a) =>
      a.end ?? a.start!.add(const Duration(minutes: 1));

  static List<PlanSlot> preview(
    Iterable<ActionObject> input, {
    required String date,
    required DateTime now,
    String? zone,
  }) {
    final clock = PrismClock(zoneId: zone);
    final day = DateTime.parse('${date}T00:00Z');
    final begin = uniqueInstant(day.add(const Duration(hours: 8)), clock);
    final end = uniqueInstant(day.add(const Duration(hours: 22)), clock);
    if (begin == null || end == null || !now.isBefore(end)) return const [];
    final start = now.isAfter(begin) ? now : begin;
    const step = 15 * Duration.microsecondsPerMinute;
    var cursor = DateTime.fromMicrosecondsSinceEpoch(
      ((start.microsecondsSinceEpoch + step - 1) ~/ step) * step,
      isUtc: true,
    );
    final busy = <ActionObject>[], movable = <ActionObject>[];
    for (final a in input) {
      if (a.deleted || a.done || a.skipped) continue;
      final at = a.start;
      final local = at == null ? null : clock.localize(at);
      final same =
          local != null &&
          local.year == day.year &&
          local.month == day.month &&
          local.day == day.day;
      if (!a.manual &&
          a.preparationFor == null &&
          (at == null && a.data['fixed'] != true || same && !a.fixed)) {
        movable.add(a);
      } else if (at != null && at.isBefore(end) && occupiedUntil(a).isAfter(begin)) {
        busy.add(a);
      }
    }
    busy.sort((a, b) => a.start!.compareTo(b.start!));
    movable.sort((a, b) {
      final deadline = (a.deadline ?? end).compareTo(b.deadline ?? end);
      return deadline == 0 ? a.id.compareTo(b.id) : deadline;
    });
    final result = <PlanSlot>[];
    for (final a in movable) {
      final span = a.end != null && a.start != null
          ? a.end!.difference(a.start!)
          : const Duration(minutes: 30);
      if (span <= Duration.zero) continue;
      var at = cursor;
      for (final b in busy) {
        if (!at.add(span).isAfter(b.start!)) break;
        final until = occupiedUntil(b);
        if (until.isAfter(at)) at = until;
      }
      final next = at.add(span);
      if (next.isAfter(end) || next.isAfter(a.deadline ?? end)) continue;
      cursor = next;
      result.add(
        PlanSlot({
          'id': a.id,
          'v': a.v,
          'title': a.title,
          'start': at.toUtc().toIso8601String(),
          'end': next.toUtc().toIso8601String(),
        }),
      );
    }
    return List.unmodifiable(result);
  }

  /// Run this in the same transaction that enqueues the adoption batch.
  static void verify(List<PlanSlot> slots, Iterable<ActionObject> current) {
    final actions = {
      for (final o in current)
        if (!o.deleted) o.id: o,
    };
    final ids = <String>{};
    for (final s in slots) {
      final a = actions[s.id];
      if (s.title.trim().isEmpty ||
          !s.start.isBefore(s.end) ||
          s.id != null &&
              (!ids.add(s.id!) ||
                  a == null ||
                  a.v != s.v ||
                  a.done ||
                  a.skipped ||
                  a.manual ||
                  a.preparationFor != null ||
                  a.data['fixed'] == true ||
                  a.start != null && a.fixed)) {
        throw StateError('日程已经变化，请重新试排');
      }
    }
    final intervals = [
      for (final a in actions.values)
        if (!ids.contains(a.id) && !a.done && !a.skipped && a.start != null)
          (a.start!, occupiedUntil(a)),
    ];
    for (final slot in slots) {
      if (intervals.any((p) => overlaps(slot.start, slot.end, p.$1, p.$2))) {
        throw StateError('时间有重叠，请重新试排');
      }
      intervals.add((slot.start, slot.end));
    }
  }
}
