import 'dart:convert';

import 'package:prism_client/core/constants.dart';

abstract final class BuildVersion {
  static const version = PrismConstants.version;
  static const build = PrismConstants.build;
  static const channel = 'stable';
  static const applicationId = 'app.prism.generation.nativeapp';
}

enum UpdatePlatform { windows, android }

/// Mirrors are opt-in, origin scoped, and never inherit a previous mirror's
/// conditional request or cached release. Validate redirects separately.
final class ReleaseOrigin {
  ReleaseOrigin([String mirrorUrl = '']) : mirror = _mirror(mirrorUrl);

  static const _hosts = {
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };
  static final latest = Uri.https(
    'github.com',
    '/bownyyyy/prism/releases/latest/download/release-manifest.json',
  );
  final Uri? mirror;

  static Uri? _mirror(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final uri = _https(text);
    if (uri.hasQuery ||
        RegExp(r'(^|/)(\.|%2e){1,2}(/|$)', caseSensitive: false).hasMatch(text) ||
        uri.pathSegments.any((s) => s.contains('/') || s.contains(r'\'))) {
      throw const FormatException('Invalid mirror prefix');
    }
    return uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');
  }

  static Uri _https(String text) {
    final uri = Uri.tryParse(text);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.host.contains('%') ||
        !RegExp(r'^https://[^/@?#\s\\]+(?:[/?]|$)', caseSensitive: false).hasMatch(text) ||
        uri.userInfo.isNotEmpty ||
        uri.authority.contains('@') ||
        uri.hasFragment ||
        uri.port < 1 ||
        uri.port > 65535 ||
        RegExp(r'[\s\\\x00-\x1f]').hasMatch(text)) {
      throw const FormatException('Invalid release URL');
    }
    return uri;
  }

  Uri validate(String text) {
    final uri = _https(text);
    if (!(_hosts.contains(uri.host) && uri.port == 443) && uri.origin != mirror?.origin) {
      throw const FormatException('Untrusted release URL');
    }
    return uri;
  }

  Uri requestUri(Uri url) {
    validate(url.toString());
    final prefix = mirror;
    if (prefix == null || url.host != 'github.com' || url.origin == prefix.origin) return url;
    return validate(
      prefix
          .resolveUri(Uri(pathSegments: url.pathSegments, query: url.hasQuery ? url.query : null))
          .toString(),
    );
  }
}

typedef _Json = Map<String, Object?>;

T _field<T>(_Json source, String name) {
  final value = source[name];
  if (value is! T) throw FormatException('Invalid $name');
  return value;
}

int _positive(_Json data, String name) {
  final value = _field<int>(data, name);
  if (value <= 0 || value > 0x7fffffff) throw FormatException('Invalid $name');
  return value;
}

final _digest = RegExp(r'^[0-9a-f]{64}$');

DateTime _timestamp(String value) {
  final match = RegExp(
    r'^(\d{4})-(\d\d)-(\d\d)T([01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
  ).firstMatch(value);
  if (match == null) throw const FormatException('Missing release timestamp');
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    throw const FormatException('Invalid release date');
  }
  return DateTime.parse(value);
}

String _sha(Object? value) {
  if (value is! String || !_digest.hasMatch(value)) throw const FormatException('Invalid SHA-256');
  return value;
}

/// Archive names never determine the local name of a downloaded executable.
base class ReleaseAsset {
  ReleaseAsset._(_Json data, ReleaseOrigin origin, this.filename)
    : url = origin.validate(_field(data, 'url')),
      size = _positive(data, 'size'),
      sha256 = _sha(data['sha256']) {
    if (size > 512 * 1024 * 1024) throw const FormatException('Package too large');
  }

  final Uri url;
  final String sha256, filename;
  final int size;
}

final class WindowsDeltaAsset extends ReleaseAsset {
  WindowsDeltaAsset._(_Json data, ReleaseOrigin origin, this.fromBuild)
    : targetFiles = _targets(_field(data, 'targetFiles')),
      super._(data, origin, 'Prism-Windows-x64-delta-from-$fromBuild.zip');

  final int fromBuild;
  final Map<String, String> targetFiles;

  static Map<String, String> _targets(_Json files) {
    if (files.isEmpty || files.length > 512) throw const FormatException('Invalid target count');
    final targets = <String, String>{};
    final seen = <String>{};
    final reserved = RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)', caseSensitive: false);
    for (final entry in files.entries) {
      final name = entry.key;
      if (name.length > 240 ||
          !(name == 'prism_client.exe' ||
              name.startsWith('data/') ||
              (!name.contains('/') && name.toLowerCase().endsWith('.dll'))) ||
          !seen.add(name.toLowerCase()) ||
          name
              .split('/')
              .any(
                (part) =>
                    !RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$').hasMatch(part) ||
                    part.endsWith('.') ||
                    reserved.hasMatch(part),
              ) ||
          RegExp(r'\.(sqlite|db|dpapi|key)', caseSensitive: false).hasMatch(name)) {
        throw const FormatException('Invalid delta path');
      }
      targets[name] = _sha(entry.value);
    }
    return Map.unmodifiable(targets);
  }
}

final class AndroidApkAsset extends ReleaseAsset {
  AndroidApkAsset._(_Json data, ReleaseOrigin origin)
    : applicationId = _field(data, 'applicationId'),
      signerSha256 = _sha(data['signerSha256']),
      super._(data, origin, 'Prism-Android.apk') {
    if (applicationId != BuildVersion.applicationId) {
      throw const FormatException('Wrong Android application');
    }
  }
  final String applicationId, signerSha256;
}

final class ReleaseManifest {
  ReleaseManifest._(_Json data, _Json windows, ReleaseOrigin origin)
    : version = _field(data, 'version'),
      build = _positive(data, 'build'),
      channel = _field(data, 'channel'),
      publishedAt = _timestamp(_field(data, 'publishedAt')),
      minSupportedBuild = _positive(data, 'minSupportedBuild'),
      notes = _field(data, 'notes'),
      releaseUrl = origin.validate(_field(data, 'releaseUrl')),
      installer = ReleaseAsset._(_field(windows, 'installer'), origin, 'Prism-Setup-x64.exe'),
      portable = ReleaseAsset._(_field(windows, 'portable'), origin, 'Prism-Windows-x64.zip'),
      apk = AndroidApkAsset._(_field(_field<_Json>(data, 'android'), 'apk'), origin),
      delta = windows['delta'] == null
          ? null
          : WindowsDeltaAsset._(
              _field(windows, 'delta'),
              origin,
              _positive(_field(windows, 'delta'), 'fromBuild'),
            ) {
    if (_field<int>(data, 'schema') != 1 ||
        !RegExp(
          r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(-(alpha|beta|rc)(\.\d+)?)?$',
        ).hasMatch(version) ||
        !const {'stable', 'beta', 'alpha', 'rc'}.contains(channel) ||
        (version.contains('-') && version.split('-').last.split('.').first != channel) ||
        !publishedAt.isUtc ||
        minSupportedBuild > build ||
        notes.length > 64000 ||
        (delta != null && delta!.fromBuild >= build)) {
      throw const FormatException('Invalid release metadata');
    }
  }

  factory ReleaseManifest.parse(String raw, {ReleaseOrigin? origin, int? currentBuild}) {
    final data = jsonDecode(raw);
    if (data is! _Json) throw const FormatException('Invalid release manifest');
    final manifest = ReleaseManifest._(data, _field(data, 'windows'), origin ?? ReleaseOrigin());
    if (currentBuild != null && manifest.build <= currentBuild) {
      throw const FormatException('Not an upgrade');
    }
    return manifest;
  }

  final String version, channel, notes;
  final int build, minSupportedBuild;
  final DateTime publishedAt;
  final Uri releaseUrl;
  final ReleaseAsset installer, portable;
  final WindowsDeltaAsset? delta;
  final AndroidApkAsset apk;

  ReleaseAsset select(
    UpdatePlatform platform, {
    required int currentBuild,
    bool writable = false,
    bool fallback = false,
  }) {
    if (build <= currentBuild) throw const FormatException('Not an upgrade');
    if (platform == UpdatePlatform.android) return apk;
    if (!fallback &&
        writable &&
        delta?.fromBuild == currentBuild &&
        currentBuild >= minSupportedBuild) {
      return delta!;
    }
    return installer;
  }
}
