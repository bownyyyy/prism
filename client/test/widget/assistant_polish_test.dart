import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/assistant/assistant.dart';
import 'package:prism_client/features/assistant/conversation_list.dart';
import 'package:prism_client/features/assistant/labels.dart';
import 'package:prism_client/features/assistant/message_turn.dart';
import 'package:prism_client/features/assistant/note_proposal.dart';
import 'package:prism_client/features/assistant/reply.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/shell/history_drawer.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/personal_space_seed.dart';
import '../helpers/phase2_app.dart';

const _main = PrismConstants.mainConversationId;
Finder _field(Finder within) => find.descendant(of: within, matching: find.byType(TextField));
Finder _inside(Finder within, String text) =>
    find.descendant(of: within, matching: find.text(text));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  void scenario(
    String name,
    Future<void> Function(PhaseApp, WidgetTester) run, {
    String route = '/assistant',
    bool desktop = false,
    bool empty = false,
    bool proposal = false,
    bool withTasks = false,
    double scale = 1,
  }) {
    testWidgets(
      name,
      (tester) async {
        final app = PhaseApp(tester);
        try {
          await app.start(
            route: route,
            size: desktop ? const Size(1280, 800) : const Size(360, 740),
            scale: scale,
            populated: withTasks,
            seed: empty || withTasks
                ? null
                : (path, key, projection) =>
                      seedPersonalSpace(path, key, projection, proposal: proposal),
          );
          await run(app, tester);
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }

  scenario('Desktop main chat stays above pinned and newer conversations', (app, t) async {
    final main = keyOf('conversation-$_main');
    final pinned = keyOf('conversation-chat');
    final recent = keyOf('conversation-else');
    expect(t.getTopLeft(main).dy, lessThan(t.getTopLeft(pinned).dy));
    expect(t.getTopLeft(pinned).dy, lessThan(t.getTopLeft(recent).dy));
    expect(t.widget<MainComposer>(find.byType(MainComposer)).conversationId, 'chat');
    await app.click(find.text('旁聊'));
    expect(pinned, findsNothing);
    expect(main.hitTestable(), findsOneWidget);
    expect(t.widget<MainComposer>(find.byType(MainComposer)).conversationId, 'chat');
    await app.text(_field(keyOf('chat-search')), '读诗');
    expect(main, findsNothing);
    expect(recent, findsOneWidget);
    await app.click(find.byTooltip('清空搜索'));
    expect(recent, findsNothing);
    await app.click(find.text('旁聊'));
    expect(pinned, findsOneWidget);
    await app.click(keyOf('chat-menu'));
    expect(find.text('历史会话'), findsOneWidget);
    final button = t.getRect(keyOf('chat-menu'));
    final history = t.getRect(find.text('历史会话'));
    expect(history.top - button.bottom, inInclusiveRange(0, 48));
    await app.click(find.text('已归档'));
    expect(main, findsNothing);
    await app.click(find.byTooltip('返回活跃对话'));
    await app.click(main);
    expect(app.path, chatPath(_main));
  }, desktop: true);

  scenario(
    'Desktop creates a side chat from a folded empty list',
    (app, t) async {
      expect(keyOf('conversation-$_main').hitTestable(), findsOneWidget);
      await app.click(find.text('旁聊'));
      expect(await app.request(const LoadConversations()), isEmpty);
      await app.click(keyOf('chat-create'));
      final id = Uri.parse(app.path).queryParameters['chat'];
      expect(id, isNotNull);
      expect(id, isNot(_main));
      expect(keyOf('conversation-$id').hitTestable(), findsOneWidget);
      await app.click(find.text('梳理今日安排'));
      expect(_inside(keyOf('conversation-$id'), '梳理今日安排'), findsOneWidget);
      await app.request(
        SubmitCapture('follow-up', const {'text': '再补一项'}, send: true, conversationId: id!),
      );
      await app.settle();
      expect(_inside(keyOf('conversation-$id'), '梳理今日安排'), findsOneWidget);
      final row = (await app.request(const LoadConversations())).single;
      expect(row.title, isEmpty);
      expect(row.preview, '再补一项');
    },
    desktop: true,
    empty: true,
  );

  scenario('Desktop main stays visible beyond the first page of side chats', (app, t) async {
    for (var i = 0; i < 61; i++) {
      await app.request(const CreateConversation());
    }
    await app.settle();
    final main = keyOf('conversation-$_main');
    final top = t.getTopLeft(main);
    final list = find.descendant(
      of: find.byType(ConversationList),
      matching: find.byType(ListView),
    );
    await t.fling(list, const Offset(0, -3000), 3000);
    await app.settle();
    expect(t.getTopLeft(main), top);
    await app.click(find.text('查看更多'));
    await app.click(main);
    expect(app.path, chatPath(_main));
  }, desktop: true);

  scenario('Desktop side chat menu works after the pointer leaves the row', (app, t) async {
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(t.getCenter(keyOf('conversation-else')));
    await app.settle();
    await app.click(keyOf('chat-actions-else'));
    await mouse.moveTo(t.getCenter(find.text('置顶')));
    await app.settle();
    await app.click(find.text('置顶'));
    await mouse.removePointer();
    expect((await app.request(const GetObject('else')) as ConversationObject).pinned, isTrue);
  }, desktop: true);

  scenario('Desktop side chat actions can be reached with Tab', (app, t) async {
    final action = keyOf('chat-actions-else');
    expect(action, findsNothing);
    Focus.of(t.element(_inside(keyOf('conversation-else'), '读诗'))).requestFocus();
    await app.settle();
    expect(action.hitTestable(), findsOneWidget);
    await app.key(LogicalKeyboardKey.tab, ctrl: false);
    await app.key(LogicalKeyboardKey.enter, ctrl: false);
    expect(find.text('置顶'), findsOneWidget);
  }, desktop: true);

  scenario('Phone header opens the pinned chat with an editable composer', (app, t) async {
    final header = find.descendant(
      of: find.byType(AssistantScreen),
      matching: find.byType(PrismPageHeader),
    );
    final tabs = t.widget<Segments>(find.descendant(of: header, matching: find.byType(Segments)));
    expect(tabs.scrollable, isTrue);
    expect(tabs.items, ['对话', '任务', '记忆', '权限', '记录']);
    expect(_inside(header, '设置 ›'), findsNothing);
    final gear = find.descendant(
      of: header,
      matching: find.byWidgetPredicate(
        (w) => w is PrismIconButton && w.icon == PrismIcons.settings && w.label == '设置',
      ),
    );
    expect(gear, findsOneWidget);
    expect(find.byType(ConversationList), findsNothing);
    expect(t.widget<MainComposer>(find.byType(MainComposer)).conversationId, 'chat');
    final field = _field(find.byType(MainComposer));
    expect(t.widget<TextField>(field).readOnly, isFalse);
    await app.text(field, '写在这里');
    expect((await app.request(const GetDraft('chat:chat')))?['text'], '写在这里');
    await app.click(gear);
    expect(app.path, '/settings');
  });

  scenario('Switcher searches, opens another thread and creates a new one', (app, t) async {
    await app.click(keyOf('chat-switch'));
    expect(find.byType(PrismSheetBody), findsOneWidget);
    expect(find.byType(PrismSearchBar), findsOneWidget);
    expect(find.text('已归档'), findsOneWidget);
    await app.text(_field(keyOf('chat-search')), '读诗');
    expect(keyOf('conversation-chat'), findsNothing);
    await app.click(keyOf('conversation-else'));
    expect(app.path, chatPath('else'));
    expect(find.byType(ConversationList), findsNothing);
    await app.click(keyOf('chat-switch'));
    await app.click(keyOf('chat-create'));
    final id = Uri.parse(app.path).queryParameters['chat'];
    expect(id, isNotNull);
    expect(['chat', 'else', _main], isNot(contains(id)));
    expect(t.widget<MainComposer>(find.byType(MainComposer)).conversationId, id);
    await app.click(find.text('梳理今日安排'));
    expect((await app.request(LoadConversationDetail(id!))).messages.single.text, '梳理今日安排');
  });

  for (final desktop in [false, true]) {
    scenario(
      'Empty vault opens main without a write and sends a starter on ${desktop ? 'desktop' : 'phone'}',
      (app, t) async {
        expect(find.byType(ConversationList), desktop ? findsOneWidget : findsNothing);
        expect((await app.request(const LoadConversations())), isEmpty);
        expect(t.widget<MainComposer>(find.byType(MainComposer)).conversationId, _main);
        expect(t.widget<TextField>(_field(find.byType(MainComposer))).readOnly, isFalse);
        await app.click(find.text('回顾最近笔记'));
        final detail = await app.request(const LoadConversationDetail(_main));
        expect(detail.messages.single.text, '回顾最近笔记');
        expect(find.byType(MessageTurn), findsOneWidget);
        expect(find.text('回顾最近笔记'), findsNothing);
      },
      desktop: desktop,
      empty: true,
    );
  }

  scenario('Thread menu archives and restores through the switcher', (app, t) async {
    await app.click(keyOf('chat-more-chat'));
    for (final label in ['多选整理为笔记', '新开续聊', '重命名', '取消置顶', '归档', '彻底删除']) {
      expect(_inside(find.byType(PrismActionList), label), findsOneWidget);
    }
    await app.click(find.text('归档'));
    expect(t.widget<MainComposer>(find.byType(MainComposer)).conversationId, 'else');
    await app.click(keyOf('chat-switch'));
    await app.click(find.text('已归档'));
    await app.click(keyOf('chat-actions-chat'));
    await app.click(find.text('恢复'));
    await app.click(find.text('活跃'));
    await app.click(keyOf('conversation-chat'));
    expect(app.path, chatPath('chat'));
    expect(find.byType(MainComposer), findsOneWidget);
  });

  scenario('Message menu saves the complete AI answer with analysis enabled', (app, t) async {
    for (final title in ['复制', '整理为笔记', '请 AI 提炼提案', '存为笔记']) {
      expect(_inside(find.byType(MessageTurn), title), findsNothing);
    }
    final reply = t.widget<MessageTurn>(find.byType(MessageTurn).last).message;
    expect(reply.role, 'assistant');
    await app.click(find.byTooltip('消息操作'));
    for (final title in ['复制', '存为笔记', '请 AI 提炼为笔记', '多选整理']) {
      expect(_inside(find.byType(PrismActionList), title), findsOneWidget);
    }
    await app.click(find.text('存为笔记'));
    expect(find.byType(PrismSheetBody), findsOneWidget);
    expect(t.widget<TextField>(_field(keyOf('proposal-body'))).controller!.text, reply.text);
    final toggle = find.byWidgetPredicate((w) => w is PrismFilterChip && w.label == '仅记录不分析');
    expect(t.widget<PrismFilterChip>(toggle).selected, isFalse);
    await app.click(find.text('存入个人笔记'));
    final notes = await app.request(const ListObjects('record'));
    final saved = notes.whereType<RecordObject>().singleWhere((o) => o.text == reply.text);
    expect(saved.just, isFalse);
    expect(saved.refs.single.id, reply.id);
  });

  scenario('Long press starts multi-selection, preserving both voices in order', (app, t) async {
    await t.longPress(keyOf('reply'));
    await app.settle();
    await app.click(find.text('多选整理'));
    expect(find.text('已选 1 条'), findsOneWidget);
    await app.click(keyOf('words'));
    await app.click(find.text('整理为笔记'));
    final turns = (await app.request(const LoadConversationDetail('chat'))).messages;
    expect(
      t.widget<TextField>(_field(keyOf('proposal-body'))).controller!.text,
      turns.map((m) => m.text).join('\n\n'),
    );
    await app.click(find.text('仅记录不分析'));
    await app.click(find.text('存入个人笔记'));
    final saved = (await app.request(
      const ListObjects('record'),
    )).whereType<RecordObject>().singleWhere((note) => note.refs.length == 2);
    expect(saved.just, isTrue);
  });

  scenario('Proposal preview has a separate editor and one-tap adoption', (app, t) async {
    expect(find.byType(NoteProposalCard), findsOneWidget);
    expect(keyOf('proposal-body'), findsNothing);
    await app.click(find.byTooltip('编辑提案'));
    final proposal = await app.request(const GetObject('proposal'));
    expect(t.widget<TextField>(_field(keyOf('proposal-body'))).controller!.text, proposal!.text);
    await app.click(find.text('取消'));
    await app.click(find.text('直接存入'));
    final id = await app.request(const GetAdoptedNote('proposal'));
    final note = await app.request(GetObject(id!)) as RecordObject;
    expect(note.text, proposal.text);
    expect(note.just, isFalse);
    expect(find.text('查看笔记'), findsOneWidget);
  }, proposal: true);

  scenario('Desktop message icons appear on hover and history has management actions', (
    app,
    t,
  ) async {
    final icons = find.descendant(of: keyOf('reply'), matching: find.byTooltip('存为笔记'));
    expect(icons.hitTestable(), findsNothing);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(t.getCenter(keyOf('reply')));
    await app.settle();
    expect(icons.hitTestable(), findsOneWidget);
    await mouse.removePointer();
    final heading = find.descendant(
      of: keyOf('reply'),
      matching: find.text('散步', findRichText: true),
    );
    await t.tap(heading, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await app.settle();
    expect(find.text('请 AI 提炼为笔记'), findsOneWidget);
    await app.click(find.text('多选整理'));
    await app.click(find.text('取消多选'));
    await app.click(keyOf('chat-menu'));
    await app.click(find.text('历史会话'));
    await app.click(
      find.descendant(of: find.byType(HistoryDrawer), matching: keyOf('chat-actions-else')),
    );
    for (final name in ['重命名', '置顶', '归档', '彻底删除']) {
      expect(find.text(name), findsOneWidget);
    }
    await app.click(find.text('置顶'));
    expect((await app.request(const GetObject('else')) as ConversationObject).pinned, isTrue);
  }, desktop: true);

  scenario(
    'A waiting task accepts an answer inside the chat',
    (app, t) async {
      final editor = find.byType(WorkEditor);
      expect(t.widget<WorkEditor>(editor).compact, isTrue);
      await app.text(_field(keyOf('reply-field')), '三分钟');
      await app.click(keyOf('work-send'));
      expect(app.path, chatPath(_main));
      expect((await app.request(const LoadTask('asking')))!.pending, isTrue);
    },
    withTasks: true,
    route: chatPath(_main),
  );

  for (final send in [false, true]) {
    scenario(
      'Listening allows one-tap ${send ? 'AI submission' : 'note save'} with the final transcript',
      (app, t) async {
        expect(find.textContaining('讯飞'), findsNothing);
        expect(find.text('聆听中…'), findsOneWidget);
        app.host.voice.say('早上');
        await app.settle();
        for (final key in ['voice-send', 'voice-save']) {
          expect(t.widget<PrismButton>(keyOf(key)).onPressed, isNotNull);
        }
        await app.click(_inside(find.byType(VoiceSheet), send ? '问 AI' : '存笔记'));
        expect(app.host.voice.stops, 1);
        app.host.voice.say('早上好', done: true);
        await app.settle();
        expect(find.byType(VoiceSheet), findsNothing);
        if (send) {
          expect(app.path, chatPath(_main));
          expect((await app.request(const LoadConversations())).single.id, _main);
          expect(
            (await app.request(const LoadConversationDetail(_main))).messages.single.text,
            '早上好',
          );
        } else {
          expect((await app.request(const ListObjects('record'))).single.text, '早上好');
          expect(await app.request(const LoadConversations()), isEmpty);
        }
      },
      route: '/capture?voice=1',
      empty: true,
    );
  }

  scenario('Voice uses the conversation visible on the chat tab', (app, t) async {
    await app.click(keyOf('voice-orb'));
    app.host.voice.say('继续聊聊');
    await app.settle();
    await app.click(keyOf('voice-send'));
    app.host.voice.say('继续聊聊', done: true);
    await app.settle();
    expect(app.path, chatPath('chat'));
    expect((await app.request(const LoadConversationDetail('chat'))).messages.last.text, '继续聊聊');
    expect((await app.request(const LoadConversationDetail(_main))).messages, isEmpty);
  });

  scenario(
    'Dismissing a finishing capture cancels its queued send',
    (app, t) async {
      app.host.voice.say('保留草稿');
      await app.settle();
      await app.click(keyOf('voice-send'));
      await app.click(find.byTooltip('收起听写'));
      app.host.voice.say('保留草稿', done: true);
      await app.settle();
      expect(await app.request(const LoadConversations()), isEmpty);
      expect((await app.request(const GetDraft('voice:main')))?['text'], '保留草稿');
    },
    route: '/capture?voice=1',
    empty: true,
  );

  scenario('Search explicitly sends arbitrary text to main and retains the chat draft', (
    app,
    t,
  ) async {
    await app.text(_field(find.byType(MainComposer)), '稍后再写');
    final header = find.byType(PrismPageHeader);
    await app.click(find.descendant(of: header, matching: find.byTooltip('搜索')));
    const query = '为什么月亮会跟着我走？';
    await app.text(_field(keyOf('palette')), '  $query  ');
    expect(find.text('问 AI：「$query」'), findsOneWidget);
    expect(await app.request(const LoadConversations()), isEmpty);
    await app.click(keyOf('palette-ask'));
    expect(app.path, chatPath(_main));
    expect((await app.request(const LoadConversationDetail(_main))).messages.single.text, query);
    expect(t.widget<TextField>(_field(find.byType(MainComposer))).controller!.text, '稍后再写');
  }, empty: true);

  Future<void> confirmWheels(PhaseApp app, WidgetTester t) async {
    for (final time in [false, true]) {
      final wheel = find.byType(PrismDateTimePicker);
      expect(t.widget<PrismDateTimePicker>(wheel).time, time);
      final ok = MaterialLocalizations.of(t.element(wheel)).okButtonLabel;
      await app.click(_inside(wheel, ok));
    }
  }

  scenario('Permission time ranges use date and time wheels', (app, t) async {
    await app.click(keyOf('new-exception'));
    await app.click(find.text('时间段'));
    for (final key in ['rule-from', 'rule-to']) {
      expect(_field(keyOf(key)), findsNothing);
      await app.click(keyOf(key));
      await confirmWheels(app, t);
    }
    await app.click(find.text('保存例外'));
    final policy = await app.request(const GetObject('policy')) as PolicyObject;
    final rule = policy.rules.single;
    expect(
      DateTime.parse(rule['to']! as String).isAfter(DateTime.parse(rule['from']! as String)),
      isTrue,
    );
  }, route: '/assistant?tab=perms');

  scenario('Automation time is chosen without a typed timestamp', (app, t) async {
    await app.click(find.text('添加定时任务'));
    await app.text(_field(keyOf('automation-body')), '整理今天的笔记');
    await app.click(keyOf('automation-at'));
    await confirmWheels(app, t);
    await app.click(find.text('保存'));
    final saved = (await app.request(const ListObjects('automation'))).single as AutomationObject;
    expect(saved.text, '整理今天的笔记');
    expect(DateTime.parse(saved.at!).isUtc, isTrue);
  }, route: '/assistant?tab=soul');

  scenario('Small phone keeps the composer and controls reachable at large type', (app, t) async {
    t.view.physicalSize = const Size(320, 600);
    await app.settle();
    await app.click(keyOf('chat-switch'));
    expect(keyOf('chat-create').hitTestable(), findsOneWidget);
    await app.click(keyOf('chat-create'));
    expect(_field(find.byType(MainComposer)).hitTestable(), findsOneWidget);
    await app.click(find.byTooltip('搜索'));
    await app.text(_field(keyOf('palette')), '一次搜索');
    t.view.viewInsets = const FakeViewPadding(bottom: 302);
    try {
      await app.settle();
      expect(keyOf('palette-ask').hitTestable(), findsOneWidget);
    } finally {
      t.view.resetViewInsets();
    }
  }, scale: 2);

  scenario(
    'Task and activity usage stays inside details',
    (app, t) async {
      expect(find.byType(UsageLine), findsNothing);
      await app.click(keyOf('task-trace'));
      expect(find.byType(UsageLine), findsOneWidget);
      await app.click(find.text('查看活动'));
      expect(find.byType(UsageLine), findsNothing);
      await app.click(find.text('详情'));
      expect(find.byType(UsageLine), findsOneWidget);
    },
    route: taskPath('completed'),
    withTasks: true,
  );

  scenario('Memory delete and undo restore the same memory, text and lock', (app, t) async {
    final old = await app.request(const GetObject('principle')) as MemoryObject;
    await app.click(keyOf('memory-more-principle'));
    expect(_inside(find.byType(PrismActionList), '删除'), findsOneWidget);
    await app.click(find.text('删除'));
    expect(await app.request(const GetObject('principle')), isNull);
    expect(keyOf('memory-principle'), findsNothing);
    await app.click(_inside(find.byType(SnackBar), '撤销'));
    final restored = await app.request(const GetObject('principle')) as MemoryObject;
    expect(restored.v, old.v + 2);
    expect(restored.text, old.text);
    expect(restored.ownerLocked, old.ownerLocked);
    expect(keyOf('memory-principle'), findsOneWidget);
  }, route: '/assistant?tab=soul');
}
