import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/migration/legacy_vault_importer.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../helpers/legacy_bridge.dart';
import '../helpers/objects.dart';
import '../helpers/vault.dart';

const _auth = {
  'id': 'legacy-device',
  'token': 'synthetic-credential',
  'vault': 'synthetic-vault',
  'url': 'https://prism.invalid',
};
final _alarm = {
  'id': 'reminder',
  'status': 'scheduled',
  'token': 'alarm-v1',
  'at': DateTime.utc(2099).millisecondsSinceEpoch,
};
final _pending = object('record', 'edit', {
  'text': '待发送的修改',
  'future': {'x': 42},
}, v: 2);
final _command = {
  'id': 'command-1',
  'changes': [
    {
      'id': 'edit',
      'operationId': 'change-1',
      'type': 'record',
      'at': sampleTime,
      'expected': 1,
      'data': _pending.data,
    },
  ],
};
final _privateText = '🌅私密笔记跨分块' * 51000;
final _private = object('record', 'private', {'text': _privateText}, local: true);

List<List<Object?>> _entries(bool win) {
  final scope = win ? 'library' : 'native';
  return [
    [scope, 'auth', _auth],
    [
      scope,
      'device',
      win ? 'original-device' : {'id': 'original-device'},
    ],
    [
      scope,
      'cursor',
      win ? 41 : {'n': 41},
    ],
    [
      scope,
      'counter',
      win ? 5 : {'n': 5},
    ],
    [
      scope,
      'purgeAfter',
      win ? '512.checkpoint' : {'mark': '512.checkpoint'},
    ],
    [
      scope,
      win ? 'rev/edit/1' : 'head/edit',
      object('record', 'edit', {'text': '最早版本'}),
    ],
    if (win) [scope, 'rev/edit/2', _pending],
    [scope, win ? 'rev/private/1' : 'local/private', _private],
    [
      scope,
      win ? 'pending/command-1' : 'pending/00000000000000000005',
      {'command': _command, if (win) 'order': 5 else 'object': _pending},
    ],
    [
      scope,
      win ? 'draft/native:home' : 'draft/chat:prism:main',
      {'text': '主草稿', 'future': true},
    ],
    [
      scope,
      'draft/record:new',
      {'text': '写作草稿'},
    ],
    [
      scope,
      win ? 'draft/work:w:3:reply' : 'draft/work/w/3/reply',
      {'text': '第三版回答'},
    ],
    [
      scope,
      'log/op',
      {'id': 'op', 'at': sampleTime, 'workId': 'w', 'operationId': 'op'},
    ],
    [
      scope,
      'conflict/conflicted',
      {
        'id': 'conflicted',
        'local': object('record', 'conflicted', {'text': '左'}),
        'remote': object('record', 'conflicted', {'text': '右'}),
        'reason': '冲突',
      },
    ],
    [
      scope,
      'purge/erased',
      {'id': 'erased'},
    ],
    ['alarms', 'reminder', _alarm],
    [
      'alarms',
      'expired',
      {..._alarm, 'id': 'expired', 'at': 1},
    ],
  ];
}

Future<void> _windows(String path, FixtureKeys bridge, {bool wrongDigest = false}) async {
  final db = sqlite3.open(path);
  try {
    db.execute(
      'CREATE TABLE kv(scope INTEGER NOT NULL,k BLOB NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(scope,k))',
    );
    for (final row in _entries(true)) {
      final scope = row[0] == 'library' ? 1 : 2;
      final id = row[1]! as String;
      final digest = Uint8List.fromList(
        sha256.convert(utf8.encode('Prism.Generation.1/$scope/$id')).bytes,
      );
      final clear = utf8.encode(
        jsonEncode([wrongDigest && id == 'reminder' ? 'other' : id, jsonEncode(row[2])]),
      );
      final sealed = await bridge.protect(clear, digest);
      db.execute('INSERT INTO kv VALUES(?,?,?)', [scope, digest, sealed]);
    }
  } finally {
    db.close();
  }
}

Future<void> _android(String path, FixtureKeys bridge, String mode) async {
  final process = await Process.start('node', [
    '--no-warnings',
    'test/helpers/android_fixture.mjs',
  ]);
  final wrapping = bridge.androidWrapping = testKey();
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(
    utf8.encode(
      jsonEncode({
        'path': path,
        'entries': _entries(false),
        'mode': mode,
        'wrapping': base64Encode(wrapping),
      }),
    ),
  );
  await process.stdin.close();
  expect(await process.exitCode, 0, reason: await errors);
  final data = jsonDecode(await output) as Json;
  expect(data['largest']! as int, greaterThanOrEqualTo(3));
  bridge.androidSeal = base64Decode(data['sealed']! as String);
}

void main() {
  test(
    'read-only migration sees committed WAL rows and leaves every legacy sidecar unchanged',
    () async {
      final vault = TestVault();
      addTearDown(vault.dispose);
      final bridge = FixtureKeys(vault.key);
      final path = p.absolute(vault.folder.path, 'prism.sqlite');
      final legacy = sqlite3.open(path);
      addTearDown(legacy.close);
      legacy.execute('PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;');
      legacy.execute('CREATE TABLE kv(scope INTEGER,k BLOB,payload BLOB,PRIMARY KEY(scope,k))');
      const id = 'draft/native:home';
      final hash = Uint8List.fromList(
        sha256.convert(utf8.encode('Prism.Generation.1/1/$id')).bytes,
      );
      final payload = await bridge.protect(
        utf8.encode(
          jsonEncode([
            id,
            jsonEncode({'text': 'WAL draft'}),
          ]),
        ),
        hash,
      );
      legacy.execute('INSERT INTO kv VALUES(?,?,?)', [1, hash, payload]);
      Map<String, String> hashes() => {
        for (final suffix in ['', '-wal', '-shm'])
          suffix: sha256.convert(File(path + suffix).readAsBytesSync()).toString(),
      };
      final before = hashes();
      final worker = await DataWorker.openWithBridge(
        directory: vault.folder.absolute.path,
        projection: Projection.desktop,
        bridge: bridge,
        legacy: (kind: LegacyKind.windows, path: path),
      );
      try {
        expect(worker.boot.draft, {'text': 'WAL draft'});
        expect(hashes(), before);
        final changes = worker.changes.first;
        await worker.send(const SaveDraft('record:new', {'text': 'post migration'}));
        expect((await changes).entityIds, {'record:new'});
      } finally {
        await worker.close();
      }
    },
    skip: !Platform.isWindows ? 'CurrentUser DPAPI requires Windows' : false,
  );
  for (final kind in LegacyKind.values) {
    final win = kind == LegacyKind.windows;
    for (final mode in [
      'valid',
      'digest',
      if (!win) ...['tag', 'missing'],
    ]) {
      test(
        '${kind.name} vault | $mode authenticated migration, retry-safe, source unchanged',
        () async {
          final vault = TestVault();
          addTearDown(vault.dispose);
          final bridge = FixtureKeys(vault.key);
          final path = p.absolute(vault.folder.path, 'prism.sqlite');
          if (win) {
            await _windows(path, bridge, wrongDigest: mode == 'digest');
          } else {
            await _android(path, bridge, mode);
          }
          final file = File(path);
          final before = sha256.convert(file.readAsBytesSync());
          final modified = file.lastModifiedSync();
          final projection = win ? Projection.desktop : Projection.android;
          Future<DataWorker> open() => DataWorker.openWithBridge(
            directory: vault.folder.absolute.path,
            projection: projection,
            bridge: bridge,
            legacy: (kind: kind, path: path),
          );
          if (mode == 'valid') {
            final worker = await open();
            try {
              expect(worker.boot.draft, {'text': '主草稿', 'future': true});
              final status = await worker.send(const GetStatus());
              expect(status.migratedAt, isNotNull);
              expect(status.paired, isTrue);
              expect(status.deviceId, 'legacy-device');
              expect(status.cursor, 41);
              expect(status.purgeAfter, '512.checkpoint');
              expect(status.pending, 1);
              final local = (await worker.send(const GetObject('private')))!;
              expect(local.local, isTrue);
              expect(local.text == _privateText, isTrue);
              expect((await worker.send(const GetObject('edit')))!.toJson(), _pending.toJson());
              expect(await worker.send(const GetDraft('work:w:v3:reply')), {'text': '第三版回答'});
              expect(await worker.send(const GetDraft('work:w:v4:reply')), isNull);
              expect(await worker.send(const GetDraft(DraftKeys.composer)), {'text': '写作草稿'});
              expect((await worker.send(const ListActivities())).single.workId, 'w');
              expect((await worker.send(const GetConflicts())).single.remote!.text, '右');
              expect((await worker.send(const GetImportedAlarms())).single.token, 'alarm-v1');
            } finally {
              await worker.close();
            }
            final count = bridge.decryptions;
            bridge.disabled = true;
            final again = await open();
            expect(again.boot.draft!['text'], '主草稿');
            await again.close();
            expect(bridge.decryptions, count);
          } else {
            await expectLater(open(), throwsA(isA<WorkerFailure>()));
          }
          expect(sha256.convert(file.readAsBytesSync()), before);
          expect(file.lastModifiedSync(), modified);
          for (final suffix in ['-wal', '-shm', '-journal']) {
            expect(File(path + suffix).existsSync(), isFalse);
          }
          final db = EncryptedDb.open(vault.path, vault.copyKey());
          try {
            final dao = ObjectDao(db, projection);
            if (mode == 'valid') {
              expect(dao.meta<String>('device_token'), _auth['token']);
              expect(dao.meta<String>('vault'), _auth['vault']);
              expect(dao.command('command-1'), _command);
              expect(dao.dirty('edit'), isTrue);
              expect(dao.purged('erased'), isTrue);
              expect(dao.history('edit'), hasLength(win ? 2 : 0));
            } else {
              for (final table in [
                'objects_head',
                'objects_history',
                'drafts',
                'outbox_commands',
                'conflicts',
                'activities',
                'sync_meta',
                'legacy_alarms',
              ]) {
                expect(dao.sql.select('SELECT 1 FROM $table'), isEmpty, reason: table);
              }
            }
          } finally {
            db.close();
          }
        },
        skip: win && !Platform.isWindows ? 'CurrentUser DPAPI requires Windows' : false,
      );
    }
  }
}
