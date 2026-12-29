import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/prism_typography.dart';

/// flutter_tester starts with Ahem. All family names here must match pubspec
/// and all faces must be registered before any paragraph is measured.
Future<void>? _loaded;

Future<void> loadGoldenFonts() {
  TestWidgetsFlutterBinding.ensureInitialized();
  return _loaded ??= _load();
}

Future<void> _load() async {
  const assets = <String, List<String>>{
    PrismTypography.markFamily: ['Gelasio-Italic'],
    PrismTypography.serifFamily: ['NotoSerifSC-Medium', 'NotoSerifSC-SemiBold'],
    PrismTypography.sansFamily: ['NotoSansSC-Regular', 'NotoSansSC-Medium', 'NotoSansSC-SemiBold'],
  };
  for (final family in assets.entries) {
    final loader = FontLoader(family.key);
    for (final face in family.value) {
      loader.addFont(rootBundle.load('assets/fonts/$face.ttf'));
    }
    await loader.load();
  }
}
