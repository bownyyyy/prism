import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/domain/models/prism_object.dart';

/// Response bodies, personal content, credentials and URLs are not log fields.
final class ApiException implements Exception {
  const ApiException(this.status);
  final int status;
  @override
  String toString() => 'Prism API (HTTP $status)';
}

String wireId(Object? value) {
  if (value is! String || !PrismIds.isValid(value)) throw const FormatException('Invalid wire id');
  return value;
}

int wireInt(Object? value, {int minimum = 0}) {
  if (value is! int || value < minimum || value > 9007199254740991) {
    throw const FormatException('Invalid wire integer');
  }
  return value;
}

final class Pairing {
  const Pairing(this.id, this.token, this.vault);
  factory Pairing.fromJson(Json j) {
    final token = j['token']! as String;
    if (token.isEmpty || token.contains(RegExp(r'[\x00-\x20\x7f]'))) {
      throw const FormatException('Invalid pairing');
    }
    return Pairing(wireId(j['id']), token, wireId(j['vault']));
  }
  final String id;
  final String token;
  final String vault;
}

final class SyncRequest {
  const SyncRequest({
    required this.cursor,
    required this.purgeAfter,
    required this.projection,
    this.command,
  });
  final int cursor;
  final String purgeAfter;
  final Projection projection;
  final Json? command;
  Json toJson() => {
    'cursor': cursor,
    'purgeAfter': purgeAfter,
    if (projection == Projection.android) ...{
      'projection': 'heads-v1',
      'activity': 'work-recent-v1',
    },
    'command': ?command,
  };
}

typedef SyncRow = ({String key, Json value});
typedef RemoteConflict = ({String id, PrismObject? remote});

final class SyncPage {
  SyncPage({
    required this.cursor,
    this.rows = const [],
    this.more = false,
    this.purges = const [],
    this.purgeAfter = '',
    this.morePurges = false,
    this.bot = false,
    this.semantic,
    this.receipt,
    this.conflict,
    this.reason,
  });
  factory SyncPage.fromJson(Json j) {
    final rows = <SyncRow>[];
    if (j['rows'] is! List<Object?> || j['purges'] is! List<Object?>) {
      throw const FormatException('Incomplete sync page');
    }
    for (final pair in j.list<List<Object?>>('rows')) {
      if (pair.length != 2) throw const FormatException('Malformed sync row');
      final key = pair.first! as String;
      final value = pair.last! as Json;
      final id = wireId(value['id']);
      if (key != 'log/$id' && key != 'rev/$id/${value['v']}') {
        throw const FormatException('Inconsistent sync row');
      }
      if (key.startsWith('rev/')) wireInt(value['v'], minimum: 1);
      rows.add((key: key, value: value));
    }
    return SyncPage(
      cursor: wireInt(j['cursor']),
      rows: rows,
      more: j['more']! as bool,
      purges: [for (final tomb in j.list<Json>('purges')) wireId(tomb['id'])],
      purgeAfter: j.string('purgeAfter') ?? '',
      morePurges: j['morePurges'] == true,
      bot: j['bot'] == true,
      semantic: j.mapAt('semantic'),
      receipt: j.mapAt('receipt'),
      reason: j.string('reason'),
      conflict: j['conflict'] == null
          ? null
          : [
              for (final c in j.list<Json>('conflict'))
                (
                  id: wireId(c['id']),
                  remote: c['remote'] == null ? null : PrismObject.fromJson(c.mapAt('remote')!),
                ),
            ],
    );
  }
  final int cursor;
  final List<SyncRow> rows;
  final bool more;
  final List<String> purges;
  final String purgeAfter;
  final bool morePurges;
  final bool bot;
  final Json? semantic;
  final Json? receipt;
  final List<RemoteConflict>? conflict;
  final String? reason;
}

abstract interface class SyncTransport {
  Future<SyncPage> sync(SyncRequest request);
}

typedef Invite = ({String code, DateTime expires});
typedef Device = ({String id, String name, bool revoked, String? created});

final class MediaResult {
  MediaResult(Json value) : json = frozenJson(value);
  final Json json;
  String get id => wireId(json['id']);
  int get v => wireInt(json['v'], minimum: 1);
  String? get photo => json.string('photo');
  List<String> get photos => json.list<String>('photos');
  List<Json> get files => json.list<Json>('files');
}

enum Retrieval { hybrid, lexical }

enum MatchKind { semantic, hybrid, lexical, hint }

typedef RecallAnchor = ({String id, int v, MatchKind match, Passage? passage});

final class RecallResult {
  const RecallResult(this.items, this.more, this.retrieval, this.semantic, {this.stale = false});
  factory RecallResult.fromJson(Json j) {
    final items = j.list<Json>('items');
    if (items.length > 32) throw const FormatException('Unexpected recall page');
    return RecallResult(
      items
          .map((hit) {
            final p = hit.mapAt('passage');
            final passage = p == null
                ? null
                : Passage(wireInt(p['start']), wireInt(p['end'], minimum: 1));
            if (passage != null && passage.end <= passage.start) {
              throw const FormatException('Invalid passage');
            }
            return (
              id: wireId(hit['id']),
              v: wireInt(hit['v'], minimum: 1),
              match: MatchKind.values.byName(hit['match']! as String),
              passage: passage,
            );
          })
          .toList(growable: false),
      j['more']! as bool,
      Retrieval.values.byName(j['retrieval']! as String),
      j.mapAt('semantic')!,
    );
  }
  final List<RecallAnchor> items;
  final bool more;
  final Retrieval retrieval;
  final Json semantic;
  final bool stale;
}

sealed class FeedEvent {
  const FeedEvent();
  static FeedEvent? parse(Json j) => switch (j['type']) {
    'changed' => const Changed(),
    'delta' => Delta(
      workId: wireId(j['workId']),
      conversationId: wireId(j['conversationId']),
      runId: wireId(j['runId']),
      seq: wireInt(j['seq'], minimum: 1),
      text: j['text']! as String,
    ),
    _ => null,
  };
}

final class Changed extends FeedEvent {
  const Changed();
}

final class Delta extends FeedEvent {
  const Delta({
    required this.workId,
    required this.conversationId,
    required this.runId,
    required this.seq,
    required this.text,
  });
  final String workId;
  final String conversationId;
  final String runId;
  final int seq;
  final String text;
}

abstract interface class FeedConnection {
  Stream<FeedEvent> get events;
  void close();
}
