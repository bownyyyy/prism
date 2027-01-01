import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/local_store.dart' show containsPrivateData;
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/voice/xfyun_iat.dart';
import 'package:prism_client/domain/models/dynamic_ext.dart' show SkillInfo;
import 'package:prism_client/domain/models/prism_object.dart';

/// One authenticated client per pairing. Loopback HTTP is only available by
/// explicit opt-in to the isolated local integration harness.
final class ApiClient implements SyncTransport {
  ApiClient(String url, {String? token, bool allowLoopback = false})
    : origin = validateOrigin(url, allowLoopback: allowLoopback),
      _token = token;
  final Uri origin;
  final String? _token;
  late final HttpClient _client = _newConnection();
  static const _timeout = Duration(seconds: 30);

  HttpClient _newConnection() {
    final client = HttpClient()..connectionTimeout = PrismConstants.connectionTimeout;
    // A local test vault must stay on loopback even on machines with a
    // system HTTP proxy. Production HTTPS respects the normal proxy policy.
    if (const {'127.0.0.1', '::1', 'localhost'}.contains(origin.host)) {
      client.findProxy = (_) => 'DIRECT';
    }
    return client;
  }

  static Uri validateOrigin(String url, {bool allowLoopback = false}) {
    final u = Uri.parse(url.trim());
    if (u.host.isEmpty ||
        u.userInfo.isNotEmpty ||
        u.hasQuery ||
        u.hasFragment ||
        u.path != '' && u.path != '/' ||
        u.scheme != 'https' &&
            !(allowLoopback &&
                u.scheme == 'http' &&
                const {'127.0.0.1', '::1', 'localhost'}.contains(u.host))) {
      throw const FormatException('请填写服务器的 HTTPS 地址');
    }
    return Uri.parse(u.origin);
  }

  Future<HttpClientResponse> _post(HttpClient client, String path, Json body) async {
    if (path != 'pair' && (_token == null || _token.isEmpty)) throw const ApiException(403);
    if ((path == 'sync' || path == 'compute') && containsPrivateData(body)) {
      throw StateError('仅本机资料和未发送草稿不能同步');
    }
    final encoded = utf8.encode(jsonEncode(body));
    if (encoded.length > 32 * 1024 * 1024) throw const ApiException(413);
    final request = await client.postUrl(origin.resolve('/api/$path')).timeout(_timeout);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set('Cache-Control', 'no-store');
    if (path != 'pair') request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
    if (path == 'events') request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    request.contentLength = encoded.length;
    request.add(encoded);
    final response = await request.close().timeout(
      _timeout,
      onTimeout: () {
        request.abort();
        throw TimeoutException('Prism request timed out');
      },
    );
    if (response.statusCode != 200) {
      // Never include an untrusted response's text or headers in an error.
      await response.listen(null).cancel();
      throw ApiException(response.statusCode);
    }
    return response;
  }

  Future<Object?> _json(String path, [Json body = const {}]) async {
    final response = await _post(_client, path, body);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(_timeout)) {
      if (bytes.length + chunk.length > 64 * 1024 * 1024) {
        throw const FormatException('Oversized response');
      }
      bytes.add(chunk);
    }
    return jsonDecode(utf8.decode(bytes.takeBytes()));
  }

  // Voice uses a separate short-lived connection so cancelling a stalled
  // request cannot abort a concurrent sync or live feed.
  Future<({Json body, DateTime? date})> _voice(String path, {required bool status}) async {
    final token = _token;
    if (token == null || !RegExp(r'^[A-Za-z0-9_-]{1,512}$').hasMatch(token)) {
      throw const ApiException(403);
    }
    final client = _newConnection();
    Future<({Json body, DateTime? date})> read() async {
      final request = await client.openUrl(
        status ? 'GET' : 'POST',
        origin.resolve('/api/voice/$path'),
      );
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (!status) {
        request.headers.contentType = ContentType.json;
        request.contentLength = 2;
        request.write('{}');
      }
      final response = await request.close();
      if (response.statusCode != 200) throw ApiException(response.statusCode);
      if (response.headers.contentType?.mimeType != 'application/json') {
        throw const FormatException('听写响应无效');
      }
      final date = response.headers.date;
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 4096) throw const FormatException('听写响应过长');
        bytes.add(chunk);
      }
      try {
        return (body: jsonDecode(utf8.decode(bytes.takeBytes())) as Json, date: date);
      } catch (_) {
        throw const FormatException('听写响应无效');
      }
    }

    try {
      return await read().timeout(const Duration(seconds: 5));
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> voiceStatus() async {
    final (:body, date: _) = await _voice('status', status: true);
    if (body.length != 2 || body['provider'] != 'xfyun_iat_v2' || body['configured'] is! bool) {
      throw const FormatException('听写状态无效');
    }
    return body['configured'] as bool;
  }

  Future<XfyunTicket> voiceTicket() async {
    final (:body, :date) = await _voice('xfyun/ticket', status: false);
    return XfyunTicket.fromServer(body, serverNow: date);
  }

  Future<Pairing> pair(String code, String name, {String? device}) async => Pairing.fromJson(
    await _json('pair', {'code': code.trim(), 'name': name, 'device': ?device}) as Json,
  );

  @override
  Future<SyncPage> sync(SyncRequest request) async =>
      SyncPage.fromJson(await _json('sync', request.toJson()) as Json);

  Future<MediaResult> media(String id, int v) async =>
      MediaResult(await _json('media', {'id': wireId(id), 'v': wireInt(v, minimum: 1)}) as Json);

  Future<RecallResult> recall(String query) async {
    if (query.length > 1200 || query.trim().isEmpty) throw ArgumentError('请缩短检索内容');
    return RecallResult.fromJson(await _json('recall', {'query': query.trim()}) as Json);
  }

  Future<Object?> compute(String id, int version, Object? args) async =>
      (await _json('compute', {'id': wireId(id), 'version': version, 'args': args})
          as Json)['value'];

  Future<List<SkillInfo>> builtinSkills() async {
    final response = await _json('skills');
    if (response is! Json || response['items'] is! List<Object?>) {
      throw const FormatException('Invalid skill catalog');
    }
    final seen = <String>{};
    final items = <SkillInfo>[];
    for (final item in response.list<Object?>('items')) {
      if (item is! Json) throw const FormatException('Invalid built-in skill');
      final id = wireId(item['id']);
      if (!id.startsWith('prism:skill:') || !seen.add(id)) {
        throw const FormatException('Invalid built-in skill');
      }
      String requiredText(String key) {
        final value = item[key];
        if (value is! String || value.trim().isEmpty) {
          throw const FormatException('Missing skill text');
        }
        return value;
      }

      items.add((
        id: id,
        version: wireInt(item['version'], minimum: 1),
        title: requiredText('title'),
        whenToUse: requiredText('whenToUse'),
        text: requiredText('text'),
        status: 'active',
        writable: false,
        blocked: false,
        restorable: false,
      ));
    }
    return items;
  }

  Future<Invite> invite() async {
    final value = await _json('invite') as Json;
    return (
      code: value['code']! as String,
      expires: DateTime.fromMillisecondsSinceEpoch(wireInt(value['expires']), isUtc: true),
    );
  }

  Future<List<Device>> devices() async {
    final result = await _json('devices') as List<Object?>;
    return [
      for (final d in result.cast<Json>())
        (
          id: wireId(d['id']),
          name: d['name']! as String,
          revoked: d['revoked']! as bool,
          created: d.string('created'),
        ),
    ];
  }

  Future<bool> revoke(String id) async =>
      (await _json('revoke', {'id': wireId(id)}) as Json)['revoked'] == true;

  FeedConnection events() => _HttpFeed(this);
  void close() => _client.close(force: true);
}

final class _HttpFeed implements FeedConnection {
  _HttpFeed(this._api);
  final ApiClient _api;
  late final HttpClient _socket = _api._newConnection();
  bool _closed = false;

  @override
  Stream<FeedEvent> get events async* {
    try {
      final response = await _api._post(_socket, 'events', const {});
      if (response.headers.contentType?.mimeType != 'application/x-ndjson') {
        throw const FormatException('Invalid event stream');
      }
      final lines = boundedLines(response.timeout(const Duration(seconds: 45)));
      await for (final line in lines) {
        if (_closed) break;
        if (line.trim().isEmpty) continue;
        final event = FeedEvent.parse(jsonDecode(line) as Json);
        if (event != null) yield event;
      }
    } finally {
      close();
    }
  }

  @override
  void close() {
    _closed = true;
    _socket.close(force: true);
  }
}

/// Split before decoding to bound memory even when no newline ever arrives.
/// Escaped JSON can take six bytes per ASCII character. An unterminated last
/// line is not a complete event and must not be published.
Stream<String> boundedLines(
  Stream<List<int>> source, {
  int maxBytes = 3 * 1024 * 1024 + 4096,
}) async* {
  final line = BytesBuilder(copy: false);
  await for (final chunk in source) {
    var start = 0;
    while (start < chunk.length) {
      final lf = chunk.indexOf(10, start);
      final end = lf < 0 ? chunk.length : lf;
      if (line.length + end - start > maxBytes) throw const FormatException('Oversized event');
      line.add(chunk.sublist(start, end));
      if (lf < 0) break;
      yield utf8.decode(line.takeBytes());
      start = lf + 1;
    }
  }
}
