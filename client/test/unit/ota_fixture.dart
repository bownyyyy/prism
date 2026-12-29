import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:prism_client/data/update/update_manifest.dart';
import 'package:prism_client/data/update/update_service.dart';

const packageBytes = [1, 2, 3, 4, 5, 6];
final signer = 'a' * 64;
typedef JsonMap = Map<String, Object?>;

JsonMap releaseData({int build = BuildVersion.build + 1, String version = '2.0.1'}) {
  JsonMap asset(String name) => {
    'url': 'https://github.com/bownyyyy/prism/releases/download/v$version/$name',
    'sha256': sha256.convert(packageBytes).toString(),
    'size': packageBytes.length,
  };
  return {
    'schema': 1,
    'version': version,
    'build': build,
    'minSupportedBuild': 1,
    'channel': 'stable',
    'publishedAt': '2026-12-29T12:00:00Z',
    'notes': '优化草稿保存',
    'releaseUrl': 'https://github.com/bownyyyy/prism/releases/tag/v$version',
    'windows': <String, Object?>{
      'installer': asset('setup.exe'),
      'portable': asset('portable.zip'),
      if (build > BuildVersion.build)
        'delta': <String, Object?>{
          ...asset('delta.zip'),
          'fromBuild': BuildVersion.build,
          'targetFiles': {'data/app.so': 'c' * 64},
        },
    },
    'android': <String, Object?>{
      'apk': <String, Object?>{
        ...asset('android.apk'),
        'applicationId': BuildVersion.applicationId,
        'signerSha256': signer,
      },
    },
  };
}

UpdateResponse manifestReply([JsonMap? data]) => UpdateResponse(
  200,
  Stream.value(utf8.encode(jsonEncode(data ?? releaseData()))),
  headers: {'etag': '"prism1"'},
);

class TestTransport implements UpdateTransport {
  TestTransport(this.reply);
  final UpdateResponse Function(Uri, Map<String, String>) reply;
  bool closed = false;
  @override
  Future<UpdateResponse> get(Uri uri, Map<String, String> headers) async => reply(uri, headers);
  @override
  void close() => closed = true;
}
