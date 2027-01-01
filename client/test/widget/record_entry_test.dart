import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/shell/navigation.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase4_app.dart';

Future<void> _open(PhaseApp app, {bool more = false, bool multiple = false}) async {
  await app.request(
    SaveEdits([
      Edit('schema', {
        'title': '训练记录',
        'fields': [
          {'id': 'date', 'type': 'date', 'label': '训练或休息日期', 'required': true},
          {
            'id': 'status',
            'type': 'enum',
            'label': '今天健身了吗？',
            'required': true,
            'options': [
              '练了',
              '没练',
              '计划休息',
              if (more) ...['恢复训练', '暂停训练'],
            ],
          },
          if (multiple)
            {
              'id': 'parts',
              'label': '训练部位',
              'type': 'enum',
              'multiple': true,
              'options': ['胸', '背', '肩', '手臂', '臀腿', '核心'],
            }
          else
            for (final part in const {
              'chest': '胸',
              'back': '背',
              'shoulders': '肩',
              'arms': '手臂',
              'legs': '臀腿',
              'core': '腹部 / 核心',
            }.entries)
              {'id': part.key, 'type': 'boolean', 'label': part.value},
        ],
      }, id: 'training'),
      const Edit('collection', {'title': '健身记录', 'schemaId': 'training'}, id: 'gym'),
      const Edit('view', {
        'title': '日历',
        'kind': 'calendar',
        'collectionId': 'gym',
      }, id: 'calendar'),
    ]),
  );
  app.go(collectionPath('gym', view: 'calendar'));
  await app.waitFor(keyOf('calendar-add'));
  await app.click(keyOf('calendar-add'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  for (final mobile in [false, true]) {
    phase4Test(
      'training multi-select supports direct choices without changing the template on ${mobile ? 'phone' : 'desktop'}',
      (app, t) async {
        await _open(app, multiple: true);
        if (mobile) {
          await app.click(keyOf('input-status-0'));
          await app.click(menuOption('练了'));
        } else {
          await app.click(find.text('练了'));
        }
        expect(find.text('再添一项'), findsNothing);
        for (final option in ['胸', '背', '肩', '肩']) {
          await app.click(find.text(option));
        }
        await app.click(keyOf('entry-save'));
        final row = (await app.request(const ListObjects('entry'))).single;
        expect(row.data.mapAt('values')!['parts'], ['胸', '背']);
        expect((await app.item('training')).v, 1);
      },
      mobile: mobile,
      empty: true,
    );
  }
  phase4Test(
    'desktop menu opens at its own field inside a long record dialog',
    (app, t) async {
      await _open(app, more: true);
      final field = keyOf('input-status-0');
      await app.click(field);
      final option = menuOption('练了');
      final anchor = t.getRect(field);
      final item = t.getRect(option);
      expect(item.top - anchor.bottom, inInclusiveRange(0, 64));
      expect(item.left - anchor.left, inInclusiveRange(0, 32));
      await app.click(option);
      expect(find.descendant(of: field, matching: find.text('练了')), findsOneWidget);
    },
    empty: true,
    size: const Size(1240, 980),
  );

  phase4Test(
    'desktop training form keeps choices together and preserves unanswered fields',
    (app, t) async {
      await _open(app);
      expect(find.text('练了').hitTestable(), findsOneWidget);
      expect(find.text('计划休息').hitTestable(), findsOneWidget);
      expect(t.getCenter(find.text('胸')).dy, t.getCenter(find.text('背')).dy);
      expect(keyOf('entry-save').hitTestable(), findsOneWidget);
      await app.click(keyOf('entry-save'));
      expect(find.textContaining('请填写「今天健身了吗？'), findsOneWidget);
      await app.click(find.text('练了'));
      await app.click(find.byTooltip('胸：是'));
      await app.click(find.byTooltip('背：否'));
      await app.click(find.byTooltip('手臂：是'));
      await app.click(find.byTooltip('手臂：是'));
      await expectLater(
        keyOf('phase2-root'),
        matchesGoldenFile('../golden/phase4/03-entry-desktop.png'),
      );
      await app.click(keyOf('entry-save'));
      final row = (await app.request(const ListObjects('entry'))).single;
      final values = row.data.mapAt('values')!;
      expect(values['date'], isNotEmpty);
      expect(values['status'], '练了');
      expect(values['chest'], true);
      expect(values['back'], false);
      expect(values.containsKey('arms'), isFalse);
      expect(values.containsKey('legs'), isFalse);
    },
    empty: true,
    size: const Size(1120, 720),
  );

  for (final scale in [1.25, 2.0]) {
    phase4Test(
      'desktop training record supports a custom title and large text at $scale',
      (app, t) async {
        await _open(app);
        await app.click(find.text('计划休息'));
        await app.click(find.text('计划休息'));
        await app.click(find.byTooltip('腹部 / 核心：否'));
        await app.click(find.byTooltip('腹部 / 核心：是'));
        await app.click(find.text('添加标题'));
        await app.text(fieldWithin('entry-title'), '拉伸');
        await app.click(keyOf('entry-save'));
        final row = (await app.request(const ListObjects('entry'))).single;
        expect(row.title, '拉伸');
        expect(row.data.mapAt('values')!['status'], '计划休息');
        expect(row.data.mapAt('values')!['core'], true);
      },
      empty: true,
      scale: scale,
      size: const Size(1120, 720),
    );
  }
}
