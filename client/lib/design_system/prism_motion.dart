import 'package:flutter/widgets.dart';

abstract final class PrismMotion {
  static const Curve ease = Curves.easeOutCubic;
  static const Duration press = Duration(milliseconds: 80);
  static const Duration selection = Duration(milliseconds: 160);
  static const Duration desktopPage = Duration(milliseconds: 130);
  static const Duration dialog = Duration(milliseconds: 150);
  static const Duration drawer = Duration(milliseconds: 200);
  static const Duration dock = Duration(milliseconds: 180);
  static const Duration tab = Duration(milliseconds: 220);
  static const Duration detail = Duration(milliseconds: 250);
  static const Duration voice = Duration(milliseconds: 390);
  static const Duration sidebar = Duration(milliseconds: 220);
  static const Cubic sidebarCurve = Cubic(.2, .7, .2, 1);
  static const Duration hover = Duration(milliseconds: 120);
  static const Curve hoverCurve = Curves.easeOut;
  static const SpringDescription sheet = SpringDescription(mass: 1, stiffness: 360, damping: 32);
  static const Duration adopt = Duration(milliseconds: 240);
  static const Duration pulse = Duration(milliseconds: 840);

  static Duration duration(BuildContext context, Duration normal) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;

  /// A sheet uses the spring only when animation is enabled.
  static SpringDescription? sheetFor(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ? null : sheet;

  /// The modal route animates its own barrier. Only transform the surface.
  static Widget dialogTransition(
    BuildContext context,
    Animation<double> animation,
    Widget child, {
    double scale = .96,
    double drop = 0,
    Alignment alignment = Alignment.center,
  }) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final progress = animation.drive(CurveTween(curve: ease));
    return FadeTransition(
      opacity: progress,
      child: AnimatedBuilder(
        animation: progress,
        builder: (context, child) =>
            Transform.translate(offset: Offset(0, -drop * (1 - progress.value)), child: child),
        child: ScaleTransition(
          alignment: alignment,
          scale: progress.drive(Tween(begin: scale, end: 1.0)),
          child: child,
        ),
      ),
    );
  }
}
