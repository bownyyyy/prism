import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/schedule_planner.dart';
import 'package:prism_client/features/today/schedule.dart';

import '../helpers/vault.dart';

void main() {
  test(
    'Layer guard | pure domain, standalone design system, token-only colors and quiet schedule',
    () {
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
        final path = file.path.replaceAll('\\', '/');
        if (!path.endsWith('.dart')) continue;
        final source = file.readAsStringSync();
        if (path.startsWith('lib/domain/')) {
          expect(source, isNot(contains('package:flutter')), reason: path);
          expect(source, isNot(contains('dart:ui')), reason: path);
        }
        if (path.startsWith('lib/design_system/')) {
          expect(
            source,
            isNot(matches(RegExp(r'''(?:import|export|part)\s+['"][^'"]*(?:data|domain)/'''))),
            reason: path,
          );
        }
        if (!const [
          'lib/design_system/prism_tokens.dart',
          'lib/design_system/prism_accents.dart',
        ].contains(path)) {
          expect(
            source,
            isNot(matches(RegExp(r'\bColor(?:\.from(?:ARGB|RGBO))?\s*\(\s*(?:0[xX]|\d)'))),
            reason: path,
          );
          expect(source, isNot(matches(RegExp(r'\bColors\.(?!transparent\b)'))), reason: path);
        }
        expect(source, isNot(contains('FontWeight.w300')), reason: path);
        if (path.startsWith('lib/features/today/schedule')) {
          expect(
            source,
            isNot(matches(RegExp('逾期|过期未完成|overdue|sigErr', caseSensitive: false))),
            reason: path,
          );
        }
      }
      for (final theme in [PrismTokens.light(), PrismTokens.dark()]) {
        expect(theme.themeData().splashFactory, same(NoSplash.splashFactory));
      }
    },
  );

  test('Daylight ticks cover late appointments at dawn and never wrap to another date', () {
    DateTime at(int h, [int m = 0]) => DateTime(2026, 12, 29, h, m);
    expect(daylightLabels(at(15, 8), [at(16, 30), at(20, 30)]), [
      '15:00',
      '16:30',
      '18:00',
      '19:30',
      '21:00',
    ]);
    expect(daylightLabels(at(3, 31), [at(16, 30), at(20, 30)]).last, '21:00');
    expect(daylightLabels(at(23, 47), [at(23, 55)]), ['23:00', '23:15', '23:30', '23:45', '24:00']);
    for (var i = 0; i < 24; i++) {
      final ticks = daylightLabels(at(i), [at(23, 59)]);
      expect(ticks.toSet(), hasLength(5));
      expect(ticks.last, '24:00');
    }
  });

  test('Skipped tasks neither occupy an interval nor get rescheduled or adopted', () {
    ActionObject create(String id, Json data) => ActionObject({
      'id': id,
      'v': 1,
      'type': 'action',
      'data': {'title': id, ...data},
    });
    final items = [
      create('skipped', {'skipped': true, 'fixed': false}),
      create('past', {
        'status': 'skipped',
        'start': '2026-12-29T08:00Z',
        'end': '2026-12-29T10:00Z',
      }),
      create('open', {}),
    ];
    final now = DateTime.utc(2026, 12, 29, 8);
    final slots = SchedulePlanner.preview(items, date: '2026-12-29', now: now, zone: 'UTC');
    expect(slots.single.id, 'open');
    expect(slots.single.start, now);
    SchedulePlanner.verify(slots, items);
    final stale = PlanSlot({...slots.single.toJson(), 'id': 'skipped'});
    expect(() => SchedulePlanner.verify([stale], items), throwsStateError);
  });

  test('Badge and banner ignore an entire page of expired, blank and event-only waits', () {
    final vault = TestVault();
    addTearDown(vault.dispose);
    final db = EncryptedDb.open(vault.path, vault.copyKey());
    addTearDown(db.close);
    final dao = ObjectDao(db, Projection.desktop)..initialize();
    final now = DateTime.utc(2026, 12, 29, 8);
    void put(String id, Json data) {
      dao.putHead(
        PrismObject.fromJson({
          'id': id,
          'type': 'work',
          'v': 1,
          'data': {'conversationId': 'prism:main', 'status': 'waiting', ...data},
        }),
      );
    }

    dao.write(() {
      put('first', {'question': '第一项'});
      put('next', {'question': '第二项'});
      put('event', {'eventId': 'alarm'});
      put('blank', {'question': ' \n\t　'});
      for (var i = 0; i < 75; i++) {
        put('expired$i', {'question': '无效问题', 'expiresAt': '2026-12-29T16:00:00+08:00'});
      }
    });
    final current = dao.hydrate(now, 'UTC');
    expect(current.questions, 2);
    expect(current.work.first.id, 'next');
    dao.write(() {
      put('hidden', {'status': 'completed', 'question': '已完成'});
      put('later', {'question': '稍后', 'expiresAt': '2026-12-29T16:01:00+08:00'});
    });
    expect(dao.hydrate(now, 'UTC').questions, 3);
    expect(dao.hydrate(now.add(const Duration(minutes: 1)), 'UTC').questions, 2);
  });
}
