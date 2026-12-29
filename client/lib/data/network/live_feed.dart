import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/domain/models/assistant.dart';

typedef Preview = ({String conversationId, String workId, String runId, String text});

final class _Run {
  _Run(Delta event, this.version)
    : workId = event.workId,
      conversationId = event.conversationId,
      runId = event.runId;
  final String workId;
  final String conversationId;
  final String runId;
  final int version;
  final buffer = StringBuffer();
  int seq = 0;
  int bytes = 0;
  bool pending = false;
}

/// Only this object holds temporary fragments. It has a read-only lookup for
/// work and no database writer. Empty text revokes a published preview.
final class LiveFeed {
  LiveFeed({
    required this.connect,
    required this.sync,
    required this.work,
    required this.emit,
    this.backoffBase = const Duration(milliseconds: 500),
  });
  static const frame = Duration(milliseconds: 33);
  static const maxBytes = 512 * 1024;
  final FeedConnection Function() connect;
  final Future<void> Function() sync;
  final WorkObject? Function(String id) work;
  final void Function(Preview value) emit;
  final Duration backoffBase;
  final _runs = <String, _Run>{};
  final _refused = <String>{};
  FeedConnection? _connection;
  Timer? _frame;
  Timer? _retry;
  int _generation = 0, _failures = 0, _bytes = 0;
  bool _foreground = false, _closed = false;
  bool get connected => _connection != null;
  int get bufferedBytes => _bytes;

  void setForeground(bool active) {
    if (_closed || _foreground == active) return;
    _foreground = active;
    if (!active) {
      _disconnect(retry: false);
    } else {
      _failures = 0;
      _start();
    }
  }

  void _start() {
    if (_closed || !_foreground || _connection != null) return;
    _retry?.cancel();
    unawaited(_read(++_generation));
  }

  Future<void> _read(int generation) async {
    var revoked = false;
    try {
      final connection = _connection = connect();
      await for (final event in connection.events) {
        if (generation != _generation) return;
        if (event is Changed) {
          // Do not race the first token against its work and run revisions.
          await sync();
          if (generation != _generation) return;
          invalidate();
          if (generation != _generation) return;
        } else if (event is Delta) {
          _accept(event);
          if (generation != _generation) return;
        }
        _failures = 0;
      }
    } on ApiException catch (e) {
      revoked = e.status == 403;
    } catch (_) {
      // EOF, a bad line and socket errors all annul the run. No body is logged.
    } finally {
      if (generation == _generation) _disconnect(retry: !revoked);
    }
  }

  bool _validateRun(_Run run) {
    final w = work(run.workId);
    // Completion of one conversation is not a transport failure. Remove
    // only that run and leave other conversations on this connection alive.
    if (w != null && (w.status == 'completed' || w.status == 'failed')) {
      _refuse(run.runId);
      _runs.remove(run.runId);
      _bytes -= run.bytes;
      emit((conversationId: run.conversationId, workId: run.workId, runId: run.runId, text: ''));
      return false;
    }
    final valid =
        w != null &&
        w.id == run.workId &&
        !w.deleted &&
        w.v == run.version &&
        w.status == 'running' &&
        w.runId == run.runId &&
        w.conversationId == run.conversationId;
    if (!valid) _discard(run.runId);
    return valid;
  }

  void _accept(Delta delta) {
    if (_refused.contains(delta.runId)) return;
    final w = work(delta.workId);
    final existing = _runs[delta.runId];
    if (w == null ||
        w.id != delta.workId ||
        w.deleted ||
        w.status != 'running' ||
        w.runId != delta.runId ||
        w.conversationId != delta.conversationId) {
      if (existing != null) _discard(delta.runId);
      return;
    }
    final run = existing ?? _Run(delta, w.v);
    final count = utf8.encode(delta.text).length;
    if (delta.seq != run.seq + 1 ||
        run.workId != delta.workId ||
        run.conversationId != delta.conversationId ||
        run.version != w.v ||
        _bytes + count > maxBytes ||
        existing == null && _runs.length >= 8) {
      _discard(delta.runId);
      return;
    }
    _runs[run.runId] = run;
    _bytes += count;
    run.bytes += count;
    run.seq = delta.seq;
    run.buffer.write(delta.text);
    run.pending = true;
    _frame ??= Timer(frame, _flush);
  }

  void _flush() {
    _frame = null;
    for (final run in _runs.values.toList()) {
      if (!_validateRun(run)) {
        if (_runs.isEmpty) return;
        continue;
      }
      if (!run.pending) continue;
      run.pending = false;
      emit((
        conversationId: run.conversationId,
        workId: run.workId,
        runId: run.runId,
        text: run.buffer.toString(),
      ));
    }
  }

  /// Called synchronously after work/policy commits and before stop, cancel or
  /// pairing replacement can be observed by a subsequent UI request.
  void invalidate({String? stopping, bool all = false}) {
    if (_closed) return;
    if (all || stopping != null) {
      _disconnect(retry: true);
      return;
    }
    for (final run in _runs.values.toList()) {
      if (!_validateRun(run) && _runs.isEmpty) return;
    }
  }

  void _discard(String id) {
    _refuse(id);
    _disconnect(retry: true);
  }

  void _refuse(String id) {
    _refused.add(id);
    if (_refused.length > 64) _refused.remove(_refused.first);
  }

  void _disconnect({required bool retry}) {
    _generation++;
    _retry?.cancel();
    _frame?.cancel();
    _frame = null;
    _connection?.close();
    _connection = null;
    final runs = _runs.values.toList();
    _runs.clear();
    _bytes = 0;
    for (final run in runs) {
      _refuse(run.runId);
      emit((conversationId: run.conversationId, workId: run.workId, runId: run.runId, text: ''));
    }
    if (retry && _foreground && !_closed) {
      final delay = min(30000, backoffBase.inMilliseconds * (1 << min(_failures++, 10)));
      _retry = Timer(Duration(milliseconds: delay), _start);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _disconnect(retry: false);
    _refused.clear();
  }
}
