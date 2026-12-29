part of 'data_worker.dart';

/// The picker supplies bytes from an explicitly chosen file. No path coming
/// from a server, note or draft is ever opened on the device.
typedef PickedContent = ({String name, Uint8List bytes});
typedef MediaContents = ({List<Uint8List> images, List<PickedContent> files});

final class ReadMedia extends DataRequest<MediaContents> {
  const ReadMedia(this.id, this.version, {this.localOnly = false});
  final String id;
  final int version;
  final bool localOnly;
  @override
  Future<MediaContents> _run(_Runtime r) async {
    final head = r.dao.visible(id);
    if (head == null || head.v != version) throw const StaleRevision();
    final MediaResult media;
    if (localOnly && head.deferred != null) {
      final cached = r.dao.write(() => r.dao.db.media.cached(id, version));
      if (cached == null) return (images: <Uint8List>[], files: <PickedContent>[]);
      media = MediaResult(cached);
    } else {
      media = await r.media(id, version);
    }
    Uint8List decode(String url) {
      final data = UriData.parse(url);
      if (!data.isBase64) throw const FormatException('Invalid media');
      return data.contentAsBytes();
    }

    return (
      images: [
        for (final s in [if (media.photo != null) media.photo!, ...media.photos]) decode(s),
      ],
      files: [
        for (final file in media.files)
          (name: p.basename(file.string('name') ?? '附件'), bytes: decode(file.string('url')!)),
      ],
    );
  }
}

final class ReadDraftHeader extends DataRequest<Json?> {
  const ReadDraftHeader(this.key);
  final String key;
  @override
  Json? _run(_Runtime r) => r.dao.draft(key, media: false);
}

final class AppendDraftMedia extends DataRequest<Json> {
  const AppendDraftMedia(this.key, this.picked);
  final String key;
  final List<PickedContent> picked;
  @override
  Json _run(_Runtime r) => r.dao.write(() {
    final d = r.dao.draft(key) ?? const <String, Object?>{};
    final photos = [...d.list<String>('photos')];
    final files = [...d.list<Json>('files')];
    final names = [...d.list<String>('mediaNames')];
    if (picked.isEmpty || picked.length > 16) throw ArgumentError('Invalid file count');
    for (final file in picked) {
      if (file.bytes.isEmpty || file.bytes.length > 8 * 1024 * 1024) {
        throw ArgumentError('Invalid file size');
      }
      final name = p.basename(file.name);
      final mime = switch (p.extension(name).toLowerCase()) {
        '.jpeg' || '.jpg' => 'image/jpeg',
        '.png' => 'image/png',
        '.webp' => 'image/webp',
        '.gif' => 'image/gif',
        '.avif' => 'image/avif',
        '.heic' => 'image/heic',
        '.heif' => 'image/heif',
        '.bmp' => 'image/bmp',
        '.pdf' => 'application/pdf',
        '.txt' || '.md' => 'text/plain',
        _ => 'application/octet-stream',
      };
      final url = 'data:$mime;base64,${base64Encode(file.bytes)}';
      if (mime.startsWith('image/')) {
        photos.add(url);
      } else {
        files.add({'name': name, 'url': url});
      }
      names.add(name);
    }
    final next = <String, Object?>{
      ...d,
      if (photos.isNotEmpty) 'photos': photos,
      if (files.isNotEmpty) 'files': files,
      'mediaNames': names,
    };
    if (utf8.encode(jsonEncode(next)).length >= 12 * 1024 * 1024) throw ArgumentError('Too large');
    r.dao.putDraft(key, next);
    return r.dao.draft(key, media: false)!;
  });
}

/// Draft labels are in picker order, while the stored media arrays group
/// images and files separately. Always re-pack full bytes after removing one.
final class RemoveDraftMedia extends DataRequest<Json> {
  const RemoveDraftMedia(this.key, this.index);
  final String key;
  final int index;

  @override
  Json _run(_Runtime r) => r.dao.write(() {
    final draft = r.dao.draft(key);
    if (draft == null) throw const StaleRevision();
    final next = {...draft};
    final names = [...draft.list<String>('mediaNames')];
    final files = draft.list<Json>('files');
    final images = (draft['photo'] == null ? 0 : 1) + draft.list<String>('photos').length;
    var slot = index;
    // Imported drafts may have no labels. In that case use display order.
    if (names.length == images + files.length && index >= 0 && index < names.length) {
      var file = 0, image = 0;
      for (final name in names.take(index + 1)) {
        if (file < files.length && files[file]['name'] == name) {
          slot = images + file++;
        } else {
          slot = image++;
        }
      }
      names.removeAt(index);
    } else {
      names.clear();
    }
    removeAttachmentAt(next, slot);
    if (names.isEmpty) {
      next.remove('mediaNames');
    } else {
      next['mediaNames'] = names;
    }
    r.dao.putDraft(key, next);
    return r.dao.draft(key, media: false)!;
  });
}

/// A single SQLCipher transaction materializes attachments + message/note
/// and consumes the exact draft. Network availability is irrelevant.
final class SubmitCapture extends DataRequest<PrismObject> {
  const SubmitCapture(
    this.key,
    this.fields, {
    required this.send,
    this.source,
    this.opId,
    this.conversationId = PrismConstants.mainConversationId,
    this.createConversation = false,
    this.origin,
    this.sourceConversationId,
  });
  final String conversationId;
  final bool createConversation;
  final RecordOrigin? origin;
  final String? sourceConversationId;
  final String key;
  final Json fields;
  final bool send;
  final SourceRef? source;
  final String? opId;
  @override
  PrismObject _run(_Runtime r) {
    final data = {...?r.dao.draft(key, media: false), ...fields};
    final draft = r.dao.draft(key);
    final text = data.string('text') ?? '';
    final title = data.string('title')?.trim() ?? '';
    final local = data['local'] == true || data['localOnly'] == true;
    final just = data['just'] == true;
    final media = <String, Object?>{
      for (final k in ['photo', 'photos', 'files'])
        if (data.containsKey(k) && draft?[k] != null) k: draft![k],
    };
    final edits = <Edit>[];
    if (send) {
      if (local || just || text.trim().isEmpty && media.isEmpty) throw StateError('Unable to send');
      if (createConversation) {
        final first = String.fromCharCodes(text.trim().runes.take(30)).split('\n').first;
        edits.add(
          Edit('conversation', {
            'title': first.isEmpty ? '语音对话' : first,
            'status': 'active',
          }, id: conversationId),
        );
      }
      final refs = <SourceRef>[?source];
      if (media.isNotEmpty) {
        final id = PrismIds.operationId();
        final first = (media['photos'] as List<Object?>?)?.firstOrNull;
        final attachment = {...media};
        if (first != null && !media.containsKey('photo')) {
          attachment['photo'] = first;
          final rest = media.list<String>('photos').skip(1).toList();
          if (rest.isEmpty) {
            attachment.remove('photos');
          } else {
            attachment['photos'] = rest;
          }
        }
        edits.add(
          Edit('attachment', {
            'title': data.list<String>('mediaNames').firstOrNull ?? '附件',
            ...attachment,
          }, id: id),
        );
        refs.add(SourceRef(id, v: 1));
      }
      edits.add(
        Edit('message', {
          'text': text,
          'conversationId': conversationId,
          'role': 'user',
          'mode': 'queue',
          if (refs.isNotEmpty) 'refs': [for (final ref in refs) ref.toJson()],
        }, refs: refs.isEmpty ? null : refs),
      );
    } else {
      edits.add(
        Edit('record', {
          if (title.isNotEmpty && text.trim().isNotEmpty) 'title': title,
          'text': text.trim().isEmpty && title.isNotEmpty ? title : text,
          'just': just,
          'origin': ?(origin?.wire ?? data['origin']),
          'sourceConversationId': ?(sourceConversationId ?? data['sourceConversationId']),
          ...media,
          for (final k in ['occurred', 'expressed', 'source', 'quote', 'zone'])
            if (data[k] != null) k: data[k],
        }, local: local),
      );
    }
    final saved = r.local.save(edits, consumeDraft: key, opId: opId);
    return saved.firstWhere((o) => o.type == (send ? 'message' : 'record'));
  }
}

/// Export only owner-visible current revisions. Exclude all operational
/// tables, draft bodies and device rows. Redact extension fields recursively
/// too, including copies of this pairing's bearer token under unknown keys.
final class ExportPersonalData extends DataRequest<Uint8List> {
  const ExportPersonalData();
  static final _sensitive = RegExp(
    r'(token|password|passphrase|secret|credential|auth|bearer|pair(ing)?code|invitecode|cookie|keys?$|key(bytes|data|material|pem|base64|blob|cipher|pair)|recovery(seed|code)|^drafts?$|^nonce$|^seal$)',
  );
  @override
  Uint8List _run(_Runtime r) {
    final dao = r.dao;
    final token = dao.meta<String>('device_token');
    bool allowed(String k) {
      if (token != null && token.isNotEmpty && k.contains(token)) return false;
      final normalized = k.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
      return normalized == 'author' || !_sensitive.hasMatch(normalized);
    }

    Object? sanitized(Object? value) => switch (value) {
      final Json j => <String, Object?>{
        for (final e in j.entries)
          if (allowed(e.key)) e.key: sanitized(e.value),
      },
      final List<Object?> l => [for (final item in l) sanitized(item)],
      final String s when token != null && token.isNotEmpty => s.replaceAll(token, '[已移除]'),
      _ => value,
    };
    final output = BytesBuilder(copy: false);
    output.add(utf8.encode('{"format":"prism-personal-v2","objects":['));
    var first = true;
    for (final row in dao.sql.select(
      "SELECT id FROM objects_head WHERE deleted=0 ORDER BY created,id",
    )) {
      final id = row['id']! as String;
      final obj = dao.visible(id);
      if (obj == null ||
          obj is UnknownObject ||
          const {
            'control',
            'activity',
            'usage',
            'undoPlan',
            'work',
            'tool',
            'plugin',
            'skill',
            'automation',
            'media',
            'deferred',
          }.contains(obj.type)) {
        continue;
      }
      final full = dao.head(id, media: true)!;
      final cached = full.deferred == null
          ? null
          : dao.write(() => dao.db.media.cached(id, full.v));
      final wire = <String, Object?>{
        'id': id,
        'type': full.type,
        'v': full.v,
        'author': full.author,
        'created': full.created,
        'updated': full.updated,
        'local': full.local,
        if (full.refs.isNotEmpty) 'refs': [for (final ref in full.refs) ref.toJson()],
        if (full.deferred != null && cached == null) 'deferred': full.deferred!.toJson(),
        'data': {
          ...full.data,
          for (final k in ['photo', 'photos', 'files'])
            if (cached?[k] != null) k: cached![k],
        },
      };
      if (!first) output.addByte(44);
      output.add(utf8.encode(jsonEncode(sanitized(wire))));
      first = false;
    }
    output.add(utf8.encode(']}'));
    return output.takeBytes();
  }
}
