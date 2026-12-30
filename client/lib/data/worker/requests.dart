part of 'data_worker.dart';

/// Requests carry data, not closures, SQL strings, ports or platform handles.
sealed class DataRequest<R> {
  const DataRequest();
  FutureOr<R> _run(_Runtime runtime);
}

final class GetObject extends DataRequest<PrismObject?> {
  const GetObject(this.id);
  final String id;
  @override
  PrismObject? _run(_Runtime r) => r.dao.visible(id);
}

final class ListObjects extends DataRequest<List<PrismObject>> {
  const ListObjects(this.type, {this.offset = 0, this.limit = 64});
  final String type;
  final int offset, limit;
  @override
  List<PrismObject> _run(_Runtime r) => r.dao.list(type, limit: limit, offset: offset);
}

final class GetHistory extends DataRequest<List<PrismObject>> {
  const GetHistory(this.id, {this.offset = 0, this.limit = 50});
  final String id;
  final int offset, limit;
  @override
  List<PrismObject> _run(_Runtime r) => r.dao.history(id, offset: offset, limit: limit);
}

final class ListActivities extends DataRequest<List<Activity>> {
  const ListActivities({this.workId, this.limit = 64, this.offset = 0});
  final String? workId;
  final int limit, offset;
  @override
  List<Activity> _run(_Runtime r) => r.dao.activities(workId: workId, offset: offset, limit: limit);
}

final class GetDraft extends DataRequest<Json?> {
  const GetDraft(this.key);
  final String key;
  @override
  Json? _run(_Runtime r) => r.dao.draft(key);
}

final class SaveDraft extends DataRequest<void> {
  const SaveDraft(this.key, this.value);
  final String key;
  final Json? value;
  @override
  void _run(_Runtime r) => r.dao.write(() => r.dao.putDraft(key, value));
}

final class SetPreferences extends DataRequest<void> {
  const SetPreferences(this.fields);
  final Json fields;
  @override
  void _run(_Runtime r) => r.dao.write(() {
    r.dao.setMeta('app_prefs', {...?r.dao.meta<Json>('app_prefs'), ...fields});
    r.dao.changed('app_prefs', 'prefs');
  });
}

final class HydrateToday extends DataRequest<Hydration> {
  const HydrateToday(this.now);
  final DateTime now;
  @override
  Hydration _run(_Runtime r) => r.dao.hydrate(now, r.zone);
}

final class SaveEdits extends DataRequest<List<PrismObject>> {
  const SaveEdits(this.edits, {this.opId, this.consumeDraft});
  final List<Edit> edits;
  final String? opId, consumeDraft;
  @override
  List<PrismObject> _run(_Runtime r) => r.local.save(edits, opId: opId, consumeDraft: consumeDraft);
}

final class Erase extends DataRequest<void> {
  const Erase(this.id, {this.expected});
  final String id;
  final int? expected;
  @override
  void _run(_Runtime r) {
    if (expected != null) {
      final head = r.dao.head(id);
      if (head == null ||
          head.v != expected ||
          !head.softDeleted && !r.dao.policy.ownerVisible(head) ||
          head.softDeleted && r.dao.hasConflict(id)) {
        throw const StaleRevision();
      }
    }
    Purge(r.dao).erase(id);
  }
}

final class ControlWork extends DataRequest<void> {
  const ControlWork(
    this.id,
    this.expected,
    this.action, {
    this.text,
    this.answers,
    this.fromChat = false,
  });
  final String id;
  final int expected;
  final WorkAction action;
  final String? text;
  final Json? answers;
  final bool fromChat;
  @override
  void _run(_Runtime r) {
    r.local.control(id, expected, action, text: text, answers: answers, fromChat: fromChat);
    r._feed?.invalidate(stopping: id);
  }
}

final class GetConflicts extends DataRequest<List<Conflict>> {
  const GetConflicts();
  @override
  List<Conflict> _run(_Runtime r) => [
    for (final row in r.dao.sql.select('SELECT id FROM conflicts ORDER BY detected_at'))
      r.dao.conflict(row['id']! as String)!,
  ];
}

final class ResolveConflict extends DataRequest<PrismObject?> {
  const ResolveConflict(this.id, this.choice, {required this.expectedRemote, this.fields});
  final String id;
  final Resolution choice;
  final int expectedRemote;
  final Json? fields;
  @override
  PrismObject? _run(_Runtime r) =>
      r.local.resolve(id, choice, expectedRemote: expectedRemote, merged: fields);
}

final class FindLocal extends DataRequest<List<SearchHit>> {
  const FindLocal(
    this.query, {
    this.type = 'record',
    this.limit = 32,
    this.offset = 0,
    this.excludeArchived = true,
  });
  final bool excludeArchived;
  final String query;
  final String? type;
  final int limit, offset;
  @override
  List<SearchHit> _run(_Runtime r) => DaoSearch(r.dao.sql).find(
    query,
    type: type,
    excludeArchived: excludeArchived,
    limit: limit,
    offset: offset,
    visible: (id) => r.dao.visible(id) != null,
  );
}

final class GetNeighborhood extends DataRequest<Neighborhood> {
  const GetNeighborhood(this.id, {this.offset = 0});
  final String id;
  final int offset;
  @override
  Neighborhood _run(_Runtime r) => r.dao.neighborhood(id, offset: offset);
}

final class AssistantAccess extends DataRequest<bool> {
  const AssistantAccess(this.id, {this.write = false, this.background = false, this.tool});
  final String id;
  final bool write, background;
  final String? tool;
  @override
  bool _run(_Runtime r) =>
      !r.dao.privacyPending &&
      r.dao.policy.allows(r.dao.visible(id), write: write, background: background, tool: tool);
}

final class TrialSchedule extends DataRequest<List<PlanSlot>> {
  const TrialSchedule(this.date, this.now);
  final String date;
  final DateTime now;
  @override
  List<PlanSlot> _run(_Runtime r) =>
      SchedulePlanner.preview(r.dao.unfinishedActions(), date: date, now: now, zone: r.zone);
}

final class AdoptSchedule extends DataRequest<List<PrismObject>> {
  const AdoptSchedule(this.slots, {this.proposal});
  final List<PlanSlot> slots;
  final SourceRef? proposal;
  @override
  List<PrismObject> _run(_Runtime r) => r.local.adopt(slots, proposal: proposal);
}

final class UndoSchedule extends DataRequest<void> {
  const UndoSchedule(this.receipt, {this.proposal});
  final AdoptionReceipt receipt;
  final SourceRef? proposal;
  @override
  void _run(_Runtime r) => r.local.undoSchedule(receipt, proposal: proposal);
}

/// Update the clock used for projections and new writes without reopening the vault.
final class SetZone extends DataRequest<void> {
  const SetZone(this.zone);
  final String? zone;

  @override
  void _run(_Runtime r) {
    if (r.zone != zone) r.local = LocalStore(r.dao, zone: zone);
  }
}

final class GetWidgetSnapshot extends DataRequest<WidgetSnapshot> {
  const GetWidgetSnapshot(
    this.now, {
    this.theme = WidgetSnapshot.defaultTheme,
    this.accent = WidgetSnapshot.defaultAccent,
  });
  final DateTime now;
  final String theme, accent;
  @override
  WidgetSnapshot _run(_Runtime r) => WidgetSnapshot.today(
    r.dao.rebuilding || r.dao.hasConflict('policy')
        ? const []
        : r.dao.widgetCandidates().where(
            (o) => !r.dao.hasConflict(o.id) && r.dao.policy.canProject(o),
          ),
    now: now,
    zone: r.zone,
    theme: theme,
    accent: accent,
  );
}

typedef LibraryStatus = ({
  String deviceId,
  String? serverUrl,
  bool paired,
  bool online,
  int cursor,
  int pending,
  String purgeAfter,
  bool rebuilding,
  String? migratedAt,
  bool bot,
  Json? semantic,
});

final class GetStatus extends DataRequest<LibraryStatus> {
  const GetStatus();
  @override
  LibraryStatus _run(_Runtime r) => (
    deviceId: r.dao.deviceId,
    serverUrl: r.dao.meta<String>('server_url'),
    paired: r._api != null,
    online: r._engine?.online ?? false,
    cursor: r.dao.cursor,
    pending: r.dao.pending,
    purgeAfter: r.dao.purgeAfter,
    rebuilding: r.dao.rebuilding,
    migratedAt: r.dao.meta<String>('legacy_migrated_at'),
    bot: r.dao.meta<bool>('bot') ?? false,
    semantic: r.dao.meta<Json>('semantic'),
  );
}

final class GetImportedAlarms extends DataRequest<List<ReminderReceipt>> {
  const GetImportedAlarms();
  @override
  List<ReminderReceipt> _run(_Runtime r) => [
    for (final a in r.dao.sql.select(
      "SELECT * FROM legacy_alarms WHERE status='scheduled' AND at>? ORDER BY at",
      [DateTime.now().millisecondsSinceEpoch],
    ))
      (
        id: a['id']! as String,
        token: a['token']! as String,
        epochMs: a['at']! as int,
        status: a['status']! as String,
      ),
  ];
}

final class PairDevice extends DataRequest<String> {
  const PairDevice(this.url, this.code, this.name);
  final String url, code, name;
  @override
  Future<String> _run(_Runtime r) => r.pair(url, code, name);
}

final class SyncLibrary extends DataRequest<void> {
  const SyncLibrary();
  @override
  Future<void> _run(_Runtime r) => r.sync();
}

final class SetForeground extends DataRequest<void> {
  const SetForeground(this.active, {this.backgroundSync = false});
  final bool active, backgroundSync;

  Duration? get syncInterval => active
      ? const Duration(seconds: 10)
      : backgroundSync
      ? const Duration(minutes: 15)
      : null;

  @override
  void _run(_Runtime r) => r.foreground(this);
}

final class Recall extends DataRequest<RecallResult> {
  const Recall(this.query);
  final String query;
  @override
  Future<RecallResult> _run(_Runtime r) => r.recall(query);
}

final class GetMedia extends DataRequest<MediaResult> {
  const GetMedia(this.id, this.v);
  final String id;
  final int v;
  @override
  Future<MediaResult> _run(_Runtime r) => r.media(id, v);
}

final class Compute extends DataRequest<Object?> {
  const Compute(this.id, this.version, this.args);
  final String id;
  final int version;
  final Object? args;
  @override
  Future<Object?> _run(_Runtime r) => r.compute(id, version, args);
}

final class CreateInvite extends DataRequest<Invite> {
  const CreateInvite();
  @override
  Future<Invite> _run(_Runtime r) => r.api.invite();
}

final class ListDevices extends DataRequest<List<Device>> {
  const ListDevices();
  @override
  Future<List<Device>> _run(_Runtime r) => r.api.devices();
}

final class RevokeDevice extends DataRequest<bool> {
  const RevokeDevice(this.id);
  final String id;
  @override
  Future<bool> _run(_Runtime r) => r.api.revoke(id);
}
