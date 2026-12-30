import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/domain/widget_snapshot.dart';
import 'package:prism_client/platform/native_update_bridge.dart';
import 'package:prism_client/platform/platform_bridge.dart';
import 'package:prism_client/platform/reminder_bridge.dart';
import 'package:prism_client/platform/update_bridge.dart';
import 'package:prism_client/platform/vault_key_bridge.dart';
import 'package:prism_client/platform/voice_bridge.dart';
import 'package:prism_client/platform/widget_bridge.dart';
import 'package:prism_client/platform/window_bridge.dart';

typedef SharedContent = ({String? text, List<Uri> files});

/// Each native host owns its profile directory. Both sides reject a normal
/// user vault when QA was requested without an explicit synthetic source.
sealed class ClientHost implements UpdatablePlatform {
  factory ClientHost({String? qa, String? legacyVault, bool benchmark = false}) =>
      Platform.isAndroid
      ? AndroidHost(qa: qa, legacyVault: legacyVault, benchmark: benchmark)
      : WindowsHost(qa: qa, legacyVault: legacyVault, benchmark: benchmark);

  ClientHost._(this.channel, this.qa, this._source, this.benchmark) {
    if (qa != null && !RegExp(r'^[a-zA-Z0-9_-]{1,96}$').hasMatch(qa!)) {
      throw ArgumentError('Invalid QA profile');
    }
    if (_source != null && (qa == null || !p.isAbsolute(_source))) {
      throw ArgumentError('An explicit source requires an isolated QA profile');
    }
  }
  final String? qa, _source;
  final bool benchmark;
  final MethodChannel channel;
  @override
  late final UpdateBridge update = NativeUpdateBridge(channel, android: this is AndroidHost);
  @override
  late final VaultKeyBridge vault = _ProfileKey(this);
  @override
  late final NativeAudioCapture audio = NativeAudioCapture(channel);
  late final _reminders = _Reminders(channel);
  @override
  ReminderBridge get reminders => _reminders;
  @override
  late final WidgetBridge widget = _WidgetHost(
    channel,
    captures,
    widgetActions,
    android: this is AndroidHost,
  );
  Stream<void> get captures => const Stream.empty();
  Stream<WidgetLaunchAction> get widgetActions => const Stream.empty();
  @override
  ClientWindow? get window => null;
  @override
  Stream<SharedContent> get sharedContent => const Stream.empty();

  late final Future<String> _directory = _getDirectory();
  Future<String> _getDirectory() async {
    final dir = await channel.invokeMethod<String>('storage.privateDirectory');
    if (dir == null || !p.isAbsolute(dir)) throw StateError('Private directory unavailable');
    if (this is WindowsHost &&
        qa != null &&
        (p.basename(dir) != qa || p.basename(p.dirname(dir)) != 'PrismNext-QA')) {
      throw StateError('Mismatched QA profile');
    }
    return dir;
  }

  @override
  Future<String?> localTimeZone() => channel.invokeMethod<String>('device.timeZone');
  @override
  Future<String> privateDirectory() => _directory;
  @override
  Future<void> setFlagSecure(bool enabled) async {}
  Future<void> markInteractive(int vsync, int frameNumber) async {
    if (qa != null && benchmark) {
      await channel.invokeMethod<void>('qa.ready', {'vsync': vsync, 'frame': frameNumber});
    }
  }
}

final class WindowsHost extends ClientHost {
  WindowsHost({String? qa, String? legacyVault, bool benchmark = false})
    : super._(const MethodChannel('app.prism.next/windows'), qa, legacyVault, benchmark);
  @override
  late final ClientWindow window = ClientWindow(channel);

  @override
  Future<String?> legacyVaultPath() async {
    if (qa != null) return _source;
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) return null;
    return p.join(local, 'Prism', 'generation-1', 'prism.sqlite');
  }
}

final class AndroidHost extends ClientHost {
  AndroidHost({String? qa, String? legacyVault, bool benchmark = false})
    : super._(
        const MethodChannel('app.prism.next/android'),
        qa ?? (appFlavor == 'qa' ? 'android' : null),
        legacyVault,
        benchmark,
      );

  // One subscription to the native channel. All listeners attach in the same
  // turn, before the platform's buffered cold-launch events can be dispatched.
  late final Stream<Map<Object?, Object?>> _events = const EventChannel(
    'app.prism.next/android/intents',
  ).receiveBroadcastStream().where((e) => e is Map).cast<Map<Object?, Object?>>();
  @override
  Stream<void> get captures => _events.where((e) => e['capture'] == true).map((_) {});
  @override
  Stream<WidgetLaunchAction> get widgetActions => _events
      .where((event) => event['type'] == 'widget_action')
      .map(
        (event) => switch (event['action']) {
          'today' => WidgetLaunchAction.today,
          'write' => WidgetLaunchAction.write,
          'voice' => WidgetLaunchAction.voice,
          'ask_ai' => WidgetLaunchAction.askAi,
          'notes' => WidgetLaunchAction.notes,
          _ => null,
        },
      )
      .where((action) => action != null)
      .cast<WidgetLaunchAction>();
  @override
  Stream<SharedContent> get sharedContent => _events
      .where((e) => e['type'] == 'share')
      .map(
        (e) => (
          text: e['text'] as String?,
          files: [
            for (final path in (e['files'] as List<Object?>? ?? const []).whereType<String>())
              if (p.isAbsolute(path) && p.basename(p.dirname(path)) == 'shared_inbox')
                Uri.file(path),
          ],
        ),
      );

  @override
  Future<String?> legacyVaultPath() {
    if (qa != null || appFlavor == 'qa') return Future.value(_source);
    return channel.invokeMethod<String>('storage.legacyVaultPath');
  }

  @override
  Future<void> setFlagSecure(bool enabled) =>
      channel.invokeMethod<void>('security.setFlagSecure', enabled);
  bool get requestingPermission => audio.starting || _reminders.requesting;

  Future<void> setWindowTheme({required bool dark}) async {
    try {
      await channel.invokeMethod<void>('window.setTheme', dark);
    } on MissingPluginException {
      // Older hosts still receive MaterialApp's application switcher color.
    } on PlatformException {
      // A window may be detached while the activity is being recreated.
    }
  }

  Future<void> consumeFiles(List<Uri> files) =>
      channel.invokeMethod<void>('storage.consumeShare', files.map((u) => u.toFilePath()).toList());
}

final class _ProfileKey implements VaultKeyBridge {
  _ProfileKey(this.host);
  final ClientHost host;
  Future<Uint8List> _bytes(String method, Object? argument) async {
    final value = await host.channel.invokeMethod<Uint8List>(method, argument);
    if (value == null || value.isEmpty) throw StateError('Device vault unavailable');
    // Android engine messages can be unmodifiable views. DataWorker takes
    // ownership of mutable buffers and scrubs them immediately after transfer.
    final owned = Uint8List.fromList(value);
    try {
      value.fillRange(0, value.length, 0);
    } on UnsupportedError {
      // Platform-owned read-only memory expires with this method result.
    }
    return owned;
  }

  @override
  Future<Uint8List> getOrCreateMasterKey(String alias) async {
    if (host is AndroidHost) return _bytes('keystore.getOrCreateMasterKey', alias);
    final root = Directory(await host.privateDirectory());
    await root.create(recursive: true);
    final entropy = utf8.encode(alias);
    final db = File(p.join(root.path, 'prism_v2.sqlite'));
    final file = File(p.join(root.path, 'vault.dpapi'));
    final lock = await File(p.join(root.path, 'vault.lock')).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      if (await file.exists()) return await unprotect(await file.readAsBytes(), entropy);
      if (await db.exists()) throw StateError('Missing device key');
      final random = Random.secure();
      final key = Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
      try {
        final tmp = File('${file.path}.new');
        await tmp.writeAsBytes(await protect(key, entropy), flush: true);
        await tmp.rename(file.path);
        return key;
      } catch (_) {
        key.fillRange(0, key.length, 0);
        rethrow;
      }
    } finally {
      await lock.close();
    }
  }

  @override
  Future<Uint8List> protect(Uint8List bytes, Uint8List entropy) =>
      _bytes('dpapi.protect', {'bytes': bytes, 'entropy': entropy});
  @override
  Future<Uint8List> unprotect(Uint8List payload, Uint8List entropy) =>
      _bytes('dpapi.unprotect', {'payload': payload, 'entropy': entropy});
  @override
  Future<Uint8List> unwrapLegacyKey() => _bytes('keystore.unwrapLegacyKey', null);
}

final class ClientWindow implements WindowBridge {
  ClientWindow(this.channel);
  final MethodChannel channel;
  @override
  late final Stream<WindowIntent> intents = const EventChannel('app.prism.next/windows/events')
      .receiveBroadcastStream()
      .map(
        (e) => e == 'timeChange'
            ? WindowIntent.timeChanged
            : WindowIntent.values.where((v) => v.name == e).firstOrNull,
      )
      .where((e) => e != null)
      .cast<WindowIntent>();
  @override
  Future<void> minimize() => channel.invokeMethod<void>('window.minimize');
  @override
  Future<bool> isMaximized() async =>
      await channel.invokeMethod<bool>('window.isMaximized') ?? false;
  @override
  Future<void> toggleMaximize() => channel.invokeMethod<void>('window.toggleMaximize');
  @override
  Future<void> startDrag() => channel.invokeMethod<void>('window.startDrag');
  @override
  Future<void> close() => channel.invokeMethod<void>('window.close');
  Future<void> requestClose() => channel.invokeMethod<void>('window.requestClose');
  Future<void> cancelExit() => channel.invokeMethod<void>('window.cancelExit');
  Future<void> setTitleBarRects(List<int> maximize, List<int> drag) =>
      channel.invokeMethod<void>('window.setTitleBarRects', {'maximize': maximize, 'drag': drag});
  @override
  Future<void> setPrivacyPreview(bool enabled) =>
      channel.invokeMethod<void>('window.setPrivacyPreview', enabled);
  @override
  Future<void> setTrayEnabled(bool enabled) =>
      channel.invokeMethod<void>('window.setTrayEnabled', enabled);
}

final class NativeAudioCapture implements AudioCapture {
  NativeAudioCapture(this.channel);
  bool starting = false;
  final MethodChannel channel;
  late final _events = EventChannel('${channel.name}/audio');

  AudioFailure _map(Object error) => switch (error) {
    PlatformException(code: 'permission_denied') => AudioFailure.permission,
    PlatformException(code: 'cancelled' || 'interrupted') => AudioFailure.interrupted,
    _ => AudioFailure.unavailable,
  };

  @override
  Stream<PcmFrame> get frames => _events
      .receiveBroadcastStream()
      .map((value) {
        if (value case {
          'pcm': final Uint8List pcm,
          'decibels': final double level,
        } when pcm.length == 1280 && level.isFinite) {
          return (pcm: pcm, decibels: level);
        }
        throw AudioFailure.unavailable;
      })
      .handleError((Object e) => throw _map(e));

  @override
  Future<void> start() async {
    starting = true;
    try {
      await channel.invokeMethod<void>('audio.start');
    } catch (e) {
      throw _map(e);
    } finally {
      starting = false;
    }
  }

  @override
  Future<void> stop() => channel.invokeMethod<void>('audio.stop');
}

final class _Reminders implements ReminderBridge {
  _Reminders(this.channel);
  bool requesting = false;
  final MethodChannel channel;
  ReminderPrecision _precision(String? raw) =>
      ReminderPrecision.values.where((v) => v.name == raw).firstOrNull ??
      ReminderPrecision.unavailable;
  @override
  Future<ReminderPrecision> precision({bool requestPermission = false}) async {
    if (requestPermission) requesting = true;
    try {
      return _precision(
        await channel.invokeMethod<String>('reminders.precision', requestPermission),
      );
    } finally {
      if (requestPermission) requesting = false;
    }
  }

  @override
  Future<ReminderPrecision> schedule(String id, String token, int epochMs) async => _precision(
    await channel.invokeMethod<String>('reminders.schedule', {
      'id': id,
      'token': token,
      'epochMs': epochMs,
    }),
  );
  @override
  Future<void> cancel(String id) => channel.invokeMethod<void>('reminders.cancel', {'id': id});
  @override
  Future<List<ReminderReceipt>> receipts() async {
    final list = await channel.invokeListMethod<Object?>('reminders.receipts');
    return [
      for (final item in list ?? const [])
        if (item case {
          'id': final String id,
          'token': final String token,
          'deliveredAt': final int at,
          'status': final String status,
        })
          (id: id, token: token, epochMs: at, status: status),
    ];
  }
}

final class _WidgetHost extends WidgetBridge {
  const _WidgetHost(this.channel, this.capture, this.actions, {required this.android});
  final MethodChannel channel;
  final bool android;
  @override
  final Stream<void> capture;
  @override
  final Stream<WidgetLaunchAction> actions;
  @override
  void setHandlers({
    Future<bool> Function()? backgroundSync,
    Future<void> Function()? zoneChanged,
  }) {
    if (!android) return;
    if (backgroundSync == null && zoneChanged == null) {
      channel.setMethodCallHandler(null);
      return;
    }
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'widget.backgroundSync':
          return await backgroundSync?.call() ?? false;
        case 'device.timeZoneChanged':
          await zoneChanged?.call();
          return null;
        default:
          throw MissingPluginException();
      }
    });
  }

  @override
  Future<void> publish(WidgetSnapshot snapshot, {bool dark = false}) =>
      channel.invokeMethod<void>('widget.publish', {
        // The Windows corner has a title-only, two-row contract. Do not
        // forward an Android note excerpt to a host that cannot render it.
        'snapshot': jsonEncode(
          android ? snapshot.toJson() : {...snapshot.agendaJson(limit: 2), 'dark': dark},
        ),
        'dark': dark,
      });
  @override
  Future<void> setSyncEnabled(bool enabled) async {
    if (android) await channel.invokeMethod<void>('widget.setSyncEnabled', enabled);
  }

  @override
  Future<void> setCornerVisible(bool enabled) =>
      channel.invokeMethod<void>('widget.setCornerVisible', enabled);
}
