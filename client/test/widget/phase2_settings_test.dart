import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/diff_view.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/design_system/prism_accents.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/state/session.dart';

import '../helpers/golden_fonts.dart';
import '../helpers/phase2_app.dart';
import '../helpers/phase2_seed.dart';
import '../helpers/vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  void verify(
    String name,
    Future<void> Function(PhaseApp, WidgetTester) test, {
    bool mobile = false,
  }) {
    testWidgets(
      name,
      (t) async {
        final app = PhaseApp(t);
        try {
          await test(app, t);
        } finally {
          await app.close();
        }
      },
      variant: TargetPlatformVariant.only(mobile ? TargetPlatform.android : TargetPlatform.windows),
    );
  }

  verify(
    'All theme presets, appearance modes, custom clamping and privacy settings are global and durable',
    (app, t) async {
      await app.start(route: '/settings');
      PrismTokens theme() => t.element(keyOf('sidebar')).prism;
      expect(theme().brightness, Brightness.light);
      await app.click(find.text('深色'));
      expect(theme().brightness, Brightness.dark);
      for (final preset in PrismAccents.presets) {
        await app.click(keyOf('preset-${preset.id}'));
        expect(theme().accent, preset.dark.accent);
        expect(theme().primary, PrismTokens.dark().primary);
        await app.restart(route: '/settings');
        expect(theme().accent, preset.dark.accent);
        expect(app.worker.boot.prefs['accent'], preset.id);
        expect(app.worker.boot.prefs['mode'], 'dark');
      }
      await app.click(find.text('跟随系统'));
      expect(app.container.read(preferencesProvider).mode, ThemeMode.system);
      await app.click(find.text('浅色'));
      await app.text(keyOf('custom-hex'), '#FFFF00');
      final expected = PrismAccents.custom('#FFFF00');
      expect(theme().accent, expected.light.accent);
      expect(PrismAccents.contrast(theme().accentInk, theme().pane), greaterThanOrEqualTo(4.5));
      for (final toggle in find.byType(PrismSwitch).evaluate().toList()) {
        final name = (toggle.widget as PrismSwitch).label;
        await app.click(find.byWidgetPredicate((w) => w is PrismSwitch && w.label == name));
      }
      await app.restart(route: '/settings');
      expect(app.worker.boot.prefs, containsPair('flagSecure', true));
      expect(app.worker.boot.prefs, containsPair('thumbnailMask', true));
      expect(app.worker.boot.prefs['customHex'], '#FFFF00');
      expect(theme().accent, expected.light.accent);
      await app.click(find.text('取色器'));
      await t.tapAt(t.getCenter(keyOf('color-wheel')) + const Offset(36, 40));
      await app.settle();
      final color = theme().accent;
      expect(color, isNot(expected.light.accent));
      await app.click(find.text('完成'));
      await app.restart();
      expect(theme().accent, color);
    },
  );

  for (final choice in Resolution.values) {
    verify(
      'Side-by-side real DB conflict $choice clears exactly once and rebases expected version',
      (app, t) async {
        await app.start(route: '/settings?tab=conflicts');
        expect(find.text('同步冲突 · 1'), findsOneWidget);
        expect(find.byType(DiffView), findsOneWidget);
        expect(find.text('采用服务器'), findsOneWidget);
        final result = switch (choice) {
          Resolution.keepLocal => localConflict,
          Resolution.acceptRemote => remoteConflict,
          Resolution.mergeEdit => '合并了两个版本 🌱',
        };
        switch (choice) {
          case Resolution.keepLocal:
            await app.click(find.text('保留本机'));
          case Resolution.acceptRemote:
            await app.click(find.text('采用服务器'));
          case Resolution.mergeEdit:
            await app.click(find.text('合并编辑后保存'));
            await app.text(keyOf('merge-text'), result);
            await app.click(find.text('保存合并'));
        }
        expect(find.text('同步冲突 · 1'), findsNothing);
        expect(find.text('同步冲突'), findsOneWidget);
        expect(find.byType(DiffView), findsNothing);
        await app.restart(route: '/settings?tab=conflicts');
        expect(await app.request(const GetConflicts()), isEmpty);
        final note = await app.request(const GetObject('conflict1'));
        expect(note?.text, result);
        final remote = choice == Resolution.acceptRemote;
        expect(note?.v, remote ? 3 : 4);
        expect((await app.request(const GetStatus())).pending, remote ? 0 : 1);
      },
    );
  }
  verify('Mobile diff segments display one version and change the committed branch', (
    app,
    t,
  ) async {
    await app.start(route: '/settings?tab=conflicts', size: const Size(390, 844));
    expect(find.text('采用服务器'), findsNothing);
    await app.click(find.text('服务器版本').first);
    expect(find.text('保留本机'), findsNothing);
    await app.click(find.text('采用服务器'));
    expect(await app.request(const GetConflicts()), isEmpty);
  }, mobile: true);

  test(
    'Plaintext export redacts nested secrets, token copies, keys, drafts, internal objects and logs',
    () async {
      final vault = TestVault();
      addTearDown(vault.dispose);
      final db = EncryptedDb.open(vault.path, vault.copyKey());
      final dao = ObjectDao(db, Projection.desktop);
      dao.initialize();
      try {
        dao.write(() {
          dao.setMeta('device_token', 'KNOWN_DEVICE_BEARER');
          dao.setMeta('private_key', 'META_SECRET');
          dao.setMeta('app_prefs', {'serverToken': 'PREF_SECRET'});
          dao.putDraft(DraftKeys.main, {'text': 'SECRET_DRAFT'});
          dao.putHead(
            PrismObject.fromJson({
              'id': 'machine',
              'type': 'device',
              'v': 1,
              'data': {'text': 'SECRET_DEVICE'},
            }),
          );
          dao.putHead(
            PrismObject.fromJson({
              'id': 'note',
              'type': 'record',
              'v': 1,
              'local': true,
              'data': {
                'text': '本人的内容',
                'other': '副本 KNOWN_DEVICE_BEARER',
                'extra': [
                  {
                    'access_token': 'SECRET_TOKEN',
                    'privateKey': 'SECRET_PRIVATE',
                    'keys': ['SECRET_KEYS'],
                    'Authorization': 'SECRET_AUTH',
                    'api-key': 'SECRET_API',
                    'password': 'SECRET_PASSWORD',
                    'deviceKey': 'SECRET_KEY',
                    'clientSecret': 'SECRET_FIELD',
                    'key': 'SECRET_KEY',
                    'note': '应保留',
                    'recovery_key': 'SECRET_RECOVERY',
                    'dbKeyBytes': 'SECRET_BYTES',
                    'key_material': 'SECRET_MATERIAL',
                    'encryptionKeys': ['SECRET_KEYSET'],
                    'refreshToken': 'SECRET_REFRESH',
                    'pair_code': 'SECRET_PAIR',
                    'vaultKey': 'SECRET_VAULT',
                    'recoverySeed': 'SECRET_SEED',
                    'cookie': 'SECRET_COOKIE',
                  },
                ],
              },
            }),
          );
        });
      } finally {
        db.close();
      }
      final worker = await DataWorker.open(path: vault.path, key: vault.copyKey());
      addTearDown(worker.close);
      final json = utf8.decode(await worker.send(const ExportPersonalData()));
      expect(json, contains('本人的内容'));
      expect(json, contains('应保留'));
      for (final forbidden in [
        'SECRET',
        'KNOWN_DEVICE_BEARER',
        'access_token',
        'privateKey',
        'Authorization',
        'deviceKey',
        'api-key',
        '"key"',
        'password',
        'token',
        'keys',
      ]) {
        expect(json, isNot(contains(forbidden)), reason: forbidden);
      }
    },
  );
}
