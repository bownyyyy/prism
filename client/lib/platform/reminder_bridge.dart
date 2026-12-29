enum ReminderPrecision { exact, approximate, unavailable }

typedef ReminderReceipt = ({String id, String token, int epochMs, String status});

/// Intentionally no note title or content in the OS alarm payload.
abstract interface class ReminderBridge {
  Future<ReminderPrecision> precision({bool requestPermission = false});
  Future<ReminderPrecision> schedule(String id, String token, int epochMs);
  Future<void> cancel(String id);
  Future<List<ReminderReceipt>> receipts();
}
