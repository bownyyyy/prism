part of 'data_worker.dart';

final class _Runtime {
  _Runtime(this.dao, this.host, String? zone, this.allowLoopback)
    : local = LocalStore(dao, zone: zone) {
    final url = dao.meta<String>('server_url'), token = dao.meta<String>('device_token');
    if (url != null && token != null) {
      // A legacy QA profile can contain an HTTP loopback pairing. Restoring
      // its encrypted data does not enable HTTP in a normal application.
      if (allowLoopback || Uri.parse(url).scheme == 'https') _bind(url, token);
    }
  }
  final ObjectDao dao;
  final SendPort host;
  String? get zone => local.zone;
  final bool allowLoopback;
  LocalStore local;
  final _computed = <(String, int, String), Future<Object?>>{};
  ApiClient? _api;
  ApiClient? _pairing;
  SyncEngine? _engine;
  LiveFeed? _feed;
  bool _foreground = false, _closed = false;
  Duration? _syncInterval;
  int _epoch = 0;
  Timer? _retry;
  Timer? _flush;
  ApiClient get api => _api ?? (throw StateError('还没有连接服务器'));

  Future<void> dispatch(_Call call) async {
    try {
      final value = await call.request._run(this);
      final _Answer reply = (id: call.id, value: value, error: null);
      host.send(reply);
    } catch (e) {
      final _Answer failure = (id: call.id, value: null, error: WorkerFailure.from(e));
      host.send(failure);
    }
  }

  void changed(DataChange change) {
    if (_closed) return;
    final types = change.types;
    if (types.any(const {'policy', 'plugin', 'schema', 'collection', 'view', 'sync'}.contains)) {
      _computed.clear();
    }
    if (types.any(
      const {
        'policy',
        'soul',
        'record',
        'memory',
        'relation',
        'schema',
        'collection',
        'work',
        'outbox',
        'sync',
        'conflict',
      }.contains,
    )) {
      _epoch++;
      _feed?.invalidate(
        all: dao.privacyPending || types.contains('policy') || types.contains('soul'),
      );
    }
    if (_foreground && types.contains('outbox') && dao.pending > 0) {
      _flush?.cancel();
      _flush = Timer(const Duration(milliseconds: 25), _kick);
    }
  }

  void _bind(String url, String token) {
    _unbind();
    _epoch++;
    final client = _api = ApiClient(url, token: token, allowLoopback: allowLoopback);
    _engine = SyncEngine(dao, client);
    _feed = LiveFeed(
      connect: client.events,
      sync: sync,
      work: (id) {
        if (_closed || dao.privacyPending || dao.pendingFor(id)) return null;
        final w = dao.visible(id);
        if (w is! WorkObject || w.messageId != null && dao.visible(w.messageId!) == null) {
          return null;
        }
        return w;
      },
      emit: host.send,
    );
    _feed!.setForeground(_foreground);
    _scheduleSync();
  }

  void _unbind() {
    _retry?.cancel();
    _computed.clear();
    _feed?.close();
    _engine?.stop();
    _api?.close();
    _api = null;
    _engine = null;
    _feed = null;
  }

  Future<String> pair(String url, String code, String name) async {
    if (_pairing != null) throw StateError('正在配对');
    final candidate = _pairing = ApiClient(url, allowLoopback: allowLoopback);
    try {
      final auth = await candidate.pair(code, name, device: dao.deviceId);
      final previous = dao.meta<String>('vault');
      if (_closed || previous != null && previous != auth.vault) throw StateError('资料库不匹配');
      dao.write(() {
        dao.setMeta('server_url', candidate.origin.origin);
        dao.setMeta('device_id', auth.id);
        dao.setMeta('device_token', auth.token);
        dao.setMeta('vault', auth.vault);
        dao.setMeta('cursor', 0);
        dao.setMeta('purge_after', '');
        dao.changed('pairing', 'sync');
      });
      _bind(candidate.origin.origin, auth.token);
      await sync();
      return auth.id;
    } finally {
      candidate.close();
      _pairing = null;
    }
  }

  Future<void> sync() async {
    final engine = _engine;
    if (engine == null) return;
    final online = engine.online;
    final bot = dao.meta<bool>('bot');
    final semantic = dao.meta<Json>('semantic');
    try {
      await engine.sync();
    } finally {
      if (!_closed &&
          engine == _engine &&
          (online != engine.online ||
              bot != dao.meta<bool>('bot') ||
              jsonEncode(semantic) != jsonEncode(dao.meta<Json>('semantic')))) {
        host.send(DataChange(['connection'], ['connectivity']));
      }
    }
    if (_closed || engine != _engine) throw const WorkerFailure(FailureCode.closed);
  }

  void _kick() {
    if (_syncInterval == null || _closed || _engine == null) return;
    unawaited(sync().catchError((Object _) {}));
  }

  void _scheduleSync() {
    _retry?.cancel();
    final interval = _syncInterval;
    if (_engine != null && interval != null) {
      _retry = Timer.periodic(interval, (_) => _kick());
    }
  }

  void foreground(SetForeground state) {
    if (_syncInterval == state.syncInterval) return;
    _syncInterval = state.syncInterval;
    _foreground = state.active;
    _feed?.setForeground(_foreground);
    _flush?.cancel();
    _scheduleSync();
    if (_foreground) _kick();
  }

  Future<RecallResult> recall(String query) async {
    final client = api, epoch = _epoch;
    if (dao.privacyPending ||
        (dao.policy.policy?.disabledTools.contains('search_memory') ?? false)) {
      throw StateError('请先核对检索权限');
    }
    final result = await client.recall(query);
    if (client != _api || epoch != _epoch || dao.privacyPending) throw const StaleRevision();
    final items = <RecallAnchor>[];
    for (final item in result.items) {
      final note = dao.visible(item.id);
      if (note is! RecordObject ||
          note.v != item.v ||
          dao.dirty(item.id) ||
          !dao.policy.allows(note)) {
        continue;
      }
      try {
        item.passage?.units(note.text);
        items.add(item);
      } on FormatException {
        continue;
      }
    }
    return RecallResult(
      items,
      result.more,
      result.retrieval,
      result.semantic,
      stale: items.length != result.items.length,
    );
  }

  Future<MediaResult> media(String id, int v) async {
    final item = dao.visible(id);
    if (item == null || item.v != v) throw const StaleRevision();
    if (item.deferred == null) {
      final full = dao.head(id, media: true)!;
      return MediaResult({
        'id': id,
        'v': v,
        for (final key in ['photo', 'photos', 'files'])
          if (full.data[key] != null) key: full.data[key],
      });
    }
    final cached = dao.write(() => dao.db.media.cached(id, v));
    if (cached != null) return MediaResult(cached);
    if (item.local || dao.dirty(id)) throw const StaleRevision();
    final client = api;
    late MediaResult result;
    try {
      result = await client.media(id, v);
    } on ApiException catch (e) {
      if (e.status == 400 || e.status == 409) await sync();
      rethrow;
    }
    if (client != _api) throw const StaleRevision();
    if (result.id != id || result.v != v || dao.visible(id)?.v != v || dao.dirty(id)) {
      await sync();
      throw const StaleRevision();
    }
    dao.write(() {
      dao.db.media.remember(id, v, result.json);
      dao.changed(id, 'media');
    });
    return result;
  }

  /// Fetch only requested full revisions on a heads-only device. Keep the
  /// durable cursor and projection unchanged and abort on an intervening purge.
  Future<Map<(String, int), PrismObject>> fullRevisions(Set<(String, int)> requested) async {
    final found = <(String, int), PrismObject>{};
    final client = _api;
    if (client == null || requested.isEmpty) return found;
    final missing = {...requested};
    var cursor = 0;
    final initialFence = dao.purgeAfter;
    var fence = initialFence;
    while (missing.isNotEmpty) {
      final page = await client.sync(
        SyncRequest(cursor: cursor, purgeAfter: fence, projection: Projection.desktop),
      );
      if (_api != client ||
          _closed ||
          dao.purgeAfter != initialFence ||
          page.purges.isNotEmpty ||
          page.morePurges ||
          page.more && page.cursor <= cursor) {
        throw const StaleRevision();
      }
      for (final row in page.rows) {
        if (!row.key.startsWith('rev/')) continue;
        final key = (row.value['id']! as String, row.value['v']! as int);
        if (missing.remove(key)) found[key] = PrismObject.fromJson(row.value);
      }
      cursor = page.cursor;
      fence = page.purgeAfter;
      if (!page.more) break;
    }
    return found;
  }

  Future<Object?> compute(String id, int version, Object? args, {void Function()? verify}) async {
    if (containsPrivateData(args)) throw StateError('不能发送本机资料');
    final client = api;
    await sync();
    void check() {
      final o = dao.visible(id);
      if (client != _api ||
          o is! CalculationObject ||
          o.v != version ||
          !o.active ||
          dao.hasConflict(id) ||
          dao.dirty(id) ||
          dao.privacyPending ||
          !dao.policy.allows(o) ||
          dao.policy.policy?.disabledTools.any({id, 'prism:calculate', 'calculate'}.contains) ==
              true) {
        throw const StaleRevision();
      }
      verify?.call();
    }

    check();
    final value = await client.compute(id, version, args);
    await sync();
    check();
    return value;
  }

  void close() {
    _closed = true;
    _pairing?.close();
    _flush?.cancel();
    _retry?.cancel();
    _unbind();
  }
}
