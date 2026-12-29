// Run with "flutter test tool/prepare_icons.dart". This uses the production
// vector painter, including both theme colors, to replace the scaffold icons.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_tokens.dart';

void main() {
  testWidgets('export Windows and Android runner icons', (tester) async {
    const key = ValueKey('logo');
    final t = PrismTokens.light();
    await tester.pumpWidget(
      Theme(
        data: t.themeData(),
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: Container(
              width: 256,
              height: 256,
              decoration: BoxDecoration(color: t.pane, borderRadius: BorderRadius.circular(54)),
              alignment: Alignment.center,
              child: const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: PrismLogo(width: 192),
              ),
            ),
          ),
        ),
      ),
    );
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    await tester.runAsync(() async {
      Future<Uint8List> png(int size) async {
        final image = await boundary.toImage(pixelRatio: size / 256);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      }

      for (final (name, size) in const [
        ('mdpi', 48),
        ('hdpi', 72),
        ('xhdpi', 96),
        ('xxhdpi', 144),
        ('xxxhdpi', 192),
      ]) {
        final target = File('android/app/src/main/res/mipmap-$name/ic_launcher.png');
        await target.writeAsBytes(await png(size));
      }
      const sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];
      final header = ByteData(6 + sizes.length * 16)
        ..setUint16(2, 1, Endian.little)
        ..setUint16(4, sizes.length, Endian.little);
      final images = BytesBuilder();
      for (final (index, size) in sizes.indexed) {
        final data = await png(size);
        final start = 6 + index * 16;
        header
          ..setUint8(start, size % 256)
          ..setUint8(start + 1, size % 256)
          ..setUint16(start + 4, 1, Endian.little)
          ..setUint16(start + 6, 32, Endian.little)
          ..setUint32(start + 8, data.length, Endian.little)
          ..setUint32(start + 12, header.lengthInBytes + images.length, Endian.little);
        images.add(data);
      }
      await File(
        'windows/runner/resources/app_icon.ico',
      ).writeAsBytes([...header.buffer.asUint8List(), ...images.takeBytes()]);
    });
  });
}
