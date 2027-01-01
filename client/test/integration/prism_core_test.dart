import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/skill_import.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:test/test.dart';

import '../helpers/loopback_core.dart';
import '../helpers/vault.dart';

Future<bool> _hasPersistedDelta(TestVault vault) {
  final path = vault.path;
  final key = vault.copyKey();
  return Isolate.run(() {
    final db = EncryptedDb.open(path, key);
    try {
      for (final table in [
        'objects_head',
        'objects_history',
        'objects_fts',
        'outbox_commands',
        'drafts',
        'activities',
        'conflicts',
        'sync_meta',
        'media_downloads',
      ]) {
        for (final row in db.handle.select('SELECT * FROM $table')) {
          if (row.values.whereType<String>().any((s) => s.contains('临时🌱'))) return true;
        }
      }
      return false;
    } finally {
      db.close();
    }
  });
}

void main() {
  late LoopbackCore core;
  late DataWorker desktop, phone;
  late TestVault desktopVault, phoneVault;
  Future<DataWorker> open(TestVault vault, Projection projection) => DataWorker.open(
    path: vault.path,
    key: vault.copyKey(),
    projection: projection,
    allowLoopback: true,
    zone: 'Asia/Shanghai',
  );
  Future<void> start({bool chat = false}) async {
    core = await LoopbackCore.start(chat);
    desktopVault = TestVault();
    phoneVault = TestVault();
    addTearDown(desktopVault.dispose);
    addTearDown(phoneVault.dispose);
    desktop = await open(desktopVault, Projection.desktop);
    addTearDown(() => desktop.close());
    phone = await open(phoneVault, Projection.android);
    addTearDown(() => phone.close());
  }

  Future<void> pair() async {
    await desktop.send(PairDevice(core.origin, core.code, 'desktop'));
    final invite = await desktop.send(const CreateInvite());
    expect(invite.expires.difference(DateTime.now()).inMinutes, inInclusiveRange(9, 10));
    await phone.send(PairDevice(core.origin, invite.code, 'phone'));
  }

  Future<void> save(
    DataWorker client,
    String id,
    String text, {
    int v = 0,
    bool local = false,
  }) async {
    await client.send(
      SaveEdits([
        Edit('record', {'text': text}, id: id, expected: v, local: local),
      ]),
    );
  }

  test(
    'real core | built-in skills stay separate and personal skills require activation',
    () async {
      await start();
      await pair();
      Future<List<Json>> skills() async => (await core.request('skills')).list<Json>('items');
      final official = await phone.send(const ListBuiltinSkills());
      final described = await skills();
      expect(official, hasLength(3));
      for (final skill in official) {
        expect(skill.writable, isFalse);
        final result = described.singleWhere((row) => row['id'] == skill.id);
        expect(result['version'], skill.version);
        expect(result['text'], skill.text);
      }
      expect(await desktop.send(const ListSkills()), isEmpty);
      final draft = parseSkillMarkdown(
        '---\nname: training\ndescription: 健身打卡\nstatus: active\n---\n一起记录训练部位。',
      );
      final saved = await desktop.send(
        SaveSkill(title: draft.title, whenToUse: draft.whenToUse, text: draft.text, imported: true),
      );
      await desktop.send(const SyncLibrary());
      await phone.send(const SyncLibrary());
      expect((await phone.send(const ListSkills())).single.status, 'disabled');
      expect(await skills(), hasLength(3));
      final enabled = await phone.send(ChangeExtension.toggle(saved, true));
      await phone.send(const SyncLibrary());
      await desktop.send(const SyncLibrary());
      final active = (await skills()).singleWhere((row) => row['id'] == saved.id);
      expect(active['text'], draft.text);
      expect(active['origin'], 'personal');
      final edited = await desktop.send(
        SaveSkill(title: draft.title, whenToUse: draft.whenToUse, text: '只记动作。', current: enabled),
      );
      await desktop.send(const SyncLibrary());
      await phone.send(const SyncLibrary());
      final prior = await phone.send(SkillRevision(edited, enabled.v!));
      expect((await phone.send(GetObject(saved.id)))!.data['imported'], true);
      expect(prior.text, draft.text);
      final reverted = await phone.send(ChangeExtension.rollback(edited, enabled.v!));
      await phone.send(const SyncLibrary());
      await desktop.send(const SyncLibrary());
      expect((await desktop.send(const ListSkills())).single.text, draft.text);
      await desktop.send(ArchiveSkill(reverted, archived: true));
      await desktop.send(const SyncLibrary());
      expect(await skills(), hasLength(3));
      final proposed = await core.request('propose-skill');
      await phone.send(const SyncLibrary());
      final personal = await phone.send(const ListSkills());
      expect(personal.singleWhere((s) => s.id == saved.id).status, 'archived');
      expect(personal.singleWhere((s) => s.id == proposed['id']).status, 'disabled');
      expect(await skills(), hasLength(3));
      expect((await core.trace()).where((item) => item['url'] == '/api/skills'), hasLength(1));
    },
  );

  test('real core | independent chats, gateway proposals, locks and reversible archive', () async {
    await start();
    await pair();
    await save(desktop, 'anchor', '河岸独有的散步路线');
    final first = await desktop.send(const EnsureContextConversation('anchor', title: '月台'));
    final other = await desktop.send(const CreateConversation(title: '独立会话'));
    await desktop.send(UpdateConversation(first.id, first.v, pinned: true));
    final source = await desktop.send(
      SubmitCapture('a', const {'text': '月台交换'}, send: true, conversationId: first.id),
    );
    await desktop.send(
      SubmitCapture('b', const {'text': '另一段对话'}, send: true, conversationId: other.id),
    );
    await desktop.send(
      const SaveEdits([
        Edit('memory', {'text': '散步偏好', 'tier': 'topic', 'topic': '旅行'}, id: 'preference'),
      ]),
    );
    await desktop.send(const SyncLibrary());
    final proposals = await core.request('proposals');
    final adopt = proposals.string('adopt')!, local = proposals.string('local')!;
    await phone.send(const SyncLibrary());
    final chats = await phone.send(const LoadConversations());
    expect(chats.first.id, first.id);
    expect(chats.first.conversation.contextId, 'anchor');
    expect(chats.first.pinned, isTrue);
    final detail = await phone.send(LoadConversationDetail(first.id));
    expect(detail.messages.single.id, source.id);
    expect(detail.artifacts.where((a) => a.isNoteProposal), hasLength(3));
    expect((await phone.send(LoadConversationDetail(other.id))).messages.single.text, '另一段对话');
    final memory = await phone.send(const GetObject('preference')) as MemoryObject;
    expect(memory.tier, MemoryTier.topic);
    expect(memory.ownerLocked, isTrue);
    await phone.send(
      SaveEdits([
        Edit(
          'memory',
          const {'tier': 'core', 'ownerLocked': false},
          id: memory.id,
          expected: memory.v,
        ),
      ]),
    );
    final note = await phone.send(AdoptNoteProposal(adopt, 1, text: '我在月台和朋友交换了书。'));
    final private = await phone.send(
      AdoptNoteProposal(local, 1, text: 'PRIVATE_CANARY', local: true),
    );
    await phone.send(DismissNoteProposal(proposals.string('dismiss')!, 1));
    await phone.send(UpdateConversation(other.id, other.v, status: 'archived'));
    await phone.send(const SyncLibrary());
    await desktop.send(const SyncLibrary());
    expect((await phone.send(const GetStatus())).pending, 0);
    expect(await phone.send(const GetConflicts()), isEmpty);
    final synced = await desktop.send(GetObject(note.id)) as RecordObject;
    expect(synced.origin, RecordOrigin.conversationDistilled);
    expect(synced.just, isTrue);
    expect(synced.sourceConversationId, first.id);
    expect(synced.refs.single.id, source.id);
    expect(synced.text, note.text);
    expect(await desktop.send(GetObject(private.id)), isNull);
    expect(await phone.send(GetAdoptedNote(adopt)), note.id);
    expect(await phone.send(GetAdoptedNote(local)), private.id);
    expect(await desktop.send(GetAdoptedNote(local)), isNull);
    expect((await desktop.send(GetObject(adopt)) as ArtifactObject).proposalStatus, 'adopted');
    final accepted = await desktop.send(LoadConversationDetail(first.id));
    expect(accepted.artifacts.map((a) => a.proposalStatus), ['adopted', 'adopted']);
    expect((await desktop.send(const LoadConversations())).any((c) => c.id == other.id), isFalse);
    expect((await desktop.send(GetObject(other.id)) as ConversationObject).archived, isTrue);
    final unlocked = await desktop.send(const GetObject('preference')) as MemoryObject;
    expect(unlocked.tier, MemoryTier.core);
    expect(unlocked.ownerLocked, isFalse);
    await core.request('settle');
    expect(
      (await desktop.send(const Recall('河岸独有的散步路线'))).items.map((e) => e.id),
      contains('anchor'),
    );
    await phone.send(const ApplyNoteTriage([NoteTriageAction.softArchive('anchor', 1)]));
    await phone.send(const SyncLibrary());
    await desktop.send(const SyncLibrary());
    expect(
      (await desktop.send(const Recall('河岸独有的散步路线'))).items.map((e) => e.id),
      isNot(contains('anchor')),
    );
    expect((await desktop.send(const ListArchivedNotes())).single.id, 'anchor');
    await desktop.send(const ApplyNoteTriage([NoteTriageAction.restoreArchived('anchor', 2)]));
    await desktop.send(const SyncLibrary());
    await phone.send(const SyncLibrary());
    expect(
      (await phone.send(const Recall('河岸独有的散步路线'))).items.map((e) => e.id),
      contains('anchor'),
    );
    // The voice orb can open a dedicated chat and send in one offline command.
    final voice = await phone.send(
      const SubmitCapture(
        'voice:main',
        {'text': '关于海风的提问'},
        send: true,
        conversationId: 'voice-chat',
        createConversation: true,
      ),
    );
    expect((await phone.send(const GetStatus())).pending, 1);
    await phone.send(const SyncLibrary());
    await desktop.send(const SyncLibrary());
    final thread = await desktop.send(const LoadConversationDetail('voice-chat'));
    expect(thread.messages.single.id, voice.id);
    expect(thread.conversation.archived, isFalse);
    expect(thread.conversation.title, '关于海风的提问');
    final continuation = await desktop.send(
      const CreateConversation(title: '续聊', draft: 'DRAFT_CANARY'),
    );
    await desktop.send(const SyncLibrary());
    await phone.send(const SyncLibrary());
    expect((await phone.send(LoadConversationDetail(continuation.id))).messages, isEmpty);
    expect(await phone.send(GetDraft(DraftKeys.chat(continuation.id))), isNull);
    expect(
      (await desktop.send(GetDraft(DraftKeys.chat(continuation.id))))?['text'],
      'DRAFT_CANARY',
    );
    await desktop.send(Erase(first.id));
    await desktop.send(const SyncLibrary());
    await phone.send(const SyncLibrary());
    expect(await phone.send(GetObject(source.id)), isNull);
    expect(await phone.send(GetObject(adopt)), isNull);
    expect((await phone.send(GetObject(note.id)) as RecordObject).sourceConversationId, isNull);
    final retained = await phone.send(GetObject(private.id)) as RecordObject;
    expect(retained.text, 'PRIVATE_CANARY');
    expect(retained.sourceConversationId, isNull);
    expect(retained.evidence, isEmpty);
    expect((await phone.send(GetHistory(private.id))).single.references(), isEmpty);
    expect((await phone.send(LoadConversationDetail(other.id))).messages.single.text, '另一段对话');
    await core.trace();
  });

  test('real core | voice status, local fallback, private export, quota and revocation', () async {
    await start();
    Matcher refused(int status) =>
        throwsA(isA<WorkerFailure>().having((e) => e.status, 'status', status));
    expect((await phone.send(const GetVoiceConfigStatus())).mode, 'unconfigured');
    await expectLater(phone.send(const RequestVoiceTicket()), refused(503));
    final testValues = List.generate(3, (i) => 'LOCAL_IAT_SENTINEL_${base64Url.encode(testKey())}');
    final id = testValues.first.replaceAll('=', '');
    await phone.send(SaveLocalVoiceConfig(id, testValues[1], testValues[2]));
    final before = await phone.send(const GetVoiceConfigStatus());
    expect(before.mode, 'local');
    expect(before.localConfigured, isTrue);
    expect(before.appIdHint?.contains('SENTINEL'), isFalse);
    expect(before.toString().contains('SENTINEL'), isFalse);
    expect((await phone.send(const RequestVoiceTicket())).validAt(DateTime.now()), isTrue);
    await phone.close();
    expect(
      latin1.decode(File(phoneVault.path).readAsBytesSync()).contains('LOCAL_IAT_SENTINEL'),
      isFalse,
    );
    phone = await open(phoneVault, Projection.android);
    expect((await phone.send(const GetVoiceConfigStatus())).localConfigured, isTrue);
    await pair();
    expect(await desktop.send(const GetVoiceStatus()), isFalse);
    await expectLater(desktop.send(const RequestVoiceTicket()), refused(503));
    expect((await phone.send(const RequestVoiceTicket())).validAt(DateTime.now()), isTrue);
    await core.request('voice-on');
    expect(await desktop.send(const GetVoiceStatus()), isTrue);
    final active = await phone.send(const GetVoiceConfigStatus());
    expect(active.mode, 'server');
    expect(active.localConfigured, isTrue);
    for (final device in [desktop, phone]) {
      final capability = await device.send(const RequestVoiceTicket());
      expect(capability.validAt(DateTime.now()), isTrue);
      expect(capability.toString().contains('authorization'), isFalse);
      expect((await device.send(const GetStatus())).pending, 0);
      await device.send(const SyncLibrary());
      final export = utf8.decode(await device.send(const ExportPersonalData()));
      expect(
        export.contains(RegExp('LOCAL_IAT_SENTINEL|authorization=|private/voice|iat-api')),
        isFalse,
      );
    }
    expect((await desktop.send(const GetVoiceConfigStatus())).localConfigured, isFalse);
    await core.request('voice-quota');
    await expectLater(phone.send(const RequestVoiceTicket()), refused(429));
    final phoneId = (await phone.send(const GetStatus())).deviceId;
    await desktop.send(RevokeDevice(phoneId));
    await expectLater(phone.send(const RequestVoiceTicket()), refused(403));
    await expectLater(phone.send(const GetVoiceStatus()), refused(403));
    await phone.send(const ClearLocalVoiceConfig());
    expect(
      (await phone.send(const GetVoiceConfigStatus(localOnly: true))).localConfigured,
      isFalse,
    );
    final trace = await core.trace();
    expect(trace.where((row) => row['url'] == '/api/voice/xfyun/ticket'), hasLength(6));
    expect(trace.where((row) => row['command'] == true), isEmpty);
  });

  test('real core | HTTP socket lost after COMMIT replays the same command exactly once', () async {
    await start();
    await pair();
    await core.trace();
    await core.request('drop');
    await desktop.send(
      const SaveEdits([
        Edit('record', {'text': '仅一份修订'}, id: 'shared'),
      ], opId: 'deterministic-op'),
    );
    try {
      await desktop.send(const SyncLibrary());
    } on WorkerFailure catch (e) {
      fail('HTTP ${e.status}, wire trace ${await core.trace()}');
    }
    final sent = (await core.trace()).where((r) => r['command'] == true).toList();
    expect(sent, hasLength(2));
    expect(sent.first['fingerprint'], sent.last['fingerprint']);
    expect((await core.request('counts'))['history'], 1);
    expect((await desktop.send(const GetStatus())).pending, 0);
    expect((await desktop.send(const GetHistory('shared'))), hasLength(1));
    await phone.send(const SyncLibrary());
    expect((await phone.send(const GetObject('shared')))!.text, '仅一份修订');
  });

  test(
    'real core | stale media 400 refreshes the local revision without caching old bytes',
    () async {
      await start();
      await desktop.send(
        const SaveEdits([
          Edit('record', {'text': 'v1', 'photo': 'data:image/png;base64,SGVsbG8='}, id: 'stale'),
        ]),
      );
      await pair();
      await desktop.send(
        const SaveEdits([
          Edit(
            'record',
            {'text': 'v2', 'photo': 'data:image/png;base64,V29ybGQ='},
            id: 'stale',
            expected: 1,
          ),
        ]),
      );
      await desktop.send(const SyncLibrary());
      await expectLater(
        phone.send(const GetMedia('stale', 1)),
        throwsA(isA<WorkerFailure>().having((e) => e.status, 'HTTP status', 400)),
      );
      expect((await phone.send(const GetObject('stale')))!.v, 2);
      expect(
        (await phone.send(const GetMedia('stale', 2))).photo,
        'data:image/png;base64,V29ybGQ=',
      );
      expect(
        phoneVault.folder.listSync(recursive: true).where((f) => f.path.endsWith('.enc')),
        hasLength(1),
      );
      await core.trace();
    },
  );

  test(
    'real core | pre-pair notes, privacy, bidirectional history, QuickJS, devices and revocation',
    () async {
      await start();
      await save(desktop, 'shared', '普通笔记');
      await save(desktop, 'private', 'PRIVATE_CANARY', local: true);
      await desktop.send(const SaveDraft(DraftKeys.main, {'text': 'DRAFT_CANARY'}));
      await save(phone, 'phone', '手机笔记');
      await pair();
      await desktop.send(const SyncLibrary());
      expect((await desktop.send(const GetObject('phone')))!.text, '手机笔记');
      expect((await phone.send(const GetObject('shared')))!.text, '普通笔记');
      expect(await phone.send(const GetObject('private')), isNull);
      expect(await core.request('counts'), {'notes': 2, 'private': false, 'history': 1});
      final trace = await core.trace();
      expect(trace.where((r) => r['projection'] == 'heads-v1'), isNotEmpty);
      expect(
        trace.where((r) => r['url'] == '/api/sync' && !r.containsKey('projection')),
        isNotEmpty,
      );
      await desktop.send(const FindLocal('PRIVATE_CANARY'));
      expect(await core.trace(), isEmpty);
      await desktop.send(
        const SaveEdits([
          Edit('plugin', {
            'title': '乘八',
            'code': 'x=>x*8',
            'sample': 2,
            'expectedResult': 16,
          }, id: 'plugin1'),
        ]),
      );
      expect(await desktop.send(const Compute('plugin1', 1, 4)), 32);
      final devices = await desktop.send(const ListDevices());
      expect(devices.map((d) => d.name), containsAll(['desktop', 'phone']));
      final id = devices.singleWhere((d) => d.name == 'phone').id;
      expect(await desktop.send(RevokeDevice(id)), isTrue);
      expect(
        (await desktop.send(const ListDevices())).singleWhere((d) => d.id == id).revoked,
        isTrue,
      );
      await expectLater(
        phone.send(const SyncLibrary()),
        throwsA(isA<WorkerFailure>().having((e) => e.status, 'HTTP status', 403)),
      );
      expect((await phone.send(const GetObject('shared')))!.text, '普通笔记');
      expect(
        (await core.trace()).map((e) => e['url']),
        containsAll(['/api/compute', '/api/devices', '/api/revoke']),
      );
    },
  );

  test(
    'real core | concurrent edits, restart, guarded merge and full desktop revision history',
    () async {
      await start();
      await save(desktop, 'shared', '原件');
      await pair();
      await save(phone, 'shared', '手机第一次', v: 1);
      await save(phone, 'shared', '手机第二次', v: 2);
      await save(desktop, 'shared', '电脑改写', v: 1);
      await desktop.send(const SyncLibrary());
      await phone.send(const SyncLibrary());
      await phone.close();
      phone = await open(phoneVault, Projection.android);
      final conflict = (await phone.send(const GetConflicts())).single;
      expect(conflict.local.text, '手机第二次');
      expect(conflict.remote!.text, '电脑改写');
      expect((await phone.send(const GetStatus())).pending, 0);
      await phone.send(
        const ResolveConflict(
          'shared',
          Resolution.mergeEdit,
          expectedRemote: 2,
          fields: {'text': '两端合并'},
        ),
      );
      await phone.send(const SyncLibrary());
      await desktop.send(const SyncLibrary());
      expect((await desktop.send(const GetHistory('shared'))).map((o) => o.text), [
        '两端合并',
        '电脑改写',
        '原件',
      ]);
      expect(await phone.send(const GetHistory('shared')), isEmpty);
      expect((await core.request('counts'))['history'], 3);
      await core.trace();
    },
  );

  test(
    'real core | permanent erase, >1024 markers before commands, Android cursor-zero rebuild',
    () async {
      await start();
      await save(desktop, 'gone', '抹除原件');
      await save(desktop, 'keep', '保留这项');
      await pair();
      await save(phone, 'gone', '迟到编辑', v: 1);
      await save(phone, 'private', 'PRIVATE_CANARY', local: true);
      await phone.send(const SaveDraft(DraftKeys.main, {'text': 'DRAFT_CANARY'}));
      await save(phone, 'pending', '等待发送');
      await desktop.send(const Erase('gone'));
      await desktop.send(const SyncLibrary());
      await core.request('seed');
      await core.trace();
      await phone.send(const SyncLibrary());
      final log = (await core.trace()).where((r) => r['url'] == '/api/sync').toList();
      expect(log.take(3).map((r) => r['mark']), ['', '512', '1024']);
      expect(log.take(3).every((r) => r['command'] == false), isTrue);
      expect(log[0]['cursor']! as int, greaterThan(0));
      expect(log[1]['cursor'], 0);
      expect(log.last['command'], isTrue);
      expect(log.last['mark'], '1029');
      expect((await phone.send(const GetStatus())).rebuilding, isFalse);
      expect(await phone.send(const GetObject('gone')), isNull);
      expect(await phone.send(const FindLocal('迟到编辑')), isEmpty);
      expect((await phone.send(const GetObject('keep')))!.text, '保留这项');
      expect((await phone.send(const GetObject('private')))!.local, isTrue);
      expect(await phone.send(const GetDraft(DraftKeys.main)), {'text': 'DRAFT_CANARY'});
      await desktop.send(const SyncLibrary());
      expect((await desktop.send(const GetObject('pending')))!.text, '等待发送');
      expect(await desktop.send(const GetHistory('gone')), isEmpty);
    },
  );

  test(
    'real core | on-demand media is cached encrypted, deferred edit preserves all slots and extras',
    () async {
      await start();
      final photo =
          'data:image/png;base64,${base64Encode(utf8.encode('MEDIA_PRIVATE_BYTES' * 5000))}';
      final file = {'name': '资料', 'url': 'data:text/plain;base64,SGVsbG8='};
      await desktop.send(
        SaveEdits([
          Edit('record', {
            'text': '原件',
            'photo': photo,
            'photos': [photo],
            'files': [file],
            'custom': {'a': '未知字段'},
          }, id: 'media'),
        ]),
      );
      await pair();
      final note = (await phone.send(const GetObject('media')))!;
      expect(note.deferred?.images, 2);
      expect(note.deferred?.files, 1);
      expect(note.data.containsKey('photo'), isFalse);
      await core.trace();
      expect((await phone.send(const GetMedia('media', 1))).photo, photo);
      expect((await phone.send(const GetMedia('media', 1))).files.single, file);
      expect((await core.trace()).where((r) => r['url'] == '/api/media'), hasLength(1));
      final files = phoneVault.folder
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.enc'))
          .toList();
      expect(files, hasLength(2));
      for (final f in files) {
        expect(latin1.decode(f.readAsBytesSync()), isNot(contains('MEDIA_PRIVATE_BYTES')));
      }
      await save(phone, 'media', '新正文', v: 1);
      await phone.send(const SyncLibrary());
      final changes = (await core.trace()).expand((r) => r.list<Json>('changes'));
      expect(changes.single, {
        'type': 'edit_record_text',
        'expected': 1,
        'fields': ['text', 'just'],
      });
      await desktop.send(const SyncLibrary());
      expect((await desktop.send(const GetObject('media')))!.data['custom'], {'a': '未知字段'});
      expect((await desktop.send(const GetMedia('media', 2))).photo, photo);
      expect((await phone.send(const GetMedia('media', 2))).files.single, file);
      expect((await phone.send(const GetMedia('media', 2))).photos.single, photo);
      await phone.send(const ApplyNoteTriage([NoteTriageAction.softArchive('media', 2)]));
      await phone.send(const SyncLibrary());
      await desktop.send(const SyncLibrary());
      expect((await desktop.send(const ListArchivedNotes())).single.id, 'media');
      expect((await desktop.send(const GetObject('media')))!.data['custom'], {'a': '未知字段'});
      final retained = await desktop.send(const GetMedia('media', 3));
      expect(retained.photo, photo);
      expect(retained.photos.single, photo);
      expect(retained.files.single, file);
      await phone.send(const ApplyNoteTriage([NoteTriageAction.restoreArchived('media', 3)]));
      await phone.send(const SyncLibrary());
      await desktop.send(const SyncLibrary());
      expect((await desktop.send(const GetObject('media')) as RecordObject).archived, isFalse);
      expect((await desktop.send(const GetMedia('media', 4))).photo, photo);
    },
  );

  test(
    'real core | explicit recall indexes approved notes, verifies versions and locates code points',
    () async {
      await start();
      final text = '开篇。${'🪷𠮷安静的下午。' * 3600}河岸🌱晚风。';
      await save(desktop, 'long', text);
      await desktop.send(
        const SaveEdits([
          Edit('record', {'text': '河岸🌱晚风', 'just': true}, id: 'just'),
        ]),
      );
      await pair();
      // This document is longer than the server's sampled embedding budget.
      // The exact match near its end must still be locatable.
      expect(await core.request('settle'), {
        'state': 'partial',
        'ready': 1,
        'total': 1,
        'partial': 1,
      });
      await core.trace();
      final local = await phone.send(const FindLocal('河岸🌱晚风'));
      expect(local, hasLength(2));
      expect(await core.trace(), isEmpty);
      final result = await phone.send(const Recall(' 河岸🌱晚风 '));
      expect(result.retrieval.name, 'hybrid');
      final hit = result.items.single;
      expect(hit.id, 'long');
      expect(hit.v, 1);
      expect(hit.passage!.extract(text), contains('河岸🌱晚风'));
      expect(hit.passage!.start, greaterThan(24000));
      expect((await core.trace()).single['url'], '/api/recall');
      await save(phone, 'long', '新版本', v: 1);
      expect((await phone.send(const Recall('河岸🌱晚风'))).items, isEmpty);
    },
  );

  test(
    'real core | changed synchronizes automatically, real NDJSON deltas vanish at final message',
    () async {
      await start(chat: true);
      await pair();
      await desktop.send(const SetForeground(true));
      await core.request('events');
      final live = desktop.previews
          .firstWhere((p) => p.text == '临时🌱预览')
          .timeout(const Duration(seconds: 7));
      final done = desktop.previews
          .firstWhere((p) => p.text.isEmpty)
          .timeout(const Duration(seconds: 9));
      await phone.send(
        const SaveEdits([
          Edit('message', {
            'conversationId': 'prism:main',
            'role': 'user',
            'text': '这是一条合成测试消息',
          }, id: 'chat-message'),
        ]),
      );
      await phone.send(const SyncLibrary());
      await core.request('delta');
      expect((await live).conversationId, 'prism:main');
      expect(await desktop.send(const FindLocal('临时🌱', type: null)), isEmpty);
      await core.request('finish');
      await done;
      final messages = await desktop.send(const ListObjects('message'));
      expect(messages.map((m) => m.text), contains('持久化回答'));
      await desktop.send(const SetForeground(false));
      expect((await core.trace()).map((r) => r['url']), contains('/api/events'));
      await desktop.close();
      expect(await _hasPersistedDelta(desktopVault), isFalse);
      desktop = await open(desktopVault, Projection.desktop);
      expect(await desktop.send(const FindLocal('临时🌱', type: null)), isEmpty);
      expect((await desktop.send(const FindLocal('持久化回答', type: null))).single.type, 'message');
    },
  );
}
