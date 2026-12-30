import 'package:prism_client/domain/widget_snapshot.dart';

enum WidgetLaunchAction { today, write, voice, askAi, notes }

abstract class WidgetBridge {
  const WidgetBridge();
  Future<void> publish(WidgetSnapshot snapshot, {bool dark = false});
  Future<void> setSyncEnabled(bool enabled) async {}
  void setHandlers({
    Future<bool> Function()? backgroundSync,
    Future<void> Function()? zoneChanged,
  }) {}
  Future<void> setCornerVisible(bool enabled);
  Stream<void> get capture;
  Stream<WidgetLaunchAction> get actions => const Stream.empty();
}
