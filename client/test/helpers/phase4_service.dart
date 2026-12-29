import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';

import 'phase2_app.dart';
import 'vault.dart';

class CollectionService {
  Process? _process;
  late StreamIterator<String> _lines;
  late Future<String> _errors;
  late String origin;
  TestVault? _second;
  DataWorker? _peer;
  DataWorker get peer => _peer!;
  Future<Json> message([String? command]) async {
    if (command != null) _process!.stdin.writeln(command);
    if (!await _lines.moveNext().timeout(const Duration(seconds: 20))) {
      throw StateError('Core terminated');
    }
    return jsonDecode(_lines.current) as Json;
  }

  Future<void> open(PhaseApp a, {bool plugin = false, bool other = true}) async {
    final process = _process = await Process.start(
      'node',
      ['--no-warnings', 'test/integration/phase4_service.mjs', if (plugin) '--plugin'],
      includeParentEnvironment: false,
      environment: {
        'SystemRoot': Platform.environment['SystemRoot'] ?? '',
        'PATH': Platform.environment['PATH'] ?? '',
      },
    );
    _lines = StreamIterator(process.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    _errors = process.stderr.transform(utf8.decoder).join();
    final hello = await message();
    origin = hello.string('origin')!;
    expect(Uri.parse(origin).host, '127.0.0.1');
    await a.worker.send(const SetForeground(false));
    await a.worker.send(PairDevice(origin, hello.string('code')!, '03 QA'));
    if (other) {
      final vault = _second = TestVault();
      final invite = await a.worker.send(const CreateInvite());
      final device = _peer = await DataWorker.open(
        path: vault.path,
        key: vault.copyKey(),
        allowLoopback: true,
        projection: a.projection == Projection.desktop ? Projection.android : Projection.desktop,
      );
      await device.send(PairDevice(origin, invite.code, '03 paired'));
    }
  }

  Future<void> close() async {
    final process = _process;
    if (process == null) return;
    try {
      await _peer?.close();
      _second?.dispose();
      process.stdin.writeln('close');
      await process.stdin.close();
      final code = await process.exitCode.timeout(const Duration(seconds: 15));
      expect(code, 0, reason: await _errors);
    } finally {
      await _lines.cancel();
      process.kill();
      _process = null;
    }
  }
}
