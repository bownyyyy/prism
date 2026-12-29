import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/prism_object.dart';

final boardTime = DateTime(2026, 12, 28, 15, 8);
const riverTitle = '和阿禾沿着河走了两站路';
const riverBody =
    '本来说好坐车回去，走着走着就过了站，索性又走一站。河面的风已经有点凉，远处的桥洞底下刚好压着最后一条金色的反光。\n\n一路上其实没聊什么要紧的事，大多是各自最近看了一半的书和路上碰见的狗。回到家脱下外套才发现，心里居然很松快。';
const dictation = '刚刚下班绕了两站路，天桥上的晚霞特别安静，记一下以后选进摄影集。';
const localConflict = '先读第一章的两段原文，再请大家挑出一个还没讨论过的问题。\n\n上次留给提问的时间有点短。这次留出四分钟，把最后两页留到下次。';
const remoteConflict = '先读第一章的两段原文，再请大家挑出一个还没讨论过的问题。\n\n上次留给提问的时间有点短。这次留出三分钟，听完问题再往下讲。';

/// Synthetic test-only vault. Never called by app code or for a real profile.
void seedPhase2(
  String path,
  Uint8List key, {
  bool populated = true,
  bool question = true,
  bool conflict = true,
  bool longNote = false,
  bool writing = false,
  bool ask = false,
  bool running = false,
  int extra = 0,
  DateTime? day,
  Json preferences = const {},
  Json? draft,
  Projection projection = Projection.desktop,
}) {
  final db = EncryptedDb.open(path, key);
  final dao = ObjectDao(db, projection);
  dao.initialize();
  final today = day ?? boardTime;
  String iso(DateTime d) => d.toUtc().toIso8601String();
  String at(int h, int m) => iso(DateTime(today.year, today.month, today.day, h, m));
  String picture(String name) =>
      'data:image/png;base64,${base64Encode(File('test/fixtures/phase2/$name.png').readAsBytesSync())}';
  PrismObject make(
    String type,
    String id,
    Json data, {
    int v = 1,
    String? created,
    bool local = false,
    String author = 'user',
  }) => PrismObject.fromJson({
    'id': id,
    'type': type,
    'v': v,
    'data': data,
    'author': author,
    'created': created ?? at(15, 5),
    'updated': created ?? at(15, 5),
    if (local) 'local': true,
  });
  void put(PrismObject o) {
    dao.putHead(o);
    dao.putHistory(o);
  }

  void note(
    String id,
    String title,
    String text,
    int month,
    int day, {
    String? image,
    bool local = false,
    Json data = const {},
  }) {
    put(
      make(
        'record',
        id,
        {'title': title, 'text': text, 'photo': ?image, ...data},
        created: iso(DateTime(2026, month, day, 17, 19)),
        local: local,
      ),
    );
  }

  try {
    dao.write(() {
      dao.setMeta('app_prefs', preferences);
      if (draft != null) dao.putDraft(DraftKeys.main, draft);
      if (writing) {
        dao.putDraft(DraftKeys.composer, {
          'title': '读到这里，我倒觉得……',
          'quote': '走得慢一点，才能看见路旁的东西。',
          'source': '《走路与观看》p.42',
          'text': '可我也有过相反的体验。上次骑车过桥的时候，晚风一下子扑过来，速度很快，那一刻桥灯和水面反而记得特别清楚。',
        });
      }
      if (!populated) return;
      put(make('collection', 'coffee', {'title': '手冲咖啡日志'}));
      put(make('collection', 'cinema', {'title': '看过的电影'}, created: at(15, 7)));
      put(
        make('direction', 'direction1', {'title': '把今年的照片做成一本小画册', 'photo': picture('direction')}),
      );
      put(make('action', 'before', {'title': '编辑分享提纲', 'start': at(10, 30), 'done': true}));
      put(
        make('action', 'skipped', {
          'title': '整理桌面',
          'start': at(9, 30),
          'skipped': true,
          'fixed': true,
        }),
      );
      put(
        make('action', 'proof', {
          'title': '校对样稿',
          'start': at(16, 30),
          'end': at(17, 30),
          'fixed': false,
          'detail': '核对深色模式对比度与字号',
        }),
      );
      put(
        make('action', 'meeting', {
          'title': '街角咖啡店 · 小组读书会',
          'start': at(18, 30),
          'end': at(20, 0),
          'fixed': true,
        }),
      );
      put(
        make('reminder', 'remind', {
          'targetId': 'meeting',
          'deviceId': dao.deviceId,
          'at': at(18, 0),
          'status': 'scheduled',
        }),
      );
      put(
        make('action', 'photos', {
          'title': '给摄影集挑三张开篇照片',
          'start': at(20, 30),
          'end': at(21, 30),
          'fixed': false,
        }),
      );
      note(
        'excerpt',
        '读到这里，我倒觉得慢一点未必看得更清楚',
        '可我也有过相反的体验。',
        12,
        22,
        data: {'quote': '走得慢一点，才能看见路旁的东西。', 'source': '《走路与观看》'},
      );
      note('river', riverTitle, riverBody, 12, 14, image: picture('river'));
      note('book', '读书会的讨论顺序与提问留白', '先读两段原文，再讨论问题。', 12, 9);
      note(
        'train',
        '车要进隧道了，蓝座椅上还有一小块金色',
        'PRIVATE_CANARY',
        12,
        3,
        image: picture('train'),
        local: true,
      );
      note('begin', '知道要写什么，就是开不了头', '换个地方再写。', 11, 16);
      note('source', '休息和独处', '怎样才算好好休息？总觉得要一个人待着，才算真的歇下来。', 9, 14);
      if (longNote) {
        note(
          'long',
          '放映笔记',
          '${'🍂 演出结束后，沿着街道慢慢走回去。\n\n' * 120}远处的桥 🌇 尽头的灯塔和潮汐。${'放映结束。\n' * 94}',
          10,
          9,
        );
      }
      for (var i = 0; i < extra; i++) {
        note('extra$i', '记录  $i', '河岸的灯光 · $i', 8, 1 + i % 28);
      }
      put(
        make('topic', 'theme', {
          'title': '河岸',
          'members': ['river'],
        }),
      );
      put(
        make('relation', 'echo', {
          'kind': 'related_to',
          'from': 'river',
          'to': 'source',
          'status': 'candidate',
          'refs': [
            {'id': 'river', 'v': 1},
            {'id': 'source', 'v': 1},
          ],
          'reason': '那时你觉得要独处才算休息，三个月后的这一晚，是和朋友慢慢走完两站路。',
        }, author: 'bot'),
      );
      const main = PrismConstants.mainConversationId;
      put(make('conversation', main, {'title': '主对话'}));
      put(
        make('work', 'completed', {
          'status': 'completed',
          'conversationId': main,
          'runId': 'run1',
          'messageId': 'request',
          'originMessageId': 'request',
        }),
      );
      put(make('conversation', 'old', {'title': '旧会话 · 看过的电影'}, created: at(10, 0)));
      put(
        make('message', 'oldturn', {
          'conversationId': 'old',
          'role': 'user',
          'text': '上次看了哪一部电影？',
        }, created: at(10, 2)),
      );
      put(
        make('message', 'request', {
          'conversationId': main,
          'role': 'user',
          'text': '下周帮我留两个空档整理摄影集，顺便把上次读书会没聊完的问题找出来。',
        }),
      );
      put(
        make(
          'message',
          'response',
          {
            'conversationId': main,
            'role': 'assistant',
            'text': '周二和周四晚上都空着，已绕开周三和阿禾的饭局。上次读书会提纲里还有两处未讨论的问题，附在下方引用里，点开可直接查看原文。',
            'replyTo': 'request',
            'workId': 'completed',
            'runId': 'run1',
            'refs': [
              {'id': 'book', 'v': 1},
              {'id': 'begin', 'v': 1},
            ],
          },
          created: at(15, 6),
          author: 'bot',
        ),
      );
      put(
        make('artifact', 'plan', {
          'title': '摄影集',
          'kind': 'plan',
          'workId': 'completed',
          'conversationId': main,
          'slots': [
            {
              'start': iso(DateTime(2027, 1, 5, 20)),
              'end': iso(DateTime(2027, 1, 5, 21)),
              'title': '挑开篇照片',
            },
            {
              'start': iso(DateTime(2027, 1, 7, 20)),
              'end': iso(DateTime(2027, 1, 7, 21)),
              'title': '排画册顺序',
            },
          ],
        }, author: 'bot'),
      );
      for (final (i, action) in [
        'search_memory',
        'read_object',
        'plan.preview',
        'codex.finish',
      ].indexed) {
        dao.putActivity(
          Activity({
            'id': 'log$i',
            'at': at(15, 6),
            'runId': 'run1',
            'workId': 'completed',
            'operation': action,
            if (i == 3) 'usage': {'elapsedMs': 1800},
            'result': 'committed',
            'source': '读书会',
            'permission': '已允许',
          }),
        );
      }
      if (question) {
        put(
          make('work', 'asking', {
            'status': 'waiting',
            'conversationId': main,
            'goal': '准备读书会分享稿',
            'question': '十分钟里想留几分钟给大家自由提问？',
          }, v: 2),
        );
      }
      put(
        make('work', 'eventonly', {
          'status': 'waiting',
          'wakeAt': at(18, 0),
          'conversationId': main,
        }),
      );
      if (running) {
        put(
          make('work', 'live', {
            'status': 'running',
            'runId': 'stream1',
            'conversationId': main,
            'messageId': 'request',
          }),
        );
      }
      if (ask) {
        put(
          make('conversation', 'river-chat', {'contextId': 'river', 'title': '笔记问答 · $riverTitle'}),
        );
        put(
          make('message', 'ask', {
            'conversationId': 'river-chat',
            'role': 'user',
            'text': '我以前还有过不用独处也很松快的时候吗？',
            'refs': [
              {'id': 'river', 'v': 1},
            ],
          }, created: at(15, 8)),
        );
        put(
          make(
            'message',
            'askresponse',
            {
              'conversationId': 'river-chat',
              'role': 'assistant',
              'text': '有一次，看完展后谁也没说走，又在美术馆台阶上并排坐了一会儿。你也写过，八月那次多人聚餐回来反而更累了。',
              'replyTo': 'ask',
            },
            author: 'bot',
            created: at(15, 9),
          ),
        );
      }
      if (conflict) {
        final remote = make(
          'record',
          'conflict1',
          {'title': '读书会的讨论顺序', 'text': remoteConflict},
          v: 3,
          created: iso(DateTime(2026, 6, 10, 14, 19)),
        );
        final local = make(
          'record',
          'conflict1',
          {'title': remote.title, 'text': localConflict},
          v: 3,
          created: iso(DateTime(2026, 6, 10, 14, 22)),
        );
        put(remote);
        dao.putConflict(local, remote);
      }
    });
  } finally {
    db.close();
  }
}
