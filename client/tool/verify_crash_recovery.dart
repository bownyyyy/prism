// Deliberate abrupt exits in isolated child processes. No user database,
// server, OS key store, command-line key or written plaintext fixture.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/db/purge.dart';
import 'package:prism_client/data/worker/data_worker.dart';

Future<Never> _child(String file, bool commit) async {
  final input = BytesBuilder();
  await for (final bytes in stdin) {
    input.add(bytes);
  }
  final db = EncryptedDb.open(file, input.takeBytes());
  final dao = ObjectDao(db, Projection.android);
  dao.initialize();
  final local = LocalStore(dao);
  final data = 'data:image/png;base64,${base64Encode(utf8.encode('SYNTHETIC_OLD_MEDIA' * 1000))}';
  local.save([
    Edit('record', {'text': 'original content', 'photo': data}, id: 'remote'),
  ]);
  local.save(const [
    Edit('record', {'text': 'private writing'}, id: 'local', local: true),
  ]);
  dao.write(() {
    dao.setMeta('cursor', 99);
    dao.setMeta('purge_after', 'old');
    dao.putDraft(DraftKeys.main, {'text': 'continue'});
  });
  dao.write(() {
    Purge(dao).install(['remote']);
    dao.clearRemote();
    dao.setMeta('purge_after', '512.new');
    if (!commit) exit(71); // No rollback, finally or graceful SQLite close.
  });
  exit(72); // Durable first page, no checkpoint or subsequent network poll.
}

void _check(bool ok, String name) {
  if (!ok) throw StateError('Crash recovery check failed: $name');
}

Future<void> main(List<String> args) async {
  if (args.length == 3 && args.first == '--child') {
    await _child(args[1], args[2] == 'commit');
  }
  final root = Directory(p.join('build', 'phase1'))..createSync(recursive: true);
  final random = Random.secure();
  final fixtures = <({Directory dir, String file, Uint8List key, bool commit, int code})>[];
  try {
    // Let both child VMs finish bundling native assets before loading the DLL
    // into this process. On Windows the loaded DLL cannot be replaced.
    for (final commit in [false, true]) {
      final key = Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
      final dir = root.createTempSync('abrupt-exit-');
      final file = p.absolute(dir.path, 'prism_v2.sqlite');
      fixtures.add((dir: dir, file: file, key: key, commit: commit, code: commit ? 72 : 71));
      final child = await Process.start(Platform.resolvedExecutable, [
        'run',
        Platform.script.toFilePath(),
        '--child',
        file,
        commit ? 'commit' : 'rollback',
      ]);
      final output = child.stdout.drain<void>();
      final errors = child.stderr.transform(utf8.decoder).join();
      child.stdin.add(key);
      await child.stdin.close();
      final code = await child.exitCode.timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          child.kill();
          throw StateError('Fixture timeout');
        },
      );
      await output;
      final detail = await errors;
      if (code != (commit ? 72 : 71)) throw StateError('Fixture exit $code $detail');
    }
    for (final (:file, :commit, :key, :dir, :code) in fixtures) {
      final wal = File('$file-wal');
      _check(wal.existsSync() && wal.lengthSync() > 0, 'WAL present');
      final walBytes = wal.lengthSync();
      final reopened = await DataWorker.open(path: file, projection: Projection.android, key: key);
      try {
        final status = await reopened.send(const GetStatus());
        final rec = await reopened.send(const GetObject('remote'));
        final hits = await reopened.send(const FindLocal('original'));
        _check(status.rebuilding == commit, 'projection');
        _check(status.cursor == (commit ? 0 : 99), 'cursor');
        _check(status.purgeAfter == (commit ? '512.new' : 'old'), 'prefix');
        _check(status.pending == (commit ? 0 : 1), 'outbox');
        _check((rec == null) == commit && hits.isEmpty == commit, 'object and FTS');
        _check((await reopened.send(const GetObject('local')))?.local == true, 'private note');
        _check(reopened.boot.draft?['text'] == 'continue', 'main draft');
        if (!commit) {
          final media = await reopened.send(const GetMedia('remote', 1));
          _check(media.photo!.length > 12000, 'pinned media');
        }
        final files = Directory(p.join(dir.path, 'media')).listSync();
        _check(files.isEmpty == commit, 'media links');
        stdout.writeln(
          'exit $code | WAL $walBytes bytes | cursor ${status.cursor} | '
          'checkpoint ${status.purgeAfter} | outbox ${status.pending} | '
          'FTS ${hits.length} | media ${files.length} | draft + local preserved | PASS',
        );
      } finally {
        await reopened.close();
      }
    }
  } finally {
    for (final (:dir, :key, file: _, commit: _, code: _) in fixtures) {
      key.fillRange(0, key.length, 0);
      dir.deleteSync(recursive: true);
    }
  }
}
