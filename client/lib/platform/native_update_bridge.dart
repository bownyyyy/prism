import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/data/update/update_manifest.dart';
import 'package:prism_client/platform/update_bridge.dart';

final class NativeUpdateBridge implements UpdateBridge {
  NativeUpdateBridge(this._channel, {required this.android});
  final MethodChannel _channel;
  final bool android;

  @override
  UpdatePlatform get platform => android ? UpdatePlatform.android : UpdatePlatform.windows;

  @override
  Future<UpdateCapabilities> capabilities() async {
    final map = await _channel.invokeMapMethod<String, Object?>('update.capabilities');
    final path = map?['updatesDir'];
    if (map == null || path is! String || !p.isAbsolute(path) || p.basename(path) != 'updates') {
      throw const FormatException('Missing update storage');
    }
    return UpdateCapabilities(
      updates: Directory(path),
      appDir: map['appDir'] as String?,
      writable: map['writable'] == true,
      rollbackBuild: map['hasRollback'] == true ? map['rollbackBuild'] as int : null,
      failedDeltaBuild: map['failedDeltaBuild'] as int?,
      lastRollbackEvent: map['lastRollbackEvent'] as String?,
      canRequestInstalls: map['canRequestInstalls'] == true,
      installedSignerSha256: map['installedSignerSha256'] as String?,
      versionCode: android ? map['versionCode'] as int : BuildVersion.build,
    );
  }

  @override
  Future<void> confirmHealthy() =>
      _channel.invokeMethod<void>(android ? 'update.cleanupUpdates' : 'update.confirmHealthy');

  @override
  Future<InstallResult> install(File file, ReleaseAsset asset, int build) async {
    if (build <= BuildVersion.build) return InstallResult.rejected;
    final values = <String, Object>{
      'toBuild': build,
      'expectedSha256': asset.sha256,
      'expectedSize': asset.size,
    };
    if (android) {
      if (asset is! AndroidApkAsset) return InstallResult.rejected;
      final answer = await _channel.invokeMethod<String>('update.verifyAndInstallApk', {
        ...values,
        'apkPath': file.path,
        'expectedSignerSha256': asset.signerSha256,
      });
      return switch (answer) {
        'launched' => InstallResult.launched,
        'needs_permission' => InstallResult.needsPermission,
        _ => InstallResult.rejected,
      };
    }
    // The native bridge defers launching until the existing guarded close
    // path acknowledges that all editors and SQLCipher have shut down.
    if (asset is WindowsDeltaAsset) {
      await _channel.invokeMethod<void>('update.applyDelta', {
        ...values,
        'zipPath': file.path,
        'fromBuild': asset.fromBuild,
        'targetHashesJson': jsonEncode(asset.targetFiles),
      });
    } else if (asset.filename == 'Prism-Setup-x64.exe') {
      await _channel.invokeMethod<void>('update.launchInstaller', {
        ...values,
        'installerPath': file.path,
      });
    } else {
      return InstallResult.rejected;
    }
    return InstallResult.launched;
  }

  @override
  Future<void> openInstallPermissionSettings() =>
      _channel.invokeMethod<void>('update.openInstallPermissionSettings');

  @override
  Future<void> rollback() => _channel.invokeMethod<void>('update.rollback');
}
