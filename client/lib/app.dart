import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/worker/data_worker.dart' show SetZone;
import 'package:prism_client/data/update/update_controller.dart';
import 'package:prism_client/design_system/prism_typography.dart';
import 'package:prism_client/state/native_sync.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/features/notes/notes.dart';
import 'package:prism_client/features/collections/collections.dart';
import 'package:prism_client/features/collections/extensions.dart';
import 'package:prism_client/features/graph/graph.dart';
import 'package:prism_client/features/assistant/assistant.dart';
import 'package:prism_client/features/notes/writing.dart';
import 'package:prism_client/features/settings/settings.dart';
import 'package:prism_client/features/today/today.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/platform/widget_bridge.dart';
import 'package:prism_client/platform/window_bridge.dart';
import 'package:prism_client/shell/adaptive_shell.dart';
import 'package:prism_client/shell/navigation.dart' show dismissEditor;
import 'package:prism_client/shell/page_motion.dart';
import 'package:prism_client/shell/ui.dart' show ScreenLayout;
import 'package:prism_client/state/session.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final path = ref.watch(initialPathProvider);
  final motion = PrismPageMotion();
  // Native capture and share events consult the visible URI, including a
  // handset detail pushed above its parent.
  GoRouter.optionURLReflectsImperativeAPIs = true;
  GoRoute route(String path, Widget Function(GoRouterState state) build, {String? key}) => GoRoute(
    path: path,
    pageBuilder: (context, state) => motion.page(context, state, key ?? path, build(state)),
  );
  final router = GoRouter(
    initialLocation: path,
    overridePlatformDefaultLocation: path != null,
    onException: (context, state, router) => router.go('/today'),
    routes: [
      GoRoute(path: '/', redirect: (_, _) => '/today'),
      ShellRoute(
        observers: [motion],
        pageBuilder: (context, state, child) => NoTransitionPage<void>(
          key: const ValueKey('shell'),
          child: AdaptiveShell(uri: state.uri, child: child),
        ),
        routes: [
          route('/today', (_) => const TodayScreen(), key: 'today'),
          route('/capture', (_) => const TodayScreen(), key: 'today'),
          route('/notes', (_) => const NotesScreen(), key: 'library'),
          route(
            '/notes/write',
            (s) => WritingScreen(
              key: ValueKey(s.uri.queryParameters['date']),
              date: s.uri.queryParameters['date'],
            ),
          ),
          route('/notes/:id', (s) => NotesScreen(id: s.pathParameters['id']), key: 'library'),
          route('/graph', (_) => const GraphScreen()),
          route('/assistant', (_) => const AssistantScreen()),
          route('/collections', (_) => const CollectionsHub()),
          route(
            '/collections/:id',
            (s) => CollectionScreen(
              id: s.pathParameters['id']!,
              view: s.uri.queryParameters['view'],
              key: ValueKey(s.pathParameters['id']),
            ),
          ),
          route(
            '/topics/:id',
            (s) => CollectionScreen(
              id: s.pathParameters['id']!,
              topic: true,
              key: ValueKey(s.pathParameters['id']),
            ),
          ),
          route('/views/:id', (s) => ViewDestination(s.pathParameters['id']!)),
          route('/extensions', (s) => ExtensionsScreen(id: s.uri.queryParameters['id'])),
          route('/settings', (_) => const SettingsScreen()),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class PrismApp extends ConsumerWidget {
  const PrismApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boot = ref.watch(bootProvider);
    if (!boot.hasValue) {
      final t = PrismTokens.forBrightness(MediaQuery.platformBrightnessOf(context));
      if (!boot.hasError) {
        // The launch mark does not need a second router, localization graph
        // and Material tree while the real session opens in parallel.
        return ColoredBox(
          color: t.shell,
          child: Center(
            child: Text(
              'Prism',
              textDirection: TextDirection.ltr,
              style: PrismTypography.brand.copyWith(color: t.ink1),
            ),
          ),
        );
      }
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: t.themeData(),
        home: Material(
          color: t.shell,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 16,
              children: [
                const PrismWordmark(),
                if (boot.hasError) ...[
                  const Text('暂时无法打开本机资料库，原有文件已保留。'),
                  PrismButton(label: '重试', onPressed: () => ref.invalidate(bootProvider)),
                ],
              ],
            ),
          ),
        ),
      );
    }
    final accent = ref.watch(preferencesProvider.select((p) => p.accent));
    final mode = ref.watch(preferencesProvider.select((p) => p.mode));
    final (followSystem, preset) = ref.watch(
      preferencesProvider.select((p) => (p.followSystemFontSize, p.fontPreset)),
    );
    final light = PrismTokens.light(accents: accent);
    final dark = PrismTokens.dark(accents: accent);
    final night =
        mode == ThemeMode.dark ||
        mode == ThemeMode.system && MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return MaterialApp.router(
      title: PrismConstants.appName,
      color: defaultTargetPlatform == TargetPlatform.android ? (night ? dark : light).pane : null,
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(routerProvider),
      theme: light.themeData(),
      darkTheme: dark.themeData(),
      themeMode: mode,
      themeAnimationDuration: Duration.zero,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      scrollBehavior: const _PrismScrollBehavior(),
      builder: (context, child) {
        final foreground = context.prism.isDark ? Brightness.light : Brightness.dark;
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: preset.resolve(followSystem: followSystem, system: media.textScaler),
          ),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              statusBarIconBrightness: foreground,
              systemNavigationBarIconBrightness: foreground,
              systemNavigationBarContrastEnforced: false,
            ),
            child: _Foreground(
              child: Actions(
                actions: {
                  // TextFieldTapRegion excludes the editor, its padding and
                  // selection handles. This also covers short, non-scrolling
                  // conversations and root dialogs without a drag recognizer.
                  if (context.handset)
                    EditableTextTapOutsideIntent: CallbackAction<EditableTextTapOutsideIntent>(
                      onInvoke: (intent) {
                        intent.focusNode.unfocus();
                        return null;
                      },
                    ),
                },
                child: NotificationListener<ScrollStartNotification>(
                  onNotification: (event) {
                    // A short sheet of paper can start a drag but never emit
                    // ScrollUpdateNotification because its offset stays zero.
                    if (context.handset &&
                        event.dragDetails != null &&
                        event.metrics.axis == Axis.vertical &&
                        FocusManager.instance.primaryFocus?.context
                                ?.findAncestorStateOfType<EditableTextState>() !=
                            null) {
                      dismissEditor();
                    }
                    return false;
                  },
                  child: child!,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Foreground extends ConsumerStatefulWidget {
  const _Foreground({required this.child});
  final Widget child;
  @override
  ConsumerState<_Foreground> createState() => _ForegroundState();
}

class _ForegroundState extends ConsumerState<_Foreground> with WidgetsBindingObserver {
  StreamSubscription<WindowIntent>? _events;
  StreamSubscription<void>? _capture;
  StreamSubscription<WidgetLaunchAction>? _widgetActions;
  StreamSubscription<SharedContent>? _shares;
  StreamSubscription<DataChange>? _changes;
  late final WidgetPublisher _publisher;
  late final WidgetBridge _widgetBridge;
  Future<bool>? _handoff;
  Future<void>? _zoneRefresh;
  Timer? _receiptTimer;
  int _chatLaunch = 0;
  bool _closing = false, _locked = false;
  bool _foreground = false;
  bool _obscured = false;
  bool? _windowDark;
  String? _issue;
  Future<void> _sharing = Future.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final host = ref.read(platformProvider);
    _obscured = _shouldObscure(WidgetsBinding.instance.lifecycleState);
    _widgetBridge = host.widget;
    _publisher = WidgetPublisher(ref.read(libraryProvider), _widgetBridge, ref.read(clockProvider));
    _widgetBridge.setHandlers(backgroundSync: _backgroundSync, zoneChanged: _refreshZone);
    _events = host.window?.intents.listen((event) {
      if (!mounted) return;
      switch (event) {
        case WindowIntent.exit:
          unawaited(_exit());
        case WindowIntent.capture:
          _openCapture();
        case WindowIntent.voice:
          _openCapture(voice: true);
        case WindowIntent.lock:
          setState(() => _locked = true);
          _setForeground(false);
        case WindowIntent.unlock:
          setState(() => _locked = false);
          _setForeground(_windowVisible);
        case WindowIntent.flush:
          unawaited(_flush());
        case WindowIntent.timeChanged:
          unawaited(_refreshZone().catchError((Object _) {}));
        case WindowIntent.cornerHidden:
        case WindowIntent.cornerShown:
          unawaited(
            ref
                .read(preferencesProvider.notifier)
                .change(cornerVisible: event == WindowIntent.cornerShown)
                .catchError((Object _) => _problem('小窗设置未保存，请重试。')),
          );
        case WindowIntent.open:
          break;
      }
    });
    _capture = host.widget.capture.listen(
      (_) => _openCapture(),
      // Android shares and capture intents use the same broadcast stream.
      // Its share subscriber below owns error reporting.
      onError: (Object _) {},
    );
    _widgetActions = host.widget.actions.listen((action) {
      if (!mounted || _closing || _locked) return;
      ref.read(routerProvider).go(switch (action) {
        WidgetLaunchAction.today => '/today',
        WidgetLaunchAction.write => '/notes/write',
        WidgetLaunchAction.voice => '/capture?voice=1',
        WidgetLaunchAction.askAi => '/assistant?tab=chat&focus=1',
        WidgetLaunchAction.notes => '/notes',
      }, extra: action == WidgetLaunchAction.askAi ? ++_chatLaunch : null);
    }, onError: (Object _) {});
    _shares = host.sharedContent.listen((content) {
      _sharing = _sharing.then((_) => _share(content)).catchError((Object _) {
        _problem('无法接收分享，请检查图片格式与大小。');
      });
    }, onError: (Object _) => _problem('无法接收分享，请检查图片格式与大小。'));
    _changes = ref.read(libraryProvider).changes.listen((event) {
      if (!mounted || _closing) return;
      if (event.types.any(
        (type) => type != 'outbox' && type != 'activity' && projectionTypes.contains(type),
      )) {
        _publish();
      }
      if (event.types.any(const {'reminder', 'action', 'sync', 'conflict'}.contains)) {
        unawaited(ref.read(reminderStateProvider.notifier).refresh());
      }
    });
    ref.listenManual(statusProvider.select((s) => s.valueOrNull?.paired), (_, paired) {
      if (paired != null) unawaited(host.widget.setSyncEnabled(paired).catchError((Object _) {}));
    }, fireImmediately: true);
    if (host is WindowsHost) {
      ref.listenManual(preferencesProvider.select((p) => (p.trayEnabled, p.cornerVisible)), (_, _) {
        if (!_foreground && !_closing) _syncVisibility();
      });
    }
    ref.listenManual(preferencesProvider.select((p) => (p.mode, p.accent)), (_, _) => _publish());
    ref.read(liveFeedProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (host is ClientHost) {
        if (host.qa == null) unawaited(ref.read(updateProvider).start(watchLifecycle: true));
        unawaited(
          host.markInteractive(
            WidgetsBinding.instance.currentSystemFrameTimeStamp.inMicroseconds,
            WidgetsBinding.instance.platformDispatcher.frameData.frameNumber,
          ),
        );
      }
      unawaited(
        ref.read(preferencesProvider.notifier).applyPrivacy().then((ok) {
          if (!ok && mounted && host is ClientHost) {
            _problem('部分系统设置未生效，请在设置中核对。');
          }
        }),
      );
      _setForeground(_windowVisible);
    });
  }

  void _problem(String message) {
    if (mounted) setState(() => _issue = message);
  }

  void _openCapture({bool voice = false}) {
    if (mounted && !_closing && !_locked) {
      ref.read(routerProvider).go(voice ? '/capture?voice=1' : '/capture');
    }
  }

  Future<void> _share(SharedContent content) async {
    if (!mounted || _closing) return;
    final host = ref.read(platformProvider);
    final editor = ref.read(captureProvider(DraftKeys.composer));
    try {
      await editor.receiveShare(content.text, content.files.map((f) => f.toFilePath()));
    } catch (_) {
      _problem('未能完整保存分享内容，请检查草稿与附件大小。');
    } finally {
      // The source URI stays with its owner. Only the private temporary copy
      // is consumed, including when the existing encrypted draft is full.
      if (host is AndroidHost && content.files.isNotEmpty) {
        try {
          await host.consumeFiles(content.files);
        } catch (_) {
          _problem('分享缓存未能清理，请检查存储空间。');
        }
      }
    }
    if (mounted && !_closing) ref.read(routerProvider).go('/notes/write');
  }

  void _publish({bool finalSnapshot = false}) {
    if (!mounted || _closing && !finalSnapshot) return;
    final style = widgetAppearance(
      ref.read(preferencesProvider),
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
    unawaited(_publisher.refresh(dark: style.dark, theme: style.theme, accent: style.accent));
  }

  @override
  void didChangePlatformBrightness() => _publish();

  Future<void> _refreshZone() =>
      _zoneRefresh ??= _updateZone().whenComplete(() => _zoneRefresh = null);

  Future<void> _updateZone() async {
    if (!mounted || _closing) return;
    final zone = await readDeviceZone(ref.read(platformProvider));
    if (!mounted || _closing || zone == _publisher.clock.zoneId) return;
    await ref.read(libraryProvider).request(SetZone(zone));
    if (!mounted || _closing) return;
    ref.read(deviceZoneProvider.notifier).state = zone;
    _publisher.clock = ref.read(clockProvider);
    _publish();
    unawaited(ref.read(todayProvider.notifier).refresh());
  }

  Future<bool> _backgroundSync() =>
      _handoff ??= _syncAndPublish().whenComplete(() => _handoff = null);

  Future<bool> _syncAndPublish() async {
    if (!mounted || _closing) return false;
    var synced = false, published = false;
    try {
      await _refreshZone();
      if (mounted && !_closing) {
        await ref.read(syncEngineProvider).refresh().timeout(const Duration(seconds: 20));
        synced = true;
      }
    } catch (_) {
      // WorkManager will retry. Never turn on the live feed for this one-shot pull.
    } finally {
      if (mounted && !_closing) {
        _publish();
        published = await _publisher.flush();
      }
    }
    return synced && published;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = ref.read(platformProvider);
    if (host is! AndroidHost) return;
    final dark = context.prism.isDark;
    if (_windowDark == dark) return;
    _windowDark = dark;
    // Run after MaterialApp's Title has updated the platform task label.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _windowDark == dark) unawaited(host.setWindowTheme(dark: dark));
    });
  }

  bool _shouldObscure(AppLifecycleState? state) {
    // Inactive is the last state in which Flutter can still draw a frame.
    // An in-app permission prompt also briefly takes window focus.
    if (state == AppLifecycleState.inactive) {
      final host = ref.read(platformProvider);
      return host is! AndroidHost || !host.requestingPermission;
    }
    return state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
  }

  bool get _windowVisible {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null ||
        lifecycle == AppLifecycleState.resumed ||
        lifecycle == AppLifecycleState.inactive;
  }

  void _setForeground(bool active) {
    if (_closing || active && _locked) return;
    _foreground = active;
    _receiptTimer?.cancel();
    if (!active) {
      unawaited(_flush());
      ref.read(liveFeedProvider.notifier).clear();
    } else {
      _publish();
      final alarms = ref.read(reminderStateProvider.notifier);
      unawaited(alarms.refresh(force: true));
      _nextMinute();
    }
    _syncVisibility();
  }

  void _nextMinute() {
    const minute = Duration.microsecondsPerMinute;
    final delay = minute - ref.read(clockProvider).now.microsecondsSinceEpoch % minute;
    _receiptTimer = Timer(Duration(microseconds: delay), () {
      if (!mounted || !_foreground || _closing) return;
      _publish();
      unawaited(ref.read(reminderStateProvider.notifier).refresh());
      _nextMinute();
    });
  }

  void _syncVisibility() {
    final prefs = ref.read(preferencesProvider);
    final background =
        !_foreground &&
        ref.read(platformProvider) is WindowsHost &&
        (prefs.trayEnabled || prefs.cornerVisible);
    unawaited(
      ref
          .read(syncEngineProvider)
          .foreground(_foreground, backgroundSync: background)
          .catchError((Object _) {}),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final obscure = _shouldObscure(state);
    if (_obscured != obscure) setState(() => _obscured = obscure);
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshZone().catchError((Object _) {}));
      _setForeground(true);
      if (!_closing) unawaited(ref.read(todayProvider.notifier).refresh());
    } else if (state != AppLifecycleState.inactive) {
      _setForeground(false);
    }
  }

  Future<bool> _flush() async {
    try {
      final host = ref.read(platformProvider);
      final measure = host is AndroidHost && host.qa != null && host.benchmark;
      final timer = measure ? (Stopwatch()..start()) : null;
      await _sharing;
      if (!mounted) return false;
      await flushActiveDrafts(ref);
      // Queue a final read behind edits that have not delivered their change
      // notification yet, including while the exit guard is already set.
      _publish(finalSnapshot: true);
      await _publisher.flush();
      if (timer != null && host is AndroidHost) {
        timer.stop();
        await host.channel.invokeMethod<void>('qa.flush', timer.elapsedMicroseconds);
      }
      return true;
    } catch (_) {
      _problem('草稿尚未保存，请检查存储空间。');
      return false;
    }
  }

  Future<bool> _prepareExit() async {
    if (_closing) return false;
    _closing = true;
    _receiptTimer?.cancel();
    if (!mounted || !await _flush()) {
      _closing = false;
      if (mounted && !_locked && _windowVisible) _setForeground(true);
      return false;
    }
    if (!mounted) return false;
    await ref.read(libraryProvider).close();
    return true;
  }

  Future<void> _exit() async {
    if (_closing) return;
    final window = ref.read(platformProvider).window;
    if (await _prepareExit()) {
      await window?.close();
    } else if (window is ClientWindow) {
      await window.cancelExit();
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async =>
      await _prepareExit() ? AppExitResponse.exit : AppExitResponse.cancel;

  @override
  void dispose() {
    _receiptTimer?.cancel();
    _widgetBridge.setHandlers();
    _publisher.dispose();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_events?.cancel());
    unawaited(_capture?.cancel());
    unawaited(_widgetActions?.cancel());
    unawaited(_shares?.cancel());
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final shield =
        Theme.of(context).platform == TargetPlatform.android &&
        ref.watch(preferencesProvider.select((p) => p.secure)) &&
        _obscured;
    return Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.expand,
      children: [
        Offstage(offstage: shield, child: widget.child),
        if (shield)
          ColoredBox(
            key: const ValueKey('privacy-shield'),
            color: t.pane,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  const PrismWordmark(),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      PrismIcon(PrismIcons.lock, size: 13, color: t.ink3),
                      Text('隐私保护已开启', style: PrismTypography.ui(PrismSize.label.sp, color: t.ink2)),
                    ],
                  ),
                ],
              ),
            ),
          )
        else if (_locked)
          ColoredBox(color: t.pane)
        else if (_issue != null)
          Directionality(
            textDirection: TextDirection.ltr,
            child: SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Material(
                  color: t.elevated,
                  child: GestureDetector(
                    onTap: () => setState(() => _issue = null),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(_issue!, style: TextStyle(color: t.ink1)),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _PrismScrollBehavior extends MaterialScrollBehavior {
  const _PrismScrollBehavior();
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const ClampingScrollPhysics();
  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) =>
      child;
}
