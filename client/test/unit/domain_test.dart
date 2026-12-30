import 'dart:convert';
import 'dart:io';

import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/domain/policy_evaluator.dart';
import 'package:prism_client/domain/schedule_parser.dart';
import 'package:prism_client/domain/schedule_planner.dart';
import 'package:prism_client/domain/widget_snapshot.dart';
import 'package:test/test.dart';

import '../helpers/objects.dart';

void main() {
  test('entry references follow their original schema, deny unknown historical permissions', () {
    final old = object('schema', 'schema1', {
      'fields': [
        {'id': 'ref', 'type': 'ref'},
      ],
    });
    final head = object('schema', 'schema1', {
      'fields': [
        {'id': 'ref', 'type': 'text'},
      ],
    }, v: 2);
    final entry = object('entry', 'entry1', {
      'schemaId': head.id,
      'schemaVersion': 1,
      'values': {'ref': 'source'},
    });
    final rows = {
      head.id: head,
      'source': object('record', 'source', {'text': 'private', 'just': true}),
    };
    final policy = PolicyEvaluator(
      (id) => rows[id],
      version: (id, v) => id == old.id && v == 1 ? old : null,
    );
    expect(policy.allows(entry), isFalse);
    rows['source'] = object('record', 'source', {'text': 'allowed'});
    expect(policy.allows(entry), isTrue);
    expect(PolicyEvaluator((id) => rows[id]).allows(entry), isFalse);
    final cycleA = object('topic', 'a', {
      'members': ['b'],
    });
    final cycleB = object('topic', 'b', {
      'members': ['a', 'secret'],
    });
    rows.addAll({'a': cycleA, 'b': cycleB, 'secret': object('record', 'secret', {}, local: true)});
    expect(policy.allows(cycleA), isFalse);
    expect(policy.allows(cycleB), isFalse);
  });
  test('domain uses only Dart, domain and core, design never references either business layer', () {
    for (final name in ['domain', 'design_system']) {
      final files = Directory(
        'lib/$name',
      ).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
      expect(files, isNotEmpty);
      for (final f in files) {
        final directives = RegExp(
          r'''(?:import|export|part)\s+([^;]+);''',
        ).allMatches(f.readAsStringSync());
        for (final directive in directives) {
          for (final match in RegExp('''['"]([^'"]+)['"]''').allMatches(directive[1]!)) {
            final path = match[1]!;
            if (name == 'domain') {
              expect(
                path,
                matches(r'^(dart:(?!ui)|package:prism_client/(core|domain)/)'),
                reason: '${f.path} uses $path',
              );
            } else {
              expect(path, isNot(matches(r'(^|/)(data|domain)/')), reason: f.path);
            }
          }
        }
      }
    }
  });

  const types =
      'record attachment media deferred action direction stage reminder planSlot preparation '
      'delegation relation topic wiki claim memory question answer experience method understanding echo '
      'conversation message work control artifact soul policy automation activity usage undoPlan schema '
      'entry collection view skill tool plugin';
  test('all listed types have distinct immutable models with lossless partial edits', () {
    final classes = <Type>{};
    for (final type in types.split(' ')) {
      final raw = <String, Object?>{
        'id': type,
        'type': type,
        'v': 3,
        'created': sampleTime,
        'updated': sampleTime,
        'author': 'user',
        'data': {
          'text': '旧',
          'new': {
            'a': null,
            'b': [1, '🎧'],
          },
        },
        'extra': 42,
        'opaque': {'flag': false},
        'local': false,
        'deleted': null,
        'refs': [
          {'id': 'note', 'v': 1, 'extra': 3},
        ],
        'deferred': {'images': 2, 'future': <Object?>[]},
      };
      final decoded = PrismObject.fromJson(raw);
      expect(decoded, isNot(isA<UnknownObject>()), reason: type);
      expect(classes.add(decoded.runtimeType), isTrue, reason: type);
      expect(jsonDecode(jsonEncode(decoded)), raw);
      expect(decoded.extra['opaque'], raw['opaque']);
      expect(decoded.extra['extra'], 42);
      expect(decoded.extra.mapAt('data')!['new'], raw.mapAt('data')!['new']);
      expect(() => decoded.data.mapAt('new')!['a'] = 1, throwsUnsupportedError);
      expect(() => decoded.data.mapAt('new')!.list<Object?>('b').clear(), throwsUnsupportedError);
      final edited = decoded.withData({
        'text': '更新',
        'new': {'a': 4},
      });
      expect(edited.toJson(), {
        ...raw,
        'data': {
          'text': '更新',
          'new': {
            'a': 4,
            'b': [1, '🎧'],
          },
        },
      });
      expect(decoded.text, '旧');
    }
    expect(object('future', 'n', {'x': 1}), isA<UnknownObject>());
  });

  test('work action eligibility and soul limits use the actual work revision and code points', () {
    WorkObject work(Json data) =>
        object('work', 'w', {'conversationId': 'prism:main', ...data}) as WorkObject;
    expect(
      work({'status': 'waiting', 'wakeAt': sampleTime}).actionsAt(sampleNow),
      isNot(contains(WorkAction.reply)),
    );
    expect(
      work({'status': 'waiting', 'question': '答复'}).actionsAt(sampleNow),
      contains(WorkAction.reply),
    );
    expect(
      work({'status': 'waiting', 'question': '答复', 'expiresAt': sampleTime}).actionsAt(sampleNow),
      isEmpty,
    );
    expect(work({'status': 'failed'}).actionsAt(sampleNow), contains(WorkAction.resume));
    expect(SoulObject.validName('🌕' * 24), isTrue);
    expect(SoulObject.validName('🌕' * 25), isFalse);
    expect(SoulObject.validName('换\n行'), isFalse);
  });

  List<ScheduleClause> parse(String s, {Json fields = const {}, Set<String> existing = const {}}) =>
      ScheduleParser.parse(
        object('record', 'source', {'text': s, 'zone': 'Asia/Shanghai', ...fields}, v: 3)
            as RecordObject,
        now: sampleNow,
        existing: existing,
      );

  test('only explicit clauses, stable 1.3 source offsets, scoped deduplication', () {
    expect(parse('明天下午三点开会').single.id, 'source:3:0:8');
    const s = '🌕。安排下周二晚上八点校对；后天 14:30 交书';
    final slots = parse(s);
    expect(slots, hasLength(2));
    expect(slots.first.source.start, 2);
    expect(slots.first.start.toIso8601String(), '2026-12-29T12:00:00.000Z');
    expect(slots.first.title, '校对');
    expect(parse(s, existing: {slots.first.id}).single.id, slots.last.id);
    expect(parse(s, existing: slots.map((c) => c.id).toSet()), isEmpty);
    expect(slots.first.toAction()['fixed'], isTrue);
  });
  test('a duration or range alone is not an action, and a clock suffix is not a title', () {
    for (final text in [
      '安排明天下午三点半',
      '安排明天下午三点一刻',
      '安排明天下午三点钟',
      '留出明天 15:00 到 16:00',
      '安排明天 15:00-16:00',
      '安排明天 15:00 一小时',
    ]) {
      expect(parse(text), isEmpty, reason: text);
    }
    expect(parse('明天下午三点钟开会').single.title, '开会');
  });
  test('1.3 usage fields preserve the difference between zero and unreported', () {
    final usage = Activity({
      'id': 'event',
      'usage': {'model': 'local', 'inputTokens': 16, 'cachedInputTokens': 0, 'outputTokens': 9},
    }).usage!;
    expect(usage.input, 16);
    expect(usage.cachedInput, 0);
    expect(usage.output, 9);
    expect(usage.total, isNull);
    expect(Usage({'totalTokens': 0}).total, 0);
  });
  test('vague, retracted, quoted, imported, invalid and elapsed times stay prose', () {
    for (final s in [
      '周六想去游泳',
      '明天下午三点',
      '明天三点开会',
      '安排明天下午三点。',
      '安排明天下午三点有空',
      '明天下午三点开会吗',
      '我想明天下午三点开会',
      '“安排明天下午三点开会”',
      '今天几点去？',
      '后天 08:00 去吗',
      '安排明天下午三点开会。算了，取消。',
      '举例，安排明天下午三点开会',
      '明天下午三点见面好吗',
      '请登记明天晚上八点不要去看书',
      '2027-02-30 08:00 开会',
      '今天上午八点出发',
      '明天25:00 见面',
      '明天上午三点提醒我开会',
      '明天下午三点左右去游泳',
      '明天下午三点开会还是不去？',
    ]) {
      expect(parse(s), isEmpty, reason: s);
    }
    for (final key in ['just', 'source', 'occurred', 'originalAuthor', 'quote', 'imported']) {
      expect(parse('明天下午三点开会', fields: {key: true}), isEmpty, reason: key);
    }
  });
  test('nonexistent and overlapping DST wall clocks are never scheduled', () {
    List<ScheduleClause> us(String s) => ScheduleParser.parse(
      object('record', 'dst', {'text': '安排$s开会', 'zone': 'America/New_York'}) as RecordObject,
      now: DateTime.utc(2026),
    );
    expect(us('2026-03-08 02:30'), isEmpty);
    expect(us('2026-11-01 01:30'), isEmpty);
    expect(us('2026-11-01 08:00').single.start, DateTime.utc(2026, 11, 1, 13));
  });
  test('preview starts now, avoids fixed/manual spans, preparation and impossible deadlines', () {
    ActionObject action(String id, Json data) =>
        object('action', id, {'title': id, ...data}) as ActionObject;
    final actions = [
      action('fixed', {'start': '2026-12-21T02:15Z', 'end': '2026-12-21T03:00Z'}),
      action('manual', {
        'manual': true,
        'fixed': false,
        'start': '2026-12-21T03:00Z',
        'end': '2026-12-21T04:00Z',
      }),
      action('ready', {'preparationFor': 'fixed'}),
      action('done', {'done': true}),
      action('impossible', {'deadline': '2026-12-21T02:30Z'}),
      action('movable', {}),
    ];
    final before = jsonEncode(actions);
    final slots = SchedulePlanner.preview(
      actions,
      date: '2026-12-21',
      now: sampleNow.add(const Duration(minutes: 2)),
      zone: 'Asia/Shanghai',
    );
    expect(slots.single.id, 'movable');
    expect(slots.single.start, DateTime.utc(2026, 12, 21, 4));
    expect(jsonEncode(actions), before);
    SchedulePlanner.verify(slots, actions);
    expect(() => SchedulePlanner.verify(slots, actions.take(5)), throwsStateError);
    expect(
      () => SchedulePlanner.verify(slots, [
        ...actions,
        action('new', {'start': '2026-12-21T04:00Z'}),
      ]),
      throwsStateError,
    );
  });
  test('graph is accepted-only, pinned, symmetric, grouped and capped with a next page', () {
    final center = object('question', 'q', {'text': '同一句话'});
    final rows = [
      center,
      object('record', 'similar', {'text': center.text}),
    ];
    for (var i = 0; i < 15; i++) {
      final other = object('record', 'p$i', {'text': '内容'}, deleted: i == 11, v: i == 12 ? 2 : 1);
      rows.addAll([
        other,
        object('relation', 'r$i', {
          'from': other.id,
          'to': center.id,
          'kind': i < 8 ? 'supports' : 'answers',
          'status': i == 9
              ? 'candidate'
              : i == 10
              ? 'rejected'
              : 'accepted',
          if (i != 13)
            'refs': [
              center.ref.toJson(),
              {'id': other.id, 'v': 1, if (i == 14) 'end': 123},
            ],
        }),
      ]);
    }
    final graph = GraphBuilder.build('q', rows);
    expect(graph.totals, {'supports': 8, 'answers': 1});
    expect(graph.groups['supports'], hasLength(6));
    expect(GraphBuilder.build('q', rows, offset: 6).groups['supports'], hasLength(2));
    expect(GraphBuilder.build('similar', rows).groups, isEmpty);
  });
  test(
    'strongest overlapping rule, membership/query, date endpoints, read-only, local and just',
    () {
      final notes = {
        'c': object('collection', 'c', {
          'members': ['member'],
          'query': {
            'type': 'record',
            'where': {'tag': 'x'},
          },
        }),
        'policy': object('policy', 'policy', {
          'rules': [
            {'type': 'record', 'mode': 'read_only'},
            {'collectionId': 'c', 'mode': 'no_analysis'},
            {'id': 'member', 'from': sampleTime, 'to': sampleTime, 'mode': 'denied'},
          ],
          'disabledTools': ['search_memory'],
          'background': false,
        }),
        'member': object('record', 'member', {}),
        'query': object('record', 'query', {'tag': 'x'}),
        'just': object('record', 'just', {'just': true}),
        'private': object('record', 'private', {}, local: true),
        'normal': object('record', 'normal', {}),
      };
      final policy = PolicyEvaluator((id) => notes[id]);
      expect(policy.mode(notes['member']!), AccessMode.denied);
      expect(policy.mode(notes['query']!), AccessMode.noAnalysis);
      for (final key in ['private', 'just', 'query', 'member']) {
        expect(policy.ownerVisible(notes[key]), isTrue);
        expect(policy.allows(notes[key]), isFalse);
      }
      expect(policy.allows(notes['normal']), isTrue);
      expect(policy.allows(notes['normal'], write: true), isFalse);
      expect(policy.allows(notes['normal'], background: true), isFalse);
      expect(policy.allows(notes['normal'], tool: 'search_memory'), isFalse);
      final derived = object('wiki', 'wiki', {
        'refs': [notes['private']!.ref.toJson()],
      }, author: 'bot');
      expect(policy.allows(derived), isFalse);
      notes['policy'] = object('policy', 'policy', {'default': 'denied'});
      expect(policy.allows(notes['normal']), isFalse);
    },
  );
  test('widget serializes eligible schedules without bodies or private objects', () {
    final rows = [
      for (final hour in [9, 8, 7, 6, 4, 2, 1, 18])
        object('action', 'a$hour', {
          'title': 'A$hour',
          'widget': true,
          'start': DateTime.utc(2026, 12, 21, hour).toIso8601String(),
          'text': 'secret',
          'description': 'secret',
        }),
      object('direction', 'public', {'widget': true, 'title': '方向', 'text': 'secret'}),
      for (final type in ['message', 'memory', 'record', 'direction'])
        object(type, type, {
          'widget': true,
          'title': 'secret',
          'text': 'secret',
          'start': '2026-12-21T03:00Z',
        }, author: 'bot'),
      object('action', 'no', {'title': 'secret', 'start': '2026-12-21T03:00Z', 'widget': false}),
      object('action', 'private', {
        'widget': true,
        'title': 'secret',
        'start': '2026-12-21T03:00Z',
      }, local: true),
    ];
    final value = WidgetSnapshot.today(rows, now: sampleNow, zone: 'Asia/Shanghai').toJson();
    Json timed(int hour, String time) => {
      'time': time,
      'title': 'A$hour',
      'startMs': DateTime.utc(2026, 12, 21, hour).millisecondsSinceEpoch,
    };
    expect(value, {
      'date': '2026-12-21',
      'days': {
        '2026-12-21': [
          for (final hour in [4, 6, 7, 8, 9]) timed(hour, '${hour + 8}:00'),
        ],
        '2026-12-22': [timed(18, '02:00')],
        for (var d = 23; d <= 27; d++) '2026-12-$d': <Object>[],
      },
      'items': [
        for (final hour in [4, 6, 7, 8]) timed(hour, '${hour + 8}:00'),
      ],
      'direction': '方向',
      'theme': 'system',
      'accent': '#171716',
    });
    expect(jsonEncode(value), isNot(contains('secret')));
  });
}
