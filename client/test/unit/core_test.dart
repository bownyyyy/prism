import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/core/logger.dart';

void main() {
  final instant = DateTime.utc(2026, 12, 28, 16, 5, 3, 740);
  test('UTC instants and named IANA zones survive a date boundary', () {
    final clock = PrismClock(zoneId: 'Asia/Shanghai', now: () => instant);
    expect(clock.utcNow, instant);
    expect(clock.now.day, 29);
    expect(PrismClock.hhmm(clock.now), '00:05');
    expect(clock.utcIso(clock.now), '2026-12-28T16:05:03.740Z');
    expect(PrismClock(zoneId: 'UTC', now: () => instant).now, instant);
    expect(PrismClock(now: () => instant).now, instant.toLocal());
    expect(PrismClock(zoneId: 'Not/AZone', now: () => instant).utcIso(), clock.utcIso());
    expect(() => PrismClock(zoneId: 'Not/AZone').now, throwsA(anything));
  });
  test('named zone honors daylight saving changes', () {
    final ny = PrismClock(zoneId: 'America/New_York');
    expect(PrismClock.hhmm(ny.localize(DateTime.utc(2026, 3, 8, 6, 59))), '01:59');
    expect(PrismClock.hhmm(ny.localize(DateTime.utc(2026, 3, 8, 7))), '03:00');
  });
  test('daylight periods cover all 24 hours including midnight', () {
    final expected = [
      ...List.filled(5, DaylightPeriod.night),
      ...List.filled(4, DaylightPeriod.dawn),
      ...List.filled(5, DaylightPeriod.noon),
      ...List.filled(4, DaylightPeriod.gold),
      ...List.filled(2, DaylightPeriod.dusk),
      ...List.filled(4, DaylightPeriod.night),
    ];
    expect(List.generate(24, (i) => PrismClock.periodAt(DateTime.utc(2026, 1, 1, i))), expected);
  });
  test('IDs match the existing 190-character protocol and reject reserved keys', () {
    expect(PrismConstants.mainConversationId, 'prism:main');
    for (final id in ['a', '_.:9-ABC', PrismConstants.mainConversationId, 'a' * 190]) {
      expect(PrismIds.isValid(id), isTrue, reason: id);
    }
    for (final id in [
      '',
      ' ',
      'a\n',
      'x/y',
      '中文',
      'a' * 191,
      '__proto__',
      'prototype',
      'constructor',
    ]) {
      expect(PrismIds.isValid(id), isFalse, reason: id);
    }
  });
  test('operation IDs contain 128 random bits and pass validation', () {
    final ids = List.generate(1000, (_) => PrismIds.operationId());
    expect(ids.toSet().length, 1000);
    expect(ids.every(PrismIds.isValid), isTrue);
    expect(ids, everyElement(matches(RegExp(r'^op:[0-9a-f]{32}$'))));
  });
  test('logging only exposes event, UTC timestamp and numeric duration', () {
    final logs = <String>[];
    final logger = PrismLogger(
      sink: logs.add,
      clock: PrismClock(now: () => instant),
    );
    logger.record(PrismEvent.firstFrame, elapsed: const Duration(microseconds: 11009));
    expect(jsonDecode(logs.single), <String, Object>{
      'event': 'firstFrame',
      'elapsedMs': 11,
      'at': '2026-12-28T16:05:03.740Z',
    });
    for (final error in <Object>[
      StateError('Authorization: Bearer private-device-token'),
      {
        'prompt': '私密原文',
        'key': 'secret',
        'nested': {'body': '未发送的草稿'},
      },
      _NotStringifiable(),
    ]) {
      logger.record(PrismEvent.platformError, error: error);
      expect(jsonDecode(logs.last), <String, Object>{
        'event': 'platformError',
        'at': '2026-12-28T16:05:03.740Z',
        'error': '[redacted]',
      });
    }
  });
}

class _NotStringifiable {
  @override
  String toString() => throw StateError('Sensitive objects must not be serialized.');
}
