import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:prism_client/data/network/api_client.dart';
import 'package:prism_client/data/network/live_feed.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:test/test.dart';

import '../helpers/objects.dart';

final class _Socket implements FeedConnection {
  final controller = StreamController<FeedEvent>();
  @override
  Stream<FeedEvent> get events => controller.stream;
  bool get closed => controller.isClosed;
  @override
  void close() {
    unawaited(controller.close());
  }
}

final class _Scenario {
  _Scenario(this.clock) {
    feed = LiveFeed(
      connect: () {
        final stream = _Socket();
        sockets.add(stream);
        return stream;
      },
      sync: () async {
        syncs++;
        await blocker?.future;
      },
      work: (id) => id == 'work' ? current : null,
      emit: emissions.add,
    );
    feed.setForeground(true);
    clock.flushMicrotasks();
  }

  final FakeAsync clock;
  final sockets = <_Socket>[];
  final emissions = <Preview>[];
  late final LiveFeed feed;
  WorkObject current = work();
  int syncs = 0;
  Completer<void>? blocker;
  static WorkObject work({int v = 1, String status = 'running', String run = 'r'}) =>
      object('work', 'work', {'status': status, 'conversationId': 'prism:main', 'runId': run}, v: v)
          as WorkObject;
  void token(int seq, String text, {String run = 'r', String chat = 'prism:main'}) {
    sockets.last.controller.add(
      Delta(workId: 'work', conversationId: chat, runId: run, seq: seq, text: text),
    );
    clock.flushMicrotasks();
  }

  void elapse(int ms) => clock.elapse(Duration(milliseconds: ms));
  void finish() {
    feed.close();
    clock.flushMicrotasks();
    expect(clock.nonPeriodicTimerCount, 0);
    expect(clock.periodicTimerCount, 0);
    expect(sockets.every((s) => s.closed), isTrue);
  }
}

void main() {
  test('a completed chat clears its preview without dropping another running chat', () {
    fakeAsync((clock) {
      final socket = _Socket();
      final values = <Preview>[];
      final work = {
        'work': _Scenario.work(run: 'A'),
        'b':
            object('work', 'b', {'conversationId': 'other', 'status': 'running', 'runId': 'B'})
                as WorkObject,
      };
      final feed = LiveFeed(
        connect: () => socket,
        sync: () async {},
        work: (id) => work[id],
        emit: values.add,
      );
      feed.setForeground(true);
      socket.controller.add(
        const Delta(
          workId: 'work',
          conversationId: 'prism:main',
          runId: 'A',
          seq: 1,
          text: 'first',
        ),
      );
      socket.controller.add(
        const Delta(workId: 'b', conversationId: 'other', runId: 'B', seq: 1, text: 'second'),
      );
      clock.elapse(LiveFeed.frame);
      expect(values.map((e) => e.text), ['first', 'second']);
      work['work'] = _Scenario.work(run: 'A', v: 2, status: 'completed');
      feed.invalidate();
      expect(feed.connected, isTrue);
      expect(feed.bufferedBytes, 6);
      expect(values.last.runId, 'A');
      expect(values.last.text, isEmpty);
      socket.controller.add(
        const Delta(workId: 'b', conversationId: 'other', runId: 'B', seq: 2, text: '!'),
      );
      clock.elapse(LiveFeed.frame);
      expect(values.last.text, 'second!');
      feed.close();
      clock.flushMicrotasks();
    });
  });
  test('UTF-8 NDJSON split at every byte, CRLF, heartbeat and bounded unterminated tail', () async {
    final bytes = utf8.encode('\n{"text":"🫖中文"}\r\nunfinished');
    expect(await boundedLines(Stream.fromIterable(bytes.map((byte) => [byte]))).toList(), [
      '',
      '{"text":"🫖中文"}\r',
    ]);
    await expectLater(
      boundedLines(Stream.value(utf8.encode('🌕🌕')), maxBytes: 7).toList(),
      throwsFormatException,
    );
  });

  test('a changed barrier precedes seq 1, one emission per 33 ms and no database writer', () {
    fakeAsync((clock) {
      final s = _Scenario(clock);
      s.blocker = Completer<void>();
      s.sockets.last.controller.add(const Changed());
      s.token(1, '第一');
      s.token(2, '🌕');
      s.elapse(50);
      expect(s.syncs, 1);
      expect(s.emissions, isEmpty);
      s.blocker!.complete();
      clock.flushMicrotasks();
      s.elapse(32);
      expect(s.emissions, isEmpty);
      s.elapse(1);
      expect(s.emissions.single.text, '第一🌕');
      s.token(3, '第二');
      s.elapse(33);
      expect(s.emissions.last.text, '第一🌕第二');
      s.finish();
    });
    final source = File('lib/data/network/live_feed.dart').readAsStringSync();
    expect(source, isNot(contains('data/db/')));
    expect(source, isNot(contains('sqlite3')));
  });

  for (final badSeq in [1, 3]) {
    test(
      'strict seq gap or duplicate $badSeq clears immediately, disconnects and refuses fragments',
      () {
        fakeAsync((clock) {
          final s = _Scenario(clock);
          s.token(1, '临时');
          s.elapse(33);
          s.token(badSeq, '残片');
          expect(s.feed.bufferedBytes, 0);
          expect(s.emissions.last.text, isEmpty);
          expect(s.sockets.single.closed, isTrue);
          s.elapse(500);
          s.token(1, '同一旧运行');
          s.elapse(33);
          expect(s.emissions, hasLength(2));
          s.finish();
        });
      },
    );
  }
  test('512 KiB cap counts UTF-8 bytes, not UTF-16 units, and invalidates a pending frame', () {
    fakeAsync((clock) {
      final s = _Scenario(clock);
      s.token(1, '🪷' * (LiveFeed.maxBytes ~/ 4));
      expect(s.feed.bufferedBytes, LiveFeed.maxBytes);
      s.token(2, 'x');
      s.elapse(40);
      expect(s.feed.bufferedBytes, 0);
      expect(s.emissions.where((e) => e.text.isNotEmpty), isEmpty);
      expect(s.sockets.single.closed, isTrue);
      s.finish();
    });
  });

  test(
    'unknown or non-running work cannot display, stale versions disappear before first frame',
    () {
      fakeAsync((clock) {
        final s = _Scenario(clock);
        s.current = _Scenario.work(status: 'waiting');
        s.token(1, '等待');
        s.current = _Scenario.work();
        s.token(1, 'stale', run: 'elsewhere');
        s.token(1, 'wrong chat', chat: 'other');
        expect(s.feed.bufferedBytes, 0);
        s.token(1, '正确');
        s.current = _Scenario.work(v: 2);
        s.elapse(33);
        expect(s.feed.bufferedBytes, 0);
        expect(s.emissions.where((e) => e.text.isNotEmpty), isEmpty);
        s.finish();
      });
    },
  );

  test(
    'background, pause, cancel and pairing changes close the socket and discard immediately',
    () {
      for (final reason in ['background', 'pause', 'cancel', 'pair']) {
        fakeAsync((clock) {
          final s = _Scenario(clock);
          s.token(1, 'temporary');
          s.elapse(33);
          switch (reason) {
            case 'background':
              s.feed.setForeground(false);
            case 'pair':
              s.feed.close();
            default:
              s.feed.invalidate(stopping: 'work');
          }
          expect(s.emissions.last.text, isEmpty);
          expect(s.feed.bufferedBytes, 0);
          expect(s.sockets.last.closed, isTrue);
          if (reason == 'background') {
            s.elapse(60000);
            expect(s.sockets, hasLength(1));
            s.feed.setForeground(true);
            expect(s.sockets, hasLength(2));
          }
          s.finish();
        });
      }
    },
  );

  test('failed foreground reconnects back off 500/1000/2000 ms and stop on 403', () {
    fakeAsync((clock) {
      final s = _Scenario(clock);
      for (final ms in [500, 1000, 2000]) {
        final count = s.sockets.length;
        s.sockets.last.close();
        clock.flushMicrotasks();
        s.elapse(ms - 1);
        expect(s.sockets, hasLength(count));
        s.elapse(1);
        expect(s.sockets, hasLength(count + 1));
      }
      s.sockets.last.controller.addError(const ApiException(403));
      clock.flushMicrotasks();
      s.elapse(60000);
      expect(s.sockets, hasLength(4));
      s.finish();
    });
  });

  test('late changed completion cannot clear or emit across foreground generations', () {
    fakeAsync((clock) {
      final s = _Scenario(clock);
      s.blocker = Completer<void>();
      s.sockets.single.controller.add(const Changed());
      s.token(1, '旧');
      s.feed.setForeground(false);
      s.feed.setForeground(true);
      s.current = _Scenario.work(run: 'new');
      s.token(1, '新', run: 'new');
      s.blocker!.complete();
      s.elapse(33);
      expect(s.emissions.single.text, '新');
      expect(s.feed.connected, isTrue);
      s.finish();
    });
  });
}
