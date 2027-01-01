import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/domain/view_definition.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase4_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  for (final mobile in [false, true]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      phase4Test(
        '12 renderers and 03 workspaces · $scale×',
        (a, t) async {
          for (final size
              in mobile
                  ? [const Size(390, 844), const Size(320, 600)]
                  : [const Size(1280, 800), const Size(600, 760), const Size(470, 445)]) {
            t.view.physicalSize = size;
            for (final kind in [
              ...ViewKind.values.map((k) => k.name),
              'topic',
              'films',
              'coffee',
              'extensions',
              'hub',
            ]) {
              await a.visit(kind);
              if (trailViewNames.containsKey(kind)) {
                expect(keyOf('renderer-$kind'), findsOneWidget, reason: '$kind at $size');
              }
              if (mobile) {
                final visible = kind == 'hub' ? findsOneWidget : findsNothing;
                expect(keyOf('voice-orb'), visible);
                expect(keyOf('mobile-dock'), visible);
              }
              expect(find.textContaining('暂时无法显示'), findsNothing);
              expect(t.takeException(), isNull, reason: '$kind at $size');
            }
          }
        },
        mobile: mobile,
        scale: scale,
      );
    }
  }
}
