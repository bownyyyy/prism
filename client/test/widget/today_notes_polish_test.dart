import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_omnibox.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/notes/view_switch.dart';
import 'package:prism_client/features/shared/actions.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/features/today/schedule_editor.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase2_seed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  const phone = Size(390, 844);
  const desktop = Size(1280, 800);
  void verify(
    String name,
    Future<void> Function(PhaseApp, WidgetTester) test, {
    bool mobile = true,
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
      variant: TargetPlatformVariant.only(mobile ? TargetPlatform.android : TargetPlatform.windows),
    );
  }

  for (final mobile in [true, false]) {
    verify('Today separates personal capture from main chat, mobile=$mobile', (app, t) async {
      await app.start(populated: false, size: mobile ? phone : desktop);
      final composer = find.byType(MainComposer);
      final input = find.descendant(of: composer, matching: find.byType(TextField));
      Finder action(String text) => find.descendant(of: composer, matching: find.text(text));
      expect(action('存笔记'), findsOneWidget);
      if (mobile) {
        expect(action('问 AI'), findsOneWidget);
        expect(find.byTooltip('搜索'), findsOneWidget);
      } else {
        expect(t.widget<PrismOmnibox>(find.byType(PrismOmnibox)).mode, PrismComposerMode.mixed);
      }
      await app.text(input, '晚霞落在桥上');
      if (mobile) {
        await app.click(action('仅本机'));
        expect(t.widget<AskButton>(find.byType(AskButton)).onPressed, isNull);
        await app.click(action('仅本机'));
      }
      await app.click(action('存笔记'));
      final note = (await app.request(const ListObjects('record'))).single as RecordObject;
      expect(note.origin, RecordOrigin.personal);
      expect(note.text, '晚霞落在桥上');
      expect(await app.request(const ListObjects('message')), isEmpty);
      await app.text(input, '下一场读书会在哪天？');
      await app.click(action(mobile ? '问 AI' : '发送'));
      expect(app.path, chatPath(PrismConstants.mainConversationId));
      final message = (await app.request(const ListObjects('message'))).single as MessageObject;
      expect(message.conversationId, PrismConstants.mainConversationId);
      expect(message.text, '下一场读书会在哪天？');
      expect((await app.request(const ListObjects('record'))).single.id, note.id);
      expect(action('存笔记'), findsNothing);
    }, mobile: mobile);

    verify('Notes header geometry and actions survive view changes, mobile=$mobile', (
      app,
      t,
    ) async {
      await app.start(route: '/notes', size: mobile ? phone : desktop, conflict: false);
      final header = keyOf('notes-header');
      final switcher = find.descendant(of: header, matching: find.byType(NoteViewSwitch));
      final bounds = t.getRect(switcher);
      final title = find.descendant(of: header, matching: find.text('笔记'));
      final pos = t.getTopLeft(title);
      for (final view in ['日历', '时间线', '列表']) {
        await app.click(find.descendant(of: switcher, matching: find.text(view)));
        expect(t.getTopLeft(title), pos);
        expect(t.getRect(switcher), bounds);
        expect(t.getSize(header).height, mobile ? greaterThan(80) : equals(44));
        final bar = t.widget<PrismPageHeader>(header);
        expect(
          bar.actions.whereType<PrismIconButton>().map((b) => b.label),
          mobile ? ['集合与主题', '更多', '写笔记', '设置'] : ['更多'],
        );
      }
      final search = find.byType(PrismSearchBar);
      expect(t.getSize(search).height, lessThan(60));
      await app.click(find.descendant(of: search, matching: find.text('语义')));
      expect(app.container.read(notesProvider).semantic, isTrue);
      expect(t.widget<PrismSearchBar>(search).hint, '按意思查找…');
      await app.text(find.descendant(of: search, matching: find.byType(TextField)), '河边');
      expect(app.library.recalls, 0);
      await app.click(find.byTooltip('提交搜索'));
      expect(app.library.recalls, 1);
      expect(keyOf('note-river'), findsOneWidget);
    }, mobile: mobile);
  }

  Future<void> menu(PhaseApp app, String name) async {
    await app.click(keyOf('notes-actions'));
    await app.click(find.descendant(of: find.byType(PrismActionList), matching: find.text(name)));
  }

  Future<void> cardAction(PhaseApp app, String id, String action) async {
    await app.click(find.descendant(of: keyOf('note-$id'), matching: find.byTooltip('更多笔记操作')));
    await app.click(find.descendant(of: find.byType(PrismActionList), matching: find.text(action)));
  }

  verify('Pin floats a card, delete removes it, undo restores the pinned note', (app, t) async {
    await app.start(route: '/notes', size: phone, conflict: false);
    expect(app.container.read(notesProvider).rows.first.id, 'excerpt');
    await cardAction(app, 'river', '置顶');
    expect(app.container.read(notesProvider).rows.first.id, 'river');
    await cardAction(app, 'river', '删除');
    expect(keyOf('note-river'), findsNothing);
    expect((await app.request(const ListDeletedNotes())).single.id, 'river');
    await app.click(find.text('撤销'));
    expect(keyOf('note-river'), findsOneWidget);
    expect((await app.request(const GetObject('river')) as RecordObject).pinned, isTrue);
  });

  verify('Reading delete returns to library, trash restores and empties only after confirmation', (
    app,
    t,
  ) async {
    await app.start(route: '/notes/book', size: phone, conflict: false);
    await app.click(keyOf('reading-actions'));
    await app.click(find.text('删除'));
    expect(app.path, '/notes');
    expect(keyOf('note-book'), findsNothing);
    await app.click(find.text('撤销'));
    expect(keyOf('note-book'), findsOneWidget);
    await cardAction(app, 'book', '删除');
    await menu(app, '最近删除（回收站）');
    expect(find.text('读书会的讨论顺序与提问留白'), findsOneWidget);
    await app.click(find.text('恢复'));
    expect(find.text('回收站为空'), findsOneWidget);
    await app.click(find.byTooltip('关闭'));
    await cardAction(app, 'book', '删除');
    await menu(app, '最近删除（回收站）');
    await app.click(find.text('清空回收站'));
    expect(await app.request(const ListDeletedNotes()), hasLength(1));
    await app.click(find.text('清空'));
    expect(await app.request(const ListDeletedNotes()), isEmpty);
    expect(await app.request(const GetObject('book')), isNull);
  });

  verify('Batch deletion and undo target both selected revisions', (app, t) async {
    await app.start(route: '/notes', size: phone, conflict: false);
    await menu(app, '多选管理');
    await app.click(keyOf('note-river'));
    await app.click(keyOf('note-book'));
    expect(find.text('已选 2 篇'), findsOneWidget);
    await app.click(find.text('删除'));
    expect(await app.request(const ListDeletedNotes()), hasLength(2));
    await app.click(find.text('撤销'));
    expect(await app.request(const ListDeletedNotes()), isEmpty);
    expect(keyOf('note-river'), findsOneWidget);
    expect(keyOf('note-book'), findsOneWidget);
  });

  verify('Calendar toggles completion and edits preserve linked reminders across delete/undo', (
    app,
    t,
  ) async {
    await app.start(route: '/notes', size: phone, conflict: false);
    await app.click(find.text('日历'));
    await app.click(keyOf('schedule-check-proof'));
    expect((await app.request(const GetObject('proof')) as ActionObject).done, isTrue);
    await app.click(find.text('街角咖啡店 · 小组读书会'));
    expect(t.widget<ScheduleEditor>(find.byType(ScheduleEditor)).reminder?.id, 'remind');
    await app.click(find.text('删除日程'));
    expect(await app.request(const GetObject('meeting')), isNull);
    expect((await app.request(const GetObject('remind')))!.status, 'cancelled');
    await app.click(find.text('撤销'));
    expect(await app.request(const GetObject('meeting')), isA<ActionObject>());
    expect((await app.request(const GetObject('remind')))!.status, isNot('cancelled'));
  });

  verify('Ask preview is read only until a starter sends the first referenced turn', (
    app,
    t,
  ) async {
    await app.start(route: '/notes/river', size: phone, conflict: false);
    final before = await app.request(const ListObjects('conversation'));
    await app.click(keyOf('ask-note'));
    expect(keyOf('ask-input'), findsOneWidget);
    expect(find.byTooltip('语音输入'), findsOneWidget);
    expect(await app.request(const FindContextConversation('river')), isNull);
    expect(await app.request(const ListObjects('conversation')), hasLength(before.length));
    await app.click(find.text('总结要点'));
    final chat = await app.request(const FindContextConversation('river'));
    final first = (await app.request(GetConversationPage(chat!.id))).single;
    expect(first.text, '总结要点');
    expect(first.refs.single.toJson(), {'id': 'river', 'v': 1});
    expect(find.text('关联旧笔记'), findsNothing);
    await app.text(keyOf('ask-input'), '具体说说');
    await app.click(find.byTooltip('发送问题'));
    expect(await app.request(GetConversationPage(chat.id)), hasLength(2));
    expect(await app.request(const ListObjects('conversation')), hasLength(before.length + 1));
  });

  verify('Archive, restore and edit a note with revision recovery', (app, t) async {
    await app.start(route: '/notes', size: phone, conflict: false);
    await cardAction(app, 'river', '归档');
    expect(keyOf('note-river'), findsNothing);
    await menu(app, '已归档笔记');
    await app.click(find.text('恢复到笔记库'));
    await app.click(find.byTooltip('关闭'));
    expect((await app.request(const GetObject('river')) as RecordObject).archived, isFalse);
    // Android stores full revision history for local notes only.
    app.go('/notes/train');
    await app.settle();
    final original = (await app.request(const GetObject('train')))!.title;
    await app.click(find.byTooltip('编辑'));
    await app.text(keyOf('edit-title'), '河面');
    await app.click(find.text('保存修改'));
    expect((await app.request(const GetObject('train')))!.title, '河面');
    await app.click(keyOf('reading-actions'));
    await app.click(find.text('修订历史'));
    await app.click(find.text('恢复此版本'));
    expect((await app.request(const GetObject('train')))!.title, original);
  });

  verify('Collection membership, rename, soft delete, undo and contextual AI', (app, t) async {
    await app.start(route: '/notes', size: phone, conflict: false);
    await cardAction(app, 'river', '加入集合或主题');
    await app.click(find.text('手冲咖啡日志'));
    app.go('/collections/coffee');
    await app.settle();
    expect(find.text(riverTitle), findsOneWidget);
    await app.click(find.byTooltip('更多笔记操作'));
    await app.click(find.text('移出集合'));
    expect(find.text(riverTitle), findsNothing);
    expect(await app.request(const GetObject('river')), isNotNull);
    await app.click(keyOf('collection-actions'));
    await app.click(find.text('重命名'));
    await app.text(find.byType(TextField), '咖啡笔记');
    await app.click(find.text('确定'));
    expect((await app.request(const GetObject('coffee')))!.title, '咖啡笔记');
    await app.click(keyOf('collection-actions'));
    await app.click(find.text('删除'));
    await app.click(find.text('删除'));
    expect(await app.request(const GetObject('coffee')), isNull);
    await app.click(find.text('撤销'));
    expect((await app.request(const GetObject('coffee')))!.title, '咖啡笔记');
    await app.click(keyOf('hub-coffee'));
    final chats = await app.request(const ListObjects('conversation'));
    await app.click(keyOf('ask-collection'));
    expect(await app.request(const ListObjects('conversation')), hasLength(chats.length));
    await app.click(find.text('提炼待办'));
    final chat = Uri.parse(app.path).queryParameters['chat'];
    expect(chat, isNotNull);
    expect((await app.request(GetConversationPage(chat!))).single.refs.single.id, 'coffee');
  });

  verify('Today month picker retains reminder and updates detail without re-registering it', (
    app,
    t,
  ) async {
    await app.start(size: phone, conflict: false);
    await app.click(find.byTooltip('月历'));
    await app.click(find.textContaining('18:30  街角咖啡店'));
    expect(t.widget<ScheduleEditor>(find.byType(ScheduleEditor)).reminder?.id, 'remind');
    await app.text(find.widgetWithText(TextField, '备注'), '带上新书');
    await app.click(find.text('保存日程'));
    final edited = await app.request(const GetObject('meeting'));
    expect(edited!.data['detail'], '带上新书');
    expect((await app.request(const GetObject('remind')))!.v, 1);
  });

  verify('Moving a schedule keeps the reminder offset and duration', (app, t) async {
    await app.start(size: phone, conflict: false);
    await t.longPress(find.text('街角咖啡店 · 小组读书会'));
    await app.settle();
    await app.click(find.text('顺延 1 小时'));
    final item = await app.request(const GetObject('meeting')) as ActionObject;
    final reminder = await app.request(const GetObject('remind')) as ReminderObject;
    expect(item.start!.toLocal().hour, 19);
    expect(item.end!.difference(item.start!), const Duration(minutes: 90));
    expect(item.start!.difference(DateTime.parse(reminder.at!)), const Duration(minutes: 30));
  });

  verify('A linked paper opens a draft and its delete undo restores the original media', (
    app,
    t,
  ) async {
    await app.start(size: phone, route: '/notes/direction1', conflict: false);
    final before = (await app.request(const ReadMedia('direction1', 1))).images.single;
    await app.click(find.text('问 AI'));
    expect(t.widget<Field>(keyOf('ask-input')).controller!.text, contains('关于「把今年的照片'));
    await app.click(find.byTooltip('收起问答'));
    await app.click(find.byTooltip('更多'));
    await app.click(find.text('删除'));
    expect(await app.request(const GetObject('direction1')), isNull);
    await app.click(find.text('撤销'));
    final restored = await app.request(const GetObject('direction1'));
    expect((await app.request(ReadMedia('direction1', restored!.v))).images.single, before);
  });

  verify('Writing and editing remove individual attachments and persist widget opt-in', (
    app,
    t,
  ) async {
    await app.start(route: '/notes/write', size: phone, populated: false);
    await app.text(keyOf('write-body'), '桥上的风');
    await app.click(find.text('添加照片 / 附件'));
    await app.click(find.text('添加照片 / 附件'));
    expect(find.text('river.png'), findsNWidgets(2));
    await app.click(find.text('river.png'));
    expect(find.text('river.png'), findsOneWidget);
    await app.click(find.text('桌面显示'));
    await app.click(keyOf('save-note'));
    final saved = (await app.request(const ListObjects('record'))).single as RecordObject;
    expect(saved.widget, isTrue);
    expect((await app.request(ReadMedia(saved.id, saved.v))).images, hasLength(1));
    await app.click(find.byTooltip('编辑'));
    await app.click(find.byTooltip('移除附件'));
    await app.click(find.text('保存修改'));
    final edited = (await app.request(const ListObjects('record'))).single;
    expect((await app.request(ReadMedia(edited.id, edited.v))).images, isEmpty);
  });

  verify('Undoing a trial puts existing appointments back instead of deleting them', (
    app,
    t,
  ) async {
    await app.start(conflict: false);
    final original = await app.request(const GetObject('proof')) as ActionObject;
    await app.click(find.text('从现在重排'));
    await app.click(find.text('采纳排期'));
    final moved = await app.request(const GetObject('proof')) as ActionObject;
    expect(moved.start, isNot(original.start));
    await app.click(find.text('撤回'));
    final restored = await app.request(const GetObject('proof')) as ActionObject;
    expect(restored.start, original.start);
    expect(restored.end, original.end);
    expect(restored.title, original.title);
  }, mobile: false);

  verify('Undo adopted assistant proposal removes only newly created appointments', (app, t) async {
    await app.start(conflict: false, route: chatPath(PrismConstants.mainConversationId));
    final original = await app.request(const ListObjects('action'));
    await app.click(find.text('采纳排期'));
    expect(await app.request(const ListObjects('action')), hasLength(original.length + 2));
    app.go('/today');
    await app.settle();
    app.go(chatPath(PrismConstants.mainConversationId));
    await app.settle();
    await app.click(find.text('撤回'));
    final remaining = await app.request(const ListObjects('action'));
    expect(remaining.map((a) => a.id), unorderedEquals(original.map((a) => a.id)));
  }, mobile: false);
}
