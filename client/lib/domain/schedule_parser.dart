import 'package:prism_client/core/clock.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';

/// A wall clock can map to zero (spring gap), one, or two (autumn overlap)
/// instants. Ambiguous times cannot authorize a commitment.
DateTime? uniqueInstant(DateTime wall, PrismClock clock) {
  final offsets = {
    for (final days in [-1, 0, 1]) clock.localize(wall.add(Duration(days: days))).timeZoneOffset,
  };
  final valid = <DateTime>[];
  for (final offset in offsets) {
    final instant = wall.subtract(offset);
    final local = clock.localize(instant);
    if (DateTime.utc(local.year, local.month, local.day, local.hour, local.minute) == wall) {
      valid.add(instant);
    }
  }
  return valid.length == 1 ? valid.single : null;
}

final class ScheduleClause {
  const ScheduleClause(this.source, this.title, this.start, this.zone);
  final SourceRef source;
  final String title;
  final DateTime start;
  final String? zone;
  String get id => '${source.id}:${source.v}:${source.start}:${source.end}';
  Json toAction() => {
    'title': title,
    'start': start.toUtc().toIso8601String(),
    'zone': ?zone,
    'fixed': true,
    'sourceId': source.id,
    'sourceClause': id,
  };
}

abstract final class ScheduleParser {
  static final _correction = RegExp(
    r'取消|算了|撤回|先别|别安排|不要安排|不去了|改天|没定|不确定|开玩笑|举例|例如|假如|待定|不作数|暂不|'
    r'改期|不开会|不用去|不参加|不见面|更正|说错|作废|先不|打个比方|[“”「」『』]',
  );
  static final _uncertain = RegExp(
    '''['"？?吗嘛呢么]|不要|不用|可能|如果|也许|想|希望|看看|考虑|或者|打算|据说|听说|行不行|要不|'''
    r'会不会|可不可以|是不是|不必|不去|不再|别去|假设|似乎|能否|要不要|似的|改到|提醒我|大概|'
    r'有空|不一定|要是|再说|看情况|还是|左右|随便|或许|不如|有没有|能不能|试试',
  );
  static final _sentence = RegExp(r'[^。！？!?；;\n]+[。！？!?；;]?', unicode: true);
  static final _pattern = RegExp(
    r'^((?:请|帮我|替我|给我|记得|安排|定下|约好|我会|我要|把|在|已约好|定在|留出|登记|加上|日程|[:：，,\s])*)'
    r'(今天|明天|后天|下周[一二三四五六日天]|\d{4}-\d\d-\d\d)\s*'
    r'(早上|上午|下午|晚上|中午)?\s*(\d{1,2}|[一二两三四五六七八九十]{1,3})'
    r'(?:[:：](\d\d)|[点时](半|一刻|三刻|\d{1,2}分?)?)\s*[，,]?\s*(.+?)[。；;！!]?$',
    unicode: true,
  );
  static final _intent = RegExp(r'安排|定下|约好|我会|我要|定在|留出|登记|加上|日程|记得');
  static final _action = RegExp(r'^(开会|去.+|见.+|上课|出发|参加.+|面试|交.+|取.+|接.+|还.+|飞往.+|给.+打电话)');
  // The optional minute capture can backtrack and leave a suffix in the
  // title. A suffix or bare interval never supplies an action.
  static final _timeOnly = RegExp(r'^[\d零一二两三四五六七八九十百半刻钟点小时分秒个整到至上午下晚早中准之前后以\s:：~～—–-]+$');
  static final _invalid = RegExp(
    r'^[不未没否，,。！!；;：:\d]|不[开做上办走吃来写交还]|是假|^(有事|待办|有空|空闲|再看|安排|时间|待确认|未定|以后|去|做)$',
  );

  static List<ScheduleClause> parse(
    RecordObject note, {
    required DateTime now,
    String? zone,
    Set<String> existing = const {},
  }) {
    if (note.deleted ||
        note.just ||
        note.archived ||
        note.origin != RecordOrigin.personal ||
        note.sourceConversationId != null ||
        note.author != 'user' ||
        note.text.isEmpty ||
        const [
          'quote',
          'source',
          'occurred',
          'originalAuthor',
          'imported',
          'hypothetical',
          'sample',
        ].any((k) => !const <Object?>[false, null, ''].contains(note.data[k])) ||
        _correction.hasMatch(note.text)) {
      return const [];
    }
    final clock = PrismClock(zoneId: note.zone ?? zone, now: () => now);
    final seen = {...existing};
    final result = <ScheduleClause>[];
    // Match.start counts UTF-16 units. Advance monotonically so even a long
    // multi-paragraph capture is scanned only once for clause coordinates.
    var index = 0, points = 0;
    for (final m in _sentence.allMatches(note.text)) {
      points += note.text.substring(index, m.start).runes.length;
      final start = points;
      final raw = m[0]!;
      points += raw.runes.length;
      index = m.end;
      final s = raw.trim();
      if (_uncertain.hasMatch(s)) continue;
      final p = _pattern.firstMatch(s);
      if (p == null) continue;
      var title = p[7]!.trim();
      if (title.startsWith('钟') && _action.hasMatch(title.substring(1).trimLeft())) {
        title = title.substring(1).trimLeft();
      }
      if (title.isEmpty ||
          _timeOnly.hasMatch(title) ||
          _invalid.hasMatch(title) ||
          !_intent.hasMatch(p[1]!) && !_action.hasMatch(title)) {
        continue;
      }
      final period = p[3];
      var hour = _hour(p[4]!);
      final minute =
          int.tryParse(p[5] ?? '') ??
          const {'半': 30, '一刻': 15, '三刻': 45}[p[6]] ??
          int.tryParse(p[6]?.replaceAll('分', '') ?? '') ??
          0;
      if (hour < 0 ||
          hour > 23 ||
          minute > 59 ||
          period == null && p[5] == null && hour < 12 ||
          period == '中午' && hour >= 3 && hour <= 10 ||
          (period == '上午' || period == '早上') && hour >= 12 ||
          period == '晚上' && hour == 12) {
        continue;
      }
      if (hour < 12 && (period == '下午' || period == '晚上' || period == '中午' && hour <= 2)) {
        hour += 12;
      }
      final day = p[2]!;
      final today = clock.now;
      var date = DateTime.utc(today.year, today.month, today.day);
      if (day.startsWith('下周')) {
        final weekday = '一二三四五六日'.indexOf(day[2].replaceAll('天', '日')) + 1;
        date = date.add(Duration(days: 7 - today.weekday + weekday));
      } else if (day.contains('-')) {
        date = DateTime.parse('${day}T00:00Z');
        if (date.toIso8601String().substring(0, 10) != day) continue;
      } else {
        date = date.add(Duration(days: const ['今天', '明天', '后天'].indexOf(day)));
      }
      final at = uniqueInstant(date.add(Duration(hours: hour, minutes: minute)), clock);
      if (at == null || at.isBefore(now)) continue;
      final clause = ScheduleClause(
        SourceRef(note.id, v: note.v, start: start, end: points),
        title,
        at,
        clock.zoneId,
      );
      if (seen.add(clause.id)) result.add(clause);
    }
    return List.unmodifiable(result);
  }

  static int _hour(String s) {
    final arabic = int.tryParse(s);
    if (arabic != null) return arabic;
    int digit(String x) => '零一二三四五六七八九'.indexOf(x.replaceAll('两', '二'));
    if (s.length == 1 && s != '十') return digit(s);
    final match = RegExp(r'^([一二两]?)十([一二两三四五六七八九]?)$').firstMatch(s);
    if (match == null) return -1;
    return (match[1]!.isEmpty ? 1 : digit(match[1]!)) * 10 +
        (match[2]!.isEmpty ? 0 : digit(match[2]!));
  }
}
