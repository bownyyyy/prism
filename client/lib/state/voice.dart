import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/voice/xfyun_iat.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/state/session.dart';

VoiceIssue voiceFailure(WorkerFailure error) => switch (error.code) {
  FailureCode.network => VoiceIssue.offline,
  FailureCode.api when error.status == 503 => VoiceIssue.notConfigured,
  FailureCode.api => VoiceIssue.fromCode(error.status),
  FailureCode.clockSkew => VoiceIssue.clockSkew,
  FailureCode.stale || FailureCode.denied || FailureCode.invalid => VoiceIssue.authFailed,
  _ => VoiceIssue.networkLost,
};

final voiceSessionProvider = Provider<VoiceSession Function()>((ref) {
  final audio = ref.watch(platformProvider).audio;
  final library = ref.watch(libraryProvider);
  return () => XfyunIatClient(
    audio: audio,
    ticket: () async {
      try {
        return await library.request(const RequestVoiceTicket());
      } on WorkerFailure catch (e) {
        throw voiceFailure(e);
      }
    },
  );
});
