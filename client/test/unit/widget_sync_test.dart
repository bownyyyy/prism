import 'dart:async';
import 'dart:convert';
import 'dart:ui' show AppExitResponse, AppLifecycleState;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/widget_snapshot.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/platform/widget_bridge.dart';
import 'package:prism_client/state/native_sync.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/objects.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase2_seed.dart';
import '../helpers/vault.dart';

class _Widget extends WidgetBridge {
  final writes = <WidgetSnapshot>[];
  final pairing = <bool>[];
  final started = Completer<void>();
  Completer<void>? hold;

  @override
  Stream<void> get capture => const Stream.empty();
  @override
  Future<void> setSyncEnabled(bool enabled) async => pairing.add(enabled);
  @override
  Future<void> setCornerVisible(bool enabled) async {}
  @override
  Future<void> publish(WidgetSnapshot snapshot, {bool dark = false}) async {
    writes.add(snapshot);
    if (!started.isCompleted) started.complete();
    await hold?.future;
  }
}

class _Host extends TestHost {
  @override
  final _Widget widget = _Widget();
}

void main() {
  test('both schedule authors default on, only explicit user notes and directions qualify', () async {
    final vault = TestVault();
    addTearDown(vault.dispose);
    final dao = ObjectDao(EncryptedDb.open(vault.path, vault.copyKey()), Projection.android)
      ..initialize();
    try {
      final plan = dao.sql.select(
        'EXPLAIN QUERY PLAN SELECT * FROM objects_head WHERE ${EncryptedDb.widgetFilter} ORDER BY updated DESC,id',
      );
      expect(plan.map((r) => r['detail']).join(), contains('widget_candidates'));
      dao.write(() {
        for (final kind in [
          'user',
          'bot',
          'off',
          'local',
          'deleted',
          'done',
          'skipped',
          'conflict',
          'denied',
          'no_analysis',
        ]) {
          final row = object(
            'action',
            'hidden-id-$kind',
            {
              'start': '2026-12-21T04:00Z',
              'title': kind,
              'detail': 'private-body',
              if (kind == 'off') 'widget': false,
              if (kind == 'done') 'done': true,
              if (kind == 'skipped') 'status': 'skipped',
            },
            author: kind == 'bot' ? 'bot' : 'user',
            deleted: kind == 'deleted',
            local: kind == 'local',
          );
          dao.putHead(row);
          if (kind == 'conflict') dao.putConflict(row, null);
        }
        for (final type in ['record', 'direction', 'message']) {
          for (final kind in ['unset', 'false', 'bot', 'local', 'deleted']) {
            dao.putHead(
              object(
                type,
                'hidden-id-$type-$kind',
                {
                  'title': 'private-body',
                  'text': 'private-body',
                  if (kind != 'unset') 'widget': kind != 'false',
                },
                author: kind == 'bot' ? 'bot' : 'user',
                local: kind == 'local',
                deleted: kind == 'deleted',
              ),
            );
          }
        }
        dao.putHead(
          object('policy', 'policy', {
            'rules': [
              for (final mode in ['denied', 'no_analysis']) {'id': 'hidden-id-$mode', 'mode': mode},
            ],
          }),
        );
      });
    } finally {
      dao.db.close();
    }
    final worker = await DataWorker.open(
      path: vault.path,
      key: vault.copyKey(),
      projection: Projection.android,
      zone: 'UTC',
    );
    addTearDown(worker.close);
    final snapshot = await worker.send(GetWidgetSnapshot(sampleNow));
    expect(snapshot.items.map((i) => i.title), ['bot', 'user']);
    expect(snapshot.direction, isEmpty);
    expect(snapshot.note, isNull);
    final json = jsonEncode(snapshot.toJson());
    for (final marker in [
      'private-body',
      'hidden-id',
      'refs',
      'widget',
      'author',
      'local',
      'detail',
    ]) {
      expect(json, isNot(contains(marker)));
    }
  });

  test('wall days include overnight carry, active intervals, deadlines, and six future dates', () {
    final now = DateTime.utc(2026, 12, 30, 2);
    final rows = [
      for (final (title, start, end) in [
        ('tomorrow finish', '2026-12-30T15:00Z', '2026-12-30T17:00Z'),
        ('active', '2026-12-30T01:45Z', '2026-12-30T02:30Z'),
        ('overnight', '2026-12-29T15:00Z', '2026-12-30T02:15Z'),
        ('expired', '2026-12-30T01:00Z', '2026-12-30T02:00Z'),
        ('first', '2026-12-30T03:00Z', '2026-12-30T03:30Z'),
        ('later', '2026-12-30T03:00Z', '2026-12-30T04:00Z'),
        ('invalid end', '2026-12-30T05:00Z', '2026-12-30T04:00Z'),
      ])
        object('action', 'opaque-${title.replaceAll(' ', '-')}', {
          'title': title,
          'start': start,
          'end': end,
        }),
      object('action', 'deadline-id', {'title': 'deadline', 'deadline': '2026-12-30'}),
      object('action', 'utc-id', {'title': 'utc deadline', 'deadline': '2026-12-30T16:01:00Z'}),
      for (var i = 1; i <= 7; i++)
        object('action', 'opaque-day-$i', {
          'title': 'day $i',
          'start': now.add(Duration(days: i)).toIso8601String(),
        }),
    ];
    final doc = WidgetSnapshot.today(rows, now: now, zone: 'Asia/Shanghai');
    expect(doc.date, '2026-12-30');
    expect(doc.days, hasLength(7));
    expect(doc.items.map((item) => item.title), ['overnight', 'active', 'first', 'later']);
    expect(doc.days[doc.date]!.map((i) => i.toJson()), [
      {'time': '00:00', 'end': '10:15', 'title': 'overnight'},
      {'time': '09:45', 'end': '10:30', 'title': 'active'},
      {'time': '11:00', 'end': '11:30', 'title': 'first'},
      {'time': '11:00', 'end': '12:00', 'title': 'later'},
      {'time': '13:00', 'title': 'invalid end'},
      {'time': '23:00', 'end': '23:59', 'title': 'tomorrow finish'},
      {'time': '', 'allDay': true, 'title': 'deadline'},
    ]);
    expect(doc.days['2026-12-31']!.first.toJson(), {
      'time': '00:00',
      'end': '01:00',
      'title': 'tomorrow finish',
    });
    expect(doc.days['2026-12-31']!.last.toJson(), {
      'time': '',
      'allDay': true,
      'title': 'utc deadline',
    });
    expect(
      doc.days.values
          .skip(1)
          .expand((v) => v)
          .where((i) => i.title.startsWith('day'))
          .map((i) => i.title),
      [for (var i = 1; i <= 6; i++) 'day $i'],
    );
    expect(doc.days.keys.last, '2027-01-05');
    expect(jsonEncode(doc.toJson()), isNot(contains('opaque')));
  });

  test('daily and global caps are chronological across a DST transition', () {
    final doc = WidgetSnapshot.today(
      [
        for (var day = 13; day >= 7; day--)
          for (var i = 15; i >= 0; i--)
            object('action', 'a-$day-$i', {
              'title': 'row-$i',
              'start': DateTime.utc(2026, 3, day, 18, i).toIso8601String(),
            }),
      ],
      now: DateTime.utc(2026, 3, 7, 12),
      zone: 'America/New_York',
    );
    expect(doc.items, hasLength(4));
    expect(doc.days.keys.last, '2026-03-13');
    expect(doc.days.values.map((v) => v.length), [12, 12, 8, 0, 0, 0, 0]);
    expect(doc.days['2026-03-07']!.first.time, '13:00');
    expect(doc.days['2026-03-08']!.first.time, '14:00');
    expect(doc.days['2026-03-09']!.last.title, 'row-7');
  });

  test(
    'flush waits through a blocked write and coalesces a burst into its latest revision',
    () async {
      final vault = TestVault();
      addTearDown(vault.dispose);
      final worker = await DataWorker.open(path: vault.path, key: vault.copyKey(), zone: 'UTC');
      addTearDown(worker.close);
      final widget = _Widget()..hold = Completer<void>();
      final publisher = WidgetPublisher(
        Library(worker),
        widget,
        PrismClock(now: () => sampleNow, zoneId: 'UTC'),
      );
      addTearDown(publisher.dispose);
      final first = publisher.refresh(dark: false);
      await widget.started.future;
      await worker.send(
        const SaveEdits([
          Edit('action', {'start': '2026-12-21T04:00Z', 'title': 'last'}),
        ]),
      );
      for (var i = 0; i < 10; i++) {
        expect(publisher.refresh(dark: true, theme: 'dark', accent: '#00000$i'), same(first));
      }
      var flushed = false;
      final pending = publisher.flush().then((_) => flushed = true);
      await publisher.flush(timeout: Duration.zero);
      expect(flushed, isFalse);
      expect(widget.writes, hasLength(1));
      widget.hold!.complete();
      await pending;
      expect(widget.writes, hasLength(2));
      expect(widget.writes.last.items.single.title, 'last');
      expect(widget.writes.last.accent, '#000009');
    },
  );

  test('hidden desktop sync is opt-in and stops when the tray and corner are disabled', () async {
    const hidden = SetForeground(false);
    const tray = SetForeground(false, backgroundSync: true);
    expect(hidden.syncInterval, isNull);
    expect(tray.syncInterval, const Duration(minutes: 15));
    expect(
      const SetForeground(true, backgroundSync: true).syncInterval,
      const Duration(seconds: 10),
    );
    final vault = TestVault();
    addTearDown(vault.dispose);
    final worker = await DataWorker.open(path: vault.path, key: vault.copyKey());
    addTearDown(worker.close);
    for (final state in [tray, hidden, const SetForeground(true), tray, hidden]) {
      await worker.send(state);
      expect((await worker.send(const GetStatus())).online, isFalse);
    }
  });

  testWidgets('a minimized Windows session stays on tray sync through lock and unlock', (
    tester,
  ) async {
    final host = WindowsHost(qa: 'test');
    final messenger = tester.binding.defaultBinaryMessenger;
    late MockStreamHandlerEventSink events;
    messenger.setMockStreamHandler(
      const EventChannel('app.prism.next/windows/events'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
        },
      ),
    );
    messenger.setMockMethodCallHandler(
      host.channel,
      (call) async => switch (call.method) {
        'window.isMaximized' => false,
        'reminders.precision' => 'exact',
        'reminders.receipts' => <Object>[],
        _ => null,
      },
    );
    final app = PhaseApp(tester, platform: host);
    try {
      await app.start(populated: false, preferences: {'trayEnabled': true});
      expect(app.library.visibility!.active, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await app.settle();
      expect(app.library.visibility!.backgroundSync, isTrue);
      events.success('lock');
      events.success('unlock');
      await app.settle();
      expect(app.library.visibility!.active, isFalse);
      expect(app.library.visibility!.backgroundSync, isTrue);
      await tester.runAsync(
        () => app.container.read(preferencesProvider.notifier).change(trayEnabled: false),
      );
      await app.settle();
      expect(app.library.visibility!.syncInterval, isNull);
      events.success('cornerShown');
      await app.settle();
      expect(app.library.visibility!.backgroundSync, isTrue);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await app.settle();
      await app.close();
    }
  });

  testWidgets('schedule editor starts opted in, saves false, and restores the per-item choice', (
    tester,
  ) async {
    final app = PhaseApp(tester);
    try {
      await app.start(populated: false);
      bool checked() =>
          tester.widget<PrismFilterChip>(find.widgetWithText(PrismFilterChip, '桌面小组件显示')).selected;
      await app.click(find.text('+ 添加'));
      expect(checked(), isTrue);
      await app.text(keyOf('schedule-title'), 'Schedule test');
      await app.click(find.text('桌面小组件显示'));
      expect(checked(), isFalse);
      await app.click(find.text('保存日程'));
      final action = (await app.request(const ListObjects('action'))).single as ActionObject;
      expect(action.data['widget'], false);
      expect(action.showOnWidget, isFalse);
      await app.click(find.text('Schedule test'));
      expect(checked(), isFalse);
    } finally {
      await app.close();
    }
  });

  testWidgets('exit waits for a pending OS write and publishes a final snapshot before closing', (
    tester,
  ) async {
    final host = _Host();
    final app = PhaseApp(tester, platform: host);
    final hold = Completer<void>();
    try {
      await app.start(populated: false, route: '/settings', online: true);
      expect(host.widget.pairing, [true]);
      host.widget.hold = hold;
      await app.request(
        const SaveEdits([
          Edit('action', {'title': 'last change', 'deadline': '2026-12-28'}, id: 'last-id'),
        ]),
      );
      await app.settle();
      final before = host.widget.writes.length;
      expect(host.widget.writes.last.items.single.title, 'last change');
      AppExitResponse? result;
      unawaited(
        tester.binding.handleRequestAppExit().then((response) {
          result = response;
        }),
      );
      await app.settle();
      expect(result, isNull);
      hold.complete();
      await app.settle();
      expect(result, AppExitResponse.exit);
      expect(host.widget.writes.length, greaterThan(before));
      expect(host.widget.writes.last.items.single.title, 'last change');
    } finally {
      if (!hold.isCompleted) hold.complete();
      await app.close();
    }
  });

  testWidgets('action changes publish while todayProvider is blocked on a pending read', (
    tester,
  ) async {
    final host = _Host();
    final app = PhaseApp(tester, platform: host);
    final barrier = Completer<void>();
    try {
      await app.start(populated: false, route: '/settings');
      expect(host.widget.pairing, [false]);
      final initial = app.container.read(todayProvider);
      app.library.loadDayBarrier = barrier.future;
      unawaited(app.container.read(todayProvider.notifier).refresh());
      for (final (fields, title, deleted, revision) in <(Json, String?, bool, int)>[
        (
          {
            'title': 'added',
            'start': boardTime.add(const Duration(hours: 1)).toUtc().toIso8601String(),
          },
          'added',
          false,
          0,
        ),
        ({'title': 'edited'}, 'edited', false, 1),
        ({'done': true}, null, false, 2),
        ({'done': false}, 'edited', false, 3),
        ({}, null, true, 4),
      ]) {
        final before = host.widget.writes.length;
        await app.request(
          SaveEdits([Edit('action', fields, id: 'entry-id', expected: revision, deleted: deleted)]),
        );
        await app.settle();
        expect(host.widget.writes.length, greaterThan(before));
        expect(host.widget.writes.last.items.firstOrNull?.title, title);
      }
      expect(app.container.read(todayProvider), same(initial));
    } finally {
      barrier.complete();
      await app.settle();
      await app.close();
    }
  });
}
