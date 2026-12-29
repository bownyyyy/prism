import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

Uint8List testKey() {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
}

final class TestVault {
  TestVault()
    : folder = Directory(p.join('build', 'phase1', 'fixtures'))..createSync(recursive: true) {
    folder = folder.createTempSync('isolated-');
  }
  Directory folder;
  final key = testKey();
  String get path => p.absolute(folder.path, 'prism_v2.sqlite');
  Uint8List copyKey() => Uint8List.fromList(key);
  void dispose() {
    key.fillRange(0, key.length, 0);
    folder.deleteSync(recursive: true);
  }
}
