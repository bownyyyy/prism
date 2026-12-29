import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_omnibox.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase2_seed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  const phone = Size(390, 844);
  const mobile = TargetPlatform.android, desktop = TargetPlatform.windows;

  testWidgets(
    'Three Windows fields allow selected copy and paste without committing a partial IME',
    (tester) async {
      // In-memory clipboard channel. Tests never access the workstation's clipboard.
      final bus = tester.binding.defaultBinaryMessenger;
      String? clipboard;
      bus.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        switch (call.method) {
          case 'Clipboard.setData':
            clipboard = (call.arguments as Map<Object?, Object?>)['text'] as String?;
            return null;
          case 'Clipboard.hasStrings':
            return {'value': clipboard?.isNotEmpty == true};
          case 'Clipboard.getData':
            return {'text': clipboard};
          default:
            return null;
        }
      });
      final app = PhaseApp(tester);
      try {
        await app.start(populated: false);
        for (final path in ['/today', '/notes/write', '/notes']) {
          app.go(path);
          await app.settle();
          final field = switch (path) {
            '/today' => find.descendant(
              of: find.byType(PrismOmnibox),
              matching: find.byType(TextField),
            ),
            '/notes/write' => keyOf('write-body'),
            _ => find.descendant(of: keyOf('notes-query'), matching: find.byType(TextField)),
          };
          await tester.showKeyboard(field);
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: 'nihao',
              composing: TextRange(start: 0, end: 5),
              selection: TextSelection.collapsed(offset: 5),
            ),
          );
          await app.key(LogicalKeyboardKey.enter);
          expect(app.path, path);
          expect((await app.request(const GetStatus())).pending, 0);
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: '晴天读书',
              selection: TextSelection(baseOffset: 0, extentOffset: 2),
            ),
          );
          await app.settle();
          clipboard = null;
          await app.key(LogicalKeyboardKey.keyC);
          expect(clipboard, '晴天');
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(text: '晴天读书', selection: TextSelection.collapsed(offset: 4)),
          );
          await app.key(LogicalKeyboardKey.keyV);
          expect(tester.widget<TextField>(field).controller!.text, '晴天读书晴天');
        }
        expect((await app.request(const GetStatus())).pending, 0);
        expect((await app.request(const ListObjects('message'))), isEmpty);
        expect(app.library.network, 0);
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(desktop),
  );

  testWidgets(
    'The microphone permission wait never counts as recorded speech',
    (tester) async {
      final app = PhaseApp(tester);
      app.host.voice.readyImmediately = false;
      try {
        await app.start(route: '/capture?voice=1', size: phone, populated: false);
        await tester.pump(const Duration(seconds: 89));
        expect(find.text('00:00'), findsOneWidget);
        app.host.voice.say('');
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        expect(find.text('00:03'), findsOneWidget);
        app.host.voice.say('完成', done: true);
        await app.settle();
        await tester.pump(const Duration(seconds: 10));
        expect(find.text('00:03'), findsOneWidget);
        expect((await app.request(const GetStatus())).pending, 0);
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(mobile),
  );

  testWidgets(
    'Repeated capture launches keep one recoverable draft and never auto-submit',
    (tester) async {
      final app = PhaseApp(tester);
      try {
        await app.start(route: '/capture?voice=1', size: phone, populated: false);
        await app.settle();
        expect(find.byType(VoiceSheet), findsOneWidget);
        app.host.voice.say('先听写再编辑', db: 3.8);
        await app.settle();
        for (var i = 0; i < 3; i++) {
          app.go('/capture');
          await app.settle();
        }
        expect(find.byType(VoiceSheet, skipOffstage: false), findsOneWidget);
        expect(find.text('先听写再编辑'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await app.settle();
        expect(find.byType(VoiceSheet, skipOffstage: false), findsNothing);
        expect((await app.request(const GetDraft('voice:main')))?['text'], '先听写再编辑');
        expect((await app.request(const GetStatus())).pending, 0);
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(mobile),
  );

  testWidgets(
    'Settings show the migration date and cancel a local-only 1.3 alarm without exposing its token',
    (tester) async {
      final app = PhaseApp(tester);
      final token = PrismIds.operationId().substring(3);
      try {
        await app.start(
          route: '/settings?tab=devices',
          populated: false,
          seed: (path, key, projection) {
            final db = EncryptedDb.open(path, key);
            try {
              final dao = ObjectDao(db, projection);
              dao.write(() {
                dao.setMeta('legacy_migrated_at', boardTime.toUtc().toIso8601String());
                dao.sql.execute('INSERT INTO legacy_alarms VALUES(?,?,?,?)', [
                  'standalone',
                  boardTime.add(const Duration(hours: 2)).millisecondsSinceEpoch,
                  token,
                  'scheduled',
                ]);
              });
            } finally {
              db.close();
            }
          },
        );
        await app.settle();
        expect(find.textContaining('已从旧版加密库无损迁移'), findsOneWidget);
        expect(find.textContaining('17:08'), findsOneWidget);
        expect(find.textContaining(token), findsNothing);
        expect(find.text('旧版的本机提醒'), findsOneWidget);
        await app.click(find.text('取消提醒'));
        expect(find.text('旧版的本机提醒'), findsNothing);
        expect(await app.request(GetStandaloneAlarms(boardTime)), isEmpty);
        expect((await app.request(const GetStatus())).pending, 0);
        await app.restart(route: '/settings?tab=devices');
        expect(find.textContaining('已从旧版加密库无损迁移'), findsOneWidget);
        expect(find.text('取消提醒'), findsNothing);
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(desktop),
  );

  testWidgets(
    'Ten days of completed background work have no modal greeting or pending badge',
    (tester) async {
      final app = PhaseApp(tester);
      try {
        await app.start(
          populated: false,
          seed: (path, key, projection) {
            final db = EncryptedDb.open(path, key);
            try {
              final dao = ObjectDao(db, projection);
              dao.write(() {
                dao.setMeta(
                  'last_seen',
                  boardTime.subtract(const Duration(days: 10)).toIso8601String(),
                );
                for (var i = 0; i < 40; i++) {
                  final stamp = boardTime
                      .subtract(Duration(hours: i + 1))
                      .toUtc()
                      .toIso8601String();
                  dao.putHead(
                    PrismObject.fromJson({
                      'id': 'tidy-$i',
                      'v': 1,
                      'type': 'work',
                      'author': 'bot',
                      'created': stamp,
                      'updated': stamp,
                      'data': {
                        'title': '整理记录 $i',
                        'status': 'completed',
                        'conversationId': 'prism:main',
                      },
                    }),
                  );
                }
              });
            } finally {
              db.close();
            }
          },
        );
        await app.settle();
        expect((await app.request(const ListObjects('work'))), hasLength(40));
        expect(app.path, '/today');
        expect(app.container.read(needCountProvider), 0);
        // Each nested Navigator owns a transparent route barrier. Reject
        // obscuring popups and verify the actual composer accepts hits.
        expect(
          find.byWidgetPredicate((w) => w is ModalBarrier && (w.color?.a ?? 0) > 0),
          findsNothing,
        );
        expect(
          Navigator.of(tester.element(find.byType(PrismOmnibox)), rootNavigator: true).canPop(),
          isFalse,
        );
        expect(find.byType(PrismOmnibox).hitTestable(), findsOneWidget);
        expect(find.byType(Dialog), findsNothing);
        expect(find.byType(VoiceSheet), findsNothing);
        expect(find.textContaining('未读'), findsNothing);
        expect(find.textContaining('欢迎回来'), findsNothing);
        expect(find.byType(PrismOmnibox), findsOneWidget);
        expect((await app.request(const ListObjects('message'))), isEmpty);
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(desktop),
  );

  testWidgets(
    'Android cold events wait for both listeners, route to the editor and append warm text',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final host = AndroidHost(qa: 'test');
      late MockStreamHandlerEventSink events;
      messenger.setMockStreamHandler(
        const EventChannel('app.prism.next/android/intents'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            events = sink;
            sink.success({'type': 'share', 'text': '第一段', 'files': <String>[]});
          },
        ),
      );
      var cleanupCalls = 0;
      messenger.setMockMethodCallHandler(host.channel, (m) async {
        if (m.method == 'storage.consumeShare') cleanupCalls++;
        return switch (m.method) {
          'reminders.precision' => 'exact',
          'reminders.receipts' => <Object>[],
          _ => null,
        };
      });
      final app = PhaseApp(tester, platform: host);
      try {
        await app.start(size: phone, populated: false);
        await app.settle(loops: 10);
        expect(app.path, '/notes/write');
        expect(find.text('第一段'), findsOneWidget);
        events.success({'type': 'share', 'text': '第二段', 'files': <String>[]});
        await app.settle(loops: 10);
        expect(find.text('第一段\n第二段'), findsOneWidget);
        events.success({
          'type': 'share',
          'files': ['${app.vault.folder.absolute.path}/shared_inbox/shared-unavailable.png'],
        });
        await app.settle(loops: 10);
        expect(cleanupCalls, 1);
        expect(find.text('未能完整保存分享内容，请检查草稿与附件大小。'), findsOneWidget);
        events.error(code: 'share_unavailable');
        await app.settle();
        expect(find.text('无法接收分享，请检查图片格式与大小。'), findsOneWidget);
        for (final stage in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(stage);
        }
        await app.settle();
        final draft = await app.request(const GetDraft(DraftKeys.composer));
        expect(draft?['text'], '第一段\n第二段');
        expect((await app.request(const GetStatus())).pending, 0);
        for (final stage in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(stage);
        }
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(mobile),
  );

  testWidgets(
    'Rejected system privacy settings roll back the visible and persisted value',
    (tester) async {
      final host = WindowsHost(qa: 'test');
      final bus = tester.binding.defaultBinaryMessenger;
      final calls = <bool>[];
      bus.setMockStreamHandler(
        const EventChannel('app.prism.next/windows/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      bus.setMockMethodCallHandler(host.channel, (m) async {
        if (m.method == 'window.setPrivacyPreview') {
          final requested = m.arguments! as bool;
          calls.add(requested);
          if (requested) throw PlatformException(code: 'unavailable');
        }
        return switch (m.method) {
          'window.isMaximized' => false,
          'reminders.precision' => 'exact',
          'reminders.receipts' => <Object>[],
          _ => null,
        };
      });
      final app = PhaseApp(tester, platform: host);
      try {
        await app.start(route: '/settings', populated: false);
        expect(find.text('Android 截屏保护'), findsNothing);
        expect(find.text('系统托盘'), findsOneWidget);
        expect(find.text('桌角小窗'), findsOneWidget);
        expect(find.text('精确提醒'), findsOneWidget);
        await tester.runAsync(() async {
          await expectLater(
            app.container.read(preferencesProvider.notifier).change(thumbnailMask: true),
            throwsStateError,
          );
        });
        await app.settle();
        expect(calls, containsAllInOrder([false, true, false]));
        expect(app.container.read(preferencesProvider).thumbnailMask, isFalse);
        await app.restart(route: '/settings');
        expect(app.worker.boot.prefs['thumbnailMask'], isFalse);
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(desktop),
  );

  testWidgets(
    'Stop waits for the final recognition result and leaves it editable',
    (tester) async {
      final app = PhaseApp(tester);
      try {
        await app.start(route: '/capture?voice=1', size: phone, populated: false);
        await app.settle();
        app.host.voice.say('最后一个', db: -18.0);
        await app.settle();
        expect(find.text('最后一个'), findsOneWidget);
        final wave = find.bySemanticsLabel('停止听写');
        await tester.tap(wave.first);
        await app.settle();
        expect(app.host.voice.stops, 1);
        expect(find.text('正在收尾…'), findsOneWidget);
        app.host.voice.say('最后一个字', done: true);
        await app.settle();
        expect(find.text('最后一个字'), findsOneWidget);
        expect((await app.request(const GetDraft('voice:main')))?['text'], '最后一个字');
        expect((await app.request(const GetStatus())).pending, 0);
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(mobile),
  );
}
