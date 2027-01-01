import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/settings/skills.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase3_app.dart';

const _route = '/settings?tab=skills';
const _markdown = '''---
name: weekly-review
description: 每周复盘时
allowed-tools: shell
---
按我提供的记录整理，不推测原因。''';

class _Files extends FileAccess {
  @override
  Future<List<PickedContent>> pick({bool images = false}) async => [
    (name: 'SKILL.md', bytes: utf8.encode(_markdown)),
  ];
}

class _Library extends Library {
  _Library(super.worker);
  int catalogReads = 0;
  @override
  Future<T> request<T>(DataRequest<T> request) async {
    if (request is ListBuiltinSkills) {
      catalogReads++;
      return <SkillInfo>[
            (
              id: 'prism:skill:record-design',
              version: 1,
              title: '记录本设计',
              whenToUse: '设计记录本时',
              text: '同类选项可以多选。',
              status: 'active',
              writable: false,
              blocked: false,
              restorable: false,
            ),
          ]
          as T;
    }
    return super.request(request);
  }
}

Future<SkillInfo> _only(PhaseApp app) async => (await app.request(const ListSkills())).single;

void _seed(String path, Uint8List key, Projection projection) {
  final dao = ObjectDao(EncryptedDb.open(path, key), projection);
  try {
    dao.write(() {
      for (final (id, title, trigger, status) in [
        ('gym', '训练日志', '我说今天练了什么时，记到健身记录本。', 'active'),
        ('brew', '手冲咖啡', '记录冲煮参数时，按我的习惯换算粉水比。', 'active'),
        ('books', '阅读摘记', '我分享书摘时，分开保留原文和感想。', 'draft'),
      ]) {
        final skill = PrismObject.fromJson({
          'id': id,
          'type': 'skill',
          'v': 1,
          'author': status == 'draft' ? 'bot' : 'user',
          'created': '2026-12-28T13:00:00Z',
          'data': {'title': title, 'whenToUse': trigger, 'text': '沿用已有的记录本。', 'status': status},
        });
        dao.putHead(skill);
        dao.putHistory(skill);
      }
    });
  } finally {
    dao.db.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  void scenario(
    String name,
    Future<void> Function(PhaseApp, WidgetTester) run, {
    bool phone = false,
    bool seeded = false,
    double scale = 1,
  }) {
    testWidgets(
      name,
      (t) async {
        final app = PhaseApp(t);
        try {
          await app.start(
            route: seeded ? '/settings' : _route,
            populated: false,
            size: phone ? Size(scale == 1 ? 390 : 320, 844) : const Size(1280, 800),
            scale: scale,
            seed: seeded ? _seed : null,
          );
          await run(app, t);
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(phone ? TargetPlatform.android : TargetPlatform.windows),
    );
  }

  scenario('An archived extension opens skill management without activating it', (app, t) async {
    final saved = await app.request(
      const SaveSkill(title: '阅读摘记', whenToUse: '分享书摘时', text: '区分摘录和感想。'),
    );
    await app.request(ArchiveSkill(saved, archived: true));
    app.go('/extensions?id=${saved.id}');
    await app.settle();
    expect(t.widget<PrismSwitch>(keyOf('extension-toggle')).onChanged, isNull);
    await app.click(find.text('管理我的技能'));
    expect(app.path, _route);
    await app.click(find.text('已归档'));
    await app.click(find.text('恢复'));
    expect((await _only(app)).status, 'disabled');
  });

  for (final phone in [false, true]) {
    scenario(
      'Skills open from settings and toggles persist on ${phone ? 'phone' : 'desktop'}',
      (app, t) async {
        await app.click(find.text('技能'));
        expect(app.path, _route);
        expect(find.text('我的技能'), findsOneWidget);
        expect(find.text('内置技能'), findsOneWidget);
        expect(find.byType(PrismSwitch), findsNWidgets(3));
        await expectLater(
          keyOf('phase2-root'),
          matchesGoldenFile('../golden/phase2/08-skills${phone ? '-mobile' : ''}.png'),
        );
        await app.click(find.text('阅读摘记'));
        expect(find.textContaining('这是草稿'), findsOneWidget);
        await app.click(find.byTooltip('关闭'));
        expect((await app.request(const GetObject('books')))!.status, 'draft');
        await app.click(keyOf('skill-toggle-books'));
        await app.restart(route: _route);
        expect(t.widget<PrismSwitch>(keyOf('skill-toggle-books')).value, isTrue);
        await app.click(keyOf('skill-toggle-books'));
        expect((await app.request(const GetObject('books')))!.status, 'disabled');
      },
      phone: phone,
      seeded: true,
    );

    scenario(
      'Import previews text, rejects duplicate names and restores to disabled on ${phone ? 'phone' : 'desktop'}',
      (app, t) async {
        await app.click(find.text('导入'));
        await app.click(find.text('选择 SKILL.md'));
        expect(find.textContaining('请选择一个'), findsOneWidget);
        await app.text(find.byType(TextField), _markdown);
        await app.click(find.text('预览'));
        expect(find.text('预览导入'), findsOneWidget);
        expect(find.text('weekly-review'), findsOneWidget);
        expect(find.text('每周复盘时'), findsOneWidget);
        expect(await app.request(const ListSkills()), isEmpty);
        if (phone) {
          await expectLater(
            keyOf('phase2-root'),
            matchesGoldenFile('../golden/phase2/08-skill-import-mobile.png'),
          );
        }
        await app.text(fieldWithin('skill-title'), '周末回顾');
        await app.click(find.text('保存'));
        final skill = await _only(app);
        expect(skill.status, 'disabled');
        expect(skill.text, '按我提供的记录整理，不推测原因。');
        expect(skill.whenToUse, '每周复盘时');
        expect((await app.request(GetObject(skill.id)))!.data['imported'], true);
        expect(
          (await app.request(GetObject(skill.id)))!.data.containsKey('allowed-tools'),
          isFalse,
        );
        await app.click(keyOf('skill-toggle-${skill.id}'));
        expect((await _only(app)).status, 'active');
        await app.click(find.byTooltip('新建技能'));
        await app.text(fieldWithin('skill-title'), '周末回顾');
        await app.text(fieldWithin('skill-when'), '周末');
        await app.text(fieldWithin('skill-text'), '重复的内容');
        await app.click(find.text('保存'));
        expect(find.textContaining('已有同名技能'), findsOneWidget);
        await app.click(find.text('取消'));
        expect((await _only(app)).text, skill.text);
        await app.click(find.text('周末回顾'));
        await app.click(find.text('归档'));
        expect((await _only(app)).status, 'archived');
        expect(find.text('周末回顾'), findsNothing);
        await app.click(find.text('已归档'));
        await app.click(find.text('恢复'));
        expect((await _only(app)).status, 'disabled');
        expect(find.text('已归档'), findsNothing);
      },
      phone: phone,
    );
  }

  scenario('Create, edit and inspect the old skill before restoring it', (app, t) async {
    await app.click(find.byTooltip('新建技能'));
    await app.text(fieldWithin('skill-title'), '阅读摘记');
    await app.text(fieldWithin('skill-when'), '整理摘录时');
    await app.text(fieldWithin('skill-text'), '分开保留引文和感想。');
    await app.click(find.text('保存'));
    await app.click(find.text('阅读摘记'));
    await app.click(find.text('编辑'));
    await app.text(fieldWithin('skill-text'), '只保留引文。');
    await app.click(find.text('保存'));
    final before = await _only(app);
    expect(before.text, '只保留引文。');
    await app.click(find.text('阅读摘记'));
    await app.click(find.text('历史版本'));
    await app.click(find.text('第 1 版'));
    expect(find.text('分开保留引文和感想。', findRichText: true), findsOneWidget);
    expect((await _only(app)).text, before.text);
    await app.click(find.text('恢复此版'));
    final restored = await _only(app);
    expect(restored.version, greaterThan(before.version));
    expect(restored.text, '分开保留引文和感想。');
    expect(restored.status, 'disabled');
  });

  scenario(
    'Unpaired phone can save personal skills at large type',
    (app, t) async {
      await app.click(find.text('内置技能'));
      expect(find.textContaining('配对个人服务器'), findsOneWidget);
      await app.click(find.byTooltip('新建技能'));
      await app.text(fieldWithin('skill-title'), '训练日志');
      await app.text(fieldWithin('skill-when'), '我说今天练了什么时');
      await app.text(fieldWithin('skill-text'), '不补充没说的内容。');
      await app.click(find.text('保存'));
      expect((await _only(app)).status, 'disabled');
      expect(find.text('训练日志'), findsOneWidget);
    },
    phone: true,
    scale: 2,
  );

  scenario('On-demand read-only built-in can be copied, files require explicit save', (
    app,
    t,
  ) async {
    final library = _Library(app.worker);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          libraryProvider.overrideWithValue(library),
          filesProvider.overrideWithValue(_Files()),
        ],
        child: MaterialApp(
          theme: PrismTokens.light().themeData(),
          home: const Scaffold(body: SingleChildScrollView(child: SkillsPage())),
        ),
      ),
    );
    await app.settle();
    expect(library.catalogReads, 0);
    await app.click(find.text('内置技能'));
    expect(library.catalogReads, 1);
    await app.click(find.text('记录本设计'));
    expect(find.text('编辑'), findsNothing);
    expect(find.text('归档'), findsNothing);
    await app.click(find.text('复制到我的技能'));
    await app.text(fieldWithin('skill-text'), '优先复用已有记录本。');
    await app.click(find.text('保存'));
    final copy = await _only(app);
    expect(copy.title, '我的记录本设计');
    expect(copy.status, 'disabled');
    expect(copy.text, '优先复用已有记录本。');
    await app.click(find.text('记录本设计'));
    expect(find.text('同类选项可以多选。', findRichText: true), findsOneWidget);
    await app.click(find.byTooltip('关闭'));
    await app.click(find.text('导入'));
    await app.click(find.text('选择 SKILL.md'));
    expect(find.text('weekly-review'), findsOneWidget);
    expect((await _only(app)).id, copy.id);
    await app.click(find.text('取消'));
    expect((await _only(app)).id, copy.id);
  });
}
