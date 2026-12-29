import 'dart:typed_data';

import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/prism_object.dart';

import 'phase2_seed.dart';

const questionTitle = '怎样才算好好休息？';
const contradictionTitle = '多人聚餐后，回来反而更累';
const taskTitle = '准备周四读书会分享稿';
const taskQuestion = '整场分享约十分钟，你想留几分钟给大家自由提问？上次你记过时间有点短。';
const draftReply = '留三分钟吧，先读第一章的两段原文，听完大家的问题再顺着往下讲。';
const doneTitle = '摄影集开篇顺序建议稿';

/// A test/QA-only vault. Kept out of production startup and app assets.
void seedPhase3(
  String path,
  Uint8List key,
  Projection projection, {
  bool older = false,
  bool crowded = false,
  bool noQuestions = false,
  String? mismatch,
  Json? semantic,
  DateTime? time,
  Json? preferences,
}) {
  final db = EncryptedDb.open(path, key);
  final dao = ObjectDao(db, projection);
  dao.initialize();
  final today = time ?? boardTime;
  String at(int h, int m, {int days = 0}) =>
      DateTime(today.year, today.month, today.day + days, h, m).toUtc().toIso8601String();
  String date(int m, int d) => DateTime(2026, m, d, 12).toUtc().toIso8601String();
  Json ref(String id, [int v = 1]) => {'id': id, 'v': v};
  void put(
    String type,
    String id,
    Json data, {
    int v = 1,
    String? stamp,
    String author = 'user',
    bool deleted = false,
    bool dirty = false,
  }) {
    final o = PrismObject.fromJson({
      'id': id,
      'v': v,
      'type': type,
      'data': data,
      'author': author,
      'updated': stamp ?? at(15, 5),
      'created': stamp ?? at(15, 5),
      if (deleted) 'deleted': true,
    });
    dao.putHistory(o);
    dao.putHead(o, dirty: dirty);
  }

  void event(
    String id,
    String op,
    String? work,
    String stamp, {
    String? type,
    String? target,
    String author = 'bot',
    int? after,
    Json? usage,
    String? result,
    String? trigger,
    List<Json>? refs,
    bool? undoable,
  }) {
    dao.putActivity(
      Activity({
        'id': mismatch == 'log' && id == '8841' ? 'other-log' : id,
        'at': stamp,
        'author': author,
        'operationId': id,
        'operation': op,
        'workId': ?work,
        'trigger': trigger ?? (author == 'bot' ? 'chat' : 'user'),
        'type': ?type,
        'targetId': ?target,
        if (after != null) ...{'before': after - 1, 'after': after},
        'usage': ?usage,
        'refs': ?refs,
        'undoable': ?undoable,
        'result': result ?? 'committed',
      }),
    );
  }

  try {
    dao.write(() {
      if (preferences != null) dao.setMeta('app_prefs', preferences);
      dao.setMeta(
        'semantic',
        semantic ?? {'ready': 1284, 'total': 1310, 'state': 'indexing', 'partial': 0},
      );
      put('collection', 'movies', {'title': '看过的电影'}, stamp: at(15, 7));
      put('collection', 'coffee', {
        'title': '手冲咖啡日志',
        'members': ['coffee-note'],
      });
      put('conversation', 'prism:main', {'title': '主对话'});
      put('question', 'rest', {
        'title': questionTitle,
        'text': '“总觉得要一个人待着、关掉消息，才算真的歇下来。但为什么有时候独处刷完手机反而更空？”',
      }, stamp: date(9, 14));
      put('record', 'river', {'title': riverTitle, 'text': riverBody}, stamp: date(12, 14));
      put('record', 'quote', {
        'title': '光不是照在东西上，是东西留住了光',
        'quote': '光不是照在东西上，是东西留住了光',
        'source': '旧画册',
        'text': '后来我一直记得这句。',
      }, stamp: date(11, 20));
      put('record', 'dinner', {
        'title': contradictionTitle,
        'text': '那天聊了很久。回到家才发现，一直在担心谁没说上话。',
      }, stamp: date(8, 19));
      put('experience', 'museum', {
        'title': '美术馆台阶并排坐了一会儿',
        'text': '谁也没说话，觉得很松快。',
      }, stamp: date(6, 7));
      put(
        'record',
        'book',
        {'title': '读书会的讨论顺序', 'text': '先留三分钟自由提问，保留页码。'},
        v: 3,
        stamp: date(12, 22),
      );
      put('record', 'outline', {'title': '上次分享提纲', 'text': '原文、页码、提问。'}, stamp: date(12, 9));
      put('record', 'sun', {'title': '云缝里漏下来的那一束', 'text': '傍晚的河面。'}, stamp: date(11, 24));
      put('record', 'train', {'title': '隧道蓝座椅上的金色', 'text': '在隧道口停了一会儿。'}, stamp: date(12, 3));
      put('record', 'sea', {'title': '七月正午的海边', 'text': '光太强，睁不开眼。'}, stamp: date(7, 9));
      put('record', 'coffee-note', {'title': '周末的咖啡', 'text': '换了一包豆子。'});
      put('record', 'personal', {'title': '私人行程', 'text': '原文只由本人阅读。'});
      put('action', 'proof', {'title': '校对样稿', 'start': at(16, 30)});
      void link(
        String id,
        String to,
        String kind,
        int minute, {
        String status = 'accepted',
        int v = 1,
      }) {
        put('relation', id, {
          'kind': kind,
          'from': to,
          'to': 'rest',
          'status': status,
          'refs': [ref('rest'), ref(to, v)],
        }, stamp: at(14, minute));
      }

      link('river-edge', 'river', 'answers', 56);
      link('museum-edge', 'museum', 'supports', 55);
      link('quote-edge', 'quote', 'references', 54);
      link('counter-edge', 'dinner', 'contradicts', 53);
      link('candidate', 'train', 'related_to', 52, status: 'candidate');
      link('refused', 'sun', 'related_to', 51, status: 'rejected');
      link('stale', 'book', 'answers', 50);
      if (crowded) {
        for (var i = 0; i < 9; i++) {
          put('record', 'more$i', {'title': '另一段经历 $i', 'text': '新的回应 $i'});
          link('more-edge-$i', 'more$i', 'answers', 40 - i);
        }
        put('record', 'deleted', {}, deleted: true);
        link('deleted-edge', 'deleted', 'references', 18);
      }
      put('message', 'original', {
        'role': 'user',
        'conversationId': 'prism:main',
        'text': '结合上次分享提纲，起草一份周四街角咖啡店读书会的十分钟分享稿，并挑出上次没聊完的问题。',
        'refs': [ref('book', 3), ref('outline')],
      }, stamp: at(15, 2));
      if (!noQuestions) {
        put(
          'work',
          'asking',
          {
            'status': 'waiting',
            'question': older ? '分享稿还需要保留书名和页码吗？' : taskQuestion,
            'conversationId': 'prism:main',
            'goal': taskTitle,
            'messageId': 'original',
            'originMessageId': 'original',
            'delivery': {
              'kinds': ['document'],
              'reply': true,
            },
            'expiresAt': at(18, 0, days: time != null && time.hour >= 18 ? 1 : 0),
          },
          author: 'system',
          stamp: at(15, 4),
          v: older ? 3 : 2,
        );
        dao.putDraft('work:asking:v2:reply', {'text': draftReply});
      }
      put(
        'work',
        'running',
        {
          'status': 'running',
          'goal': '查找能配摄影集开篇的旧句子',
          'conversationId': 'prism:main',
          'reason': '正在搜索 2026 年笔记 · 可补充要求',
          'runId': 'sample-run',
        },
        author: 'system',
        stamp: at(15, 7),
      );
      put(
        'work',
        'later',
        {
          'status': 'waiting',
          'goal': '汇总周二日程与待准备事项',
          'conversationId': 'prism:main',
          'wakeAt': at(8, 30, days: 1),
          'expiresAt': at(10, 0, days: 1),
        },
        author: 'system',
        stamp: at(14, 30),
      );
      put('message', 'photo-order', {
        'role': 'user',
        'conversationId': 'prism:main',
        'text': '给小画册挑出两组开篇方案。保留七月正午那张反例。',
        'refs': [ref('sun'), ref('train'), ref('sea')],
      }, stamp: at(14, 38));
      put(
        'work',
        'done',
        {
          'goal': '整理摄影集开篇候选与顺序建议',
          'status': 'completed',
          'conversationId': 'prism:main',
          'originMessageId': 'photo-order',
          'messageId': 'photo-order',
          'receipts': [if (mismatch != 'receipt') '8841'],
          'artifacts': [
            {
              'id': 'doc',
              'v': mismatch == 'v' ? 2 : 1,
              'kind': 'document',
              'operationId': mismatch == 'op' ? 'other' : '8841',
            },
          ],
        },
        author: 'system',
        stamp: at(14, 42),
        v: 5,
      );
      put(
        'artifact',
        'doc',
        {
          'workId': 'done',
          'title': doneTitle,
          'kind': 'document',
          'text': '并列对照了黄昏河面与隧道蓝座椅的起承节奏，未改动原笔记。',
        },
        stamp: at(14, 42),
        author: 'bot',
        dirty: mismatch == 'dirty',
      );
      for (final (i, status) in ['cancelled', 'paused', 'failed'].indexed) {
        put(
          'work',
          status,
          {
            'goal': ['复核引用', '整理展览记录', '查阅资料'][i],
            'status': status,
            'conversationId': 'prism:main',
          },
          stamp: at(12, i),
          author: 'system',
        );
      }
      put('soul', 'soul', {
        'name': 'Prism',
        'text': '请用熟悉、简洁但自然的口吻交流，先给结论再展开细节。\n\n信息不够时最多先问我一个关键问题。帮我整理笔记时，请保留我自己的原话和反例，不要替我下结论。',
      }, v: 4);
      put(
        'memory',
        'memory-book',
        {
          'title': '读书会笔记',
          'text': '读书会笔记需要保留书名与原文页码，提问区单独列在最后。',
          'status': 'active',
          'refs': [ref('book', 3), ref('outline')],
          'evidence': {
            'basis': [ref('book', 3)],
            'context': [ref('outline')],
          },
        },
        author: 'bot',
        stamp: at(11, 52),
      );
      put('memory', 'memory-evening', {
        'title': '周三晚上',
        'text': '周三晚上通常留给朋友小聚，安排日程时尽量避开。',
        'status': 'active',
        'refs': [ref('river')],
        'evidence': {
          'basis': [ref('river')],
        },
      }, stamp: at(11, 48));
      put('memory', 'memory-old', {
        'text': '已经停用的旧偏好。',
        'status': 'archived',
        'enabled': false,
        'refs': [ref('sea')],
      });
      put('automation', 'night', {
        'title': '夜间后台整理与关联发现',
        'text': '查找可能有关联的原件。',
        'enabled': true,
        'repeat': 'daily',
        'at': at(3, 0),
        'zone': 'Asia/Shanghai',
        'conversationId': 'prism:main',
      }, stamp: at(13, 0));
      put('automation', 'sunday', {
        'title': '梳理本周未整理笔记',
        'text': '只生成建议，不修改原文。',
        'enabled': true,
        'repeat': 'weekly',
        'at': DateTime(2027, 1, 3, 20).toUtc().toIso8601String(),
        'zone': 'Asia/Shanghai',
        'conversationId': 'prism:main',
      }, stamp: at(12, 0));
      put('policy', 'policy', {
        'background': true,
        'disabledTools': ['prism:open', 'other:extension'],
        'rules': [
          {'id': 'personal', 'mode': 'denied'},
          {'collectionId': 'coffee', 'mode': 'no_analysis'},
          {'type': 'method', 'mode': 'read_only'},
        ],
      }, v: 14);
      event('search', 'search_memory', 'done', at(14, 39), result: 'ok');
      event(
        'read',
        'read_evidence',
        'done',
        at(14, 40),
        result: 'ok',
        refs: [ref('sun'), ref('train'), ref('sea')],
      );
      event(
        '8841',
        'create',
        'done',
        at(14, 42),
        target: mismatch == 'id' ? 'other' : 'doc',
        type: 'artifact',
        after: 1,
        refs: [ref('sun'), ref('train'), ref('sea')],
        undoable: true,
      );
      event(
        'use',
        'codex.finish',
        'done',
        at(14, 42),
        result: 'completed',
        usage: {
          'model': 'gpt-6.3-astra',
          'totalTokens': 4120,
          'elapsedMs': 3200,
          'toolCalls': 3,
          'measurement': 'reported',
        },
      );
      put(
        'work',
        'tidy',
        {'status': 'completed', 'goal': '整理两篇读书会笔记', 'kind': 'tidy'},
        author: 'system',
        stamp: at(11, 18),
      );
      for (final (id, name) in [('safe', '第一章的提问'), ('manual', '保留手改的提纲')]) {
        put('record', id, {'title': name, 'text': '原文内容'}, stamp: at(10, 25));
        put(
          'record',
          id,
          {'title': name, 'text': '助手编辑', 'extra': '新字段'},
          author: 'bot',
          v: 2,
          stamp: at(11, 18),
        );
        event(
          'op-$id',
          'update',
          'tidy',
          at(11, 18),
          target: id,
          type: 'record',
          trigger: 'tidy',
          after: 2,
          undoable: true,
        );
      }
      put('record', 'manual', {'title': '保留手改的提纲', 'text': '我的手动修改'}, v: 3, stamp: at(11, 35));
      event(
        'change',
        'update',
        null,
        at(11, 35),
        target: 'manual',
        type: 'record',
        author: 'user',
        after: 3,
        undoable: false,
      );
      event(
        'planned',
        'create',
        null,
        at(9, 15),
        target: 'proof',
        type: 'action',
        author: 'user',
        after: 1,
      );
      event(
        'prev',
        'update',
        null,
        at(21, 5, days: -1),
        target: 'policy',
        type: 'policy',
        author: 'user',
        after: 14,
      );
    });
  } finally {
    db.close();
  }
}
