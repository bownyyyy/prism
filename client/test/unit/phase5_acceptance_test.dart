import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:prism_client/core/clock.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/core/logger.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/widget_snapshot.dart';
import 'package:prism_client/platform/reminder_bridge.dart';
import 'package:prism_client/platform/widget_bridge.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/native_sync.dart';
import 'package:prism_client/state/session.dart';
import 'package:test/test.dart';

import '../helpers/vault.dart';

class _Alarms implements ReminderBridge {
  final attempts = <AlarmGeneration>[];
  final cancelled = <String>[];
  final posted = <ReminderReceipt>[];
  ReminderPrecision capability = ReminderPrecision.exact;
  bool fail = false, denyCancellation = false;
  @override
  Future<ReminderPrecision> precision({bool requestPermission = false}) async => capability;
  @override
  Future<List<ReminderReceipt>> receipts() async => [...posted];
  @override
  Future<ReminderPrecision> schedule(String id, String token, int epochMs) async {
    attempts.add((id: id, token: token, epochMs: epochMs));
    if (fail) throw StateError('Registration unavailable');
    return capability;
  }

  @override
  Future<void> cancel(String id) async {
    cancelled.add(id);
    if (denyCancellation) throw StateError('Cancellation unavailable');
  }

  void deliver(AlarmGeneration alarm, {String status = 'delivered'}) {
    posted.add((id: alarm.id, token: alarm.token, epochMs: alarm.epochMs, status: status));
  }
}

class _Widget extends WidgetBridge {
  final documents = <Json>[];
  @override
  Stream<void> get capture => const Stream.empty();
  @override
  Future<void> setCornerVisible(bool enabled) async {}
  @override
  Future<void> publish(WidgetSnapshot snapshot, {bool dark = false}) async {
    documents.add({...snapshot.toJson(), 'dark': dark});
  }
}

class _SlowLibrary extends Library {
  _SlowLibrary(super.worker);
  final release = Completer<void>();
  bool failNext = false;
  int commits = 0;
  @override
  Future<T> request<T>(DataRequest<T> request) async {
    if (request is SaveDraft) {
      commits++;
      if (commits == 1) await release.future;
      if (failNext) {
        failNext = false;
        throw StateError('Temporary storage failure');
      }
    }
    return super.request(request);
  }
}

void main() {
  final day = DateTime.utc(2026, 12, 29, 8);
  final future = day.add(const Duration(hours: 2));
  late TestVault vault;
  late DataWorker worker;
  late String device;
  late DateTime now;
  late PrismClock clock;

  Future<DataWorker> open() =>
      DataWorker.open(path: vault.path, key: vault.copyKey(), zone: 'UTC', allowLoopback: true);
  void seed(void Function(ObjectDao) mutation) {
    final db = EncryptedDb.open(vault.path, vault.copyKey());
    try {
      final dao = ObjectDao(db, Projection.desktop);
      dao.write(() => mutation(dao));
    } finally {
      db.close();
    }
  }

  void connect(HttpServer server, {DateTime? lastSeen}) {
    seed((dao) {
      dao.setMeta('server_url', Uri(scheme: 'http', host: '127.0.0.1', port: server.port).origin);
      dao.setMeta('device_token', PrismIds.operationId());
      if (lastSeen != null) dao.setMeta('last_seen', lastSeen.toIso8601String());
    });
  }

  Future<void> setupReminder() async {
    await worker.send(
      SaveEdits([
        Edit('action', {
          'title': 'privateCanary5716',
          'start': future.toIso8601String(),
          'end': future.add(const Duration(hours: 1)).toIso8601String(),
        }, id: 'a'),
        Edit('reminder', {
          'targetId': 'a',
          'deviceId': device,
          'status': 'pending',
          'at': future.toIso8601String(),
        }, id: 'r'),
      ]),
    );
  }

  setUp(() async {
    vault = TestVault();
    now = day;
    clock = PrismClock(zoneId: 'UTC', now: () => now);
    worker = await open();
    device = (await worker.send(const GetStatus())).deviceId;
  });
  tearDown(() async {
    await worker.close();
    vault.dispose();
  });

  test('Paired loopback spy observes zero HTTP for local create, edit, drafts and FTS', () async {
    await worker.close();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final calls = <String>[];
    final spy = <String>[];
    final listening = Completer<void>();
    final release = Completer<void>();
    const secret = '仅本机金丝雀';
    bool leaked = false, measuring = false;
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      final method = request.uri.path;
      calls.add(method);
      if (measuring) spy.add(method);
      leaked |= body.contains(secret) || body.contains('draftRecovery_') || body.contains('窗边路灯');
      final reply = request.response;
      if (method == '/api/events') {
        reply.headers.contentType = ContentType('application', 'x-ndjson');
        reply.bufferOutput = false;
        reply.write('\n');
        await reply.flush();
        if (!listening.isCompleted) listening.complete();
        await release.future;
      } else if (method == '/api/sync') {
        reply.headers.contentType = ContentType.json;
        reply.write(
          jsonEncode({
            'cursor': 0,
            'rows': <Object>[],
            'purges': <Object>[],
            'purgeAfter': '',
            'more': false,
          }),
        );
      } else {
        reply.statusCode = 400;
      }
      await reply.close();
    });
    try {
      connect(server);
      worker = await open();
      await worker.send(const SetForeground(true));
      await listening.future.timeout(const Duration(seconds: 5));
      await worker.send(const SyncLibrary());
      expect(calls, containsAll(['/api/sync', '/api/events']));
      expect((await worker.send(const GetStatus())).online, isTrue);
      measuring = true;
      await worker.send(
        const SaveEdits([
          Edit('record', {'text': secret}, local: true, id: 'hidden'),
        ]),
      );
      await worker.send(
        const SaveEdits([
          Edit('record', {'text': '$secret 窗边路灯'}, id: 'hidden', expected: 1, local: true),
        ]),
      );
      for (var i = 0; i < 28; i++) {
        await worker.send(SaveDraft(DraftKeys.main, {'text': 'draftRecovery_$i'}));
      }
      expect(await worker.send(const FindLocal('窗边路灯')), hasLength(1));
      await Future<void>.delayed(const Duration(milliseconds: 380));
      expect((await worker.send(const GetStatus())).pending, 0);
      expect(spy, isEmpty);
      expect(leaked, isFalse);
      await worker.send(const SetForeground(false));
      await worker.close();
      worker = await open();
      expect(worker.boot.draft?['text'], 'draftRecovery_27');
      expect((await worker.send(const GetObject('hidden')))!.local, isTrue);
    } finally {
      release.complete();
      await server.close(force: true);
    }
  });

  test(
    'A ten-day return ingests 40 server items without unread work, greetings or old alarms',
    () async {
      final old = day.subtract(const Duration(days: 10));
      await worker.close();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sent = <bool>[];
      server.listen((request) async {
        final message = jsonDecode(await utf8.decoder.bind(request).join()) as Json;
        sent.add(message.containsKey('command'));
        final rows = <Object>[];
        void add(String type, String id, String author, Json data, DateTime stamp) {
          rows.add([
            'rev/$id/1',
            {
              'id': id,
              'type': type,
              'v': 1,
              'author': author,
              'created': stamp.toIso8601String(),
              'updated': stamp.toIso8601String(),
              'data': data,
            },
          ]);
        }

        for (var i = 0; i < 40; i++) {
          final date = old.add(Duration(hours: i + 1));
          add('record', 'incoming-$i', 'user', {'text': '收到整理 $i'}, date);
          add('work', 'tidy-$i', 'bot', {'title': '归档 $i', 'status': 'completed'}, date);
          add('reminder', 'old-$i', 'user', {
            'deviceId': device,
            'status': 'scheduled',
            'at': date.toIso8601String(),
          }, date);
        }
        add('reminder', 'agreed', 'user', {
          'deviceId': device,
          'status': 'scheduled',
          'at': future.toIso8601String(),
        }, day);
        add('reminder', 'other', 'user', {
          'deviceId': 'other-device',
          'status': 'pending',
          'at': future.toIso8601String(),
        }, day);
        add('reminder', 'suggested', 'bot', {
          'deviceId': device,
          'status': 'pending',
          'at': future.toIso8601String(),
        }, day);
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'cursor': rows.length,
            'rows': rows,
            'purges': <Object>[],
            'purgeAfter': '',
            'more': false,
          }),
        );
        await request.response.close();
      });
      try {
        connect(server, lastSeen: old);
        worker = await open();
        await worker.send(const SyncLibrary());
        expect(sent, [false]);
        final home = await worker.send(LoadDay(now));
        expect(home.day.questions, 0);
        expect(home.day.messages, isEmpty);
        expect((await worker.send(const ListObjects('record'))).length, 40);
        expect((await worker.send(const GetStatus())).pending, 0);
        final bridge = _Alarms();
        final reconciler = ReminderReconciler(Library(worker), bridge, clock);
        addTearDown(reconciler.dispose);
        await reconciler.refresh();
        await reconciler.refresh();
        final once = bridge.attempts.single;
        expect(once.id, 'agreed');
        expect(once.epochMs, future.millisecondsSinceEpoch);
        now = future;
        bridge.deliver(once);
        bridge.deliver(once);
        await reconciler.refresh(force: true);
        await reconciler.refresh(force: true);
        expect(bridge.attempts, hasLength(1));
        expect(bridge.cancelled, isEmpty);
        await worker.close();
        worker = await open();
        final resumed = await worker.send(ReconcileReminders(now, const [], force: true));
        expect(resumed.schedule, isEmpty);
        expect((await worker.send(const GetStatus())).pending, 0);
      } finally {
        await server.close(force: true);
      }
    },
  );

  test('An edited appointment rotates its token and ignores stale delivery', () async {
    await setupReminder();
    final bridge = _Alarms();
    final reconciler = ReminderReconciler(Library(worker), bridge, clock);
    addTearDown(reconciler.dispose);
    await reconciler.refresh();
    final old = bridge.attempts.single;
    expect(old.token, matches(RegExp(r'^[0-9a-f]{32}$')));
    final adjusted = future.subtract(const Duration(minutes: 15));
    await worker.send(
      SaveEdits([
        Edit('reminder', {'at': adjusted.toIso8601String()}, id: 'r', expected: 1),
      ]),
    );
    bridge.deliver(old);
    await reconciler.refresh();
    final fresh = bridge.attempts.last;
    expect(fresh.token, isNot(old.token));
    expect(fresh.epochMs, adjusted.millisecondsSinceEpoch);
    await reconciler.refresh(force: true);
    expect(bridge.attempts.last, fresh);
    bridge.deliver(fresh, status: 'unknown');
    await reconciler.refresh();
    expect((await worker.send(LoadDay(now))).reminders, isEmpty);
    bridge.deliver(fresh);
    await reconciler.refresh(force: true);
    expect(bridge.attempts, hasLength(3));
    await worker.close();
    seed((dao) {
      final entry = dao.meta<Json>('device_alarm_generations')!.mapAt('r')!;
      expect(entry['state'], 'delivered');
      expect(entry['at'], adjusted.millisecondsSinceEpoch);
    });
  });

  test(
    'Registration retries, permission downgrade, target completion and cancellation retry',
    () async {
      await setupReminder();
      final bridge = _Alarms()..fail = true;
      final controller = ReminderReconciler(Library(worker), bridge, clock);
      addTearDown(controller.dispose);
      var status = ReminderPrecision.exact;
      controller.addListener((s) => status = s);
      await controller.refresh();
      expect(status, ReminderPrecision.unavailable);
      final generation = bridge.attempts.single;
      bridge.fail = false;
      await controller.refresh();
      expect(status, ReminderPrecision.exact);
      expect(bridge.attempts.last, generation);
      await controller.refresh();
      expect(bridge.attempts, hasLength(2));
      bridge.capability = ReminderPrecision.approximate;
      await controller.refresh();
      expect(status, ReminderPrecision.approximate);
      expect((await worker.send(LoadDay(now))).reminders.single.status, 'approximate');
      await worker.send(
        const SaveEdits([
          Edit('action', {'done': true}, id: 'a', expected: 1),
        ]),
      );
      bridge.denyCancellation = true;
      await controller.refresh();
      expect(status, ReminderPrecision.unavailable);
      bridge.denyCancellation = false;
      await controller.refresh();
      await controller.refresh();
      expect(bridge.cancelled, ['r', 'r']);
      expect(bridge.attempts, hasLength(3));
    },
  );

  test('A legacy one-shot generation survives restart and reconciles a late OS receipt', () async {
    await worker.close();
    final token = PrismIds.operationId().substring(3);
    seed(
      (dao) => dao.sql.execute('INSERT INTO legacy_alarms VALUES(?,?,?,?)', [
        'legacy',
        future.millisecondsSinceEpoch,
        token,
        'scheduled',
      ]),
    );
    worker = await open();
    final plan = await worker.send(ReconcileReminders(now, const []));
    final item = plan.schedule.single;
    expect(item.token, token);
    await worker.send(RecordAlarmResults({token: ReminderPrecision.exact}, const {}));
    await worker.close();
    worker = await open();
    expect(
      (await worker.send(ReconcileReminders(now, const [], force: true))).schedule.single,
      item,
    );
    final bridge = _Alarms()..deliver(item, status: 'unknown');
    now = future;
    await worker.send(ReconcileReminders(now, bridge.posted));
    bridge.deliver(item);
    await worker.send(ReconcileReminders(now, bridge.posted));
    await worker.close();
    seed((dao) {
      expect(dao.sql.select('SELECT status FROM legacy_alarms').single['status'], 'delivered');
    });
  });

  test('An imported action alarm is superseded only by a reminder for this device', () async {
    await worker.send(
      SaveEdits([
        Edit('action', {'title': '本机提醒测试', 'start': future.toIso8601String()}, id: 'a'),
      ]),
    );
    await worker.close();
    // A remote device's reminder can arrive from sync, never via a local save.
    seed(
      (dao) => dao.putHead(
        PrismObject.fromJson({
          'type': 'reminder',
          'id': 'foreign',
          'author': 'user',
          'v': 1,
          'data': {
            'targetId': 'a',
            'deviceId': 'another-device',
            'status': 'pending',
            'at': future.toIso8601String(),
          },
        }),
      ),
    );
    seed(
      (dao) => dao.sql.execute('INSERT INTO legacy_alarms VALUES(?,?,?,?)', [
        'action:a',
        future.millisecondsSinceEpoch,
        PrismIds.operationId().substring(3),
        'scheduled',
      ]),
    );
    worker = await open();
    final bridge = _Alarms();
    final controller = ReminderReconciler(Library(worker), bridge, clock);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(bridge.attempts.single.id, 'action:a');
    expect((await worker.send(GetStandaloneAlarms(now))).single.id, 'action:a');
    await worker.send(
      SaveEdits([
        Edit('reminder', {
          'targetId': 'a',
          'deviceId': device,
          'status': 'pending',
          'at': future.subtract(const Duration(minutes: 5)).toIso8601String(),
        }, id: 'current'),
      ]),
    );
    await controller.refresh();
    await controller.refresh();
    expect(bridge.cancelled, ['action:a']);
    expect(bridge.attempts.map((e) => e.id), ['action:a', 'current']);
    expect(await worker.send(GetStandaloneAlarms(now)), isEmpty);
    await worker.close();
    worker = await open();
    final result = await worker.send(ReconcileReminders(now, const [], force: true));
    expect(result.schedule.single.id, 'current');
  });

  test('An independent 1.3 alarm can be cancelled locally with a stale-time guard', () async {
    await worker.close();
    seed(
      (dao) => dao.sql.execute('INSERT INTO legacy_alarms VALUES(?,?,?,?)', [
        'standalone',
        future.millisecondsSinceEpoch,
        PrismIds.operationId().substring(3),
        'scheduled',
      ]),
    );
    worker = await open();
    final bridge = _Alarms();
    final controller = ReminderReconciler(Library(worker), bridge, clock);
    addTearDown(controller.dispose);
    await controller.refresh();
    final item = (await worker.send(GetStandaloneAlarms(now))).single;
    await expectLater(
      worker.send(CancelStandaloneAlarm((id: item.id, at: item.at + 1))),
      throwsA(isA<WorkerFailure>()),
    );
    expect(await worker.send(GetStandaloneAlarms(now)), [item]);
    await worker.send(CancelStandaloneAlarm(item));
    await controller.refresh();
    expect(await worker.send(GetStandaloneAlarms(now)), isEmpty);
    expect(bridge.cancelled, [item.id]);
    expect((await worker.send(const GetStatus())).pending, 0);
    await worker.close();
    worker = await open();
    expect((await worker.send(ReconcileReminders(now, const [], force: true))).schedule, isEmpty);
  });

  test('Public widget omits past, skipped, policy-denied, local and unselected rows', () async {
    final widget = _Widget();
    final publisher = WidgetPublisher(Library(worker), widget, clock);
    addTearDown(publisher.dispose);
    const body = 'privateCanary5716';
    await worker.send(
      SaveEdits([
        for (var i = 0; i < 8; i++)
          Edit('action', {
            'title': '预约 $i',
            'start': day.add(Duration(minutes: i)).toIso8601String(),
            'widget': i != 1,
            'done': i == 2,
            'skipped': i == 3,
            'text': body,
          }, id: 'a-$i'),
        const Edit('direction', {'widget': true, 'title': '长期方向', 'text': body}, id: 'd'),
        const Edit('policy', {
          'rules': [
            {'id': 'a-4', 'mode': 'denied'},
          ],
        }, id: 'policy'),
        const Edit('message', {
          'widget': true,
          'title': body,
          'text': body,
          'role': 'user',
          'conversationId': 'prism:main',
        }),
      ]),
    );
    await worker.send(
      SaveEdits([
        Edit(
          'action',
          {
            'title': body,
            'start': day.add(const Duration(minutes: 1)).toIso8601String(),
            'widget': true,
          },
          id: 'local-a',
          local: true,
        ),
      ]),
    );
    await publisher.refresh(dark: true, theme: 'dark', accent: '#60a5fa');
    final emptyDays = {
      for (var i = 0; i < 7; i++)
        day.add(Duration(days: i)).toIso8601String().substring(0, 10): <Object>[],
    };
    expect(widget.documents.single, {
      'date': '2026-12-29',
      'days': {...emptyDays, '2026-12-29': widget.documents.single['items']},
      'items': [
        for (final i in [5, 6, 7])
          {
            'time': '08:0$i',
            'title': '预约 $i',
            'startMs': day.add(Duration(minutes: i)).millisecondsSinceEpoch,
          },
      ],
      'direction': '长期方向',
      'theme': 'dark',
      'accent': '#60A5FA',
      'dark': true,
    });
    await worker.send(
      const SaveEdits([
        Edit('direction', {'widget': false}, id: 'd', expected: 1),
        Edit('policy', {'default': 'denied'}, id: 'policy', expected: 1),
      ]),
    );
    await publisher.refresh(dark: false);
    expect(widget.documents.last, {
      'date': '2026-12-29',
      'days': emptyDays,
      'items': <Object>[],
      'direction': '',
      'dark': false,
      'theme': 'system',
      'accent': '#171716',
    });
    expect(jsonEncode(widget.documents), isNot(contains(body)));
  });

  test('128 edits coalesce, flush the last revision and never recreate a sent draft', () async {
    final library = _SlowLibrary(worker);
    final input = CaptureController(DraftKeys.main, library, const FileAccess());
    addTearDown(input.dispose);
    for (var i = 1; i <= 128; i++) {
      input.update({'text': '字' * i});
    }
    expect(input.writing, isTrue);
    expect(library.commits, 1);
    final saved = input.ensureSaved();
    library.release.complete();
    await saved;
    expect(library.commits, 2);
    expect((await worker.send(const GetDraft(DraftKeys.main)))?['text'], '字' * 128);
    library.failNext = true;
    input.update({'text': '最后一行'});
    await input.ensureSaved();
    await library.flushDrafts();
    expect((await worker.send(const GetDraft(DraftKeys.main)))?['text'], '最后一行');
    for (var i = 0; i < 45; i++) {
      input.update({'text': '新稿 $i'});
    }
    final submitted = await input.submit(send: true);
    expect(submitted!.text, '新稿 44');
    await library.flushDrafts();
    expect(await worker.send(const GetDraft(DraftKeys.main)), isNull);
    await worker.close();
    worker = await open();
    expect(worker.boot.draft, isNull);
    expect((await worker.send(const ListObjects('message'))).single.text, '新稿 44');
  });

  test('Regular log schema suppresses exception text, full prompts and device tokens', () {
    final lines = <String>[];
    final logger = PrismLogger(sink: lines.add, clock: clock);
    final token = PrismIds.operationId();
    for (final event in PrismEvent.values) {
      logger.record(
        event,
        elapsed: const Duration(milliseconds: 73),
        error: StateError('privateCanary5716 prompt-canary $token'),
      );
    }
    for (final line in lines) {
      final data = jsonDecode(line) as Json;
      expect(data.keys.toSet(), {'at', 'event', 'error', 'elapsedMs'});
      expect(data['error'], '[redacted]');
      expect(line, isNot(contains(token)));
      expect(line, isNot(contains('Canary')));
      expect(line, isNot(contains('prompt')));
    }
  });
}
