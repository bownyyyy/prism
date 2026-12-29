import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:prism_client/platform/voice_bridge.dart';

part 'iat_stream.dart';

const _host = 'iat-api.xfyun.cn';
const _endpoint = 'wss://iat-api.xfyun.cn/v2/iat';
const _business = <String, Object>{
  'language': 'zh_cn',
  'domain': 'iat',
  'accent': 'mandarin',
  'dwa': 'wpgs',
  'ptt': 1,
  'vad_eos': 2500,
};

final _app = RegExp(r'^[a-zA-Z0-9_-]{1,128}$');
final _token = RegExp(r'^[A-Za-z0-9_.+~/=-]{1,256}$');
const _lifetime = 60000;

String _signed(String auth, String date) =>
    '$_endpoint?authorization=${Uri.encodeComponent(auth)}&date=${Uri.encodeComponent(date)}&host=$_host';

/// Used in the data isolate. Never return saved keys to a view or a logger.
final class XfyunCredentials {
  XfyunCredentials(this._appId, this._key, this._secret) {
    if (!_app.hasMatch(_appId) || !_token.hasMatch(_key) || !_token.hasMatch(_secret)) {
      throw const FormatException('听写配置格式不正确');
    }
  }
  final String _appId, _key, _secret;

  String signUrl(DateTime at) {
    final date = HttpDate.format(at.toUtc());
    final origin = 'host: $_host\ndate: $date\nGET /v2/iat HTTP/1.1';
    final digest = Hmac(sha256, utf8.encode(_secret)).convert(utf8.encode(origin));
    final auth =
        'api_key="$_key", algorithm="hmac-sha256", headers="host date request-line", signature="${base64Encode(digest.bytes)}"';
    return _signed(base64Encode(utf8.encode(auth)), date);
  }

  XfyunTicket issue([DateTime? now]) {
    final at = now ?? DateTime.now();
    return XfyunTicket._(signUrl(at), _appId, at.millisecondsSinceEpoch ~/ 1000 * 1000);
  }
}

/// An opaque, short-lived capability. Its private URL also contains a
/// reversible API key. Only this library can read it, even for local signing.
final class XfyunTicket {
  const XfyunTicket._(this._url, this._appId, this._issued);
  final String _url, _appId;
  final int _issued;

  bool validAt(DateTime time) {
    final ms = time.millisecondsSinceEpoch;
    return _issued <= ms && ms < _issued + _lifetime;
  }

  static final _header = RegExp(
    r'^api_key="[A-Za-z0-9_.+~/=-]{1,256}", algorithm="hmac-sha256", headers="host date request-line", signature="[A-Za-z0-9+/]{43}="$',
  );

  factory XfyunTicket.fromServer(Map<String, dynamic> data, {DateTime? now}) {
    // Check the exact wire format. Do not propagate parsing exceptions whose
    // source, message or URI could include the bearer capability.
    try {
      final url = data['url'] as String;
      final appId = data['appId'] as String;
      final at = data['issuedAt'] as int;
      final business = data['business'] as Map<String, dynamic>;
      final ticket = XfyunTicket._(url, appId, at);
      if (data.length != 5 ||
          !_app.hasMatch(appId) ||
          at % 1000 != 0 ||
          data['expiresAt'] is! int ||
          data['expiresAt'] != at + _lifetime ||
          !ticket.validAt(now ?? DateTime.now()) ||
          url.length > 2048 ||
          business.length != _business.length ||
          !_business.entries.every((e) => business[e.key] == e.value)) {
        throw const FormatException();
      }
      final date = HttpDate.format(DateTime.fromMillisecondsSinceEpoch(at, isUtc: true));
      final auth = Uri.parse(url).queryParameters['authorization']!;
      final raw = base64Decode(auth);
      if (url != _signed(auth, date) ||
          base64Encode(raw) != auth ||
          !_header.hasMatch(ascii.decode(raw))) {
        throw const FormatException();
      }
      return ticket;
    } catch (_) {
      throw const FormatException('听写凭证无效');
    }
  }
}

/// Replay from serial order on duplicate or out-of-order packets. Removing a
/// replaced segment only on arrival would bring it back after a late append.
final class WpgsAssembler {
  final _events = <int, ({int? start, int? end, String words})>{};
  final _visible = <int, String>{};
  int _size = 0, _last = -1;
  String _text = '';
  String get text => _text;

  static bool _serial(Object? n) => n is int && n >= 0 && n <= 0x7fffffff;
  static Never _invalid() => throw const FormatException('听写结果格式错误');
  void _apply(int sn) {
    final event = _events[sn]!;
    if (event.start != null) {
      _visible.removeWhere((k, _) => k >= event.start! && k <= event.end!);
    }
    _visible[sn] = event.words;
  }

  String accept(Map<String, dynamic> result) {
    final sn = result['sn'], ws = result['ws'], pgs = result['pgs'];
    if (result['ls'] == true && (ws == null || sn == null && ws is List && ws.isEmpty)) return text;
    if (sn is! int ||
        !_serial(sn) ||
        ws is! List ||
        (pgs != null && pgs != 'apd' && pgs != 'rpl') ||
        _events.length >= 4096 && !_events.containsKey(sn)) {
      _invalid();
    }
    int? start, end;
    if (pgs == 'rpl') {
      final rg = result['rg'];
      if (rg is! List || rg.length != 2 || !rg.every(_serial)) _invalid();
      start = rg.first as int;
      end = rg.last as int;
      if (start > end) _invalid();
    }
    final words = StringBuffer();
    var size = _size - (_events[sn]?.words.length ?? 0);
    for (final Object? segment in ws) {
      if (segment case {'cw': [{'w': final String word}, ...]}) {
        size += word.length;
        if (size > 262144) _invalid();
        words.write(word);
      } else {
        _invalid();
      }
    }
    _size = size;
    _events[sn] = (start: start, end: end, words: words.toString());
    if (sn > _last) {
      _apply(sn);
      _last = sn;
    } else {
      _visible.clear();
      (_events.keys.toList()..sort()).forEach(_apply);
    }
    return _text = _visible.values.join();
  }
}
