import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/data/update/update_manifest.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/platform/update_bridge.dart';

import 'ota_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bus = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final manifest = ReleaseManifest.parse(jsonEncode(releaseData()));
  final updates = p.absolute('build', 'test-profile', 'updates');
  File staged(ReleaseAsset asset) => File(p.join(updates, 'staging', asset.filename));

  test(
    'Windows sends the independently validated target map and immutable package identity',
    () async {
      final host = WindowsHost(qa: 'test');
      final calls = <MethodCall>[];
      bus.setMockMethodCallHandler(host.channel, (call) async {
        calls.add(call);
        if (call.method == 'update.capabilities') {
          return {
            'updatesDir': updates,
            'writable': true,
            'hasRollback': true,
            'rollbackBuild': BuildVersion.build - 1,
            'lastRollbackEvent': 'automatic',
            'failedDeltaBuild': manifest.build,
          };
        }
        return null;
      });
      await host.update.confirmHealthy();
      final caps = await host.update.capabilities();
      expect(caps.rollbackBuild, BuildVersion.build - 1);
      expect(caps.lastRollbackEvent, 'automatic');
      expect(caps.failedDeltaBuild, manifest.build);
      final delta = manifest.delta!;
      await host.update.install(staged(delta), delta, manifest.build);
      expect(calls.last.arguments, {
        'zipPath': staged(delta).path,
        'fromBuild': BuildVersion.build,
        'toBuild': manifest.build,
        'expectedSize': delta.size,
        'expectedSha256': delta.sha256,
        'targetHashesJson': jsonEncode(delta.targetFiles),
      });
      await host.update.install(staged(manifest.installer), manifest.installer, manifest.build);
      expect(calls.last.arguments, {
        'installerPath': staged(manifest.installer).path,
        'toBuild': manifest.build,
        'expectedSize': manifest.installer.size,
        'expectedSha256': manifest.installer.sha256,
      });
      await host.update.rollback();
      expect(calls.map((call) => call.method), [
        'update.confirmHealthy',
        'update.capabilities',
        'update.applyDelta',
        'update.launchInstaller',
        'update.rollback',
      ]);
    },
  );

  test(
    'Android uses no-backup storage, validates installer answers and never forwards downgrades',
    () async {
      final host = AndroidHost(qa: 'test');
      final calls = <MethodCall>[];
      var result = 'needs_permission';
      bus.setMockMethodCallHandler(host.channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'update.capabilities' => {
            'updatesDir': updates,
            'versionCode': BuildVersion.build,
            'installedSignerSha256': signer,
            'canRequestInstalls': false,
          },
          'update.verifyAndInstallApk' => result,
          _ => null,
        };
      });
      await host.update.confirmHealthy();
      expect(calls.single.method, 'update.cleanupUpdates');
      final caps = await host.update.capabilities();
      expect(caps.updates.path, updates);
      expect(caps.installedSignerSha256, signer);
      expect(caps.canRequestInstalls, isFalse);
      final apk = manifest.apk;
      final file = staged(apk);
      expect(await host.update.install(file, apk, BuildVersion.build), InstallResult.rejected);
      expect(
        await host.update.install(file, manifest.installer, manifest.build),
        InstallResult.rejected,
      );
      expect(calls, hasLength(2));
      expect(await host.update.install(file, apk, manifest.build), InstallResult.needsPermission);
      expect(calls.last.arguments, {
        'apkPath': file.path,
        'expectedSha256': apk.sha256,
        'expectedSize': apk.size,
        'expectedSignerSha256': signer,
        'toBuild': manifest.build,
      });
      await host.update.openInstallPermissionSettings();
      expect(calls.last.method, 'update.openInstallPermissionSettings');
      result = 'unknown';
      expect(await host.update.install(file, apk, manifest.build), InstallResult.rejected);
      result = 'launched';
      expect(await host.update.install(file, apk, manifest.build), InstallResult.launched);
    },
  );
}
