import 'dart:math' as math;

import 'package:flutter/widgets.dart';

@immutable
class PrismAccent {
  const PrismAccent(this.accent, this.accentSoft, this.accentInk);

  final Color accent;
  final Color accentSoft;
  final Color accentInk;
}

/// A choice always includes both appearances. A theme switch never reuses the
/// other appearance's softened background or text color.
@immutable
class PrismAccents {
  const PrismAccents._(this.id, this.label, this.light, this.dark);

  final String id;
  final String label;
  final PrismAccent light;
  final PrismAccent dark;

  PrismAccent resolve(Brightness brightness) => brightness == Brightness.light ? light : dark;

  static const PrismAccents mono = PrismAccents._(
    'mono',
    '默认黑',
    PrismAccent(Color(0xff18181b), Color.fromRGBO(24, 24, 27, .075), Color(0xff18181b)),
    PrismAccent(Color(0xffe4e4e7), Color.fromRGBO(255, 255, 255, .10), Color(0xfff4f4f5)),
  );
  static const PrismAccents cobalt = PrismAccents._(
    'cobalt',
    '钴蓝',
    PrismAccent(Color(0xff2563eb), Color.fromRGBO(37, 99, 235, .10), Color(0xff1d4ed8)),
    PrismAccent(Color(0xff60a5fa), Color.fromRGBO(96, 165, 250, .16), Color(0xff93c5fd)),
  );
  static const PrismAccents pine = PrismAccents._(
    'pine',
    '松绿',
    PrismAccent(Color(0xff235c47), Color.fromRGBO(35, 92, 71, .10), Color(0xff1d4d3b)),
    PrismAccent(Color(0xff6fc2a0), Color.fromRGBO(111, 194, 160, .16), Color(0xff96d7bc)),
  );
  static const PrismAccents terra = PrismAccents._(
    'terra',
    '暖橙',
    PrismAccent(Color(0xffb85436), Color.fromRGBO(184, 84, 54, .10), Color(0xff9a4127)),
    PrismAccent(Color(0xffe68a6e), Color.fromRGBO(230, 138, 110, .16), Color(0xfff0a892)),
  );
  static const PrismAccents iris = PrismAccents._(
    'iris',
    '淡紫',
    PrismAccent(Color(0xff6d4fc2), Color.fromRGBO(109, 79, 194, .10), Color(0xff5b3eb0)),
    PrismAccent(Color(0xffa98ef0), Color.fromRGBO(169, 142, 240, .16), Color(0xffc4b0f7)),
  );
  static const List<PrismAccents> presets = [mono, cobalt, pine, terra, iris];

  static final RegExp _hex = RegExp(r'^#?([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$');

  /// Accept CSS #rgb or #rrggbb, with optional '#'. Alpha is not a theme input.
  factory PrismAccents.custom(String hex) {
    final raw = _hex.firstMatch(hex.trim())?.group(1);
    if (raw == null) throw const FormatException('请输入三位或六位十六进制颜色');
    final value = (raw.length == 3 ? raw.split('').map((c) => c + c).join() : raw).toUpperCase();
    final base = HSLColor.fromColor(Color(0xff000000 | int.parse(value, radix: 16)));
    return PrismAccents._(
      'custom',
      '#$value',
      _derive(base, dark: false),
      _derive(base, dark: true),
    );
  }

  static double contrast(Color a, Color b) {
    final x = a.computeLuminance();
    final y = b.computeLuminance();
    return (math.max(x, y) + .05) / (math.min(x, y) + .05);
  }

  static PrismAccent _derive(HSLColor base, {required bool dark}) {
    final min = dark ? .66 : .32;
    final max = dark ? .76 : .46;
    final hue = dark ? base.withSaturation(base.saturation * .85) : base;
    final l = base.lightness.clamp(min, max);
    var color = hue.withLightness(l).toColor();
    // HSLColor quantizes to RGB8. At the endpoints a half-step can land on
    // the wrong side of the limit, so move one channel step inward.
    final actual = HSLColor.fromColor(color).lightness;
    if (actual < min || actual > max) {
      color = hue.withLightness(actual < min ? min + 1 / 255 : max - 1 / 255).toColor();
    }
    final soft = color.withValues(alpha: dark ? .16 : .10);
    final pane = dark ? const Color(0xff131316) : const Color(0xffffffff);
    final capsule = Color.alphaBlend(soft, pane);
    bool readable(Color ink) => contrast(ink, pane) >= 4.5 && contrast(ink, capsule) >= 4.5;

    // Start at the specified offset. Saturated yellow and green can still be
    // very bright at low HSL lightness. Search for the nearest readable ink,
    // checking the actual quantized RGB result instead of approximating Y.
    var near = l + (dark ? .08 : -.06);
    var ink = hue.withLightness(near).toColor();
    if (!readable(ink)) {
      var far = dark ? 1.0 : 0.0;
      for (var i = 0; i < 12; i++) {
        final mid = (near + far) / 2;
        if (readable(hue.withLightness(mid).toColor())) {
          far = mid;
        } else {
          near = mid;
        }
      }
      ink = hue.withLightness(far).toColor();
    }
    return PrismAccent(color, soft, ink);
  }
}
