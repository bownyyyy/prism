import 'package:flutter/material.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_typography.dart';

abstract final class PrismGeometry {
  static const double gap = 7;
  static const double pane = 12;
  static const double card = 10;
  static const double input = 9;
  static const double button = 8;
  static const double small = 7;
  static const double pill = 999;
  static const double node = 13;
  static const double barHeight = 40;
  static const double sidebar = 216;
  static const double rail = 58;
}

@immutable
class PrismTokens extends ThemeExtension<PrismTokens> {
  const PrismTokens({
    required this.brightness,
    required this.shell,
    required this.pane,
    required this.subtle,
    required this.hover,
    required this.elevated,
    required this.warm,
    required this.ink1,
    required this.ink2,
    required this.ink3,
    required this.line,
    required this.line2,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.accentSoft,
    required this.accentInk,
    required this.sigNeed,
    required this.sigNeedBg,
    required this.sigNeedBd,
    required this.sigWork,
    required this.sigWorkBg,
    required this.sigOk,
    required this.sigOkBg,
    required this.sigWait,
    required this.sigWaitBg,
    required this.sigErr,
    required this.sigErrBg,
    required this.sigErrBd,
    required this.sigQuote,
    required this.dlDawn,
    required this.dlNoon,
    required this.dlGold,
    required this.dlDusk,
    required this.dlNight,
  });

  factory PrismTokens.light({PrismAccents accents = PrismAccents.mono}) =>
      PrismTokens.forBrightness(Brightness.light, accents: accents);

  /// Fixed dark inks from board 03. Posters are cover artwork, independent
  /// of the selected app accent, including in dark mode.
  static const posterInks = [
    (Color(0xff253547), Color(0xff121a24)),
    (Color(0xff4f5b55), Color(0xff232b27)),
    (Color(0xff764a38), Color(0xff361f16)),
    (Color(0xff83623b), Color(0xff3d2c18)),
  ];
  static const posterText = Color(0xfff8f7f3);
  factory PrismTokens.dark({PrismAccents accents = PrismAccents.mono}) =>
      PrismTokens.forBrightness(Brightness.dark, accents: accents);

  factory PrismTokens.forBrightness(
    Brightness brightness, {
    PrismAccents accents = PrismAccents.mono,
  }) {
    final dark = brightness == Brightness.dark;
    final a = accents.resolve(brightness);
    return PrismTokens(
      brightness: brightness,
      shell: dark ? const Color(0xff0b0b0d) : const Color(0xfff3f3f1),
      pane: dark ? const Color(0xff131316) : const Color(0xffffffff),
      subtle: dark ? const Color(0xff1a1a1e) : const Color(0xfff7f7f5),
      hover: dark
          ? const Color.fromRGBO(255, 255, 255, .055)
          : const Color.fromRGBO(20, 20, 19, .042),
      elevated: dark ? const Color(0xff1e1e23) : const Color(0xffffffff),
      warm: dark ? const Color(0xff1d1a14) : const Color(0xfffaf7f0),
      ink1: dark ? const Color(0xfff2f2f0) : const Color(0xff141413),
      ink2: dark ? const Color(0xffa1a1a8) : const Color(0xff54544f),
      ink3: dark ? const Color(0xff6c6c75) : const Color(0xff8c8c86),
      line: dark ? const Color.fromRGBO(255, 255, 255, .08) : const Color.fromRGBO(20, 20, 19, .08),
      line2: dark
          ? const Color.fromRGBO(255, 255, 255, .16)
          : const Color.fromRGBO(20, 20, 19, .15),
      primary: dark ? const Color(0xfff4f4f2) : const Color(0xff171716),
      onPrimary: dark ? const Color(0xff111113) : const Color(0xfffafafa),
      accent: a.accent,
      accentSoft: a.accentSoft,
      accentInk: a.accentInk,
      sigNeed: dark ? const Color(0xfffb923c) : const Color(0xffd95f18),
      sigNeedBg: dark
          ? const Color.fromRGBO(251, 146, 60, .13)
          : const Color.fromRGBO(217, 95, 24, .09),
      sigNeedBd: dark
          ? const Color.fromRGBO(251, 146, 60, .28)
          : const Color.fromRGBO(217, 95, 24, .24),
      sigWork: dark ? const Color(0xfffacc15) : const Color(0xffca8a04),
      sigWorkBg: dark
          ? const Color.fromRGBO(250, 204, 21, .13)
          : const Color.fromRGBO(202, 138, 4, .10),
      sigOk: dark ? const Color(0xff4ade80) : const Color(0xff15803d),
      sigOkBg: dark
          ? const Color.fromRGBO(74, 222, 128, .12)
          : const Color.fromRGBO(21, 128, 61, .09),
      sigWait: dark ? const Color(0xff818cf8) : const Color(0xff4f46e5),
      sigWaitBg: dark
          ? const Color.fromRGBO(129, 140, 248, .14)
          : const Color.fromRGBO(79, 70, 229, .09),
      sigErr: dark ? const Color(0xfff87171) : const Color(0xffc23b2b),
      sigErrBg: dark ? const Color(0xff241618) : const Color(0xfffdf3f2),
      sigErrBd: dark
          ? const Color.fromRGBO(248, 113, 113, .30)
          : const Color.fromRGBO(194, 59, 43, .26),
      sigQuote: dark ? const Color(0xffdfb063) : const Color(0xffc98c32),
      dlDawn: const Color(0xffe5a994),
      dlNoon: const Color(0xffe6d084),
      dlGold: const Color(0xffe3a54b),
      dlDusk: const Color(0xffd47864),
      dlNight: const Color(0xff6070a8),
    );
  }

  final Brightness brightness;
  final Color shell;
  final Color pane;
  final Color subtle;
  final Color hover;
  final Color elevated;
  final Color warm;
  final Color ink1;
  final Color ink2;
  final Color ink3;
  final Color line;
  final Color line2;
  final Color primary;
  final Color onPrimary;
  final Color accent;
  final Color accentSoft;
  final Color accentInk;
  final Color sigNeed;
  final Color sigNeedBg;
  final Color sigNeedBd;
  final Color sigWork;
  final Color sigWorkBg;
  final Color sigOk;
  final Color sigOkBg;
  final Color sigWait;
  final Color sigWaitBg;
  final Color sigErr;
  final Color sigErrBg;
  final Color sigErrBd;
  final Color sigQuote;
  final Color dlDawn;
  final Color dlNoon;
  final Color dlGold;
  final Color dlDusk;
  final Color dlNight;

  bool get isDark => brightness == Brightness.dark;
  Color get quoteBorder => const Color.fromRGBO(201, 140, 50, .22);
  Color get paneLight => const Color.fromRGBO(255, 255, 255, .04);
  Color get floatLight => const Color.fromRGBO(255, 255, 255, .07);
  Color get nodeLight => const Color.fromRGBO(255, 255, 255, .06);
  Color daylight(DaylightPeriod period) => switch (period) {
    DaylightPeriod.dawn => dlDawn,
    DaylightPeriod.noon => dlNoon,
    DaylightPeriod.gold => dlGold,
    DaylightPeriod.dusk => dlDusk,
    DaylightPeriod.night => dlNight,
  };

  List<BoxShadow> get paneShadow => isDark
      ? const []
      : const [
          BoxShadow(color: Color.fromRGBO(0, 0, 0, .035), offset: Offset(0, 1), blurRadius: 2),
        ];
  List<BoxShadow> get floatShadow => isDark
      ? const [
          BoxShadow(color: Color.fromRGBO(0, 0, 0, .45), offset: Offset(0, 12), blurRadius: 32),
        ]
      : const [
          BoxShadow(color: Color.fromRGBO(0, 0, 0, .06), offset: Offset(0, 6), blurRadius: 20),
          BoxShadow(color: Color.fromRGBO(0, 0, 0, .04), offset: Offset(0, 1), blurRadius: 2),
        ];
  List<BoxShadow> get nodeShadow => isDark
      ? const [BoxShadow(color: Color.fromRGBO(0, 0, 0, .38), offset: Offset(0, 6), blurRadius: 18)]
      : const [
          BoxShadow(color: Color.fromRGBO(0, 0, 0, .055), offset: Offset(0, 2), blurRadius: 8),
          BoxShadow(color: Color.fromRGBO(0, 0, 0, .04), offset: Offset(0, 1), blurRadius: 2),
        ];
  List<BoxShadow> get windowShadow => isDark
      ? const [
          BoxShadow(color: Color.fromRGBO(0, 0, 0, .55), offset: Offset(0, 18), blurRadius: 48),
        ]
      : const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, .10),
            offset: Offset(0, 8),
            blurRadius: 32,
            spreadRadius: -6,
          ),
          BoxShadow(color: Color.fromRGBO(0, 0, 0, .05), offset: Offset(0, 1), blurRadius: 3),
        ];

  @override
  PrismTokens copyWith({
    Brightness? brightness,
    Color? shell,
    Color? pane,
    Color? subtle,
    Color? hover,
    Color? elevated,
    Color? warm,
    Color? ink1,
    Color? ink2,
    Color? ink3,
    Color? line,
    Color? line2,
    Color? primary,
    Color? onPrimary,
    Color? accent,
    Color? accentSoft,
    Color? accentInk,
    Color? sigNeed,
    Color? sigNeedBg,
    Color? sigNeedBd,
    Color? sigWork,
    Color? sigWorkBg,
    Color? sigOk,
    Color? sigOkBg,
    Color? sigWait,
    Color? sigWaitBg,
    Color? sigErr,
    Color? sigErrBg,
    Color? sigErrBd,
    Color? sigQuote,
    Color? dlDawn,
    Color? dlNoon,
    Color? dlGold,
    Color? dlDusk,
    Color? dlNight,
  }) => PrismTokens(
    brightness: brightness ?? this.brightness,
    shell: shell ?? this.shell,
    pane: pane ?? this.pane,
    subtle: subtle ?? this.subtle,
    hover: hover ?? this.hover,
    elevated: elevated ?? this.elevated,
    warm: warm ?? this.warm,
    ink1: ink1 ?? this.ink1,
    ink2: ink2 ?? this.ink2,
    ink3: ink3 ?? this.ink3,
    line: line ?? this.line,
    line2: line2 ?? this.line2,
    primary: primary ?? this.primary,
    onPrimary: onPrimary ?? this.onPrimary,
    accent: accent ?? this.accent,
    accentSoft: accentSoft ?? this.accentSoft,
    accentInk: accentInk ?? this.accentInk,
    sigNeed: sigNeed ?? this.sigNeed,
    sigNeedBg: sigNeedBg ?? this.sigNeedBg,
    sigNeedBd: sigNeedBd ?? this.sigNeedBd,
    sigWork: sigWork ?? this.sigWork,
    sigWorkBg: sigWorkBg ?? this.sigWorkBg,
    sigOk: sigOk ?? this.sigOk,
    sigOkBg: sigOkBg ?? this.sigOkBg,
    sigWait: sigWait ?? this.sigWait,
    sigWaitBg: sigWaitBg ?? this.sigWaitBg,
    sigErr: sigErr ?? this.sigErr,
    sigErrBg: sigErrBg ?? this.sigErrBg,
    sigErrBd: sigErrBd ?? this.sigErrBd,
    sigQuote: sigQuote ?? this.sigQuote,
    dlDawn: dlDawn ?? this.dlDawn,
    dlNoon: dlNoon ?? this.dlNoon,
    dlGold: dlGold ?? this.dlGold,
    dlDusk: dlDusk ?? this.dlDusk,
    dlNight: dlNight ?? this.dlNight,
  );

  @override
  PrismTokens lerp(covariant PrismTokens? other, double t) {
    if (other == null || t == 0) return this;
    if (t == 1) return other;
    return PrismTokens(
      brightness: t < .5 ? brightness : other.brightness,
      shell: Color.lerp(shell, other.shell, t)!,
      pane: Color.lerp(pane, other.pane, t)!,
      subtle: Color.lerp(subtle, other.subtle, t)!,
      hover: Color.lerp(hover, other.hover, t)!,
      elevated: Color.lerp(elevated, other.elevated, t)!,
      warm: Color.lerp(warm, other.warm, t)!,
      ink1: Color.lerp(ink1, other.ink1, t)!,
      ink2: Color.lerp(ink2, other.ink2, t)!,
      ink3: Color.lerp(ink3, other.ink3, t)!,
      line: Color.lerp(line, other.line, t)!,
      line2: Color.lerp(line2, other.line2, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentInk: Color.lerp(accentInk, other.accentInk, t)!,
      sigNeed: Color.lerp(sigNeed, other.sigNeed, t)!,
      sigNeedBg: Color.lerp(sigNeedBg, other.sigNeedBg, t)!,
      sigNeedBd: Color.lerp(sigNeedBd, other.sigNeedBd, t)!,
      sigWork: Color.lerp(sigWork, other.sigWork, t)!,
      sigWorkBg: Color.lerp(sigWorkBg, other.sigWorkBg, t)!,
      sigOk: Color.lerp(sigOk, other.sigOk, t)!,
      sigOkBg: Color.lerp(sigOkBg, other.sigOkBg, t)!,
      sigWait: Color.lerp(sigWait, other.sigWait, t)!,
      sigWaitBg: Color.lerp(sigWaitBg, other.sigWaitBg, t)!,
      sigErr: Color.lerp(sigErr, other.sigErr, t)!,
      sigErrBg: Color.lerp(sigErrBg, other.sigErrBg, t)!,
      sigErrBd: Color.lerp(sigErrBd, other.sigErrBd, t)!,
      sigQuote: Color.lerp(sigQuote, other.sigQuote, t)!,
      dlDawn: Color.lerp(dlDawn, other.dlDawn, t)!,
      dlNoon: Color.lerp(dlNoon, other.dlNoon, t)!,
      dlGold: Color.lerp(dlGold, other.dlGold, t)!,
      dlDusk: Color.lerp(dlDusk, other.dlDusk, t)!,
      dlNight: Color.lerp(dlNight, other.dlNight, t)!,
    );
  }

  ThemeData themeData() {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      secondary: primary,
      onSecondary: onPrimary,
      tertiary: primary,
      onTertiary: onPrimary,
      primaryContainer: subtle,
      onPrimaryContainer: ink1,
      secondaryContainer: subtle,
      onSecondaryContainer: ink1,
      tertiaryContainer: subtle,
      onTertiaryContainer: ink1,
      error: sigErr,
      onError: sigErrBg,
      errorContainer: sigErrBg,
      onErrorContainer: sigErr,
      surface: pane,
      onSurface: ink1,
      onSurfaceVariant: ink2,
      surfaceDim: shell,
      surfaceBright: elevated,
      surfaceContainerLowest: shell,
      surfaceContainerLow: subtle,
      surfaceContainer: pane,
      surfaceContainerHigh: elevated,
      surfaceContainerHighest: elevated,
      outline: line2,
      outlineVariant: line,
      surfaceTint: Colors.transparent,
      inverseSurface: primary,
      onInverseSurface: onPrimary,
      inversePrimary: onPrimary,
    );
    final base = ThemeData(
      useMaterial3: false,
      brightness: brightness,
      colorScheme: scheme,
      primaryColor: primary,
      canvasColor: pane,
      scaffoldBackgroundColor: shell,
      cardColor: elevated,
      dividerColor: line,
      fontFamily: PrismTypography.sansFamily,
      fontFamilyFallback: PrismTypography.sansFallback,
      applyElevationOverlayColor: false,
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: hover,
      focusColor: hover,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionHandleColor: primary,
        selectionColor: ink1.withValues(alpha: .16),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        contentPadding: EdgeInsets.zero,
        filled: false,
        border: InputBorder.none,
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        hintStyle: PrismTypography.input.copyWith(color: ink3),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        decoration: BoxDecoration(color: primary, borderRadius: BorderRadius.circular(7)),
        textStyle: PrismTypography.caption.copyWith(color: onPrimary),
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 9),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(4),
        radius: const Radius.circular(4),
        thumbColor: WidgetStatePropertyAll(ink3.withValues(alpha: .46)),
      ),
    );
    return base.copyWith(
      extensions: [this],
      textTheme: base.textTheme
          .apply(bodyColor: ink1, displayColor: ink1)
          .copyWith(
            bodyMedium: PrismTypography.body.copyWith(color: ink1),
            bodyLarge: PrismTypography.reading.copyWith(color: ink1),
            bodySmall: PrismTypography.caption.copyWith(color: ink2),
            titleLarge: PrismTypography.heading.copyWith(color: ink1),
            titleMedium: PrismTypography.section.copyWith(color: ink1),
            titleSmall: PrismTypography.cardTitle.copyWith(color: ink1),
            labelLarge: PrismTypography.button.copyWith(color: ink1),
            labelMedium: PrismTypography.ui(PrismSize.label.sp, color: ink1),
            labelSmall: PrismTypography.caption.copyWith(color: ink2),
          ),
    );
  }
}

extension PrismContext on BuildContext {
  PrismTokens get prism => Theme.of(this).extension<PrismTokens>()!;
  double get hairline => 1 / MediaQuery.devicePixelRatioOf(this);

  /// Draw one physical pixel inside the stroke, including the rounded corners.
  CustomPainter? topLight(
    double radius, {
    bool elevated = false,
    bool node = false,
    double? inset,
  }) {
    final tokens = prism;
    if (!tokens.isDark) return null;
    return _TopLight(
      node
          ? tokens.nodeLight
          : elevated
          ? tokens.floatLight
          : tokens.paneLight,
      radius,
      hairline,
      inset ?? hairline,
    );
  }
}

class _TopLight extends CustomPainter {
  const _TopLight(this.color, this.radius, this.width, this.inset);
  final Color color;
  final double radius;
  final double width;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(inset);
    final outer = RRect.fromRectAndRadius(rect, Radius.circular(radius - inset));
    final edge = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(outer)
      ..addRRect(outer.shift(Offset(0, width)));
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(rect.left, rect.top, rect.right, rect.center.dy));
    canvas.drawPath(edge, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TopLight oldDelegate) =>
      color != oldDelegate.color ||
      radius != oldDelegate.radius ||
      width != oldDelegate.width ||
      inset != oldDelegate.inset;
}
