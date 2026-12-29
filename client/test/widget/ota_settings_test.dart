import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/update/update_controller.dart';
import 'package:prism_client/data/update/update_manifest.dart';
import 'package:prism_client/data/update/update_service.dart';
import 'package:prism_client/data/update/update_state.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/features/settings/update_section.dart';
import 'package:prism_client/platform/update_bridge.dart';

import '../unit/ota_fixture.dart';

class _Bridge implements UpdateBridge {
  _Bridge(this.platform, this.dir);
  final Directory dir;
  @override
  final UpdatePlatform platform;
  int healthy = 0, installs = 0, grants = 0, rollbacks = 0;
  bool granted = false;
  @override
  Future<UpdateCapabilities> capabilities() async => UpdateCapabilities(
    updates: dir,
    writable: true,
    installedSignerSha256: signer,
    canRequestInstalls: granted,
    rollbackBuild: BuildVersion.build - 1,
    lastRollbackEvent: 'automatic',
  );
  @override
  Future<void> confirmHealthy() async => healthy++;
  @override
  Future<InstallResult> install(File file, ReleaseAsset asset, int build) async {
    expect(await file.readAsBytes(), packageBytes);
    installs++;
    return granted ? InstallResult.launched : InstallResult.needsPermission;
  }

  @override
  Future<void> openInstallPermissionSettings() async => grants++;
  @override
  Future<void> rollback() async => rollbacks++;
}

class _Preview extends UpdateController {
  _Preview() : super(null) {
    capabilities = UpdateCapabilities(
      updates: Directory('updates'),
      rollbackBuild: BuildVersion.build - 1,
      lastRollbackEvent: 'automatic',
    );
  }
  int rollbacks = 0, checks = 0;
  @override
  Future<void> check({bool quiet = false}) async {
    checks++;
    availableUpdate = ReleaseManifest.parse(jsonEncode(releaseData()));
    asset = availableUpdate!.delta;
    notifyListeners();
  }

  @override
  Future<void> download() async {
    phase = UpdatePhase.downloading;
    progress = const DownloadProgress(3, 6, 1048576);
    notifyListeners();
  }

  @override
  void cancel() {
    phase = UpdatePhase.idle;
    progress = null;
    notifyListeners();
  }

  @override
  Future<void> rollback() async => rollbacks++;
  @override
  Future<void> setMirror(String value) async {
    prefs.setMirror(value);
    notifyListeners();
  }
}

void main() {
  test('healthy first, quiet once across restarts, ignore and manual refresh', () async {
    final dir = await Directory.systemTemp.createTemp('prism-prefs-');
    addTearDown(() => dir.delete(recursive: true));
    final bridge = _Bridge(UpdatePlatform.windows, dir);
    var calls = 0;
    var now = DateTime.utc(2026, 12, 29);
    UpdateController create() {
      final controller = UpdateController(
        bridge,
        now: () => now,
        online: () async => true,
        service: UpdateService(
          transport: () => TestTransport((_, headers) {
            expect(bridge.healthy, isPositive);
            calls++;
            return headers.isEmpty ? manifestReply() : const UpdateResponse(304, Stream.empty());
          }),
        ),
      );
      addTearDown(controller.dispose);
      return controller;
    }

    final first = create();
    await first.start();
    expect(first.availableUpdate, isNotNull);
    expect(first.message, isNull);
    await first.dismiss();
    final next = create();
    await next.start();
    expect(next.availableUpdate, isNull);
    expect(calls, 1);
    now = now.add(const Duration(hours: 24));
    await Future.wait([next.check(quiet: true), next.check(quiet: true)]);
    expect(calls, 2);
    expect(next.availableUpdate, isNull);
    await next.check();
    expect(next.availableUpdate, isNotNull);
    expect(calls, 3);
    await next.setAutoCheck(false);
    now = now.add(const Duration(days: 2));
    await next.check(quiet: true);
    expect(calls, 3);
  });

  for (final platform in UpdatePlatform.values) {
    test('$platform verified handoff, fallback or permission retry', () async {
      final dir = await Directory.systemTemp.createTemp('prism-install-');
      addTearDown(() => dir.delete(recursive: true));
      final bridge = _Bridge(platform, dir);
      final controller = UpdateController(
        bridge,
        online: () async => false,
        service: UpdateService(
          transport: () => TestTransport((uri, headers) {
            if (uri == ReleaseOrigin.latest) return manifestReply();
            return UpdateResponse(
              200,
              Stream.value(uri.path.endsWith('delta.zip') ? [0] : packageBytes),
            );
          }),
        ),
      );
      addTearDown(controller.dispose);
      await controller.start();
      expect(controller.availableUpdate, isNull);
      await controller.check();
      if (platform == UpdatePlatform.windows) {
        expect(controller.asset, isA<WindowsDeltaAsset>());
        await controller.download();
        expect(controller.fallback, isTrue);
        expect(controller.asset, controller.availableUpdate!.installer);
        bridge.granted = true;
      }
      await controller.download();
      expect(controller.verified, isTrue);
      await controller.install();
      if (platform == UpdatePlatform.android) {
        expect(controller.phase, UpdatePhase.permission);
        await controller.openPermission();
        expect(bridge.grants, 1);
        bridge.granted = true;
        await controller.resume();
        expect(bridge.installs, 2);
        expect(controller.phase, UpdatePhase.verified);
      } else {
        expect(bridge.installs, 1);
      }
    });
  }

  Future<_Preview> show(WidgetTester tester, {double width = 960}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 880);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = _Preview();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updateProvider.overrideWith((_) => controller)],
        child: MaterialApp(
          theme: PrismTokens.light().themeData(),
          home: const Scaffold(
            body: MediaQuery(
              data: MediaQueryData(size: Size(390, 880), disableAnimations: true),
              child: SingleChildScrollView(child: UpdateSection()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('a quiet check displays notes and real progress, cancel stays local', (tester) async {
    final controller = await show(tester);
    expect(find.text('关于与更新'), findsOneWidget);
    expect(find.text('确认回退'), findsNothing);
    expect(controller.checks, 0);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 v2.0.1'), findsOneWidget);
    expect(find.text('优化草稿保存'), findsOneWidget);
    expect(find.textContaining('增量包'), findsOneWidget);
    await tester.tap(find.text('下载更新'));
    await tester.pump();
    expect(find.textContaining('50%'), findsOneWidget);
    expect(find.textContaining('1.0 MB/s'), findsOneWidget);
    await tester.tap(find.text('取消下载'));
    await tester.pumpAndSettle();
    expect(find.text('下载更新'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow reduced-motion UI validates mirror prefix and resets it', (tester) async {
    final controller = await show(tester, width: 320);
    await tester.enterText(find.byType(EditableText), 'http://mirror.example');
    await tester.ensureVisible(find.text('保存镜像'));
    await tester.tap(find.text('保存镜像'));
    await tester.pumpAndSettle();
    expect(find.text('请输入有效的 HTTPS 镜像地址。'), findsOneWidget);
    expect(controller.prefs.mirrorUrl, isEmpty);
    await tester.enterText(find.byType(EditableText), 'https://mirror.example/');
    await tester.tap(find.text('保存镜像'));
    await tester.pumpAndSettle();
    expect(controller.prefs.mirrorUrl, 'https://mirror.example/');
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    expect(controller.prefs.mirrorUrl, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rollback banner is passive and a manual rollback requires confirmation', (
    tester,
  ) async {
    final controller = await show(tester);
    expect(find.textContaining('本机资料已保留'), findsOneWidget);
    await tester.tap(find.text('回退到上一版本'));
    await tester.pumpAndSettle();
    expect(controller.rollbacks, 0);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.rollbacks, 0);
    await tester.tap(find.text('回退到上一版本'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认回退'));
    await tester.pumpAndSettle();
    expect(controller.rollbacks, 1);
    expect(tester.takeException(), isNull);
  });
}
