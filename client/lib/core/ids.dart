import 'dart:math';

import 'package:prism_client/core/constants.dart';

abstract final class PrismIds {
  static final RegExp _invalid = RegExp('[^a-zA-Z0-9_:.-]');
  static final Random _random = Random.secure();

  /// Mirrors the existing clients, including reserved object keys.
  static bool isValid(String value) =>
      value.isNotEmpty &&
      value.length <= PrismConstants.maxIdLength &&
      !_invalid.hasMatch(value) &&
      !const {'__proto__', 'prototype', 'constructor'}.contains(value);

  /// 128 random bits. No clock, device name or account information in the ID.
  static String operationId() {
    final result = StringBuffer('op:');
    for (var i = 0; i < 16; i++) {
      result.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return result.toString();
  }
}
