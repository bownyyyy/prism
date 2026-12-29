import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/swipe_back.dart';
import 'package:prism_client/shell/ui.dart';

/// Scoped to the shell navigator. Only actual top-page changes determine
/// direction, never a theme/keyboard rebuild or an offstage parent page.
class PrismPageMotion extends NavigatorObserver {
  double _direction = 1;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    final from = previousTopRoute?.settings.arguments;
    final to = topRoute.settings.arguments;
    if (from is Uri && to is Uri) {
      _direction = to.tabIndex < from.tabIndex || from.isChildOf(to) ? -1 : 1;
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
      reverseTransitionDuration: duration,
      transitionsBuilder: (context, animation, _, child) {
        if (detail) return PrismSwipeBack(uri: uri, animation: animation, child: child);
        if (duration == Duration.zero || MediaQuery.disableAnimationsOf(context)) return child;
        final progress = animation.drive(CurveTween(curve: PrismMotion.ease));
        return FadeTransition(
          opacity: progress.drive(Tween(begin: mobile ? .82 : .92, end: 1.0)),
          child: !mobile
              ? child
              : AnimatedBuilder(
                  animation: progress,
                  builder: (context, child) => Transform.translate(
                    offset: Offset(_direction * 16 * (1 - progress.value), 0),
                    child: child,
                  ),
                  child: child,
                ),
        );
      },
    );
  }
}
