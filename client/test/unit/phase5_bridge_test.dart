import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/widget_snapshot.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/platform/reminder_bridge.dart';
import 'package:prism_client/platform/voice_bridge.dart';
import 'package:prism_client/platform/widget_bridge.dart';
import 'package:prism_client/platform/window_bridge.dart';

import '../helpers/vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bus = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const windows = MethodChannel('app.prism.next/windows');
  const android = MethodChannel('app.prism.next/android');
  const intents = EventChannel('app.prism.next/android/intents');
  const windowEvents = EventChannel('app.prism.next/windows/events');

  test('QA never resolves a real source on either platform without explicit opt-in', () async {
    final fixture = p.absolute('build', 'example', 'prism.sqlite');
    var calls = 0;
    bus.setMockMethodCallHandler(android, (m) async {
      calls++;
      expect(m.method, 'storage.legacyVaultPath');
      return fixture;
    });
    for (final host in [AndroidHost(qa: 'isolated'), WindowsHost(qa: 'isolated')]) {
      expect(await host.legacyVaultPath(), isNull);
    }
    for (final host in [
      AndroidHost(qa: 'isolated', legacyVault: fixture),
      WindowsHost(qa: 'isolated', legacyVault: fixture),
    ]) {
      expect(await host.legacyVaultPath(), fixture);
    }
    expect(calls, 0);
    expect(await AndroidHost().legacyVaultPath(), fixture);
    expect(calls, 1);
    expect(() => AndroidHost(legacyVault: fixture), throwsArgumentError);
    expect(() => WindowsHost(legacyVault: fixture), throwsArgumentError);
    expect(() => WindowsHost(qa: '../default'), throwsArgumentError);
    expect(() => WindowsHost(qa: 'qa', legacyVault: 'prism.sqlite'), throwsArgumentError);
    bus.setMockMethodCallHandler(windows, (m) async => p.dirname(fixture));
    await expectLater(WindowsHost(qa: 'isolated').privateDirectory(), throwsStateError);
  });

  test('Windows protects once and refuses to replace a missing or unreadable device key', () async {
    final vault = TestVault();
    addTearDown(vault.dispose);
    final profile = Directory(p.join(vault.folder.absolute.path, 'PrismNext-QA', 'isolated'));
    final envelope = testKey();
    var writes = 0;
    bus.setMockMethodCallHandler(windows, (message) async {
      if (message.method == 'storage.privateDirectory') return profile.path;
      final args = message.arguments as Map<Object?, Object?>;
      expect(args['entropy'], utf8.encode('prism.next.local.v2'));
      if (message.method == 'dpapi.protect') {
        writes++;
        expect(args['bytes'], hasLength(32));
        return envelope;
      }
      expect(message.method, 'dpapi.unprotect');
      throw PlatformException(code: 'unavailable');
    });
    final host = WindowsHost(qa: 'isolated');
    final key = await host.vault.getOrCreateMasterKey('prism.next.local.v2');
    expect(key, hasLength(32));
    key.fillRange(0, key.length, 0);
    final file = File(p.join(profile.path, 'vault.dpapi'));
    expect(file.readAsBytesSync(), envelope);
    File(p.join(profile.path, 'prism_v2.sqlite')).writeAsBytesSync([1]);
    await expectLater(
      host.vault.getOrCreateMasterKey('prism.next.local.v2'),
      throwsA(isA<PlatformException>()),
    );
    expect(file.readAsBytesSync(), envelope);
    file.deleteSync();
    await expectLater(host.vault.getOrCreateMasterKey('prism.next.local.v2'), throwsStateError);
    expect(writes, 1);
    expect(file.existsSync(), isFalse);
  });

  test('Android keystore responses become owned scrubbable buffers', () async {
    final bytes = testKey();
    final calls = <String>[];
    bus.setMockMethodCallHandler(android, (message) async {
      calls.add(message.method);
      return bytes.asUnmodifiableView();
    });
    final host = AndroidHost(qa: 'test');
    for (final key in [
      await host.vault.getOrCreateMasterKey('prism.next.local.v2'),
      await host.vault.unwrapLegacyKey(),
    ]) {
      expect(key, bytes);
      key.fillRange(0, key.length, 0);
      expect(key, everyElement(0));
    }
    expect(calls, ['keystore.getOrCreateMasterKey', 'keystore.unwrapLegacyKey']);
  });

  test('Windows uses only native window, privacy, widget commands', () async {
    final called = <String>[];
    bus.setMockMethodCallHandler(windows, (m) async {
      called.add(m.method);
      return m.method == 'window.isMaximized' ? true : null;
    });
    final host = WindowsHost(qa: 'test');
    final window = host.window;
    await window.minimize();
    await window.toggleMaximize();
    expect(await window.isMaximized(), isTrue);
    await window.setTitleBarRects([0, 0, 15, 15], [30, 0, 125, 14]);
    await window.startDrag();
    await window.setPrivacyPreview(true);
    await window.setTrayEnabled(true);
    await host.widget.setCornerVisible(true);
    await window.close();
    expect(called, [
      'window.minimize',
      'window.toggleMaximize',
      'window.isMaximized',
      'window.setTitleBarRects',
      'window.startDrag',
      'window.setPrivacyPreview',
      'window.setTrayEnabled',
      'widget.setCornerVisible',
      'window.close',
    ]);
  });

  test(
    'Windows lifecycle events preserve order, discard unknown messages and close cleanly',
    () async {
      bus.setMockStreamHandler(
        windowEvents,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            for (final event in [
              'capture',
              'voice',
              'unknown',
              'lock',
              'unlock',
              'flush',
              'exit',
            ]) {
              sink.success(event);
            }
            sink.endOfStream();
          },
        ),
      );
      expect(await WindowsHost(qa: 'test').window.intents.toList(), [
        WindowIntent.capture,
        WindowIntent.voice,
        WindowIntent.lock,
        WindowIntent.unlock,
        WindowIntent.flush,
        WindowIntent.exit,
      ]);
    },
  );

  test(
    'One Android subscription receives cold capture, allowlisted widget actions and shares',
    () async {
      final file = p.absolute('build', 'shared_inbox', 'shared-a.png');
      var listens = 0;
      bus.setMockStreamHandler(
        intents,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            listens++;
            sink.success({'capture': true});
            for (final action in [
              'today',
              'write',
              'voice',
              'ask_ai',
              'notes',
              '/notes/secret',
              false,
              null,
            ]) {
              sink.success({'type': 'widget_action', 'action': action});
            }
            sink.success({'type': 'unknown', 'action': 'voice'});
            sink.success({
              'type': 'share',
              'text': '合成分享',
              'files': [file, p.absolute('build', 'vault.dpapi'), 'relative.jpg'],
            });
            sink.endOfStream();
          },
        ),
      );
      final host = AndroidHost(qa: 'test');
      final capture = host.widget.capture.length;
      final actions = host.widget.actions.toList();
      final share = host.sharedContent.single;
      expect(await capture, 1);
      expect(await actions, WidgetLaunchAction.values);
      expect(await WindowsHost(qa: 'test').widget.actions.isEmpty, isTrue);
      final received = await share;
      expect(received.text, '合成分享');
      expect(received.files.map((f) => f.toFilePath()), [file]);
      expect(listens, 1);
    },
  );

  for (final host in [WindowsHost(qa: 'test'), AndroidHost(qa: 'test')]) {
    test('PCM events, real dBFS and detach on ${host.runtimeType}', () async {
      final calls = <String>[];
      var detached = false;
      bus.setMockStreamHandler(
        EventChannel('${host.channel.name}/audio'),
        MockStreamHandler.inline(
          onListen: (_, sink) => sink.success({'pcm': Uint8List(1280), 'decibels': -42.5}),
          onCancel: (_) => detached = true,
        ),
      );
      bus.setMockMethodCallHandler(host.channel, (m) async {
        calls.add(m.method);
        return null;
      });
      final pending = host.audio.frames.first;
      await host.audio.start();
      final sample = await pending;
      expect(sample.decibels, -42.5);
      expect(sample.pcm.length, 1280);
      await host.audio.stop();
      expect(calls, ['audio.start', 'audio.stop']);
      expect(detached, isTrue);
    });
  }

  test('Permission denial never forwards native diagnostic text', () async {
    bus.setMockMethodCallHandler(android, (m) async {
      throw PlatformException(code: 'permission_denied', message: 'privateCanary5716');
    });
    await expectLater(AndroidHost(qa: 'test').audio.start(), throwsA(AudioFailure.permission));
  });

  test('Alarm transport omits content, handles unknown precision and validates receipts', () async {
    final token = PrismIds.operationId().substring(3);
    final calls = <MethodCall>[];
    bus.setMockMethodCallHandler(android, (m) async {
      calls.add(m);
      return switch (m.method) {
        'reminders.precision' => 'not-supported',
        'reminders.schedule' => 'approximate',
        'reminders.receipts' => [
          {'id': 'r', 'token': token, 'deliveredAt': 2000000000000, 'status': 'delivered'},
          {'id': 'r', 'body': 'privateCanary5716'},
        ],
        _ => null,
      };
    });
    final reminders = AndroidHost(qa: 'test').reminders;
    expect(await reminders.precision(requestPermission: true), ReminderPrecision.unavailable);
    expect(await reminders.schedule('r', token, 1999999999000), ReminderPrecision.approximate);
    expect(calls.last.arguments, {'id': 'r', 'token': token, 'epochMs': 1999999999000});
    final receipt = (await reminders.receipts()).single;
    expect(receipt.id, 'r');
    expect(receipt.status, 'delivered');
    expect(receipt.epochMs, 2000000000000);
    await reminders.cancel('r');
    expect(calls.last.arguments, {'id': 'r'});
  });

  test('A public snapshot never forwards a raw object or body to the native host', () async {
    final now = DateTime.utc(2026, 12, 29, 9);
    final rows = [
      for (final kind in ['record', 'message', 'direction', 'action'])
        PrismObject.fromJson({
          'type': kind,
          'id': 'test-$kind',
          'author': 'user',
          'v': 1,
          'data': {
            'title': kind,
            'widget': true,
            'text': 'privateCanary5716',
            'start': now.add(const Duration(minutes: 5)).toIso8601String(),
          },
        }),
    ];
    final doc = WidgetSnapshot.today(rows, now: now, zone: 'UTC');
    final item = {
      'time': '09:05',
      'title': 'action',
      'startMs': now.add(const Duration(minutes: 5)).millisecondsSinceEpoch,
    };
    bus.setMockMethodCallHandler(windows, (call) async {
      expect(call.method, 'widget.publish');
      final map = call.arguments as Map<Object?, Object?>;
      expect(map.keys.toSet(), {'snapshot', 'dark'});
      expect(jsonDecode(map['snapshot']! as String), {
        'dark': true,
        'date': '2026-12-29',
        'days': {
          '2026-12-29': [item],
          for (final date in [
            '2026-12-30',
            '2026-12-31',
            '2027-01-01',
            '2027-01-02',
            '2027-01-03',
            '2027-01-04',
          ])
            date: <Object>[],
        },
        'items': [item],
        'direction': 'direction',
      });
      return null;
    });
    await WindowsHost(qa: 'test').widget.publish(doc, dark: true);
  });
}
