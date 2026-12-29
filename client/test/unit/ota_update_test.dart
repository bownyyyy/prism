import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prism_client/data/update/update_manifest.dart';
import 'package:prism_client/data/update/update_service.dart';
import 'package:prism_client/data/update/update_state.dart';
import 'package:test/test.dart';

import 'ota_fixture.dart';

void main() {
  final origin = ReleaseOrigin();
  final release = ReleaseManifest.parse(jsonEncode(releaseData()));

  test('BuildVersion matches the single pubspec source and build formula', () {
    final spec = File('pubspec.yaml').readAsStringSync();
    final value = RegExp(r'^version: (\S+)', multiLine: true).firstMatch(spec)![1];
    expect(value, '${BuildVersion.version}+${BuildVersion.build}');
    final parts = BuildVersion.version.split('.').map(int.parse).toList();
    expect(BuildVersion.build, parts[0] * 10000 + parts[1] * 100 + parts[2]);
  });

  test('strict schema, metadata, digest, package and Windows paths', () {
    expect(release.build, BuildVersion.build + 1);
    expect(release.delta!.targetFiles.keys, ['data/app.so']);
    expect(release.apk.signerSha256, signer);
    void bad(List<String> path, Object? value) {
      final data = releaseData();
      var object = data;
      for (final key in path.take(path.length - 1)) {
        object = object[key] as JsonMap;
      }
      object[path.last] = value;
      expect(() => ReleaseManifest.parse(jsonEncode(data)), throwsFormatException, reason: '$path');
    }

    bad(['schema'], 2);
    bad(['channel'], 'nightly');
    bad(['version'], 'next');
    bad(['publishedAt'], 'yesterday');
    bad(['publishedAt'], '2026-02-30T12:00:00Z');
    bad(['version'], '2.1.0-beta.1');
    bad(['build'], '20001');
    bad(['releaseUrl'], 'http://github.com');
    bad(['windows', 'installer', 'size'], 0);
    bad(['windows', 'installer', 'size'], 512 * 1024 * 1024 + 1);
    bad(['windows', 'portable', 'url'], 'https://github.com.attacker.example/a');
    bad(['windows', 'installer', 'sha256'], 'A' * 64);
    bad(['windows', 'delta', 'fromBuild'], release.build);
    for (final name in [
      '../client.exe',
      'C:/x',
      '/root',
      r'data\app',
      'x:ads',
      '.rollback/old',
      'vault.dpapi',
      'prism_v2.sqlite-wal',
      'NUL',
      'data/file.',
      'data//name',
    ]) {
      bad(['windows', 'delta', 'targetFiles'], {name: signer});
    }
    bad(['windows', 'delta', 'targetFiles'], {'data/A': signer, 'data/a': signer});
    bad(['android', 'apk', 'applicationId'], 'other');
    bad(['android', 'apk', 'signerSha256'], 'g' * 64);
    bad(['android', 'apk', 'sha256'], '0' * 63);
    expect(() => ReleaseManifest.parse('[]'), throwsFormatException);
    expect(() => ReleaseManifest.parse('{'), throwsFormatException);
  });

  test('rejects equal builds and downgrades before selection or handoff', () {
    for (final current in [release.build, release.build + 1]) {
      expect(
        () => ReleaseManifest.parse(jsonEncode(releaseData()), currentBuild: current),
        throwsFormatException,
      );
      expect(
        () => release.select(UpdatePlatform.android, currentBuild: current),
        throwsFormatException,
      );
    }
  });

  test('chooses only exact-base writable deltas and full fallback', () {
    const current = BuildVersion.build;
    ReleaseAsset choose({int build = current, bool writable = true, bool fallback = false}) =>
        release.select(
          UpdatePlatform.windows,
          currentBuild: build,
          writable: writable,
          fallback: fallback,
        );
    expect(choose(), release.delta);
    expect(choose(writable: false), release.installer);
    expect(choose(build: current - 1), release.installer);
    expect(choose(fallback: true), release.installer);
    expect(release.select(UpdatePlatform.android, currentBuild: current), release.apk);
  });

  test('allowlists exact TLS origins and applies a mirror prefix only to GitHub', () {
    for (final url in [
      'http://github.com',
      'https://github.com.evil.example',
      'https://evil.example',
      'https://github.com:9443',
      'https://user@github.com',
      'https://@github.com',
      'ftp://github.com',
      '/relative',
    ]) {
      expect(() => origin.validate(url), throwsFormatException);
    }
    for (final url in [
      'http://mirror.example',
      'https://user@mirror.example/',
      'https://',
      'https://mirror.example/?token=1',
      'https://mirror.example/#x',
      'https://mirror.example/a/../b',
      'https://mirror.example/%2e%2e/b',
    ]) {
      expect(() => ReleaseOrigin(url), throwsFormatException);
    }
    final mirror = ReleaseOrigin('https://mirror.example:8443/releases');
    expect(
      mirror.requestUri(ReleaseOrigin.latest).toString(),
      'https://mirror.example:8443/releases/bownyyyy/prism/releases/latest/download/release-manifest.json',
    );
    expect(() => mirror.validate('https://mirror.example/x'), throwsFormatException);
    for (final host in ['objects.githubusercontent.com', 'release-assets.githubusercontent.com']) {
      expect(mirror.requestUri(Uri.https(host, '/file')).host, host);
    }
    final raw = jsonEncode(releaseData()).replaceAll('github.com', 'mirror.example:8443');
    expect(() => ReleaseManifest.parse(raw), throwsFormatException);
    expect(ReleaseManifest.parse(raw, origin: mirror).apk.url.host, 'mirror.example');
  });

  test('ETag accepts 304 only with revalidated cache and redirects stay restricted', () async {
    var step = 0;
    final client = TestTransport((uri, headers) {
      if (step++ == 0) {
        expect(uri, ReleaseOrigin.latest);
        return manifestReply();
      }
      expect(headers['if-none-match'], '"prism1"');
      return const UpdateResponse(304, Stream.empty());
    });
    final service = UpdateService(transport: () => client);
    final first = await service.check(origin);
    final cached = await service.check(origin, etag: first.etag, cached: first.raw);
    expect(cached.manifest.build, first.manifest.build);
    expect(client.closed, isTrue);
    for (final url in ['http://github.com', 'https://untrusted.example']) {
      var visits = 0;
      final reject = UpdateService(
        transport: () => TestTransport((_, _) {
          visits++;
          return UpdateResponse(302, const Stream.empty(), headers: {'location': url});
        }),
      );
      await expectLater(reject.check(origin), throwsFormatException);
      expect(visits, 1);
    }
  });

  test('offline, TLS, timeout, 404 and malformed responses have calm localized errors', () async {
    for (final error in [
      const SocketException('dns'),
      const HandshakeException(),
      TimeoutException('timeout'),
      const FormatException(),
    ]) {
      expect(updateError(error), matches(RegExp('[一-龥]')));
    }
    final service = UpdateService(
      transport: () => TestTransport((_, _) => const UpdateResponse(404, Stream.empty())),
    );
    await expectLater(
      service.check(origin),
      throwsA(isA<UpdateFailure>().having((e) => e.message, 'localized', contains('暂未发布'))),
    );
  });

  group('private staging', () {
    late Directory dir;
    late File partial;
    final asset = release.installer;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('prism-update-');
      partial = File(p.join(dir.path, 'staging', '${asset.filename}.part'));
      await partial.parent.create();
    });
    tearDown(() async => dir.delete(recursive: true));

    Future<File> fetch(
      TestTransport client, {
      DownloadCancellation? cancel,
      void Function(DownloadProgress)? progress,
    }) => UpdateService(transport: () => client).download(
      asset,
      dir,
      origin,
      cancel: cancel ?? DownloadCancellation(),
      onProgress: progress ?? (_) {},
    );

    test('persists throttle and dismissal locally, discards cache across mirrors', () async {
      final now = DateTime.utc(2026, 12, 28);
      final prefs = UpdatePreferences()
        ..setMirror('https://mirror.example')
        ..lastCheckedAt = now
        ..dismissedBuild = release.build
        ..etag = 'tag'
        ..cachedManifest = jsonEncode(releaseData());
      await prefs.save(dir);
      final copy = await UpdatePreferences.read(dir);
      expect(copy.dismissedBuild, release.build);
      expect(copy.etag, 'tag');
      expect(copy.due(now.add(const Duration(hours: 23, minutes: 59)), online: true), isFalse);
      final tomorrow = now.add(const Duration(hours: 24));
      expect(copy.due(tomorrow, online: true), isTrue);
      expect(copy.due(tomorrow, online: false), isFalse);
      copy.autoCheck = false;
      expect(copy.due(tomorrow, online: true), isFalse);
      copy.setMirror('');
      expect(copy.cachedManifest, isNull);
      expect(copy.etag, isNull);
      await copy.save(dir);
      expect((await UpdatePreferences.read(dir)).autoCheck, isFalse);
    });

    for (final resume in [true, false]) {
      test('validates the entire digest on ${resume ? '206 resume' : '200 restart'}', () async {
        await partial.writeAsBytes(resume ? [1, 2] : [9, 9]);
        final progress = <DownloadProgress>[];
        final client = TestTransport((_, headers) {
          expect(headers['range'], 'bytes=2-');
          return resume
              ? UpdateResponse(
                  206,
                  Stream.fromIterable([
                    [3],
                    [4, 5, 6],
                  ]),
                  headers: {'content-range': 'bytes 2-5/6', 'content-length': '4'},
                )
              : UpdateResponse(200, Stream.value(packageBytes));
        });
        final file = await fetch(client, progress: progress.add);
        expect(await file.readAsBytes(), packageBytes);
        expect(await partial.exists(), isFalse);
        expect(progress.first.receivedBytes, resume ? 2 : 0);
        expect(progress.last.fraction, 1);
        expect(progress.last.bytesPerSecond, isPositive);
      });
    }

    test('deletes short, oversized, tampered or incorrectly ranged partials', () async {
      for (final response in [
        UpdateResponse(200, Stream.value([1])),
        UpdateResponse(200, Stream.value([...packageBytes, 7])),
        UpdateResponse(200, Stream.value([0, 2, 3, 4, 5, 6])),
        UpdateResponse(206, Stream.value(packageBytes), headers: {'content-range': 'bytes 0-5/6'}),
        UpdateResponse(200, Stream.value(packageBytes), headers: {'content-length': '8'}),
      ]) {
        await partial.writeAsBytes([1, 2]);
        await expectLater(
          fetch(TestTransport((_, _) => response)),
          throwsA(isA<IntegrityFailure>()),
        );
        expect(await partial.exists(), isFalse);
        expect(await partial.parent.list().isEmpty, isTrue);
      }
    });

    test('cancels a stalled stream immediately and retains only resumable bytes', () async {
      final cancel = DownloadCancellation();
      final started = Completer<void>();
      final body = StreamController<List<int>>()..add([1, 2]);
      final client = TestTransport((_, _) => UpdateResponse(200, body.stream));
      final result = fetch(
        client,
        cancel: cancel,
        progress: (value) {
          if (value.receivedBytes == 2) started.complete();
        },
      );
      await started.future;
      cancel.cancel();
      await expectLater(
        result.timeout(const Duration(seconds: 1)),
        throwsA(isA<DownloadCancelled>()),
      );
      await body.close();
      expect(client.closed, isTrue);
      expect(await partial.readAsBytes(), [1, 2]);
    });
  });
}
