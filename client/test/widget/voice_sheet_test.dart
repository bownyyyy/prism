import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/voice/xfyun_iat.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/voice.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    final mobile = platform == TargetPlatform.android;
    final variant = TargetPlatformVariant.only(platform);
    final size = mobile ? const Size(360, 740) : const Size(1220, 800);
    testWidgets('Unpaired sheet keeps the draft, opens secured settings and clears saved keys', (
      tester,
    ) async {
      final app = PhaseApp(tester, platform: TestHost());
      try {
        await app.start(route: '/capture?voice=1', size: size, populated: false);
        await app.settle();
        expect(find.byType(VoiceSheet), findsOneWidget);
        expect(find.text('尚未配置听写'), findsOneWidget);
        await app.text(keyOf('transcript'), '直接写下');
        await app.click(find.text('去设置'));
        expect(app.path, '/settings?tab=voice');
        expect(find.text('未配置'), findsOneWidget);
        await app.click(find.text('配置本机'));
        for (final key in ['APPID', 'APIKey', 'APISecret']) {
          final field = find.descendant(of: keyOf('voice-$key'), matching: find.byType(TextField));
          expect(tester.widget<TextField>(field).obscureText, isTrue);
          expect(tester.widget<TextField>(field).enableIMEPersonalizedLearning, isFalse);
          await app.text(field, 'unit-$key');
        }
        await app.click(find.text('保存本机配置'));
        expect(find.text('本机加密配置'), findsOneWidget);
        expect((await app.request(const GetVoiceConfigStatus())).localConfigured, isTrue);
        await app.click(find.text('更换配置'));
        for (final key in ['APPID', 'APIKey', 'APISecret']) {
          final field = find.descendant(of: keyOf('voice-$key'), matching: find.byType(TextField));
          expect(tester.widget<TextField>(field).controller!.text.isEmpty, isTrue);
        }
        await app.click(find.text('清除本机配置'));
        expect((await app.request(const GetVoiceConfigStatus())).localConfigured, isFalse);
        expect((await app.request(const GetStatus())).pending, 0);
        expect((await app.request(const GetDraft('voice:main')))?['text'] == '直接写下', isTrue);
      } finally {
        await app.close();
      }
    }, variant: variant);

    testWidgets('Network drop, correction, segment cap, caret insertion and manual takeover', (
      tester,
    ) async {
      final app = PhaseApp(tester);
      try {
        await app.start(route: '/capture?voice=1', size: size, populated: false);
        expect(find.text('聆听中…'), findsOneWidget);
        app.host.voice.say('始末', db: -18);
        await app.settle();
        app.host.voice.say('始末', done: true, issue: VoiceIssue.networkLost);
        await app.settle();
        expect(find.text('听写连接中断'), findsOneWidget);
        final editor = tester.widget<TextField>(keyOf('transcript')).controller!;
        expect(editor.text == '始末', isTrue);
        editor.selection = const TextSelection.collapsed(offset: 1);
        await app.click(keyOf('voice-wave'));
        app.host.voice.say('中');
        await app.settle();
        app.host.voice.say('之间', done: true, issue: VoiceIssue.segmentLimitReached);
        await app.settle();
        expect(editor.text == '始之间末', isTrue);
        expect(find.text('本段听写已结束'), findsOneWidget);
        await app.click(keyOf('voice-wave'));
        await app.click(keyOf('transcript'));
        expect(app.host.voice.cancelled, isTrue);
        await app.text(keyOf('transcript'), '手动编辑');
        app.host.voice.say('late');
        await app.settle();
        expect(editor.text == '手动编辑', isTrue);
        expect((await app.request(const GetStatus())).pending, 0);
      } finally {
        await app.close();
      }
    }, variant: variant);

    testWidgets('Capture is manual until the waveform is pressed, including enlarged type', (
      tester,
    ) async {
      final app = PhaseApp(tester);
      try {
        await app.start(
          route: '/capture',
          size: mobile ? const Size(320, 568) : size,
          populated: false,
          scale: 1.4,
        );
        expect(find.text('听写内容'), findsOneWidget);
        expect(voiceFailure(const WorkerFailure(FailureCode.clockSkew)), VoiceIssue.clockSkew);
        expect(voiceFailure(const WorkerFailure(FailureCode.invalid)), VoiceIssue.authFailed);
        await app.click(keyOf('voice-wave'));
        app.host.voice.say('', done: true, issue: VoiceIssue.clockSkew);
        await app.settle();
        expect(find.text('请检查系统时间设置'), findsOneWidget);
        await app.click(keyOf('voice-wave'));
        app.host.voice.say('', done: true, issue: VoiceIssue.offline);
        await app.settle();
        expect(find.text('听写需要联网'), findsOneWidget);
        await app.text(keyOf('transcript'), '离线输入');
        await app.click(keyOf('voice-save'));
        expect(find.byType(VoiceSheet), findsNothing);
        expect((await app.request(const ListObjects('record'))).first.text == '离线输入', isTrue);
      } finally {
        await app.close();
      }
    }, variant: variant);
  }
}
