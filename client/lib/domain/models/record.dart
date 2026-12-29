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
        'refs',
      });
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
