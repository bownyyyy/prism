import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

enum PrismMarkdownMode { reading, chat, compact, proposal }

/// Offsets stay in the original string. Removing a quote/list prefix or
/// splitting a cell moves the origin of a slice, never any later position.
class _Slice {
  const _Slice(this.text, this.start);
  final String text;
  final int start;
  int get end => start + text.length;
  bool get blank => text.trim().isEmpty;
  _Slice sub(int from, [int? to]) => _Slice(text.substring(from, to), start + from);
  _Slice trim() {
    final left = text.trimLeft();
    return _Slice(left.trimRight(), end - left.length);
  }
}

const _bold = 1, _italic = 2, _strike = 4, _code = 8, _image = 16, _fenced = 32;

final class _Run extends _Slice {
  _Run(super.text, super.start, {this.style = 0});
  int style;
  Uri? link;
  int? until;
}

sealed class _Block {}

final class _Prose extends _Block {
  _Prose(this.runs, {this.level = 0});
  final List<_Run> runs;
  final int level;
}

final class _Quote extends _Block {
  _Quote(this.children);
  final List<_Block> children;
}

final class _Rule extends _Block {}

final class _Fence extends _Block {
  _Fence(this.language, this.runs);
  final String language;
  final List<_Run> runs;
}

typedef _Item = ({bool? checked, List<_Block> children});

final class _ListBlock extends _Block {
  _ListBlock(this.first, this.items);
  final int? first;
  final List<_Item> items;
}

final class _Table extends _Block {
  _Table(this.alignment, this.rows);
  final List<TextAlign> alignment;
  final List<List<List<_Run>>> rows;
}

/// No HTML, file resolution, image decoding, URL launch or network access.
/// The host can opt in to handling validated link taps.
Uri? _safeLink(String target) {
  if (target.isEmpty ||
      RegExp(r'[\s\\\x00-\x1f\x7f]|%(?:00|0a|0d)', caseSensitive: false).hasMatch(target)) {
    return null;
  }
  final uri = Uri.tryParse(target);
  if (uri == null) return null;
  return switch (uri.scheme) {
    'http' || 'https' when uri.hasAuthority && uri.host.isNotEmpty => uri,
    'mailto' when !uri.hasAuthority && uri.path.isNotEmpty => uri,
    _ => null,
  };
}

typedef _Delimiter = ({String marker, int width, int index});

/// Resolve matching delimiters with a stack, keeping unmatched syntax visible
/// during streaming. Styling is additive, so **a *b*** closes both spans.
final class _Inlines {
  final _runs = <_Run>[];
  final _open = <_Delimiter>[];
  static final _escaped = RegExp(r'[!-/:-@\[-`{-~]');
  static final _space = RegExp(r'\s');
  static final _word = RegExp(r'[a-zA-Z0-9]');
  static final _break = RegExp(r'(?: {2,}|\\+)$');

  List<_Run> parse(List<_Slice> lines) {
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final last = i == lines.length - 1;
      final mark = last ? null : _break.firstMatch(line.text);
      final spaces = mark?[0]?.startsWith(' ') ?? false;
      final hard = spaces || (mark?[0]?.length.isOdd ?? false);
      final end = spaces ? mark!.start : line.text.length - (hard ? 1 : 0);
      _scan(line.sub(0, end));
      if (!last) _runs.add(_Run(hard ? '\n' : ' ', line.end));
    }
    return _resolve();
  }

  // A matched opener records the index where its style expires. Apply these
  // ranges once, even for deeply nested or partially streamed emphasis.
  List<_Run> _resolve() {
    final active = <_Run>[], visible = <_Run>[];
    for (final (i, run) in _runs.indexed) {
      while (active.isNotEmpty && active.last.until! <= i) {
        active.removeLast();
      }
      if (active.isNotEmpty) run.style |= active.last.style;
      if (run.until == null) {
        visible.add(run);
      } else {
        active.add(run);
      }
    }
    return visible;
  }

  static int _endRun(String s, int start) {
    var end = start + 1;
    while (end < s.length && s.codeUnitAt(end) == s.codeUnitAt(start)) {
      end++;
    }
    return end;
  }

  static int _codeEnd(String text, int start, int body) {
    var next = text.indexOf('`', body);
    while (next >= 0) {
      final end = _endRun(text, next);
      if (end - next == body - start) return next;
      next = text.indexOf('`', end);
    }
    return -1;
  }

  static Map<int, int> _pairs(String text) {
    final pairs = <int, int>{};
    final labels = <int>[], destinations = <int>[];
    for (var i = 0; i < text.length; i++) {
      switch (text[i]) {
        case '\\':
          i++;
        case '`':
          final body = _endRun(text, i);
          final end = _codeEnd(text, i, body);
          i = end < 0 ? body - 1 : end + body - i - 1;
        case '[':
          labels.add(i);
        case ']':
          if (labels.isNotEmpty) pairs[labels.removeLast()] = i;
        case '(':
          destinations.add(i);
        case ')':
          if (destinations.isNotEmpty) pairs[destinations.removeLast()] = i;
      }
    }
    return pairs;
  }

  int? _link(_Slice line, int start, Map<int, int> pairs) {
    final text = line.text;
    final image = text[start] == '!';
    final open = start + (image ? 1 : 0);
    if (open >= text.length || text[open] != '[') return null;
    final labelEnd = pairs[open];
    if (labelEnd == null || labelEnd + 1 >= text.length || text[labelEnd + 1] != '(') return null;
    final end = pairs[labelEnd + 1];
    if (end == null) return null;
    final label = line.sub(open + 1, labelEnd);
    final raw = text.substring(labelEnd + 2, end).trim();
    final target = raw.startsWith('<') && raw.endsWith('>')
        ? raw.substring(1, raw.length - 1)
        : raw;
    final uri = image ? null : _safeLink(target);
    final nested = _Inlines().._scan(label, links: false);
    if (image && label.blank) _runs.add(_Run('图片', line.start + start, style: _image));
    for (final run in nested._resolve()) {
      if (image) run.style |= _image;
      run.link = uri;
      _runs.add(run);
    }
    return end + 1;
  }

  void _delimit(_Slice line, int start, int end) {
    final text = line.text, marker = text[start];
    final before = start > 0 ? text[start - 1] : ' ';
    final after = end < text.length ? text[end] : ' ';
    final word = marker == '_' && _word.hasMatch(before) && _word.hasMatch(after);
    final close = !word && !_space.hasMatch(before);
    final open = !word && !_space.hasMatch(after);
    var cursor = start;
    while (cursor < end) {
      final top = _open.lastOrNull;
      if (close && top != null && top.marker == marker && top.width <= end - cursor) {
        _open.removeLast();
        _runs[top.index].until = _runs.length;
        final style = marker == '~'
            ? _strike
            : top.width == 2
            ? _bold
            : _italic;
        _runs[top.index].style = style;
        cursor += top.width;
      } else if (open && (marker != '~' || end - cursor >= 2)) {
        final width = math.min(2, end - cursor);
        _open.add((marker: marker, width: width, index: _runs.length));
        _runs.add(_Run(text.substring(cursor, cursor + width), line.start + cursor));
        cursor += width;
      } else {
        _runs.add(_Run(text.substring(cursor, end), line.start + cursor));
        return;
      }
    }
  }

  void _scan(_Slice line, {bool links = true}) {
    final text = line.text;
    final pairs = links && text.contains('](') ? _pairs(text) : null;
    var plain = 0, i = 0;
    void flush() {
      if (i > plain) _runs.add(_Run(text.substring(plain, i), line.start + plain));
    }

    while (i < text.length) {
      final c = text[i];
      if (c == '\\' && i + 1 < text.length && _escaped.hasMatch(text[i + 1])) {
        flush();
        _runs.add(_Run(text[i + 1], line.start + i + 1));
        i += 2;
      } else if (c == '`') {
        final from = _endRun(text, i);
        final end = _codeEnd(text, i, from);
        if (end < 0) {
          i = from;
          continue;
        }
        flush();
        var body = line.sub(from, end);
        if (body.text.startsWith(' ') && body.text.endsWith(' ') && !body.blank) {
          body = body.sub(1, body.text.length - 1);
        }
        _runs.add(_Run(body.text, body.start, style: _code));
        i = end + from - i;
      } else if (pairs != null &&
          (c == '[' || c == '!') &&
          pairs.containsKey(c == '!' ? i + 1 : i)) {
        flush();
        final next = _link(line, i, pairs);
        if (next == null) {
          plain = i++;
          continue;
        }
        i = next;
      } else if (c == '*' || c == '_' || c == '~') {
        flush();
        final end = _endRun(text, i);
        _delimit(line, i, end);
        i = end;
      } else {
        i++;
        continue;
      }
      plain = i;
    }
    flush();
  }
}

/// Recursive block parsing uses slices of complete source lines, including in
/// list items and quotes. A missing fence terminator simply means "to EOF".
final class _Blocks {
  _Blocks(this.lines, {this.depth = 0});
  final List<_Slice> lines;
  final int depth;
  int _cursor = 0;
  bool get _done => _cursor >= lines.length;
  _Slice get _line => lines[_cursor];

  static final _separator = RegExp(r'\r\n?|\n');
  static final _heading = RegExp(r'^ {0,3}(#{1,6})(?:[ \t]+|$)');
  static final _closingHeading = RegExp(r'[ \t]+#+[ \t]*$');
  static final _rule = RegExp(r'^ {0,3}(?:(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,})$');
  static final _quote = RegExp(r'^ {0,3}>[ \t]?');
  static final _bullet = RegExp(r'^( {0,3})([-*+]|\d{1,9}\.)(?:[ \t]+|$)');
  static final _task = RegExp(r'^\[([ xX])\](?:[ \t]+|$)');
  static final _fence = RegExp(r'^( {0,3})(`{3,}|~{3,})(.*)$');
  static final _tableRule = RegExp(r'^:?-+:?$');
  static final _space = RegExp(r'\s+');

  static List<_Block> parse(String source) {
    final lines = <_Slice>[];
    var start = 0;
    for (final m in _separator.allMatches(source)) {
      lines.add(_Slice(source.substring(start, m.start), start));
      start = m.end;
    }
    lines.add(_Slice(source.substring(start), start));
    return _Blocks(lines)._parse();
  }

  List<_Block> _children(List<_Slice> inner) => _Blocks(inner, depth: depth + 1)._parse();

  bool _startsBlock(_Slice line) =>
      _heading.hasMatch(line.text) ||
      _quote.hasMatch(line.text) ||
      _rule.hasMatch(line.text) ||
      _bullet.hasMatch(line.text) ||
      _fence.hasMatch(line.text);

  List<_Block> _parse() {
    // Pathological indentation in pasted material must not exhaust the stack.
    if (depth >= 32) return [_Prose(_Inlines().parse(lines))];
    final blocks = <_Block>[];
    while (!_done) {
      final line = _line;
      final text = line.text;
      if (line.blank) {
        _cursor++;
      } else if (_fence.firstMatch(text) case final RegExpMatch m) {
        blocks.add(_codeBlock(m));
      } else if (_heading.firstMatch(text) case final RegExpMatch m) {
        final tail = line.sub(m.end);
        final end = _closingHeading.firstMatch(tail.text)?.start;
        blocks.add(_Prose(_Inlines().parse([tail.sub(0, end).trim()]), level: m[1]!.length));
        _cursor++;
      } else if (_rule.hasMatch(text)) {
        blocks.add(_Rule());
        _cursor++;
      } else if (_quote.hasMatch(text)) {
        final inner = <_Slice>[];
        while (!_done) {
          final marker = _quote.firstMatch(_line.text);
          if (marker == null) break;
          inner.add(_line.sub(marker.end));
          _cursor++;
        }
        blocks.add(_Quote(_children(inner)));
      } else if (_bullet.firstMatch(text) case final RegExpMatch m) {
        blocks.add(_list(m));
      } else if (_table() case final _Table table) {
        blocks.add(table);
      } else {
        final paragraph = <_Slice>[line];
        _cursor++;
        while (!_done && !_line.blank && !_startsBlock(_line) && !_tableAhead()) {
          paragraph.add(_line);
          _cursor++;
        }
        blocks.add(_Prose(_Inlines().parse(paragraph)));
      }
    }
    return blocks;
  }

  _Fence _codeBlock(RegExpMatch opening) {
    final mark = opening[2]!;
    final language = opening[3]!.trim().split(_space).first;
    final indent = opening[1]!.length;
    final body = <_Run>[];
    _cursor++;
    while (!_done) {
      final trimmed = _line.text.trimLeft();
      if (_line.text.length - trimmed.length <= 3 &&
          trimmed.startsWith(mark) &&
          trimmed.trimRight().split('').every((c) => c == mark[0])) {
        _cursor++;
        break;
      }
      final source = _line.sub(math.min(indent, _line.text.length - trimmed.length));
      if (body.isNotEmpty) body.add(_Run('\n', body.last.end, style: _fenced));
      body.add(_Run(source.text, source.start, style: _fenced));
      _cursor++;
    }
    return _Fence(language, body);
  }

  _ListBlock _list(RegExpMatch first) {
    final indent = first[1]!.length;
    final marker = first[2]!;
    final ordered = marker.endsWith('.');
    final items = <_Item>[];
    while (!_done) {
      final m = _bullet.firstMatch(_line.text);
      if (m == null ||
          m[1]!.length != indent ||
          m[2]!.endsWith('.') != ordered ||
          _rule.hasMatch(_line.text)) {
        break;
      }
      var head = _line.sub(m.end);
      bool? checked;
      final task = _task.firstMatch(head.text);
      if (task != null) {
        checked = task[1] != ' ';
        head = head.sub(task.end);
      }
      final body = [head];
      _cursor++;
      while (!_done) {
        final next = _line;
        if (next.blank) {
          body.add(next);
        } else {
          final spaces = next.text.length - next.text.trimLeft().length;
          if (spaces <= indent) {
            if (body.last.blank || _startsBlock(next)) break;
            body.add(next);
          } else {
            body.add(next.sub(math.min(spaces, m.end)));
          }
        }
        _cursor++;
      }
      items.add((checked: checked, children: _children(body)));
    }
    return _ListBlock(ordered ? int.parse(marker.substring(0, marker.length - 1)) : null, items);
  }

  /// Escaped pipes and pipes inside code spans belong to the cell.
  static List<_Slice> _cells(_Slice raw) {
    final line = raw.trim();
    final text = line.text;
    final cells = <_Slice>[];
    var start = text.startsWith('|') ? 1 : 0;
    for (var i = start; i < text.length; i++) {
      if (text[i] == '\\') {
        i++;
      } else if (text[i] == '`') {
        final end = _Inlines._endRun(text, i);
        final close = _Inlines._codeEnd(text, i, end);
        i = close < 0 ? end - 1 : close + end - i - 1;
      } else if (text[i] == '|') {
        cells.add(line.sub(start, i).trim());
        start = i + 1;
      }
    }
    if (start < text.length) cells.add(line.sub(start).trim());
    return cells;
  }

  bool _tableAhead() =>
      _cursor + 1 < lines.length &&
      _line.text.contains('|') &&
      lines[_cursor + 1].text.contains('-') &&
      lines[_cursor + 1].text.contains('|') &&
      _cells(lines[_cursor + 1]).every((c) => _tableRule.hasMatch(c.text));

  _Table? _table() {
    if (!_tableAhead()) return null;
    final header = _cells(_line), rules = _cells(lines[_cursor + 1]);
    if (rules.isEmpty || header.length != rules.length) return null;
    final alignment = [
      for (final rule in rules)
        if (rule.text.endsWith(':'))
          rule.text.startsWith(':') ? TextAlign.center : TextAlign.right
        else
          TextAlign.left,
    ];
    List<List<_Run>> row(List<_Slice> cells) => [
      for (var i = 0; i < rules.length; i++)
        i < cells.length ? _Inlines().parse([cells[i]]) : <_Run>[],
    ];
    final rows = [row(header)];
    _cursor += 2;
    while (!_done && _line.text.contains('|') && !_startsBlock(_line)) {
      rows.add(row(_cells(_line)));
      _cursor++;
    }
    return _Table(alignment, rows);
  }
}

TextStyle _body(PrismMarkdownMode mode, PrismTokens t) => switch (mode) {
  PrismMarkdownMode.reading => PrismTypography.reading,
  PrismMarkdownMode.chat => PrismTypography.chat,
  PrismMarkdownMode.compact => PrismTypography.ui(PrismSize.secondary.sp, height: 1.5),
  PrismMarkdownMode.proposal => PrismTypography.serif(
    PrismSize.reading.sp,
    weight: FontWeight.w500,
    height: 1.72,
  ),
}.copyWith(color: t.ink1);

TextStyle _headingStyle(int level, PrismTokens t) => switch (level) {
  1 => PrismTypography.title,
  2 => PrismTypography.heading,
  3 => PrismTypography.section,
  4 => PrismTypography.cardTitle,
  5 => PrismTypography.body.copyWith(fontWeight: FontWeight.w600),
  _ => PrismTypography.ui(PrismSize.secondary.sp, weight: FontWeight.w600),
}.copyWith(color: level == 6 ? t.ink2 : t.ink1);

TextStyle _styled(_Run run, TextStyle base, PrismTokens t) {
  bool has(int flag) => run.style & flag != 0;
  final mono = has(_code | _fenced);
  final link = run.link != null;
  final decorations = <TextDecoration>[
    if (has(_strike)) TextDecoration.lineThrough,
    if (link) TextDecoration.underline,
  ];
  return base.copyWith(
    color: link
        ? t.accentInk
        : has(_image)
        ? t.ink2
        : null,
    fontFamily: mono ? 'Consolas' : null,
    fontFamilyFallback: mono
        ? const ['SFMono-Regular', 'Menlo', 'monospace', PrismTypography.sansFamily]
        : null,
    fontSize: mono ? PrismSize.secondary.sp : null,
    fontStyle: has(_italic) ? FontStyle.italic : null,
    fontWeight: has(_bold) ? FontWeight.w600 : null,
    backgroundColor: has(_code | _image) ? t.subtle : null,
    decoration: decorations.isEmpty ? null : TextDecoration.combine(decorations),
    decorationColor: link ? t.accentInk : null,
  );
}

/// The editor visits the same visible slices as the reader. Every gap between
/// them is original syntax (including CRLF, indent, fences, and destinations).
/// Never reconstruct the string from visible text or insert widget placeholders.
class PrismMarkdownEditingController extends TextEditingController {
  PrismMarkdownEditingController({super.text, this.mode = PrismMarkdownMode.reading});
  PrismMarkdownEditingController.fromValue(
    TextEditingValue super.value, {
    this.mode = PrismMarkdownMode.reading,
  }) : super.fromValue();
  final PrismMarkdownMode mode;
  String? _source;
  List<_Block> _blocks = const [];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final source = text;
    if (_source != source) {
      _blocks = _Blocks.parse(source);
      _source = source;
    }
    final t = context.prism;
    final base = _body(mode, t).merge(style);
    final syntax = base.copyWith(color: t.ink3);
    final children = <TextSpan>[];
    final composing = withComposing && value.isComposingRangeValid && !value.composing.isCollapsed
        ? value.composing
        : TextRange.empty;
    var cursor = 0;
    void through(int end, TextStyle ink) {
      if (end <= cursor) return;
      void emit(int to, TextStyle current) {
        if (cursor >= to) return;
        children.add(TextSpan(text: source.substring(cursor, to), style: current));
        cursor = to;
      }

      if (composing.isValid && cursor < composing.end && end > composing.start) {
        emit(composing.start, ink);
        emit(
          math.min(end, composing.end),
          ink.copyWith(
            decoration: TextDecoration.combine([?ink.decoration, TextDecoration.underline]),
          ),
        );
      }
      emit(end, ink);
    }

    void runs(List<_Run> items, TextStyle ink) {
      for (final run in items) {
        through(run.start, syntax);
        through(run.end, _styled(run, ink, t));
      }
    }

    void visit(List<_Block> blocks, TextStyle ink) {
      for (final block in blocks) {
        switch (block) {
          case _Prose():
            runs(block.runs, block.level == 0 ? ink : _headingStyle(block.level, t));
          case _Quote():
            visit(block.children, ink.copyWith(color: t.ink2));
          case _ListBlock():
            for (final item in block.items) {
              visit(item.children, ink);
            }
          case _Table():
            for (final row in block.rows) {
              for (final cell in row) {
                runs(cell, ink);
              }
            }
          case _Fence():
            runs(block.runs, ink.copyWith(backgroundColor: t.subtle));
          case _Rule():
            break;
        }
      }
    }

    visit(_blocks, base);
    through(source.length, syntax);
    return TextSpan(style: base, children: children);
  }
}

/// Selectable, offline Markdown for journals, chat messages and note proposals.
/// [highlight] accepts a code-point Passage or another original-text pattern.
/// [scrollController] belongs
/// to the enclosing reader, so this widget does not introduce a vertical scroll.
class PrismMarkdown extends StatefulWidget {
  const PrismMarkdown({
    super.key,
    required this.text,
    this.mode = PrismMarkdownMode.reading,
    this.highlight,
    this.scrollController,
    this.onLinkTap,
    this.selectable = true,
    this.previewLines,
  }) : assert(previewLines == null || previewLines > 0);
  final String text;
  final PrismMarkdownMode mode;
  final Pattern? highlight;
  final ScrollController? scrollController;
  final ValueChanged<Uri>? onLinkTap;
  final bool selectable;

  /// Flatten a card or sidebar excerpt to complete, ellipsized lines. Full
  /// reading and chat bodies keep their block controls and original layout.
  final int? previewLines;

  @override
  State<PrismMarkdown> createState() => _PrismMarkdownState();
}

class _PrismMarkdownState extends State<PrismMarkdown> {
  late List<_Block> _blocks = _Blocks.parse(widget.text);
  final _links = <Uri, TapGestureRecognizer>{};
  final _target = GlobalKey();
  late PrismTokens _t;
  late TextStyle _base;
  TextRange? _highlight;
  TextSelection? _selection;
  Object? _positioned;
  bool get _compact => widget.mode == PrismMarkdownMode.compact;

  @override
  void didUpdateWidget(PrismMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _blocks = _Blocks.parse(widget.text);
      _clearLinks();
    }
  }

  void _clearLinks() {
    for (final link in _links.values) {
      link.dispose();
    }
    _links.clear();
  }

  @override
  void dispose() {
    _clearLinks();
    super.dispose();
  }

  TapGestureRecognizer? _tap(Uri? target) {
    if (target == null || widget.onLinkTap == null) return null;
    return _links.putIfAbsent(
      target,
      () => TapGestureRecognizer()..onTap = () => widget.onLinkTap?.call(target),
    );
  }

  TextRange? _range() {
    try {
      final units = widget.highlight?.allMatches(widget.text).firstOrNull;
      return units == null ? null : TextRange(start: units.start, end: units.end);
    } on FormatException {
      // A stale anchor can arrive while an edited revision is being projected.
      return null;
    }
  }

  void _reveal(BuildContext context) {
    final controller = widget.scrollController, selection = _selection;
    final location = selection == null || controller == null
        ? null
        : (
            controller,
            widget.text,
            widget.mode,
            _highlight,
            MediaQuery.sizeOf(context),
            MediaQuery.textScalerOf(context),
          );
    if (_positioned == location) return;
    _positioned = location;
    if (controller == null || selection == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _positioned != location || controller.positions.length != 1) return;
      final render = _target.currentContext?.findRenderObject();
      if (render is! RenderParagraph || !render.attached) return;
      final boxes = render.getBoxesForSelection(selection);
      if (boxes.isEmpty) return;
      final rect = boxes.first.toRect();
      final position = controller.position;
      // Reveal a match inside a horizontally scrolled table/code block too.
      render.showOnScreen(rect: rect);
      final viewport = position.context.notificationContext?.findRenderObject();
      if (viewport is! RenderBox || !position.hasContentDimensions) return;
      final top = render.localToGlobal(rect.topLeft).dy - viewport.localToGlobal(Offset.zero).dy;
      final offset = position.pixels + top - position.viewportDimension * .28;
      if (offset.isFinite) {
        controller.jumpTo(offset.clamp(position.minScrollExtent, position.maxScrollExtent));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _t = context.prism;
    _base = _body(widget.mode, _t);
    _highlight = _range();
    _selection = null;
    final content = widget.previewLines == null
        ? _column(_blocks)
        : _rich(
            _excerpt(_blocks).toList(),
            _base.copyWith(color: _t.ink2),
            maxLines: widget.previewLines,
          );
    _reveal(context);
    if (!widget.selectable) return SelectionContainer.disabled(child: content);
    if (SelectionContainer.maybeOf(context) != null) return content;
    // Use the underlying selection region directly so the renderer works
    // without Material controls, fonts or a nested selection area.
    return SelectableRegion(
      selectionControls: _handles,
      contextMenuBuilder: _selectionMenu,
      child: content,
    );
  }

  Iterable<_Run> _excerpt(List<_Block> blocks) sync* {
    // Keep original UTF-16 offsets even across stripped Markdown markers.
    // Synthetic separators have no source and cannot become search hits.
    for (final block in blocks) {
      switch (block) {
        case _Prose() || _Fence():
          final runs = block is _Prose ? block.runs : (block as _Fence).runs;
          for (final run in runs) {
            yield _Run(run.text.replaceAll(RegExp(r'[\r\n]'), ' '), run.start, style: run.style)
              ..link = run.link;
          }
        case _Quote():
          yield* _excerpt(block.children);
        case _ListBlock():
          for (final item in block.items) {
            yield* _excerpt(item.children);
          }
        case _Table():
          for (final row in block.rows) {
            for (final cell in row) {
              yield* cell;
              yield _Run(' ', -1);
            }
          }
        case _Rule():
          break;
      }
      if (block is _Prose || block is _Fence) yield _Run(' ', -1);
    }
  }

  Widget _rich(
    List<_Run> runs,
    TextStyle base, {
    TextAlign align = TextAlign.start,
    bool wrap = true,
    int? maxLines,
  }) {
    final spans = <TextSpan>[];
    final code = <TextSelection>[];
    var pos = 0, first = false;
    for (final run in runs) {
      final style = _styled(run, base, _t);
      final recognizer = _tap(run.link);
      void emit(int start, int end, {bool highlighted = false}) {
        if (end <= start) return;
        if (highlighted && _selection == null) {
          _selection = TextSelection(baseOffset: pos, extentOffset: pos + end - start);
          first = true;
        }
        spans.add(
          TextSpan(
            text: run.text.substring(start, end),
            style: highlighted
                ? style.copyWith(
                    backgroundColor: Color.alphaBlend(_t.sigQuote.withValues(alpha: .25), _t.pane),
                  )
                : style,
            recognizer: recognizer,
            mouseCursor: recognizer == null ? null : SystemMouseCursors.click,
          ),
        );
        pos += end - start;
      }

      final hit = _highlight;
      if (run.style & _code != 0) {
        code.add(TextSelection(baseOffset: pos, extentOffset: pos + run.text.length));
      }
      if (hit != null && hit.start < run.end && hit.end > run.start) {
        final a = math.max(0, hit.start - run.start),
            b = math.min(run.text.length, hit.end - run.start);
        emit(0, a);
        emit(a, b, highlighted: true);
        emit(b, run.text.length);
      } else {
        emit(0, run.text.length);
      }
    }
    return Builder(
      builder: (context) {
        final rich = RichText(
          key: first ? _target : null,
          selectionRegistrar: SelectionContainer.maybeOf(context),
          selectionColor: _t.line2,
          textScaler: MediaQuery.textScalerOf(context),
          textAlign: align,
          softWrap: wrap,
          maxLines: maxLines,
          overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
          text: TextSpan(style: base, children: spans),
        );
        return code.isEmpty ? rich : _CodeFrames(code, _t.line, context.hairline, child: rich);
      },
    );
  }

  Widget _column(List<_Block> blocks, {bool nested = false}) {
    final children = <Widget>[];
    _Block? previous;
    for (final block in blocks) {
      final heading = block is _Prose && block.level > 0;
      final afterHeading = previous is _Prose && previous.level > 0;
      if (previous != null) {
        // One gap per boundary: headings never accumulate two margins.
        final space = afterHeading
            ? 7.0
            : heading
            ? 19.0
            : nested
            ? 7.0
            : 11.0;
        children.add(SizedBox(height: _compact ? space * .65 : space));
      }
      children.add(switch (block) {
        _Prose() => _rich(block.runs, heading ? _headingStyle(block.level, _t) : _base),
        _Rule() => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: ColoredBox(
            color: _t.line2,
            child: SizedBox(height: context.hairline),
          ),
        ),
        _Quote() => Container(
          padding: EdgeInsets.symmetric(horizontal: _compact ? 9 : 13, vertical: _compact ? 6 : 10),
          decoration: BoxDecoration(
            color: _t.warm,
            borderRadius: BorderRadius.circular(PrismGeometry.small),
            border: Border(left: BorderSide(color: _t.sigQuote, width: 2.5)),
          ),
          child: _column(block.children, nested: true),
        ),
        _ListBlock() => _list(block),
        _Fence() => _CodePanel(
          language: block.language,
          value: block.runs.map((r) => r.text).join(),
          child: _rich(
            block.runs,
            PrismTypography.ui(PrismSize.secondary.sp, color: _t.ink1, height: 1.6),
            wrap: false,
          ),
        ),
        _Table() => _table(block),
      });
      previous = block;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _marker(_Item item, int? number) {
    final checked = item.checked;
    if (checked != null) {
      return Semantics(
        checked: checked,
        readOnly: true,
        child: Container(
          width: 15,
          height: 15,
          decoration: BoxDecoration(
            color: checked ? _t.primary : _t.pane,
            border: Border.all(color: checked ? _t.primary : _t.ink3, width: 1.2),
            borderRadius: BorderRadius.circular(4),
          ),
          child: checked ? PrismIcon(PrismIcons.check, size: 12, color: _t.onPrimary) : null,
        ),
      );
    }
    if (number != null) {
      return Text(
        '$number.',
        style: _base.copyWith(color: _t.ink2, fontFeatures: PrismTypography.tabular),
      );
    }
    return Container(
      width: 5,
      height: 5,
      decoration: BoxDecoration(color: _t.ink2, shape: BoxShape.circle),
    );
  }

  Widget _list(_ListBlock list) {
    final scaled = MediaQuery.textScalerOf(context).scale(_base.fontSize!);
    final first = list.first;
    final width = first == null
        ? 17.0
        : math.max(17.0, scaled * ((first + list.items.length - 1).toString().length * .7 + .45));
    final bodies = [for (final item in list.items) _column(item.children, nested: true)];
    return LayoutBuilder(
      builder: (context, constraints) {
        // Leave room for content at high text scales and in nested lists.
        final gutter = math.min(width + 7, constraints.maxWidth * .4);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: _compact ? 2 : 4,
          children: [
            for (final (i, item) in list.items.indexed)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: gutter,
                    height: scaled * (_base.height ?? 1.5),
                    child: Padding(
                      padding: EdgeInsets.only(right: math.min(7, gutter * .3)),
                      child: Align(
                        alignment: first != null ? Alignment.centerRight : Alignment.center,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _marker(item, first == null ? null : first + i),
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: bodies[i]),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _table(_Table table) {
    final rows = [
      for (final (rowIndex, row) in table.rows.indexed)
        TableRow(
          decoration: rowIndex == 0 ? BoxDecoration(color: _t.subtle) : null,
          children: [
            for (final (index, cell) in row.indexed)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: _compact ? 9 : 13,
                  vertical: _compact ? 5 : 8,
                ),
                child: _rich(
                  cell,
                  rowIndex == 0 ? _base.copyWith(fontWeight: FontWeight.w600) : _base,
                  align: table.alignment[index],
                ),
              ),
          ],
        ),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      primary: false,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        border: TableBorder.all(color: _t.line, width: context.hairline),
        children: rows,
      ),
    );
  }
}

/// Inline code stays ordinary selectable text. Draw a frame around each
/// laid-out fragment instead of inserting a replacement character in the span.
class _CodeFrames extends SingleChildRenderObjectWidget {
  const _CodeFrames(this.ranges, this.color, this.width, {required super.child});
  final List<TextSelection> ranges;
  final Color color;
  final double width;
  @override
  _FramePainter createRenderObject(BuildContext context) => _FramePainter(ranges, color, width);
  @override
  void updateRenderObject(BuildContext context, _FramePainter renderObject) {
    renderObject
      ..ranges = ranges
      ..color = color
      ..width = width
      ..markNeedsPaint();
  }
}

class _FramePainter extends RenderProxyBox {
  _FramePainter(this.ranges, this.color, this.width);
  List<TextSelection> ranges;
  Color color;
  double width;
  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    final paragraph = child;
    if (paragraph is! RenderParagraph) return;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;
    for (final range in ranges) {
      for (final box in paragraph.getBoxesForSelection(range)) {
        final rect = box.toRect().shift(offset).inflate(width);
        context.canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(3)), pen);
      }
    }
  }
}

class _CodePanel extends StatefulWidget {
  const _CodePanel({required this.language, required this.value, required this.child});
  final String language, value;
  final Widget child;
  @override
  State<_CodePanel> createState() => _CodePanelState();
}

class _CodePanelState extends State<_CodePanel> {
  Timer? _reset;
  bool _copied = false;

  @override
  void didUpdateWidget(_CodePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _reset?.cancel();
      _copied = false;
    }
  }

  Future<void> _copy() async {
    final content = widget.value;
    try {
      await Clipboard.setData(ClipboardData(text: content));
    } on PlatformException {
      return;
    }
    if (!mounted || content != widget.value) return;
    _reset?.cancel();
    setState(() => _copied = true);
    _reset = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 120);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.subtle,
        border: Border.all(color: t.line, width: context.hairline),
        borderRadius: BorderRadius.circular(PrismGeometry.card),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionContainer.disabled(
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: t.line, width: context.hairline),
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: t.pane,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    child: Text(
                      widget.language.isEmpty ? '代码' : widget.language,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PrismTypography.caption.copyWith(color: t.ink2),
                    ),
                  ),
                  PrismPressable(
                    label: _copied ? '已复制' : '复制代码',
                    onPressed: () => unawaited(_copy()),
                    builder: (context, state) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                      child: Semantics(
                        liveRegion: true,
                        child: AnimatedSwitcher(
                          duration: duration,
                          child: Text(
                            _copied ? '已复制' : '复制',
                            key: ValueKey(_copied),
                            style: PrismTypography.caption.copyWith(
                              color: _copied ? t.sigOk : t.ink2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            primary: false,
            padding: const EdgeInsets.all(12),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

final _handles = _Handles();

class _Handles extends TextSelectionControls with TextSelectionHandleControls {
  @override
  Size getHandleSize(double textLineHeight) => const Size.square(16);
  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) =>
      Offset(switch (type) {
        TextSelectionHandleType.left => 16,
        TextSelectionHandleType.right => 0,
        TextSelectionHandleType.collapsed => 8,
      }, 0);
  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textLineHeight, [
    VoidCallback? onTap,
  ]) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(shape: BoxShape.circle, color: context.prism.primary),
    ),
  );
}

Widget _selectionMenu(BuildContext context, SelectableRegionState region) {
  final anchors = region.contextMenuAnchors;
  final t = context.prism;
  return CustomSingleChildLayout(
    delegate: TextSelectionToolbarLayoutDelegate(
      anchorAbove: anchors.primaryAnchor - const Offset(0, 8),
      anchorBelow: (anchors.secondaryAnchor ?? anchors.primaryAnchor) + const Offset(0, 8),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: t.elevated,
        borderRadius: BorderRadius.circular(PrismGeometry.button),
        border: Border.all(color: t.line2, width: context.hairline),
      ),
      child: Wrap(
        children: [
          for (final item in region.contextMenuButtonItems)
            if (item.type == ContextMenuButtonType.copy ||
                item.type == ContextMenuButtonType.selectAll)
              PrismPressable(
                onPressed: item.onPressed,
                builder: (context, state) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Text(
                    item.type == ContextMenuButtonType.copy ? '复制' : '全选',
                    style: PrismTypography.button.copyWith(color: t.ink1),
                  ),
                ),
              ),
        ],
      ),
    ),
  );
}
