import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:prism_client/domain/models/prism_object.dart';
import 'package:test/test.dart';

final class LoopbackCore {
  LoopbackCore(this.process)
    : lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ) {
    unawaited(
      process.stderr.transform(utf8.decoder).forEach((line) {
        if (!line.contains('ExperimentalWarning') && !line.contains('trace-warnings')) {
          stderr.write(line);
        }
      }),
    );
  }
  final Process process;
  final StreamIterator<String> lines;
  late final String origin, code;
  static Future<LoopbackCore> start(bool chat) async {
    final core = LoopbackCore(
      await Process.start(
        'node',
        ['--no-warnings', 'test/integration/core_fixture.mjs', if (chat) '--chat'],
        environment: {
          'SystemRoot': Platform.environment['SystemRoot'] ?? '',
          'PATH': Platform.environment['PATH'] ?? '',
        },
        includeParentEnvironment: false,
      ),
    );
    addTearDown(core.close);
    final data = await core.next();
    core.origin = data['origin']! as String;
    core.code = data['code']! as String;
    expect(Uri.parse(core.origin).host, '127.0.0.1');
    return core;
  }

  Future<Json> next() async {
    if (!await lines.moveNext().timeout(const Duration(seconds: 12))) {
      throw StateError('Ephemeral prism-core terminated');
    }
    return jsonDecode(lines.current) as Json;
  }

  Future<Json> request(String name) {
    process.stdin.writeln(name);
    return next();
  }

  Future<List<Json>> trace() async {
    final data = await request('trace');
    expect(data['leaked'], isFalse);
    final log = data.list<Json>('trace');
    for (final row in log) {
      final isVoiceStatus = row['url'] == '/api/voice/status';
      expect(row['method'], isVoiceStatus ? 'GET' : 'POST');
      expect(row['auth'], row['url'] != '/api/pair');
      if (!isVoiceStatus) expect(row['json'], isTrue);
      if (row['url'] == '/api/events') expect(row['encoding'], 'identity');
      if (row['projection'] != null) {
        expect(row['projection'], 'heads-v1');
        expect(row['activity'], 'work-recent-v1');
      } else {
        expect(row.containsKey('activity'), isFalse);
      }
    }
    return log;
  }

  Future<void> close() async {
    try {
      process.stdin.writeln('close');
      await process.stdin.close();
      expect(await process.exitCode.timeout(const Duration(seconds: 8)), 0);
    } finally {
      process.kill();
      await lines.cancel();
    }
  }
}
