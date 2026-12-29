import 'package:flutter/painting.dart';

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

  static final TextStyle date = serif(23, height: 1.2, letterSpacing: -.345);
  static final TextStyle title = serif(24, letterSpacing: -.36);
  static final TextStyle writingTitle = serif(28, height: 1.3);
  static final TextStyle cardTitle = serif(15.5, height: 1.2);
  static final TextStyle quote = serif(16, weight: FontWeight.w500, height: 1.75);
  static final TextStyle body = ui(15, height: 1.88);
  static final TextStyle reading = ui(16, height: 1.9);
  static final TextStyle writing = ui(16.5, height: 1.9);
  static final TextStyle chat = ui(14, height: 1.72);
  static final TextStyle navigation = ui(13.5);
  static final TextStyle caption = ui(11.5);
}
