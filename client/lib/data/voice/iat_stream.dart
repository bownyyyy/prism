part of 'xfyun_iat.dart';

enum VoiceIssue implements Exception {
  offline('当前离线，讯飞语音需联网；可直接输入文字'),
  notConfigured('尚未配置讯飞听写，可以直接输入文字。'),
  quotaExceeded('今天的听写次数用完了，可以直接输入文字。'),
  authFailed('听写授权未通过，请检查设备配对和讯飞配置。可以直接输入文字。'),
  clockSkew('设备时间与服务器偏差较大，请开启系统自动对时。可以直接输入文字。'),
  micPermissionDenied('没有麦克风权限，可在系统设置中允许录音，或直接输入文字。'),
  micUnavailable('麦克风不可用，请检查设备或占用情况。可以直接输入文字。'),
  networkLost('听写连接中断，已有文字已保留。可继续编辑或重新听写。'),
  interrupted('听写已暂停，已有文字已保留。'),
  segmentLimitReached('单段已达 55 秒并自动收好，点击波形可继续听写');

  const VoiceIssue(this.message);
  final String message;

  static VoiceIssue fromCode(int? code) => switch (code) {
    429 || 11200 || 11201 => quotaExceeded,
    400 || 401 || 403 || 10105 || 10106 || 10107 || 10163 || 10313 => authFailed,
    _ => networkLost,
  };
}

enum VoicePhase { connecting, listening, draining, idle }

final class VoiceUpdate {
  const VoiceUpdate(this.phase, this.text, {this.decibels, this.issue});
  final VoicePhase phase;
  final String text;
  final double? decibels;
  final VoiceIssue? issue;
}

abstract interface class VoiceSession {
  Stream<VoiceUpdate> get updates;
  void finish();
  void cancel();
}

/// dart:io normally follows HTTP redirects even for WebSocket upgrades.
/// Disable them on the original request before it can leave the device.
final class _UpgradeClient implements HttpClient {
  _UpgradeClient(Duration timeout) : _inner = HttpClient()..connectionTimeout = timeout;
  final HttpClient _inner;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    // dart:io converts wss to https with port 0 for an implicit WSS port.
    // Normalize only this SDK sentinel; the signed URL was checked verbatim.
    if (method != 'GET' ||
        url.scheme != 'https' ||
        url.host != _host ||
        (url.port != 0 && url.port != 443) ||
        url.userInfo.isNotEmpty ||
        url.path != '/v2/iat' ||
        url.fragment.isNotEmpty) {
      throw VoiceIssue.authFailed;
    }
    final request = await _inner.openUrl(method, url.replace(port: 443).removeFragment());
    request.followRedirects = false;
    return request;
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('WebSocket upgrade only');
}

/// One user-initiated utterance. No PCM queue, recording file or reconnect
/// after the socket opens. The native 640-sample packets supply the cadence.
final class XfyunIatClient implements VoiceSession {
  XfyunIatClient({
    required this.audio,
    required this.ticket,
    this.connectForTest,
    this.handshakeTimeout = const Duration(seconds: 5),
    this.drainTimeout = const Duration(milliseconds: 2500),
    this.receiveIdle = const Duration(seconds: 10),
    this.segmentLimit = const Duration(seconds: 55),
  });

  final AudioCapture audio;
  final Future<XfyunTicket> Function() ticket;
  // The test transport never receives a URL or other signing material.
  final Future<WebSocket> Function()? connectForTest;
  final Duration handshakeTimeout, drainTimeout, receiveIdle, segmentLimit;

  late final _out = StreamController<VoiceUpdate>(
    onListen: () => unawaited(_start()),
    onCancel: cancel,
  );
  @override
  Stream<VoiceUpdate> get updates => _out.stream;
  final _words = WpgsAssembler();
  StreamSubscription<PcmFrame>? _mic;
  StreamSubscription<dynamic>? _inbox;
  WebSocket? _socket;
  _UpgradeClient? _upgrade;
  Timer? _limit, _drain, _idle;
  VoicePhase _phase = VoicePhase.connecting;
  bool _limited = false;
  int _sent = 0;
  double _level = -75;
  String _appId = '';
  bool get _done => _phase == VoicePhase.idle;

  void _emit({double? level, VoiceIssue? issue}) {
    if (!_out.isClosed) {
      _out.add(VoiceUpdate(_phase, _words.text, decibels: level, issue: issue));
    }
  }

  Future<void> _start() async {
    if (_done) return;
    _emit();
    try {
      final auth = await ticket();
      if (_done) return;
      _appId = auth._appId;
      _mic = audio.frames.listen(
        _frame,
        onError: _audioError,
        onDone: () => _end(VoiceIssue.micUnavailable),
      );
      await audio.start();
      if (_done) return;
      final socket = await _open(auth);
      if (_done) {
        _close(socket);
        return;
      }
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 4);
      _inbox = socket.listen(
        _receive,
        onError: (Object _) => _end(VoiceIssue.networkLost),
        onDone: () => _end(VoiceIssue.networkLost),
      );
      _phase = VoicePhase.listening;
      _limit = Timer(segmentLimit, _cap);
      _watchdog();
      _emit();
    } on AudioFailure catch (e) {
      _audioError(e);
    } on VoiceIssue catch (e) {
      _end(e);
    } on SocketException {
      _end(VoiceIssue.offline);
    } on TimeoutException {
      _end(VoiceIssue.offline);
    } catch (_) {
      _end(VoiceIssue.networkLost);
    }
  }

  Future<WebSocket> _open(XfyunTicket auth) async {
    for (var i = 0; ; i++) {
      if (_done) throw VoiceIssue.interrupted;
      if (!auth.validAt(DateTime.now())) throw VoiceIssue.authFailed;
      final upgrade = _upgrade = _UpgradeClient(handshakeTimeout);
      var abandoned = false;
      try {
        final pending =
            connectForTest?.call() ??
            WebSocket.connect(
              auth._url,
              customClient: upgrade,
              compression: CompressionOptions.compressionOff,
            );
        return await pending
            .then((socket) {
              if (abandoned || _done) {
                _close(socket);
                throw VoiceIssue.interrupted;
              }
              return socket;
            })
            .timeout(handshakeTimeout);
      } catch (e) {
        final code = e is WebSocketException ? e.httpStatusCode : null;
        if (code != null && (code < 500 || code > 599) && code != 408) {
          throw VoiceIssue.fromCode(code);
        }
        final transient =
            e is SocketException ||
            e is TimeoutException ||
            e is HttpException ||
            e is WebSocketException && (code == 408 || (code ?? 0) >= 500);
        if (_done || i != 0 || !transient) rethrow;
      } finally {
        abandoned = true;
        upgrade.close(force: true);
        _upgrade = null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 160));
    }
  }

  void _audioError(Object error) => _end(switch (error) {
    AudioFailure.permission => VoiceIssue.micPermissionDenied,
    AudioFailure.interrupted => VoiceIssue.interrupted,
    _ => VoiceIssue.micUnavailable,
  });

  void _watchdog() {
    _idle?.cancel();
    _idle = Timer(receiveIdle, () => _end(VoiceIssue.networkLost));
  }

  void _frame(PcmFrame frame) {
    if (_phase != VoicePhase.listening) return;
    if (frame.pcm.length != 1280 || !frame.decibels.isFinite) {
      _end(VoiceIssue.micUnavailable);
      return;
    }
    _watchdog();
    _send(_sent == 0 ? 0 : 1, base64Encode(frame.pcm));
    if (_done) return;
    final level = frame.decibels.clamp(-75.0, 0.0);
    _level += (level - _level) * (level > _level ? .55 : .24);
    _emit(level: _level);
    if (++_sent >= 1375) _cap();
  }

  void _send(int status, String encoded) {
    try {
      _socket!.add(
        jsonEncode({
          if (status == 0) ...{
            'common': {'app_id': _appId},
            'business': _business,
          },
          'data': {
            'status': status,
            'format': 'audio/L16;rate=16000',
            'encoding': 'raw',
            'audio': encoded,
          },
        }),
      );
    } catch (_) {
      _end(VoiceIssue.networkLost);
    }
  }

  void _receive(Object? raw) {
    if (_done) return;
    try {
      if (raw is! String || raw.length > 1024 * 1024) throw const FormatException();
      final reply = jsonDecode(raw) as Map<String, dynamic>;
      final code = reply['code'] as int;
      if (code != 0) {
        _end(VoiceIssue.fromCode(code));
        return;
      }
      final data = reply['data'] as Map<String, dynamic>;
      final result = data['result'] as Map<String, dynamic>?;
      final last = result?['ls'] == true || data['status'] == 2;
      if (!last && data['status'] != 0 && data['status'] != 1) throw const FormatException();
      if (result != null) _words.accept(result);
      if (last) {
        _end(_limited ? VoiceIssue.segmentLimitReached : null);
      } else if (result != null) {
        _emit();
      }
    } catch (_) {
      _end(VoiceIssue.networkLost);
    }
  }

  void _cap() {
    _limited = true;
    finish();
  }

  @override
  void finish() {
    if (_done || _phase == VoicePhase.draining) return;
    if (_sent == 0) {
      cancel();
      return;
    }
    _phase = VoicePhase.draining;
    _release();
    _emit();
    _watchdog();
    _drain = Timer(drainTimeout, () => _end(VoiceIssue.networkLost));
    _send(2, '');
  }

  void _release() {
    _limit?.cancel();
    if (_mic != null) {
      unawaited(audio.stop().catchError((Object _) {}));
      unawaited(_mic!.cancel().catchError((Object _) {}));
      _mic = null;
    }
  }

  static void _close(WebSocket socket) {
    unawaited(socket.close().then<void>((_) {}, onError: (Object _) {}));
  }

  void _end(VoiceIssue? issue) {
    if (_done) return;
    _phase = VoicePhase.idle;
    _release();
    _drain?.cancel();
    _idle?.cancel();
    _upgrade?.close(force: true);
    unawaited(_inbox?.cancel().catchError((Object _) {}));
    if (_socket != null) _close(_socket!);
    _socket = null;
    _emit(issue: issue);
    unawaited(_out.close());
  }

  @override
  void cancel() => _end(null);
}
