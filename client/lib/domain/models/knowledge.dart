import 'package:prism_client/domain/models/prism_object.dart';

final class RelationObject extends PrismObject {
  RelationObject(Json j)
    : super.decoded(j, 'relation', const {'from', 'to', 'kind', 'status', 'reason', 'refs'});
  String? get from => data.string('from');
  String? get to => data.string('to');
  String? get kind => data.string('kind');
  String? get reason => data.string('reason');
  bool get accepted => status == 'accepted';
}

final class TopicObject extends PrismObject {
  TopicObject(Json j) : super.decoded(j, 'topic', const {'title', 'text', 'members'});
  List<String> get members => data.list<String>('members');
}

abstract base class KnowledgeObject extends PrismObject {
  KnowledgeObject(Json j, String kind)
    : super.decoded(j, kind, {
        if (kind == 'memory') ...['tier', 'ownerLocked', 'topic', 'kind'],
        'title',
        'text',
        'topicId',
        'exception',
        'refs',
        'status',
        'questionId',
        'enabled',
        'evidence',
      });
  String? get topicId => data.string('topicId');
  String? get exception => data.string('exception');
  String? get questionId => data.string('questionId');
  bool get enabled => data['enabled'] != false;
  Json? get basis => data.mapAt('evidence');
}

final class WikiObject extends KnowledgeObject {
  WikiObject(Json j) : super(j, 'wiki');
}

final class ClaimObject extends KnowledgeObject {
  ClaimObject(Json j) : super(j, 'claim');
}

enum MemoryTier { core, topic, clue }

final class MemoryObject extends KnowledgeObject {
  MemoryObject(Json j) : super(j, 'memory');
  bool get ownerLocked => data['ownerLocked'] == true;
  String? get topic => data.string('topic');
  MemoryTier get tier => tierOf(data);
  static MemoryTier tierOf(Json data) => switch (data['tier']) {
    'core' => MemoryTier.core,
    'topic' => MemoryTier.topic,
    'clue' => MemoryTier.clue,
    _ when data['title'] == '线索' || data['kind'] == 'clue' => MemoryTier.clue,
    _ when data['status'] == 'topic' => MemoryTier.topic,
    _ => MemoryTier.core,
  };
}

final class QuestionObject extends KnowledgeObject {
  QuestionObject(Json j) : super(j, 'question');
}

final class AnswerObject extends KnowledgeObject {
  AnswerObject(Json j) : super(j, 'answer');
}

final class ExperienceObject extends KnowledgeObject {
  ExperienceObject(Json j) : super(j, 'experience');
}

final class MethodObject extends KnowledgeObject {
  MethodObject(Json j) : super(j, 'method');
}

final class UnderstandingObject extends KnowledgeObject {
  UnderstandingObject(Json j) : super(j, 'understanding');
}

final class EchoObject extends KnowledgeObject {
  EchoObject(Json j) : super(j, 'echo');
  String? get relationId => data.string('relationId');
}
