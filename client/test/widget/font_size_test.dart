import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/features/today/today.dart';
import 'package:prism_client/shell/command_palette.dart';
import 'package:prism_client/shell/history_drawer.dart';
import 'package:prism_client/shell/mobile_shell.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase4_seed.dart';

const _screens = {
  'today': '/today',
  'notes': '/notes',
  'reading': '/notes/river',
  'writing': '/notes/write',
  'collections': '/collections',
  'graph': '/graph?id=walk0',
  'assistant': '/assistant',
  'appearance': '/settings',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    final phone = platform == TargetPlatform.android;
    final variant = TargetPlatformVariant.only(platform);
    final sizes = phone
        ? const [Size(360, 740), Size(390, 844), Size(430, 932)]
        : const [Size(720, 800), Size(1280, 800), Size(1600, 960)];

    testWidgets(
      'appearance applies before restart, remembers custom size and follows live OS changes',
      (t) async {
        final app = PhaseApp(t);
        try {
          expect(PrismTypography.reading.fontSize, phone ? 17 : 16);
          expect(PrismTypography.writing.fontSize, PrismTypography.reading.fontSize);
          expect(PrismTypography.caption.fontSize, phone ? 13 : 12);
          expect(PrismTypography.navigation.fontSize, phone ? 13 : 14);
          expect(PrismTypography.heading.fontSize, phone ? 22 : 20);
          expect(PrismTypography.title.fontSize, phone ? 26 : 24);
          await app.start(
            route: '/settings',
            size: sizes[1],
            scale: 1.75,
            preferences: const {'mode': 'dark', 'legacy': 'preserve'},
          );
          final preview = keyOf('font-preview-body');
          final shell = phone ? find.byType(MobileShell) : keyOf('sidebar');
          final body = phone ? 16.0 : 14.5;
          void check(double factor, String value) {
            final paragraph = t.renderObject<RenderParagraph>(preview);
            expect(paragraph.textScaler.scale(body), closeTo(body * factor, .001));
            expect(t.widget<Text>(preview).style!.fontSize, body);
            expect(t.element(shell).scale, closeTo(factor, .001));
            expect(t.widget<Text>(keyOf('font-percent')).data, value);
            expect(paragraph.didExceedMaxLines, isFalse);
          }

          check(1.75, '系统 · 175%');
          await app.click(keyOf('font-follow'));
          check(1, '标准 · 100%');
          await app.click(keyOf('font-large'));
          check(1.15, '较大 · 115%');
          await app.click(keyOf('font-follow'));
          check(1.75, '系统 · 175%');
          t.platformDispatcher.textScaleFactorTestValue = 2.5;
          await app.settle();
          check(2, '系统 · 200%');
          await app.click(keyOf('font-follow'));
          check(1.15, '较大 · 115%');
          await app.click(keyOf('font-follow'));
          await t.drag(keyOf('font-slider'), const Offset(-400, 0));
          await app.settle();
          check(.9, '较小 · 90%');
          await app.click(keyOf('font-largest'));
          check(1.5, '特大 · 150%');
          await app.restart(route: '/settings');
          check(1.5, '特大 · 150%');
          expect(app.worker.boot.prefs, containsPair('legacy', 'preserve'));
          expect(app.worker.boot.prefs, containsPair('followSystemFontSize', false));
          expect(app.worker.boot.prefs, containsPair('fontPreset', 'largest'));
          await app.click(keyOf('font-follow'));
          await app.restart(route: '/settings');
          check(2, '系统 · 200%');
          expect(app.worker.boot.prefs, containsPair('fontPreset', 'largest'));
        } finally {
          await app.close();
        }
      },
      variant: variant,
    );

    testWidgets('an open dialog and a notice inherit the same live scaler', (t) async {
      final app = PhaseApp(t);
      try {
        await app.start(size: sizes[0], scale: 1.5);
        final root = t.element(find.byType(TodayScreen));
        unawaited(sheetDialog<void>(root, const Text('对话框字号')));
        await app.settle();
        final dialog = find.text('对话框字号');
        expect(t.element(dialog).scale, 1.5);
        t.platformDispatcher.textScaleFactorTestValue = 1.75;
        await app.settle();
        expect(t.element(dialog).scale, 1.75);
        await t.runAsync(
          () => app.container
              .read(preferencesProvider.notifier)
              .change(followSystemFontSize: false, fontPreset: FontPreset.large),
        );
        await app.settle();
        expect(t.element(dialog).scale, closeTo(1.15, .001));
        Navigator.of(t.element(dialog)).pop();
        await app.settle();
        notice(t.element(find.byType(TodayScreen)), '字号设置已保存');
        await app.settle();
        expect(t.element(find.text('字号设置已保存')).scale, closeTo(1.15, .001));
      } finally {
        await app.close();
      }
    }, variant: variant);

    for (final size in sizes) {
      testWidgets(
        'screens, dock, composer and root overlays at $size',
        (t) async {
          final app = PhaseApp(t);
          try {
            await app.start(size: size, writing: true, online: true, seed: seedPhase4);
            for (final (preset, factor) in [
              for (final preset in FontPreset.values) (preset, preset.percent / 100),
              (null, 1.75),
              (null, 2.0),
            ]) {
              t.platformDispatcher.textScaleFactorTestValue = preset == null ? factor : 1.75;
              final prefs = app.container.read(preferencesProvider.notifier);
              await t.runAsync(
                () => prefs.change(followSystemFontSize: preset == null, fontPreset: preset),
              );
              for (final route in [
                ..._screens.values,
                '/collections/films',
                '/collections/coffee',
              ]) {
                app.go(route);
                await app.settle(loops: 3);
                expect(find.text('暂时无法显示，请重新打开'), findsNothing, reason: '$route $factor');
                if (phone && !Uri.parse(route).showMobileDock) {
                  expect(keyOf('mobile-dock'), findsNothing, reason: route);
                  expect(keyOf('voice-orb'), findsNothing, reason: route);
                } else if (phone) {
                  final dock = t.getRect(keyOf('mobile-dock'));
                  final orb = t.getRect(keyOf('voice-orb'));
                  expect(dock.right + 9, orb.left);
                  for (final tab in ['今日', '笔记', '记录本', '助手']) {
                    final text = find.descendant(
                      of: keyOf('mobile-dock'),
                      matching: find.text(tab),
                    );
                    expect(t.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse);
                    expect(t.getRect(text).bottom, lessThanOrEqualTo(dock.bottom - 5));
                  }
                  if (route == '/today') {
                    expect(
                      t.getRect(find.byType(MainComposer)).bottom,
                      lessThanOrEqualTo(dock.top),
                    );
                  }
                }
                if (route == '/notes' && factor >= 1.3) {
                  final longTitle = find.descendant(
                    of: keyOf('note-excerpt'),
                    matching: find.text('读到这里，我倒觉得慢一点未必看得更清楚'),
                  );
                  expect(t.renderObject<RenderParagraph>(longTitle).didExceedMaxLines, isFalse);
                }
                if (route == '/settings') {
                  expect(t.element(keyOf('font-preview-body')).scale, closeTo(factor, .001));
                  if (phone) {
                    for (final title in ['外观', '设备', '冲突 1', '语音']) {
                      final tab = find.text(title).first;
                      await t.ensureVisible(tab);
                      await t.pump();
                      expect(t.getRect(tab).right, lessThan(size.width));
                      expect(t.renderObject<RenderParagraph>(tab).didExceedMaxLines, isFalse);
                    }
                  }
                }
                if (route != '/today') continue;
                final root = t.element(find.byType(TodayScreen));
                for (final (open, type) in [
                  (() => openHistory(root), HistoryDrawer),
                  (() => openVoiceSheet(root, autoDictate: false), VoiceSheet),
                  (() => openPalette(root), CommandPalette),
                ]) {
                  unawaited(open());
                  await app.settle(loops: 3);
                  final overlay = t.element(find.byType(type));
                  expect(overlay.scale, closeTo(factor, .001));
                  Navigator.of(overlay).pop();
                  await app.settle(loops: 2);
                }
              }
            }
          } finally {
            await app.close();
          }
        },
        variant: variant,
        timeout: const Timeout(Duration(minutes: 3)),
      );
    }

    // Opt-in review captures, separate from the checked-in golden baselines.
    const output = String.fromEnvironment('PRISM_PREVIEWS');
    if (output.isNotEmpty) {
      testWidgets('render typography previews', (t) async {
        final app = PhaseApp(t);
        final before = debugDisableShadows;
        debugDisableShadows = false;
        try {
          await app.start(size: sizes[1], online: true, writing: true, seed: seedPhase4);
          for (final step in [FontPreset.standard, FontPreset.largest]) {
            app.go('/settings');
            await app.settle();
            await app.click(keyOf('font-${step.name}'));
            for (final entry in _screens.entries) {
              app.go(entry.value);
              await app.settle();
              FocusManager.instance.primaryFocus?.unfocus();
              await app.settle();
              await app.waitForImages();
              final boundary = t.renderObject<RenderRepaintBoundary>(keyOf('phase2-root'));
              final name = '${platform.name}-${step.percent}-${entry.key}';
              await t.runAsync(() async {
                final image = await boundary.toImage(pixelRatio: phone ? 2 : 1);
                try {
                  final data = await image.toByteData(format: ui.ImageByteFormat.png);
                  await File('$output/$name.png').writeAsBytes(data!.buffer.asUint8List());
                } finally {
                  image.dispose();
                }
              });
              expect(t.takeException(), isNull);
            }
          }
        } finally {
          await app.close();
          debugDisableShadows = before;
        }
      }, variant: variant);
    }
  }
}
