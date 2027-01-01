import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/features/assistant/assistant.dart';
import 'package:prism_client/features/collections/collections.dart';
import 'package:prism_client/features/graph/graph.dart';
import 'package:prism_client/features/notes/notes.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/features/today/schedule_editor.dart';
import 'package:prism_client/features/today/today.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/swipe_back.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase2_seed.dart';

const _phone = Size(390, 844);
final _android = TargetPlatformVariant.only(TargetPlatform.android);

void _phoneTest(String description, Future<void> Function(PhaseApp, WidgetTester) run) {
  testWidgets(description, (t) async {
    final app = PhaseApp(t);
    try {
      await run(app, t);
    } finally {
      await app.close();
    }
  }, variant: _android);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  for (final populated in [false, true]) {
    _phoneTest('composer padding reopens the IME, chat dismisses it, populated=$populated', (
      app,
      t,
    ) async {
      await app.start(size: _phone, populated: populated, question: false);
      final composer = find.byType(MainComposer);
      final input = find.descendant(of: composer, matching: find.byType(TextField));
      final focus = t.widget<TextField>(input).focusNode!;
      expect(t.widget<TextField>(input).maxLines, 4);
      await t.tapAt(t.getTopLeft(composer) + const Offset(6, 3));
      await t.pump();
      expect(focus.hasFocus, isTrue);
      expect(t.testTextInput.isVisible, isTrue);
      expect(t.widget<TextField>(input).maxLines, 4);
      t.testTextInput.hide();
      expect(focus.hasFocus, isTrue);
      await t.tapAt(t.getBottomLeft(composer) + const Offset(7, -10));
      await t.pump();
      expect(t.testTextInput.isVisible, isTrue);
      final chat = t.getRect(composer).topCenter - const Offset(0, 42);
      await t.tapAt(chat);
      await t.pump();
      expect(focus.hasFocus, isFalse);
      expect(t.testTextInput.isVisible, isFalse);
      await t.tap(find.descendant(of: composer, matching: find.text('存笔记')));
      await t.pump();
      expect(focus.hasFocus, isTrue);
      expect(t.testTextInput.isVisible, isTrue);
      await t.dragFrom(chat, const Offset(0, -90));
      await t.pump();
      expect(t.testTextInput.isVisible, isFalse);
      expect(focus.hasFocus, isFalse);
    });
  }

  _phoneTest('saving a draft releases the busy editor and its next tap reattaches', (app, t) async {
    await app.start(size: _phone, populated: false);
    final composer = find.byType(MainComposer);
    final input = find.descendant(of: composer, matching: find.byType(TextField));
    await app.text(input, '记下今天');
    await app.click(find.descendant(of: composer, matching: find.text('存笔记')));
    expect(t.testTextInput.isVisible, isFalse);
    expect(t.widget<TextField>(input).controller!.text, isEmpty);
    await t.tapAt(t.getTopLeft(composer) + const Offset(6, 5));
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
    expect(t.testTextInput.hasAnyClients, isTrue);
  });

  _phoneTest('gesture clearance survives fractional insets and empty IME dismissal', (
    app,
    t,
  ) async {
    addTearDown(t.view.resetViewInsets);
    addTearDown(t.view.resetViewPadding);
    addTearDown(t.view.resetPadding);
    t.view.viewPadding = const FakeViewPadding(bottom: 24);
    void inset(double height) {
      t.view.viewInsets = FakeViewPadding(bottom: height);
      t.view.padding = FakeViewPadding(bottom: (24 - height).clamp(0, 24));
    }

    inset(0);
    await app.start(size: _phone, populated: false);
    final composer = find.byType(MainComposer);
    final resting = t.getRect(composer);
    for (final h in [0.5, 1.0, 23.0, 24.0]) {
      inset(h);
      await t.pump();
      expect(keyOf('day-pill'), findsOneWidget);
      expect(t.getRect(composer), resting);
      expect(t.getBottomRight(keyOf('mobile-dock')).dy, lessThanOrEqualTo(_phone.height - 24));
    }
    await t.tap(find.byType(TextField));
    await t.pump();
    inset(300);
    await app.settle();
    expect(keyOf('mobile-dock'), findsNothing);
    expect(keyOf('day-pill'), findsNothing);
    expect(t.getBottomRight(composer).dy, closeTo(_phone.height - 300 - 6, .01));
    t.testTextInput.hide();
    inset(1);
    await app.settle();
    expect(t.getRect(composer), resting);
    expect(find.text('发送'), findsNothing);
    await t.tap(find.text('存笔记'));
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
  });

  _phoneTest('notes search margin, blank writing paper and edited paper accept repeated taps', (
    app,
    t,
  ) async {
    await app.start(size: _phone, route: '/notes');
    final query = notesQuery;
    final margin = t.getRect(query).centerLeft - const Offset(6, 0);
    await t.tapAt(margin);
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
    t.testTextInput.hide();
    await t.tapAt(margin);
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
    await t.tapAt(const Offset(8, 480));
    await t.pump();
    expect(t.testTextInput.isVisible, isFalse);
    for (final (path, key) in [
      ('/notes/write', 'write-body'),
      ('/notes/book?edit=1', 'edit-body'),
    ]) {
      app.go(path);
      await app.settle();
      final body = keyOf(key);
      final focus = t.widget<TextField>(body).focusNode!;
      // The editor now has quote and source fields below its body.
      final blank = t.getRect(body).bottomCenter + Offset(0, key == 'write-body' ? 102 : 7);
      await t.tapAt(blank);
      await t.pump();
      expect(focus.hasFocus, isTrue);
      expect(t.testTextInput.isVisible, isTrue);
      t.testTextInput.hide();
      await t.tapAt(blank);
      await t.pump();
      expect(t.testTextInput.isVisible, isTrue);
      await t.dragFrom(blank, const Offset(0, -60));
      await t.pump();
      expect(t.testTextInput.isVisible, isFalse);
    }
  });

  _phoneTest('transcript padding stops dictation and reopens a hidden keyboard above the IME', (
    app,
    t,
  ) async {
    await app.start(size: _phone);
    await app.click(keyOf('voice-orb'));
    app.host.voice.say('开始');
    await app.settle();
    final input = keyOf('transcript');
    final focus = t.widget<TextField>(input).focusNode!;
    await t.tapAt(t.getRect(input).topCenter - const Offset(0, 6));
    await t.pump();
    expect(app.host.voice.cancelled, isTrue);
    expect(focus.hasFocus, isTrue);
    expect(t.testTextInput.isVisible, isTrue);
    addTearDown(t.view.resetViewInsets);
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await app.settle();
    expect(t.getBottomRight(keyOf('voice-surface')).dy, lessThanOrEqualTo(544));
    t.testTextInput.hide();
    await t.tapAt(t.getRect(input).bottomCenter + const Offset(0, 6));
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
    await t.tap(find.text('听写内容'));
    await t.pump();
    expect(t.testTextInput.isVisible, isFalse);
    expect(keyOf('voice-surface'), findsOneWidget);
  });

  _phoneTest('task search reopens and shared fields dismiss outside the field', (app, t) async {
    await app.start(size: _phone, route: '/assistant?tab=tasks');
    for (var i = 0; i < 2; i++) {
      await app.click(find.byTooltip('搜索任务'));
      expect(keyOf('task-search'), findsOneWidget);
      expect(t.testTextInput.isVisible, isTrue);
      t.testTextInput.hide();
    }
    await app.click(find.text('记忆'));
    expect(t.testTextInput.isVisible, isFalse);
    await app.click(keyOf('soul-name'));
    expect(t.testTextInput.isVisible, isTrue);
    await t.tapAt(const Offset(7, 202));
    await t.pump();
    expect(t.testTextInput.isVisible, isFalse);
    app.go('/settings?tab=devices');
    await app.settle();
    await app.click(keyOf('server-url'));
    t.testTextInput.hide();
    await t.tapAt(t.getTopLeft(keyOf('server-url')) + const Offset(12, 4));
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
    await t.dragFrom(const Offset(14, 400), const Offset(0, -64));
    await t.pump();
    expect(t.testTextInput.isVisible, isFalse);
  });

  _phoneTest('schedule dialog and contextual ask stay above the keyboard', (app, t) async {
    await app.start(size: const Size(360, 640), route: '/notes/river?ask=1');
    addTearDown(t.view.resetViewInsets);
    final input = keyOf('ask-input');
    await t.tapAt(t.getRect(input).centerLeft - const Offset(6, 0));
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await app.settle();
    expect(t.getBottomRight(input).dy, lessThan(340));
    await t.tapAt(const Offset(14, 178));
    await t.pump();
    expect(t.testTextInput.isVisible, isFalse);
    t.view.resetViewInsets();
    await app.settle();
    unawaited(editSchedule(t.element(input)));
    await app.settle();
    expect(t.testTextInput.isVisible, isTrue);
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await t.pump();
    expect(t.getBottomRight(keyOf('schedule-title')).dy, lessThanOrEqualTo(340));
    expect(keyOf('schedule-title').hitTestable(), findsOneWidget);
    await t.tap(find.text('添加日程'));
    await t.pump();
    expect(t.testTextInput.isVisible, isFalse);
  });

  _phoneTest('rapid taps and scrubs paint exactly one handset page even during Hero layout', (
    app,
    t,
  ) async {
    await app.start(size: _phone, reduced: false);
    const pages = [TodayScreen, NotesScreen, CollectionsHub, AssistantScreen];
    bool isScreen(Widget w) => pages.contains(w.runtimeType);
    final onstage = find.byWidgetPredicate(isScreen);
    final mounted = find.byWidgetPredicate(isScreen, skipOffstage: false);
    final dock = t.getRect(keyOf('mobile-dock'));
    var current = 0;
    Future<void> check(int next) async {
      final outgoing = t.element(find.byType(pages[current]));
      await t.pump();
      // The incoming page is mounted offstage for Hero measurement. Counting
      // mounted widgets alone misses a completely blank first frame.
      expect(onstage, findsOneWidget, reason: 'measurement frame $current -> $next');
      expect(t.element(onstage), same(outgoing));
      expect(t.getTopLeft(onstage).dx, 0);
      await t.pump();
      expect(mounted, findsOneWidget);
      final page = find.byType(pages[next]);
      final dx = next > current ? 16.0 : -16.0;
      expect(t.getTopLeft(page).dx, closeTo(dx, .01));
      final pane = find.byType(WorkspacePane).first;
      final box = find.descendant(of: pane, matching: find.byType(ColoredBox)).first;
      expect(t.widget<ColoredBox>(box).color, t.element(pane).prism.pane);
      expect(ModalRoute.of(t.element(page))!.reverseTransitionDuration, Duration.zero);
      for (var f = 0; f < 2; f++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(mounted, findsOneWidget);
        expect(t.getTopLeft(page).dx / dx, inExclusiveRange(0, 1));
        expect(t.getRect(keyOf('mobile-dock')), dock);
      }
      current = next;
    }

    Finder tab(int index) => keyOf('mobile-${mobileDestinations[index].path}');
    for (final index in [1, 2, 3, 1, 0]) {
      await t.tap(tab(index));
      await check(index);
    }
    final drag = await t.startGesture(t.getCenter(tab(0)));
    for (final index in [1, 2, 3, 2, 1, 0]) {
      await drag.moveTo(t.getCenter(tab(index)));
      await check(index);
    }
    // A fast scrub can replace a tab before its first animated frame.
    for (final index in [1, 2, 3, 2, 1, 0]) {
      await drag.moveTo(t.getCenter(tab(index)));
      await t.pump(const Duration(milliseconds: 16));
      expect(onstage, findsOneWidget);
      expect(find.byType(pages[current]), findsOneWidget);
      current = index;
    }
    await drag.up();
    await t.pump();
    expect(mounted, findsOneWidget);
    expect(find.byType(TodayScreen), findsOneWidget);
    await app.settle();
    expect(app.path, '/today');
  });

  _phoneTest('replacing a pushed detail with a different tab drops the whole old stack', (
    app,
    t,
  ) async {
    await app.start(size: _phone, route: '/notes', reduced: false);
    for (final detail in [keyOf('note-river'), find.byTooltip('设置')]) {
      await app.click(detail);
      expect(find.byType(PrismSwipeBack), findsOneWidget);
      expect(find.byType(NoteList, skipOffstage: false), findsOneWidget);
      final outgoing = t.element(find.byType(WorkspacePane).first);
      expect(keyOf('mobile-dock'), findsNothing);
      app.go('/graph');
      await t.pump();
      expect(find.byType(WorkspacePane), findsOneWidget);
      expect(t.element(find.byType(WorkspacePane)), same(outgoing));
      await t.pump();
      for (var f = 0; f < 16; f++) {
        expect(find.byType(PrismSwipeBack, skipOffstage: false), findsNothing);
        expect(find.byType(NotesScreen, skipOffstage: false), findsNothing);
        expect(find.byType(GraphScreen), findsOneWidget);
        await t.pump(const Duration(milliseconds: 16));
      }
      await app.click(keyOf('mobile-/notes'));
    }
  });

  testWidgets(
    'desktop keeps the previous page visible until the incoming fade starts',
    (t) async {
      final app = PhaseApp(t);
      try {
        await app.start(reduced: false);
        final outgoing = t.element(find.byType(TodayScreen));
        app.go('/notes');
        await t.pump();
        expect(t.element(find.byType(TodayScreen)), same(outgoing));
        expect(find.byType(NotesScreen), findsNothing);
        await t.pump();
        expect(find.byType(TodayScreen, skipOffstage: false), findsNothing);
        final notes = find.byType(NotesScreen);
        expect(notes, findsOneWidget);
        final fade = find.ancestor(of: notes, matching: find.byType(FadeTransition)).first;
        expect(t.widget<FadeTransition>(fade).opacity.value, closeTo(.92, .001));
      } finally {
        await app.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'secure changes persist, cover only backgrounded Android content, and follow theme',
    (t) async {
      final host = AndroidHost(qa: 'test');
      final messenger = t.binding.defaultBinaryMessenger;
      final capture = <bool>[], themes = <bool>[];
      final prompt = Completer<String>();
      messenger.setMockStreamHandler(
        const EventChannel('app.prism.next/android/intents'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      messenger.setMockMethodCallHandler(host.channel, (m) async {
        switch (m.method) {
          case 'security.setFlagSecure':
            capture.add(m.arguments as bool);
          case 'window.setTheme':
            themes.add(m.arguments as bool);
          case 'reminders.precision':
            return m.arguments == true ? prompt.future : 'exact';
          case 'reminders.receipts':
            return <Object>[];
        }
        return null;
      });
      final app = PhaseApp(t, platform: host);
      const route = '/notes/river';
      final shield = keyOf('privacy-shield');
      final note = find.text(riverTitle);
      Future<void> toggleProtection() async {
        app.go('/settings');
        await app.settle();
        await app.click(find.byWidgetPredicate((w) => w is PrismSwitch && w.label == '截屏保护'));
        app.go(route);
        await app.settle();
      }

      Future<void> stage(AppLifecycleState state, {required bool covered}) async {
        t.binding.handleAppLifecycleStateChanged(state);
        await t.pump();
        expect(shield, covered ? findsOneWidget : findsNothing);
        expect(note, covered ? findsNothing : findsOneWidget);
      }

      try {
        await app.start(size: _phone, route: route, preferences: const {'mode': 'light'});
        expect(capture, [false]);
        expect(themes, [false]);
        await stage(AppLifecycleState.inactive, covered: false);
        await stage(AppLifecycleState.resumed, covered: false);
        final prefs = app.container.read(preferencesProvider.notifier);
        await toggleProtection();
        await t.runAsync(() => prefs.change(mode: ThemeMode.dark));
        await app.settle();
        expect(capture, [false, true]);
        expect(themes, [false, true]);
        final permission = host.reminders.precision(requestPermission: true);
        await stage(AppLifecycleState.inactive, covered: false);
        prompt.complete('exact');
        await permission;
        await stage(AppLifecycleState.resumed, covered: false);
        for (var i = 0; i < 2; i++) {
          await stage(AppLifecycleState.inactive, covered: true);
          expect(t.widget<ColoredBox>(shield).color, PrismTokens.dark().pane);
          expect(find.descendant(of: shield, matching: find.byType(PrismWordmark)), findsOneWidget);
          await stage(AppLifecycleState.hidden, covered: true);
          await stage(AppLifecycleState.paused, covered: true);
          await stage(AppLifecycleState.resumed, covered: false);
        }
        await app.restart(route: route);
        expect(capture, [false, true, true]);
        expect(app.container.read(preferencesProvider).secure, isTrue);
        await toggleProtection();
        expect(capture.last, isFalse);
        await stage(AppLifecycleState.inactive, covered: false);
        await stage(AppLifecycleState.hidden, covered: false);
        await stage(AppLifecycleState.paused, covered: false);
        await stage(AppLifecycleState.resumed, covered: false);
      } finally {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await app.close();
      }
    },
    variant: _android,
  );
}
