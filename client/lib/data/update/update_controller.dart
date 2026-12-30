import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/update/update_manifest.dart';
import 'package:prism_client/data/update/update_service.dart';
import 'package:prism_client/data/update/update_state.dart';
import 'package:prism_client/platform/platform_bridge.dart';
import 'package:prism_client/platform/update_bridge.dart';
import 'package:prism_client/state/session.dart';

final updateProvider = ChangeNotifierProvider<UpdateController>((ref) {
  final host = ref.watch(platformProvider);
  return UpdateController(host is UpdatablePlatform ? host.update : null);
});

final availableUpdateProvider = Provider<ReleaseManifest?>(
  (ref) => ref.watch(updateProvider.select((controller) => controller.availableUpdate)),
);

Future<bool> _online() async =>
    (await NetworkInterface.list(includeLinkLocal: false)).any((it) => it.addresses.isNotEmpty);

class UpdateController extends ChangeNotifier {
  UpdateController(
    this._bridge, {
    UpdateService? service,
    DateTime Function()? now,
    Future<bool> Function()? online,
  }) : _service = service ?? UpdateService(),
       _now = now ?? DateTime.now,
       _onlineNow = online ?? _online;

  final UpdateBridge? _bridge;
  final UpdateService _service;
  final DateTime Function() _now;
  final Future<bool> Function() _onlineNow;
  AppLifecycleListener? _listener;
  Timer? _timer;
  bool _disposed = false, _started = false, _waitingForGrant = false;
  DownloadCancellation? _transfer;
  Future<void> _saving = Future.value();
  String currentVersion = BuildVersion.version;
  int currentBuild = BuildVersion.build;
  UpdatePreferences prefs = UpdatePreferences();
  UpdateCapabilities? capabilities;
  UpdatePhase phase = UpdatePhase.idle;
  ReleaseManifest? availableUpdate;
  ReleaseAsset? asset;
  File? _verified;
  DownloadProgress? progress;
  String? message;
  bool fallback = false;
  bool get supported => _bridge != null || capabilities != null;
  bool get android => _bridge?.platform == UpdatePlatform.android;
  bool get busy =>
      phase == UpdatePhase.checking ||
      phase == UpdatePhase.downloading ||
      phase == UpdatePhase.installing;
  bool get verified => _verified != null;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Called after the DB opened and the first interactive frame completed.
  /// Health confirmation must never wait for preferences or a network check.
  Future<void> start({bool watchLifecycle = false}) async {
    final bridge = _bridge;
    if (bridge == null || _started) return;
    _started = true;
    try {
      await bridge.confirmHealthy();
    } catch (_) {
      message = '未能清理旧更新文件。';
    }
    try {
      final caps = await bridge.capabilities();
      prefs = await UpdatePreferences.read(caps.updates);
      if (_disposed) return;
      capabilities = caps;
      if (prefs.cachedManifest case final String raw) {
        final cached = ReleaseManifest.parse(raw, origin: ReleaseOrigin(prefs.mirrorUrl));
        if (cached.build != prefs.dismissedBuild) {
          try {
            _select(cached);
          } on UpdateFailure {
            // A package signed for a different installation cannot be reused.
            prefs.cachedManifest = prefs.etag = null;
          }
        }
      }
      if (watchLifecycle) {
        _listener = AppLifecycleListener(onResume: () => unawaited(resume()));
        _timer = Timer.periodic(const Duration(hours: 1), (_) => unawaited(check(quiet: true)));
      }
      _changed();
      await check(quiet: true);
    } catch (error) {
      message = updateError(error);
      _changed();
    }
  }

  Future<void> _save() {
    final caps = capabilities;
    if (caps == null) return Future.value();
    return _saving = _saving.then((_) => prefs.save(caps.updates)).catchError((Object _) {
      message = '本机更新设置未保存，请检查存储空间。';
      _changed();
    });
  }

  Future<void> setAutoCheck(bool value) async {
    prefs.autoCheck = value;
    _changed();
    await _save();
    if (value) await check(quiet: true);
  }

  Future<void> setMirror(String value) async {
    if (busy) return;
    final old = prefs.mirrorUrl;
    prefs.setMirror(value);
    if (prefs.mirrorUrl == old) return;
    _clear();
    message = prefs.mirrorUrl.isEmpty ? '已恢复 GitHub 更新源。' : '已保存本机镜像地址。';
    _changed();
    await _save();
  }

  void _clear() {
    availableUpdate = null;
    asset = null;
    fallback = false;
    _verified = null;
    progress = null;
    _waitingForGrant = false;
    phase = UpdatePhase.idle;
  }

  Future<void> dismiss() async {
    if (busy) return;
    prefs.dismissedBuild = availableUpdate?.build;
    _clear();
    message = '已忽略此版本。';
    _changed();
    await _save();
  }

  void _select(ReleaseManifest release) {
    final caps = capabilities!;
    if (release.channel != BuildVersion.channel ||
        release.build <= caps.versionCode ||
        release.build <= BuildVersion.build) {
      return;
    }
    if (android && caps.installedSignerSha256 != release.apk.signerSha256) {
      throw const UpdateFailure('更新包签名与本机应用不一致，已停止更新。');
    }
    availableUpdate = release;
    fallback = caps.failedDeltaBuild == release.build;
    asset = release.select(
      _bridge!.platform,
      currentBuild: caps.versionCode,
      writable: caps.writable,
      fallback: fallback,
    );
  }

  Future<void> check({bool quiet = false}) async {
    if (busy || _disposed || capabilities == null) return;
    if (quiet) {
      if (verified || !prefs.due(_now(), online: true)) return;
      try {
        if (!await _onlineNow()) return;
      } catch (_) {
        return;
      }
      if (busy || _disposed || verified || !prefs.due(_now(), online: true)) return;
    }
    phase = UpdatePhase.checking;
    if (!quiet) message = null;
    prefs.lastCheckedAt = _now();
    _changed();
    await _save();
    try {
      final response = await _service.check(
        ReleaseOrigin(prefs.mirrorUrl),
        etag: prefs.etag,
        cached: prefs.cachedManifest,
      );
      if (_disposed) return;
      final previousAsset = asset;
      final verifiedFile = _verified;
      _clear();
      final release = response.manifest;
      if (!quiet) prefs.dismissedBuild = null;
      if (release.build != prefs.dismissedBuild) _select(release);
      if (asset != null &&
          previousAsset?.sha256 == asset!.sha256 &&
          previousAsset?.filename == asset!.filename &&
          previousAsset?.size == asset!.size) {
        _verified = verifiedFile;
      }
      prefs.cachedManifest = response.raw;
      prefs.etag = response.etag;
      message = availableUpdate == null && !quiet ? '已是最新版本' : null;
      await _save();
    } catch (error) {
      if (!quiet) message = updateError(error);
    } finally {
      phase = _verified != null ? UpdatePhase.verified : UpdatePhase.idle;
      _changed();
    }
  }

  void _failed(Object error) {
    phase = UpdatePhase.idle;
    progress = null;
    _verified = null;
    if (asset is WindowsDeltaAsset) {
      fallback = true;
      asset = availableUpdate!.installer;
      message = '增量包未能完成更新，可改用完整安装包。';
    } else {
      message = updateError(error);
    }
  }

  Future<void> download() async {
    final selected = asset;
    if (busy || selected == null) return;
    final cancel = _transfer = DownloadCancellation();
    phase = UpdatePhase.downloading;
    progress = DownloadProgress(0, selected.size, 0);
    message = null;
    _changed();
    try {
      _verified = await _service.download(
        selected,
        capabilities!.updates,
        ReleaseOrigin(prefs.mirrorUrl),
        cancel: cancel,
        onProgress: (value) {
          progress = value;
          _changed();
        },
      );
      phase = UpdatePhase.verified;
    } on DownloadCancelled {
      phase = UpdatePhase.idle;
      message = '已暂停下载，下次可继续。';
    } catch (error) {
      _failed(error);
    } finally {
      _transfer = null;
      progress = null;
      _changed();
    }
  }

  void cancel() => _transfer?.cancel();

  Future<void> install() async {
    if (busy || !verified) return;
    phase = UpdatePhase.installing;
    message = null;
    _changed();
    try {
      final result = await _bridge!.install(_verified!, asset!, availableUpdate!.build);
      switch (result) {
        case InstallResult.needsPermission:
          phase = UpdatePhase.permission;
          message = '请在系统设置中允许 Prism 安装应用，返回后将继续。';
        case InstallResult.rejected:
          _failed(const UpdateFailure('安装包、版本或签名不匹配，已停止更新。'));
        case InstallResult.launched:
          phase = UpdatePhase.verified;
          if (android) message = '请在系统安装界面确认更新。';
      }
    } catch (error) {
      _failed(error);
    }
    _changed();
  }

  Future<void> openPermission() async {
    if (phase != UpdatePhase.permission || _waitingForGrant) return;
    _waitingForGrant = true;
    try {
      await _bridge!.openInstallPermissionSettings();
    } catch (_) {
      _waitingForGrant = false;
      message = '无法打开系统设置，请手动允许 Prism 安装应用。';
      _changed();
    }
  }

  Future<void> resume() async {
    if (!_waitingForGrant || phase != UpdatePhase.permission) return check(quiet: true);
    _waitingForGrant = false;
    try {
      capabilities = await _bridge!.capabilities();
      if (!_disposed && capabilities!.canRequestInstalls) await install();
    } catch (error) {
      message = updateError(error);
      _changed();
    }
  }

  Future<void> rollback() async {
    if (busy || android || capabilities?.rollbackBuild == null) return;
    phase = UpdatePhase.installing;
    _changed();
    try {
      await _bridge!.rollback();
    } catch (_) {
      message = '回退未完成，请检查安装目录和文件权限。';
    } finally {
      phase = verified ? UpdatePhase.verified : UpdatePhase.idle;
      _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    _timer?.cancel();
    _listener?.dispose();
    super.dispose();
  }
}
