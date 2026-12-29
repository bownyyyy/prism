import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:path/path.dart' as p;
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:sqlite3/sqlite3.dart';

/// References are private SQL rows, never trusted fields on incoming objects.
/// A file is durable before publishing its link. Deletion follows COMMIT, so a
/// rollback cannot remove a still-referenced file, even for shared content.
final class MediaCache {
  MediaCache(this._db, Directory parent, Uint8List key, {required this.limit})
    : directory = Directory(p.join(parent.path, 'media')),
      _key = SecretKeyData(key, overwriteWhenDestroyed: true);

  final Database _db;
  final Directory directory;
  final int limit;
  final SecretKeyData _key;
  final _aes = DartAesGcm.with256bits();
  static final _dataUrl = RegExp(r'^data:[a-zA-Z0-9./+_-]*;base64,');
  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  final _affected = <String>{};
  final _verified = <String>{};
  bool _trim = false;
  int _lastTouch = 0;
  int get _touch {
    final now = DateTime.now().microsecondsSinceEpoch;
    return _lastTouch = now > _lastTouch ? now : _lastTouch + 1;
  }

  File _file(String hash) {
    if (!_hash.hasMatch(hash)) throw const FormatException('Invalid content reference');
    return File(p.join(directory.path, '$hash.enc'));
  }

  static List<int> _aad(String hash) => utf8.encode('Prism.Next/media/1/$hash');

  bool _reusable(String hash) {
    if (_verified.contains(hash)) return true;
    if (_db.select('SELECT 1 FROM media_blobs WHERE hash=?', [hash]).isEmpty) return false;
    try {
      _read(hash);
      return true;
    } on SecretBoxAuthenticationError {
      return false;
    } on ArgumentError {
      return false;
    } on FileSystemException {
      return false;
    }
  }

  String _store(Uint8List bytes) {
    final hash = sha256.convert(bytes).toString();
    final file = _file(hash);
    _affected.add(hash);
    if (!file.existsSync() || !_reusable(hash)) {
      directory.createSync(recursive: true);
      final box = _aes.encryptSync(bytes, secretKeyData: _key, aad: _aad(hash));
      final temp = File('${file.path}.${PrismIds.operationId().substring(3)}.tmp');
      try {
        temp.writeAsBytesSync(box.concatenation(), flush: true);
        temp.renameSync(file.path);
      } finally {
        if (temp.existsSync()) temp.deleteSync();
      }
    }
    _verified.add(hash);
    _db.execute(
      '''INSERT INTO media_blobs VALUES(?,?,?)
      ON CONFLICT(hash) DO UPDATE SET touched=excluded.touched''',
      [hash, bytes.length, _touch],
    );
    return hash;
  }

  List<int> _read(String hash) {
    final box = SecretBox.fromConcatenation(
      _file(hash).readAsBytesSync(),
      nonceLength: 12,
      macLength: 16,
    );
    final bytes = _aes.decryptSync(box, secretKeyData: _key, aad: _aad(hash));
    if (sha256.convert(bytes).toString() != hash) throw StateError('Invalid media content');
    _db.execute('UPDATE media_blobs SET touched=? WHERE hash=?', [_touch, hash]);
    return bytes;
  }

  void unlink(String owner) {
    final rows = _db.select('SELECT hash FROM media_links WHERE owner=?', [owner]);
    if (rows.isEmpty) return;
    _affected.addAll(rows.map((r) => r['hash']! as String));
    _db.execute('DELETE FROM media_links WHERE owner=?', [owner]);
  }

  /// Only paths recorded locally can restore hidden data. Never interpret
  /// a content hash or a slot path supplied by a peer as a capability.
  void restorePlaceholders(String owner, Json original, Json result) {
    for (final link in _db.select('SELECT path FROM media_links WHERE owner=?', [owner])) {
      final path = jsonDecode(link['path']! as String) as List<Object?>;
      Object? restore(Object? old, Object? current, int depth) {
        if (depth == path.length) return current ?? old;
        final key = path[depth];
        if (old is Json && current is Json && key is String && current.containsKey(key)) {
          return <String, Object?>{...current, key: restore(old[key], current[key], depth + 1)};
        }
        if (old is List<Object?> &&
            current is List<Object?> &&
            key is int &&
            key < current.length) {
          final copy = [...current];
          copy[key] = restore(old[key], current[key], depth + 1);
          return copy;
        }
        return current;
      }

      final first = path.first! as String;
      result[first] = restore(original[first], result[first], 1);
    }
  }

  /// Replace only media slots with null. Path, order and data URL prefix are
  /// remembered separately, so partial edits preserve original wire bytes.
  Json pack(String owner, Json value, {bool pinned = true, bool retainPlaceholders = false}) {
    final prior = <String, Row>{
      if (retainPlaceholders)
        for (final row in _db.select('SELECT * FROM media_links WHERE owner=?', [owner]))
          row['path']! as String: row,
    };
    unlink(owner);
    Object? visit(Object? node, List<Object> path, {bool media = false}) {
      // Autosaving a draft from the fast boot snapshot need not decrypt,
      // decode or re-encrypt a multi-megabyte photo on every keystroke.
      if (node == null && media && prior.isNotEmpty) {
        final location = jsonEncode(path);
        final existing = prior[location];
        if (existing != null) {
          _db.execute('INSERT INTO media_links VALUES(?,?,?,?,?)', [
            owner,
            location,
            existing['hash'],
            existing['prefix'],
            existing['pinned'],
          ]);
        }
        return null;
      }
      if (node is Json) {
        return <String, Object?>{
          for (final e in node.entries)
            e.key: visit(
              e.value,
              [...path, e.key],
              media:
                  const {'photo', 'photos', 'url', 'values'}.contains(e.key) ||
                  media && path.contains('values'),
            ),
        };
      }
      if (node is List<Object?>) {
        return [
          for (var i = 0; i < node.length; i++) visit(node[i], [...path, i], media: media),
        ];
      }
      if (!media || node is! String || !node.startsWith('data:')) return node;
      var prefix = _dataUrl.firstMatch(node)?[0] ?? '';
      Uint8List? content;
      if (prefix.isNotEmpty) {
        try {
          final encoded = node.substring(prefix.length);
          final bytes = base64Decode(encoded);
          if (base64Encode(bytes) == encoded) content = bytes;
        } on FormatException {
          // Legacy data URLs without canonical base64 must still round-trip.
        }
      }
      if (content == null) {
        prefix = '';
        content = utf8.encode(node);
      }
      final hash = _store(content);
      _db.execute('INSERT INTO media_links VALUES(?,?,?,?,?)', [
        owner,
        jsonEncode(path),
        hash,
        prefix,
        pinned ? 1 : 0,
      ]);
      return null;
    }

    return visit(value, const [])! as Json;
  }

  /// [value] is a newly decoded mutable JSON tree, never a frozen domain model.
  Json expand(String owner, Json value) {
    final links = _db.select('SELECT * FROM media_links WHERE owner=?', [owner]);
    for (final link in links) {
      final path = jsonDecode(link['path']! as String) as List<Object?>;
      Object? node = value;
      for (final step in path.take(path.length - 1)) {
        node = node is Json ? node[step] : (node as List<Object?>)[step! as int];
      }
      final content = _read(link['hash']! as String);
      final prefix = link['prefix']! as String;
      final url = prefix.isEmpty ? utf8.decode(content) : prefix + base64Encode(content);
      if (node is Json) {
        node[path.last! as String] = url;
      } else {
        (node as List<Object?>)[path.last! as int] = url;
      }
    }
    return value;
  }

  void remember(String id, int v, Json media) {
    final owner = 'cache/$id/$v';
    final stripped = pack(owner, media, pinned: false);
    _db.execute('INSERT OR REPLACE INTO media_downloads VALUES(?,?)', [
      owner,
      jsonEncode(stripped),
    ]);
    _trim = true;
  }

  /// Cheap list projection. Decryption and integrity checks happen on demand.
  bool hasDownload(String id, int v) => _db.select(
    'SELECT 1 FROM media_downloads WHERE owner=? LIMIT 1',
    ['cache/$id/$v'],
  ).isNotEmpty;

  Json? cached(String id, int v) {
    final owner = 'cache/$id/$v';
    final rows = _db.select('SELECT payload_json FROM media_downloads WHERE owner=?', [owner]);
    if (rows.isEmpty) return null;
    try {
      return expand(owner, jsonDecode(rows.single['payload_json']! as String) as Json);
    } on FileSystemException {
      forget(owner);
    } on SecretBoxAuthenticationError {
      forget(owner);
    } on ArgumentError {
      forget(owner);
    }
    return null;
  }

  void forget(String owner) {
    unlink(owner);
    _db.execute('DELETE FROM media_downloads WHERE owner=?', [owner]);
  }

  void forgetDownloads([String? id]) {
    for (final row in _db.select('SELECT owner FROM media_downloads WHERE owner GLOB ?', [
      id == null ? 'cache/*' : 'cache/$id/*',
    ])) {
      forget(row['owner']! as String);
    }
  }

  void _evict() {
    final entries = _db.select('''SELECT hash,size FROM media_blobs b WHERE
      NOT EXISTS (SELECT 1 FROM media_links l WHERE l.hash=b.hash AND l.pinned=1)
      ORDER BY touched DESC''');
    var size = 0;
    for (final blob in entries) {
      size += blob['size']! as int;
      if (size <= limit) continue;
      for (final r in _db.select('SELECT DISTINCT owner FROM media_links WHERE hash=?', [
        blob['hash'],
      ])) {
        forget(r['owner']! as String);
      }
    }
  }

  /// Also removes orphaned encrypted files left by a process termination in
  /// the window between the filesystem rename and the database commit.
  void recover() {
    if (!directory.existsSync()) return;
    for (final file in directory.listSync(followLinks: false).whereType<File>()) {
      final name = p.basename(file.path);
      if (RegExp(r'^[a-f0-9]{64}\.enc\.[a-f0-9]{32}\.tmp$').hasMatch(name)) {
        file.deleteSync();
      } else if (name.endsWith('.enc') && _hash.hasMatch(p.basenameWithoutExtension(name))) {
        _affected.add(p.basenameWithoutExtension(name));
      }
    }
    _trim = true;
    afterTransaction();
  }

  void afterTransaction() {
    _verified.clear();
    if (_affected.isEmpty && !_trim) return;
    if (_trim) {
      _trim = false;
      _db.execute('BEGIN IMMEDIATE');
      try {
        _evict();
        _db.execute('COMMIT');
      } catch (_) {
        if (!_db.autocommit) _db.execute('ROLLBACK');
        _trim = true;
      }
    }
    for (final hash in _affected.toList()) {
      if (_db.select('SELECT 1 FROM media_links WHERE hash=? LIMIT 1', [hash]).isEmpty) {
        final file = _file(hash);
        try {
          if (file.existsSync()) file.deleteSync();
          _db.execute('DELETE FROM media_blobs WHERE hash=?', [hash]);
        } on FileSystemException {
          continue; // Retry a busy file after the next transaction or on open.
        }
      }
      _affected.remove(hash);
    }
  }

  void close() => _key.destroy();
}
