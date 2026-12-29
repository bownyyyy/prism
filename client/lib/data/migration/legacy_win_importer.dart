import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/data/migration/legacy_vault_importer.dart';
import 'package:sqlite3/sqlite3.dart';

final class LegacyWinImporter extends LegacyVaultImporter {
  const LegacyWinImporter(super.keys);
  static String pathIn(String localAppData) =>
      p.join(localAppData, 'Prism', 'generation-1', 'prism.sqlite');

  @override
  Stream<LegacyEntry> read(Database snapshot) async* {
    final statement = snapshot.prepare('SELECT scope,k,payload FROM kv ORDER BY scope,k');
    try {
      final rows = statement.selectCursor();
      while (rows.moveNext()) {
        final row = rows.current;
        final scope = row['scope']! as int;
        final k = row['k']! as Uint8List;
        if (k.length != 32) throw const FormatException('Invalid DPAPI entropy');
        final clear = await keys.unprotect(row['payload']! as Uint8List, k);
        yield decodeLegacy(
          switch (scope) {
            1 => 'library',
            2 => 'alarms',
            _ => 'win/$scope',
          },
          clear,
          (id) {
            final expected = sha256.convert(utf8.encode('Prism.Generation.1/$scope/$id')).bytes;
            var diff = 0;
            for (var i = 0; i < k.length; i++) {
              diff |= k[i] ^ expected[i];
            }
            return diff == 0;
          },
        );
      }
    } finally {
      statement.close();
    }
  }
}
