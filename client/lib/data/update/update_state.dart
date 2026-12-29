import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prism_client/data/update/update_manifest.dart';
import 'package:prism_client/data/update/update_service.dart';

enum UpdatePhase { idle, checking, downloading, verified, installing, permission }

/// Lives beside staging, outside the SQLCipher object and backup graphs.
final class UpdatePreferences {
  bool autoCheck = true;
  DateTime? lastCheckedAt;
  int? dismissedBuild;
  String mirrorUrl = '';
  String? etag, cachedManifest;

  bool due(DateTime now, {required bool online}) =>
      autoCheck &&
      online &&
      (lastCheckedAt == null || now.difference(lastCheckedAt!) >= const Duration(hours: 24));

  void setMirror(String text) {
    final prefix = ReleaseOrigin(text).mirror?.toString() ?? '';
    if (prefix == mirrorUrl) return;
    mirrorUrl = prefix;
    etag = cachedManifest = null;
    lastCheckedAt = null;
    dismissedBuild = null;
  }

  static File _file(Directory dir) => File(p.join(dir.path, 'preferences.json'));

  static Future<UpdatePreferences> read(Directory dir) async {
    final prefs = UpdatePreferences();
    final file = _file(dir);
    if (!await file.exists() ||
        await FileSystemEntity.isLink(file.path) ||
        await file.length() > UpdateService.maxManifestBytes * 3) {
      return prefs;
    }
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is! Map<String, Object?>) return prefs;
      prefs.autoCheck = json['autoCheck'] != false;
      if (json['mirrorUrl'] case final String value) prefs.setMirror(value);
      if (json['lastCheckedAt'] case final String value) {
        prefs.lastCheckedAt = DateTime.tryParse(value);
      }
      if (json['dismissedBuild'] case final int build) prefs.dismissedBuild = build;
      if (json['cachedManifest'] case final String raw) {
        ReleaseManifest.parse(raw, origin: ReleaseOrigin(prefs.mirrorUrl));
        prefs.cachedManifest = raw;
        if (json['etag'] case final String tag when !tag.contains(RegExp(r'[\r\n]'))) {
          prefs.etag = tag;
        }
      }
    } on FormatException {
      // A corrupt cache may never supply an unvalidated installer or mirror.
    }
    return prefs;
  }

  Future<void> save(Directory dir) async {
    await dir.create(recursive: true);
    final destination = _file(dir);
    final temp = File('${destination.path}.tmp');
    if (await FileSystemEntity.isLink(temp.path) || await FileSystemEntity.isLink(dir.path)) {
      throw const FileSystemException('Unsafe update directory');
    }
    await temp.writeAsString(
      jsonEncode({
        'autoCheck': autoCheck,
        'lastCheckedAt': lastCheckedAt?.toUtc().toIso8601String(),
        'mirrorUrl': mirrorUrl,
        'dismissedBuild': dismissedBuild,
        'etag': etag,
        'cachedManifest': cachedManifest,
      }),
      flush: true,
    );
    await temp.rename(destination.path);
  }
}
