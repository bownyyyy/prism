import 'package:flutter/cupertino.dart' show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/shell/interactive_sheet.dart';
import 'package:prism_client/shell/mobile_shell.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/gallery_pump.dart';
import '../helpers/phase2_app.dart';

final _android = TargetPlatformVariant.only(TargetPlatform.android);
final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 844),
  bool reduced = true,
  bool dark = false,
  double scale = 1,
}) async {
  configureView(tester, size, scale: scale, reduced: reduced);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [needCountProvider.overrideWithValue(2)],
      child: MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: PrismTokens.forBrightness(
          dark ? Brightness.dark : Brightness.light,
          accents: PrismAccents.pine,
        ).themeData(),
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: PrismWindowChrome(controls: const WindowControls(), child: child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'segments scroll to the selected tab and handle no selection, reduced=$reduced',
      (tester) async {
        final index = ValueNotifier<int>(0);
        addTearDown(index.dispose);
        await _pump(
          tester,
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 210,
              child: ValueListenableBuilder<int>(
                valueListenable: index,
                builder: (_, value, _) => Segments(
                  scrollable: true,
                  items: value == -2 ? const [] : const ['第一项', '第二项', '第三项', '末项'],
                  index: value,
                  onSelect: (i) => index.value = i,
                ),
              ),
            ),
          ),
          reduced: reduced,
          scale: 1.5,
        );
        final track = find.byType(Segments);
        final tabs = find.descendant(of: track, matching: find.byType(PrismPressable));
        expect(tester.getSize(tabs.first).height, greaterThanOrEqualTo(44));
        expect(tester.widget<PrismPressable>(tabs.first).selected, isTrue);
        index.value = 99;
        await tester.pump();
        await tester.pumpAndSettle();
        expect(tester.widget<PrismPressable>(tabs.last).selected, isTrue);
        final end = tester.getRect(tabs.last);
        expect(end.right, lessThanOrEqualTo(tester.getRect(track).right));
        expect(end.left, greaterThanOrEqualTo(tester.getRect(track).left));
        index.value = -1;
        await tester.pumpAndSettle();
        expect(tester.widgetList<PrismPressable>(tabs).any((tab) => tab.selected!), isFalse);
        index.value = -3;
        await tester.pumpAndSettle();
        expect(tester.widget<PrismPressable>(tabs.first).selected, isTrue);
        expect(find.text('第一项').hitTestable(), findsOneWidget);
        index.value = -2;
        await tester.pumpAndSettle();
        expect(tabs, findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: _android,
    );
  }

  testWidgets('Settings remains reachable on a 320 dp phone at 200% text size', (tester) async {
    final app = PhaseApp(tester);
    try {
      await app.start(
        size: const Size(320, 740),
        route: '/settings?tab=triage',
        scale: 2,
        populated: false,
      );
      await app.settle();
      expect(find.byKey(const ValueKey('mobile-dock')), findsNothing);
      expect(find.text('整理').hitTestable(), findsOneWidget);
      app.go('/settings');
      await app.settle();
      expect(find.text('外观').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await app.close();
    }
  }, variant: _android);

  testWidgets('mobile dock, badge and orb are confined to roots and clear the IME', (tester) async {
    final route = ValueNotifier<String>('/today');
    addTearDown(route.dispose);
    await _pump(
      tester,
      ValueListenableBuilder<String>(
        valueListenable: route,
        builder: (_, path, _) => MobileShell(uri: Uri.parse(path), child: const SizedBox()),
      ),
    );
    final dock = find.byKey(const ValueKey('mobile-dock'));
    final orb = find.byType(VoiceOrb);
    expect(tester.getRect(dock).left, 16);
    expect(tester.getSize(dock).height, greaterThanOrEqualTo(52));
    expect(tester.getRect(orb).right, 390 - 16);
    expect(find.byKey(const ValueKey('mobile-assistant-need')), findsOneWidget);
    for (final path in [
      '/settings',
      '/notes/one',
      '/notes/write',
      '/collections/running',
      '/today?schedule=1',
      '/assistant?work=x',
    ]) {
      route.value = path;
      await tester.pumpAndSettle();
      expect(dock, findsNothing, reason: path);
      expect(orb, findsNothing, reason: path);
    }
    route.value = '/assistant?tab=chat';
    await tester.pumpAndSettle();
    expect(dock, findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(dock, findsNothing);
    expect(orb, findsNothing);
  }, variant: _android);

  testWidgets('narrow headers bound switchers independently of trailing actions', (tester) async {
    await _pump(
      tester,
      PrismPageHeader(
        title: '手记',
        compact: true,
        leading: Segments(
          scrollable: true,
          items: const ['列表', '日历', '时间线'],
          index: 2,
          onSelect: (_) {},
        ),
        actions: [
          for (final icon in [PrismIcons.search, PrismIcons.plus, PrismIcons.archive])
            PrismIconButton(icon: icon, label: icon.name, onPressed: () {}),
        ],
      ),
      size: const Size(320, 640),
      scale: 1.5,
    );
    expect(find.text('时间线').hitTestable(), findsOneWidget);
    expect(find.text('手记').hitTestable(), findsOneWidget);
    expect(find.byTooltip('search').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: _android);

  testWidgets('header, controlled search, clear, card press and Undo notice work together', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    final edits = <String>[];
    var undo = 0;
    await _pump(
      tester,
      Column(
        children: [
          PrismPageHeader(
            title: '手记',
            actions: [PrismIconButton(icon: PrismIcons.plus, label: '添加', onPressed: () {})],
            subBar: PrismSearchBar(
              controller: controller,
              focusNode: focus,
              hint: '搜索手记',
              trailing: const Text('语义'),
              onChanged: edits.add,
            ),
          ),
          Builder(
            builder: (context) => PrismCard(
              onTap: () => notice(
                context,
                '已删除',
                actionLabel: '撤销',
                duration: const Duration(seconds: 5),
                onAction: () => undo++,
              ),
              child: const Text('手记一'),
            ),
          ),
        ],
      ),
      dark: true,
    );
    expect(tester.getRect(find.byType(PrismSearchBar)).left, 16);
    expect(tester.getSize(find.byType(PrismSearchBar)).height, 44);
    expect(find.text('语义'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pumpAndSettle();
    expect(edits, ['hello']);
    expect(focus.hasFocus, isTrue);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
    expect(edits, ['hello', '']);
    expect(focus.hasFocus, isTrue);
    expect(find.byTooltip('清空搜索'), findsNothing);
    controller.text = 'remote change';
    await tester.pumpAndSettle();
    expect(find.byTooltip('清空搜索'), findsOneWidget);
    await tester.tap(find.text('手记一'));
    await tester.pumpAndSettle();
    expect(tester.widget<SnackBar>(find.byType(SnackBar)).duration, const Duration(seconds: 5));
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(undo, 1);
    expect(find.byType(SnackBar), findsNothing);
    notice(
      tester.element(find.byType(PrismCard)),
      '已删除',
      actionLabel: '撤销',
      duration: const Duration(seconds: 1),
      onAction: () => undo++,
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(undo, 1);
  }, variant: _android);

  for (final mobile in [true, false]) {
    final size = mobile ? const Size(360, 740) : const Size(960, 760);
    final variant = mobile ? _android : _desktop;
    testWidgets(
      'action picker respects selection, destructive color and dismissal, mobile=$mobile',
      (tester) async {
        var count = 0;
        late BuildContext origin;
        await _pump(
          tester,
          Builder(
            builder: (context) {
              origin = context;
              return const SizedBox.expand();
            },
          ),
          size: size,
          reduced: false,
          dark: true,
        );
        Future<void> open() => showPrismActionSheet(
          origin,
          title: '操作',
          anchor: const Offset(220, 120),
          actions: [
            PrismActionItem(
              label: '置顶',
              selected: true,
              icon: PrismIcons.pin,
              trailing: '当前',
              onTap: () => count--,
            ),
            PrismActionItem(
              label: '删除',
              destructive: true,
              icon: PrismIcons.trash,
              onTap: () => count++,
            ),
          ],
        );
        final first = open();
        await tester.pumpAndSettle();
        final handle = find.byKey(const ValueKey('prism-sheet-handle'));
        expect(handle, mobile ? findsOneWidget : findsNothing);
        expect(find.byType(PrismSheetSurface), mobile ? findsOneWidget : findsNothing);
        expect(tester.widget<Text>(find.text('删除')).style!.color, origin.prism.sigErr);
        expect(find.text('当前'), findsOneWidget);
        if (mobile) {
          expect(tester.getSize(handle), const Size(36, 4));
          await tester.drag(handle, const Offset(0, 170));
        } else {
          expect(find.byType(PopupMenuItem<PrismActionItem>), findsNWidgets(3));
          await tester.tapAt(const Offset(24, 24));
        }
        await tester.pumpAndSettle();
        await first;
        expect(count, 0);
        final second = open();
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除'));
        await tester.pumpAndSettle();
        await second;
        expect(count, 1);
        expect(find.text('删除'), findsNothing);
      },
      variant: variant,
    );

    testWidgets('modal sheet returns a typed result and clears the keyboard, mobile=$mobile', (
      tester,
    ) async {
      late BuildContext origin;
      await _pump(
        tester,
        Builder(
          builder: (context) {
            origin = context;
            return const SizedBox.expand();
          },
        ),
        size: size,
      );
      final result = showPrismModalSheet<int>(
        origin,
        Builder(
          builder: (sheet) => PrismButton(label: '确认', onPressed: () => Navigator.pop(sheet, 7)),
        ),
        desktopWidth: 390,
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), mobile ? findsNothing : findsOneWidget);
      if (mobile) {
        tester.view.viewInsets = const FakeViewPadding(bottom: 290);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        expect(
          tester.getBottomLeft(find.byType(PrismSheetSurface)).dy,
          lessThanOrEqualTo(size.height - 290),
        );
      }
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(await result, 7);
    }, variant: variant);

    testWidgets(
      'date/time wheels use Prism theme, preserve wall fields and support cancellation, mobile=$mobile',
      (tester) async {
        late BuildContext origin;
        await _pump(
          tester,
          Builder(
            builder: (context) {
              origin = context;
              return const SizedBox.expand();
            },
          ),
          size: size,
          dark: true,
        );
        final strings = MaterialLocalizations.of(origin);
        final date = pickPrismDate(origin, DateTime.utc(2026, 12, 30, 18));
        await tester.pumpAndSettle();
        final wheel = find.byType(CupertinoDatePicker);
        final calendar = tester.widget<CupertinoDatePicker>(wheel);
        expect(calendar.backgroundColor, origin.prism.elevated);
        expect(calendar.mode, CupertinoDatePickerMode.date);
        expect(calendar.initialDateTime, DateTime(2026, 12, 30));
        calendar.onDateTimeChanged(DateTime(2027, 1, 1));
        await tester.tap(find.text(strings.okButtonLabel));
        await tester.pumpAndSettle();
        expect(await date, DateTime(2027, 1, 1));
        final time = pickPrismTime(origin, const TimeOfDay(hour: 16, minute: 30));
        await tester.pumpAndSettle();
        final clock = tester.widget<CupertinoDatePicker>(wheel);
        expect(clock.mode, CupertinoDatePickerMode.time);
        expect(clock.use24hFormat, isTrue);
        expect(clock.initialDateTime.hour, 16);
        expect(clock.initialDateTime.minute, 30);
        clock.onDateTimeChanged(DateTime(2000, 1, 1, 13, 45));
        await tester.tap(find.text(strings.okButtonLabel));
        await tester.pumpAndSettle();
        expect(await time, const TimeOfDay(hour: 13, minute: 45));
        final cancel = pickPrismTime(origin, const TimeOfDay(hour: 1, minute: 5));
        await tester.pumpAndSettle();
        await tester.tap(find.text(strings.cancelButtonLabel));
        await tester.pumpAndSettle();
        expect(await cancel, isNull);
      },
      variant: variant,
    );
  }

  testWidgets('all vector icons paint and desktop action strips keep window controls visible', (
    tester,
  ) async {
    await _pump(
      tester,
      Column(
        children: [
          PrismPageHeader(
            title: const Text('标题'),
            window: true,
            actions: [
              for (final icon in PrismIcons.values)
                PrismIconButton(icon: icon, label: icon.name, onPressed: () {}),
            ],
            subBar: const PrismSearchBar(),
          ),
          Wrap(children: [for (final icon in PrismIcons.values) PrismIcon(icon, size: 24)]),
        ],
      ),
      size: const Size(700, 600),
    );
    expect(find.byType(WindowControls), findsOneWidget);
    expect(tester.getRect(find.byType(WindowControls)).right, lessThanOrEqualTo(700));
    expect(tester.getSize(find.byType(PrismSearchBar)).height, 40);
    expect(PrismIcon.strokeWidth, 1.65);
    expect(tester.takeException(), isNull);
  }, variant: _desktop);
}
