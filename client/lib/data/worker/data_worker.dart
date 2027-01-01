import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/db/purge.dart';
import 'package:prism_client/data/migration/legacy_and_importer.dart';
import 'package:prism_client/data/migration/legacy_vault_importer.dart';
import 'package:prism_client/data/migration/legacy_win_importer.dart';
import 'package:prism_client/data/network/api_client.dart';
import 'package:prism_client/data/network/live_feed.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/network/sync_engine.dart';
import 'package:prism_client/data/voice/xfyun_iat.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/dynamic_ext.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/domain/policy_evaluator.dart';
import 'package:prism_client/domain/view_definition.dart';
import 'package:prism_client/domain/schedule_planner.dart';
import 'package:prism_client/domain/widget_snapshot.dart';
import 'package:prism_client/platform/platform_bridge.dart';
import 'package:prism_client/platform/reminder_bridge.dart';
import 'package:prism_client/platform/vault_key_bridge.dart';

export 'package:prism_client/data/db/dao_search.dart' show NoteSort;
export 'package:prism_client/data/db/local_store.dart' show DeleteResult, ObjectTarget;
export 'package:prism_client/domain/models/dynamic_ext.dart' show SkillInfo;

part 'requests.dart';
part 'reminder_requests.dart';
part 'runtime.dart';
part 'voice_requests.dart';
part 'workspace_requests.dart';
part 'capture_requests.dart';
part 'note_requests.dart';
part 'conversation_requests.dart';
part 'triage_requests.dart';
part 'graph_requests.dart';
part 'assistant_requests.dart';
part 'ledger_requests.dart';
part 'collection_requests.dart';
part 'collection_commands.dart';
part 'extension_requests.dart';
part 'skill_requests.dart';

enum FailureCode { closed, open, storage, stale, invalid, clockSkew, denied, network, api }

final class WorkerFailure implements Exception {
  const WorkerFailure(this.code, {this.status});
  final FailureCode code;
  final int? status;
  @override
  String toString() => 'Prism worker: ${code.name}';

  static WorkerFailure from(Object e) => switch (e) {
    final WorkerFailure f => f,
    final ApiException f => WorkerFailure(FailureCode.api, status: f.status),
    StaleRevision() => const WorkerFailure(FailureCode.stale),
    SocketException() ||
    HttpException() ||
    TimeoutException() => const WorkerFailure(FailureCode.network),
    VoiceClockSkewException() => const WorkerFailure(FailureCode.clockSkew),
    ArgumentError() || FormatException() => const WorkerFailure(FailureCode.invalid),
    StateError() => const WorkerFailure(FailureCode.denied),
    _ => const WorkerFailure(FailureCode.storage),
  };
}

typedef _Startup = ({
  SendPort host,
  String path,
  TransferableTypedData key,
  Projection projection,
  String? zone,
  int mediaLimit,
  bool allowLoopback,
  LegacySource? legacy,
});
typedef _Call = ({int id, DataRequest<Object?> request});
typedef _Answer = ({int id, Object? value, WorkerFailure? error});
typedef _Ready = ({SendPort port, BootSnapshot boot});
typedef _Unseal = ({SendPort result, Uint8List? payload, Uint8List? entropy});

/// A single response port and monotonically increasing ids avoid allocating a
/// ReceivePort for each ordinary call. Unexpected process exit completes every
/// outstanding future, including startup and close.
final class DataWorker {
  DataWorker._(this._bridge);
  final VaultKeyBridge? _bridge;
  final _inbox = ReceivePort();
  final _ready = Completer<BootSnapshot>();
  final _exited = Completer<void>();
  final _pending = <int, Completer<Object?>>{};
  final _changes = StreamController<DataChange>.broadcast();
  final _previews = StreamController<Preview>.broadcast();
  late final SendPort _port;
  late final BootSnapshot boot;
  late final Isolate _isolate;
  int _next = 0;
  bool _closing = false;

  Stream<DataChange> get changes => _changes.stream;
  Stream<Preview> get previews => _previews.stream;
  int get pendingCalls => _pending.length;

  /// The host supplies its private profile directory and the legacy path for
  /// that profile. Existence checks and all database I/O stay on the worker.
  static Future<DataWorker> openPlatform(
    PlatformBridge host, {
    required Projection projection,
    FutureOr<String?> zone,
    bool allowLoopback = false,
    bool importLegacy = true,
  }) async {
    // The private path and the OS-wrapped key are independent. Queue all
    // platform messages together so Android does not need a second main
    // thread round trip while the Flutter surface is being established.
    Uint8List? owned;
    try {
      final (source, directory, key, zoneId) = await (
        importLegacy ? host.legacyVaultPath() : Future<String?>.value(),
        host.privateDirectory(),
        host.vault.getOrCreateMasterKey('prism.next.local.v2').then((bytes) {
          owned = bytes;
          return bytes;
        }),
        Future<String?>.value(zone),
      ).wait;
      return open(
        path: p.join(directory, 'prism_v2.sqlite'),
        key: key,
        projection: projection,
        bridge: host.vault,
        zone: zoneId,
        allowLoopback: allowLoopback,
        legacy: source == null
            ? null
            : (
                kind: projection == Projection.android ? LegacyKind.android : LegacyKind.windows,
                path: source,
              ),
      );
    } finally {
      // Also clear a successfully unsealed key if either path lookup failed.
      final raw = owned;
      raw?.fillRange(0, raw.length, 0);
    }
  }

  static Future<DataWorker> openWithBridge({
    required String directory,
    required Projection projection,
    required VaultKeyBridge bridge,
    LegacySource? legacy,
    String? zone,
    bool allowLoopback = false,
  }) async {
    final key = await bridge.getOrCreateMasterKey('prism.next.local.v2');
    return open(
      path: p.join(directory, 'prism_v2.sqlite'),
      key: key,
      projection: projection,
      legacy: legacy,
      bridge: bridge,
      zone: zone,
      allowLoopback: allowLoopback,
    );
  }

  /// Consumes and clears [key]. Do not put it in app preferences or logs.
  static Future<DataWorker> open({
    required String path,
    required Uint8List key,
    Projection projection = Projection.desktop,
    String? zone,
    int mediaLimit = 256 * 1024 * 1024,
    VaultKeyBridge? bridge,
    LegacySource? legacy,
    bool allowLoopback = false,
  }) async {
    final worker = DataWorker._(bridge);
    late final TransferableTypedData transfer;
    try {
      transfer = TransferableTypedData.fromList([key]);
    } finally {
      key.fillRange(0, key.length, 0);
    }
    worker._inbox.listen(worker._receive);
    final host = worker._inbox.sendPort;
    try {
      worker._isolate = await Isolate.spawn<_Startup>(
        _serve,
        (
          host: host,
          path: path,
          key: transfer,
          projection: projection,
          zone: zone,
          mediaLimit: mediaLimit,
          legacy: legacy,
          allowLoopback: allowLoopback,
        ),
        debugName: 'Prism.Data',
        onExit: host,
        onError: host,
        errorsAreFatal: true,
      );
      worker.boot = await worker._ready.future;
      return worker;
    } catch (_) {
      worker._dispose();
      throw const WorkerFailure(FailureCode.open);
    }
  }

  void _receive(Object? message) {
    switch (message) {
      case final _Ready ready:
        _port = ready.port;
        _ready.complete(ready.boot);
      case final _Answer reply:
        final callback = _pending.remove(reply.id);
        if (reply.error != null) {
          callback?.completeError(reply.error!);
        } else {
          callback?.complete(reply.value);
        }
      case final DataChange change:
        _changes.add(change);
      case final Preview preview:
        _previews.add(preview);
      case final _Unseal request:
        unawaited(_unseal(request));
      default:
        if (!_ready.isCompleted) _ready.completeError(const WorkerFailure(FailureCode.open));
        _dispose();
    }
  }

  Future<void> _unseal(_Unseal request) async {
    try {
      final result = request.payload == null
          ? await _bridge!.unwrapLegacyKey()
          : await _bridge!.unprotect(request.payload!, request.entropy!);
      try {
        request.result.send(TransferableTypedData.fromList([result]));
      } finally {
        result.fillRange(0, result.length, 0);
      }
    } catch (_) {
      request.result.send(null);
    }
  }

  Future<R> send<R>(DataRequest<R> request) async {
    if (_closing) throw const WorkerFailure(FailureCode.closed);
    final id = ++_next;
    final completer = _pending[id] = Completer<Object?>();
    try {
      _port.send((id: id, request: request));
      return await completer.future as R;
    } finally {
      _pending.remove(id);
    }
  }

  Future<void> close() async {
    if (!_closing) {
      _closing = true;
      _port.send(null);
    }
    await _exited.future.timeout(
      const Duration(seconds: 35),
      onTimeout: () {
        _isolate.kill(priority: Isolate.immediate);
        _dispose();
      },
    );
  }

  void _dispose() {
    if (_exited.isCompleted) return;
    _closing = true;
    _inbox.close();
    for (final c in _pending.values) {
      c.completeError(const WorkerFailure(FailureCode.closed));
    }
    _pending.clear();
    unawaited(_changes.close());
    unawaited(_previews.close());
    _exited.complete();
  }

  static Future<void> _serve(_Startup startup) async {
    final host = startup.host;
    final port = ReceivePort();
    final key = startup.key.materialize().asUint8List();
    EncryptedDb? db;
    _Runtime? runtime;
    final inFlight = <Future<void>>{};
    try {
      db = EncryptedDb.open(startup.path, key, mediaLimit: startup.mediaLimit);
      final dao = ObjectDao(
        db,
        startup.projection,
        onChange: (change) {
          runtime?.changed(change);
          host.send(change);
        },
      );
      final legacy = startup.legacy;
      if (legacy != null) {
        final keys = _KeyProxy(host);
        final importer = switch (legacy.kind) {
          LegacyKind.windows => LegacyWinImporter(keys),
          LegacyKind.android => LegacyAndroidImporter(keys),
        };
        // The first edit after import must not publish every imported id.
        await importer.importOnce(
          ObjectDao(db, startup.projection),
          legacy.path,
          scratch: File(startup.path).parent,
        );
      }
      final boot = dao.boot();
      dao.initialize();
      runtime = _Runtime(dao, host, startup.zone, startup.allowLoopback);
      host.send((port: port.sendPort, boot: boot));
      db.media.recover();
      await for (final message in port) {
        if (message == null) break;
        final call = message as _Call;
        final task = runtime.dispatch(call);
        inFlight.add(task);
        unawaited(task.whenComplete(() => inFlight.remove(task)));
      }
    } catch (_) {
      // The host treats exit before Ready as an open failure. Do not signal
      // early: an immediate retry could race rollback/close and see SQLITE_BUSY.
    } finally {
      port.close();
      runtime?.close();
      await Future.wait(inFlight);
      db?.close();
      key.fillRange(0, key.length, 0);
    }
  }
}

/// Only legacy unwrapping crosses back to the host. File I/O, chunk assembly,
/// integrity checks and JSON decoding all remain on the database isolate.
final class _KeyProxy implements VaultKeyBridge {
  const _KeyProxy(this.host);
  final SendPort host;
  Future<Uint8List> _call(Uint8List? payload, Uint8List? entropy) async {
    final response = ReceivePort();
    try {
      host.send((result: response.sendPort, payload: payload, entropy: entropy));
      final result = await response.first.timeout(const Duration(seconds: 30));
      if (result is! TransferableTypedData) throw StateError('Legacy key unavailable');
      return result.materialize().asUint8List();
    } finally {
      response.close();
    }
  }

  @override
  Future<Uint8List> unprotect(Uint8List payload, Uint8List entropy) => _call(payload, entropy);
  @override
  Future<Uint8List> unwrapLegacyKey() => _call(null, null);
  @override
  Future<Uint8List> getOrCreateMasterKey(String alias) => throw UnsupportedError('Not a key store');
  @override
  Future<Uint8List> protect(Uint8List bytes, Uint8List entropy) =>
      throw UnsupportedError('Read-only');
}
