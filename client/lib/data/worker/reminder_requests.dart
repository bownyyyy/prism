part of 'data_worker.dart';

typedef AlarmGeneration = ({String id, String token, int epochMs});
typedef ReminderPlan = ({List<AlarmGeneration> schedule, List<String> cancel});

/// Native receipt state is device-local. Do not sync OS tokens or generate
/// remote object revisions just because the app returned to the foreground.
const _alarmLedger = 'device_alarm_generations';

final class ReconcileReminders extends DataRequest<ReminderPlan> {
  const ReconcileReminders(this.now, this.receipts, {this.force = false});
  final bool force;
  final DateTime now;
  final List<ReminderReceipt> receipts;

  @override
  ReminderPlan _run(_Runtime r) {
    final dao = r.dao;
    final old = dao.meta<Json>(_alarmLedger) ?? const {};
    final next = <String, Object?>{};
    final cancel = <String>[];
    final schedule = <AlarmGeneration>[];
    final delivery = {
      for (final v in receipts)
        if (const {'delivered', 'expired', 'unknown', 'failed'}.contains(v.status)) v.token: v,
    };
    final stamp = now.millisecondsSinceEpoch;
    final legacyChanges = <String, String>{};
    final desired = <String, ({int at, String? token})>{};
    for (final row in dao.sql.select("SELECT * FROM legacy_alarms WHERE status='scheduled'")) {
      final id = row['id']! as String;
      final at = row['at']! as int;
      if (id.startsWith('action:')) {
        final target = dao.head(id.substring(7));
        if (target is! ActionObject ||
            target.done ||
            target.skipped ||
            target.deleted ||
            target.start?.millisecondsSinceEpoch != at) {
          legacyChanges[id] = 'cancelled';
          continue;
        }
      }
      desired[id] = (at: at, token: row['token']! as String);
    }
    final device = dao.deviceId;
    for (final row in dao.sql.select("SELECT id FROM objects_head WHERE type='reminder'")) {
      final id = row['id']! as String;
      final m = dao.head(id);
      final legacy = desired.remove(id);
      if (legacy != null) legacyChanges[id] = 'cancelled';
      if (m is! ReminderObject ||
          m.deleted ||
          m.author != 'user' ||
          m.deviceId != device ||
          !const {'scheduled', 'pending', 'approximate'}.contains(m.status) ||
          dao.hasConflict(id)) {
        continue;
      }
      final at = DateTime.tryParse(m.at ?? '')?.millisecondsSinceEpoch;
      if (at == null) continue;
      if (m.targetId != null) {
        final target = dao.head(m.targetId!);
        if (target == null ||
            target.deleted ||
            target is ActionObject && (target.done || target.skipped)) {
          continue;
        }
      }
      // The native 1.3 Android client registered action:<id> locally,
      // without a reminder object. A new reminder for the same appointment
      // on this device supersedes that registration, even if its time differs.
      if (m.targetId != null) {
        final oldAction = 'action:${m.targetId}';
        if (oldAction != id && desired.remove(oldAction) != null) {
          legacyChanges[oldAction] = 'cancelled';
        }
      }
      if (legacy?.at == at) legacyChanges.remove(id);
      desired[id] = (at: at, token: legacy?.at == at ? legacy?.token : null);
    }
    for (final entry in desired.entries) {
      final id = entry.key, at = entry.value.at;
      if (!PrismIds.isValid(id)) continue;
      final prior = old.mapAt(id);
      final same = prior?['at'] == at && prior?['state'] != 'cancelling';
      final existing = same ? prior!.string('token') : entry.value.token;
      String? token = existing != null && RegExp(r'^[a-zA-Z0-9_-]{1,96}$').hasMatch(existing)
          ? existing
          : null;
      final receipt = delivery[token];
      if (receipt != null && receipt.id == id) {
        next[id] = {
          'at': at,
          'token': token,
          'state': receipt.status,
          'deliveredAt': receipt.epochMs,
        };
        if (entry.value.token != null) legacyChanges[id] = receipt.status;
        continue;
      }
      if (same && const {'delivered', 'unknown', 'failed', 'expired'}.contains(prior!['state'])) {
        next[id] = prior;
        continue;
      }
      if (at <= stamp) {
        // Inside the grace window the OS may still be delivering a previously
        // registered alarm. Never replay a past item on a foreground event.
        if (same && stamp - at < const Duration(minutes: 10).inMilliseconds) {
          next[id] = prior;
        } else if (entry.value.token != null) {
          legacyChanges[id] = 'expired';
        }
        continue;
      }
      token ??= PrismIds.operationId().substring(3);
      next[id] = {'at': at, 'token': token, 'state': same ? prior!['state'] : 'pending'};
      if (force || !same || !const {'scheduled', 'approximate'}.contains(prior!['state'])) {
        schedule.add((id: id, token: token, epochMs: at));
      }
    }
    for (final id in old.keys) {
      if (next.containsKey(id)) continue;
      final prior = old.mapAt(id);
      if (prior == null) continue;
      if (const {'delivered', 'expired', 'unknown', 'failed'}.contains(prior['state'])) {
        // Retain a bounded terminal history for late acknowledgements.
        if (!dao.purged(id) &&
            stamp - (prior.number('at') ?? 0) < const Duration(days: 30).inMilliseconds) {
          final receipt = delivery[prior['token']];
          next[id] = receipt != null && receipt.id == id
              ? {...prior, 'state': receipt.status, 'deliveredAt': receipt.epochMs}
              : prior;
          if (receipt != null && receipt.id == id && receipt.status != prior['state']) {
            legacyChanges[id] = receipt.status;
          }
        }
        continue;
      }
      next[id] = {...prior, 'state': 'cancelling'};
      cancel.add(id);
    }
    if (legacyChanges.isNotEmpty || jsonEncode(old) != jsonEncode(next)) {
      dao.write(() {
        dao.setMeta(_alarmLedger, next);
        for (final MapEntry(key: id, value: state) in legacyChanges.entries) {
          dao.sql.execute('UPDATE legacy_alarms SET status=? WHERE id=?', [state, id]);
        }
        dao.changed('alarms', 'receipt');
      });
    }
    return (schedule: schedule, cancel: cancel);
  }
}

final class RecordAlarmResults extends DataRequest<void> {
  const RecordAlarmResults(this.scheduled, this.cancelled);
  final Map<String, ReminderPrecision> scheduled;
  final Set<String> cancelled;
  @override
  void _run(_Runtime r) {
    final ledger = r.dao.meta<Json>(_alarmLedger);
    if (ledger == null) return;
    var changed = false;
    for (final id in cancelled) {
      if (ledger.mapAt(id)?['state'] != 'cancelling') continue;
      ledger.remove(id);
      changed = true;
    }
    for (final id in ledger.keys) {
      final entry = ledger.mapAt(id)!;
      final precision = scheduled[entry.string('token')];
      if (precision == null ||
          !const {'pending', 'scheduled', 'approximate'}.contains(entry['state'])) {
        continue;
      }
      final state = switch (precision) {
        ReminderPrecision.exact => 'scheduled',
        ReminderPrecision.approximate => 'approximate',
        ReminderPrecision.unavailable => 'pending',
      };
      if (entry['state'] == state) continue;
      ledger[id] = {...entry, 'state': state};
      changed = true;
    }
    if (changed) {
      r.dao.write(() {
        r.dao.setMeta(_alarmLedger, ledger);
        r.dao.changed('alarms', 'receipt');
      });
    }
  }
}

ReminderObject? _onDevice(ReminderObject reminder, Json ledger) {
  final local = ledger.mapAt(reminder.id);
  if (local == null ||
      local['at'] != DateTime.tryParse(reminder.at ?? '')?.millisecondsSinceEpoch) {
    return reminder;
  }
  if (!const {'pending', 'scheduled', 'approximate'}.contains(local['state'])) return null;
  return ReminderObject({
    ...reminder.toJson(),
    'data': {...reminder.data, 'status': local['state']},
  });
}

typedef ImportedAppointment = ({String id, int at});

/// The settings projection excludes token material, titles, and native rows
/// already represented by an editable 2.0 reminder.
final class GetStandaloneAlarms extends DataRequest<List<ImportedAppointment>> {
  const GetStandaloneAlarms(this.now);
  final DateTime now;

  @override
  List<ImportedAppointment> _run(_Runtime r) => [
    for (final row in r.dao.sql.select(
      '''SELECT id,at FROM legacy_alarms AS a WHERE status='scheduled' AND at>?
         AND NOT EXISTS (SELECT 1 FROM objects_head AS h WHERE h.id=a.id AND h.type='reminder')
         ORDER BY at,id''',
      [now.millisecondsSinceEpoch],
    ))
      (id: row['id']! as String, at: row['at']! as int),
  ];
}

final class CancelStandaloneAlarm extends DataRequest<void> {
  const CancelStandaloneAlarm(this.appointment);
  final ImportedAppointment appointment;

  @override
  void _run(_Runtime r) => r.dao.write(() {
    final dao = r.dao;
    if (dao.head(appointment.id) is ReminderObject) throw const StaleRevision();
    dao.sql.execute(
      "UPDATE legacy_alarms SET status='cancelled' WHERE id=? AND at=? AND status='scheduled'",
      [appointment.id, appointment.at],
    );
    if (dao.sql.updatedRows != 1) throw const StaleRevision();
    dao.changed('alarms', 'receipt');
  });
}

/// All mutations above and all draft writes are synchronous SQLCipher
/// transactions on this isolate. This FIFO barrier acknowledges their commits.
final class FlushDrafts extends DataRequest<void> {
  const FlushDrafts();
  @override
  void _run(_Runtime r) {
    if (!r.dao.sql.autocommit) throw StateError('Draft transaction incomplete');
  }
}
