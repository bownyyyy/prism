import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/data/update/update_manifest.dart';

class UpdateFailure implements Exception {
  const UpdateFailure(this.message);
  final String message;
}

final class IntegrityFailure extends UpdateFailure {
  const IntegrityFailure() : super('更新包校验失败，文件已删除。请重新下载。');
}

final class DownloadCancelled implements Exception {}

String updateError(Object error) => switch (error) {
  UpdateFailure(:final message) => message,
  TimeoutException() => '连接超时，请稍后重试。',
  TlsException() => '无法建立安全连接，请检查时间和网络。',
  SocketException() => '无法连接更新服务器，请检查网络或镜像地址。',
  FormatException() => '更新清单无效或来源不受信任。',
  FileSystemException() => '无法保存更新，请检查存储空间和权限。',
  _ => '更新暂时不可用，请稍后重试。',
};

final class DownloadProgress {
  const DownloadProgress(this.receivedBytes, this.totalBytes, this.bytesPerSecond);
  final int receivedBytes, totalBytes;
  final double bytesPerSecond;
  double get fraction => receivedBytes / totalBytes;
}

/// Exactly one outstanding network operation per transfer. A cancel interrupts
/// DNS, connection setup and stalled reads, leaving the verified length check
/// for the next attempt. Local writes finish before the file is closed.
final class DownloadCancellation {
  bool _cancelled = false;
  void Function()? _interrupt;

  void cancel() {
    _cancelled = true;
    _interrupt?.call();
  }

  void check() {
    if (_cancelled) throw DownloadCancelled();
  }

  Future<T> _wait<T>(Future<T> task) {
    final result = Completer<T>();
    void fail(Object error, [StackTrace? stack]) {
      if (!result.isCompleted) result.completeError(error, stack);
    }

    _interrupt = () => fail(DownloadCancelled());
    if (_cancelled) _interrupt!();
    unawaited(
      task.then<void>((value) {
        if (!result.isCompleted) result.complete(value);
      }, onError: fail),
    );
    return result.future.whenComplete(() => _interrupt = null);
  }
}

final class UpdateResponse {
  const UpdateResponse(this.status, this.body, {this.headers = const {}});
  final int status;
  final Stream<List<int>> body;
  final Map<String, String> headers;
}

abstract interface class UpdateTransport {
  Future<UpdateResponse> get(Uri uri, Map<String, String> headers);
  void close();
}

final class _HttpTransport implements UpdateTransport {
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..autoUncompress = false;

  @override
  Future<UpdateResponse> get(Uri uri, Map<String, String> headers) async {
    final request = await _client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    headers.forEach(request.headers.set);
    final response = await request.close();
    final fields = <String, String>{};
    for (final key in ['location', 'etag', 'content-length', 'content-range']) {
      final value = response.headers.value(key);
      if (value != null) fields[key] = value;
    }
    return UpdateResponse(response.statusCode, response, headers: fields);
  }

  @override
  void close() => _client.close(force: true);
}

final class _HashResult implements Sink<Digest> {
  String? digest;
  @override
  void add(Digest data) => digest = data.toString();
  @override
  void close() {}
}

typedef ManifestResponse = ({ReleaseManifest manifest, String raw, String? etag});

final class UpdateService {
  UpdateService({UpdateTransport Function()? transport})
    : _transport = transport ?? _HttpTransport.new;
  final UpdateTransport Function() _transport;
  static const timeout = Duration(seconds: 10);
  static const maxManifestBytes = 512 * 1024;

  Future<UpdateResponse> _get(
    UpdateTransport client,
    ReleaseOrigin origin,
    Uri url,
    Map<String, String> headers,
  ) async {
    var uri = origin.requestUri(url);
    for (var i = 0; i < 6; i++) {
      final response = await client.get(uri, headers);
      if (!const {301, 302, 303, 307, 308}.contains(response.status)) return response;
      final location = response.headers['location'];
      await response.body.listen(null).cancel();
      if (location == null) throw const FormatException('Missing redirect');
      uri = origin.validate(uri.resolve(location).toString());
    }
    throw const FormatException('Too many redirects');
  }

  Future<ManifestResponse> check(ReleaseOrigin origin, {String? etag, String? cached}) async {
    final client = _transport();
    Future<ManifestResponse> read() async {
      final response = await _get(client, origin, ReleaseOrigin.latest, {
        if (cached != null && etag != null) HttpHeaders.ifNoneMatchHeader: etag,
      });
      if (response.status == 304 && cached != null) {
        return (manifest: ReleaseManifest.parse(cached, origin: origin), raw: cached, etag: etag);
      }
      if (response.status == 404) throw const UpdateFailure('暂未发布更新清单，请稍后再试。');
      if (response.status != 200) throw const UpdateFailure('更新服务器暂时不可用。');
      final bytes = <int>[];
      await for (final chunk in response.body) {
        if (bytes.length + chunk.length > maxManifestBytes) {
          throw const FormatException('Oversized manifest');
        }
        bytes.addAll(chunk);
      }
      final raw = utf8.decode(bytes);
      return (
        manifest: ReleaseManifest.parse(raw, origin: origin),
        raw: raw,
        etag: response.headers['etag'],
      );
    }

    try {
      return await read().timeout(timeout);
    } finally {
      client.close();
    }
  }

  Future<File> download(
    ReleaseAsset asset,
    Directory updates,
    ReleaseOrigin origin, {
    required DownloadCancellation cancel,
    required void Function(DownloadProgress) onProgress,
  }) async {
    cancel.check();
    final staging = Directory(p.join(updates.path, 'staging'));
    final target = File(p.join(staging.path, asset.filename));
    final part = File('${target.path}.part');
    for (final path in [updates.path, staging.path, target.path, part.path]) {
      if (await FileSystemEntity.isLink(path)) throw const FormatException('Unsafe staging');
    }
    await staging.create(recursive: true);
    final client = _transport();
    try {
      if (await target.exists()) await target.delete();
      var offset = await part.exists() ? await part.length() : 0;
      if (offset > asset.size) throw const IntegrityFailure();
      UpdateResponse? response;
      if (offset != asset.size) {
        cancel.check();
        response = await cancel._wait<UpdateResponse>(
          _get(client, origin, asset.url, {
            if (offset > 0) HttpHeaders.rangeHeader: 'bytes=$offset-',
          }).timeout(timeout),
        );
        if (response.status == 200) {
          offset = 0;
        } else if (response.status == 206) {
          final range = 'bytes $offset-${asset.size - 1}/${asset.size}';
          if (offset == 0 || response.headers['content-range'] != range) {
            throw const IntegrityFailure();
          }
        } else if (response.status == 416) {
          throw const IntegrityFailure();
        } else {
          throw const UpdateFailure('无法下载更新包，请稍后重试。');
        }
        final length = response.headers['content-length'];
        if (length != null && int.tryParse(length) != asset.size - offset) {
          throw const IntegrityFailure();
        }
      }

      final result = _HashResult();
      final hash = sha256.startChunkedConversion(result);
      if (offset > 0) {
        await for (final chunk in part.openRead(0, offset)) {
          cancel.check();
          hash.add(chunk);
        }
      }
      var received = offset;
      onProgress(DownloadProgress(received, asset.size, 0));
      if (response != null) {
        final file = await part.open(mode: offset > 0 ? FileMode.append : FileMode.write);
        final chunks = StreamIterator(response.body.timeout(timeout));
        final watch = Stopwatch()..start();
        try {
          while (await cancel._wait(chunks.moveNext())) {
            final chunk = chunks.current;
            received += chunk.length;
            if (received > asset.size) throw const IntegrityFailure();
            hash.add(chunk);
            await file.writeFrom(chunk);
            final speed = (received - offset) * 1000000 / (watch.elapsedMicroseconds + 1);
            onProgress(DownloadProgress(received, asset.size, speed));
            cancel.check();
          }
          await file.flush();
        } finally {
          unawaited(chunks.cancel());
          await file.close();
        }
      }
      cancel.check();
      hash.close();
      if (received != asset.size ||
          result.digest != asset.sha256 ||
          await part.length() != asset.size) {
        throw const IntegrityFailure();
      }
      cancel.check();
      return await part.rename(target.path);
    } on IntegrityFailure {
      if (await part.exists()) await part.delete();
      rethrow;
    } finally {
      client.close();
    }
  }
}
