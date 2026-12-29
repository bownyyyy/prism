import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/components/prism_omnibox.dart';
import 'package:prism_client/design_system/prism_accents.dart';

import '../helpers/component_pump.dart';
import '../helpers/golden_fonts.dart';

Future<void> _submit(WidgetTester tester, {bool save = false, bool keypad = false}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (save) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(keypad ? LogicalKeyboardKey.numpadEnter : LogicalKeyboardKey.enter);
  if (save) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  late TextEditingController controller;
  late List<String> sent;
  late List<(String, bool)> notes;
  late bool local;
  late bool attached;
  setUp(() {
    controller = TextEditingController();
    sent = <String>[];
    notes = <(String, bool)>[];
    local = false;
    attached = false;
  });
  tearDown(() => controller.dispose());

  Widget box({bool busy = false}) => StatefulBuilder(
    builder: (context, setState) => PrismOmnibox(
      controller: controller,
      localOnly: local,
      busy: busy,
      onSave: (text, {required localOnly}) => notes.add((text, localOnly)),
      onSend: sent.add,
      onVoice: () => controller.text = '听写原文',
      onAttach: () => setState(() => attached = true),
      attachment: attached ? '照片.png' : null,
      onRemoveAttachment: () => setState(() => attached = false),
      onLocalOnlyChanged: (v) => setState(() => local = v),
    ),
  );

  testWidgets(
    'Enter does not submit. Ctrl+Enter and Ctrl+Shift+Enter have separate intents',
    (tester) async {
      await pumpComponent(tester, box());
      final input = find.byType(TextField);
      await tester.enterText(input, '  日程\n第二行 ');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(sent, isEmpty);
      expect(notes, isEmpty);
      final text = controller.text;
      expect(text, contains('\n'));
      await _submit(tester);
      expect(sent, [text]);
      expect(notes, isEmpty);
      await _submit(tester, save: true);
      expect(notes, [(text, false)]);
      expect(controller.text, text);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  // flutter_test maps both Windows Enter keys to one virtual key. The
  // Android hardware-key simulator supplies a distinct numpad Enter event.
  testWidgets('external keyboard numpad sends once', (tester) async {
    await pumpComponent(tester, box());
    await tester.enterText(find.byType(TextField), '键盘输入');
    await _submit(tester, keypad: true);
    expect(sent, ['键盘输入']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('IME composition and whitespace cannot send or save until committed', (tester) async {
    await pumpComponent(tester, box());
    await tester.showKeyboard(find.byType(TextField));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'pin',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      ),
    );
    await tester.pump();
    await _submit(tester);
    await _submit(tester, save: true);
    expect(sent, isEmpty);
    expect(notes, isEmpty);
    await tester.enterText(find.byType(TextField), '   \n');
    await _submit(tester);
    await _submit(tester, save: true);
    expect(sent, isEmpty);
    expect(notes, isEmpty);
    await tester.enterText(find.byType(TextField), '拼音已选好');
    await _submit(tester);
    expect(sent, ['拼音已选好']);
  });

  testWidgets('voice goes into the editable field, local-only blocks button and key send', (
    tester,
  ) async {
    await pumpComponent(tester, box());
    await tapText(tester, '语音');
    expect(controller.text, '听写原文');
    expect(sent, isEmpty);
    expect(notes, isEmpty);
    await tapText(tester, '仅本机');
    expect(local, isTrue);
    await tester.enterText(find.byType(TextField), '改过的文字');
    await _submit(tester);
    await tapText(tester, '发送');
    expect(sent, isEmpty);
    await tapText(tester, '存笔记');
    expect(notes, [('改过的文字', true)]);
    await tapText(tester, '仅本机');
    await tapText(tester, '发送');
    expect(sent, ['改过的文字']);
  });

  testWidgets('attachment can be removed, sending is locked while busy', (tester) async {
    await pumpComponent(tester, box());
    await tester.tap(find.byTooltip('添加附件或照片'));
    await tester.pumpAndSettle();
    expect(find.text('照片.png'), findsOneWidget);
    await tapText(tester, '存笔记');
    expect(notes, [('', false)]);
    await tester.tap(find.byTooltip('移除附件'));
    await tester.pumpAndSettle();
    expect(find.text('照片.png'), findsNothing);
    controller.text = '正在提交';
    await pumpComponent(tester, box(busy: true));
    await tapText(tester, '发送');
    await tapText(tester, '存笔记');
    expect(sent, isEmpty);
    expect(notes, hasLength(1));
  });

  testWidgets('focus draws an accent ring and extra lines grow the field', (tester) async {
    await pumpComponent(tester, box(), width: 380);
    final before = tester.getSize(find.byType(PrismOmnibox));
    await tester.enterText(find.byType(TextField), '第一行\n第二行\n第三行');
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(PrismOmnibox)).height, greaterThan(before.height));
    final panel = tester.widget<AnimatedContainer>(
      find
          .descendant(of: find.byType(PrismOmnibox), matching: find.byType(AnimatedContainer))
          .first,
    );
    expect(
      ((panel.decoration! as BoxDecoration).border! as Border).top.color,
      PrismAccents.cobalt.light.accent,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).textInputAction,
      TextInputAction.newline,
    );
    expect(tester.takeException(), isNull);
  });
}
