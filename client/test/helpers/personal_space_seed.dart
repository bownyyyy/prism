import 'dart:typed_data';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'phase2_seed.dart';

void seedPersonalSpace(
  String path,
  Uint8List key,
  Projection projection, {
  bool proposal = false,
  bool oldMatch = false,
}) {
  final dao = ObjectDao(EncryptedDb.open(path, key), projection);
  final time = boardTime.toUtc();
  void put(String type, String id, Json data, {bool bot = false, int minutes = 0}) {
    final at = time.add(Duration(minutes: minutes)).toIso8601String();
    final item = PrismObject.fromJson({
      'id': id,
      'type': type,
      'v': 1,
      'author': bot ? 'bot' : 'user',
      'data': data,
      'created': at,
      'updated': at,
    });
    dao.putHead(item);
    dao.putHistory(item);
  }

  void link(String id, String a, String b, {String status = 'accepted'}) {
    put('relation', id, {
      'from': a,
      'to': b,
      'kind': 'related_to',
      'status': status,
      'refs': [
        {'id': a, 'v': 1},
        {'id': b, 'v': 1},
      ],
    });
  }

  try {
    dao.write(() {
      put('conversation', 'prism:main', {'title': '主对话'}, minutes: -500);
      put('conversation', 'chat', {'title': '春天的散步', 'pinned': true});
      put('conversation', 'else', {'title': '读诗'});
      put('message', 'words', {
        'conversationId': 'chat',
        'text': '我想把**海风**留在日记里。',
        'role': 'user',
      }, minutes: -120);
      put('work', 'proposal-work', {
        'conversationId': 'chat',
        'status': 'completed',
        'messageId': 'words',
      });
      if (oldMatch) {
        for (var i = 0; i < 65; i++) {
          put('message', 'earlier$i', {
            'conversationId': 'chat',
            'text': '较早的对话 $i',
            'role': 'user',
          }, minutes: -110 + i);
        }
      }
      put(
        'message',
        'reply',
        {
          'conversationId': 'chat',
          'role': 'assistant',
          'replyTo': 'words',
          'workId': 'proposal-work',
          'text': '## 散步\n\n- [x] 走过旧桥\n- [ ] 整理相片',
        },
        bot: true,
        minutes: -2,
      );
      if (proposal) {
        put('artifact', 'proposal', {
          'conversationId': 'chat',
          'workId': 'proposal-work',
          'kind': 'note_proposal',
          'status': 'draft',
          'title': '海风',
          'text': '我在**旧桥**停了一会儿。',
          'refs': [
            {'id': 'words', 'v': 1},
          ],
        }, bot: true);
      }
      put('record', 'diary', {
        'title': '海风日记',
        'origin': 'personal',
        'text': '# 桥边\n\n🌱 我记得**海风**。',
        'expressed': time.toIso8601String(),
      });
      put('record', 'distilled', {
        'title': '潮汐表',
        'origin': 'conversation_distilled',
        'sourceConversationId': 'chat',
        'text': '早晨适合走路。',
        'occurred': '2026-11-10',
      });
      put('record', 'archive', {'title': '归档的海风', 'text': '不在搜索结果里', 'archived': true});
      put('record', 'by-ai', {
        'title': '待分类的回答',
        'text': '助手的**原文**',
        'originalAuthor': 'assistant',
      });
      put('record', 'report', {'title': '旧资料', 'text': '## 背景\n起点\n## 分析\n经过\n## 结论\n结果'});
      put('record', 'mistaken', {'title': '待核对的手记', 'text': '本人写下的文字', 'source': 'Prism 记录'});
      put('memory', 'principle', {'text': '出门散步会放松', 'tier': 'core', 'ownerLocked': true});
      put('memory', 'topic', {'text': '古诗词', 'topic': '书目', 'tier': 'topic'});
      put('memory', 'clue', {'title': '线索', 'text': '桥的另一头'});
      put('question', 'q', {'title': '海风从何处来？'});
      put('wiki', 'wiki', {'title': '天气', 'text': '**海陆风**的规律'});
      link('coast', 'diary', 'principle');
      link('books', 'q', 'wiki');
      link('tentative', 'diary', 'wiki', status: 'candidate');
      put('action', 'action', {'title': '海风资料整理', 'start': time.toIso8601String(), 'done': true});
    });
  } finally {
    dao.db.close();
  }
}
