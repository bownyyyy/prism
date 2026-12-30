import 'package:prism_client/platform/reminder_bridge.dart';
import 'package:prism_client/platform/update_bridge.dart';
import 'package:prism_client/platform/vault_key_bridge.dart';
import 'package:prism_client/platform/voice_bridge.dart';
import 'package:prism_client/platform/widget_bridge.dart';
import 'package:prism_client/platform/window_bridge.dart';

abstract interface class PlatformBridge {
  VaultKeyBridge get vault;
  WindowBridge? get window;
  ReminderBridge get reminders;
  WidgetBridge get widget;
  AudioCapture get audio;
  Future<void> setFlagSecure(bool enabled);
  Future<String?> localTimeZone();
  Future<String> privateDirectory();
  Future<String?> legacyVaultPath();
  Stream<({String? text, List<Uri> files})> get sharedContent;
}

abstract interface class UpdatablePlatform implements PlatformBridge {
  UpdateBridge get update;
}
