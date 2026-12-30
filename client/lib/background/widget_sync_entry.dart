import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/platform/platform_bridge.dart';

typedef WidgetAppearance = ({bool dark, String theme, String accent});

/// No UI subscriptions, migration or live feed. The native worker owns the
/// vault lease until this future completes, including isolate shutdown.
Future<void> runWidgetBackgroundSync(
  PlatformBridge host, {
  required WidgetAppearance Function(Json prefs) appearance,
  PrismClock? clock,
  bool allowLoopback = false,
}) async {
  String? zoneId = clock?.zoneId;
  if (clock == null) {
    String? raw;
    try {
      raw = await host.localTimeZone().timeout(const Duration(seconds: 2));
    } catch (_) {
      // Older hosts or isolated tests may omit device.timeZone.
    }
    zoneId = PrismClock.resolveZoneId(raw);
  }
  final activeClock = clock ?? PrismClock(zoneId: zoneId);
  final worker = await DataWorker.openPlatform(
    host,
    projection: Projection.android,
    zone: zoneId,
    allowLoopback: allowLoopback,
    importLegacy: false,
  );
  try {
    if (!(await worker.send(const GetStatus())).paired) return;
    try {
      await worker.send(const SyncLibrary()).timeout(const Duration(seconds: 20));
    } finally {
      // Even a partial sync can have committed a deletion or revocation.
      final style = appearance(worker.boot.prefs);
      final snapshot = await worker.send(
        GetWidgetSnapshot(activeClock.now, theme: style.theme, accent: style.accent),
      );
      await host.widget.publish(snapshot, dark: style.dark);
    }
  } finally {
    await worker.close();
  }
}
