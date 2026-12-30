import 'dart:async';

import 'package:flutter/material.dart' show Brightness, ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/background/widget_sync_entry.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/widget_snapshot.dart';
import 'package:prism_client/platform/reminder_bridge.dart';
import 'package:prism_client/platform/widget_bridge.dart';
import 'package:prism_client/state/session.dart';

final standaloneAlarmsProvider =
    StateNotifierProvider.autoDispose<
      ProjectionReader<List<ImportedAppointment>>,
      AsyncValue<List<ImportedAppointment>>
    >((ref) {
      final clock = ref.watch(clockProvider);
      return ProjectionReader(
        ref.watch(libraryProvider),
        () => GetStandaloneAlarms(clock.now),
        const {'reminder', 'receipt', 'sync'},
        interval: const Duration(minutes: 1),
      );
    });

final reminderStateProvider = StateNotifierProvider<ReminderReconciler, ReminderPrecision>(
  (ref) => ReminderReconciler(
    ref.watch(libraryProvider),
    ref.watch(platformProvider).reminders,
    ref.watch(clockProvider),
  ),
);

/// One serial queue for initial sync, OS resume and changes from either device.
/// Register the stable generation in SQLCipher before handing it to the OS.
class ReminderReconciler extends StateNotifier<ReminderPrecision> {
  ReminderReconciler(this.library, this.bridge, this.clock) : super(ReminderPrecision.unavailable);
  final Library library;
  final ReminderBridge bridge;
  final PrismClock clock;
  Future<void>? _current;
  bool _pending = false, _permission = false, _force = false;
  ReminderPrecision? _lastPermission;

  Future<void> refresh({bool requestPermission = false, bool force = false}) {
    _force |= force || requestPermission;
    _pending = true;
    _permission |= requestPermission;
    return _current ??= _run().whenComplete(() => _current = null);
  }

  Future<void> _run() async {
    while (_pending && mounted) {
      _pending = false;
      final ask = _permission;
      final force = _force;
      _force = false;
      _permission = false;
      try {
        var precision = await bridge.precision(requestPermission: ask);
        final receipts = await bridge.receipts();
        final plan = await library.request(
          ReconcileReminders(clock.now, receipts, force: force || _lastPermission != precision),
        );
        _lastPermission = precision;
        if (!mounted) return;
        final scheduled = <String, ReminderPrecision>{};
        final cancelled = <String>{};
        for (final id in plan.cancel) {
          try {
            await bridge.cancel(id);
            cancelled.add(id);
          } catch (_) {
            precision = ReminderPrecision.unavailable;
          }
        }
        for (final alarm in plan.schedule) {
          if (!mounted || _pending) break;
          ReminderPrecision actual;
          try {
            actual = await bridge.schedule(alarm.id, alarm.token, alarm.epochMs);
          } catch (_) {
            actual = ReminderPrecision.unavailable;
          }
          scheduled[alarm.token] = actual;
          if (actual.index > precision.index) precision = actual;
        }
        if (scheduled.isNotEmpty || cancelled.isNotEmpty) {
          await library.request(RecordAlarmResults(scheduled, cancelled));
        }
        if (mounted) state = precision;
      } catch (_) {
        if (mounted) state = ReminderPrecision.unavailable;
      }
    }
  }
}

WidgetAppearance widgetAppearance(Appearance prefs, Brightness system) {
  final dark =
      prefs.mode == ThemeMode.dark || prefs.mode == ThemeMode.system && system == Brightness.dark;
  final color = prefs.accent.resolve(dark ? Brightness.dark : Brightness.light).accent;
  final hex = (color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase();
  return (dark: dark, theme: prefs.mode.name, accent: '#$hex');
}

class WidgetPublisher {
  WidgetPublisher(this.library, this.widget, this.clock);
  final Library library;
  final WidgetBridge widget;
  PrismClock clock;
  bool _published = false;
  Future<void>? _active;
  bool _pending = false, _disposed = false, _dark = false;
  String _theme = WidgetSnapshot.defaultTheme, _accent = WidgetSnapshot.defaultAccent;
  void dispose() => _disposed = true;

  Future<void> refresh({
    required bool dark,
    String theme = WidgetSnapshot.defaultTheme,
    String accent = WidgetSnapshot.defaultAccent,
  }) {
    if (_disposed) return Future.value();
    _pending = true;
    _dark = dark;
    _theme = theme;
    _accent = accent;
    return _active ??= _drain();
  }

  Future<bool> flush({Duration timeout = const Duration(seconds: 2)}) async {
    try {
      await _active?.timeout(timeout);
      return _published && !_disposed;
    } on TimeoutException {
      return false;
    }
  }

  Future<void> _drain() async {
    try {
      while (_pending && !_disposed) {
        _pending = false;
        _published = false;
        final now = clock.utcNow;
        WidgetSnapshot snapshot;
        var loaded = false;
        try {
          snapshot = await library.request(GetWidgetSnapshot(now, theme: _theme, accent: _accent));
          loaded = true;
        } catch (_) {
          snapshot = WidgetSnapshot.today(
            const [],
            now: now,
            zone: clock.zoneId,
            theme: _theme,
            accent: _accent,
          );
        }
        if (_disposed || _pending) continue;
        try {
          await widget.publish(snapshot, dark: _dark);
          _published = loaded;
        } catch (_) {
          // A detached launcher or OS widget is not a vault failure.
        }
      }
    } finally {
      _active = null;
    }
  }
}
