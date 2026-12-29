import 'package:timezone/data/latest.dart' as database;
import 'package:timezone/timezone.dart' as tz;

enum DaylightPeriod { dawn, noon, gold, dusk, night }

/// Converts instants to wall time before classifying them. IANA data is loaded
/// only if a named zone is requested, never during the first frame.
final class PrismClock {
  PrismClock({DateTime Function()? now, this.zoneId}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final String? zoneId;
  static bool _initialized = false;

  DateTime get utcNow => _now().toUtc();
  DateTime get now => localize(utcNow);

  DateTime localize(DateTime instant) {
    final zone = zoneId;
    if (zone == null) return instant.toLocal();
    if (zone == 'UTC') return instant.toUtc();
    if (!_initialized) {
      database.initializeTimeZones();
      _initialized = true;
    }
    return tz.TZDateTime.from(instant, tz.getLocation(zone));
  }

  String utcIso([DateTime? instant]) => (instant ?? utcNow).toUtc().toIso8601String();

  static String hhmm(DateTime wallTime) =>
      '${wallTime.hour.toString().padLeft(2, '0')}:${wallTime.minute.toString().padLeft(2, '0')}';

  // Visual bands for the daylight rail, independent of actual local sunrise.
  static DaylightPeriod periodAt(DateTime wallTime) => switch (wallTime.hour) {
    >= 5 && < 9 => DaylightPeriod.dawn,
    >= 9 && < 14 => DaylightPeriod.noon,
    >= 14 && < 18 => DaylightPeriod.gold,
    >= 18 && < 20 => DaylightPeriod.dusk,
    _ => DaylightPeriod.night,
  };
}
