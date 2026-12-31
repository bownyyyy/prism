import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:prism_client/data/voice/xfyun_iat.dart';
import 'package:prism_client/platform/voice_bridge.dart';
import 'package:test/test.dart';

final _dummy = XfyunCredentials('fixture-app', 'fixture-key', 'fixture-secret');
final _time = DateTime.utc(2026, 12, 28, 12, 30);

Map<String, dynamic> _part(int sn, String text, [List<int>? replace]) => {
  'sn': sn,
  'pgs': replace == null ? 'apd' : 'rpl',
  'rg': ?replace,
  'ws': [
    {
      'cw': [
        {'w': text},
        {'w': 'unused'},
      ],
    },
  ],
};

class _Audio implements AudioCapture {
  final _input = StreamController<PcmFrame>.broadcast(sync: true);
  int started = 0, stopped = 0;
  AudioFailure? error;
  @override
  Stream<PcmFrame> get frames => _input.stream;
  @override
  Future<void> start() async {
    started++;
    if (error != null) throw error!;
  }

  @override
  Future<void> stop() async {
    stopped++;
  }

  void sample([int length = 1280]) => _input.add((pcm: Uint8List(length), decibels: -18));
  Future<void> dispose() => _input.close();
}

class _Wire {
  final mic = _Audio();
  final events = <VoiceUpdate>[];
  final statuses = <int>[];
  final ready = Completer<void>(), done = Completer<void>();
  final first = Completer<void>(), second = Completer<void>(), end = Completer<void>();
  late final HttpServer server;
  WebSocket? remote;
  int connects = 0;
  late final XfyunIatClient client;

  Future<void> run({
    int? handshakeError,
    bool failOnce = false,
    bool timeout = false,
    Duration? limit,
    Duration? drain,
    Duration? idle,
    Future<XfyunTicket> Function()? ticket,
  }) async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      client.cancel();
      await mic.dispose();
      await remote?.close();
      await server.close(force: true);
    });
    server.listen((req) async {
      remote = await WebSocketTransformer.upgrade(req);
      remote!.listen((Object? data) {
        final frame = jsonDecode(data! as String) as Map<String, dynamic>;
        final packet = frame['data'] as Map<String, dynamic>;
        final status = packet['status'] as int;
        statuses.add(status);
        expect(packet['format'], 'audio/L16;rate=16000');
        expect(packet['encoding'], 'raw');
        expect(base64Decode(packet['audio'] as String).length, status == 2 ? 0 : 1280);
        if (status == 0) {
          expect(frame['common'] == null, false);
          expect((frame['common'] as Map)['app_id'] == 'fixture-app', isTrue);
          expect(frame['business'], {
            'language': 'zh_cn',
            'domain': 'iat',
            'accent': 'mandarin',
            'dwa': 'wpgs',
            'ptt': 1,
            'vad_eos': 2500,
          });
          first.complete();
        } else {
          expect(frame.keys, ['data']);
          if (status == 1 && !second.isCompleted) second.complete();
          if (status == 2) end.complete();
        }
      });
    });
    client = XfyunIatClient(
      audio: mic,
      ticket: ticket ?? () async => _dummy.issue(),
      connectForTest: () async {
        connects++;
        if (handshakeError != null) throw WebSocketException('redacted', handshakeError);
        if (timeout) return Completer<WebSocket>().future;
        if (failOnce && connects == 1) throw const SocketException('redacted');
        return WebSocket.connect('ws://127.0.0.1:${server.port}/test');
      },
      handshakeTimeout: timeout ? const Duration(milliseconds: 25) : const Duration(seconds: 3),
      segmentLimit: limit ?? const Duration(seconds: 55),
      drainTimeout: drain ?? const Duration(milliseconds: 2500),
      receiveIdle: idle ?? const Duration(seconds: 10),
    );
    client.updates.listen((e) {
      events.add(e);
      if (e.phase == VoicePhase.listening && !ready.isCompleted) ready.complete();
    }, onDone: done.complete);
  }

  Future<void> startAudio() async {
    await ready.future.timeout(const Duration(seconds: 3));
    mic.sample();
    await first.future;
  }

  void respond(Map<String, dynamic>? part, {int status = 1, int code = 0}) {
    remote!.add(
      jsonEncode({
        'code': code,
        'data': {'status': status, 'result': ?part},
      }),
    );
  }

  Future<void> waitFor(String next) async {
    for (var i = 0; i < 150; i++) {
      if (events.last.text == next) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('Missing incremental update');
  }
}

// Exercise the default dart:io upgrade, including its redirect policy.
// The replacement transport checks the requested origin in memory, strips
// the entire query and only ever opens a socket to this test's loopback port.
final class _LocalUpgrade implements HttpClient {
  _LocalUpgrade(this.inner, this.local);
  final HttpClient inner;
  final Uri local;
  int requests = 0;
  bool valid = true;
  @override
  set connectionTimeout(Duration? value) => inner.connectionTimeout = value;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    requests++;
    valid =
        valid &&
        method == 'GET' &&
        url.scheme == 'https' &&
        url.port == 443 &&
        url.host == 'iat-api.xfyun.cn' &&
        url.path == '/v2/iat' &&
        url.queryParameters.containsKey('authorization');
    return inner.openUrl('GET', local);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('upgrade only');
}

void main() {
  for (final redirect in [false, true]) {
    test('Production socket validates the provider and disallows redirect = $redirect', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final mic = _Audio();
      final target = Uri(scheme: 'http', host: '127.0.0.1', port: server.port, path: '/upgrade');
      final route = _LocalUpgrade(HttpClient()..findProxy = (_) => 'DIRECT', target);
      final statuses = <int>[];
      var received = 0;
      server.listen((req) async {
        received++;
        expect(req.uri.hasQuery, isFalse);
        if (redirect) {
          req.response.statusCode = 307;
          req.response.headers.set('location', '/never');
          await req.response.close();
        } else {
          final peer = await WebSocketTransformer.upgrade(req);
          try {
            await for (final Object? data in peer) {
              final body = jsonDecode(data! as String) as Map<String, dynamic>;
              statuses.add((body['data'] as Map)['status'] as int);
              peer.add(
                jsonEncode({
                  'code': 0,
                  'data': {'status': 2, 'result': _part(1, 'finish')},
                }),
              );
            }
          } finally {
            await peer.close();
          }
        }
      });
      final client = XfyunIatClient(audio: mic, ticket: () async => _dummy.issue());
      try {
        final last = await HttpOverrides.runZoned(() async {
          var sent = false;
          return client.updates
              .map((event) {
                if (event.phase == VoicePhase.listening && !sent) {
                  sent = true;
                  mic.sample();
                }
                return event;
              })
              .last
              .timeout(const Duration(seconds: 4));
        }, createHttpClient: (_) => route);
        expect(route.valid, isTrue);
        expect(route.requests, 1);
        expect(received, 1);
        expect(mic.stopped, 1);
        if (redirect) {
          expect(last.issue, VoiceIssue.networkLost);
          expect(statuses, isEmpty);
        } else {
          expect(last.issue, isNull);
          expect(last.text == 'finish', isTrue);
          expect(statuses, [0]);
        }
      } finally {
        client.cancel();
        await mic.dispose();
        await server.close(force: true);
        route.close(force: true);
      }
    });
  }

  test('Signing matches Node byte for byte without printing a signed URL', () {
    final url = _dummy.signUrl(_time);
    expect(
      sha256.convert(utf8.encode(url)).toString(),
      'eb23621a3673e16d274a2e5326688deac5ace86efa3c8620068ef50462ce8840',
    );
    final ms = _time.millisecondsSinceEpoch;
    final ticket = <String, dynamic>{
      'url': url,
      'appId': 'fixture-app',
      'issuedAt': ms,
      'expiresAt': ms + 60000,
      'business': {
        'language': 'zh_cn',
        'domain': 'iat',
        'accent': 'mandarin',
        'dwa': 'wpgs',
        'ptt': 1,
        'vad_eos': 2500,
      },
    };
    final result = XfyunTicket.fromServer(ticket, now: _time);
    expect(result.validAt(_time.add(const Duration(milliseconds: 59999))), isTrue);
    expect(result.validAt(_time.add(const Duration(milliseconds: 60000))), isFalse);
    expect(result.toString().contains('fixture'), isFalse);
    for (final bad in [
      {'url': url.replaceFirst('wss:', 'ws:')},
      {'url': url.replaceFirst('iat-api.xfyun.cn', 'other.invalid')},
      {'url': url.replaceFirst('/v2/iat', '/v2/bad')},
      {'url': '$url&extra=1'},
      {'url': '$url#data'},
      {'appId': 'invalid "'},
      {'issuedAt': ms + 1},
      {'expiresAt': ms + 1},
      {'business': <String, dynamic>{}},
      {'extra': 0},
    ]) {
      expect(
        () => XfyunTicket.fromServer({
          ...ticket,
          ...bad,
        }, now: _time.add(const Duration(minutes: 10))),
        throwsA(allOf(isA<FormatException>(), isNot(isA<VoiceClockSkewException>()))),
      );
    }
    // Without an HTTP Date anchor, tolerate bounded client-behind-server lag
    // (up to 30 s) without extending the 60 s ticket lifetime, and still reject
    // excessive lag or expired tickets.
    for (final offset in [-546, -30000]) {
      final at = _time.add(Duration(milliseconds: offset));
      final skewed = XfyunTicket.fromServer(ticket, now: at);
      expect(skewed.validAt(at), isTrue);
      expect(skewed.validAt(at.add(const Duration(milliseconds: 59999))), isTrue);
      expect(skewed.validAt(at.add(const Duration(milliseconds: 60000))), isFalse);
    }
    for (final offset in [-30001, 60000]) {
      expect(
        () => XfyunTicket.fromServer(ticket, now: _time.add(Duration(milliseconds: offset))),
        throwsA(isA<VoiceClockSkewException>()),
      );
    }
    // With an authenticated HTTPS Date anchor, tolerate +/-5 min device drift
    // while strictly enforcing server-side remaining lifetime and replay bounds.
    final serverNow = _time.add(const Duration(seconds: 10));
    for (final drift in [-300000, -120000, -546, 120000, 300000]) {
      final localNow = serverNow.add(Duration(milliseconds: drift));
      final anchored = XfyunTicket.fromServer(ticket, now: localNow, serverNow: serverNow);
      expect(anchored.validAt(localNow), isTrue);
      expect(anchored.validAt(localNow.subtract(const Duration(seconds: 2))), isTrue);
      expect(anchored.validAt(localNow.add(const Duration(milliseconds: 49999))), isTrue);
      expect(anchored.validAt(localNow.add(const Duration(milliseconds: 50000))), isFalse);
    }
    final laggedHeader = XfyunTicket.fromServer(
      ticket,
      now: _time.subtract(const Duration(milliseconds: 546)),
      serverNow: _time.subtract(const Duration(seconds: 1)),
    );
    expect(laggedHeader.validAt(_time.subtract(const Duration(milliseconds: 546))), isTrue);
    expect(laggedHeader.validAt(_time.add(const Duration(milliseconds: 59454))), isFalse);
    for (final drift in [-300001, 300001]) {
      expect(
        () => XfyunTicket.fromServer(
          ticket,
          now: _time.add(Duration(milliseconds: drift)),
          serverNow: _time,
        ),
        throwsA(isA<VoiceClockSkewException>()),
      );
    }
    for (final badServerNow in [-2001, 60000]) {
      expect(
        () => XfyunTicket.fromServer(
          ticket,
          now: _time,
          serverNow: _time.add(Duration(milliseconds: badServerNow)),
        ),
        throwsA(allOf(isA<FormatException>(), isNot(isA<VoiceClockSkewException>()))),
      );
    }
    for (final bad in ['', 'abc\n', 'abc"', 'a b', 'x' * 257]) {
      expect(() => XfyunCredentials('unit', bad, 'unit'), throwsFormatException);
      expect(() => XfyunCredentials(bad, 'unit', 'unit'), throwsFormatException);
    }
  });

  test('WPGS replays late replacements and duplicate serials without resurrecting words', () {
    final parts = [
      _part(1, 'A'),
      _part(2, 'b'),
      _part(3, 'c'),
      _part(4, 'D', [2, 3]),
      _part(5, 'E', [4, 4]),
      _part(10, '!'),
    ];
    void visit(List<int> order, Set<int> left) {
      if (left.isNotEmpty) {
        for (final i in left) {
          visit([...order, i], {...left}..remove(i));
        }
        return;
      }
      final a = WpgsAssembler();
      for (final i in order) {
        a.accept(parts[i]);
        a.accept(parts[i]);
      }
      expect(a.text == 'AE!', isTrue);
      expect(a.accept(_part(1, '换')) == '换E!', isTrue);
      expect(a.accept({'ls': true}) == '换E!', isTrue);
    }

    visit([], {0, 1, 2, 3, 4, 5});
  });

  test('Malformed and excessive results are atomic', () {
    final a = WpgsAssembler()..accept(_part(1, 'keep'));
    for (final bad in [
      _part(-1, 'x'),
      _part(2, 'x', [4, 3]),
      _part(2, 'x' * 262145),
      {
        'sn': 1,
        'ws': [<String, dynamic>{}],
      },
    ]) {
      expect(() => a.accept(bad), throwsFormatException);
      expect(a.text == 'keep', isTrue);
    }
    for (var i = 2; i <= 4096; i++) {
      a.accept(_part(i, ''));
    }
    expect(() => a.accept(_part(4097, 'x')), throwsFormatException);
    expect(a.text == 'keep', isTrue);
  });

  test('Loopback 0/1/2, live corrections, RMS smoothing and final drain', () async {
    final wire = _Wire();
    await wire.run(failOnce: true);
    await wire.startAudio();
    expect(wire.connects, 2);
    wire.respond(_part(1, 'a'));
    await wire.waitFor('a');
    final db = wire.events.firstWhere((e) => e.decibels != null).decibels;
    expect(db, inExclusiveRange(-75, -18));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    wire.mic.sample();
    await wire.second.future;
    wire.respond(_part(2, 'b', [1, 1]));
    await wire.waitFor('b');
    wire.client.finish();
    wire.client.finish();
    expect(wire.mic.stopped, 1);
    await wire.end.future;
    expect(wire.events.last.phase, VoicePhase.draining);
    wire.respond(_part(3, '!'), status: 2);
    await wire.done.future;
    expect(wire.statuses, [0, 1, 2]);
    expect(wire.events.last.text == 'b!', isTrue);
    expect(wire.events.last.issue, isNull);
    expect(wire.mic.stopped, 1);
  });

  for (final code in [403, 429]) {
    test('Handshake $code never reconnects', () async {
      final wire = _Wire();
      await wire.run(handshakeError: code);
      await wire.done.future;
      expect(wire.events.last.issue, VoiceIssue.fromCode(code));
      expect(wire.connects, 1);
      expect(wire.mic.stopped, 1);
    });
  }

  for (final code in [10105, 11200, 11201, 0]) {
    test('Provider $code or network loss keeps prior text and releases capture', () async {
      final wire = _Wire();
      await wire.run();
      await wire.startAudio();
      wire.respond(_part(1, 'a'));
      await wire.waitFor('a');
      if (code == 0) {
        await wire.remote!.close();
      } else {
        wire.respond(null, code: code);
      }
      await wire.done.future;
      expect(wire.events.last.issue, VoiceIssue.fromCode(code));
      expect(wire.events.last.text == 'a', isTrue);
      expect(wire.connects, 1);
      expect(wire.mic.stopped, 1);
    });
  }
  test(
    'Segment cap drains once, ls commits the final replacement and explains how to resume',
    () async {
      final wire = _Wire();
      await wire.run(limit: const Duration(milliseconds: 90));
      await wire.startAudio();
      await wire.end.future;
      wire.respond({..._part(1, 'a'), 'ls': true});
      await wire.done.future;
      expect(wire.events.last.issue, VoiceIssue.segmentLimitReached);
      expect(wire.events.last.text == 'a', isTrue);
      expect(wire.statuses, [0, 2]);
      expect(wire.mic.stopped, 1);
    },
  );
  test('Drain timeout and idle input close bounded sessions', () async {
    for (final stop in [true, false]) {
      final wire = _Wire();
      await wire.run(
        drain: const Duration(milliseconds: 75),
        idle: const Duration(milliseconds: 300),
      );
      await wire.startAudio();
      wire.respond(_part(1, 'a'));
      await wire.waitFor('a');
      if (stop) wire.client.finish();
      await wire.done.future;
      expect(wire.events.last.issue, VoiceIssue.networkLost);
      expect(wire.events.last.text == 'a', isTrue);
      expect(wire.mic.stopped, 1);
    }
  });
  test('Offline ticket, microphone denial and malformed PCM never stream', () async {
    final offline = _Wire();
    await offline.run(ticket: () async => throw VoiceIssue.offline);
    await offline.done.future;
    expect(offline.mic.started, 0);
    expect(offline.events.last.issue, VoiceIssue.offline);
    final denied = _Wire();
    denied.mic.error = AudioFailure.permission;
    await denied.run();
    await denied.done.future;
    expect(denied.connects, 0);
    expect(denied.mic.stopped, 1);
    expect(denied.events.last.issue, VoiceIssue.micPermissionDenied);
    final malformed = _Wire();
    await malformed.run();
    await malformed.ready.future;
    malformed.mic.sample(1278);
    await malformed.done.future;
    expect(malformed.statuses, isEmpty);
    expect(malformed.events.last.issue, VoiceIssue.micUnavailable);
  });
  test('Handshake timeout retries once then releases microphone', () async {
    final wire = _Wire();
    await wire.run(timeout: true);
    await wire.done.future;
    expect(wire.connects, 2);
    expect(wire.mic.stopped, 1);
    expect(wire.events.last.issue, VoiceIssue.offline);
  });
  test('Cancelled ticket completion cannot start capture', () async {
    final pending = Completer<XfyunTicket>();
    final wire = _Wire();
    await wire.run(ticket: () => pending.future);
    wire.client.cancel();
    pending.complete(_dummy.issue());
    await wire.done.future;
    expect(wire.mic.started, 0);
    expect(wire.connects, 0);
  });
}
