import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:prism_client/core/clock.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/schedule_planner.dart';
import 'package:test/test.dart';

import '../helpers/vault.dart';

const _chat = PrismConstants.mainConversationId;
const _detail = LoadConversationDetail(_chat);
const _sync = SyncLibrary();
const _prior = {
  'title': '原安排',
  'fixed': false,
  'start': '2099-03-08T00:00:00Z',
  'end': '2099-03-08T01:00:00Z',
  'zone': 'Asia/Shanghai',
};
const _movable = Edit('action', _prior, id: 'movable');

void main() {
  late Process service;
  late StreamIterator<String> lines;
  late DataWorker desktop, phone;
  late TestVault desktopVault;

  Future<Json> read() async {
    if (!await lines.moveNext().timeout(const Duration(seconds: 15))) {
      throw StateError('Loopback agent service exited unexpectedly');
    }
    return jsonDecode(lines.current) as Json;
  }

  Future<Json> settle([String command = 'state']) {
    service.stdin.writeln(command);
    return read();
  }

  Future<DataWorker> open(Projection projection, TestVault vault) async {
    final worker = await DataWorker.open(
      path: vault.path,
      key: vault.copyKey(),
      projection: projection,
      allowLoopback: true,
      zone: PrismClock.resolveZoneId('Tokyo Standard Time'),
    );
    addTearDown(worker.close);
    return worker;
  }

  setUp(() async {
    service = await Process.start(
      'node',
      ['--no-warnings', 'test/integration/agent_ux_fixture.mjs'],
      includeParentEnvironment: false,
      environment: {
        'SystemRoot': Platform.environment['SystemRoot'] ?? '',
        'PATH': Platform.environment['PATH'] ?? '',
      },
    );
    lines = StreamIterator(service.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    final errors = service.stderr.transform(utf8.decoder).join();
    addTearDown(() async {
      try {
        service.stdin.writeln('close');
        await service.stdin.close();
        final exit = await service.exitCode.timeout(const Duration(seconds: 10));
        expect(exit, 0, reason: await errors);
      } finally {
        service.kill();
        await lines.cancel();
      }
    });
    final hello = await read();
    final origin = hello.string('origin')!;
    expect(Uri.parse(origin).host, '127.0.0.1');
    desktopVault = TestVault();
    addTearDown(desktopVault.dispose);
    final phoneVault = TestVault();
    addTearDown(phoneVault.dispose);
    desktop = await open(Projection.desktop, desktopVault);
    phone = await open(Projection.android, phoneVault);
    await desktop.send(PairDevice(origin, hello.string('code')!, 'desktop'));
    final invite = await desktop.send(const CreateInvite());
    await phone.send(PairDevice(origin, invite.code, 'phone'));
  });

  Future<Json> start(String scenario, {List<Edit> seed = const []}) async {
    await desktop.send(
      SaveEdits([
        ...seed,
        Edit('message', {'role': 'user', 'conversationId': _chat, 'text': scenario}, id: 'input'),
      ]),
    );
    await desktop.send(_sync);
    final state = await settle();
    await phone.send(_sync);
    return state;
  }

  Future<Json> answer(WorkObject work, {Json? answers, String note = ''}) async {
    await phone.send(
      ControlWork(
        work.id,
        work.v,
        WorkAction.reply,
        text: answers == null ? note : work.form!.replyText(answers, note: note),
        answers: answers,
      ),
    );
    await phone.send(_sync);
    final state = await settle();
    await desktop.send(_sync);
    await phone.send(_sync);
    return state;
  }

  Future<Json> newTurn(String text) async {
    await desktop.send(
      SaveEdits([
        Edit('message', {'role': 'user', 'conversationId': _chat, 'text': text}),
      ]),
    );
    await desktop.send(_sync);
    final state = await settle();
    await phone.send(_sync);
    return state;
  }

  Future<void> expectAdoption(DataWorker device, ArtifactObject plan, String status) async {
    final detail = await device.send(_detail);
    expect(detail.adoptedPlans, contains(plan.id));
    final adopted = detail.artifacts.singleWhere((a) => a.id == plan.id);
    expect(adopted.status, 'adopted');
    expect(adopted.v, plan.v + 1);
    expect(adopted.adoption!.actions, hasLength(plan.slots.length));
    expect(detail.undoablePlans, contains(plan.id));
    final task = await device.send(LoadTask(plan.workId!));
    expect(task, isNotNull);
    expect(task!.work.status, status);
    if (status == 'completed') {
      expect(task.work.evidence.where((r) => r.id == plan.id).map((r) => r.v), contains(adopted.v));
    }
  }

  Future<void> adopt(ArtifactObject plan) async {
    final actions = await phone.send(AdoptSchedule(plan.slots, proposal: plan.ref));
    expect(actions.map((a) => a.type), [
      'action',
    ], reason: 'Only action revisions are undo targets');
    expect((await phone.send(const GetStatus())).pending, 1);
    await expectAdoption(phone, plan, 'waiting');
    if (plan.slots.single.id == 'movable') {
      final pending = (await phone.send(_detail)).artifacts.single;
      expect(pending.refs.singleWhere((r) => r.id == 'movable').v, 2);
      expect(pending.data.list<Json>('refs').singleWhere((r) => r['id'] == 'movable')['v'], 2);
    }
    await phone.send(_sync);
    await settle();
    await desktop.send(_sync);
    expect(await phone.send(const GetConflicts()), isEmpty);
  }

  test('Tokyo zone reaches both server objects, the runner and the day tool', () async {
    final state = await start(
      'form',
      seed: const [
        Edit('record', {'text': '日记', 'just': true}, id: 'note'),
      ],
    );
    for (final key in ['messageZone', 'recordZone', 'zone', 'dayZone']) {
      expect(state[key], 'Asia/Tokyo', reason: key);
    }
  });

  test('four field kinds survive a real wait, control, continuation and peer sync', () async {
    await start('form');
    final detail = await phone.send(_detail);
    final work = detail.works.single;
    final bubble = detail.messages.last;
    expect(bubble.role, 'assistant');
    expect(bubble.workId, work.id);
    expect(bubble.text, work.question);
    for (final form in [work.form, bubble.waitForm]) {
      expect(form!.fields.map((f) => f.kind), WaitFieldKind.values);
    }
    const values = {
      'when': 'pm',
      'days': ['mo', 'we'],
      'online': false,
      'note': '可以',
    };
    final state = await answer(work, answers: values, note: '避开雨天');
    expect(state['received'], values);
    final peer = (await desktop.send(_detail)).messages.singleWhere((m) => m.answers != null);
    expect(peer.answers, values);
    expect(peer.text, '时间：pm；日期：mo、we；线上：否；说明：可以；避开雨天');
  });

  test('invalid answers never enter the outbox or consume a local draft', () async {
    await start('form');
    final work = (await phone.send(_detail)).works.single;
    final key = DraftKeys.work(work.id, work.v, WorkAction.reply);
    const draft = {
      'text': '留在本机',
      'answers': {'note': '未发送'},
    };
    await phone.send(SaveDraft(key, draft));
    for (final bad in <Json>[
      {'note': 'a' * 2049},
      for (final key in ['draft', 'drafts', 'local', 'type', '   ']) {key: 'no'},
    ]) {
      await expectLater(
        phone.send(ControlWork(work.id, work.v, WorkAction.reply, text: '请继续', answers: bad)),
        throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', FailureCode.invalid)),
      );
      expect((await phone.send(const GetStatus())).pending, 0);
      expect(await phone.send(GetDraft(key)), draft);
    }
    await phone.send(_sync);
    final state = await settle();
    expect(state['replies'], 0);
    expect(state['waits'], [work.question]);
  });

  for (final (scenario, label) in [('selection', '明天下午三点开会'), ('confirm', '确认采纳')]) {
    test('generated option "$label" cannot authorize either schedule decision path', () async {
      final before = await start(scenario);
      expect(before['actions'], 0);
      final work = (await phone.send(_detail)).works.single;
      final field = work.form!.fields.single;
      final values = {field.id: field.defaultValue};
      expect(work.form!.replyText(values), '安排：$label');
      final state = await answer(work, answers: values);
      expect(state['received'], values);
      for (final path in ['direct', 'gateway']) {
        final decision = state.mapAt(path)!;
        expect(decision['error'], 'denied', reason: path);
        expect(decision['reason'], 'form_reply_cannot_authorize', reason: path);
      }
      expect(state['actions'], 0);
      expect(state['plans'], scenario == 'selection' ? isEmpty : ['draft']);
      expect(await desktop.send(const ListObjects('action')), isEmpty);
    });
  }

  test('a waiting plan stays visible locally and settles on both devices', () async {
    await start('plan');
    final first = await phone.send(_detail);
    final plan = first.artifacts.single;
    expect(first.works.single.waitsForPlan(plan.id), isTrue);
    await adopt(plan);
    for (final device in [phone, desktop]) {
      await expectAdoption(device, plan, 'completed');
      expect(await device.send(const ListObjects('action')), hasLength(1));
    }
    final synced = (await desktop.send(_detail)).artifacts.single;
    final target = synced.adoption!.actions.single;
    expect(target.id, (await desktop.send(const ListObjects('action'))).single.id);
    expect(target.v, 1);
    expect(target.previous, isNull);
    await desktop.send(UndoSchedule(synced.adoption!, proposal: synced.ref));
    await desktop.send(_sync);
    await phone.send(_sync);
    for (final device in [phone, desktop]) {
      final detail = await device.send(_detail);
      expect(detail.adoptedPlans, contains(plan.id));
      expect(detail.undoablePlans, isNot(contains(plan.id)));
      expect(detail.artifacts.single.v, synced.v);
      expect(await device.send(const ListObjects('action')), isEmpty);
      expect(await device.send(GetObject(target.id)), isNull);
    }
    // Only the desktop projection retains synced revision history.
    expect((await desktop.send(GetHistory(target.id))).first.softDeleted, isTrue);
  });

  test('same-turn independent question is not a confirmation of the proposed schedule', () async {
    await start('independent');
    final first = await phone.send(_detail);
    final plan = first.artifacts.single;
    expect(first.works.single.waitsForPlan(plan.id), isFalse);
    await adopt(plan);
    for (final device in [phone, desktop]) {
      await expectAdoption(device, plan, 'waiting');
      final work = (await device.send(_detail)).works.single;
      expect(work.question, 'Which notebook?');
      expect(work.form!.fields.single.id, 'notebook');
    }
    expect((await settle())['waits'], ['Which notebook?']);
  });

  test('an older proposal does not settle a later wait on the same work', () async {
    await start('later');
    final first = await phone.send(_detail);
    final plan = first.artifacts.single;
    await answer(first.works.single, note: '还要记在笔记里');
    final next = (await phone.send(_detail)).works.single;
    expect(next.id, plan.workId);
    expect(next.question, '写在哪本笔记里？');
    await adopt(plan);
    for (final device in [phone, desktop]) {
      await expectAdoption(device, plan, 'waiting');
      final current = (await device.send(_detail)).works.single;
      expect(current.question, next.question);
      expect(current.id, next.id);
    }
  });

  for (final distinct in [false, true]) {
    test(
      'offline adoption protects a later wait on ${distinct ? 'a distinct' : 'the same'} work',
      () async {
        await start(
          distinct ? 'other' : 'combined',
          seed: [
            Edit('action', {..._prior}..remove('zone'), id: 'movable'),
          ],
        );
        final first = await phone.send(_detail);
        final plan = first.artifacts.single;
        if (distinct) {
          expect(first.works, isEmpty);
          expect((await phone.send(LoadTask(plan.workId!)))!.work.status, 'completed');
          await newTurn('先选择笔记本');
        } else {
          await answer(first.works.single, note: '先选择笔记本');
        }
        final second = (await phone.send(_detail)).works.single;
        expect(second.id == plan.workId, !distinct);
        expect(second.artifacts, isEmpty);
        expect(second.question, 'Which notebook?');
        final pins = [plan.id, if (!distinct) 'movable'];
        for (final id in pins) {
          expect(second.evidence.singleWhere((r) => r.id == id).v, 1);
        }
        final key = DraftKeys.work(second.id, second.v, WorkAction.reply);
        const draft = {'text': 'Notebook A'};
        await phone.send(SaveDraft(key, draft));
        final result = await phone.send(AdoptSchedule(plan.slots, proposal: plan.ref));
        expect(result, hasLength(distinct ? 2 : 1));
        expect(result.map((o) => o.id), contains('movable'));
        if (!distinct) await expectAdoption(phone, plan, 'waiting');
        final pending = await phone.send(_detail);
        expect(pending.adoptedPlans, contains(plan.id));
        expect(pending.works.single.id, second.id);
        expect(pending.pendingWork, contains(second.id));
        expect((await phone.send(LoadTask(second.id)))!.pending, isTrue);
        await expectLater(
          phone.send(ControlWork(second.id, second.v, WorkAction.reply, text: draft['text'])),
          throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', FailureCode.denied)),
        );
        expect(await phone.send(GetDraft(key)), draft);
        expect((await phone.send(const GetStatus())).pending, 1);
        await phone.send(_sync);
        final state = await settle();
        expect(state['replies'], distinct ? 0 : 1);
        expect(state['waits'], [second.question]);
        expect((await phone.send(const GetConflicts())).map((c) => c.reason), isEmpty);
        await desktop.send(_sync);
        for (final device in [phone, desktop]) {
          if (!distinct) await expectAdoption(device, plan, 'waiting');
          final detail = await device.send(_detail);
          expect(detail.adoptedPlans, contains(plan.id));
          expect(detail.works.single.question, second.question);
          expect(detail.pendingWork, isEmpty);
          final task = (await device.send(LoadTask(second.id)))!;
          expect(task.pending, isFalse);
          expect(task.work.v, second.v + 1);
          for (final id in pins) {
            expect(task.work.evidence.singleWhere((r) => r.id == id).v, 2);
          }
        }
        final current = (await phone.send(LoadTask(second.id)))!;
        expect(current.older.single.text, draft['text']);
        final finished = await answer(current.work, note: draft['text']!);
        expect(finished['replies'], distinct ? 1 : 2);
        expect(finished['waits'], isEmpty);
        expect(await phone.send(GetDraft('work-recovery:${second.id}')), isNull);
      },
    );
  }

  test('moving a cited action advances both kinds of evidence locally and on the peer', () async {
    await start('move', seed: const [_movable]);
    final plan = (await phone.send(_detail)).artifacts.single;
    void check(ArtifactObject p, int version) {
      expect(p.refs.singleWhere((r) => r.id == 'movable').v, version);
      expect(p.data.list<Json>('refs').singleWhere((r) => r['id'] == 'movable')['v'], version);
    }

    check(plan, 1);
    await adopt(plan);
    for (final device in [phone, desktop]) {
      await expectAdoption(device, plan, 'completed');
      check((await device.send(_detail)).artifacts.single, 2);
      final moved = (await device.send(const ListObjects('action'))).single;
      expect(moved.id, 'movable');
      expect(moved.v, 2);
      expect(moved.data['start'], '2099-03-09T00:00:00.000Z');
    }
  });

  for (final (route, sourced) in [
    ('command.adopt', false),
    ('commit_schedule', false),
    ('prism:decision', false),
    ('commit_schedule', true),
  ]) {
    test('restarted peer restores exact action fields after $route, sourced=$sourced', () async {
      final previous = {
        'title': 'before',
        'fixed': false,
        'end': null,
        if (sourced) ...{'sourceId': 'origin', 'sourceClause': 'origin:1:0:3'},
      };
      final prior = {...previous, 'notes': 'keep'};
      await start(
        route,
        seed: [
          if (sourced) const Edit('record', {'text': '原记录'}, id: 'origin'),
          Edit('action', prior, id: 'movable'),
        ],
      );
      final first = await phone.send(_detail);
      final plan = first.artifacts.single;
      if (route == 'command.adopt') {
        await phone.send(AdoptSchedule(plan.slots, proposal: plan.ref));
        await phone.send(_sync);
        await desktop.send(_sync);
      } else {
        final decision = await answer(first.works.single, note: '确认采纳');
        expect(decision['outcome'], 'committed');
      }
      final beforeUndo = await settle();
      await desktop.close();
      desktop = await open(Projection.desktop, desktopVault);
      final detail = await desktop.send(_detail);
      expect(detail.undoablePlans, contains(plan.id));
      final adopted = detail.artifacts.single;
      final receipt = adopted.adoption!;
      final moved = receipt.actions.singleWhere((a) => a.id == 'movable');
      final created = receipt.actions.singleWhere((a) => a.id != moved.id);
      expect(moved.previous, {'v': 1, ...previous});
      expect(created.previous, isNull);
      await desktop.send(UndoSchedule(receipt, proposal: adopted.ref));
      expect((await desktop.send(GetObject(moved.id)))!.data, prior);
      expect((await desktop.send(const GetStatus())).pending, 1);
      await desktop.send(_sync);
      final afterUndo = await settle();
      expect(afterUndo['originalPlan'], beforeUndo['originalPlan']);
      expect(afterUndo['movable'], prior);
      await phone.send(_sync);
      for (final device in [desktop, phone]) {
        expect(await device.send(const GetConflicts()), isEmpty);
        expect(await device.send(GetObject(created.id)), isNull);
        final restored = (await device.send(GetObject(moved.id)))! as ActionObject;
        expect(restored.v, 3);
        expect(restored.data, prior);
        final slot = plan.slots.singleWhere((s) => s.id == restored.id);
        SchedulePlanner.verify(
          [
            PlanSlot({...slot.toJson(), 'v': restored.v}),
          ],
          [restored],
        );
      }
      final next = await newTurn('reschedule');
      expect(next.mapAt('replan')!['id'], isNotEmpty);
      expect(next['actions'], 1);
    });
  }

  test('peer undoes a mixed receipt with one guarded action-only batch', () async {
    const prior = {..._prior, 'sourceId': 'origin', 'sourceClause': 'origin:1:0:3'};
    await start(
      'mixed',
      seed: const [
        Edit('record', {'text': '原记录'}, id: 'origin'),
        Edit('action', prior, id: 'movable'),
      ],
    );
    final plan = (await phone.send(_detail)).artifacts.single;
    final actions = await phone.send(AdoptSchedule(plan.slots, proposal: plan.ref));
    final created = actions.singleWhere((a) => a.id != 'movable');
    final local = (await phone.send(_detail)).artifacts.single.adoption!;
    await phone.send(_sync);
    await settle();
    await desktop.send(_sync);
    await expectAdoption(desktop, plan, 'completed');
    final adopted = (await desktop.send(_detail)).artifacts.single;
    final receipt = adopted.adoption!;
    expect(receipt.toJson(), local.toJson());
    final moved = receipt.actions.singleWhere((a) => a.id == 'movable');
    expect(moved.v, 2);
    expect(moved.previous, {'v': 1, ...prior});
    expect(receipt.actions.singleWhere((a) => a.id == created.id).toJson(), created.ref.toJson());
    await desktop.send(UndoSchedule(receipt, proposal: adopted.ref));
    expect((await desktop.send(const GetStatus())).pending, 1);
    await desktop.send(_sync);
    await settle();
    await phone.send(_sync);
    for (final device in [desktop, phone]) {
      expect(await device.send(const GetConflicts()), isEmpty);
      final restored = (await device.send(const ListObjects('action'))).single;
      expect(restored.id, moved.id);
      expect(restored.v, 3);
      expect(restored.data, prior);
      expect(await device.send(GetObject(created.id)), isNull);
      final unchanged = (await device.send(GetObject(plan.id)))!;
      expect(unchanged.v, adopted.v);
      expect(unchanged.status, 'adopted');
      expect((await device.send(_detail)).undoablePlans, isNot(contains(plan.id)));
      await expectLater(
        device.send(UndoSchedule(receipt, proposal: adopted.ref)),
        throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', FailureCode.stale)),
      );
      expect((await device.send(const GetStatus())).pending, 0);
    }
  });

  test('accepting a remote draft at the optimistic revision clears adoption', () async {
    await start('revision');
    final plan = (await phone.send(_detail)).artifacts.single;
    await phone.send(AdoptSchedule(plan.slots, proposal: plan.ref));
    expect((await phone.send(_detail)).adoptedPlans, contains(plan.id));
    await settle('revise');
    await phone.send(_sync);
    expect((await phone.send(const GetConflicts())).map((c) => c.local.id), contains(plan.id));
    await phone.send(ResolveConflict(plan.id, Resolution.acceptRemote, expectedRemote: 2));
    final resolved = await phone.send(_detail);
    expect(resolved.artifacts.single.v, 2);
    expect(resolved.artifacts.single.status, 'draft');
    expect(resolved.adoptedPlans, isNot(contains(plan.id)));
    expect((await phone.send(LoadDay(DateTime.now()))).plans.single.adopted, isFalse);
  });

  test('adopting a note proposal mid-stream keeps live deltas and finishes the reply', () async {
    await phone.send(const SetForeground(true));
    final seen = <String>[];
    final gotFirst = Completer<void>();
    final gotSecond = Completer<void>();
    final sub = phone.previews.listen((p) {
      seen.add(p.text);
      if (p.text.contains('我理解你的感受') && !gotFirst.isCompleted) gotFirst.complete();
      if (p.text.contains('咱们先稳住心态') && !gotSecond.isCompleted) gotSecond.complete();
    });
    addTearDown(sub.cancel);
    await phone.send(
      const SaveEdits([
        Edit('message', {'conversationId': _chat, 'role': 'user', 'text': 'stream_note'}, id: 'm1'),
      ]),
    );
    await phone.send(_sync);
    await settle('start_stream');
    await gotFirst.future.timeout(const Duration(seconds: 7));
    await phone.send(_sync);
    final before = await phone.send(_detail);
    final running = before.works.single;
    final proposal = before.artifacts.single;
    expect(running.status, 'running');
    expect(proposal.isNoteProposal, isTrue);
    expect(proposal.proposalStatus, 'draft');
    // Tap "直接存入" while the assistant is still streaming in the main chat.
    final note = await phone.send(
      AdoptNoteProposal(proposal.id, proposal.v, text: proposal.text, just: false),
    );
    expect(note.text, proposal.text);
    await phone.send(_sync);
    final polled = await settle('poll_stream');
    final serverWork = (polled['works']! as List<Object?>).cast<Map<String, Object?>>().singleWhere(
      (w) => w['id'] == running.id,
    );
    expect(serverWork['status'], 'running');
    expect(serverWork['v'], running.v);
    await gotSecond.future.timeout(const Duration(seconds: 7));
    // No empty revocation should have wiped the in-flight streaming preview before finish.
    expect(seen, isNot(contains('')));
    await settle('finish_stream');
    await phone.send(_sync);
    await phone.send(const SetForeground(false));
    final done = await phone.send(_detail);
    expect(done.works, isEmpty);
    expect(done.artifacts.single.proposalStatus, 'adopted');
    final replies = done.messages.where((m) => m.role == 'assistant').toList();
    expect(replies, hasLength(1));
    expect(replies.single.text, '我理解你的感受，咱们先稳住心态。');
    expect(await phone.send(GetAdoptedNote(proposal.id)), note.id);
  });
}
