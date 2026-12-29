import 'package:prism_client/domain/models/prism_object.dart';

final class DeferredMedia {
  DeferredMedia(Json value) : _json = frozenJson(value);
  final Json _json;
  int get images => _json.number('images') ?? 0;
  int get files => _json.number('files') ?? 0;
  Json toJson() => _json;
}

final class Media {
  Media(Json value) : _json = frozenJson(value);
  final Json _json;
  String? get photo => _json.string('photo');
  List<String?> get photos => _json.list<String?>('photos');
  List<Json> get files => _json.list<Json>('files');
  Json toJson() => _json;
}

const _media = {'photo', 'photos', 'files'};

/// Edit a materialized copy in display order (cover, other images, files).
/// A header's null placeholders must never be shifted to a different slot.
void removeAttachmentAt(Json data, int index) {
  final cover = data['photo'] == null ? 0 : 1;
  final photos = [...data.list<String>('photos')];
  final files = [...data.list<Json>('files')];
  if (index < 0 || index >= cover + photos.length + files.length) {
    throw ArgumentError('Invalid attachment index');
  }
  if (index < cover) {
    data.remove('photo');
  } else if (index < cover + photos.length) {
    photos.removeAt(index - cover);
    if (photos.isEmpty) {
      data.remove('photos');
    } else {
      data['photos'] = photos;
    }
  } else {
    files.removeAt(index - cover - photos.length);
    if (files.isEmpty) {
      data.remove('files');
    } else {
      data['files'] = files;
    }
  }
}

enum RecordOrigin {
  personal('personal'),
  conversationDistilled('conversation_distilled'),
  aiSaved('ai_saved'),
  quote('quote');

  const RecordOrigin(this.wire);
  final String wire;

  static RecordOrigin? parse(Object? value) => values.where((o) => o.wire == value).firstOrNull;
}

final class RecordObject extends PrismObject {
  RecordObject(Json j)
    : super.decoded(j, 'record', const {
        ..._media,
        'text',
        'title',
        'just',
        'occurred',
        'expressed',
        'zone',
        'quote',
        'source',
        'origin',
        'originalAuthor',
        'sourceConversationId',
        'archived',
        'pinned',
        'widget',
        'refs',
      });
  // Older imports used a boolean attribution flag. It is not an author name.
  String? get originalAuthor => switch (data['originalAuthor']) {
    final String value => value,
    _ => null,
  };
  String? get sourceConversationId => data.string('sourceConversationId');
  bool get archived => data['archived'] == true;
  bool get pinned => data['pinned'] == true;
  bool get widget => data['widget'] == true;

  RecordOrigin get origin {
    final explicit = RecordOrigin.parse(data['origin']);
    if (explicit != null) return explicit;
    if (const {'assistant', 'bot'}.contains(originalAuthor)) return RecordOrigin.aiSaved;
    for (final value in [data['quote'], data['source']]) {
      if (value is String ? value.trim().isNotEmpty : value != null && value != false) {
        return RecordOrigin.quote;
      }
    }
    return RecordOrigin.personal;
  }

  bool get just => data['just'] == true;
  String? get zone => data.string('zone');
  Object? get occurred => data['occurred'];
  String? get expressed => data.string('expressed');
  Media get media => Media(data);
}

final class AttachmentObject extends PrismObject {
  AttachmentObject(Json j)
    : super.decoded(j, 'attachment', const {..._media, 'title', 'text', 'name'});
  Media get media => Media(data);
  String? get name => data.string('name');
}

final class MediaObject extends PrismObject {
  MediaObject(Json j) : super.decoded(j, 'media', _media);
  Media get media => Media(data);
}

final class DeferredObject extends PrismObject {
  DeferredObject(Json j) : super.decoded(j, 'deferred', const {'images', 'files'});
  DeferredMedia get counts => DeferredMedia(data);
}
