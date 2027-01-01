import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/network/live_feed.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/assistant/chat.dart';
import 'package:prism_client/features/assistant/message_turn.dart';
import 'package:prism_client/features/assistant/note_proposal.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/graph/inspector.dart';
import 'package:prism_client/features/notes/calendar_review.dart';
import 'package:prism_client/features/notes/reading.dart';
import 'package:prism_client/features/notes/timeline_review.dart';
import 'package:prism_client/features/settings/note_triage.dart';
import 'package:prism_client/features/shared/text_prompt.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/features/today/journal.dart';
import 'package:prism_client/features/today/schedule.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/personal_space_seed.dart';

Finder _field(String key) => find.descendant(of: keyOf(key), matching: find.byType(TextField));
Finder _composer() =>
    find.descendant(of: find.byType(MainComposer), matching: find.byType(TextField));
Finder _inside(Type type, String text) =>
    find.descendant(of: find.byType(type), matching: find.text(text, findRichText: true));

class _ControlledReads extends Fake implements Library {
  final replies = <Completer<String?>>[];
  @override
  Stream<DataChange> get changes => const Stream.empty();
  @override
  Future<T> request<T>(DataRequest<T> request) async {
    final reply = Completer<String?>();
    replies.add(reply);
    return (await reply.future) as T;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  test('Awaiting a coalesced refresh waits for the current revision, never a stale read', () async {
    final library = _ControlledReads();
    final reader = ProjectionReader<String?>(library, () => const GetAdoptedNote('p'), {'record'});
    addTearDown(reader.dispose);
    final values = <String?>[];
    reader.addListener((value) {
      if (value.hasValue) values.add(value.value);
    });
    var settled = false;
    final done = reader.refresh().then((_) {
      settled = true;
    });
    library.replies.single.complete('old');
    await Future<void>.delayed(Duration.zero);
    expect(settled, isFalse);
    expect(values, isEmpty);
    expect(library.replies.length, 2);
    library.replies.last.complete('updated');
    await done;
    expect(values, ['updated']);
    expect(settled, isTrue);
  });
  void scenario(
    String name,
    String path,
    Future<void> Function(PhaseApp a, WidgetTester t) run, {
    bool phone = false,
    bool proposal = false,
    bool oldMatch = false,
  }) {
    testWidgets(
      name,
      (t) async {
        final app = PhaseApp(t);
        try {
          await app.start(
            route: path,
            size: phone ? const Size(390, 844) : const Size(1280, 800),
            populated: false,
            seed: (path, key, p) =>
                seedPersonalSpace(path, key, p, proposal: proposal, oldMatch: oldMatch),
          );
          await run(app, t);
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(phone ? TargetPlatform.android : TargetPlatform.windows),
    );
  }

  for (final phone in [false, true]) {
    scenario(
      'Chat workspace creates a thread, switches drafts, sends and archives · phone=$phone',
      '/assistant',
      (a, t) async {
        expect(find.byType(ChatWorkspace), findsOneWidget);
        expect(keyOf('chat-actions-prism:main'), findsNothing);
        if (phone) await a.click(keyOf('chat-switch'));
        await a.click(keyOf('chat-create'));
        final id = Uri.parse(a.path).queryParameters['chat']!;
        expect(id, isNot('prism:main'));
        expect(find.text('存笔记'), findsNothing);
        expect(t.widget<TextField>(_composer()).readOnly, isFalse);
        await a.text(_composer(), '只属于这一段的草稿');
        expect((await a.request(GetDraft('chat:$id')))?['text'], '只属于这一段的草稿');
        if (phone) await a.click(keyOf('chat-switch'));
        await a.click(keyOf('conversation-chat'));
        expect(t.widget<TextField>(_composer()).controller!.text, isEmpty);
        expect(_inside(MessageTurn, '散步'), findsOneWidget);
        expect(_inside(MessageTurn, '我想把海风留在日记里。'), findsOneWidget);
        if (phone) await a.click(keyOf('chat-switch'));
        await a.click(keyOf('conversation-$id'));
        expect(t.widget<TextField>(_composer()).controller!.text, '只属于这一段的草稿');
        await a.click(find.text('发送'));
        final sent = (await a.request(LoadConversationDetail(id))).messages.single;
        expect(sent.conversationId, id);
        expect(sent.text, '只属于这一段的草稿');
        expect((await a.request(const LoadConversationDetail('prism:main'))).messages, isEmpty);
        await a.click(
          find.descendant(of: find.byType(ConversationPane), matching: keyOf('chat-more-$id')),
        );
        await a.click(find.text('归档'));
        if (phone) await a.click(keyOf('chat-switch'));
        expect(keyOf('conversation-$id'), findsNothing);
        if (!phone) await a.click(keyOf('chat-menu'));
        await a.click(find.text('已归档'));
        expect(keyOf('conversation-$id'), findsOneWidget);
        await a.click(keyOf('conversation-$id'));
        expect(find.byType(MainComposer), findsNothing);
        await a.click(find.text('恢复对话'));
        expect((await a.request(GetObject(id)) as ConversationObject).archived, isFalse);
      },
      phone: phone,
    );

    scenario(
      'Proposal preserves edits, privacy and adopted link across restart · phone=$phone',
      chatPath('chat'),
      (a, t) async {
        expect(find.byType(NoteProposalCard), findsOneWidget);
        final before = (await a.request(const ListObjects('record'))).length;
        await a.click(find.byTooltip('编辑提案'));
        final body = _field('proposal-body');
        expect(t.widget<TextField>(body).controller, isA<PrismMarkdownEditingController>());
        await a.text(body, '我记住了**海风**，还有桥边的树。');
        await a.text(_field('proposal-title'), '我的散步日记');
        await a.click(find.text('预览'));
        expect(find.text('我记住了海风，还有桥边的树。', findRichText: true), findsOneWidget);
        await a.click(find.text('仅本机'));
        await a.click(find.text('仅记录不分析'));
        await a.click(find.text('存入个人笔记'));
        expect(find.text('已存入个人笔记'), findsOneWidget);
        expect((await a.request(const ListObjects('record'))).length, before + 1);
        final saved = await a.request(const GetAdoptedNote('proposal'));
        final note = await a.request(GetObject(saved!)) as RecordObject;
        expect(note.title, '我的散步日记');
        expect(note.text, '我记住了**海风**，还有桥边的树。');
        expect(note.refs.single.id, 'words');
        expect(note.sourceConversationId, 'chat');
        expect(note.local && note.just, isTrue);
        await a.restart(route: chatPath('chat'));
        await a.click(find.text('查看笔记'));
        expect(a.path, notePath(note.id));
        await a.click(find.text('查看原会话 ›'));
        expect(a.path, chatPath('chat'));
      },
      phone: phone,
      proposal: true,
    );
  }

  scenario('Dismissing a draft creates no note and removes the proposal', chatPath('chat'), (
    a,
    t,
  ) async {
    final before = (await a.request(const ListObjects('record'))).map((o) => o.id);
    await a.click(find.text('忽略'));
    expect((await a.request(const GetObject('proposal')))!.status, 'dismissed');
    await a.settle(loops: 1);
    expect(find.byType(NoteProposalCard), findsNothing);
    expect((await a.request(const ListObjects('record'))).map((o) => o.id), before);
    expect((await a.request(const LoadConversationDetail('chat'))).artifacts, isEmpty);
  }, proposal: true);

  scenario(
    'Chat search isolates title and message hits and jumps to older revisions',
    '/assistant',
    (a, t) async {
      await a.text(keyOf('chat-search'), '归档的海风');
      expect(find.text('没有匹配的对话'), findsOneWidget);
      await a.text(keyOf('chat-search'), '海风');
      expect(keyOf('conversation-else'), findsNothing);
      await a.click(keyOf('conversation-chat'));
      expect(Uri.parse(a.path).queryParameters['message'], 'words');
      expect(_inside(MessageTurn, '我想把海风留在日记里。'), findsOneWidget);
      final spans = t.widgetList<PrismMarkdown>(
        find.descendant(of: find.byType(MessageTurn), matching: find.byType(PrismMarkdown)),
      );
      expect(spans.where((w) => w.highlight != null), hasLength(1));
      await a.click(find.text('回到最新'));
      expect(_inside(MessageTurn, '散步'), findsOneWidget);
    },
    oldMatch: true,
  );

  scenario(
    'Multi-select drafts both turns in order, retains provenance and never autosaves',
    chatPath('chat'),
    (a, t) async {
      await a.click(keyOf('chat-more-chat'));
      await a.click(find.text('多选整理为笔记'));
      for (final id in ['words', 'reply']) {
        await a.click(keyOf(id));
      }
      expect(find.text('已选 2 条'), findsOneWidget);
      await a.click(find.text('整理为笔记'));
      final body = _field('proposal-body');
      final turns = (await a.request(const LoadConversationDetail('chat'))).messages;
      expect(t.widget<TextField>(body).controller!.text, turns.map((m) => m.text).join('\n\n'));
      await a.click(find.text('仅记录不分析'));
      await a.text(body, '我想在桥边多走一会儿。');
      await a.click(find.text('存入个人笔记'));
      final note = (await a.request(const ListObjects('record'))).first as RecordObject;
      expect(note.text, '我想在桥边多走一会儿。');
      expect(note.refs.map((r) => r.id), orderedEquals(['words', 'reply']));
      expect(note.just, isTrue);
      await t.longPress(keyOf('words'));
      await a.settle();
      await a.click(find.text('请 AI 提炼为笔记'));
      final last = (await a.request(const LoadConversationDetail('chat'))).messages.last;
      expect(last.refs.single.id, 'words');
      expect(last.text, contains('整理成笔记'));
      expect(last.text, isNot(contains('海风')));
    },
  );

  scenario(
    'Today shows scheduled items and personal notes only, voice offers save and Ask AI',
    '/today',
    (a, t) async {
      expect(find.byType(SchedulePane), findsOneWidget);
      expect(find.byType(TodayJournalPane), findsOneWidget);
      expect(find.byType(MessageTurn), findsNothing);
      await t.scrollUntilVisible(
        keyOf('today-note-diary'),
        220,
        scrollable: find
            .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
            .first,
      );
      expect(keyOf('today-note-diary'), findsOneWidget);
      expect(keyOf('today-note-archive'), findsNothing);
      expect(find.text('发送'), findsNothing);
      await a.text(_composer(), '一条不发给 AI 的手记');
      await a.click(find.text('存笔记'));
      final note = (await a.request(const ListObjects('record'))).first as RecordObject;
      expect(note.data['origin'], 'personal');
      expect(note.text, '一条不发给 AI 的手记');
      expect(
        (await a.request(
          LoadDay(DateTime(2026, 12, 28), includeChat: false),
        )).todayNotes.map((n) => n.id),
        contains(note.id),
      );
      expect((await a.request(const ListObjects('message'))).length, 2);
      await t.pump(const Duration(seconds: 4));
      await a.settle();
      await a.click(keyOf('voice-orb'));
      expect(t.widget<PrismButton>(keyOf('voice-save')).style, PrismButtonStyle.secondary);
      expect(t.widget<PrismButton>(keyOf('voice-send')).style, PrismButtonStyle.primary);
    },
    phone: true,
  );

  scenario('Calendar day review, isolated dated draft, timeline and personal filters', '/notes', (
    a,
    t,
  ) async {
    await a.click(keyOf('filter-distilled'));
    expect(keyOf('note-distilled'), findsOneWidget);
    expect(keyOf('note-diary'), findsNothing);
    await a.click(keyOf('filter-personal'));
    expect(keyOf('note-diary'), findsOneWidget);
    expect(keyOf('note-distilled'), findsNothing);
    await a.click(find.text('日历'));
    expect(find.byType(CalendarReview), findsOneWidget);
    expect(keyOf('day-note-diary'), findsOneWidget);
    expect(find.text('海风资料整理'), findsOneWidget);
    expect(find.textContaining('· 已完成'), findsOneWidget);
    expect(find.text('当天有 1 个 AI 对话 ›'), findsOneWidget);
    expect(find.textContaining('走过旧桥'), findsNothing);
    await a.request(const SaveDraft(DraftKeys.composer, {'text': '原来的写作草稿'}));
    await a.click(keyOf('calendar-2026-12-08'));
    expect(find.text('12 月 8 日 · 周二'), findsOneWidget);
    await a.click(find.text('写笔记').last);
    expect(a.path, '/notes/write?date=2026-12-08');
    expect(
      t.widget<TextField>(keyOf('write-body')).controller,
      isA<PrismMarkdownEditingController>(),
    );
    await a.text(keyOf('write-body'), '## 补记\n\n再访**旧桥**。');
    await a.click(find.text('双栏'));
    expect(keyOf('write-body'), findsOneWidget);
    expect(find.text('再访旧桥。', findRichText: true), findsOneWidget);
    await a.click(find.text('预览'));
    expect(keyOf('write-body'), findsNothing);
    await a.click(keyOf('save-note'));
    final note = (await a.request(GetDayReview(DateTime(2026, 12, 8)))).notes.single;
    expect(note.occurred, isNotNull);
    expect((await a.request(const GetDraft(DraftKeys.composer)))?['text'], '原来的写作草稿');
    expect(find.byType(ReadingPaper), findsOneWidget);
    await a.click(find.text('编辑'));
    expect(
      t.widget<TextField>(keyOf('edit-body')).controller,
      isA<PrismMarkdownEditingController>(),
    );
    await a.click(find.text('预览'));
    expect(find.text('再访旧桥。', findRichText: true), findsOneWidget);
    await a.click(find.text('取消'));
    await a.click(find.text('时间线'));
    expect(find.byType(TimelineReview), findsOneWidget);
    await a.click(find.text('发生时间'));
    await a.click(keyOf('filter-distilled'));
    expect(find.text('2026 年 11 月'), findsOneWidget);
    expect(keyOf('timeline-distilled'), findsOneWidget);
    expect(keyOf('timeline-archive'), findsNothing);
    await a.click(find.text('创建时间'));
    expect(find.text('2026 年 12 月'), findsOneWidget);
    await a.click(keyOf('timeline-distilled'));
    expect(a.path, notePath('distilled'));
  });

  scenario(
    'Overview shows multiple verified components, filters layers and drills into a neighborhood',
    '/graph',
    (a, t) async {
      final canvas = t.widget<GraphOverviewCanvas>(find.byType(GraphOverviewCanvas));
      expect(canvas.graph.clusters.where((c) => c.length > 1), hasLength(2));
      expect(canvas.graph.edges.map((e) => e.id), unorderedEquals(['coast', 'books']));
      final layout = OverviewLayout.build(canvas.graph, 1.2);
      expect(layout.points, OverviewLayout.build(canvas.graph, 1.2).points);
      for (final node in canvas.graph.nodes) {
        final face = t.widget<Container>(keyOf('overview-face-${node.id}'));
        expect((face.decoration as BoxDecoration).color!.a, 1);
        for (final other in canvas.graph.nodes.where((o) => o.id != node.id)) {
          final diff = layout.points[node.id]! - layout.points[other.id]!;
          expect(
            diff.dx.abs() >= OverviewLayout.card.width ||
                diff.dy.abs() >= OverviewLayout.card.height,
            isTrue,
          );
        }
      }
      await a.click(keyOf('layer-cognition'));
      expect(keyOf('overview-node-principle'), findsNothing);
      expect(keyOf('overview-edge-coast'), findsNothing);
      await a.click(keyOf('layer-cognition'));
      await a.click(keyOf('overview-node-principle'));
      expect(find.byType(NodeInspector), findsOneWidget);
      expect(keyOf('graph-add'), findsOneWidget);
      await a.click(keyOf('graph-focus'));
      expect(a.path, graphPath('principle'));
      expect(keyOf('graph-center'), findsOneWidget);
      await a.click(find.text('全景'));
      expect(a.path, '/graph');
      await a.click(keyOf('overview-list-toggle'));
      expect(keyOf('overview-list-diary'), findsOneWidget);
    },
  );

  scenario(
    'Ctrl+K groups personal results above schedules and chat; archived records stay hidden',
    '/today',
    (a, t) async {
      await a.key(LogicalKeyboardKey.keyK);
      final field = find.descendant(of: keyOf('palette'), matching: find.byType(TextField));
      expect(find.text('导航与快捷操作'), findsOneWidget);
      await a.text(field, '海风');
      final y = [
        for (final title in ['个人笔记', '日程与集合', 'AI 历史会话']) t.getTopLeft(find.text(title)).dy,
      ];
      expect(y, orderedEquals([...y]..sort()));
      expect(find.textContaining('归档的海风'), findsNothing);
      await a.click(find.textContaining('春天的散步'));
      expect(Uri.parse(a.path).queryParameters['chat'], 'chat');
      expect(a.library.network, 0);
      await a.key(LogicalKeyboardKey.keyK);
      await a.text(field, '新建对话');
      await a.key(LogicalKeyboardKey.enter, ctrl: false);
      expect(Uri.parse(a.path).queryParameters['chat'], isNot('chat'));
      expect((await a.request(const ListObjects('conversation'))).length, 4);
    },
  );

  scenario(
    'Legacy triage scans read-only, classifies manually and restores archived originals',
    '/settings?tab=triage',
    (a, t) async {
      expect(find.byType(NoteTriage), findsOneWidget);
      expect((await a.request(const GetStatus())).pending, 0);
      expect(keyOf('triage-by-ai'), findsOneWidget);
      await a.click(keyOf('mistaken-markPersonal'));
      expect(
        (await a.request(const GetObject('mistaken')) as RecordObject).origin,
        RecordOrigin.personal,
      );
      await a.click(keyOf('by-ai-markDistilled'));
      final curated = await a.request(const GetObject('by-ai')) as RecordObject;
      expect(curated.just, isTrue);
      expect(curated.origin, RecordOrigin.aiSaved);
      expect(keyOf('triage-by-ai'), findsNothing);
      await a.click(keyOf('triage-1'));
      await a.click(keyOf('select-report'));
      await a.click(keyOf('batch-softArchive'));
      expect((await a.request(const GetObject('report')) as RecordObject).archived, isTrue);
      await a.click(keyOf('triage-2'));
      await a.click(keyOf('report-restoreArchived'));
      final original = await a.request(const GetObject('report')) as RecordObject;
      expect(original.archived, isFalse);
      expect(original.text, contains('## 背景'));
      expect(original.v, 3);
      expect((await a.request(const GetHistory('report'))).length, 3);
      expect(find.textContaining('删除'), findsNothing);
    },
  );

  scenario(
    'Memory management creates locked principles and moves them across tiers',
    '/assistant?tab=soul',
    (a, t) async {
      expect(find.text('已锁定'), findsOneWidget);
      await a.click(keyOf('memory-more-principle'));
      await a.click(find.text('解锁'));
      expect((await a.request(const GetObject('principle')) as MemoryObject).ownerLocked, isFalse);
      await a.click(keyOf('memory-more-principle'));
      await a.click(find.text('移入专题'));
      await a.text(
        find.descendant(of: find.byType(TextPrompt), matching: find.byType(TextField)),
        '生活',
      );
      await a.click(find.text('确定'));
      await a.click(keyOf('tier-topic'));
      expect(find.text('生活'), findsOneWidget);
      await a.click(keyOf('memory-more-principle'));
      await a.click(find.text('升为核心'));
      expect((await a.request(const GetObject('principle')) as MemoryObject).tier, MemoryTier.core);
      await a.click(keyOf('tier-clue'));
      expect(find.text('桥的另一头'), findsOneWidget);
      await a.click(find.text('添加记忆'));
      await a.text(
        find.descendant(of: find.byType(TextPrompt), matching: find.byType(TextField)),
        '保留我表达时的细节。',
      );
      await a.click(find.text('添加'));
      final saved = (await a.request(
        const LoadGovernance(tier: MemoryTier.core),
      )).memories.firstWhere((m) => m.text.contains('表达时'));
      expect(saved.ownerLocked, isTrue);
      await a.click(keyOf('memory-more-${saved.id}'));
      await a.click(find.text('在图谱中查看'));
      expect(a.path, graphPath(saved.id));
    },
  );

  testWidgets(
    'Live Markdown accepts unfinished fences and ignores cross-conversation previews',
    (t) async {
      final feed = StreamController<Preview>.broadcast(sync: true);
      final a = PhaseApp(t, previews: feed.stream);
      try {
        await a.start(route: chatPath('prism:main'), running: true);
        void publish(String id) => feed.add((
          workId: 'live',
          conversationId: id,
          runId: 'stream1',
          text: '```dart\nfinal value = 2;',
        ));
        publish('other');
        await t.pump();
        expect(keyOf('stream-preview'), findsNothing);
        publish('prism:main');
        await t.pump();
        expect(t.widget<PrismMarkdown>(keyOf('stream-preview')).mode, PrismMarkdownMode.chat);
        expect(find.textContaining('final value = 2;', findRichText: true), findsOneWidget);
        expect((await a.request(const FindLocal('final value', type: 'message'))), isEmpty);
      } finally {
        await a.close();
        await feed.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
  scenario(
    'Conversation actions preserve adopted notes and remove chat drafts on deletion',
    chatPath('chat'),
    (a, t) async {
      Finder actions() =>
          find.descendant(of: find.byType(ConversationPane), matching: keyOf('chat-more-chat'));
      Future<void> menu(String label) async {
        await a.click(actions());
        await a.click(
          find.descendant(
            of: find.byType(PopupMenuItem<PrismActionItem>),
            matching: find.text(label),
          ),
        );
      }

      await menu('重命名');
      await a.text(
        find.descendant(of: find.byType(TextPrompt), matching: find.byType(TextField)),
        '昨夜的晚风',
      );
      await a.click(find.text('确定'));
      await menu('取消置顶');
      var chat = await a.request(const GetObject('chat')) as ConversationObject;
      expect(chat.title, '昨夜的晚风');
      expect(chat.pinned, isFalse);
      await menu('置顶');
      chat = await a.request(const GetObject('chat')) as ConversationObject;
      expect(chat.pinned, isTrue);
      await a.click(find.text('直接存入'));
      final saved = await a.request(const GetAdoptedNote('proposal'));
      expect(saved, isNotNull);
      await a.text(_composer(), '尚未提交');
      await menu('彻底删除');
      await a.click(find.text('取消'));
      expect(await a.request(const GetObject('chat')), isNotNull);
      await menu('彻底删除');
      await a.click(find.text('彻底删除'));
      expect(await a.request(const GetObject('chat')), isNull);
      expect(await a.request(const GetObject('words')), isNull);
      expect(await a.request(const GetDraft('chat:chat')), isNull);
      final note = await a.request(GetObject(saved!)) as RecordObject;
      expect(note.text, '我在**旧桥**停了一会儿。');
      expect(note.refs, isEmpty);
      expect(note.sourceConversationId, isNull);
      expect(find.byType(NoteProposalCard), findsNothing);
    },
    proposal: true,
  );

  scenario('Voice sends into the chosen chat and refuses a local draft', chatPath('else'), (
    a,
    t,
  ) async {
    await a.click(keyOf('voice-orb'));
    a.host.voice.say('这里说的是诗', done: true);
    await a.settle();
    await a.click(find.text('仅存本机'));
    expect(t.widget<PrismButton>(keyOf('voice-send')).onPressed, isNull);
    await a.click(find.text('仅存本机'));
    await a.click(keyOf('voice-send'));
    expect(a.path, chatPath('else'));
    expect((await a.request(const LoadConversationDetail('else'))).messages.single.text, '这里说的是诗');
    expect((await a.request(const LoadConversationDetail('prism:main'))).messages, isEmpty);
  }, phone: true);

  scenario(
    'Overview can manually connect an isolated cognition to a diary across clusters',
    '/graph',
    (a, t) async {
      await a.click(keyOf('overview-node-diary'));
      await a.click(keyOf('graph-add'));
      await a.click(keyOf('choose-link'));
      await a.text(keyOf('object-search'), '古诗词');
      await a.click(keyOf('pick-topic'));
      await a.click(find.text('确认添加'));
      final overview = await a.request(const LoadGraphOverview());
      final link = overview.edges.singleWhere((e) => e.from == 'diary' && e.to == 'topic');
      expect(link.accepted, isTrue);
      expect(link.evidence.map((r) => r.id), containsAll(['diary', 'topic']));
      expect(link.evidence.every((r) => r.v == 1), isTrue);
      expect(
        t
            .widget<GraphOverviewCanvas>(find.byType(GraphOverviewCanvas))
            .graph
            .edges
            .map((e) => e.id),
        contains(link.id),
      );
    },
  );

  scenario(
    'Linked knowledge uses the same Markdown editor, preview and guarded save',
    notePath('wiki'),
    (a, t) async {
      expect(find.text('海陆风的规律', findRichText: true), findsOneWidget);
      await a.click(find.text('编辑'));
      final body = _field('edit-body');
      expect(t.widget<TextField>(body).controller, isA<PrismMarkdownEditingController>());
      await a.text(body, '> **海风**来自海上。');
      await a.click(find.text('预览'));
      expect(find.text('海风来自海上。', findRichText: true), findsOneWidget);
      await a.click(find.text('保存修改'));
      final saved = await a.request(const GetObject('wiki'));
      expect(saved!.type, 'wiki');
      expect(saved.v, 2);
      expect(saved.text, '> **海风**来自海上。');
    },
  );

  scenario(
    'Small screen at 200 percent retains cards, triage, timeline and calendar without overflow',
    '/notes',
    (a, t) async {
      t.view.physicalSize = const Size(320, 600);
      t.platformDispatcher.textScaleFactorTestValue = 2;
      await a.settle();
      for (final title in ['日历', '时间线', '列表']) {
        await a.click(find.text(title));
        expect(t.takeException(), isNull);
      }
      for (final path in [
        '/settings?tab=triage',
        '/assistant',
        chatPath('chat'),
        '/graph',
        '/today',
      ]) {
        a.go(path);
        await a.settle();
        expect(t.takeException(), isNull, reason: path);
      }
      a.go(chatPath('chat'));
      await a.settle();
      await a.text(_composer(), '键盘打开后仍然可以输入。');
      addTearDown(t.view.resetViewInsets);
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      await a.settle();
      expect(t.getBottomRight(_composer()).dy, lessThanOrEqualTo(300));
    },
    phone: true,
    proposal: true,
  );
  scenario(
    'New continuation carries reviewed owner context in an unsent local draft only',
    chatPath('chat'),
    (a, t) async {
      await a.click(keyOf('chat-more-chat'));
      await a.click(find.text('新开续聊'));
      final input = find.descendant(of: find.byType(TextPrompt), matching: find.byType(TextField));
      expect(t.widget<TextField>(input).controller!.text, '我想把**海风**留在日记里。');
      await a.text(input, 'DRAFT_CANARY 先聊海边的植物。');
      await a.click(find.text('创建并带入草稿'));
      final id = Uri.parse(a.path).queryParameters['chat']!;
      expect(id, isNot('chat'));
      expect((await a.request(LoadConversationDetail(id))).messages, isEmpty);
      expect((await a.request(GetDraft(DraftKeys.chat(id))))?['text'], 'DRAFT_CANARY 先聊海边的植物。');
      expect((await a.request(const GetStatus())).pending, 1);
      await a.restart(route: chatPath(id));
      expect(t.widget<TextField>(_composer()).controller!.text, 'DRAFT_CANARY 先聊海边的植物。');
    },
  );
}
