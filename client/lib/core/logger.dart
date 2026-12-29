import 'dart:convert';
import 'dart:developer' as developer;

import 'package:prism_client/core/clock.dart';

enum PrismEvent { firstFrame, frameworkError, platformError }

/// A closed schema avoids leaking arbitrary strings through exception messages,
/// nested data, stack traces, routes, user identifiers or object.toString().
final class PrismLogger {
  PrismLogger({void Function(String)? sink, PrismClock? clock})
    : _sink = sink ?? _write,
      _clock = clock ?? PrismClock();

  final void Function(String) _sink;
  final PrismClock _clock;

  static void _write(String message) => developer.log(message, name: 'Prism');

  void record(PrismEvent event, {Duration? elapsed, Object? error}) {
    _sink(
      jsonEncode(<String, Object>{
        'at': _clock.utcIso(),
        'event': event.name,
        if (elapsed != null) 'elapsedMs': elapsed.inMilliseconds,
        if (error != null) 'error': '[redacted]',
      }),
    );
  }
}
