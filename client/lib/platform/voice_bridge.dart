import 'dart:typed_data';

typedef PcmFrame = ({Uint8List pcm, double decibels});

enum AudioFailure implements Exception { permission, unavailable, interrupted }

/// Native code only captures 40 ms of mono signed 16-bit little-endian PCM.
/// Subscribe before starting. Stop is idempotent even during a permission dialog.
abstract interface class AudioCapture {
  Stream<PcmFrame> get frames;
  Future<void> start();
  Future<void> stop();
}
