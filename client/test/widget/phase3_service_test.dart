import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/assistant/permissions.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase3_app.dart';
import '../helpers/vault.dart';

class _Service {
  late final Process process;
  late final StreamIterator<String> lines;
  late final Future<String> errors;
  late final DataWorker other;
  final second = TestVault();

  Future<Json> message([String? line]) async {
    if (line != null) process.stdin.writeln(line);
    if (!await lines.moveNext().timeout(const Duration(seconds: 15))) {
      throw StateError('Service stopped');
    }
    return jsonDecode(lines.current) as Json;
  }

  Future<void> open(PhaseApp app) async {
    process = await Process.start(
      'node',
      ['--no-warnings', 'test/integration/phase3_service.mjs'],
      includeParentEnvironment: false,
      environment: {
        'SystemRoot': Platform.environment['SystemRoot'] ?? '',
        'PATH': Platform.environment['PATH'] ?? '',
      },
    );
    lines = StreamIterator(process.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    errors = process.stderr.transform(utf8.decoder).join();
    final hello = await message();
    final origin = hello.string('origin')!;
    expect(Uri.parse(origin).host, '127.0.0.1');
    await app.worker.send(const SetForeground(false));
    await app.worker.send(PairDevice(origin, hello.string('code')!, 'Windows QA'));
    final invitation = await app.worker.send(const CreateInvite());
    other = await DataWorker.open(
      path: second.path,
      key: second.copyKey(),
      projection: Projection.android,
      allowLoopback: true,
    );
    await other.send(PairDevice(origin, invitation.code, 'Android QA'));
  }

  Future<void> close() async {
    try {
      await other.close();
    } finally {
      second.dispose();
      process.stdin.writeln('close');
      await process.stdin.close();
      try {
        final status = await process.exitCode.timeout(const Duration(seconds: 12));
        expect(status, 0, reason: await errors);
      } finally {
        await lines.cancel();
        process.kill();
      }
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  void live(
    String name,
    Future<void> Function(PhaseApp, WidgetTester, _Service) run, {
    bool mobile = false,
  }) {
    testWidgets(
      name,
      (t) async {
        final a = PhaseApp(t, allowLoopback: true);
        final fixture = _Service();
        try {
          await a.start(
            route: mobile ? '/assistant?tab=tasks' : '/assistant?work=race',
            size: mobile ? const Size(390, 844) : const Size(1280, 800),
            populated: false,
          );
          await t.runAsync(() => fixture.open(a));
          await a.settle(loops: 9);
          await run(a, t, fixture);
        } finally {
          await a.close();
          await t.runAsync(fixture.close);
        }
      },
      variant: TargetPlatformVariant.only(mobile ? TargetPlatform.android : TargetPlatform.windows),
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  live(
    '05 core/service.mjs | other device changes question then answers, version draft never copied',
    (a, t, s) async {
      expect(find.textContaining('分享需要几分钟'), findsWidgets);
      await a.text(fieldWithin('reply-field'), 'DRAFT_CANARY v2');
      expect((await a.request(const GetDraft('work:race:v2:reply')))?['text'], 'DRAFT_CANARY v2');
      await t.runAsync(() async {
        await s.message('update');
        await a.worker.send(const SyncLibrary());
        await s.other.send(const SyncLibrary());
      });
      await a.settle();
      expect(find.textContaining('想留几分钟提问'), findsWidgets);
      expect(find.text('问题已更新，请查看最新'), findsOneWidget);
      expect(find.text('DRAFT_CANARY v2'), findsNothing);
      expect(t.widget<TextField>(fieldWithin('reply-field')).controller!.text, isEmpty);
      expect(await a.request(const GetDraft('work:race:v3:reply')), isNull);
      await a.click(keyOf('older-drafts'));
      expect(find.text('DRAFT_CANARY v2'), findsOneWidget);
      await a.text(fieldWithin('reply-field'), 'DRAFT_CANARY v3');
      await t.runAsync(() async {
        await s.other.send(const ControlWork('race', 3, WorkAction.reply, text: '三分钟'));
        await s.other.send(const SyncLibrary());
        await a.worker.send(const SyncLibrary());
        await expectLater(
          a.worker.send(const ControlWork('race', 3, WorkAction.reply, text: '错过时机')),
          throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', FailureCode.stale)),
        );
      });
      await a.settle();
      expect(find.text('问题已更新，请查看最新'), findsOneWidget);
      expect(keyOf('reply-field'), findsNothing);
      expect(keyOf('work-send'), findsNothing);
      final current = await a.request(const LoadTask('race'));
      expect(current!.work.v, greaterThan(3));
      expect(
        current.older.map((d) => d.text),
        unorderedEquals(['DRAFT_CANARY v2', 'DRAFT_CANARY v3']),
      );
      expect(a.container.read(needCountProvider), 1);
      final report = (await t.runAsync(() => s.message('report')))!;
      expect(report['leaked'], isFalse);
      expect(report['replies'], 1);
      final submitted = report.list<Json>('changes').where((c) => c['type'] == 'control').single;
      expect(submitted['expected'], 3);
      expect(submitted['version'], 3);
    },
  );
  live(
    '05 core/service.mjs | simultaneous offline answers preserve rejected submission separately',
    (a, t, s) async {
      a.go('/assistant?work=concurrent');
      await a.settle();
      await a.text(fieldWithin('reply-field'), '电脑尚未提交的答案');
      await a.click(keyOf('work-send'));
      expect((await a.request(const GetStatus())).pending, 1);
      await t.runAsync(() async {
        await s.other.send(const ControlWork('concurrent', 1, WorkAction.reply, text: '手机的答案'));
        await s.other.send(const SyncLibrary());
        await a.worker.send(const SyncLibrary());
      });
      await a.settle();
      final detail = await a.request(const LoadTask('concurrent'));
      expect(detail!.pending, isFalse);
      expect(detail.work.v, greaterThan(1));
      expect(detail.older.single.text, '电脑尚未提交的答案');
      expect(find.text('问题已更新，请查看最新'), findsOneWidget);
      await a.click(keyOf('older-drafts'));
      expect(find.text('电脑尚未提交的答案'), findsOneWidget);
      expect(keyOf('reply-field'), findsNothing);
      expect((await t.runAsync(() => s.message('report')))!['replies'], 1);
    },
  );
  live(
    '05 core/service.mjs | mobile queue isolates a remote answer before presenting the next question',
    (a, t, s) async {
      final queue = await a.request(LoadQueue(DateTime.now()));
      final work = queue[WorkTier.ask]!.rows.first;
      final next = queue[WorkTier.ask]!.rows.last;
      expect(work.id, isNot(next.id));
      expect(find.textContaining(work.question!), findsWidgets);
      await a.text(fieldWithin('reply-field'), 'DRAFT_CANARY mobile');
      await t.runAsync(() async {
        await s.other.send(ControlWork(work.id, work.v, WorkAction.reply, text: '另一端已答复'));
        await s.other.send(const SyncLibrary());
        await a.worker.send(const SyncLibrary());
      });
      await a.settle(loops: 9);
      expect(a.container.read(needCountProvider), 1);
      expect(find.text('问题已更新，请查看最新'), findsOneWidget);
      expect(find.textContaining(next.question!), findsOneWidget);
      expect(t.widget<TextField>(fieldWithin('reply-field')).controller!.text, isEmpty);
      await a.click(keyOf('older-drafts'));
      expect(find.text('DRAFT_CANARY mobile'), findsOneWidget);
      expect((await t.runAsync(() => s.message('report')))!['leaked'], isFalse);
    },
    mobile: true,
  );
  live('04 core/service.mjs | link, reject, reload and remote suppression on both projections', (
    a,
    t,
    s,
  ) async {
    const from = SourceRef('root', v: 1), to = SourceRef('note', v: 1);
    final link = await a.request(const LinkObjects(from, to, 'related_to', reason: '本人核对原件'));
    await a.request(const SyncLibrary());
    await t.runAsync(() async {
      await s.other.send(const SyncLibrary());
      expect((await s.other.send(const GetNeighborhood('root'))).count, 1);
      await s.other.send(
        SaveEdits([
          Edit('relation', const {'status': 'rejected'}, id: link.id, expected: 1),
        ]),
      );
      await s.other.send(const SyncLibrary());
    });
    await a.request(const SyncLibrary());
    a.go('/graph?id=root');
    await a.settle();
    expect((await a.request(GetObject(link.id)))?.status, 'rejected');
    expect((await a.request(const GetNeighborhood('root'))).groups, isEmpty);
    expect((await t.runAsync(() => s.message('report')))!['rejected'], 1);
    await a.restart(route: '/graph?id=root');
    expect((await a.request(const GetNeighborhood('root'))).count, 0);
    expect(keyOf('node-${link.id}'), findsNothing);
    await t.runAsync(() async {
      await expectLater(
        a.worker.send(const LinkObjects(to, from, 'related_to')),
        throwsA(isA<WorkerFailure>()),
      );
    });
  });
  live(
    '06 core/service.mjs | tighten policy immediately, sync local graph filter and unknown fields',
    (a, t, s) async {
      await a.request(
        const LinkObjects(SourceRef('root', v: 1), SourceRef('note', v: 1), 'answers'),
      );
      await a.request(const SyncLibrary());
      a.go('/graph?id=root');
      await a.settle();
      expect(find.text('关联原文'), findsWidgets);
      await a.request(
        const SaveEdits([
          Edit('policy', {
            'rules': [
              {'id': 'note', 'mode': 'no_analysis'},
            ],
            'disabledTools': ['search_memory'],
            'background': true,
            'other': {'newer': true},
          }, id: 'policy'),
        ]),
      );
      await a.settle();
      expect(find.text('关联原文'), findsNothing);
      expect((await a.request(const GetStatus())).pending, 1);
      await a.request(const SyncLibrary());
      await t.runAsync(() async {
        await s.other.send(const SyncLibrary());
        expect((await s.other.send(const GetNeighborhood('root'))).count, 0);
        expect(await s.other.send(const AssistantAccess('note')), isFalse);
        expect((await s.other.send(const GetObject('note')))!.text, '当时的原话');
        expect((await s.other.send(const GetObject('policy')))!.data['other'], {'newer': true});
      });
      expect((await a.request(const GetStatus())).pending, 0);
    },
  );
  live(
    '06 core/service.mjs | Android compensation checks deferred files and restores the whole revision',
    (a, t, s) async {
      await t.runAsync(() async {
        final client = s.other;
        const ids = ['media-edit', 'media-text'];
        for (final id in ids) {
          expect((await client.send(GetObject(id)))!.deferred?.files, 1);
        }
        final undo = await client.send(const UndoActivities(['op-media-edit', 'op-media-text']));
        expect(undo.applied, {'op-media-edit', 'op-media-text'});
        expect(undo.skipped, isEmpty);
        await client.send(const SyncLibrary());
        await a.worker.send(const SyncLibrary());
        for (final id in ids) {
          for (final device in [a.worker, client]) {
            final item = (await device.send(GetObject(id)))!;
            expect(item.v, 3);
            expect(item.text, '原文');
            expect(item.title, '原始标题');
            expect(item.data.containsKey('added'), isFalse);
            final media = await device.send(GetMedia(id, 3));
            expect(media.files.single['name'], '原文.txt');
            expect(media.files.single['url'], 'data:text/plain;base64,YWJj');
          }
          expect(await client.send(GetHistory(id)), isEmpty);
        }
        final report = await s.message('report');
        final changes = report.list<Json>('changes').where((c) => c['compensates'] != null);
        expect(changes.singleWhere((c) => c['compensates'] == 'op-media-edit')['type'], 'record');
        expect(
          changes.singleWhere((c) => c['compensates'] == 'op-media-text')['type'],
          'edit_record_text',
        );
      });
    },
  );
  live(
    '06 core/service.mjs | saves soul, memory, new automation and all 15 tools to another device',
    (a, t, s) async {
      a.go('/assistant?tab=soul');
      await a.settle();
      await a.text(fieldWithin('soul-name'), '我的助手');
      await a.text(fieldWithin('soul-text'), '记得附上原话。');
      await a.click(keyOf('save-soul'));
      await a.click(find.descendant(of: keyOf('memory-preference'), matching: find.text('编辑')));
      await a.text(fieldWithin('memory-edit'), '保留原文与出处。');
      await a.click(find.descendant(of: keyOf('memory-preference'), matching: find.text('保存')));
      await a.click(keyOf('memory-more-preference'));
      await a.click(find.text('停用'));
      await a.click(keyOf('tier-archived'));
      await a.click(keyOf('memory-more-preference'));
      await a.click(find.text('恢复'));
      await a.click(find.text('添加定时任务'));
      await a.text(fieldWithin('automation-title'), '周日复习');
      await a.text(fieldWithin('automation-body'), '周日提醒我回看这周的原文。');
      await pickDateTime(a, 'automation-at', DateTime(2030, 1, 6, 18));
      await a.click(find.text('每周'));
      await a.click(find.text('保存'));
      final automation = (await a.request(const LoadGovernance())).automations.single;
      expect(automation.repeat, 'weekly');
      a.go('/assistant?tab=perms');
      await a.settle();
      final tools = toolGroups.values.expand((g) => g.keys).toSet();
      var expectedVersion = 0;
      for (final id in tools) {
        final toggle = keyOf('tool-$id');
        expect(t.widget<PrismSwitch>(toggle).onChanged, isNotNull, reason: id);
        await a.click(toggle);
        if (id == 'search_memory') await a.click(find.text('确认关闭'));
        // Wait for the actual SQLCipher projection. Do not retry a click or
        // advance to another tool while an earlier write is being reconciled.
        for (var i = 0; i < 50; i++) {
          final current = t.widget<PrismSwitch>(toggle);
          if (!current.value && current.onChanged != null) break;
          await a.settle(loops: 1);
        }
        expect(t.widget<PrismSwitch>(toggle).value, isFalse, reason: id);
        final policy = (await a.request(const GetObject('policy'))) as PolicyObject;
        expect(policy.v, ++expectedVersion, reason: id);
        expect(policy.disabledTools, contains(id));
      }
      await t.runAsync(() async {
        await a.worker.send(const SyncLibrary());
        expect((await a.worker.send(const GetStatus())).pending, 0);
        expect(await a.worker.send(const GetConflicts()), isEmpty);
        await s.other.send(const SyncLibrary());
        final data = await s.other.send(const LoadGovernance());
        expect(data.policy!.v, 15);
        expect(data.policy!.disabledTools, unorderedEquals(tools));
        expect(data.soul!.name, '我的助手');
        expect(data.soul!.text, '记得附上原话。');
        expect(data.memories.single.text, '保留原文与出处。');
        expect(data.memories.single.v, 4);
        expect(data.memories.single.enabled, isTrue);
        expect(data.automations.single.id, automation.id);
        expect(data.automations.single.enabled, isTrue);
        expect(data.automations.single.repeat, 'weekly');
        expect(data.automations.single.title, '周日复习');
        expect((await s.other.send(GetObject(automation.conversationId!)))!.type, 'conversation');
      });
    },
  );

  live(
    '06 core/service.mjs | remote hand edit after undo preview wins without blocking a sibling',
    (a, t, s) async {
      final queued = await a.request(const UndoActivities(['op-one', 'op-two']));
      expect(queued.applied, {'op-one', 'op-two'});
      await t.runAsync(() async {
        await s.other.send(
          const SaveEdits([
            Edit('record', {'text': '手机修改必须保留'}, id: 'two', expected: 2),
          ]),
        );
        await s.other.send(const SyncLibrary());
        await a.worker.send(const SyncLibrary());
        await s.other.send(const SyncLibrary());
        for (final device in [a.worker, s.other]) {
          expect((await device.send(const GetObject('one')))!.text, '起初保存的原话');
          expect((await device.send(const GetObject('two')))!.text, '手机修改必须保留');
          expect((await device.send(const GetStatus())).pending, 0);
          expect(await device.send(const GetConflicts()), isEmpty);
        }
        expect((await s.message('report'))['undone'], ['op-one']);
      });
    },
  );
  for (final phone in [false, true]) {
    live(
      '06 core/service.mjs | ${phone ? 'Android heads' : 'Windows history'} partial undo compensates only matching targets',
      (a, t, s) async {
        await a.request(
          const SaveEdits([
            Edit('record', {'text': '这是本人的新内容'}, id: 'two', expected: 2),
          ]),
        );
        await a.request(const SyncLibrary());
        await t.runAsync(() async {
          await s.other.send(const SyncLibrary());
          final client = phone ? s.other : a.worker;
          final undo = await client.send(const UndoActivities(['op-one', 'op-two']));
          expect(undo.applied, {'op-one'});
          expect(undo.skipped, {'op-two'});
          await client.send(const SyncLibrary());
          await a.worker.send(const SyncLibrary());
          await s.other.send(const SyncLibrary());
          for (final device in [a.worker, s.other]) {
            final one = await device.send(const GetObject('one')),
                two = await device.send(const GetObject('two'));
            expect(one!.text, '起初保存的原话');
            expect(one.v, 3);
            expect(one.data.containsKey('added'), isFalse);
            expect(two!.text, '这是本人的新内容');
            expect(two.v, 3);
            expect(await device.send(const GetConflicts()), isEmpty);
          }
        });
        final report = (await t.runAsync(() => s.message('report')))!;
        expect(report['undone'], ['op-one']);
        expect(
          report.list<Json>('changes').where((c) => c['compensates'] != null).single['expected'],
          2,
        );
      },
    );
  }
}
