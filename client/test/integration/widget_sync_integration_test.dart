import 'dart:convert';
import 'dart:typed_data';

import 'package:prism_client/background/widget_sync_entry.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/widget_snapshot.dart';
import 'package:prism_client/platform/platform_bridge.dart';
import 'package:prism_client/platform/vault_key_bridge.dart';
import 'package:prism_client/platform/widget_bridge.dart';
import 'package:test/test.dart';

import '../helpers/loopback_core.dart';
import '../helpers/vault.dart';

/// Expose exactly the three host calls used between engine start and completion.
class _HeadlessHost extends WidgetBridge implements PlatformBridge, VaultKeyBridge {
  _HeadlessHost(this.profile);
  final TestVault profile;
  final published = <WidgetSnapshot>[];

  @override
  WidgetBridge get widget => this;
  @override
  VaultKeyBridge get vault => this;
  @override
  Future<String> privateDirectory() async => profile.folder.absolute.path;
  @override
  Future<Uint8List> getOrCreateMasterKey(String alias) async => profile.copyKey();
  @override
  Future<void> publish(WidgetSnapshot snapshot, {bool dark = false}) async {
    expect(dark, isTrue);
    published.add(snapshot);
  }

  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('Unexpected headless call');
}

void main() {
  test('a cold heads-only device refreshes all schedule sources and revocations', () async {
    final core = await LoopbackCore.start(false);
    final desktop = TestVault(), phone = TestVault();
    addTearDown(desktop.dispose);
    addTearDown(phone.dispose);
    final now = DateTime.utc(2099, 1, 2, 8);
    final clock = PrismClock(now: () => now, zoneId: 'UTC');
    final host = _HeadlessHost(phone);
    Future<void> wake() => runWidgetBackgroundSync(
      host,
      clock: clock,
      allowLoopback: true,
      appearance: (prefs) => (
        dark: prefs['mode'] == 'dark',
        theme: prefs['mode']! as String,
        accent: prefs['accent']! as String,
      ),
    );
    // A wake racing unpair must close the vault without publishing.
    await wake();
    expect(host.published, isEmpty);
    final a = await DataWorker.open(
      path: desktop.path,
      key: desktop.copyKey(),
      zone: 'UTC',
      allowLoopback: true,
    );
    addTearDown(a.close);
    await a.send(PairDevice(core.origin, core.code, 'desktop'));
    final invite = await a.send(const CreateInvite());
    Future<DataWorker> openPhone() => DataWorker.openPlatform(
      host,
      projection: Projection.android,
      zone: 'UTC',
      allowLoopback: true,
      importLegacy: false,
    );
    final b = await openPhone();
    try {
      await b.send(PairDevice(core.origin, invite.code, 'phone'));
      await b.send(const SetPreferences({'mode': 'dark', 'accent': '#60A5FA'}));
    } finally {
      await b.close();
    }

    await a.send(
      const SaveEdits([
        Edit('action', {
          'title': 'Manual',
          'start': '2099-01-02T09:00:00Z',
          'detail': 'HIDDEN_BODY',
        }, id: 'manual-id'),
        Edit('action', {'title': 'Tomorrow', 'start': '2099-01-03T12:00:00Z'}, id: 'tomorrow-id'),
        Edit('record', {'text': 'HIDDEN_BODY'}, id: 'note-id'),
      ]),
    );
    final adopted = (await a.send(
      AdoptSchedule([
        PlanSlot({
          'title': 'Adopted',
          'start': '2099-01-02T10:00:00Z',
          'end': '2099-01-02T10:30:00Z',
        }),
      ]),
    )).single;
    await a.send(const SyncLibrary());
    expect((await core.request('widget-schedule'))['ok'], isTrue);
    await a.send(const SyncLibrary());
    expect((await a.send(const GetObject('delegated-id')))!.author, 'bot');
    Future<WidgetSnapshot> current() => a.send(GetWidgetSnapshot(now));
    final initial = await current();
    expect(initial.items.map((item) => item.title), ['Manual', 'Adopted', 'Delegated']);
    await wake();
    expect(host.published.single.agendaJson(), initial.agendaJson());
    expect(host.published.single.theme, 'dark');
    expect(host.published.single.accent, '#60A5FA');

    await a.send(
      const SaveEdits([
        Edit('action', {'widget': false}, id: 'manual-id', expected: 1),
      ]),
    );
    expect((await current()).items.map((item) => item.title), ['Adopted', 'Delegated']);
    await a.send(
      SaveEdits([
        Edit('action', const {'done': true}, id: adopted.id, expected: adopted.v),
      ]),
    );
    expect((await current()).items.single.title, 'Delegated');
    await a.send(
      const SaveEdits([
        Edit('action', {}, id: 'delegated-id', expected: 1, deleted: true),
        Edit('action', {'title': 'Edited tomorrow'}, id: 'tomorrow-id', expected: 1),
      ]),
    );
    final finalDoc = await current();
    expect(finalDoc.items, isEmpty);
    expect(finalDoc.days['2099-01-03']!.single.title, 'Edited tomorrow');
    await a.send(const SyncLibrary());
    expect((await a.send(const GetStatus())).pending, 0);
    await wake();
    expect(host.published, hasLength(2));
    expect(host.published.last.agendaJson(), finalDoc.agendaJson());
    for (final snapshot in [initial, finalDoc, ...host.published]) {
      final json = jsonEncode(snapshot.toJson());
      for (final marker in [
        'HIDDEN_BODY',
        '-id',
        adopted.id,
        '"refs"',
        '"id"',
        '"detail"',
        '"note"',
      ]) {
        expect(json, isNot(contains(marker)));
      }
    }
    final reopened = await openPhone();
    try {
      expect((await reopened.send(const GetObject('manual-id')))!.data['widget'], false);
      expect((await reopened.send(GetObject(adopted.id)))!.data['done'], true);
      expect(await reopened.send(const GetObject('delegated-id')), isNull);
      expect(await reopened.send(const GetConflicts()), isEmpty);
    } finally {
      await reopened.close();
    }
  });
}
