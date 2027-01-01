import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/network/live_feed.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_omnibox.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/tool_run_summary.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/message_turn.dart';
import 'package:prism_client/features/today/schedule.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/history_drawer.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  void verify(
    String name,
    Future<void> Function(PhaseApp, WidgetTester) test, {
    bool phone = false,
  }) {
    testWidgets(
      name,
      (t) async {
        final app = PhaseApp(t);
        try {
          await test(app, t);
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(phone ? TargetPlatform.android : TargetPlatform.windows),
    );
  }

  verify('Desktop Ctrl+K and H toggle, 1/2/3/4, J, N, B, comma and layered Escape', (app, t) async {
    await app.start(reduced: false);
    await app.key(LogicalKeyboardKey.keyK);
    expect(keyOf('palette'), findsOneWidget);
    await app.key(LogicalKeyboardKey.keyK);
    expect(keyOf('palette'), findsNothing);
    await app.key(LogicalKeyboardKey.keyH);
    expect(find.byType(HistoryDrawer), findsOneWidget);
    await app.click(find.text('旧会话 · 看过的电影'));
    expect(app.path, chatPath('old'));
    expect(
      find.descendant(
        of: find.byType(MessageTurn),
        matching: find.text('上次看了哪一部电影？', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(find.byType(HistoryDrawer), findsNothing);
    await app.key(LogicalKeyboardKey.escape, ctrl: false);
    expect(app.path, '/assistant');
    expect(find.text('旧会话 · 看过的电影'), findsWidgets);
    await app.key(LogicalKeyboardKey.keyH);
    expect(find.byType(HistoryDrawer), findsOneWidget);
    await app.key(LogicalKeyboardKey.keyH);
    expect(find.byType(HistoryDrawer), findsNothing);
    await app.key(LogicalKeyboardKey.keyB);
    expect(t.getSize(keyOf('sidebar')).width, 58);
    await app.key(LogicalKeyboardKey.keyB);
    expect(t.getSize(keyOf('sidebar')).width, 216);
    for (final (key, path) in [
      (LogicalKeyboardKey.digit2, '/notes'),
      (LogicalKeyboardKey.digit3, '/graph'),
      (LogicalKeyboardKey.digit4, '/assistant'),
      (LogicalKeyboardKey.digit1, '/today'),
      (LogicalKeyboardKey.keyJ, '/assistant'),
      (LogicalKeyboardKey.comma, '/settings'),
      (LogicalKeyboardKey.keyN, '/notes/write'),
    ]) {
      await app.key(key);
      expect(app.path, path);
    }
    await app.key(LogicalKeyboardKey.escape, ctrl: false);
    expect(app.path, '/notes');
    await app.key(LogicalKeyboardKey.digit1);
    expect(app.path, '/today');
    expect((await app.request(const ListObjects('conversation'))).length, 2);
  });

  verify('Mouse navigation, clearing focus and Escape keep keyboard shortcuts reachable', (
    app,
    t,
  ) async {
    await app.start();
    await app.click(find.text('笔记库').first);
    await app.click(find.text('设置').first);
    await app.click(find.text('今日').first);
    expect(app.path, '/today');
    await app.key(LogicalKeyboardKey.escape, ctrl: false);
    await app.key(LogicalKeyboardKey.digit2);
    expect(app.path, '/notes');
    await app.click(find.text('今日').first);
    final input = find.descendant(of: find.byType(PrismOmnibox), matching: find.byType(TextField));
    await app.text(input, '保留未发草稿');
    await app.click(find.text('笔记库').first);
    await app.key(LogicalKeyboardKey.keyK);
    expect(keyOf('palette'), findsOneWidget);
    await app.key(LogicalKeyboardKey.escape, ctrl: false);
    expect(keyOf('palette'), findsNothing);
    expect(app.path, '/notes');
    await app.key(LogicalKeyboardKey.digit1);
    expect(find.text('保留未发草稿'), findsOneWidget);
  });

  verify(
    'Shortcuts respect the active composer, Ctrl+Shift+Enter saves privately, Enter never commits IME',
    (app, t) async {
      // Exercise ordinary message creation without a waiting reply target.
      await app.start(question: false, draft: {'text': '未发的主草稿'});
      final box = find.descendant(of: find.byType(PrismOmnibox), matching: find.byType(TextField));
      expect(find.text('未发的主草稿'), findsOneWidget);
      await t.showKeyboard(box);
      t.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'pin',
          composing: TextRange(start: 0, end: 3),
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await app.key(LogicalKeyboardKey.enter);
      expect((await app.request(const GetStatus())).pending, 0);
      app.go(chatPath('prism:main'));
      await app.settle();
      expect(find.text('存笔记'), findsNothing);
      await app.text(box, '继续主对话');
      await app.key(LogicalKeyboardKey.enter);
      final messages = await app.request(const ListObjects('message'));
      expect(
        messages.whereType<MessageObject>().where((m) => m.text == '继续主对话').single.conversationId,
        'prism:main',
      );
      app.go('/today');
      await app.settle();
      expect(find.text('发送'), findsOneWidget);
      expect(find.text('存笔记'), findsOneWidget);
      await app.click(find.text('仅本机'));
      await app.text(box, 'PRIVATE_CANARY 独立笔记');
      await app.key(LogicalKeyboardKey.enter, shift: true);
      expect((await app.request(const GetStatus())).pending, 1);
      expect((await app.request(const ListObjects('message'))).length, messages.length);
      expect((await app.request(const ListObjects('record'))).first.local, isTrue);
      expect((await app.request(const GetStatus())).pending, 1);
      expect(await app.request(const GetDraft(DraftKeys.main)), isNull);
      await app.text(box, '重启恢复');
      await app.restart();
      expect(find.text('重启恢复'), findsOneWidget);
    },
  );

  verify('Ctrl+Enter in a chat with one legacy waiting question replies to that work', (
    app,
    t,
  ) async {
    await app.start(route: chatPath('prism:main'));
    final box = find.descendant(of: find.byType(PrismOmnibox), matching: find.byType(TextField));
    final before = await app.request(const ListObjects('message'));
    await app.text(box, '留三分钟');
    await app.key(LogicalKeyboardKey.enter);
    expect((await app.request(const LoadTask('asking')))!.pending, isTrue);
    expect(await app.request(GetDraft(DraftKeys.chat('prism:main'))), isNull);
    expect(await app.request(const ListObjects('message')), hasLength(before.length));
  });

  verify(
    'Palette searches local records, collections and actions; opens the actual schedule editor',
    (app, t) async {
      await app.start();
      await app.key(LogicalKeyboardKey.keyK);
      final field = find.descendant(of: keyOf('palette'), matching: find.byType(TextField));
      for (final (query, match) in [('河面', '河面'), ('咖啡日志', '手冲咖啡日志'), ('校对', '校对样稿')]) {
        await app.text(field, query);
        expect(
          find.descendant(of: keyOf('palette'), matching: find.textContaining(match)),
          findsWidgets,
        );
      }
      expect(app.library.network, 0);
      await app.click(find.descendant(of: keyOf('palette'), matching: find.text('校对样稿')));
      expect(find.text('调整日程'), findsOneWidget);
      await app.click(find.text('取消'));
      expect(app.path, '/today');
    },
  );

  verify(
    'Today remains quiet without questions, covers earlier items, resizer, focus, completion and offline trial',
    (app, t) async {
      await app.start(question: false);
      expect(keyOf('waiting-question'), findsNothing);
      expect(find.textContaining('逾期'), findsNothing);
      expect(find.textContaining('整理桌面'), findsNothing);
      await app.click(keyOf('earlier'));
      expect(find.text('整理桌面'), findsOneWidget);
      await app.click(keyOf('earlier'));
      final rail = keyOf('schedule-splitter');
      expect(t.getSize(find.byType(SchedulePane)).width, 346);
      await t.drag(rail, const Offset(-140, 0));
      await app.settle();
      expect(t.getSize(find.byType(SchedulePane)).width, 280);
      await t.drag(rail, const Offset(238, 0));
      await app.settle();
      expect(t.getSize(find.byType(SchedulePane)).width, 440);
      await app.click(find.byTooltip('专注笔记'));
      expect(find.byType(SchedulePane), findsNothing);
      await app.click(find.byTooltip('显示日程'));
      await app.click(find.text('从现在重排'));
      expect(keyOf('trial'), findsOneWidget);
      expect((await app.request(const GetStatus())).pending, 0);
      await app.click(find.descendant(of: keyOf('trial'), matching: find.text('采纳排期')));
      expect((await app.request(const GetStatus())).pending, 1);
      expect((await app.request(const GetObject('proof')))!.v, 2);
      await app.click(keyOf('schedule-check-proof'));
      expect((await app.request(const GetObject('proof')))!.data['done'], isTrue);
    },
  );

  verify(
    'A versioned question opens only its draft; tools expand and a committed proposal survives restart',
    (app, t) async {
      await app.start();
      expect(keyOf('waiting-question'), findsOneWidget);
      await app.click(keyOf('waiting-question'));
      await app.text(find.byType(TextField).last, '留三分钟。');
      expect(
        (await app.request(GetDraft(DraftKeys.work('asking', 2, WorkAction.reply))))?['text'],
        '留三分钟。',
      );
      expect(await app.request(GetDraft(DraftKeys.work('asking', 3, WorkAction.reply))), isNull);
      await app.key(LogicalKeyboardKey.escape, ctrl: false);
      expect(app.path, '/today');
      app.go(chatPath('prism:main'));
      await app.settle();
      await app.click(
        find.descendant(of: find.byType(ToolRunSummary), matching: find.byType(PrismPressable)),
      );
      expect(find.text('已允许'), findsWidgets);
      await app.click(find.text('采纳排期'));
      expect(find.text('已加入日程'), findsOneWidget);
      expect(
        (await app.request(const ListObjects('action'))).where((a) => a.title == '挑开篇照片').length,
        1,
      );
      await app.restart(route: chatPath('prism:main'));
      expect(find.text('已加入日程'), findsOneWidget);
    },
  );

  testWidgets(
    'Thirty live preview frames leave schedule paint, sidebar and storage untouched',
    (t) async {
      final stream = StreamController<Preview>.broadcast(sync: true);
      final app = PhaseApp(t, previews: stream.stream);
      try {
        await app.start(running: true);
        final schedule = find
            .ancestor(of: find.byType(SchedulePane), matching: find.byType(RepaintBoundary))
            .first;
        final boundary = t.renderObject<RenderRepaintBoundary>(schedule);
        final screen = t.widget(keyOf('sidebar'));
        final day = app.container.read(todayProvider).requireValue;
        final retained = boundary.debugLayer!.firstChild;
        expect(retained, isNotNull);
        void publish(String text, {String run = 'stream1'}) =>
            stream.add((conversationId: 'prism:main', workId: 'live', runId: run, text: text));
        for (var i = 0; i < 30; i++) {
          publish('隐式预览 $i');
          await t.pump(LiveFeed.frame);
          expect(keyOf('stream-preview'), findsNothing);
          expect(boundary.debugLayer!.firstChild, same(retained));
          expect(t.widget(keyOf('sidebar')), same(screen));
          expect(app.container.read(todayProvider).requireValue, same(day));
        }
        app.go(chatPath('prism:main'));
        await app.settle();
        final sidebar = t.widget(keyOf('sidebar'));
        publish('过期运行', run: 'old');
        await t.pump();
        expect(keyOf('stream-preview'), findsNothing);
        for (var i = 0; i < 30; i++) {
          publish('临时预览 $i');
          await t.pump(LiveFeed.frame);
          expect(find.text('临时预览 $i', findRichText: true), findsOneWidget);
          expect(t.widget(keyOf('sidebar')), same(sidebar));
          expect(app.container.read(todayProvider).requireValue, same(day));
        }
        expect(await app.request(const FindLocal('临时预览', type: null)), isEmpty);
        publish('');
        await t.pump();
        expect(keyOf('stream-preview'), findsNothing);
        expect((await app.request(const GetStatus())).pending, 0);
      } finally {
        await app.close();
        await stream.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final (label, action) in [
    ('补充', WorkAction.amend),
    ('暂停', WorkAction.pause),
    ('停止', WorkAction.cancel),
  ]) {
    verify('Running work · $label queues one versioned control and holds further operations', (
      app,
      t,
    ) async {
      await app.start(running: true, route: chatPath('prism:main'));
      await app.click(find.text(label));
      if (action == WorkAction.amend) {
        await app.text(find.byType(TextField).last, '记得只用原文。');
        await app.click(find.text('发送补充'));
        expect(await app.request(GetDraft(DraftKeys.work('live', 1, action))), isNull);
      }
      expect((await app.request(const GetStatus())).pending, 1);
      expect((await app.request(const GetObject('live')))!.v, 1);
      expect(app.container.read(todayProvider).requireValue.pendingWork, contains('live'));
      expect(find.text('操作待同步'), findsOneWidget);
      for (final text in ['补充', '暂停', '停止']) {
        final button = t.widget<PrismButton>(find.widgetWithText(PrismButton, text));
        expect(button.onPressed, isNull);
      }
    });
  }

  verify(
    'Quick-add parses offline before committing a reminder and keeps it pending without a device receipt',
    (app, t) async {
      await app.start();
      await app.click(find.text('+ 添加'));
      await app.text(keyOf('schedule-title'), '安排明天下午三点开会');
      expect(find.text('已识别 · 开会'), findsOneWidget);
      expect((await app.request(const GetStatus())).pending, 0);
      await app.click(find.text('添加提醒'));
      await app.click(find.text('保存日程'));
      final a = (await app.request(
        const ListObjects('action'),
      )).where((a) => a.title == '开会').single;
      final reminder = (await app.request(
        const ListObjects('reminder'),
      )).where((r) => r.data['targetId'] == a.id).single;
      expect(reminder.status, 'pending');
      expect(reminder.data, isNot(contains('token')));
      expect((await app.request(const GetStatus())).pending, 1);
    },
  );

  verify(
    'Mobile dock and orb never move across tabs, IME releases dock, back peels schedule then detail',
    (app, t) async {
      await app.start(size: const Size(390, 844));
      final orb = t.getRect(keyOf('voice-orb')), dock = t.getRect(keyOf('mobile-dock'));
      expect(orb.size, const Size.square(52));
      expect(dock.height, 52);
      expect(orb.left - dock.right, 9);
      for (final path in ['/notes', '/collections', '/assistant', '/today']) {
        await app.click(keyOf('mobile-$path'));
        expect(app.path, path);
        expect(t.getRect(keyOf('voice-orb')), orb);
        expect(t.getRect(keyOf('mobile-dock')), dock);
      }
      await app.click(keyOf('day-pill'));
      expect(find.byType(SchedulePane), findsOneWidget);
      await t.binding.handlePopRoute();
      await app.settle();
      expect(app.path, '/today');
      await t.showKeyboard(find.byType(TextField));
      t.view.viewInsets = const FakeViewPadding(bottom: 321);
      addTearDown(t.view.resetViewInsets);
      await app.settle();
      expect(keyOf('mobile-dock'), findsNothing);
      expect(keyOf('voice-orb'), findsNothing);
      expect(t.getBottomRight(find.byType(TextField)).dy, lessThanOrEqualTo(523));
      expect(find.text('发送'), findsNothing);
      expect(t.getBottomRight(find.text('存笔记')).dy, lessThanOrEqualTo(523));
    },
    phone: true,
  );

  verify(
    'Speech from all tabs never auto-sends; hand edit, photo, private save and send are separate',
    (app, t) async {
      await app.start(size: const Size(390, 844), reduced: false);
      for (final path in ['/collections', '/assistant', '/notes', '/today']) {
        await app.click(keyOf('mobile-$path'));
        await app.click(keyOf('voice-orb'));
        expect(find.byType(VoiceSheet), findsOneWidget);
        app.host.voice.say('听写', db: 8);
        await app.settle();
        expect((await app.request(const GetStatus())).pending, 0);
        if (path != '/today') {
          await app.click(find.byTooltip('收起听写'));
          expect(app.path, path);
        }
      }
      await app.text(keyOf('transcript'), '修改后的本机记录');
      expect(app.host.voice.cancelled, isTrue);
      await app.click(find.text('仅存本机'));
      await app.click(find.text('+ 添加照片'));
      expect(find.text('river.png'), findsOneWidget);
      await app.click(keyOf('voice-send'));
      expect(find.byType(VoiceSheet), findsOneWidget);
      await app.click(keyOf('voice-save'));
      final note = (await app.request(const ListObjects('record'))).first;
      expect(note.local, isTrue);
      expect(note.text, '修改后的本机记录');
      expect((await app.request(ReadMedia(note.id, note.v))).images.length, 1);
      expect((await app.request(const GetStatus())).pending, 0);
      await app.click(keyOf('voice-orb'));
      app.host.voice.say('可以发给助手了', done: true);
      await app.settle();
      expect((await app.request(const GetStatus())).pending, 0);
      await app.click(keyOf('voice-send'));
      expect((await app.request(const GetStatus())).pending, 1);
      final spoken = (await app.request(const ListObjects('message'))).first as MessageObject;
      expect(spoken.text, '可以发给助手了');
      expect(spoken.conversationId, 'prism:main');
      expect(app.path, chatPath(spoken.conversationId!));
      expect((await app.request(GetObject(spoken.conversationId!)))!.deleted, isFalse);
    },
    phone: true,
  );

  verify('Capture deep link opens exactly one recoverable voice sheet', (app, t) async {
    await app.start(size: const Size(390, 844), route: '/capture');
    await app.settle();
    expect(find.byType(VoiceSheet), findsOneWidget);
    await t.binding.handlePopRoute();
    await app.settle();
    expect(find.byType(VoiceSheet), findsNothing);
    expect(app.path, '/today');
    expect(app.container.read(needCountProvider), 1);
  }, phone: true);
}
