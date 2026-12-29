import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/phase2_app.dart';
import '../helpers/vault.dart';

Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 400; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  fail('Controller did not reach the expected state');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Riverpod controllers against core/service.mjs in memory | pairing, private capture, FTS, recall, media, conflict, live feed and revoke',
    () async {
      final process = await Process.start(
        'node',
        ['--no-warnings', 'test/integration/core_fixture.mjs', '--chat'],
        includeParentEnvironment: false,
        environment: {
          'SystemRoot': Platform.environment['SystemRoot'] ?? '',
          'PATH': Platform.environment['PATH'] ?? '',
        },
      );
      final lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      final errors = process.stderr.transform(utf8.decoder).join();
      addTearDown(() async {
        process.stdin.writeln('close');
        await process.stdin.close();
        try {
          expect(
            await process.exitCode.timeout(const Duration(seconds: 10)),
            0,
            reason: await errors.timeout(const Duration(seconds: 1)),
          );
        } finally {
          await lines.cancel();
          process.kill();
        }
      });
      Future<Json> exchange([String? command]) async {
        if (command != null) process.stdin.writeln(command);
        expect(await lines.moveNext().timeout(const Duration(seconds: 12)), isTrue);
        return jsonDecode(lines.current) as Json;
      }

      Future<List<Json>> trace() async {
        final r = await exchange('trace');
        expect(
          r['leaked'],
          isFalse,
          reason: 'No private note, local query or unsent draft on the wire',
        );
        return r.list<Json>('trace');
      }

      Future<ProviderContainer> client(Projection projection) async {
        final vault = TestVault();
        addTearDown(vault.dispose);
        final worker = await DataWorker.open(
          path: vault.path,
          key: vault.copyKey(),
          projection: projection,
          allowLoopback: true,
        );
        addTearDown(worker.close);
        final app = ProviderContainer(
          overrides: [
            bootProvider.overrideWith((ref) async => worker),
            platformProvider.overrideWithValue(TestHost()),
            filesProvider.overrideWithValue(FixtureFiles()),
          ],
        );
        addTearDown(app.dispose);
        await app.read(bootProvider.future);
        app.read(liveFeedProvider);
        app.read(statusProvider);
        app.read(todayProvider);
        return app;
      }

      final hello = await exchange();
      final origin = hello.string('origin')!;
      expect(Uri.parse(origin).host, '127.0.0.1');
      final a = await client(Projection.desktop), b = await client(Projection.android);
      final left = a.read(libraryProvider), right = b.read(libraryProvider);
      final sync = a.read(syncEngineProvider), other = b.read(syncEngineProvider);
      final composer = a.read(captureProvider(DraftKeys.main));
      composer.update({'text': 'PRIVATE_CANARY', 'local': true});
      final local = await composer.submit(send: false);
      expect(local?.local, isTrue);
      expect((await left.request(const GetStatus())).pending, 0);
      composer.update({'text': 'DRAFT_CANARY'});
      final source = '${'开头 🌱 这里是段落。\n' * 800}河岸🌱晚风';
      await left.save(Edit('record', {'text': source}, id: 'shared'));
      final picture =
          'data:image/png;base64,${base64Encode(File('test/fixtures/phase2/river.png').readAsBytesSync())}';
      await left.save(
        Edit('record', {'text': '原来有一张图片', 'photo': picture, 'just': true}, id: 'photo'),
      );
      await sync.pair(origin, hello.string('code')!, 'Windows QA');
      final invite = await sync.invite();
      final id = await other.pair(origin, invite.code, 'Android QA');
      expect((await sync.devices()).where((d) => !d.revoked).length, 2);
      expect(await right.request(GetObject(local!.id)), isNull);
      expect((await right.request(const GetObject('shared')))?.text, source);
      await exchange('settle');
      await trace();
      final notes = b.read(notesProvider);
      notes.changeQuery('PRIVATE_CANARY');
      await until(() => !notes.busy);
      expect(notes.rows, isEmpty);
      notes.changeQuery('河岸🌱晚风');
      await until(() => !notes.busy);
      expect(notes.rows.single.passage!.extract(source), '河岸🌱晚风');
      notes.changeMode(true);
      expect(
        await trace(),
        isEmpty,
        reason: 'Local search, list and mode switch issue zero network requests',
      );
      await notes.submitMeaning();
      expect(notes.error, isNull);
      expect(notes.rows.single.passage!.extract(source), contains('河岸🌱晚风'));
      expect((await trace()).map((r) => r['url']), ['/api/recall']);
      final thin = await right.request(const GetObject('photo')) as RecordObject;
      expect(thin.deferred?.images, 1);
      const photos = GetNotePage(filter: NoteFilter.photo);
      const thumb = ReadMedia('photo', 1, localOnly: true);
      expect((await right.request(photos)).rows.single.cached, isFalse);
      expect((await right.request(thumb)).images, isEmpty);
      expect(await trace(), isEmpty, reason: 'An uncached thumbnail must not start a download.');
      expect((await right.request(const ReadMedia('photo', 1))).images.single, isNotEmpty);
      expect((await right.request(photos)).rows.single.cached, isTrue);
      expect((await right.request(thumb)).images.single, isNotEmpty);
      expect((await right.request(const ReadMedia('photo', 1))).images.single, isNotEmpty);
      await notes.edit(thin, '只修改正文', '不应改标题', true);
      await other.refresh();
      final media = await trace();
      expect(media.where((r) => r['url'] == '/api/media'), hasLength(1));
      expect(media.expand((r) => r.list<Json>('changes')).single, {
        'type': 'edit_record_text',
        'expected': 1,
        'fields': ['text', 'just'],
      });
      await sync.refresh();
      expect((await left.request(const GetMedia('photo', 2))).photo, picture);

      await left.save(const Edit('record', {'text': '电脑修改'}, id: 'shared', expected: 1));
      await right.save(const Edit('record', {'text': '手机修改'}, id: 'shared', expected: 1));
      await sync.refresh();
      await other.refresh();
      final conflict = (await right.request(const GetConflicts())).single;
      expect(conflict.local.text, '手机修改');
      expect(conflict.remote?.text, '电脑修改');
      await right.request(
        ResolveConflict(
          'shared',
          Resolution.mergeEdit,
          expectedRemote: conflict.remote!.v,
          fields: const {'text': '合并后的记录'},
        ),
      );
      await other.refresh();
      await sync.refresh();
      expect((await left.request(const GetObject('shared')))!.text, '合并后的记录');
      expect(await right.request(const GetConflicts()), isEmpty);

      await sync.foreground(true);
      await exchange('events');
      final phone = b.read(captureProvider(DraftKeys.main));
      phone.update({'text': '请确认这条合成测试消息。'});
      await phone.submit(send: true);
      await other.refresh();
      await exchange('delta');
      await until(() => a.read(liveFeedProvider).values.any((p) => p.text == '临时🌱预览'));
      expect((await left.request(const FindLocal('临时🌱', type: null))), isEmpty);
      final chat = conversationProvider((id: 'prism:main', offset: 0, anchor: null));
      final subscription = a.listen(chat, (_, _) {});
      await exchange('finish');
      await until(() => a.read(liveFeedProvider).isEmpty);
      await until(() => a.read(chat).valueOrNull?.messages.lastOrNull?.text == '持久化回答');
      expect(a.read(todayProvider).requireValue.day.messages, isEmpty);
      subscription.close();
      await sync.foreground(false);
      expect(await sync.revoke(id), isTrue);
      expect((await sync.devices()).singleWhere((d) => d.id == id).revoked, isTrue);
      await expectLater(
        other.refresh(),
        throwsA(isA<WorkerFailure>().having((e) => e.status, 'HTTP', 403)),
      );
      final seen = (await trace()).map((r) => r['url']);
      expect(seen, containsAll(['/api/events', '/api/revoke', '/api/sync']));
      expect((await left.request(const GetDraft(DraftKeys.main)))?['text'], 'DRAFT_CANARY');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
