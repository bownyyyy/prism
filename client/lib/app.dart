import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_objects.dart';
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
import 'package:prism_client/platform/window_bridge.dart';
import 'package:prism_client/shell/adaptive_shell.dart';
import 'package:prism_client/shell/ui.dart' show PrismMotion, ScreenLayout;
import 'package:prism_client/state/session.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final path = ref.watch(initialPathProvider);
  GoRoute route(String path, Widget Function(GoRouterState state) build, {String? key}) => GoRoute(
    path: path,
    pageBuilder: (context, state) {
      final duration = context.handset
          ? Duration.zero
          : PrismMotion.duration(context, PrismMotion.desktopPage);
      return CustomTransitionPage<void>(
        key: ValueKey(key ?? path),
        child: build(state),
        transitionDuration: duration,
        reverseTransitionDuration: duration,
        transitionsBuilder: (context, animation, _, child) => duration == Duration.zero
            ? child
            : FadeTransition(
                opacity: animation
                    .drive(CurveTween(curve: PrismMotion.ease))
                    .drive(Tween(begin: .92, end: 1.0)),
                child: child,
              ),
      );
    },
  );
  final router = GoRouter(
    initialLocation: path,
    overridePlatformDefaultLocation: path != null,
    onException: (context, state, router) => router.go('/today'),
    routes: [
      GoRoute(path: '/', redirect: (_, _) => '/today'),
      ShellRoute(
        pageBuilder: (context, state, child) => NoTransitionPage<void>(
          key: const ValueKey('shell'),
          child: AdaptiveShell(uri: state.uri, child: child),
        ),
        routes: [
          route('/today', (_) => const TodayScreen(), key: 'today'),
          route('/capture', (_) => const TodayScreen(), key: 'today'),
          route('/notes', (_) => const NotesScreen(), key: 'library'),
          route('/notes/write', (_) => const WritingScreen()),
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
    return _Foreground(
      child: MaterialApp.router(
        title: PrismConstants.appName,
        debugShowCheckedModeBanner: false,
        routerConfig: ref.watch(routerProvider),
        theme: PrismTokens.light(accents: accent).themeData(),
        darkTheme: PrismTokens.dark(accents: accent).themeData(),
        themeMode: mode,
        themeAnimationDuration: Duration.zero,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        scrollBehavior: const _PrismScrollBehavior(),
        builder: (context, child) {
          final dark = context.prism.isDark;
          final foreground = dark ? Brightness.light : Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              statusBarIconBrightness: foreground,
              systemNavigationBarIconBrightness: foreground,
              systemNavigationBarContrastEnforced: false,
            ),
            child: child!,
          );
        },
      ),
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
  StreamSubscription<SharedContent>? _shares;
  StreamSubscription<DataChange>? _changes;
  late final WidgetPublisher _publisher;
  Timer? _receiptTimer;
  bool _closing = false, _locked = false;
  String? _issue;
  Future<void> _sharing = Future.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final host = ref.read(platformProvider);
    _publisher = WidgetPublisher(ref.read(libraryProvider), host.widget, ref.read(clockProvider));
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
          _setForeground(true);
        case WindowIntent.flush:
          unawaited(_flush());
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
    _shares = host.sharedContent.listen((content) {
      _sharing = _sharing.then((_) => _share(content)).catchError((Object _) {
        _problem('无法接收分享，请检查图片格式与大小。');
      });
    }, onError: (Object _) => _problem('无法接收分享，请检查图片格式与大小。'));
    _changes = ref.read(libraryProvider).changes.listen((event) {
      if (!_closing &&
          mounted &&
          event.types.any(const {'reminder', 'action', 'sync', 'conflict'}.contains)) {
        unawaited(ref.read(reminderStateProvider.notifier).refresh());
      }
    });
    ref.listenManual(todayProvider, (_, next) {
      if (!next.isLoading) _publish();
    });
    ref.listenManual(preferencesProvider.select((p) => p.mode), (_, _) => _publish());
    ref.read(liveFeedProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (host is ClientHost) {
        unawaited(
          host.markInteractive(
            WidgetsBinding.instance.currentSystemFrameTimeStamp.inMicroseconds,
            WidgetsBinding.instance.platformDispatcher.frameData.frameNumber,
          ),
        );
      }
      ref.read(statusProvider);
      unawaited(
        ref.read(preferencesProvider.notifier).applyPrivacy().then((ok) {
          if (!ok && mounted && host is ClientHost) {
            _problem('部分系统设置未生效，请在设置中核对。');
          }
        }),
      );
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      _setForeground(
        lifecycle == null ||
            lifecycle == AppLifecycleState.resumed ||
            lifecycle == AppLifecycleState.inactive,
      );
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

  void _publish() {
    if (!mounted || _closing) return;
    final mode = ref.read(preferencesProvider).mode;
    final dark =
        mode == ThemeMode.dark ||
        mode == ThemeMode.system &&
            WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
    unawaited(_publisher.refresh(dark: dark));
  }

  @override
  void didChangePlatformBrightness() => _publish();

  void _setForeground(bool active) {
    if (_closing || active && _locked) return;
    _receiptTimer?.cancel();
    if (!active) {
      unawaited(_flush());
      ref.read(liveFeedProvider.notifier).clear();
    } else {
      final alarms = ref.read(reminderStateProvider.notifier);
      unawaited(alarms.refresh(force: true));
      _receiptTimer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => unawaited(alarms.refresh()),
      );
    }
    unawaited(ref.read(syncEngineProvider).foreground(active).catchError((Object _) {}));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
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
      if (mounted && !_locked) _setForeground(true);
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
    _publisher.dispose();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_events?.cancel());
    unawaited(_capture?.cancel());
    unawaited(_shares?.cancel());
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = PrismTokens.forBrightness(MediaQuery.platformBrightnessOf(context));
    return Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_locked)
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
