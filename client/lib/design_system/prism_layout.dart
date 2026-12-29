import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

extension ScreenLayout on BuildContext {
  double get screenWidth => MediaQuery.sizeOf(this).width;
  double get scale {
    final size = PrismSize.body.sp;
    return MediaQuery.textScalerOf(this).scale(size) / size;
  }

  bool get handset =>
      screenWidth < 600 &&
      (Theme.of(this).platform == TargetPlatform.android ||
          Theme.of(this).platform == TargetPlatform.iOS ||
          screenWidth < 470);
  bool get narrow => screenWidth < 840;
  bool get wide => screenWidth >= 1180;
  // Android reports partial IME insets during the gesture-bar animation.
  // Layout follows every pixel, but only a real keyboard should hide controls.
  bool get ime =>
      MediaQuery.viewInsetsOf(this).bottom > math.max(48.0, MediaQuery.viewPaddingOf(this).bottom);
  bool get windows => Theme.of(this).platform == TargetPlatform.windows;
  BorderSide get edge => BorderSide(color: prism.line, width: hairline);
  BoxDecoration surface({
    Color? fill,
    Color? stroke,
    double radius = 10,
    List<BoxShadow>? shadow,
  }) => BoxDecoration(
    color: fill ?? prism.elevated,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: stroke ?? prism.line, width: hairline),
    boxShadow: shadow,
  );
}
