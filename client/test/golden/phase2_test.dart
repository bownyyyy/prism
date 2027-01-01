import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/update/update_controller.dart';
import 'package:prism_client/features/assistant/message_turn.dart';
import 'package:prism_client/features/settings/update_section.dart';
import 'package:prism_client/platform/update_bridge.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase2_seed.dart';
import '../helpers/personal_space_seed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  void shot(
    String name,
    String route, {
    bool phone = false,
    bool narrow = false,
    bool dark = false,
    bool rail = false,
    bool recall = false,
    bool voice = false,
    bool connected = false,
    bool personal = false,
    String? view,
    String accent = 'mono',
    double dpr = 1,
  }) {
    testWidgets(
      'Prism 2 · $name',
      (tester) async {
        final disabled = debugDisableShadows;
        debugDisableShadows = false;
        final app = PhaseApp(tester);
        final prefs = <String, Object?>{
          'mode': dark ? 'dark' : 'light',
          'accent': accent,
          'collapsed': rail,
          if (accent == 'custom') 'customHex': '#097C83',
        };
        try {
          await app.start(
            size: phone
                ? const Size(390, 844)
                : narrow
                ? const Size(600, 760)
                : const Size(1280, 800),
            route: route,
            populated: !personal,
            seed: personal
                ? (path, key, p) => seedPersonalSpace(path, key, p, proposal: true)
                : null,
            preferences: prefs,
            reduced: !voice,
            online: true,
            writing: route.contains('write'),
            ask: route.contains('ask'),
            dpr: dpr,
          );
          if (name == '08-mobile-update') {
            app.container.read(updateProvider)
              ..currentVersion = '2.3.0'
              ..currentBuild = 20300
              ..capabilities = UpdateCapabilities(updates: Directory('updates'));
            app.go(settingsPath(5));
            await app.settle();
            expect(app.path, '/settings?tab=update');
            final tabs = find.byType(Segments);
            expect(tester.widget<Segments>(tabs).index, 5);
            expect(tester.getRect(tabs).contains(tester.getCenter(find.text('更新'))), isTrue);
            expect(find.byType(UpdateSection), findsOneWidget);
          }
          if (name == '01-conversations-mobile') await app.click(keyOf('chat-switch'));
          if (view != null) await app.click(find.text(view));
          if (recall) {
            await app.click(find.text('语义'));
            await app.text(notesQuery, '怎样的休息更放松');
            await app.click(find.byTooltip('提交搜索'));
            expect(app.library.recalls, 1);
            expect(keyOf('note-river'), findsOneWidget);
          }
          if (connected) await app.click(find.text('生成配对码'));
          if (name == '08-mobile-voice') await app.click(find.text('配置本机'));
          if (voice) {
            await app.click(keyOf('voice-orb'));
            expect(find.byType(VoiceSheet), findsOneWidget);
            for (final v in [1, 5, 8, 3, 7, 10, 3, 6, 2, 4, 1]) {
              app.host.voice.say(dictation, db: -58 + 5.0 * v);
            }
            await tester.pump(const Duration(seconds: 8));
          }
          FocusManager.instance.primaryFocus?.unfocus();
          await app.settle(loops: 8);
          await app.waitForImages();
          if (name == '01-chat') {
            final speaker = find.descendant(
              of: find.byType(MessageTurn),
              matching: find.text('Prism'),
            );
            final viewport = find
                .ancestor(of: speaker, matching: find.byType(SingleChildScrollView))
                .first;
            expect(tester.getRect(speaker).top, greaterThanOrEqualTo(tester.getRect(viewport).top));
          }
          final boundary = tester.renderObject<RenderRepaintBoundary>(keyOf('phase2-root'));
          final image = await tester.runAsync(() => boundary.toImage(pixelRatio: dpr));
          try {
            await expectLater(image!, matchesGoldenFile('phase2/$name.png'));
          } finally {
            image?.dispose();
          }
          expect(tester.takeException(), isNull);
        } finally {
          await app.close();
          debugDisableShadows = disabled;
        }
      },
      variant: TargetPlatformVariant.only(phone ? TargetPlatform.android : TargetPlatform.windows),
    );
  }

  shot('01-journal', '/today', personal: true);
  shot('01-proposal', '/assistant?tab=chat&chat=chat', personal: true);
  shot('01-side-chats-folded', '/assistant?tab=chat&chat=chat', personal: true, view: '旁聊');
  shot(
    '01-proposal-mobile',
    '/assistant?tab=chat&chat=chat',
    personal: true,
    phone: true,
    dark: true,
  );
  shot('02-calendar', '/notes', personal: true, view: '日历');
  shot('02-calendar-mobile', '/notes', personal: true, view: '日历', phone: true);
  shot('02-timeline', '/notes', personal: true, view: '时间线');
  shot('08-triage', '/settings?tab=triage', personal: true);
  shot('01-chat', '/assistant?tab=chat&chat=prism%3Amain');
  shot('01-chat-mobile', '/assistant?tab=chat&chat=prism%3Amain', phone: true);
  shot('01-conversations-mobile', '/assistant', phone: true);
  shot('01-today-light', '/today');
  shot('01-today-dark', '/today', dark: true);
  shot('01-rail', '/today', rail: true);
  shot('01-focus', '/today?focus=1');
  shot('01-narrow', '/today', narrow: true);
  shot('01-mobile-light', '/today', phone: true);
  shot('01-mobile-dark', '/today', phone: true, dark: true);
  shot('02-read', '/notes/river');
  shot('02-read-dark', '/notes/river', dark: true);
  shot('02-ask', '/notes/river?ask=1');
  shot('02-write', '/notes/write', rail: true);
  shot('02-recall', '/notes/river', recall: true);
  shot('02-mobile', '/notes', phone: true, recall: true);
  shot('02-mobile-read', '/notes/river', phone: true);
  shot('07-voice-light', '/today', phone: true, voice: true);
  shot('07-voice-dark', '/today', phone: true, voice: true, dark: true);
  shot('08-voice', '/settings?tab=voice');
  shot('08-mobile-voice', '/settings?tab=voice', phone: true, dark: true);
  shot('08-mobile-update', '/today', phone: true);
  shot('08-appearance-light', '/settings');
  shot('08-appearance-dark', '/settings', dark: true);
  shot('08-cobalt', '/settings', accent: 'cobalt');
  shot('08-custom', '/settings', accent: 'custom');
  shot('08-devices', '/settings?tab=devices', connected: true);
  shot('08-conflicts', '/settings?tab=conflicts');
  shot('08-mobile-conflicts', '/settings?tab=conflicts', phone: true, dark: true);
  shot('01-150dpi', '/today', dpr: 1.5, accent: 'cobalt');
}
