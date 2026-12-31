import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/network/api_client.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/voice/xfyun_iat.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:test/test.dart';

import '../helpers/vault.dart';

void main() {
  test('Voice API requires paired HTTPS; rejects redirects and foreign providers', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final address = 'http://127.0.0.1:${server.port}';
    expect(() => ApiClient(address), throwsFormatException);
    expect(() => ApiClient('https://user@example.invalid'), throwsFormatException);
    final anonymous = ApiClient(address, allowLoopback: true);
    final paired = ApiClient(address, allowLoopback: true, token: 'unit-device');
    addTearDown(anonymous.close);
    addTearDown(paired.close);
    var hits = 0;
    server.listen((req) async {
      hits++;
      expect(req.headers.value('authorization') == 'Bearer unit-device', isTrue);
      expect(req.headers.value('cache-control'), 'no-store');
      if (hits < 3) {
        req.response.statusCode = 307;
        req.response.headers.set('Location', '/forbidden-target');
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write('{"provider":"other","configured":true}');
      }
      await req.response.close();
    });
    await expectLater(
      anonymous.voiceStatus(),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
    );
    for (final get in [true, false]) {
      await expectLater(
        get ? paired.voiceStatus() : paired.voiceTicket(),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 307)),
      );
    }
    expect(hits, 2);
    await expectLater(paired.voiceStatus(), throwsFormatException);
    await expectLater(paired.voiceTicket(), throwsFormatException);
  });

  test(
    'An in-flight pairing blocks even a delayed 503 and network loss cannot use local keys',
    () async {
      final vault = TestVault();
      addTearDown(vault.dispose);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final origin = 'http://127.0.0.1:${server.port}';
      final db = EncryptedDb.open(vault.path, vault.copyKey());
      final dao = ObjectDao(db, Projection.desktop);
      dao.write(() {
        dao.setMeta('server_url', origin);
        dao.setMeta('device_token', 'unit-device');
      });
      db.close();
      final worker = await DataWorker.open(
        path: vault.path,
        key: vault.copyKey(),
        projection: Projection.desktop,
        allowLoopback: true,
      );
      addTearDown(worker.close);
      addTearDown(() => server.close(force: true));
      await worker.send(const SaveLocalVoiceConfig('unit-device', 'unit-key', 'unit-secret'));
      final hold = Completer<HttpRequest>(), pairing = Completer<HttpRequest>();
      server.listen((request) {
        if (request.uri.path == '/api/pair') {
          pairing.complete(request);
        } else {
          hold.complete(request);
        }
      });
      final denied = throwsA(isA<WorkerFailure>().having((e) => e.status, 'status', 403));
      final first = expectLater(worker.send(const RequestVoiceTicket()), denied);
      final waiting = await hold.future;
      final other = expectLater(worker.send(PairDevice(origin, 'invalid', 'new')), denied);
      final candidate = await pairing.future;
      waiting.response.statusCode = 503;
      await waiting.response.close();
      await first;
      candidate.response.statusCode = 403;
      await candidate.response.close();
      await other;
      await server.close(force: true);
      await expectLater(
        worker.send(const RequestVoiceTicket()),
        throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', FailureCode.network)),
      );
    },
  );

  test(
    'Server ticket tolerates bounded HTTP Date drift and separates clock skew from bad tickets',
    () async {
      final vault = TestVault();
      addTearDown(vault.dispose);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final origin = 'http://127.0.0.1:${server.port}';
      final db = EncryptedDb.open(vault.path, vault.copyKey());
      final dao = ObjectDao(db, Projection.desktop);
      dao.write(() {
        dao.setMeta('server_url', origin);
        dao.setMeta('device_token', 'unit-device');
      });
      db.close();
      final worker = await DataWorker.open(
        path: vault.path,
        key: vault.copyKey(),
        projection: Projection.desktop,
        allowLoopback: true,
      );
      addTearDown(worker.close);
      addTearDown(() => server.close(force: true));

      final creds = XfyunCredentials('fixture-app', 'fixture-key', 'fixture-secret');
      var mode = 'behind';
      server.listen((request) async {
        final now = DateTime.now().toUtc();
        final serverTime = switch (mode) {
          // Server clock 2 min ahead of client (client lags behind server NTP).
          'behind' => now.add(const Duration(seconds: 120)),
          // Server clock 2 min behind client (client runs ahead of server NTP).
          'ahead' => now.subtract(const Duration(seconds: 120)),
          // Excessive 10-minute drift outside Xfyun's +/-5 min window.
          'extreme' => now.add(const Duration(minutes: 10)),
          // Server returns an already-expired ticket with current Date header.
          _ => now,
        };
        final issued = (mode == 'expired'
            ? serverTime.subtract(const Duration(seconds: 60))
            : serverTime);
        final issuedMs = issued.millisecondsSinceEpoch ~/ 1000 * 1000;
        final issuedAt = DateTime.fromMillisecondsSinceEpoch(issuedMs, isUtc: true);
        request.response.headers.contentType = ContentType.json;
        request.response.headers.date = serverTime;
        request.response.write(
          jsonEncode({
            'url': creds.signUrl(issuedAt),
            'appId': 'fixture-app',
            'issuedAt': issuedMs,
            'expiresAt': issuedMs + 60000,
            'business': {
              'language': 'zh_cn',
              'domain': 'iat',
              'accent': 'mandarin',
              'dwa': 'wpgs',
              'ptt': 1,
              'vad_eos': 2500,
            },
          }),
        );
        await request.response.close();
      });

      for (final next in ['behind', 'ahead']) {
        mode = next;
        final ticket = await worker.send(const RequestVoiceTicket());
        expect(ticket.validAt(DateTime.now()), isTrue);
      }

      mode = 'extreme';
      await expectLater(
        worker.send(const RequestVoiceTicket()),
        throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', FailureCode.clockSkew)),
      );

      mode = 'expired';
      await expectLater(
        worker.send(const RequestVoiceTicket()),
        throwsA(isA<WorkerFailure>().having((e) => e.code, 'code', FailureCode.invalid)),
      );
    },
  );
}
