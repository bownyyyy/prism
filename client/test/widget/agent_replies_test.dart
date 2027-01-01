import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/schedule_proposal.dart';
import 'package:prism_client/design_system/components/tool_run_summary.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/assistant/labels.dart';
import 'package:prism_client/features/assistant/message_turn.dart';
import 'package:prism_client/features/assistant/reply.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/features/today/proposal.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/component_pump.dart';
import '../helpers/golden_fonts.dart';
import '../helpers/legacy_bridge.dart';
import '../helpers/objects.dart';
import '../helpers/phase2_app.dart';
import '../helpers/vault.dart';

const _route = '/assistant?tab=chat&chat=chat';
const _question = '想怎么安排运动？';
const _form = {
  'allowDefaultSubmit': true,
  'fields': [
    {
      'id': 'when',
      'kind': 'single',
      'label': '时间段',
      'required': true,
      'default': 'pm',
      'allowCustom': true,
      'placeholder': '其他时间',
      'options': [
        {'value': 'am', 'label': '上午', 'description': '早餐后'},
        {'value': 'pm', 'label': '下午'},
      ],
    },
    {
      'id': 'days',
      'kind': 'multi',
      'label': '日期',
      'required': true,
      'default': ['mo'],
      'allowCustom': true,
      'options': [
        {'value': 'mo', 'label': '周一'},
        {'value': 'we', 'label': '周三'},
      ],
    },
    {'id': 'remind', 'kind': 'toggle', 'label': '提醒', 'required': true, 'default': false},
    {
      'id': 'count',
      'kind': 'text',
      'label': '总次数',
      'required': true,
      'placeholder': '输入次数',
      'default': '4次',
    },
  ],
};
const _draftKey = 'work:ask:v2:reply';

Finder _field(String id) => find.descendant(of: keyOf(id), matching: find.byType(TextField));

class _ZoneHost extends TestHost {
  _ZoneHost(this.folder, this.vault, this.zone);
  final String folder;
  @override
  final FixtureKeys vault;
  final Future<String?> Function() zone;
  @override
  Future<String> privateDirectory() async => folder;
  @override
  Future<String?> localTimeZone() => zone();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  test('startup uses one resolved zone for the clock, worker and new messages', () async {
    final vault = TestVault();
    addTearDown(vault.dispose);
    var calls = 0;
    final host = _ZoneHost(vault.folder.absolute.path, FixtureKeys(vault.key), () async {
      calls++;
      return 'Tokyo Standard Time';
    });
    final scope = ProviderContainer(overrides: [platformProvider.overrideWithValue(host)]);
    addTearDown(scope.dispose);
    final worker = await scope.read(bootProvider.future);
    addTearDown(worker.close);
    expect(scope.read(clockProvider).zoneId, 'Asia/Tokyo');
    final saved = await worker.send(
      const SaveEdits([
        Edit('message', {'conversationId': 'prism:main', 'role': 'user', 'text': '早安'}),
        Edit('record', {'text': '晨跑'}),
      ]),
    );
    expect(saved.map((o) => o.data['zone']), ['Asia/Tokyo', 'Asia/Tokyo']);
    expect(calls, 1);
  });

  test('a non-responsive platform still boots with a bounded offset fallback', () async {
    final vault = TestVault();
    addTearDown(vault.dispose);
    final host = _ZoneHost(
      vault.folder.absolute.path,
      FixtureKeys(vault.key),
      () => Completer<String?>().future,
    );
    final scope = ProviderContainer(overrides: [platformProvider.overrideWithValue(host)]);
    addTearDown(scope.dispose);
    final worker = await scope.read(bootProvider.future).timeout(const Duration(seconds: 10));
    addTearDown(worker.close);
    final fallback = PrismClock.resolveZoneId(null);
    expect(scope.read(clockProvider).zoneId, fallback);
    final saved = await worker.send(
      const SaveEdits([
        Edit('record', {'text': '一条记录'}),
      ]),
    );
    expect(saved.single.data['zone'], fallback);
  });

  void scenario(
    String name,
    Future<void> Function(PhaseApp, WidgetTester) run, {
    Json? form = _form,
    bool duplicate = true,
    bool multiple = false,
  }) {
    testWidgets(name, (t) async {
      final app = PhaseApp(t);
      try {
        await app.start(
          populated: false,
          route: _route,
          size: const Size(390, 844),
          reduced: true,
          seed: (path, key, projection) {
            final dao = ObjectDao(EncryptedDb.open(path, key), projection);
            try {
              dao.write(() {
                dao.putHead(object('conversation', 'chat', {'title': '运动'}));
                for (final id in ['ask', if (multiple) 'another']) {
                  dao.putHead(
                    object('work', id, {
                      'conversationId': 'chat',
                      'status': 'waiting',
                      'question': _question,
                      'form': ?form,
                    }, v: 2),
                  );
                }
                if (duplicate) {
                  dao.putHead(
                    object('message', 'bubble', {
                      'role': 'assistant',
                      'text': _question,
                      'workId': 'ask',
                      'conversationId': 'chat',
                      'waitForm': ?form,
                    }, author: 'bot'),
                  );
                }
              });
            } finally {
              dao.db.close();
            }
          },
        );
        await run(app, t);
      } finally {
        await app.close();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  Future<Json> queued(PhaseApp app) async {
    final command = await app.tester.runAsync(() async {
      final dao = ObjectDao(EncryptedDb.open(app.vault.path, app.vault.copyKey()), app.projection);
      try {
        return dao.nextCommand();
      } finally {
        dao.db.close();
      }
    });
    final change = command!.list<Json>('changes').single;
    expect(change['type'], 'control');
    expect(change['expected'], 2);
    return change.mapAt('data')!;
  }

  scenario(
    'mobile reply card shows a saved selection outside the first three choices',
    (app, t) async {
      await expectLater(
        keyOf('phase2-root'),
        matchesGoldenFile('../golden/phase3/05-mobile-form.png'),
      );
      expect(find.text('待回答'), findsNothing);
      expect(find.text('可多选'), findsNothing);
      expect(find.bySemanticsLabel('日期，可多选'), findsOneWidget);
      expect(find.bySemanticsLabel('训练时间，单选'), findsOneWidget);
      expect(find.text('周六'), findsOneWidget);
      expect(find.text('周五'), findsNothing);
      expect(find.text('休息日'), findsNothing);
      await app.click(find.byTooltip('展开日期选项'));
      expect(find.text('休息日'), findsOneWidget);
      await app.click(find.text('周五'));
      expect(find.text('休息日'), findsOneWidget);
      await app.click(find.byTooltip('收起日期选项'));
      expect(find.text('周四'), findsNothing);
      await app.restart(route: _route);
      expect(find.text('周五'), findsOneWidget);
      expect(find.text('周六'), findsOneWidget);
      expect(find.text('周四'), findsNothing);
      await app.click(keyOf('work-send'));
      expect((await queued(app))['answers'], {
        'time': 'pm',
        'days': ['sat', 'fri'],
      });
    },
    form: const {
      'fields': [
        {
          'id': 'time',
          'kind': 'single',
          'label': '训练时间',
          'options': [
            {'value': 'am', 'label': '上午'},
            {'value': 'pm', 'label': '下午'},
            {'value': 'night', 'label': '晚上'},
          ],
          'allowCustom': true,
          'default': 'pm',
        },
        {
          'id': 'days',
          'kind': 'multi',
          'label': '日期',
          'options': [
            {'value': 'mon', 'label': '周一'},
            {'value': 'tue', 'label': '周二'},
            {'value': 'wed', 'label': '周三'},
            {'value': 'thu', 'label': '周四'},
            {'value': 'fri', 'label': '周五', 'description': '休息日'},
            {'value': 'sat', 'label': '周六'},
          ],
          'default': ['sat'],
        },
      ],
    },
  );

  scenario(
    'an unanswered switch can be answered no without first saying yes',
    (app, t) async {
      expect(t.widget<PrismButton>(keyOf('work-send')).onPressed, isNull);
      await app.click(find.text('否'));
      await app.click(keyOf('work-send'));
      expect((await queued(app))['answers'], {'notify': false});
    },
    form: const {
      'fields': [
        {'id': 'notify', 'kind': 'toggle', 'label': '提醒'},
      ],
    },
  );

  scenario('persisted question is shown once and all four defaults send in one tap', (
    app,
    t,
  ) async {
    final editor = find.byType(WorkEditor);
    expect(MediaQuery.disableAnimationsOf(t.element(editor)), isTrue);
    expect(t.widget<WorkEditor>(editor).hideQuestionTitle, isTrue);
    expect(find.text('「$_question」'), findsNothing);
    expect(t.widget<MessageTurn>(find.byType(MessageTurn)).message.text, _question);
    expect(find.text('早餐后'), findsNothing);
    expect(_field('wait-input-when'), findsNothing);
    expect(_field('wait-input-days'), findsNothing);
    expect(_field('reply-field'), findsNothing);
    final chips = t.widgetList<PrismFilterChip>(
      find.descendant(of: editor, matching: find.byType(PrismFilterChip)),
    );
    expect(chips.where((c) => c.selected).map((c) => c.label), ['下午', '周一']);
    expect(t.widget<PrismSwitch>(find.byType(PrismSwitch)).value, isFalse);
    expect(t.widget<TextField>(_field('wait-input-count')).controller!.text, '4次');
    expect(t.widget<PrismButton>(keyOf('work-send')).onPressed, isNotNull);
    await app.click(find.text('确认并继续'));
    expect(await queued(app), {
      'workId': 'ask',
      'expected': 2,
      'action': 'reply',
      'text': '时间段：下午；日期：周一；提醒：否；总次数：4次',
      'answers': {
        'when': 'pm',
        'days': ['mo'],
        'remind': false,
        'count': '4次',
      },
    });
    expect(await app.request(const GetDraft(_draftKey)), isNull);
  });

  scenario('chips, custom values, switch and note survive restart and reach the worker', (
    app,
    t,
  ) async {
    await app.click(find.byTooltip('展开时间段选项'));
    expect(find.text('早餐后'), findsOneWidget);
    await app.click(find.byTooltip('收起时间段选项'));
    await app.click(find.text('上午'));
    expect(find.text('早餐后'), findsOneWidget);
    expect(find.byTooltip('展开时间段选项'), findsNothing);
    await app.click(find.text('周三'));
    await app.click(find.byType(PrismSwitch));
    await app.click(find.byTooltip('自定义时间段'));
    await app.text(_field('wait-input-when'), '傍晚');
    await app.click(find.byTooltip('自定义日期'));
    await app.text(_field('wait-input-days'), '周末');
    await app.text(_field('wait-input-count'), '6次');
    await app.click(find.text('补充'));
    await app.text(_field('reply-field'), '避开下雨天');
    const values = {
      'when': '傍晚',
      'days': ['mo', 'we', '周末'],
      'remind': true,
      'count': '6次',
    };
    final draft = await app.request(const GetDraft(_draftKey));
    expect(draft!['answers'], values);
    expect(draft['text'], '避开下雨天');
    await app.restart(route: _route);
    expect(t.widget<TextField>(_field('wait-input-when')).controller!.text, '傍晚');
    expect(t.widget<TextField>(_field('wait-input-days')).controller!.text, '周末');
    expect(t.widget<PrismSwitch>(find.byType(PrismSwitch)).value, isTrue);
    expect(t.widget<TextField>(_field('reply-field')).controller!.text, '避开下雨天');
    await app.click(keyOf('work-send'));
    final data = await queued(app);
    expect(data['answers'], values);
    expect(data['text'], '时间段：傍晚；日期：周一、周三、周末；提醒：是；总次数：6次；避开下雨天');
    expect(await app.request(const GetDraft(_draftKey)), isNull);
  });

  scenario(
    'required field clearing persists and a freeform note can override',
    (app, t) async {
      PrismButton send() => t.widget<PrismButton>(keyOf('work-send'));
      expect(send().label, '按此安排');
      expect(send().onPressed, isNull);
      await app.click(find.text('上午'));
      expect(send().onPressed, isNotNull);
      await app.text(_field('wait-input-count'), '');
      expect(send().onPressed, isNull);
      await app.restart(route: _route);
      expect(send().onPressed, isNull);
      await app.click(find.text('补充'));
      await app.text(_field('reply-field'), '暂不限定次数');
      await app.click(keyOf('work-send'));
      final data = await queued(app);
      expect(data.mapAt('answers')!.containsKey('count'), isFalse);
      expect(data['text'], '时间段：上午；日期：周一；提醒：否；暂不限定次数');
    },
    form: {..._form, 'allowDefaultSubmit': false, 'submitLabel': '按此安排'},
  );

  scenario('overlong answers show a recoverable inline error and preserve the draft', (
    app,
    t,
  ) async {
    final tooLong = 'a' * 2049;
    await app.text(_field('wait-input-count'), tooLong);
    await app.click(find.text('补充'));
    await app.text(_field('reply-field'), '保留我的说明');
    expect(find.textContaining('2048 个字符'), findsOneWidget);
    expect(t.widget<PrismButton>(keyOf('work-send')).onPressed, isNull);
    final draft = (await app.request(const GetDraft(_draftKey)))!;
    expect(draft['text'], '保留我的说明');
    expect(draft['summary'], isNot(contains('保留我的说明')));
    expect(draft.mapAt('answers')!['count'], tooLong);
    expect((await app.request(const GetStatus())).pending, 0);
    await app.text(_field('wait-input-count'), '2次');
    expect(find.textContaining('2048 个字符'), findsNothing);
    await app.click(keyOf('work-send'));
    expect((await queued(app))['text'], endsWith('总次数：2次；保留我的说明'));
  });

  scenario(
    'malformed forms fall back to a normal inline reply and title',
    (app, t) async {
      expect(find.text('「$_question」'), findsOneWidget);
      expect(find.text('发送回答'), findsOneWidget);
      expect(t.widget<PrismButton>(keyOf('work-send')).onPressed, isNull);
      await app.text(_field('reply-field'), '周四上午');
      await app.click(keyOf('work-send'));
      expect(await queued(app), {
        'workId': 'ask',
        'expected': 2,
        'action': 'reply',
        'text': '周四上午',
      });
    },
    form: const {'fields': []},
    duplicate: false,
  );

  final composer = find.byType(MainComposer);
  final composerText = find.descendant(of: composer, matching: find.byType(TextField));
  final send = find.descendant(of: composer, matching: find.text('发送'));

  scenario('a plain chat reply resumes the only waiting work and consumes just the chat draft', (
    app,
    t,
  ) async {
    await app.click(find.text('补充'));
    await app.text(_field('reply-field'), '尚未发送的表单意见');
    await app.text(composerText, '改成周二吧');
    await app.click(send);
    expect(await queued(app), {'workId': 'ask', 'expected': 2, 'action': 'reply', 'text': '改成周二吧'});
    expect(await app.request(const GetDraft('chat:chat')), isNull);
    expect((await app.request(const GetDraft(_draftKey)))!['text'], '尚未发送的表单意见');
    expect((await app.request(const LoadConversationDetail('chat'))).messages, hasLength(1));
    expect(t.widget<MainComposer>(composer).waiting, isNull);
  });

  scenario(
    'ambiguous waiting questions leave new chat messages independent',
    (app, t) async {
      expect(t.widget<MainComposer>(composer).waiting, isNull);
      await app.text(composerText, '新话题');
      await app.click(send);
      expect((await app.request(const LoadConversationDetail('chat'))).messages.last.text, '新话题');
    },
    multiple: true,
    form: null,
  );

  scenario('chat attachments still create a referenced message during a wait', (app, t) async {
    await app.text(composerText, '参考这张照片');
    await app.click(
      find.descendant(
        of: composer,
        matching: find.byWidgetPredicate(
          (widget) => widget is PrismIconButton && widget.icon == PrismIcons.attachment,
        ),
      ),
    );
    await app.click(send);
    final detail = await app.request(const LoadConversationDetail('chat'));
    expect(detail.messages.last.text, '参考这张照片');
    expect(detail.messages.last.refs, hasLength(1));
    expect(detail.pendingWork, isEmpty);
  });

  testWidgets(
    'a restarted chat loads the receipt and undo still targets only actions',
    (t) async {
      final app = PhaseApp(t);
      try {
        await app.start(route: '/assistant?tab=chat&chat=prism%3Amain');
        await app.click(find.text('采纳排期'));
        expect(find.text('已加入日程'), findsOneWidget);
        expect((await app.request(const GetObject('plan')))!.v, 2);
        await app.restart(route: '/assistant?tab=chat&chat=prism%3Amain');
        final proposal = t.widget<Proposal>(find.byType(Proposal));
        expect(proposal.adopted, isTrue);
        expect(proposal.adoption!.actions, isNotEmpty);
        expect(proposal.canUndo, isTrue);
        expect(t.widget<ScheduleProposalCard>(find.byType(ScheduleProposalCard)).onUndo, isNotNull);
        await app.click(
          find.descendant(of: find.byType(ScheduleProposalCard), matching: find.text('撤回')),
        );
        expect((await app.request(const GetObject('plan')))!.status, 'adopted');
        expect((await app.request(const GetObject('plan')))!.v, 2);
        await app.restart(route: '/assistant?tab=chat&chat=prism%3Amain');
        expect(t.widget<Proposal>(find.byType(Proposal)).canUndo, isFalse);
        expect(
          find.descendant(of: find.byType(ScheduleProposalCard), matching: find.text('撤回')),
          findsNothing,
        );
        expect(
          (await app.request(const ListObjects('action'))).where((a) => a.title == '挑开篇照片'),
          isEmpty,
        );
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final passReceipt in [true, false]) {
    testWidgets('fresh peer card uses a ${passReceipt ? 'supplied' : 'loaded'} receipt', (t) async {
      final app = PhaseApp(t);
      try {
        const previous = {
          'v': 1,
          'title': '原日程',
          'start': '2099-01-02T08:00:00Z',
          'end': '2099-01-02T09:00:00Z',
          'fixed': false,
          'zone': 'Asia/Shanghai',
        };
        const slots = [
          {
            'id': 'moved',
            'v': 1,
            'title': '移动',
            'start': '2099-01-02T10:00:00Z',
            'end': '2099-01-02T11:00:00Z',
          },
          {'title': '新增', 'start': '2099-01-02T12:00:00Z', 'end': '2099-01-02T13:00:00Z'},
        ];
        await app.start(
          populated: false,
          seed: (path, key, projection) {
            final dao = ObjectDao(EncryptedDb.open(path, key), projection);
            try {
              dao.write(() {
                dao.putHead(object('action', 'moved', slots.first, v: 2));
                dao.putHead(object('action', 'new', slots.last));
                dao.putHead(object('action', 'unrelated', slots.last));
                dao.putHead(
                  object('artifact', 'plan', {
                    'kind': 'plan',
                    'status': 'adopted',
                    'slots': slots,
                    'adoption': {
                      'actions': [
                        {'id': 'moved', 'v': 2, 'previous': previous},
                        {'id': 'new', 'v': 1},
                      ],
                    },
                  }, v: 2),
                );
              });
            } finally {
              dao.db.close();
            }
          },
        );
        final plan = await app.request(const GetObject('plan')) as ArtifactObject;
        await pumpComponent(
          t,
          UncontrolledProviderScope(
            container: app.container,
            child: Proposal(
              slots: plan.slots,
              source: plan.ref,
              adopted: true,
              adoption: passReceipt ? plan.adoption : null,
            ),
          ),
          reduced: true,
        );
        await app.settle();
        expect(find.text('撤回'), findsOneWidget);
        if (!passReceipt) {
          // A different device edited one target while the card was open.
          await app.request(
            const SaveEdits([
              Edit('action', {'title': '已修改'}, id: 'moved', expected: 2),
            ]),
          );
        }
        await app.click(find.text('撤回'));
        final moved = (await app.request(const GetObject('moved')))!;
        expect(moved.v, 3);
        if (passReceipt) {
          expect(await app.request(const GetObject('new')), isNull);
          for (final field in previous.keys.where((key) => key != 'v')) {
            expect(moved.data[field], previous[field], reason: field);
          }
        } else {
          expect(moved.title, '已修改');
          expect((await app.request(const GetObject('new')))!.v, 1);
          expect(find.text('撤回'), findsNothing);
        }
        expect((await app.request(const GetObject('unrelated')))!.v, 1);
        expect((await app.request(const GetObject('plan')))!.toJson(), plan.toJson());
        expect(t.takeException(), isNull);
      } finally {
        await app.close();
      }
    });
  }

  testWidgets('accepting a remote draft at the same version clears the card undo state', (t) async {
    final app = PhaseApp(t);
    try {
      await app.start();
      final plan = await app.request(const GetObject('plan')) as ArtifactObject;
      Future<void> show(int version, bool adopted) async {
        await pumpComponent(
          t,
          UncontrolledProviderScope(
            container: app.container,
            child: Proposal(
              key: ValueKey(version),
              source: SourceRef('plan', v: version),
              slots: plan.slots,
              adopted: adopted,
            ),
          ),
          reduced: true,
        );
        await app.settle();
      }

      await show(1, false);
      await app.click(find.text('采纳排期'));
      await show(2, true);
      expect(find.text('撤回'), findsOneWidget);
      await show(2, false);
      expect(find.text('已加入日程'), findsNothing);
      expect(find.text('撤回'), findsNothing);
      expect(find.text('采纳排期'), findsOneWidget);
    } finally {
      await app.close();
    }
  });

  testWidgets('slot ranges use local dates and elapsed durations, with a change badge', (t) async {
    final clock = PrismClock(zoneId: 'Asia/Shanghai', now: () => DateTime.utc(2026, 12, 21));
    final today = PlanSlot({
      'id': 'prior',
      'v': 1,
      'title': '运动',
      'start': '2026-12-21T06:45:00Z',
      'end': '2026-12-21T07:15:00Z',
    });
    final later = PlanSlot({
      'title': '读书',
      'start': '2026-12-22T15:00:00Z',
      'end': '2026-12-22T16:30:00Z',
    });
    Future<void> show(List<PlanSlot> slots) => pumpComponent(
      t,
      ProviderScope(
        overrides: [clockProvider.overrideWithValue(clock)],
        child: Proposal(slots: slots),
      ),
      reduced: true,
      width: 350,
    );
    await show([today]);
    expect(find.byType(ScheduleProposalCard), findsOneWidget);
    expect(find.text('14:45–15:15 · 30分钟'), findsOneWidget);
    expect(find.text('调整已有日程'), findsOneWidget);
    await show([today, later]);
    expect(find.text('2026.12.21 14:45–15:15 · 30分钟'), findsOneWidget);
    expect(find.text('2026.12.22 23:00–2026.12.23 00:30 · 1小时30分钟'), findsOneWidget);
    expect(find.text('调整已有日程'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('tool indicators distinguish errors, pending results and conflict reasons', (
    t,
  ) async {
    final message =
        object('message', 'turn', {'role': 'assistant', 'workId': 'ask'}) as MessageObject;
    for (final (result, reason, expected) in <(String, String?, String)>[
      ('not_found', null, '找不到目标'),
      ('precondition_failed', null, '前置条件未满足'),
      ('conflict', 'schedule_conflict', '时间有冲突'),
      ('conflict', 'already_adopted', '草案已采纳'),
      ('invalid', 'ambiguous_drafts', '存在多份草案'),
      ('denied', 'form_reply_cannot_authorize', '表单回复不能直接写入日程'),
      ('conflict', 'draft_modified_after_confirmation', '草案已更新'),
      ('conflict', 'version_mismatch', '版本已变化'),
      ('pending', null, '待处理'),
      ('running', null, '进行中'),
      ('queued', null, '已排队'),
      ('unknown', null, '结果待核对'),
    ]) {
      expect(resultLabel(result, reason: reason), expected);
      final event = Activity({
        'id': 'log',
        'workId': 'ask',
        'operation': 'commit_schedule',
        'result': result,
        'reason': ?reason,
      });
      await pumpComponent(
        t,
        ProviderScope(child: MessageTurn(message, activity: [event])),
        reduced: true,
      );
      expect(find.text('确认写入日程 · $expected'), findsOneWidget);
      final tool = find.byType(ToolRunSummary);
      final step = t.widget<ToolRunSummary>(tool).steps.single;
      expect(step.failure ?? step.pending, expected);
      final dot = find.descendant(of: tool, matching: find.byType(FadeTransition));
      final box = t.widget<Container>(find.descendant(of: dot, matching: find.byType(Container)));
      final tokens = t.element(tool).prism;
      expect(
        (box.decoration! as BoxDecoration).color,
        event.pending ? tokens.sigWait : tokens.sigErr,
      );
    }
  });

  testWidgets('tool disclosure uses current labels and distinguishes all nine failures', (t) async {
    const tools = [
      'propose_schedule',
      'commit_schedule',
      'search_memory',
      'get_day_context',
      'read_evidence',
      'follow_links',
      'discover',
      'describe',
      'invoke',
      'apply_change',
      'record_decision',
      'get_work',
      'request_wait',
      'checkpoint',
    ];
    const failures = [
      'invalid',
      'conflict',
      'denied',
      'expired',
      'extension',
      'unavailable',
      'failed',
      'not_found',
      'precondition_failed',
    ];
    final message =
        object('message', 'turn', {'role': 'assistant', 'workId': 'ask', 'text': '请检查'})
            as MessageObject;
    await pumpComponent(
      t,
      ProviderScope(
        child: MessageTurn(
          message,
          activity: [
            for (final (i, tool) in tools.indexed)
              Activity({
                'id': 'step$i',
                'workId': 'ask',
                'operation': tool,
                'result': i < failures.length ? failures[i] : 'ok',
              }),
          ].reversed.toList(),
        ),
      ),
      reduced: true,
    );
    expect(find.text('生成日程草案 · 无效'), findsOneWidget);
    await t.tap(
      find.descendant(of: find.byType(ToolRunSummary), matching: find.byType(PrismPressable)),
    );
    await t.pumpAndSettle();
    for (final name in [
      '生成日程草案',
      '确认写入日程',
      '查找资料',
      '查阅日程',
      '无效',
      '版本已变化',
      '找不到目标',
      '前置条件未满足',
      '未获准',
      '已到期',
      '扩展出错',
      '暂不可用',
      '失败',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    for (final tool in tools) {
      expect(operationLabel(tool), isNot('操作'));
    }
    expect(find.text('使用工具'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
