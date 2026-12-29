import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/encrypted_db.dart';
import 'package:prism_client/domain/models/prism_object.dart';

const ratioPlugin = <String, Object?>{
  'title': '粉水比',
  'version': '1.2',
  'code': 'x => x.water / x.powder',
  'sample': {'powder': 15, 'water': 240},
  'expectedResult': 16,
};
const ratioBinding = <String, Object?>{
  'pluginId': 'brew-ratio',
  'inputs': {'powder': 'powder', 'water': 'water'},
  'label': '粉水比',
  'prefix': '1 : ',
  'decimals': 1,
  'after': 'water',
};
const coffeeFields = <Json>[
  {'id': 'date', 'type': 'date', 'label': '日期'},
  {'id': 'beans', 'type': 'text', 'label': '豆种与处理', 'required': true},
  {'id': 'powder', 'label': '粉量', 'type': 'number', 'unit': 'g'},
  {'id': 'water', 'label': '水量', 'type': 'number', 'unit': 'ml'},
  {'id': 'temp', 'label': '水温', 'type': 'number', 'unit': '°C'},
  {'id': 'remark', 'label': '备注', 'type': 'text'},
];

const fieldSet = <Json>[
  {'id': 'name', 'label': '地点名称', 'type': 'text', 'required': true},
  {'id': 'date', 'label': '出发日期', 'type': 'date'},
  {
    'id': 'state',
    'label': '进展',
    'type': 'enum',
    'options': ['想去', '在路上', '已到访'],
  },
  {'id': 'minutes', 'label': '步行时间', 'type': 'number', 'unit': '分钟'},
  {'id': 'favorite', 'label': '想再去', 'type': 'boolean'},
  {'id': 'note', 'label': '关联笔记', 'type': 'ref', 'target': 'record'},
  {'id': 'photoField', 'label': '沿途照片', 'type': 'media'},
  {'id': 'place', 'label': '街区', 'type': 'text'},
  {'id': 'lat', 'label': '纬度', 'type': 'number'},
  {'id': 'lng', 'label': '经度', 'type': 'number'},
];
const trailViewNames = <String, String>{
  'list': '列表',
  'board': '看板',
  'chart': '图表',
  'map': '地图',
  'calendar': '日历',
  'timeline': '时间线',
  'graph': '关系图',
  'compare': '对照',
  'form': '表单',
  'table': '表格',
  'gallery': '画廊',
  'document': '文档',
};

String route4(String kind) => switch (kind) {
  'films' => '/collections/films',
  'topic' => '/topics/light',
  'hub' => '/collections',
  'coffee' => '/collections/coffee',
  'extensions' => '/extensions?id=brew-ratio',
  _ => '/collections/walks?view=walk-$kind',
};

/// Synthetic content only. The illustrations are locally rendered SVGs from
/// the approved 03 board, never shipped with a normal application profile.
void seedPhase4(
  String path,
  Uint8List key,
  Projection projection, {
  bool live = false,
  bool guards = false,
  bool links = false,
  int extra = 0,
  Json? credentials,
}) {
  final db = EncryptedDb.open(path, key);
  final dao = ObjectDao(db, projection);
  dao.initialize();
  String photo(String name) =>
      'data:image/png;base64,${base64Encode(File('test/fixtures/phase4/$name.png').readAsBytesSync())}';
  String stamp(int day) => DateTime.utc(2026, 12, day, 9).toIso8601String();
  void put(
    String type,
    String id,
    Json data, {
    int v = 1,
    String? date,
    String author = 'user',
    Json envelope = const {},
  }) {
    final o = PrismObject.fromJson({
      'id': id,
      'type': type,
      'v': v,
      'author': author,
      'data': data,
      'created': date ?? stamp(1),
      'updated': date ?? stamp(1),
      ...envelope,
    });
    dao.putHead(o);
    dao.putHistory(o);
  }

  void view(
    String id,
    String book,
    String kind,
    String title,
    int order, {
    Json details = const {},
  }) => put('view', id, {
    'collectionId': book,
    'title': title,
    'kind': kind,
    'order': order,
    ...details,
  });
  try {
    dao.write(() {
      if (credentials != null) {
        for (final e in credentials.entries) {
          dao.setMeta(e.key, e.value);
        }
      }
      put('schema', 'film-fields', {
        'title': '观影手记',
        'fields': const [
          {'id': 'film', 'label': '片名', 'type': 'text'},
          {'id': 'seen', 'label': '观影日期', 'type': 'date'},
          {'id': 'visits', 'label': '观影次数', 'type': 'number'},
          {'id': 'original', 'label': '关联笔记', 'type': 'ref', 'target': 'record'},
        ],
      }, v: 2);
      put(
        'collection',
        'films',
        {
          'title': '看过的电影',
          'color': 'dusk',
          'schemaId': 'film-fields',
          'query': {'sort': 'seen', 'desc': true},
        },
        date: '2026-11-29T00:00:00Z',
        author: 'bot',
      );
      view('film-grid', 'films', 'gallery', '画廊', 0);
      view('film-table', 'films', 'table', '表格', 1);
      view('film-line', 'films', 'timeline', '时间线', 2);
      const films = [
        ('末班渡轮', '2026-11-29', '散场以后不想说话，坐着听完了全部片尾曲。'),
        ('雾中来信', '2026-10-18', '中间打了个盹，但结尾在码头拆信那场戏极好。'),
        ('海平线以下', '2026-08-23', '第二次重看，才突然注意到父亲在走廊里的眼神。'),
        ('红砖房', '2026-05-11', '手风琴配乐一响起，立刻想起小时候外婆家院子。'),
      ];
      for (final (i, film) in films.indexed) {
        put('record', 'source$i', {'title': film.$1, 'text': film.$3});
        void add(int v, String text) => put(
          'entry',
          'movie$i',
          {
            'title': film.$1,
            'text': text,
            'schemaId': 'film-fields',
            'schemaVersion': 2,
            'values': {'film': film.$1, 'seen': film.$2, 'visits': v, 'original': 'source$i'},
          },
          v: v,
          date: '${film.$2}T08:00:00Z',
        );
        if (i == 2) add(1, '第一次只顾着看海。');
        add(i == 2 ? 2 : 1, film.$3);
      }
      put('schema', 'brew', {'title': '冲煮记录', 'fields': coffeeFields});
      put('collection', 'coffee', {
        'title': '手冲咖啡日志',
        'color': 'gold',
        'schemaId': 'brew',
        'query': {'sort': 'date', 'desc': true},
        'defaultViewId': 'coffee-table',
      }, date: '2026-11-14T09:00:00Z');
      put('plugin', 'brew-ratio', ratioPlugin);
      view(
        'coffee-table',
        'coffee',
        'table',
        '表格',
        1,
        details: {
          'computed': [ratioBinding],
        },
      );
      view('coffee-grid', 'coffee', 'gallery', '画廊', 0);
      view('coffee-chart', 'coffee', 'chart', '图表', 2);
      const cups = [
        (28, '耶加雪菲 · 水洗', 15, 240, 92, '茉莉花香干净，尾韵很甜'),
        (24, '哥伦比亚 · 厌氧日晒', 16, 240, 89, '熟李子感明显，稍微偏浓'),
        (19, '肯尼亚 AA · 水洗', 15, 255, 93, '黑醋栗酸质明亮，放凉更好喝'),
        (12, '危地马拉 · 蜜处理', 15, 235, 91, '平衡柔和，适合下午配面包'),
      ];
      for (final (i, cup) in cups.indexed) {
        put('entry', 'cup$i', {
          'title': cup.$2,
          'schemaId': 'brew',
          'schemaVersion': 1,
          'values': {
            'date': '2026-12-${cup.$1}',
            'beans': cup.$2,
            'powder': cup.$3,
            'water': cup.$4,
            'temp': cup.$5,
            'remark': cup.$6,
          },
        }, date: stamp(cup.$1));
      }
      put('record', 'cloud', {
        'title': '云缝里漏下来的那一束',
        'text': '傍晚的河面。',
        'photo': photo('cloud'),
      }, date: '2026-10-05T08:00:00Z');
      put('record', 'quote', {
        'title': '一本旧画册',
        'text': '光不是照在东西上，是东西把光留住了。',
        'quote': true,
        'source': '摘自一本旧画册',
      }, date: '2026-09-18T08:00:00Z');
      put('record', 'tunnel', {
        'title': '进隧道前，蓝座椅上的金色',
        'text': '车厢里慢下来的一秒。',
        'photo': photo('tunnel'),
      }, date: stamp(3));
      put('record', 'sea', {
        'title': '七月的海边',
        'text': '什么都藏不住，亮得坦荡，也挺好。',
      }, date: '2026-07-07T08:00:00Z');
      put('topic', 'light', {
        'title': '那些我喜欢的光',
        'members': ['cloud', 'quote', 'tunnel'],
        'color': 'gold',
      });
      put('wiki', 'light-summary', {
        'topicId': 'light',
        'title': '消失前的一刻',
        'text': '你记下的多半是快要消失的光：傍晚的河面、进隧道前的车厢、影子挪走前的白墙。',
        'exception': '七月正午在海边拍的那张，你写的是「什么都藏不住，亮得坦荡，也挺好」。',
        'refs': [
          for (final id in ['cloud', 'quote', 'tunnel', 'sea']) {'id': id, 'v': 1},
        ],
      }, author: 'bot');
      put('schema', 'walk-schema', {'title': '散步记录', 'fields': fieldSet, 'unknown': '保留'});
      put('collection', 'walks', {
        'title': '散步地图',
        'schemaId': 'walk-schema',
        'color': 'night',
        'query': {'sort': 'date', 'desc': true},
      }, date: '2026-10-01T08:00:00Z');
      for (final (i, e) in trailViewNames.entries.indexed) {
        view(
          'walk-${e.key}',
          'walks',
          e.key,
          e.value,
          i,
          details: {
            if (e.key == 'board') 'group': 'state',
            if (e.key == 'map') 'group': 'place',
            if (e.key == 'table') 'fields': ['name', 'date', 'minutes', 'favorite', 'state'],
          },
        );
      }
      const walks = [
        ('河岸的白墙', '桥西', 28, '已到访', 42, 30.309, 120.132, '沿运河向南，旧仓库前有一道很长的白墙。'),
        ('旧书店的后院', '桥西', 26, '在路上', 24, 30.318, 120.139, '穿过外面的书架，院子里有一棵桂花树。'),
        ('山脚下的茶园', '龙井', 24, '想去', 65, 30.22, 120.112, '想找一个起雾的早晨，走到山的背面。'),
        ('北边的石拱桥', '拱宸桥', 19, '想去', 38, 30.322, 120.145, '下次沿着桥边的台阶往下走。'),
        ('河对岸的旧仓库', '桥西', 16, '已到访', 53, 30.305, 120.141, '傍晚的时候，玻璃窗上全是对岸的影子。'),
        ('巷口的早饭铺', '小河直街', 10, '在路上', 17, 30.308, 120.154, '出门早，可以绕一点路。'),
      ];
      for (var i = 0; i < walks.length + extra; i++) {
        final p = walks[i % walks.length];
        put(
          'entry',
          'walk$i',
          {
            'title': p.$1,
            'text': p.$8,
            'schemaId': 'walk-schema',
            'schemaVersion': 1,
            'start': stamp(p.$3 - 1),
            'extraData': {'retained': true},
            'values': {
              'name': p.$1,
              'place': p.$2,
              'date': '2026-12-${p.$3}',
              'state': p.$4,
              'minutes': p.$5,
              'lat': p.$6,
              'lng': p.$7,
              'favorite': i == 1 || i == 4,
              'note': i == 0 ? 'cloud' : 'quote',
            },
          },
          date: stamp(p.$3 - 2),
          envelope: {'futureEnvelope': 123},
        );
      }
      for (final (i, kind) in [
        'related_to',
        'references',
        'contradicts',
        'supports',
        'related_to',
      ].indexed) {
        put('relation', 'edge$i', {
          'from': 'walk0',
          'to': 'walk${i + 1}',
          'kind': kind,
          'status': 'accepted',
          'reason': '沿路记下的两处风景。',
          'refs': [
            {'id': 'walk0', 'v': 1},
            {'id': 'walk${i + 1}', 'v': 1},
          ],
        });
      }
      if (links) {
        put('conversation', 'prism:main', {'title': '主对话'});
        put('artifact', 'collection-card', {
          'kind': 'view',
          'viewId': 'film-table',
          'title': '观影表格',
        });
        put(
          'message',
          'collection-answer',
          {
            'role': 'assistant',
            'conversationId': 'prism:main',
            'text': '这些记录可以直接打开。',
            'refs': [
              for (final id in ['walk-board', 'light', 'coffee', 'collection-card']) {'id': id},
            ],
          },
          author: 'bot',
          date: stamp(28),
        );
        put('view', 'orphan', {'kind': 'table', 'title': '待整理'});
        put('view', 'malformed-status', {'kind': 'list', 'collectionId': 'films', 'status': 12});
      }
      put('skill', 'summarize', {'title': '整理步行记录', 'text': '从有依据的行程中整理路线。'});
      put('tool', 'duration', {
        'title': '换算时间',
        'code': 'x => x / 60',
        'sample': 60,
        'expectedResult': 1,
      });
      put('automation', 'routine', {
        'title': '每周路线回顾',
        'text': '周五整理这一周记录的路线。',
        'at': '2027-01-01T10:00:00Z',
        'enabled': false,
        'repeat': 'weekly',
      });
      if (guards) {
        put('entry', 'secret', {
          'schemaId': 'walk-schema',
          'schemaVersion': 1,
          'title': '绝密记录标题',
          'values': {'name': '绝密地点', 'minutes': 99999999, 'lat': 33, 'lng': 127, 'state': '想去'},
        });
        put('record', 'forbidden', {'title': '受限的笔记', 'text': '受限的内容'});
        put('record', 'only', {'title': '仅记录的原文', 'text': '不要分析', 'just': true});
        put('entry', 'blocked-ref', {
          'schemaId': 'walk-schema',
          'schemaVersion': 1,
          'title': '不可见的引用',
          'values': {'name': '不可见的引用', 'note': 'forbidden', 'minutes': 98765},
        });
        put('entry', 'field-protected', {
          'schemaId': 'walk-schema',
          'schemaVersion': 1,
          'title': '隐藏值 123456',
          'values': {'name': '还可以看到名称', 'minutes': 123456, 'state': '想去'},
        });
        put('collection', 'secret-book', {'title': '绝密集合'});
        put('policy', 'policy', {
          'rules': [
            {'id': 'secret', 'mode': 'denied'},
            {'id': 'forbidden', 'mode': 'no_analysis'},
            {'id': 'field-protected', 'field': 'minutes', 'mode': 'denied'},
            {'id': 'secret-book', 'mode': 'denied'},
            {'id': 'walk5', 'mode': 'read_only'},
          ],
        });
      }
      if (live) dao.setMeta('app_prefs', {'mode': 'light'});
    });
  } finally {
    db.close();
  }
}
