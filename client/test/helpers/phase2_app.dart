import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_client/app.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/network/live_feed.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/data/voice/xfyun_iat.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/state/voice.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/platform/client_host.dart';
import 'package:prism_client/platform/platform_bridge.dart';
import 'package:prism_client/platform/reminder_bridge.dart';
import 'package:prism_client/platform/vault_key_bridge.dart';
import 'package:prism_client/platform/voice_bridge.dart';
import 'package:prism_client/platform/widget_bridge.dart';
import 'package:prism_client/platform/window_bridge.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

import 'gallery_pump.dart';
import 'phase2_seed.dart';
import 'vault.dart';

/// A controllable stream of server updates. No device recognition service.
class IatUpdates implements VoiceSession {
  bool readyImmediately = true, cancelled = false;
  int stops = 0;
  String _text = '';
  late StreamController<VoiceUpdate> _stream;
  @override
  Stream<VoiceUpdate> get updates {
    _text = '';
    cancelled = false;
    _stream = StreamController<VoiceUpdate>();
    if (readyImmediately) say('');
    return _stream.stream;
  }

  void say(String s, {double? db, bool done = false, VoiceIssue? issue}) {
    _text = s;
    if (!_stream.isClosed) {
      _stream.add(
        VoiceUpdate(done ? VoicePhase.idle : VoicePhase.listening, s, decibels: db, issue: issue),
      );
    }
  }

  @override
  void finish() {
    stops++;
    _stream.add(VoiceUpdate(VoicePhase.draining, _text));
  }

  @override
  void cancel() {
    cancelled = true;
    unawaited(_stream.close());
  }
}

class TestHost implements PlatformBridge {
  final _base = ClientHost();
  final voice = IatUpdates();
  @override
  AudioCapture get audio => _base.audio;
  @override
  WindowBridge? get window => null;
  @override
  VaultKeyBridge get vault => throw UnsupportedError('No profile');
  @override
  ReminderBridge get reminders => _base.reminders;
  @override
  WidgetBridge get widget => _base.widget;
  @override
  Future<void> setFlagSecure(bool enabled) async {}
  @override
  Future<String?> localTimeZone() async => null;
  @override
  Future<String> privateDirectory() async => throw UnsupportedError('No profile');
  @override
  Future<String?> legacyVaultPath() async => null;
  @override
  Stream<({String? text, List<Uri> files})> get sharedContent => const Stream.empty();
}

class FixtureFiles extends FileAccess {
  Uint8List? backup;
  @override
  Future<List<PickedContent>> pick({bool images = false}) async => [
    (name: 'river.png', bytes: File('test/fixtures/phase2/river.png').readAsBytesSync()),
  ];
  @override
  Future<bool> save(String name, Uint8List bytes) async {
    backup = bytes;
    return true;
  }
}

/// Only the remote results and OS are synthetic in the visual tests. Notes,
/// writes, conflicts, permissions, FTS, media and echo read actual SQLCipher.
class FixtureLibrary extends Library {
  FixtureLibrary(super.worker, {required this.online});
  final bool online;
  int recalls = 0, devices = 0, network = 0;
  Future<void>? loadDayBarrier;
  SetForeground? visibility;
  RecallResult? result;
  @override
  Future<T> request<T>(DataRequest<T> request) async {
    if (request is LoadDay && loadDayBarrier != null) await loadDayBarrier;
    if (request case final SetForeground value) visibility = value;
    if (request is Recall) {
      recalls++;
      network++;
      return (result ??
              RecallResult(
                [
                  (
                    id: 'river',
                    v: 1,
                    match: MatchKind.semantic,
                    passage: Passage.locate(riverBody, '回到家脱下外套才发现，心里居然很松快。'),
                  ),
                  (id: 'source', v: 1, match: MatchKind.hybrid, passage: const Passage(0, 9)),
                ],
                false,
                Retrieval.hybrid,
                const {},
              ))
          as T;
    }
    if (request is ListDevices) {
      network++;
      devices++;
      final status = await super.request(const GetStatus());
      return <Device>[
            (id: status.deviceId, name: 'Windows 台式机', revoked: false, created: null),
            (id: 'phone', name: 'Android 手机', revoked: false, created: null),
          ]
          as T;
    }
    if (request is CreateInvite) {
      network++;
      final Invite invite = (
        code: 'PRSM · 8492 · K7Q1',
        expires: boardTime.add(const Duration(minutes: 10)),
      );
      return invite as T;
    }
    if (online && request is GetStatus) {
      final s = await super.request(const GetStatus());
      return (
            deviceId: s.deviceId,
            serverUrl: 'https://prism.example.test',
            paired: true,
            online: true,
            pending: s.pending,
            cursor: s.cursor,
            purgeAfter: s.purgeAfter,
            rebuilding: s.rebuilding,
            migratedAt: s.migratedAt,
            bot: true,
            semantic: s.semantic,
          )
          as T;
    }
    if (request is PairDevice ||
        request is SyncLibrary ||
        request is RevokeDevice ||
        request is GetMedia ||
        request is Compute) {
      network++;
    }
    return super.request(request);
  }
}

Finder get notesQuery =>
    find.descendant(of: find.byType(PrismSearchBar), matching: find.byType(TextField));

Finder keyOf(String id) => find.byKey(ValueKey(id));

class PhaseApp {
  PhaseApp(this.tester, {this.previews, this.allowLoopback = false, this.platform, this.clock});
  final PrismClock? clock;
  final PlatformBridge? platform;
  final WidgetTester tester;
  final bool allowLoopback;
  final Stream<Preview>? previews;
  final host = TestHost();
  final files = FixtureFiles();
  final vault = TestVault();
  late DataWorker worker;
  late FixtureLibrary library;
  late ProviderContainer container;
  late Projection projection;
  bool _closed = false;
  String get path => container.read(routerProvider).routeInformationProvider.value.uri.toString();
  void go(String path) => container.read(routerProvider).go(path);

  Future<void> start({
    Size size = const Size(1280, 800),
    String route = '/today',
    double scale = 1,
    double dpr = 1,
    bool populated = true,
    bool question = true,
    bool conflict = true,
    bool writing = false,
    bool longNote = false,
    bool running = false,
    bool ask = false,
    bool online = false,
    bool reduced = true,
    int extra = 0,
    Json preferences = const {},
    Json? draft,
    void Function(String, Uint8List, Projection)? seed,
  }) async {
    configureView(tester, size, dpr: dpr, scale: scale, reduced: reduced);
    projection = ThemeData().platform == TargetPlatform.android
        ? Projection.android
        : Projection.desktop;
    await tester.runAsync(() async {
      seedPhase2(
        vault.path,
        vault.copyKey(),
        populated: populated,
        question: question,
        conflict: conflict,
        longNote: longNote,
        writing: writing,
        ask: ask,
        extra: extra,
        preferences: preferences,
        draft: draft,
        running: running,
        projection: projection,
      );
      seed?.call(vault.path, vault.copyKey(), projection);
      await _open();
    });
    await _mount(route, online);
  }

  Future<void> _open() async {
    worker = await DataWorker.open(
      path: vault.path,
      key: vault.copyKey(),
      projection: projection,
      allowLoopback: allowLoopback,
      zone: clock?.zoneId,
    );
  }

  Future<void> _mount(String route, bool online) async {
    library = FixtureLibrary(worker, online: online);
    container = ProviderContainer(
      overrides: [
        platformProvider.overrideWithValue(platform ?? host),
        if (platform == null) voiceSessionProvider.overrideWithValue(() => host.voice),
        filesProvider.overrideWithValue(files),
        if (clock case final testClock?) ...[
          deviceZoneProvider.overrideWith((ref) => testClock.zoneId),
          clockProvider.overrideWith(
            (ref) => PrismClock(now: () => testClock.utcNow, zoneId: ref.watch(deviceZoneProvider)),
          ),
        ] else
          clockProvider.overrideWithValue(PrismClock(now: () => boardTime)),
        bootProvider.overrideWith((ref) async => worker),
        libraryProvider.overrideWithValue(library),
        if (previews != null) liveFeedProvider.overrideWith((ref) => FeedController(previews!)),
        initialPathProvider.overrideWithValue(route),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const RepaintBoundary(key: ValueKey('phase2-root'), child: PrismApp()),
      ),
    );
    await settle();
  }

  Future<void> settle({int loops = 5}) async {
    // Messages from the SQL isolate arrive on the real event queue, while
    // Flutter's widget clock is virtual. Drain both, including image codecs.
    for (var i = 0; i < loops; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 6));
      });
    }
    await tester.pump(const Duration(milliseconds: 420));
    await tester.pump();
    // A busy machine can still be writing the encrypted WAL after the
    // virtual debounce has fired. Drain the actual request and any follow-up
    // projections without advancing animation time or changing goldens.
    // A response can clear pendingCalls before its broadcast change has
    // reached Riverpod. Require two quiet UI frames across real event turns.
    var quiet = 0;
    for (var i = 0; i < 100 && quiet < 2; i++) {
      final busy = worker.pendingCalls > 0;
      await tester.runAsync(
        () => Future<void>.delayed(busy ? const Duration(milliseconds: 6) : Duration.zero),
      );
      await tester.pump();
      quiet = !busy && worker.pendingCalls == 0 ? quiet + 1 : 0;
    }
    // Paint post-frame state (for example a verified computation badge).
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  Future<void> waitForImages({int maxAttempts = 200}) async {
    // Wait deterministically for every mounted async cover/thumbnail provider
    // and every RawImage codec decode to finish before capturing goldens.
    var cleanPasses = 0;
    for (var i = 0; i < maxAttempts; i++) {
      var pending = false;
      for (final widget in tester.widgetList<ViewCover>(find.byType(ViewCover))) {
        if (!widget.row.photo && widget.row.cover == null) continue;
        final state = container.read(
          coverProvider((
            id: widget.row.id,
            v: widget.row.version,
            field: widget.row.photo ? null : widget.row.cover,
          )),
        );
        if (state.isLoading) {
          pending = true;
          break;
        }
      }
      if (!pending) {
        for (final widget in tester.widgetList<PhotoThumb>(find.byType(PhotoThumb))) {
          if (!widget.cached) continue;
          final state = container.read(
            mediaProvider((id: widget.id, version: widget.version, localOnly: true)),
          );
          if (state.isLoading) {
            pending = true;
            break;
          }
        }
      }
      if (!pending) {
        for (final render in tester.renderObjectList<RenderImage>(find.byType(RawImage))) {
          if (render.image == null) {
            pending = true;
            break;
          }
        }
      }
      if (!pending) {
        cleanPasses++;
        await tester.pump();
        if (cleanPasses >= 2) return;
        continue;
      }
      cleanPasses = 0;
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
    }
    await tester.pump();
  }

  Future<void> click(Finder finder) async {
    await tester.ensureVisible(finder.first);
    await tester.pump();
    await tester.tap(finder.first);
    await settle();
  }

  Future<void> text(Finder f, String s) async {
    await tester.enterText(f, s);
    await settle();
  }

  Future<T> request<T>(DataRequest<T> r) async {
    final pair = await tester.runAsync(() async => (await worker.send(r), true));
    return pair!.$1;
  }

  Future<void> key(LogicalKeyboardKey key, {bool ctrl = true, bool shift = false}) async {
    if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle();
  }

  Future<void> _unmount() async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.runAsync(worker.close);
    await tester.pump();
  }

  Future<void> restart({String route = '/today'}) async {
    await _unmount();
    await tester.runAsync(_open);
    await _mount(route, library.online);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _unmount();
    vault.dispose();
  }
}
