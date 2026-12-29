import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/task_detail.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase3_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  phase3Test('05 four-tier queue stays ordered, folds history and filters live', (app, t) async {
    final ys = [
      'queue-asking',
      'queue-running',
      'queue-later',
      'task-history',
    ].map((key) => t.getTopLeft(keyOf(key)).dy).toList();
    expect(ys, orderedEquals([...ys]..sort()));
    expect(t.getSize(keyOf('task-queue')).width, 286);
    expect(keyOf('queue-done'), findsNothing);
    await app.click(keyOf('task-history'));
    for (final id in ['done', 'cancelled', 'paused', 'failed']) {
      expect(keyOf('queue-$id'), findsOneWidget);
    }
    await app.click(keyOf('task-history'));
    await app.text(fieldWithin('task-search'), '候选');
    expect(keyOf('queue-later'), findsNothing);
    expect(keyOf('queue-done'), findsOneWidget);
    expect(app.library.network, 0);
    await app.click(find.byTooltip('清空搜索'));
    expect(keyOf('queue-asking'), findsOneWidget);
    expect(keyOf('queue-done'), findsNothing);
  });
  phase3Test('05 timer has a wake time and deadline, never an answer or amend affordance', (
    app,
    t,
  ) async {
    await app.click(keyOf('queue-later'));
    expect(keyOf('condition-card'), findsOneWidget);
    expect(find.textContaining('08:30'), findsWidgets);
    expect(find.textContaining('10:00'), findsWidgets);
    for (final f in [
      keyOf('reply-field'),
      keyOf('work-send'),
      keyOf('work-amend'),
      find.text('发送回答'),
      find.text('语音回答'),
      find.descendant(of: find.byType(TaskDetail), matching: find.byType(TextField)),
    ]) {
      expect(f, findsNothing);
    }
    expect(app.container.read(needCountProvider), 1);
    expect(find.textContaining('0 Token'), findsNothing);
    await app.click(keyOf('queue-running'));
    expect(find.textContaining('用量 · '), findsNothing);
    expect(find.textContaining('0 Token'), findsNothing);
    expect(keyOf('work-amend'), findsOneWidget);
  });
  phase3Test('05 draft version, actual origin, guarded reply and repeat-submit lock', (
    app,
    t,
  ) async {
    final work = await app.request(const LoadTask('asking'));
    expect(work!.request!.id, 'original');
    expect(work.work.originMessageId, 'original');
    expect(find.textContaining('街角咖啡店'), findsOneWidget);
    expect(t.widget<TextField>(fieldWithin('reply-field')).controller!.text, draftReply);
    await app.text(fieldWithin('reply-field'), '留四分钟，保留结尾。');
    expect((await app.request(const GetDraft('work:asking:v2:reply')))?['text'], '留四分钟，保留结尾。');
    expect(await app.request(const GetDraft('work:asking:v3:reply')), isNull);
    final send = t.widget<PrismButton>(keyOf('work-send')).onPressed!;
    send();
    send();
    await app.settle();
    expect((await app.request(const GetStatus())).pending, 1);
    expect(await app.request(const GetDraft('work:asking:v2:reply')), isNull);
    expect(keyOf('work-send'), findsNothing);
    expect((await app.request(const LoadTask('asking')))!.pending, isTrue);
  }, future: true);

  phase3Test('05 stale drafts remain isolated through restart, manual copy and discard', (
    app,
    t,
  ) async {
    expect(find.text('问题已更新，请查看最新'), findsOneWidget);
    expect(find.text(draftReply), findsNothing);
    expect(t.widget<TextField>(fieldWithin('reply-field')).controller!.text, isEmpty);
    expect(t.widget<PrismButton>(keyOf('work-send')).onPressed, isNull);
    await app.click(keyOf('older-drafts'));
    expect(find.text(draftReply), findsOneWidget);
    String? clipboard;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') {
        clipboard = (c.arguments! as Map<Object?, Object?>)['text']! as String;
      }
      return null;
    });
    try {
      await app.click(find.text('复制'));
    } finally {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    }
    expect(clipboard, draftReply);
    await app.text(fieldWithin('reply-field'), '新版内容');
    await app.restart(route: '/assistant?work=asking');
    expect(t.widget<TextField>(fieldWithin('reply-field')).controller!.text, '新版内容');
    await app.click(keyOf('older-drafts'));
    await app.click(find.text('丢弃'));
    await app.click(find.text('确认丢弃'));
    expect(await app.request(const GetDraft('work:asking:v2:reply')), isNull);
    expect((await app.request(const GetDraft('work:asking:v3:reply')))?['text'], '新版内容');
    expect(keyOf('older-drafts'), findsNothing);
  }, older: true);
  phase3Test(
    '05 verified artifact opens the actual document, edit drops verified status',
    (app, t) async {
      expect(find.text('已核对'), findsOneWidget);
      expect(find.textContaining('4,120 Token'), findsNothing);
      await app.click(keyOf('task-trace'));
      expect(find.textContaining('4,120 Token'), findsOneWidget);
      await app.click(find.text('打开阅读'));
      expect(app.path, '/notes/doc');
      expect(find.text(doneTitle), findsOneWidget);
      await app.click(find.text('编辑'));
      await app.text(fieldWithin('edit-body'), '修改后的开篇');
      await app.click(find.text('保存修改'));
      final doc = await app.request(const GetObject('doc'));
      expect(doc!.type, 'artifact');
      expect(doc.v, 2);
      expect(doc.text, '修改后的开篇');
      app.go('/assistant?work=done');
      await app.settle();
      expect(find.text('已核对'), findsNothing);
      expect(find.text('版本已变化'), findsOneWidget);
    },
    route: '/assistant?work=done',
  );

  for (final mismatch in ['receipt', 'op', 'log', 'id', 'v', 'dirty']) {
    phase3Test(
      '05 receipt rejects mismatched $mismatch',
      (app, t) async {
        final work = await app.request(const LoadTask('done'));
        expect(work!.deliveries.single.verified, isFalse);
        expect(find.textContaining('已核对'), findsNothing);
        expect(find.text('打开阅读'), findsNothing);
      },
      route: '/assistant?work=done',
      mismatch: mismatch,
    );
  }
  phase3Test('05 pause, resume, cancel and amend each lock after one command', (app, t) async {
    for (final (id, action) in [
      ('running', 'pause'),
      ('paused', 'resume'),
      ('failed', 'cancel'),
      ('asking', 'amend'),
    ]) {
      app.go('/assistant?work=$id');
      await app.settle();
      await app.click(keyOf('work-$action'));
      if (action == 'cancel') await app.click(find.text('取消任务'));
      if (action == 'amend') {
        await app.text(fieldWithin('amend-field'), '改为五分钟');
        expect((await app.request(const GetDraft('work:asking:v2:amend')))?['text'], '改为五分钟');
        expect((await app.request(const GetDraft('work:asking:v2:reply')))?['text'], draftReply);
        await app.click(keyOf('work-send').last);
      }
      expect((await app.request(LoadTask(id)))!.pending, isTrue, reason: id);
      expect(t.widget<PrismButton>(keyOf('work-$action')).onPressed, isNull);
    }
    expect((await app.request(const GetStatus())).pending, 4);
  }, future: true);
  for (final mobile in [false, true]) {
    phase3Test(
      '05 today deep link focuses the requested version and returns by Escape',
      (app, t) async {
        expect(app.container.read(needCountProvider), 1);
        if (mobile) expect(find.text('1 待答 ›'), findsOneWidget);
        await app.click(keyOf('waiting-question'));
        expect(app.path, contains('work=asking'));
        expect(t.widget<TextField>(fieldWithin('reply-field')).focusNode!.hasFocus, isTrue);
        await app.key(LogicalKeyboardKey.escape, ctrl: false);
        expect(app.path, '/today');
        if (!mobile) {
          await app.click(keyOf('nav-/assistant'));
          expect(app.path, '/assistant');
          expect(keyOf('chat-search'), findsOneWidget);
          await app.click(find.text('任务 1'));
          await app.click(keyOf('queue-asking'));
          expect(app.path, contains('work=asking'));
          expect(t.widget<TextField>(fieldWithin('reply-field')).focusNode!.hasFocus, isTrue);
        }
      },
      route: '/today',
      mobile: mobile,
    );
  }
  phase3Test('05 mobile list leads to condition-only detail and task stack back', (app, t) async {
    expect(keyOf('reply-card'), findsOneWidget);
    await app.click(keyOf('queue-later'));
    expect(keyOf('reply-card'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('发送回答'), findsNothing);
    await t.binding.handlePopRoute();
    await app.settle();
    expect(app.path, '/assistant?tab=tasks');
    expect(keyOf('reply-card'), findsOneWidget);
  }, mobile: true);
  phase3Test(
    '05 condition and activity alone create no waiting badge or interruptions',
    (app, t) async {
      expect(app.container.read(needCountProvider), 0);
      expect(app.container.read(questionProvider), isNull);
      expect(keyOf('waiting-question'), findsNothing);
      app.go('/assistant?tab=ledger');
      await app.settle();
      expect(find.text('活动记录'), findsWidgets);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.textContaining('未读'), findsNothing);
      expect(app.library.network, 0);
    },
    route: '/today',
    noQuestions: true,
  );
  test('05 event and device waits are never classified as questions', () {
    for (final data in [
      {'eventId': 'alarm'},
      {'reason': '等待设备连接'},
      {'question': '  \n　'},
    ]) {
      final w = WorkObject({
        'id': 'w',
        'v': 4,
        'type': 'work',
        'data': {'status': 'waiting', 'conversationId': 'prism:main', ...data},
      });
      expect(w.tierAt(DateTime.now()), WorkTier.condition);
      expect(w.actionsAt(DateTime.now()), isNot(contains(WorkAction.reply)));
    }
  });
}
