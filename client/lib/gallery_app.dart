import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/gallery.dart';

final StateProvider<PrismAccents> accentProvider = StateProvider((ref) => PrismAccents.mono);
final StateProvider<ThemeMode> modeProvider = StateProvider((ref) => ThemeMode.system);

final _router = Provider<GoRouter>((ref) {
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (context, state) => const _GalleryRoute())],
  );
  ref.onDispose(router.dispose);
  return router;
});

class _GalleryRoute extends ConsumerWidget {
  const _GalleryRoute();

  @override
  Widget build(BuildContext context, WidgetRef ref) => PrismGallery(
    accents: ref.watch(accentProvider),
    onAccent: (value) => ref.read(accentProvider.notifier).state = value,
    onBrightness: (value) => ref.read(modeProvider.notifier).state = value == Brightness.dark
        ? ThemeMode.dark
        : ThemeMode.light,
  );
}

class PrismGalleryApp extends ConsumerWidget {
  const PrismGalleryApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accents = ref.watch(accentProvider);
    return MaterialApp.router(
      title: PrismConstants.appName,
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(_router),
      theme: PrismTokens.light(accents: accents).themeData(),
      darkTheme: PrismTokens.dark(accents: accents).themeData(),
      themeMode: ref.watch(modeProvider),
      themeAnimationDuration: Duration.zero,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      scrollBehavior: const _PrismScrollBehavior(),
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
