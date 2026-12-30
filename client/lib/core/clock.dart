import 'package:timezone/data/latest_all.dart' as database;
import 'package:timezone/timezone.dart' as tz;

enum DaylightPeriod { dawn, noon, gold, dusk, night }

/// Converts instants to wall time before classifying them.
final class PrismClock {
  PrismClock({DateTime Function()? now, this.zoneId}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final String? zoneId;
  static bool _initialized = false;

  static void _initialize() {
    if (_initialized) return;
    database.initializeTimeZones();
    _initialized = true;
  }

  static const _windowsZones = {
    'China Standard Time': 'Asia/Shanghai',
    'Taipei Standard Time': 'Asia/Taipei',
    'Tokyo Standard Time': 'Asia/Tokyo',
    'Korea Standard Time': 'Asia/Seoul',
    'Singapore Standard Time': 'Asia/Singapore',
    'India Standard Time': 'Asia/Kolkata',
    'Nepal Standard Time': 'Asia/Kathmandu',
    'SE Asia Standard Time': 'Asia/Bangkok',
    'Arabian Standard Time': 'Asia/Dubai',
    'UTC': 'UTC',
    'GMT Standard Time': 'Europe/London',
    'W. Europe Standard Time': 'Europe/Berlin',
    'Romance Standard Time': 'Europe/Paris',
    'Central European Standard Time': 'Europe/Warsaw',
    'Central Europe Standard Time': 'Europe/Budapest',
    'Eastern Standard Time': 'America/New_York',
    'Central Standard Time': 'America/Chicago',
    'Mountain Standard Time': 'America/Denver',
    'US Mountain Standard Time': 'America/Phoenix',
    'Pacific Standard Time': 'America/Los_Angeles',
    'Alaskan Standard Time': 'America/Anchorage',
    'Hawaiian Standard Time': 'Pacific/Honolulu',
    'Atlantic Standard Time': 'America/Halifax',
    'Newfoundland Standard Time': 'America/St_Johns',
    'AUS Eastern Standard Time': 'Australia/Sydney',
    'Cen. Australia Standard Time': 'Australia/Adelaide',
    'AUS Central Standard Time': 'Australia/Darwin',
    'New Zealand Standard Time': 'Pacific/Auckland',
  };

  static String? resolveZoneId(String? raw, {Duration? fallbackOffset}) {
    _initialize();
    final zones = tz.timeZoneDatabase.locations;
    final name = raw?.trim();
    final id = _windowsZones[name] ?? name;
    if (id == 'UTC' || zones.containsKey(id)) return id;

    final now = DateTime.now();
    final offset = fallbackOffset ?? now.timeZoneOffset;
    if (offset == Duration.zero) return 'UTC';
    if (offset != Duration(hours: offset.inHours)) return null;
    if (offset == const Duration(hours: 8) &&
        (const {'CST', '中国标准时间'}.contains(name) ||
            fallbackOffset == null &&
                const {'CST', 'China Standard Time', '中国标准时间'}.contains(now.timeZoneName))) {
      return 'Asia/Shanghai';
    }
    // IANA's Etc/GMT names use POSIX signs, e.g. UTC+8 is Etc/GMT-8.
    final fixed = 'Etc/GMT${offset.isNegative ? '+' : '-'}${offset.inHours.abs()}';
    return zones.containsKey(fixed) ? fixed : null;
  }

  DateTime get utcNow => _now().toUtc();
  DateTime get now => localize(utcNow);

  DateTime localize(DateTime instant) {
    final zone = zoneId;
    // TZDateTime.toLocal() refers to the timezone package's isolate-local
    // location, which can differ from the device's local time.
    if (zone == null) return DateTime.fromMicrosecondsSinceEpoch(instant.microsecondsSinceEpoch);
    if (zone == 'UTC') return instant.toUtc();
    _initialize();
    return tz.TZDateTime.from(instant, tz.getLocation(zone));
  }

  /// Convert a calendar wall day independently of this device's time zone.
  DateTime onDay(DateTime date, {int hour = 12, int minute = 0}) {
    if (zoneId == null) return DateTime(date.year, date.month, date.day, hour, minute);
    if (zoneId == 'UTC') return DateTime.utc(date.year, date.month, date.day, hour, minute);
    final zone = (now as tz.TZDateTime).location;
    return tz.TZDateTime(zone, date.year, date.month, date.day, hour, minute);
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
