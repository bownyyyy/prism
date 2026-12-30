import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/widget_snapshot.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/objects.dart';
import '../helpers/phase2_app.dart';
import '../helpers/vault.dart';

void main() {
  test('only root routes can own a mobile dock', () {
    for (final route in [
      '/today',
      '/today?focus=1',
      '/notes',
      '/graph?id=selected',
      '/assistant',
      '/assistant?tab=chat&focus=1',
      '/assistant?tab=tasks',
    ]) {
      expect(Uri.parse(route).showMobileDock, isTrue, reason: route);
    }
    for (final route in [
      '/capture?voice=1',
      '/today?schedule=1',
      '/notes/write',
      '/notes/n',
      '/settings',
      '/collections',
      '/collections/c',
      '/views/v',
      '/topics/t',
      '/extensions',
      '/assistant?work=task',
      '/assistant?work=task&from=today',
    ]) {
      expect(Uri.parse(route).showMobileDock, isFalse, reason: route);
    }
  });

  test(
    'widget uses the most recent eligible note and direction without leaking IDs or metadata',
    () {
      const hidden = 'private-marker';
      final rows = [
        for (final hour in [6, 1, 3, 4, 2])
          object('action', 'action-id-$hour', {
            'title': 'appointment $hour',
            'text': hidden,
            'widget': true,
            'start': sampleNow.add(Duration(hours: hour)).toIso8601String(),
          }),
        for (final delta in [-1, 0, 168])
          object('action', 'excluded-$delta', {
            'title': hidden,
            'widget': true,
            'start': sampleNow.add(Duration(hours: delta)).toIso8601String(),
          }),
        object('direction', 'direction-id', {'widget': true, 'title': 'present', 'text': hidden}),
        object(
          'direction',
          'other-id',
          {'widget': true, 'title': hidden},
          other: {'updated': '2026-12-21T09:45:00+08:00'},
        ),
        object('record', 'chosen-id', {
          'title': '  A\r\n  B\t${'🌱' * 100}',
          'text': ' One\u0000 \u202etwo  ${'🌱' * 200}',
          'widget': true,
          'source': hidden,
          'quote': hidden,
          'private': hidden,
          'photo': hidden,
          'refs': [
            {'id': hidden, 'v': 1},
          ],
        }),
        object(
          'record',
          'older-id',
          {'widget': true, 'text': hidden},
          other: {'updated': '2026-12-20T00:00Z'},
        ),
        for (final kind in ['bot', 'local', 'gone', 'archived', 'unset', 'nonboolean'])
          object(
            'record',
            'excluded-$kind',
            {
              'title': hidden,
              'text': hidden,
              'widget': kind == 'nonboolean' ? 1 : kind != 'unset',
              'archived': kind == 'archived',
            },
            author: kind == 'bot' ? 'bot' : 'user',
            local: kind == 'local',
            deleted: kind == 'gone',
            other: {'updated': '2026-12-22T01:00Z'},
          ),
      ];
      final doc = WidgetSnapshot.today(
        rows,
        now: sampleNow,
        zone: 'UTC',
        theme: 'dark',
        accent: '#235c47',
      );
      final json = doc.toJson();
      expect(
        json.keys,
        unorderedEquals(['date', 'items', 'days', 'direction', 'note', 'theme', 'accent']),
      );
      expect(doc.items.map((a) => a.time), ['03:00', '04:00', '05:00', '06:00']);
      expect(doc.direction, 'present');
      expect(doc.accent, '#235C47');
      expect(doc.theme, 'dark');
      expect(doc.note!.title.runes, hasLength(80));
      expect(doc.note!.snippet.runes, hasLength(140));
      expect(doc.note!.title, startsWith('A B 🌱'));
      expect(doc.note!.snippet, startsWith('One two 🌱'));
      expect(json.mapAt('note')!.keys, unorderedEquals(['title', 'snippet']));
      final encoded = jsonEncode(json);
      expect(encoded, isNot(contains(hidden)));
      for (final o in rows) {
        expect(encoded, isNot(contains(o.id)));
      }
      final invalid = WidgetSnapshot.today(
        [],
        now: sampleNow,
        zone: 'UTC',
        theme: 'unsafe',
        accent: 'bad-string',
      );
      expect(invalid.toJson(), {
        'date': '2026-12-21',
        'days': {for (var d = 21; d <= 27; d++) '2026-12-$d': <Object>[]},
        'items': <Object>[],
        'direction': '',
        'theme': 'system',
        'accent': '#171716',
      });
    },
  );

  test('worker projection excludes blocked, conflicted, archived and private notes', () async {
    final vault = TestVault();
    addTearDown(vault.dispose);
    final dao = ObjectDao(EncryptedDb.open(vault.path, vault.copyKey()), Projection.android)
      ..initialize();
    try {
      dao.write(() {
        for (final id in ['denied', 'conflict', 'local', 'just', 'archive', 'good']) {
          final note = object(
            'record',
            id,
            {
              'widget': true,
              'text': id == 'good' ? 'safe body' : 'hidden',
              'just': id == 'just',
              'archived': id == 'archive',
            },
            local: id == 'local',
            other: {'updated': id == 'good' ? '2026-01-01T00:00Z' : sampleTime},
          );
          dao.putHead(note);
          if (id == 'conflict') dao.putConflict(note, null);
        }
        dao.putHead(
          object('policy', 'policy', {
            'rules': [
              {'id': 'denied', 'mode': 'denied'},
            ],
          }),
        );
      });
    } finally {
      dao.db.close();
    }
    final w = await DataWorker.open(
      path: vault.path,
      key: vault.copyKey(),
      projection: Projection.android,
    );
    addTearDown(w.close);
    final snapshot = await w.send(GetWidgetSnapshot(sampleNow, theme: 'light', accent: '#235C47'));
    expect(snapshot.toJson()['note'], {'title': '', 'snippet': 'safe body'});
    await w.send(const UpdateRecordMeta('good', 1, widget: false));
    expect((await w.send(GetWidgetSnapshot(sampleNow))).note, isNull);
  });

  testWidgets(
    'widget actions use the shared channel and re-publish on appearance and note opt-in',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final host = AndroidHost(qa: 'test');
      late MockStreamHandlerEventSink events;
      var listens = 0;
      final documents = <Json>[];
      messenger.setMockStreamHandler(
        const EventChannel('app.prism.next/android/intents'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            listens++;
            events = sink;
            sink.success({'type': 'widget_action', 'action': 'write'});
          },
        ),
      );
      messenger.setMockMethodCallHandler(host.channel, (m) async {
        if (m.method == 'widget.publish') {
          final args = m.arguments as Map<Object?, Object?>;
          documents.add(jsonDecode(args['snapshot']! as String) as Json);
        }
        return switch (m.method) {
          'reminders.precision' => 'exact',
          'reminders.receipts' => <Object>[],
          _ => null,
        };
      });
      final app = PhaseApp(tester, platform: host);
      try {
        await app.start(size: const Size(390, 844), populated: false);
        await app.settle();
        expect(app.path, '/notes/write');
        expect(find.byKey(const ValueKey('mobile-dock')), findsNothing);
        for (final (action, route) in [
          ('notes', '/notes'),
          ('ask_ai', '/assistant?tab=chat&focus=1'),
          ('/settings', '/assistant?tab=chat&focus=1'),
          ('today', '/today'),
        ]) {
          events.success({'type': 'widget_action', 'action': action});
          await app.settle();
          expect(app.path, route);
          if (action == 'ask_ai') {
            final input = find.descendant(
              of: find.byType(MainComposer),
              matching: find.byType(EditableText),
            );
            expect(tester.widget<EditableText>(input).focusNode.hasPrimaryFocus, isTrue);
            expect(tester.testTextInput.isVisible, isTrue);
            await app.text(input, '未发送的草稿');
            dismissEditor();
            await app.settle();
            expect(tester.testTextInput.isVisible, isFalse);
            events.success({'type': 'widget_action', 'action': 'ask_ai'});
            await app.settle();
            expect(tester.widget<EditableText>(input).controller.text, '未发送的草稿');
            expect(tester.testTextInput.isVisible, isTrue);
          }
        }
        expect(find.byKey(const ValueKey('mobile-dock')), findsOneWidget);
        await app.request(
          const SaveEdits([
            Edit('record', {
              'text': 'on the launcher',
              'expressed': sampleTime,
              'widget': true,
            }, id: 'private-id'),
          ]),
        );
        await app.settle();
        expect(documents.last['note'], {'title': '', 'snippet': 'on the launcher'});
        expect(jsonEncode(documents.last), isNot(contains('private-id')));
        await tester.runAsync(
          () => app.container
              .read(preferencesProvider.notifier)
              .change(mode: ThemeMode.dark, accent: PrismAccents.cobalt),
        );
        await app.settle();
        expect(documents.last['theme'], 'dark');
        expect(documents.last['accent'], '#60A5FA');
        await tester.runAsync(
          () => app.container.read(preferencesProvider.notifier).change(accent: PrismAccents.pine),
        );
        await app.settle();
        expect(documents.last['accent'], '#6FC2A0');
        await app.request(const UpdateRecordMeta('private-id', 1, widget: false));
        await app.settle();
        expect(documents.last['note'], isNull);
        events.success({'type': 'widget_action', 'action': 'voice'});
        await app.settle();
        expect(tester.widget<VoiceSheet>(find.byType(VoiceSheet)).autoDictate, isTrue);
        expect(app.path, '/today');
        expect(listens, 1);
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
