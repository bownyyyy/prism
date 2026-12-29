part of 'data_worker.dart';

// sync_meta is local to the SQLCipher profile. Only the worker ever reads
// this value. It is not a preference, revision, draft, command or attachment.
const _voiceKey = 'private/voice/xfyun-iat-v2';

typedef VoiceConfigStatus = ({
  String mode,
  bool serverConfigured,
  bool localConfigured,
  String? appIdHint,
});

final class SaveLocalVoiceConfig extends DataRequest<void> {
  const SaveLocalVoiceConfig(this._appId, this._apiKey, this._apiSecret);
  final String _appId, _apiKey, _apiSecret;
  @override
  void _run(_Runtime r) {
    final id = _appId.trim(), key = _apiKey.trim(), secret = _apiSecret.trim();
    XfyunCredentials(id, key, secret);
    r.dao.write(() => r.dao.setMeta(_voiceKey, {'id': id, 'key': key, 'secret': secret}));
  }
}

final class ClearLocalVoiceConfig extends DataRequest<void> {
  const ClearLocalVoiceConfig();
  @override
  void _run(_Runtime r) => r.dao.write(() => r.dao.setMeta(_voiceKey, null));
}

/// A 503 from the original server is the only paired fallback case. Check the
/// identity on errors too, so a late rejection cannot authorize a new pairing.
Future<T> _voiceCall<T>(_Runtime r, Future<T> Function(ApiClient api) run) async {
  final client = r.api;
  final id = r.dao.deviceId;
  final vault = r.dao.meta<String>('vault');
  void verify() {
    if (r._closed ||
        r._pairing != null ||
        r._api != client ||
        id != r.dao.deviceId ||
        vault != r.dao.meta<String>('vault') ||
        client.origin.origin != r.dao.meta<String>('server_url')) {
      throw const ApiException(403);
    }
  }

  verify();
  try {
    return await run(client);
  } finally {
    verify();
  }
}

final class GetVoiceStatus extends DataRequest<bool> {
  const GetVoiceStatus();
  @override
  FutureOr<bool> _run(_Runtime r) {
    if (r._api == null) return false;
    return _voiceCall(r, (client) => client.voiceStatus());
  }
}

final class GetVoiceConfigStatus extends DataRequest<VoiceConfigStatus> {
  const GetVoiceConfigStatus({this.localOnly = false});
  final bool localOnly;
  @override
  Future<VoiceConfigStatus> _run(_Runtime r) async {
    final server = !localOnly && await const GetVoiceStatus()._run(r);
    final local = r.dao.meta<Json>(_voiceKey);
    final id = local?['id'] as String?;
    return (
      mode: server
          ? 'server'
          : local != null
          ? 'local'
          : 'unconfigured',
      serverConfigured: server,
      localConfigured: local != null,
      appIdHint: id != null && id.length > 4 ? '••••${id.substring(id.length - 3)}' : null,
    );
  }
}

final class RequestVoiceTicket extends DataRequest<XfyunTicket> {
  const RequestVoiceTicket();
  @override
  Future<XfyunTicket> _run(_Runtime r) async {
    if (r._pairing != null) throw const ApiException(403);
    if (r._api != null) {
      try {
        return await _voiceCall(r, (client) => client.voiceTicket());
      } on ApiException catch (e) {
        if (e.status != 503) rethrow;
      }
    } else if (r.dao.meta<String>('device_token') != null) {
      throw const ApiException(403);
    }
    final local = r.dao.meta<Json>(_voiceKey);
    if (local == null) throw const ApiException(503);
    return XfyunCredentials(
      local['id'] as String,
      local['key'] as String,
      local['secret'] as String,
    ).issue();
  }
}
