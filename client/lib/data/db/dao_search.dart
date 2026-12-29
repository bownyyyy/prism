import 'dart:math';

import 'package:prism_client/domain/models/prism_object.dart';
import 'package:sqlite3/sqlite3.dart';

/// Wire offsets and snippet offsets are code points. Convert to UTF-16 only
/// at the boundary where a Dart substring or editor selection is required.
final class Passage {
  const Passage(this.start, this.end);
  final int start;
  final int end;
  Json toJson() => {'start': start, 'end': end};

  static int _unitOffset(String text, int point) {
    if (point < 0) throw const FormatException('Invalid passage');
    var i = 0;
    for (var n = 0; n < point; n++) {
      if (i >= text.length) throw const FormatException('Stale passage');
      i += _width(text, i);
    }
    return i;
  }

  static int _width(String text, int i) {
    final first = text.codeUnitAt(i);
    if (first < 0xd800 || first > 0xdbff || i + 1 == text.length) return 1;
    final next = text.codeUnitAt(i + 1);
    return next >= 0xdc00 && next <= 0xdfff ? 2 : 1;
  }

  ({int start, int end}) units(String text) {
    if (end <= start) throw const FormatException('Invalid passage');
    return (start: _unitOffset(text, start), end: _unitOffset(text, end));
  }

  String extract(String text) {
    final range = units(text);
    return text.substring(range.start, range.end);
  }

  /// Search the original text. Normalizing or lowercasing it first would
  /// produce wrong positions after expanding case mappings such as U+0130.
  static Passage? locate(String text, String query) {
    if (query.isEmpty) return null;
    var from = text.indexOf(query);
    var to = from + query.length;
    if (from < 0) {
      final match = RegExp(
        RegExp.escape(query),
        unicode: true,
        caseSensitive: false,
      ).firstMatch(text);
      if (match == null) return null;
      from = match.start;
      to = match.end;
    }
    var start = 0;
    for (var i = 0; i < from; i += _width(text, i)) {
      start++;
    }
    return Passage(start, start + text.substring(from, to).runes.length);
  }

  ({String text, int start}) snippet(String text) {
    final first = max(0, start - 20);
    final from = _unitOffset(text, first);
    var until = from;
    for (var i = first; i < max(first + 180, end) && until < text.length; i++) {
      until += _width(text, until);
    }
    return (text: text.substring(from, until), start: first);
  }
}

final class SearchHit {
  const SearchHit(
    this.id,
    this.v,
    this.type,
    this.field,
    this.passage,
    this.snippet,
    this.snippetStart,
  );
  final String id;
  final int v;
  final String type;
  final String field;
  final Passage passage;
  final String snippet;
  final int snippetStart;
}

final class DaoSearch {
  const DaoSearch(this._db);
  final Database _db;

  List<SearchHit> find(
    String raw, {
    String? type = 'record',
    int limit = 32,
    int offset = 0,
    bool Function(String id)? visible,
  }) {
    final query = raw.trim();
    if (query.isEmpty || query.contains('\x00')) return const [];
    if (limit < 1 || limit > 256 || offset < 0) throw ArgumentError('Invalid page');
    final trigram = query.runes.take(3).length == 3;
    // SQLite lower() folds ASCII only. For a short cased Unicode query
    // stream candidates once and apply the original-text Dart matcher.
    final unicodeScan =
        !trigram && query.runes.any((r) => r > 127) && query.toLowerCase() != query.toUpperCase();
    final predicate = trigram
        ? 'objects_fts MATCH ?'
        : unicodeScan
        ? '1'
        : '(instr(lower(f.title),lower(?))>0 OR instr(lower(f.body),lower(?))>0)';
    final filter = type == null ? '' : 'AND h.type=?';
    final parameters = <Object?>[
      if (trigram) '"${query.replaceAll('"', '""')}"' else if (!unicodeScan) ...[query, query],
      ?type,
    ];
    final out = <SearchHit>[];
    var skip = offset;
    // Keep bodies out of the sort. A common trigram may match every note.
    // Materialize only the ordered row ids, then fetch text lazily until the
    // requested number of visible matches has been reached.
    final statement = _db.prepare('''SELECT hit.id,hit.type,hit.v,body.title,body.body
        FROM (SELECT h.rowid AS n,h.id,h.type,h.v
          FROM objects_fts f JOIN objects_head h ON h.rowid=f.rowid
          WHERE $predicate AND h.deleted=0 $filter ORDER BY h.updated DESC,h.id LIMIT -1
        ) hit CROSS JOIN objects_fts body ON body.rowid=hit.n''');
    try {
      final rows = statement.selectCursor(parameters);
      while (out.length < limit && rows.moveNext()) {
        final row = rows.current;
        final id = row['id']! as String;
        for (final field in ['body', 'title']) {
          final text = row[field] as String? ?? '';
          final hit = Passage.locate(text, query);
          if (hit == null) continue;
          if (visible != null && !visible(id)) break;
          if (skip > 0) {
            skip--;
            break;
          }
          final excerpt = hit.snippet(text);
          out.add(
            SearchHit(
              id,
              row['v']! as int,
              row['type']! as String,
              field,
              hit,
              excerpt.text,
              excerpt.start,
            ),
          );
          break;
        }
      }
    } finally {
      statement.close();
    }
    return List.unmodifiable(out);
  }
}
