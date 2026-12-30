import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/state/session.dart';

final filesProvider = Provider<FileAccess>((ref) => const FileAccess());

class FileAccess {
  const FileAccess();
  Future<List<PickedContent>> pick({bool images = false}) async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: images ? FileType.image : FileType.any,
    );
    if (result == null) return [];
    return read(result.paths.nonNulls);
  }

  Future<List<PickedContent>> read(Iterable<String> paths) async {
    final result = <PickedContent>[];
    var bytes = 0;
    for (final path in paths) {
      final file = File(path);
      bytes += await file.length();
      if (bytes > 8 * 1024 * 1024 || result.length >= 16) throw ArgumentError('File size');
      final shared =
          p.basename(p.dirname(path)) == 'shared_inbox' &&
          RegExp(r'^shared-[a-zA-Z0-9_-]+\.[a-z0-9]+$').hasMatch(p.basename(path));
      result.add((
        name: shared ? '分享的图片${p.extension(path)}' : p.basename(path),
        bytes: await file.readAsBytes(),
      ));
    }
    return result;
  }

  Future<bool> save(String name, Uint8List bytes) async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '选择保存位置',
      fileName: p.basename(name).replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_'),
      bytes: bytes,
    );
    return path != null;
  }
}

final captureProvider = ChangeNotifierProvider.family<CaptureController, String>((ref, key) {
  final library = ref.watch(libraryProvider);
  final controller = CaptureController(key, library, ref.watch(filesProvider));
  final registry = ref.read(activeDraftsProvider);
  registry.add(controller);
  ref.onDispose(() => registry.remove(controller));
  return controller;
});

final activeDraftsProvider = Provider<Set<CaptureController>>((ref) => {});

/// The worker serializes writes on receipt. Await a barrier, retry any last
/// failed edit once, and never close the window over an uncommitted draft.
Future<void> flushActiveDrafts(WidgetRef ref) async {
  final library = ref.read(libraryProvider);
  final active = ref.read(activeDraftsProvider).toList();
  await Future.wait(active.map((controller) => controller.ensureSaved()));
  await library.flushDrafts();
}

/// UI state only retains the media *header*. Edits and the final submit use
/// one FIFO on the same isolate, never a timer that could re-create a sent draft.
class CaptureController extends ChangeNotifier {
  CaptureController(this.key, this.library, this.files) {
    if (key == DraftKeys.main) {
      _header = library.boot.draft ?? const {};
      ready = true;
    } else {
      _loading = _open();
    }
  }
  Future<void>? _loading;
  Future<void>? _lastWrite;
  bool _dirty = false;
  final String key;
  final Library library;
  final FileAccess files;
  bool ready = false, busy = false, _disposed = false;
  int _sequence = 0;
  Object? error;
  Json _header = const {};
  Json get fields => _header;
  bool get writing => _lastWrite != null;
  String get text => _header.string('text') ?? '';
  String get title => _header.string('title') ?? '';
  bool get local => _header['local'] == true || _header['localOnly'] == true;
  bool get just => _header['just'] == true;
  bool get hasMedia =>
      _header.containsKey('photo') ||
      _header.list<Object?>('photos').isNotEmpty ||
      _header.list<Object?>('files').isNotEmpty;
  String? get attachment {
    if (!hasMedia) return null;
    final names = _header.list<String>('mediaNames');
    return names.isEmpty
        ? '已添加附件'
        : names.length == 1
        ? names.first
        : '${names.first} 等 ${names.length} 项';
  }

  bool get canSave =>
      ready && !busy && (hasMedia || text.trim().isNotEmpty || title.trim().isNotEmpty);
  bool get canSend => canSave && !local && !just && (text.trim().isNotEmpty || hasMedia);
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _open() async {
    try {
      _header = await library.request(ReadDraftHeader(key)) ?? const {};
      ready = true;
    } catch (e) {
      error = e;
    }
    _notify();
  }

  void update(Json patch, {bool clearMedia = false}) {
    if (!ready || busy) return;
    final next = {..._header, ...patch};
    if (patch.containsKey('local')) next.remove('localOnly');
    if (clearMedia) {
      next.removeWhere((k, _) => const {'photo', 'photos', 'files', 'mediaNames'}.contains(k));
    }
    _header = next;
    error = null;
    _sequence++;
    _dirty = true;
    _lastWrite ??= _persist();
    _notify();
  }

  // Submit the first edit immediately. If the disk is still syncing that
  // transaction, save the newest full header next. A burst of key events
  // cannot build an unbounded queue of obsolete, synchronous WAL commits.
  Future<void> _persist() async {
    try {
      while (_dirty) {
        final sequence = _sequence;
        try {
          await library.request(SaveDraft(key, _header));
          if (sequence == _sequence) {
            _dirty = false;
            error = null;
          }
        } catch (e) {
          if (sequence == _sequence) {
            error = e;
            return;
          }
        }
      }
    } finally {
      _lastWrite = null;
      _notify();
    }
  }

  Future<void> ensureSaved() async {
    if (!_dirty) return;
    await _lastWrite;
    if (!_dirty) return;
    _lastWrite ??= _persist();
    await _lastWrite;
    if (_dirty) throw StateError('Draft commit failed');
  }

  Future<void> receiveShare(String? shared, Iterable<String> paths) async {
    await _loading;
    if (!ready || busy || _disposed) throw StateError('Editor unavailable');
    if (shared != null && shared.isNotEmpty) {
      update({'text': text.isEmpty ? shared : '$text\n$shared'});
      await ensureSaved();
    }
    if (paths.isNotEmpty) await attach(paths: paths);
  }

  Future<void> attach({bool images = false, Iterable<String>? paths}) async {
    if (busy || !ready) return;
    busy = true;
    _notify();
    try {
      await ensureSaved();
      final picked = paths == null ? await files.pick(images: images) : await files.read(paths);
      if (picked.isEmpty) return;
      _header = await library.request(AppendDraftMedia(key, picked));
      error = null;
    } catch (e) {
      error = e;
      rethrow;
    } finally {
      busy = false;
      _notify();
    }
  }

  /// Index follows the displayed picker labels, including mixed media.
  Future<void> removeAttachment(int index) async {
    if (busy || !ready) return;
    busy = true;
    _notify();
    try {
      await ensureSaved();
      _header = await library.request(RemoveDraftMedia(key, index));
      error = null;
    } catch (e) {
      error = e;
      rethrow;
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<PrismObject?> submit({
    required bool send,
    WorkObject? replyTo,
    SourceRef? source,
    String conversationId = PrismConstants.mainConversationId,
    RecordOrigin? origin,
    bool createConversation = false,
    String? expressed,
  }) async {
    if (!(send ? canSend : canSave)) return null;
    busy = true;
    error = null;
    _notify();
    try {
      await ensureSaved();
      final PrismObject saved;
      if (send &&
          replyTo != null &&
          replyTo.conversationId == conversationId &&
          key == DraftKeys.chat(conversationId) &&
          !createConversation &&
          source == null &&
          !hasMedia &&
          _header.list<Object?>('refs').isEmpty) {
        await library.request(
          ControlWork(replyTo.id, replyTo.v, WorkAction.reply, text: text, fromChat: true),
        );
        saved = replyTo;
      } else {
        saved = await library.request(
          SubmitCapture(
            key,
            {..._header, 'expressed': ?expressed},
            send: send,
            createConversation: createConversation,
            source: source,
            conversationId: conversationId,
            origin: origin,
            opId: PrismIds.operationId(),
          ),
        );
      }
      _header = const {};
      _dirty = false;
      _sequence++;
      return saved;
    } catch (e) {
      error = e;
      rethrow;
    } finally {
      busy = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final mediaProvider = FutureProvider.autoDispose
    .family<MediaContents, ({String id, int version, bool localOnly})>(
      (ref, media) => ref
          .watch(libraryProvider)
          .request(ReadMedia(media.id, media.version, localOnly: media.localOnly)),
    );
