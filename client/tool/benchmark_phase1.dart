// Run with "dart run tool/benchmark_phase1.dart" from generation/client.
// The timer includes isolate round trips. No UI, HTTP or personal vault.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';

double _milliseconds(Stopwatch watch) => watch.elapsedMicroseconds / 1000;
double _median(List<double> values) => ([...values]..sort())[values.length ~/ 2];

Future<void> main() async {
  final root = Directory(p.join('build', 'phase1'))..createSync(recursive: true);
  final folder = root.createTempSync('benchmark-');
  final random = Random.secure();
  final key = Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
  Future<DataWorker> open(String folderName) => DataWorker.open(
    path: p.absolute(folder.path, folderName, 'prism_v2.sqlite'),
    key: Uint8List.fromList(key),
    zone: 'UTC',
  );
  Future<void> prepare(String name) async {
    final db = await open(name);
    try {
      await db.send(const SetPreferences({'theme': 'dark', 'accent': 'mono'}));
      await db.send(const SaveDraft(DraftKeys.main, {'text': '未发送的草稿🌙'}));
    } finally {
      await db.close();
    }
  }

  Future<void> boot(String name) async {
    final runs = <double>[], hydrate = <double>[], close = <double>[];
    for (var i = 0; i < 5; i++) {
      final clock = Stopwatch()..start();
      final db = await open(name);
      runs.add(_milliseconds(clock));
      try {
        if (db.boot.draft?['text'] != '未发送的草稿🌙' || db.boot.prefs['accent'] != 'mono') {
          throw StateError('Boot snapshot was not restored');
        }
        await db.send(HydrateToday(DateTime.now()));
        hydrate.add(_milliseconds(clock));
      } finally {
        clock.reset();
        await db.close();
        close.add(_milliseconds(clock));
      }
    }
    stdout.writeln('$name open -> prefs + draft ms $runs, median ${_median(runs)}');
    stdout.writeln('$name open -> hydration ms $hydrate, median ${_median(hydrate)}');
    stdout.writeln('$name close ms $close, median ${_median(close)}');
  }

  try {
    stdout.writeln('${Platform.operatingSystem} | Dart ${Platform.version}');
    await prepare('empty');
    await boot('empty');
    await prepare('large');
    final writer = await open('large');
    final tick = Stopwatch()..start();
    var last = 0, ticks = 0, worst = 0;
    final gaps = <int>[];
    final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
      final now = tick.elapsedMicroseconds, delta = now - last;
      worst = max(worst, delta);
      gaps.add(delta);
      last = now;
      ticks++;
    });
    try {
      for (var batch = 0; batch < 50; batch++) {
        final edits = <Edit>[];
        for (var i = batch * 100; i < (batch + 1) * 100; i++) {
          final text =
              '第 $i 页 🪷 清晨在河岸听见风声。The river path near station $i. '
              '${'沿着堤岸慢慢走过桥洞，记录当时沿路的光和声音。 Listening to the wind. ' * 4}'
              '编号 $i ${i % 50 == 0 ? '街灯🌕被雨淋湿' : '天光正亮'}';
          edits.add(
            Edit('record', {
              'title': '旅途记录 $i',
              'text': text,
              'zone': 'UTC',
              if (i % 50 == 0)
                'photo': 'data:image/png;base64,${base64Encode(utf8.encode('sample-$i-' * 1024))}',
            }, id: 'note-$i'),
          );
        }
        final saved = await writer.send(SaveEdits(edits));
        if (saved.length != 100) throw StateError('Unexpected batch size');
      }
    } finally {
      timer.cancel();
      tick.stop();
      await writer.close();
    }
    if (ticks < 10) throw StateError('Main isolate unresponsive');
    gaps.sort();
    stdout.writeln(
      '5000 notes + 100 media via 50 atomic RPCs in ${_milliseconds(tick)} ms; '
      '5ms timer ticks $ticks, gap p99 ${gaps[(gaps.length * .99).floor()] / 1000} ms, max ${worst / 1000} ms',
    );
    await boot('large');
    final reader = await open('large');
    try {
      final all = <double>[], trigrams = <double>[];
      for (final query in [
        '沿着堤岸',
        'station 4999.',
        '街灯🌕',
        'Listening to the wind',
        '河岸',
        '天光正亮',
      ]) {
        final runs = <double>[];
        for (var i = 0; i < 5; i++) {
          final clock = Stopwatch()..start();
          final hits = await reader.send(FindLocal(query));
          final elapsed = _milliseconds(clock);
          if (hits.isEmpty ||
              (query == 'station 4999.' && hits.single.id != 'note-4999') ||
              hits.any((hit) => !hit.snippet.contains(query))) {
            throw StateError('Incorrect search results');
          }
          runs.add(elapsed);
          all.add(elapsed);
          if (query.runes.length >= 3) trigrams.add(elapsed);
        }
        stdout.writeln('query "$query" ms $runs, median ${_median(runs)}');
      }
      final sorted = [...all]..sort();
      final median = (sorted[14] + sorted[15]) / 2;
      final ftsMedian = _median(trigrams);
      stdout.writeln(
        'FTS5 MATCH median ${ftsMedian.toStringAsFixed(3)} ms (25 trigram queries, limit 32); '
        'gate <= 50 ms: ${ftsMedian <= 50 ? 'PASS' : 'FAIL'}',
      );
      stdout.writeln(
        'median ${median.toStringAsFixed(3)} ms (30 searches, limit 32); '
        'gate <= 50 ms: ${median <= 50 ? 'PASS' : 'FAIL'}',
      );
      if (median > 50 || ftsMedian > 50) throw StateError('FTS5 search budget exceeded');
    } finally {
      await reader.close();
    }
  } finally {
    key.fillRange(0, key.length, 0);
    folder.deleteSync(recursive: true);
  }
}
