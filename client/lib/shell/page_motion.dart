import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/swipe_back.dart';
import 'package:prism_client/shell/ui.dart';

/// Scoped to the shell navigator. Only actual top-page changes determine
/// direction, never a theme/keyboard rebuild or an offstage parent page.
class PrismPageMotion extends NavigatorObserver {
  final _direction = Expando<double>();
  final _revealedParent = Expando<Route<dynamic>>();
  final _replacement = Expando<PageRoute<dynamic>>();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _revealedParent[route] = previousRoute;
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    if (topRoute is PageRoute<dynamic> && previousTopRoute != null && !previousTopRoute.isActive) {
      _replacement[previousTopRoute] = topRoute;
    }
    final from = previousTopRoute?.settings.arguments;
    final to = topRoute.settings.arguments;
    if (from is Uri && to is Uri) {
      _direction[topRoute] ??= to.tabIndex < from.tabIndex || from.isChildOf(to) ? -1 : 1;
    }
  }

  Page<void> page(BuildContext context, GoRouterState state, String key, Widget child) {
    final uri = state.uri;
    final mobile = context.handset;
    final detail = mobile && uri.detail;
    final duration = PrismMotion.duration(
      context,
      !mobile
          ? PrismMotion.desktopPage
          : detail
          ? PrismMotion.detail
          : PrismMotion.tab,
    );
    // Keep the same reader when only the query changes. Retain a separate
    // key on rotation if the library is still mounted underneath it.
    final pushed = state.pageKey.value != state.fullPath;
    final identity = detail || pushed
        ? (uri.path, uri.path == '/extensions' ? uri.queryParameters['id'] : null)
        : key;
    return CustomTransitionPage<void>(
      key: ValueKey(identity),
      arguments: uri,
      child: child,
      transitionDuration: duration,
      reverseTransitionDuration: detail ? duration : Duration.zero,
      transitionsBuilder: (context, animation, _, child) {
        final route = ModalRoute.of(context)!;
        // A real pop animates over the retained parent. During replacement,
        // HeroController measures the incoming route offstage for one frame.
        // Only the previous top may fill that frame, without reverse motion.
        if (!route.isActive && !(detail && _revealedParent[route]?.isCurrent == true)) {
          final next = _replacement[route];
          if (next == null || !next.isCurrent || !next.offstage) return const SizedBox.shrink();
          // ModalRoute restores its animation proxy when it comes onstage.
          // Rebuild even when the animation clock hasn't advanced yet.
          return ListenableBuilder(
            listenable: next.animation!,
            child: IgnorePointer(child: child),
            builder: (_, page) => next.isCurrent && next.offstage ? page! : const SizedBox.shrink(),
          );
        }
        if (detail) return PrismSwipeBack(uri: uri, animation: animation, child: child);
        if (duration == Duration.zero || MediaQuery.disableAnimationsOf(context)) return child;
        final progress = animation.drive(CurveTween(curve: PrismMotion.ease));
        if (!mobile) {
          return ColoredBox(
            color: context.prism.shell,
            child: FadeTransition(
              opacity: progress.drive(Tween(begin: .92, end: 1.0)),
              child: child,
            ),
          );
        }
        final direction = _direction[route] ?? 1.0;
        return ColoredBox(
          color: context.prism.pane,
          child: ClipRect(
            child: Transform.translate(
              offset: Offset(direction * 16 * (1 - progress.value), 0),
              child: child,
            ),
          ),
        );
      },
    );
  }
}
