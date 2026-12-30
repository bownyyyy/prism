import 'dart:async';
import 'dart:io';

import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/db/purge.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/policy_evaluator.dart';

/// One writer, one network round at a time. Incoming events set a latch so
/// changes occurring *during* the last HTTP request cannot be lost.
final class SyncEngine {
  SyncEngine(this.dao, this.transport);
  final ObjectDao dao;
  final SyncTransport transport;
  Future<void>? _active;
  bool _again = false;
  bool _stopped = false;
  bool online = false;

  Future<void> sync() {
    final current = _active;
    if (current != null) {
      _again = true;
      return current;
    }
    if (_stopped) return Future.error(StateError('Pairing changed'));
    return _active = _run();
  }

  void stop() {
    _stopped = true;
    online = false;
  }

  Future<void> _run() async {
    try {
      do {
        _again = false;
        await _round();
      } while (_again && !_stopped);
      online = !_stopped;
    } catch (_) {
      online = false;
      rethrow;
    } finally {
      _active = null;
    }
  }

  Future<void> _round() async {
    // Every fresh round (including process restart and retry after transport
    // failure) begins with a read barrier, regardless of durable outbox state.
    var sending = false;
    String? retried;
    while (!_stopped) {
      final command = sending ? dao.nextCommand() : null;
      if (sending && command == null) return;
      if (command != null) checkOutbound(dao, command);
      final request = SyncRequest(
        cursor: dao.cursor,
        purgeAfter: dao.purgeAfter,
        projection: dao.projection,
        command: command,
      );
      late SyncPage page;
      try {
        page = await transport.sync(request);
      } catch (error) {
        final transient =
            error is IOException ||
            error is TimeoutException ||
            error is ApiException && const {502, 503, 504}.contains(error.status);
        if (!transient) rethrow;
        // Re-enter through a read barrier. Never mint a new command id after
        // a lost response, even if the server committed it before disconnect.
        final operation = command?.string('id') ?? 'read';
        if (_stopped || retried == operation) rethrow;
        retried = operation;
        await Future<void>.delayed(const Duration(milliseconds: 240));
        if (_stopped) return;
        final read = SyncRequest(
          cursor: request.cursor,
          purgeAfter: request.purgeAfter,
          projection: request.projection,
        );
        page = await transport.sync(read);
        if (_stopped) return;
        sending = _apply(read, page);
        continue;
      }
      if (_stopped) return;
      sending = _apply(request, page);
      if (command != null) retried = null;
    }
  }

  bool _apply(SyncRequest request, SyncPage page) {
    if (page.cursor < request.cursor ||
        page.morePurges &&
            (page.rows.isNotEmpty ||
                page.cursor != request.cursor ||
                page.purgeAfter == request.purgeAfter ||
                page.purges.isEmpty) ||
        page.more && !page.morePurges && page.cursor == request.cursor) {
      throw const FormatException('Invalid sync progress');
    }
    final sent = request.command;
    if (sent != null && (page.receipt?['status'] == 'committed') == (page.conflict != null)) {
      throw const FormatException('Missing or ambiguous command receipt');
    }
    return dao.write(() {
      if (dao.cursor != request.cursor || dao.purgeAfter != request.purgeAfter) {
        throw const StaleRevision();
      }
      final erased = Purge(dao).install(page.purges);
      dao.setMeta('purge_after', page.purgeAfter);
      final reset =
          dao.mobile &&
          erased.isNotEmpty &&
          (request.cursor > 0 ||
              dao.sql
                  .select('SELECT 1 FROM objects_head WHERE local=0 AND dirty=0 LIMIT 1')
                  .isNotEmpty);
      if (reset) dao.clearRemote();
      if (sent != null && dao.command(sent['id']! as String, media: false) != null) {
        if (page.conflict != null) {
          _reject(sent, page);
        } else {
          _accept(sent);
        }
      }
      if (!reset) {
        for (final row in page.rows) {
          if (row.key.startsWith('log/')) {
            final a = Activity(row.value);
            if (!erased.contains(a.targetId) && (a.targetId == null || !dao.purged(a.targetId!))) {
              dao.putActivity(a);
            }
          } else if (row.key.startsWith('rev/')) {
            _ingest(PrismObject.fromJson(row.value));
          } else {
            throw const FormatException('Unknown sync row');
          }
        }
        dao.setMeta('cursor', page.cursor);
        if (!page.more && !page.morePurges) dao.setMeta('rebuilding', null);
      }
      dao.trimActivities();
      dao.setMeta('bot', page.bot);
      dao.setMeta('semantic', page.semantic);
      return !reset && !page.more && !page.morePurges;
    });
  }

  void _ingest(PrismObject remote) {
    final id = remote.id;
    if (remote.local ||
        PolicyEvaluator.internal.contains(remote.type) ||
        remote.toJson()['purged'] == true ||
        dao.purged(id)) {
      return;
    }
    final prior = dao.head(id);
    if (prior?.local == true) return;
    dao.putHistory(remote);
    if (dao.dirty(id)) {
      // Keep the authoritative branch while optimistic edits remain visible.
      // A receipt retry can return no rows because the pull already saw it.
      final old = dao.meta<Json>('shadow/$id');
      if (old == null || remote.v >= (old['v']! as int)) {
        dao.setMeta('shadow/$id', dao.db.media.pack('shadow/$id', remote.toJson()));
      }
      return;
    }
    if (prior != null && prior.v > remote.v) return;
    if (remote.type == 'artifact' &&
        remote.status != 'adopted' &&
        (dao.meta<int>('adopted/$id') ?? 0) >= remote.v) {
      dao.setMeta('adopted/$id', null);
    }
    if (dao.mobile &&
        remote.softDeleted &&
        remote.type == 'record' &&
        prior != null &&
        !prior.deleted &&
        prior.v == remote.v - 1 &&
        prior.deferred == null) {
      // Preserve a known complete pre-image for offline cross-device undo.
      // Never treat a deferred header as a restorable full record.
      dao.putHistory(dao.head(id, media: true)!, recovery: true);
    }
    if (prior?.softDeleted == true && (!remote.softDeleted || remote.v != prior!.v)) {
      dao.setMeta('trash_backup/$id', null);
    }
    if (prior?.v != remote.v || remote.deleted) dao.db.media.forgetDownloads(id);
    dao.putHead(remote);
    if (remote.type == 'policy') dao.setMeta('policy_epoch', remote.v);
    final conflict = dao.conflict(id, media: true);
    if (conflict != null) {
      dao.putConflict(conflict.local, remote, reason: conflict.reason, textOnly: conflict.textOnly);
    }
  }

  PrismObject? _takeShadow(String id) {
    final value = dao.meta<Json>('shadow/$id');
    if (value == null) return null;
    final json = dao.db.media.expand('shadow/$id', value);
    dao.db.media.unlink('shadow/$id');
    dao.setMeta('shadow/$id', null);
    return PrismObject.fromJson(json);
  }

  void _accept(Json command) {
    dao.dequeue(command['id']! as String);
    for (final change in command.list<Json>('changes')) {
      if (change['type'] == 'control') {
        dao.changed(change.mapAt('data')!['workId']! as String, 'work');
        continue;
      }
      final id = change['id']! as String;
      dao.sql.execute('UPDATE objects_history SET optimistic=0 WHERE id=? AND v=?', [
        id,
        (change['expected']! as int) + 1,
      ]);
      if (dao.pendingFor(id) || dao.purged(id)) continue;
      final current = dao.head(id);
      final shadow = _takeShadow(id);
      dao.sql.execute('UPDATE objects_head SET dirty=0 WHERE id=?', [id]);
      if (shadow != null && shadow.v >= (current?.v ?? 0)) _ingest(shadow);
    }
  }

  /// If a command was rejected, later versions on the same optimistic branch
  /// cannot safely be sent. Follow atomic batches transitively and keep the
  /// latest local intent for each affected object.
  void _reject(Json command, SyncPage page) {
    if (command['purge'] != null) throw const FormatException('Permanent erase rejected');
    final remoteById = <String, PrismObject?>{};
    for (final c in page.conflict!) {
      if (c.remote != null && c.remote!.id != c.id) {
        throw const FormatException('Wrong conflict id');
      }
      remoteById[c.id] = c.remote;
    }
    final affected = <String, Json>{};
    final commands = <String, Json>{command['id']! as String: command};
    final queue = [command];
    for (var i = 0; i < queue.length; i++) {
      for (final c in queue[i].list<Json>('changes')) {
        if (c['type'] == 'control') {
          _recoverControl(c.mapAt('data')!, page.reason);
          continue;
        }
        final id = c['id']! as String;
        if (affected.containsKey(id)) continue;
        affected[id] = c;
        final links = dao.sql.select('SELECT op_id FROM outbox_targets WHERE id=?', [id]);
        for (final link in links) {
          final next = link['op_id']! as String;
          if (commands.containsKey(next)) continue;
          final value = dao.command(next, media: false)!;
          commands[next] = value;
          queue.add(value);
        }
      }
    }
    for (final op in commands.keys) {
      dao.dequeue(op);
    }
    for (final e in affected.entries) {
      final id = e.key;
      final local = dao.head(id, media: true);
      final shadow = _takeShadow(id);
      dao.dropOptimisticHistory(id);
      if (local == null || local.local || dao.purged(id)) continue;
      final remote = remoteById.containsKey(id)
          ? remoteById[id]
          : shadow ?? dao.revision(id, e.value['expected']! as int, media: true);
      if (remote?.toJson()['purged'] == true) {
        Purge(dao).install([id]);
        continue;
      }
      // A compensation rejected by the server has lost the version race.
      // Never offer to force an old revision over a newer hand edit.
      if (e.value['compensates'] == null || local.v != (e.value['expected']! as int) + 1) {
        dao.putConflict(
          local,
          remote,
          reason: page.reason,
          textOnly: e.value['type'] == 'edit_record_text',
        );
      }
      dao.removeHead(id);
      if (remote != null) _ingest(remote);
    }
  }

  void _recoverControl(Json data, String? reason) {
    final id = data['workId']! as String;
    if (dao.purged(id)) return;
    final key = 'work-recovery:$id';
    final old = dao.draft(key);
    if (old?['text'] != null && data['text'] != null && old?['expected'] != data['expected']) {
      dao.putDraft('work:$id:v${old!['expected']}:${old['action']}', {'text': old['text']});
    }
    if (old?['text'] == null || data['text'] != null) {
      dao.putDraft(key, {...data, 'reason': reason});
    }
    dao.changed(id, 'work');
  }
}
