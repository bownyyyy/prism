import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/network/live_feed.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/view_definition.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/platform/platform_bridge.dart';

final platformProvider = Provider<PlatformBridge>((ref) => ClientHost());
Future<String?> readDeviceZone(PlatformBridge platform) async {
  String? raw;
  try {
    raw = await platform.localTimeZone().timeout(const Duration(seconds: 2));
  } catch (_) {
    // Headless tests, detached activities and older hosts may lack the method.
  }
  return PrismClock.resolveZoneId(raw);
}

// Boot depends only on the initial read. A later zone change must not replace
// the worker, disconnect an in-flight sync or lose draft subscriptions.
final _deviceZoneProvider = FutureProvider<String?>(
  (ref) => readDeviceZone(ref.watch(platformProvider)),
);
final deviceZoneProvider = StateProvider<String?>(
  (ref) => ref.watch(_deviceZoneProvider).valueOrNull ?? PrismClock.resolveZoneId(null),
);
final clockProvider = Provider<PrismClock>(
  (ref) => PrismClock(zoneId: ref.watch(deviceZoneProvider)),
);
final initialPathProvider = Provider<String?>((ref) => null);

/// Cross-object previews depend on current source versions and access, not
/// just the selected object's identifier.
const projectionTypes = {
  'record',
  'topic',
  'question',
  'answer',
  'wiki',
  'experience',
  'method',
  'claim',
  'memory',
  'understanding',
  'relation',
  'artifact',
  'direction',
  'action',
  'reminder',
  'receipt',
  'stage',
  'collection',
  'schema',
  'entry',
  'view',
  'skill',
  'plugin',
  'tool',
  'attachment',
  'soul',
  'policy',
  'automation',
  'message',
  'conversation',
  'work',
  'activity',
  'outbox',
  'conflict',
  'sync',
};

final bootProvider = FutureProvider<DataWorker>((ref) async {
  var disposed = false;
  DataWorker? instance;
  ref.onDispose(() {
    disposed = true;
    if (instance != null) unawaited(instance.close());
  });
  final host = ref.watch(platformProvider);
  final worker = instance = await DataWorker.openPlatform(
    host,
    allowLoopback: kDebugMode && host is ClientHost && host.qa != null,
    projection: Platform.isAndroid ? Projection.android : Projection.desktop,
    zone: ref.watch(_deviceZoneProvider.future),
  );
  if (disposed) await worker.close();
  return worker;
});

/// Read only after boot. The worker's ready message contains the preferences
/// and main draft, with media kept as placeholders.
final workerProvider = Provider<DataWorker>((ref) => ref.watch(bootProvider).requireValue);
final libraryProvider = Provider<Library>((ref) => Library(ref.watch(workerProvider)));
final syncEngineProvider = Provider<SyncController>(
  (ref) => SyncController(ref.watch(libraryProvider)),
);
final liveFeedProvider = StateNotifierProvider<FeedController, Map<String, Preview>>(
  (ref) => FeedController(ref.watch(workerProvider).previews),
);

/// All transports and their credentials belong to the data isolate. This
/// controller is the only UI-facing handle to the synchronous/outbox engine.
class SyncController {
  const SyncController(this.library);
  final Library library;
  Future<void> foreground(bool value, {bool backgroundSync = false}) =>
      library.request(SetForeground(value, backgroundSync: backgroundSync));
  Future<void> refresh() => library.request(const SyncLibrary());
  Future<String> pair(String url, String code, String name) =>
      library.request(PairDevice(url, code, name));
  Future<Invite> invite() => library.request(const CreateInvite());
  Future<List<Device>> devices() => library.request(const ListDevices());
  Future<bool> revoke(String id) => library.request(RevokeDevice(id));
}

/// Select one work id in a RepaintBoundary. An empty delta explicitly revokes
/// that run. No snapshot, draft, telemetry or preference stores this map.
class FeedController extends StateNotifier<Map<String, Preview>> {
  FeedController(Stream<Preview> stream) : super(const {}) {
    _subscription = stream.listen((p) {
      if (p.text.isEmpty) {
        if (state[p.workId]?.runId == p.runId) state = {...state}..remove(p.workId);
      } else {
        state = {...state, p.workId: p};
      }
    });
  }
  late final StreamSubscription<Preview> _subscription;
  void clear() => state = const {};
  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}

class Library {
  const Library(this._worker);
  final DataWorker _worker;
  BootSnapshot get boot => _worker.boot;
  Stream<DataChange> get changes => _worker.changes;
  Future<T> request<T>(DataRequest<T> request) => _worker.send(request);
  Future<PrismObject> save(Edit change) async => (await request(SaveEdits([change]))).first;
  Future<void> flushDrafts() => request(const FlushDrafts());
  Future<void> close() => _worker.close();
}

/// Saved by stable name, independent of ordering in the selector.
enum FontPreset {
  small('较小', 90),
  standard('标准', 100),
  large('较大', 115),
  extraLarge('超大', 130),
  largest('特大', 150);

  const FontPreset(this.label, this.percent);
  final String label;
  final int percent;

  TextScaler resolve({required bool followSystem, required TextScaler system}) => followSystem
      // Preserve Android's non-linear scaling across the entire type ramp.
      ? system.clamp(minScaleFactor: .85, maxScaleFactor: 2)
      : TextScaler.linear(percent / 100);
}

typedef Appearance = ({
  bool followSystemFontSize,
  FontPreset fontPreset,
  ThemeMode mode,
  PrismAccents accent,
  String customHex,
  bool collapsed,
  bool thumbnailMask,
  bool trayEnabled,
  bool cornerVisible,
  bool secure,
  double dayWidth,
});

final preferencesProvider = StateNotifierProvider<Preferences, Appearance>(
  (ref) => Preferences(ref.watch(libraryProvider), ref.watch(platformProvider)),
);

class Preferences extends StateNotifier<Appearance> {
  Preferences(this.library, this.host) : super(fromJson(library.boot.prefs));
  final Library library;
  final PlatformBridge host;
  static Appearance fromJson(Json prefs) {
    final preset = prefs['accent'];
    final hex = prefs['customHex'];
    PrismAccents? custom;
    if (hex is String) {
      try {
        custom = PrismAccents.custom(hex);
      } on FormatException {
        custom = null;
      }
    }
    final id = preset == 'custom'
        ? custom
        : PrismAccents.presets.where((c) => c.id == preset).firstOrNull;
    final width = prefs['dayWidth'];
    return (
      followSystemFontSize: prefs['followSystemFontSize'] != false,
      fontPreset:
          FontPreset.values.where((v) => v.name == prefs['fontPreset']).firstOrNull ??
          FontPreset.standard,
      mode:
          ThemeMode.values
              .where((m) => m.name == (prefs['mode'] ?? prefs['themeMode']))
              .firstOrNull ??
          ThemeMode.system,
      accent: id ?? PrismAccents.mono,
      customHex: custom?.label ?? '',
      collapsed: prefs['collapsed'] == true,
      thumbnailMask: prefs['thumbnailMask'] == true,
      trayEnabled: prefs['trayEnabled'] == true,
      cornerVisible: prefs['cornerVisible'] == true,
      secure: prefs['flagSecure'] == true,
      dayWidth: width is num ? width.clamp(280, 440).toDouble() : 346.0,
    );
  }

  Future<void> change({
    bool? followSystemFontSize,
    FontPreset? fontPreset,
    ThemeMode? mode,
    PrismAccents? accent,
    bool? collapsed,
    bool? thumbnailMask,
    bool? trayEnabled,
    bool? cornerVisible,
    bool? secure,
    double? dayWidth,
  }) async {
    final old = state;
    final next = (
      followSystemFontSize: followSystemFontSize ?? old.followSystemFontSize,
      fontPreset: fontPreset ?? old.fontPreset,
      mode: mode ?? old.mode,
      accent: accent ?? old.accent,
      customHex: accent?.id == 'custom' ? accent!.label : old.customHex,
      collapsed: collapsed ?? old.collapsed,
      thumbnailMask: thumbnailMask ?? old.thumbnailMask,
      trayEnabled: trayEnabled ?? old.trayEnabled,
      cornerVisible: cornerVisible ?? old.cornerVisible,
      secure: secure ?? old.secure,
      dayWidth: dayWidth?.clamp(280.0, 440.0) ?? old.dayWidth,
    );
    state = next;
    try {
      await _save(next);
    } catch (_) {
      if (mounted && state == next) state = old;
      rethrow;
    }
    if (thumbnailMask != null || secure != null || trayEnabled != null || cornerVisible != null) {
      if (!await applyPrivacy(previous: old)) {
        // A rejected native switch must not remain displayed as protected.
        if (mounted && state == next) {
          state = old;
          await _save(old);
          await applyPrivacy(previous: next);
        }
        throw StateError('Platform settings unavailable');
      }
    }
  }

  Future<void> _save(Appearance next) => library.request(
    SetPreferences({
      'followSystemFontSize': next.followSystemFontSize,
      'fontPreset': next.fontPreset.name,
      'mode': next.mode.name,
      'accent': next.accent.id,
      'customHex': next.customHex,
      'collapsed': next.collapsed,
      'thumbnailMask': next.thumbnailMask,
      'trayEnabled': next.trayEnabled,
      'cornerVisible': next.cornerVisible,
      'flagSecure': next.secure,
      'dayWidth': next.dayWidth,
    }),
  );

  Future<bool> applyPrivacy({Appearance? previous}) async {
    final next = state;
    final window = host.window;
    try {
      if (window != null) {
        // An Explorer restart must not prevent restoring the privacy mask or
        // the corner. These three calls can be attempted independently.
        await Future.wait([
          if (next.thumbnailMask != previous?.thumbnailMask)
            window.setPrivacyPreview(next.thumbnailMask),
          if (next.trayEnabled != previous?.trayEnabled) window.setTrayEnabled(next.trayEnabled),
          if (next.cornerVisible != previous?.cornerVisible)
            host.widget.setCornerVisible(next.cornerVisible),
        ]);
      } else if (next.secure != previous?.secure) {
        await host.setFlagSecure(next.secure);
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// A coalescing, invalidation-based reader. A second change while fetching
/// schedules one more read; a late response never replaces newer state.
class ProjectionReader<T> extends StateNotifier<AsyncValue<T>> {
  ProjectionReader(this.library, this.request, Set<String> types, {Duration? interval, String? id})
    : super(const AsyncLoading()) {
    _changes = library.changes.listen((change) {
      if (change.types.any(types.contains) || id != null && change.entityIds.contains(id)) {
        unawaited(refresh());
      }
    });
    if (interval != null) _timer = Timer.periodic(interval, (_) => unawaited(refresh()));
    unawaited(refresh());
  }
  final Library library;
  final DataRequest<T> Function() request;
  late final StreamSubscription<DataChange> _changes;
  Timer? _timer;
  bool _pending = false;
  Future<void>? _active;
  Future<void> refresh() {
    _pending = true;
    // Even when a data-change notification started the first read, callers
    // awaiting a write must wait for the final authoritative revision.
    return _active ??= _drain();
  }

  Future<void> _drain() async {
    try {
      while (_pending && mounted) {
        _pending = false;
        final result = await AsyncValue.guard(() => library.request(request()));
        if (mounted && !_pending) state = result;
      }
    } finally {
      _active = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_changes.cancel());
    super.dispose();
  }
}

final todayProvider = StateNotifierProvider<ProjectionReader<DayDetails>, AsyncValue<DayDetails>>((
  ref,
) {
  final clock = ref.watch(clockProvider);
  return ProjectionReader(
    ref.watch(libraryProvider),
    // Send the instant, not a TZDateTime tied to the UI isolate's database.
    // The worker converts it with the same resolved zone when loading the day.
    () => LoadDay(clock.utcNow, includeChat: false),
    projectionTypes,
    interval: const Duration(minutes: 1),
  );
});
final statusProvider =
    StateNotifierProvider<ProjectionReader<LibraryStatus>, AsyncValue<LibraryStatus>>(
      (ref) => ProjectionReader(ref.watch(libraryProvider), () => const GetStatus(), {
        'outbox',
        'connectivity',
        'conflict',
        'sync',
      }),
    );
final collectionsProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<List<CatalogItem>>, AsyncValue<List<CatalogItem>>, bool>(
      (ref, projected) => ProjectionReader(
        ref.watch(libraryProvider),
        () => SidebarGroups(projected: projected),
        {...projectionTypes}..removeAll({'activity', 'outbox'}),
      ),
    );
final conflictsProvider =
    StateNotifierProvider<ProjectionReader<List<Conflict>>, AsyncValue<List<Conflict>>>(
      (ref) => ProjectionReader(ref.watch(libraryProvider), () => const GetConflicts(), {
        'conflict',
        'sync',
      }),
    );
final objectProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<PrismObject?>, AsyncValue<PrismObject?>, String>(
      (ref, id) =>
          ProjectionReader(ref.watch(libraryProvider), () => GetObject(id), {'policy'}, id: id),
    );
final projectedObjectProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<PrismObject?>, AsyncValue<PrismObject?>, String>(
      (ref, id) => ProjectionReader(
        ref.watch(libraryProvider),
        () => GetProjectedObject(id),
        projectionTypes,
        id: id,
      ),
    );
final needCountProvider = Provider<int>(
  (ref) => ref.watch(todayProvider.select((v) => v.valueOrNull?.day.questions ?? 0)),
);
final questionProvider = Provider<WorkObject?>(
  (ref) => ref.watch(
    todayProvider.select((v) {
      final day = v.valueOrNull?.day;
      return day == null || day.questions == 0 ? null : day.work.first;
    }),
  ),
);

String failureText(Object error) => switch (error) {
  WorkerFailure(code: FailureCode.stale) => '内容已更新，请重新核对。',
  WorkerFailure(status: 403) => '连接授权失效，请检查配对和权限。',
  WorkerFailure(code: FailureCode.network || FailureCode.api) => '个人服务器暂时无法连接，请稍后重试。',
  WorkerFailure(code: FailureCode.denied) => '请检查读取权限、保存位置或待同步的修改。',
  WorkerFailure(code: FailureCode.clockSkew) => '设备时间与服务器偏差较大，请检查系统时间。',
  WorkerFailure(code: FailureCode.invalid) ||
  FormatException() ||
  ArgumentError() => '请核对输入内容或附件大小。',
  _ => '操作未完成，请重试。',
};
