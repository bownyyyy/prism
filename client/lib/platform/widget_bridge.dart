import 'package:prism_client/domain/widget_snapshot.dart';

abstract interface class WidgetBridge {
  Future<void> publish(WidgetSnapshot snapshot, {bool dark = false});
  Future<void> setCornerVisible(bool enabled);
  Stream<void> get capture;
}
