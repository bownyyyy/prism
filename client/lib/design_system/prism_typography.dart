import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/painting.dart';

/// Unscaled logical pixels. Use the same role for layout measurements and
/// painting. Keep platform density separate from the user's TextScaler.
enum PrismSize {
  badge(12.5, 11.5),
  caption(13, 12),
  navigation(13, 14),
  label(14, 13),
  button(14.5, 13),
  secondary(15, 13.5),
  input(16, 14),
  body(16, 14.5),
  reading(17, 16),
  cardTitle(17, 16),
  section(18, 17),
  heading(22, 20),
  date(24, 23),
  title(26, 24),
  writingTitle(26, 28);

  const PrismSize(this.mobile, this.desktop);
  final double mobile, desktop;

  double get sp => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => mobile,
    _ => desktop,
  };
}

abstract final class PrismTypography {
  static const String sansFamily = 'Noto Sans SC';
  static const String serifFamily = 'Noto Serif SC';
  static const String markFamily = 'Gelasio';
  static const List<String> sansFallback = ['Microsoft YaHei UI', 'Noto Sans CJK SC', 'sans-serif'];
  static const List<String> serifFallback = [sansFamily, 'SimSun', 'Noto Serif CJK SC', 'serif'];
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];
  static const double readingWidth = 560;
  static const double chatWidth = 650;

  static const TextStyle brand = TextStyle(
    fontFamily: markFamily,
    fontSize: 21,
    fontStyle: FontStyle.italic,
    fontWeight: FontWeight.w400,
    height: 1,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
  );
  static final TextStyle mobileBrand = brand.copyWith(fontSize: 20);
  static final TextStyle launchBrand = brand.copyWith(fontSize: 38);

  static TextStyle ui(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w400,
    double height = 1.45,
  }) {
    assert(weight == FontWeight.w400 || weight == FontWeight.w500 || weight == FontWeight.w600);
    return TextStyle(
      fontFamily: sansFamily,
      fontFamilyFallback: sansFallback,
      fontSize: size,
      fontWeight: weight,
      fontStyle: FontStyle.normal,
      color: color,
      height: height,
      letterSpacing: 0,
      fontFeatures: tabular,
      leadingDistribution: TextLeadingDistribution.even,
    );
  }

  static TextStyle metric(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w500,
    double height = 1.4,
  }) => ui(size, color: color, weight: weight, height: height);

  static TextStyle serif(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w600,
    double height = 1.35,
    double letterSpacing = 0,
  }) {
    assert(weight == FontWeight.w500 || weight == FontWeight.w600);
    return TextStyle(
      fontFamily: serifFamily,
      fontFamilyFallback: serifFallback,
      fontSize: size,
      fontWeight: weight,
      fontStyle: FontStyle.normal,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontFeatures: tabular,
      leadingDistribution: TextLeadingDistribution.even,
    );
  }

  static TextStyle get date => serif(PrismSize.date.sp, height: 1.25, letterSpacing: -.3);
  static TextStyle get title => serif(PrismSize.title.sp, letterSpacing: -.3);
  static TextStyle get writingTitle => serif(PrismSize.writingTitle.sp, height: 1.3);
  static TextStyle get heading => serif(PrismSize.heading.sp, height: 1.3);
  static TextStyle get section => serif(PrismSize.section.sp);
  static TextStyle get cardTitle => serif(PrismSize.cardTitle.sp);
  static TextStyle get quote => serif(PrismSize.reading.sp, weight: FontWeight.w500, height: 1.75);
  static TextStyle get body => ui(PrismSize.body.sp, height: 1.65);
  static TextStyle get reading => ui(PrismSize.reading.sp, height: 1.85);
  static TextStyle get writing => ui(PrismSize.reading.sp, height: 1.85);
  static TextStyle get chat => ui(PrismSize.body.sp, height: 1.65);
  static TextStyle get input => ui(PrismSize.input.sp, height: 1.5);
  static TextStyle get button => ui(PrismSize.button.sp, weight: FontWeight.w500, height: 1.35);
  static TextStyle get navigation => ui(PrismSize.navigation.sp, height: 1.25);
  static TextStyle get caption => ui(PrismSize.caption.sp);
}
