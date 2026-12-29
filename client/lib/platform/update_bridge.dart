import 'dart:io';

import 'package:prism_client/data/update/update_manifest.dart';

class UpdateCapabilities {
  const UpdateCapabilities({
    required this.updates,
    this.appDir,
    this.writable = false,
    this.rollbackBuild,
    this.failedDeltaBuild,
    this.lastRollbackEvent,
    this.canRequestInstalls = false,
    this.installedSignerSha256,
    this.versionCode = BuildVersion.build,
  });
  final Directory updates;
  final String? appDir, lastRollbackEvent, installedSignerSha256;
  final bool writable, canRequestInstalls;
  final int? rollbackBuild, failedDeltaBuild;
  final int versionCode;
}

enum InstallResult { launched, needsPermission, rejected }

abstract interface class UpdateBridge {
  UpdatePlatform get platform;
  Future<UpdateCapabilities> capabilities();
  Future<void> confirmHealthy();
  Future<InstallResult> install(File file, ReleaseAsset asset, int build);
  Future<void> openInstallPermissionSettings();
  Future<void> rollback();
}
