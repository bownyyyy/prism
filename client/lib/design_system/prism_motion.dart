import 'package:flutter/widgets.dart';

abstract final class PrismMotion {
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
}
