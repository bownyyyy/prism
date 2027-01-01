import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_pull_refresh.dart';
import 'package:prism_client/features/notes/notes.dart';
import 'package:prism_client/features/today/today.dart';
import 'package:prism_client/shell/history_drawer.dart';
import 'package:prism_client/shell/mobile_shell.dart';
import 'package:prism_client/shell/swipe_back.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/voice_sheet.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase3_app.dart' show phase3Test;
import '../helpers/phase4_app.dart' show phase4Test, route4;

const _phone = Size(390, 844);
const _click = 'HapticFeedbackType.selectionClick';
const _impact = 'HapticFeedbackType.lightImpact';

List<String> _haptics(WidgetTester t) {
  final calls = <String>[];
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments as String);
    return null;
  });
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

void _phoneTest(String name, Future<void> Function(PhaseApp, WidgetTester) body) {
  testWidgets(name, (t) async {
    final app = PhaseApp(t);
    try {
      await body(app, t);
    } finally {
      await app.close();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  _phoneTest('scrub the dock in both directions, one selection click per crossed boundary', (
    app,
    t,
  ) async {
    await app.start(size: _phone, reduced: false);
    final haptics = _haptics(t);
    Offset center(int i) => t.getCenter(keyOf('mobile-${mobileDestinations[i].path}'));
    final drag = await t.startGesture(center(0));
    final orb = t.getRect(keyOf('voice-orb'));
    await drag.moveBy(const Offset(23, 0));
    await t.pump();
    expect(t.getCenter(keyOf('dock-indicator')).dx, closeTo(center(0).dx + 23, .01));
    expect(haptics, isEmpty);
    for (final i in [1, 2, 3, 2, 1, 0]) {
      await drag.moveTo(center(i));
      await t.pump();
      await t.pump(const Duration(milliseconds: 24));
      expect(app.path, mobileDestinations[i].path);
      expect(t.getRect(keyOf('voice-orb')), orb);
      expect(t.getCenter(keyOf('dock-indicator')).dx, closeTo(center(i).dx, .01));
    }
    await drag.up();
    await app.settle();
    expect(haptics, List.filled(6, _click));
    await app.click(keyOf('mobile-/today'));
    expect(haptics, hasLength(6));
    await app.click(keyOf('mobile-/notes'));
    expect(haptics, hasLength(7));
    expect(haptics.last, _click);
  });

  _phoneTest('the dock does not claim a system-gesture inset or a vertical drag', (app, t) async {
    t.view.systemGestureInsets = const FakeViewPadding(left: 32, right: 32);
    addTearDown(t.view.resetSystemGestureInsets);
    await app.start(size: _phone, reduced: false);
    final haptics = _haptics(t);
    final y = t.getCenter(keyOf('mobile-dock')).dy;
    await t.dragFrom(Offset(23, y), const Offset(207, 0));
    await app.settle();
    await t.dragFrom(Offset(56, y), const Offset(52, -190));
    await app.settle();
    expect(app.path, '/today');
    expect(haptics, isEmpty);
  });

  _phoneTest('Voice Orb responds on contact and gives a single impact on activation', (
    app,
    t,
  ) async {
    await app.start(size: _phone, reduced: false);
    final haptics = _haptics(t);
    final orb = find.byType(VoiceOrb);
    final drag = await t.startGesture(t.getCenter(orb));
    await t.pump();
    await t.pump(PrismMotion.press);
    final scale = find.descendant(of: orb, matching: find.byType(ScaleTransition));
    expect(t.widget<ScaleTransition>(scale).scale.value, .94);
    expect(haptics, isEmpty);
    await drag.up();
    await app.settle();
    expect(find.byType(VoiceSheet), findsOneWidget);
    expect(haptics, [_impact]);
  });

  for (final reduced in [false, true]) {
    _phoneTest('tab ordering and detail push/pop keep the dock stationary, reduced=$reduced', (
      app,
      t,
    ) async {
      await app.start(size: _phone, reduced: reduced);
      final dock = t.getRect(keyOf('mobile-dock'));
      for (final (path, type, dx) in [('/notes', NotesScreen, 16), ('/today', TodayScreen, -16)]) {
        await t.tap(keyOf('mobile-$path'));
        await t.pump();
        await t.pump();
        final page = find.byType(type);
        expect(t.getTopLeft(page).dx, closeTo(reduced ? 0 : dx, .01));
        expect(
          ModalRoute.of(t.element(page))!.transitionDuration,
          reduced ? Duration.zero : PrismMotion.tab,
        );
        await t.pump(const Duration(milliseconds: 48));
        expect(t.getTopLeft(page).dx.abs(), reduced ? equals(0) : inExclusiveRange(0, 16));
        expect(t.getRect(keyOf('mobile-dock')), dock);
        await app.settle();
      }
      await app.click(keyOf('mobile-/notes'));
      final list = t.element(find.byType(NoteList));
      await t.tap(keyOf('note-river'));
      await t.pump();
      await t.pump();
      final detail = keyOf('detail-surface');
      final route = ModalRoute.of(t.element(detail))!;
      expect(route.isFirst, isFalse);
      expect(route.transitionDuration, reduced ? Duration.zero : PrismMotion.detail);
      await t.pump(const Duration(milliseconds: 55));
      expect(t.getTopLeft(detail).dx, reduced ? equals(0) : inExclusiveRange(0, _phone.width));
      await app.settle();
      expect(app.path, '/notes/river');
      await t.binding.handlePopRoute();
      await t.pump();
      if (!reduced) {
        await t.pump(const Duration(milliseconds: 55));
        expect(t.getTopLeft(detail).dx, inExclusiveRange(0, _phone.width));
      }
      await app.settle();
      expect(t.element(find.byType(NoteList)), same(list));
      expect(t.getRect(keyOf('mobile-dock')), dock);
      expect(app.path, '/notes');
    });

    _phoneTest('swipe back follows the finger, springs back or commits, reduced=$reduced', (
      app,
      t,
    ) async {
      await app.start(size: _phone, reduced: reduced, route: '/notes');
      await app.click(keyOf('note-river'));
      final haptics = _haptics(t);
      final detail = keyOf('detail-surface');
      final drag = await t.startGesture(const Offset(62, 322));
      await drag.moveBy(const Offset(62, 3));
      await t.pump();
      expect(t.getTopLeft(detail).dx, closeTo(62, .1));
      expect(find.byType(NoteList), findsOneWidget);
      await drag.up();
      await t.pump();
      if (!reduced) {
        await t.pump(const Duration(milliseconds: 70));
        expect(t.getTopLeft(detail).dx, inExclusiveRange(0, 62));
      } else {
        expect(t.getTopLeft(detail).dx, 0);
      }
      await app.settle();
      expect(t.getTopLeft(detail).dx, 0);
      expect(app.path, '/notes/river');
      expect(haptics, isEmpty);

      await t.dragFrom(const Offset(54, 330), const Offset(140, 2));

      await app.settle();
      expect(app.path, '/notes');
      expect(haptics, [_impact]);
      expect(find.byType(PrismSwipeBack), findsNothing);
    });
  }

  _phoneTest('edge, left and vertical drags stay in the reader, right fling exits a deep link', (
    app,
    t,
  ) async {
    t.view.systemGestureInsets = const FakeViewPadding(left: 28, right: 28);
    addTearDown(t.view.resetSystemGestureInsets);
    await app.start(size: _phone, reduced: false, route: '/notes/river');
    final haptics = _haptics(t);
    await t.dragFrom(const Offset(11, 235), const Offset(180, 0));
    await t.dragFrom(const Offset(211, 235), const Offset(-150, 0));
    await t.dragFrom(const Offset(70, 505), const Offset(150, -286));
    await app.settle();
    expect(app.path, '/notes/river');
    expect(haptics, isEmpty);
    await t.flingFrom(const Offset(44, 231), const Offset(85, 0), 1100);
    await app.settle();
    expect(app.path, '/notes');
    expect(haptics, [_impact]);
  });

  _phoneTest('unsaved writing still confirms on swipe and on system back', (app, t) async {
    await app.start(size: _phone, route: '/notes');
    await app.click(find.byTooltip('写笔记'));
    await app.text(keyOf('write-body'), '保留草稿');

    await t.dragFrom(const Offset(45, 127), const Offset(168, 0));

    await app.settle();
    expect(find.text('离开写作？'), findsOneWidget);
    await app.click(find.text('取消'));
    expect(app.path, '/notes/write');
    expect(find.text('保留草稿'), findsOneWidget);
    await t.binding.handlePopRoute();
    await app.settle();
    expect(find.text('离开写作？'), findsOneWidget);
    await app.click(find.text('保留草稿并返回'));
    expect(app.path, '/notes');
    expect((await app.request(const GetDraft(DraftKeys.composer)))?['text'], '保留草稿');
  });

  phase3Test(
    'the graph owns a horizontal canvas drag',
    (app, t) async {
      final viewer = keyOf('overview-viewer');
      final transform = t.widget<InteractiveViewer>(viewer).transformationController!;
      final before = transform.value.getTranslation().x;
      await t.dragFrom(t.getCenter(viewer) - const Offset(115, 45), const Offset(169, 0));
      await app.settle();
      expect(transform.value.getTranslation().x, greaterThan(before + 60));
      expect(app.path, '/graph');
      expect(find.byType(PrismSwipeBack), findsNothing);
    },
    mobile: true,
    route: '/graph',
  );

  for (final kind in ['board', 'table']) {
    phase4Test(
      '$kind owns horizontal scrolling in both directions',
      (app, t) async {
        final board = kind == 'board';
        final view = keyOf(board ? 'board-pages' : 'data-table');
        double offset() => board
            ? t.widget<PageView>(view).controller!.page!
            : -t.getRect(keyOf('cell-walk0-minutes')).left;
        final before = offset();
        await t.flingFrom(t.getCenter(view) + const Offset(64, 0), const Offset(-222, 0), 1000);
        await app.settle(loops: 10);
        final after = offset();
        expect(after, greaterThan(before));
        await t.flingFrom(t.getCenter(view), const Offset(208, 0), 950);
        await app.settle(loops: 10);
        expect(offset(), lessThan(after));
        expect(app.path, route4(kind));
      },
      mobile: true,
      kind: kind,
    );
  }

  for (final reduced in [false, true]) {
    _phoneTest(
      'voice follows both directions, relaxes short pulls and preserves a live draft, reduced=$reduced',
      (app, t) async {
        await app.start(size: _phone, reduced: reduced);
        await app.click(keyOf('voice-orb'));
        app.host.voice.say('听写还没结束');
        await app.settle();
        final haptics = _haptics(t);
        final surface = keyOf('voice-surface');
        final handle = keyOf('voice-handle');
        expect(t.getSize(handle), const Size(34, 4));
        final initial = t.getTopLeft(surface).dy;
        final height = t.getSize(surface).height;
        double opacity() => t.widget<Opacity>(keyOf('sheet-scrim')).opacity;
        final up = await t.startGesture(t.getCenter(handle));
        await up.moveBy(const Offset(0, -90));
        await t.pump();
        expect(t.getTopLeft(surface).dy, inExclusiveRange(initial - 12, initial));
        expect(opacity(), 1);
        await up.up();
        await t.pump();
        if (reduced) expect(t.getTopLeft(surface).dy, initial);
        await t.pumpAndSettle();
        expect(t.getTopLeft(surface).dy, initial);
        final down = await t.startGesture(t.getCenter(handle));
        await down.moveBy(const Offset(0, 54));
        await t.pump();
        expect(t.getTopLeft(surface).dy, initial + 54);
        expect(opacity(), closeTo(1 - 54 / height, .01));
        await down.up();
        await t.pump();
        if (!reduced) {
          await t.pump(const Duration(milliseconds: 65));
          expect(t.getTopLeft(surface).dy, inExclusiveRange(initial, initial + 54));
        } else {
          expect(t.getTopLeft(surface).dy, initial);
        }
        await t.pumpAndSettle();
        expect(t.getTopLeft(surface).dy, initial);
        expect(opacity(), 1);
        expect(app.host.voice.cancelled, isFalse);
        expect(haptics, isEmpty);
        await t.drag(handle, Offset(0, height * .33));
        await t.pump();
        expect(app.host.voice.cancelled, isTrue);
        expect(haptics, [_impact]);
        await app.settle();
        expect(find.byType(VoiceSheet), findsNothing);
        expect((await app.request(const GetDraft('voice:main')))?['text'], '听写还没结束');
        expect((await app.request(const GetStatus())).pending, 0);
        await app.click(keyOf('voice-orb'));
        expect(find.text('听写还没结束'), findsOneWidget);
      },
    );

    _phoneTest('history tracks a right drag, short cancel, and distance commit, reduced=$reduced', (
      app,
      t,
    ) async {
      await app.start(size: _phone, reduced: reduced, route: '/assistant');
      await app.click(keyOf('chat-more-prism:main'));
      await app.click(find.text('历史会话'));
      final haptics = _haptics(t);
      final drawer = keyOf('history-surface');
      final x = t.getTopLeft(drawer).dx;
      final drag = await t.startGesture(const Offset(70, 389));
      await drag.moveBy(const Offset(72, 0));
      await t.pump();
      expect(t.getTopLeft(drawer).dx, x + 72);
      await drag.up();
      await t.pump();
      if (reduced) expect(t.getTopLeft(drawer).dx, x);
      await t.pumpAndSettle();
      expect(t.getTopLeft(drawer).dx, x);
      expect(haptics, isEmpty);
      await t.dragFrom(const Offset(64, 449), const Offset(156, 0));
      await app.settle();
      expect(find.byType(HistoryDrawer), findsNothing);
      expect(haptics, [_impact]);
    });
  }

  _phoneTest('a fast short fling dismisses voice and history without changing the root route', (
    app,
    t,
  ) async {
    await app.start(size: _phone, reduced: false, route: '/assistant');
    await app.click(keyOf('voice-orb'));
    final haptics = _haptics(t);
    await t.fling(keyOf('voice-handle'), const Offset(0, 64), 1100);
    await app.settle();
    expect(find.byType(VoiceSheet), findsNothing);
    expect(app.host.voice.cancelled, isTrue);
    await app.click(keyOf('chat-more-prism:main'));
    await app.click(find.text('历史会话'));
    await t.flingFrom(const Offset(96, 344), const Offset(66, 0), 1080);
    await app.settle();
    expect(find.byType(HistoryDrawer), findsNothing);
    expect(haptics, [_impact, _impact]);
    expect(app.path, '/assistant');
  });

  for (final paired in [false, true]) {
    for (final path in ['/notes', '/today']) {
      _phoneTest('$path pull on an empty list, paired=$paired', (app, t) async {
        await app.start(
          size: _phone,
          route: path,
          online: paired,
          populated: false,
          reduced: !paired,
        );
        final haptics = _haptics(t);
        final refresh = find.byType(PrismPullRefresh);
        final start = t.getCenter(refresh);
        await t.dragFrom(start, const Offset(0, 45));
        await app.settle();
        expect(app.library.network, 0);
        expect(haptics, isEmpty);
        final pull = await t.startGesture(start);
        await pull.moveBy(const Offset(0, 50));
        await t.pump();
        await pull.moveBy(const Offset(0, 85));
        await t.pump();
        expect(keyOf('pull-indicator'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(haptics, [_click]);
        expect(app.library.network, 0);
        await pull.moveBy(const Offset(0, 35));
        await pull.up();
        await app.settle(loops: 10);
        expect(app.library.network, paired ? 1 : 0);
        expect(haptics, [_click]);
        expect(keyOf('pull-indicator'), findsNothing);
      });
    }
  }

  _phoneTest('dragging a populated note list dismisses the keyboard and can sync from the top', (
    app,
    t,
  ) async {
    await app.start(size: _phone, route: '/notes', online: true, extra: 35);
    await t.showKeyboard(notesQuery);
    t.view.viewInsets = const FakeViewPadding(bottom: 290);
    addTearDown(t.view.resetViewInsets);
    await app.settle();
    final list = find.byType(PrismPullRefresh);
    expect(t.testTextInput.isVisible, isTrue);
    await t.drag(list, const Offset(0, -94));
    await app.settle();
    expect(t.testTextInput.isVisible, isFalse);
    expect(app.library.network, 0);
    t.view.resetViewInsets();
    await app.settle();
    final scroll = t.state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)).first,
    );
    scroll.position.jumpTo(0);
    await t.pump();
    await t.drag(list, const Offset(0, 144));
    await app.settle();
    expect(app.library.network, 1);
  });

  _phoneTest('a second pull cannot duplicate an in-flight sync', (app, t) async {
    final completer = Completer<void>();
    var requests = 0;
    await app.start(size: _phone, route: '/notes');
    await t.pumpWidget(
      MaterialApp(
        theme: PrismTokens.light().themeData(),
        home: PrismPullRefresh(
          onRefresh: () {
            requests++;
            return completer.future;
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: const [SizedBox(height: 100)],
          ),
        ),
      ),
    );
    final list = find.byType(ListView);
    for (var i = 0; i < 2; i++) {
      await t.drag(list, const Offset(0, 135));
      await t.pump();
    }
    expect(requests, 1);
    expect(keyOf('pull-indicator'), findsOneWidget);
    completer.complete();
    await t.pumpAndSettle();
    expect(keyOf('pull-indicator'), findsNothing);
  });

  _phoneTest('predictive back drives the live route, cancels, then commits only once', (
    app,
    t,
  ) async {
    await app.start(size: _phone, route: '/notes', reduced: false);
    await app.click(keyOf('note-river'));
    final haptics = _haptics(t);
    Future<void> back(String method, [double progress = 0]) async {
      const channel = SystemChannels.backGesture;
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall(method, {
            'progress': progress,
            'swipeEdge': 0,
            'touchOffset': [0.0, 333.0],
          }),
        ),
        null,
      );
      await t.pump();
    }

    for (final commit in [false, true]) {
      await back('startBackGesture');
      await back('updateBackGestureProgress', .45);
      expect(t.getTopLeft(keyOf('detail-surface')).dx, closeTo(_phone.width * .45, .01));
      await back(commit ? 'commitBackGesture' : 'cancelBackGesture');
      await app.settle();
      expect(app.path, commit ? '/notes' : '/notes/river');
    }
    expect(haptics, isEmpty);
  });

  _phoneTest('filters, segments and successful schedule edits use distinct haptics', (
    app,
    t,
  ) async {
    await app.start(size: _phone, route: '/notes');
    final haptics = _haptics(t);
    await app.click(find.text('照片').first);
    expect(haptics, [_click]);
    await app.click(find.text('语义'));
    expect(haptics, [_click, _click]);
    await app.click(find.text('语义'));
    expect(haptics, [_click, _click, _click]);
    app.go('/today?schedule=1');
    await app.settle();
    await app.click(keyOf('schedule-check-proof'));
    expect((await app.request(const GetObject('proof')))!.data['done'], isTrue);
    await t.pump();
    expect(haptics, [_click, _click, _click, _impact]);
  });

  _phoneTest('canceling an accepted touch never dismisses the page or either sheet', (
    app,
    t,
  ) async {
    await app.start(size: _phone, route: '/notes', reduced: false);
    await app.click(keyOf('note-river'));
    final haptics = _haptics(t);
    Future<void> cancel(Offset start, Offset delta) async {
      final drag = await t.startGesture(start);
      await drag.moveBy(delta);
      await t.pump();
      await drag.cancel();
      await t.pumpAndSettle();
    }

    await cancel(const Offset(54, 320), const Offset(160, 0));
    expect(app.path, '/notes/river');
    expect(t.getTopLeft(keyOf('detail-surface')).dx, 0);
    expect(haptics, isEmpty);
    expect(keyOf('voice-orb'), findsNothing);
    await t.binding.handlePopRoute();
    await app.settle();
    await app.click(keyOf('voice-orb'));
    haptics.clear();
    await cancel(t.getCenter(keyOf('voice-handle')), const Offset(0, 160));
    expect(find.byType(VoiceSheet), findsOneWidget);
    expect(app.host.voice.cancelled, isFalse);
    await app.click(find.byTooltip('收起听写'));
    await app.click(keyOf('mobile-/assistant'));
    await app.click(keyOf('chat-more-prism:main'));
    await app.click(find.text('历史会话'));
    haptics.clear();
    await cancel(const Offset(76, 320), const Offset(170, 0));
    expect(find.byType(HistoryDrawer), findsOneWidget);
    expect(haptics, isEmpty);
  });

  _phoneTest('a pushed reader survives the handset to tablet breakpoint and returns', (
    app,
    t,
  ) async {
    await app.start(size: _phone, route: '/notes');
    await app.click(keyOf('note-river'));
    t.view.physicalSize = const Size(900, 680);
    await app.settle();
    expect(keyOf('paper-scroll'), findsOneWidget);
    expect(app.path, '/notes/river');
    t.view.physicalSize = _phone;
    await app.settle();
    await t.binding.handlePopRoute();
    await app.settle();
    expect(app.path, '/notes');
  });

  _phoneTest('a pull that retreats or is cancelled never starts a sync', (app, t) async {
    await app.start(size: _phone, route: '/notes', populated: false, online: true, reduced: false);
    final haptics = _haptics(t);
    for (final cancel in [false, true]) {
      final drag = await t.startGesture(t.getCenter(find.byType(PrismPullRefresh)));
      await drag.moveBy(const Offset(0, 35));
      await drag.moveBy(const Offset(0, 99));
      await t.pump();
      expect(keyOf('pull-indicator'), findsOneWidget);
      if (cancel) {
        await drag.cancel();
      } else {
        await drag.moveBy(const Offset(0, -67));
        await drag.up();
      }
      await t.pumpAndSettle();
      expect(app.library.network, 0);
      expect(keyOf('pull-indicator'), findsNothing);
    }
    expect(haptics, [_click, _click]);
  });

  _phoneTest('schedule returns to the root without a redundant dock or haptic', (app, t) async {
    await app.start(size: _phone, route: '/today?schedule=1');
    final haptics = _haptics(t);
    expect(keyOf('mobile-dock'), findsNothing);
    await app.click(find.byTooltip('返回今日'));
    expect(app.path, '/today');
    expect(keyOf('mobile-dock'), findsOneWidget);
    expect(haptics, isEmpty);
  });

  _phoneTest('editing from a pushed reader preserves its scroll surface and backs out in order', (
    app,
    t,
  ) async {
    await app.start(size: _phone, route: '/notes', reduced: false);
    await app.click(keyOf('note-river'));
    final reader = t.element(keyOf('paper-scroll'));
    await app.click(find.byTooltip('编辑'));
    expect(app.path, '/notes/river?edit=1');
    expect(t.element(keyOf('paper-scroll')), same(reader));
    await t.binding.handlePopRoute();
    await app.settle();
    expect(app.path, '/notes/river');
    expect(t.element(keyOf('paper-scroll')), same(reader));
    await t.binding.handlePopRoute();
    await app.settle();
    expect(app.path, '/notes');
  });
}
