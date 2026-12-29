import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/data/migration/legacy_vault_importer.dart';
import 'package:sqlite3/sqlite3.dart';

final class LegacyAndroidImporter extends LegacyVaultImporter {
  const LegacyAndroidImporter(super.keys);
  static const alias = 'prism.generation.local.v1';
  static const chunk = 512 * 1024;
  static String pathIn(String noBackupFilesDir) => p.join(noBackupFilesDir, 'prism.sqlite');

  @override
  Stream<LegacyEntry> read(Database snapshot) async* {
    final raw = await keys.unwrapLegacyKey();
    final key = SecretKeyData(raw, overwriteWhenDestroyed: true);
    try {
      if (raw.length != 32) throw const FormatException('Invalid legacy vault key');
      final aes = DartAesGcm.with256bits();
      final statement = snapshot.prepare('SELECT scope,k,i,payload FROM kv ORDER BY scope,k,i');
      try {
        final rows = statement.selectCursor();
        final buffer = BytesBuilder(copy: false);
        String? scope, k;
        var index = 0;
        LegacyEntry finish() {
          final box = SecretBox.fromConcatenation(
            buffer.takeBytes(),
            nonceLength: 12,
            macLength: 16,
          );
          final clear = aes.decryptSync(box, secretKeyData: key, aad: utf8.encode('$scope/$k'));
          return decodeLegacy(
            scope!,
            clear is Uint8List ? clear : Uint8List.fromList(clear),
            (id) => base64Encode(sha256.convert(utf8.encode('$scope/$id')).bytes) == k,
          );
        }

        while (rows.moveNext()) {
          final row = rows.current;
          if (scope != row['scope'] || k != row['k']) {
            if (k != null) yield finish();
            scope = row['scope']! as String;
            k = row['k']! as String;
            index = 0;
          }
          final part = row['payload']! as Uint8List;
          if (index != row['i'] ||
              buffer.length != index * chunk ||
              part.isEmpty ||
              part.length > chunk) {
            throw const FormatException('Missing or malformed vault chunk');
          }
          buffer.add(part);
          index++;
        }
        if (k != null) yield finish();
      } finally {
        statement.close();
      }
    } finally {
      key.destroy();
      raw.fillRange(0, raw.length, 0);
    }
  }
}
