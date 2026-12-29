import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/echo_quote_card.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/notes/markdown_preview.dart';
import 'package:prism_client/features/notes/note_card.dart';
import 'package:prism_client/features/notes/note_actions.dart';
import 'package:prism_client/features/notes/writing.dart';
import 'package:prism_client/features/shared/actions.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/notes/linked_paper.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

// Early imports also used boolean attribution markers.
String? _attribution(RecordObject note, String key) => switch (note.data[key]) {
  final String value => value,
  _ => null,
};

class ReadingPaper extends ConsumerStatefulWidget {
  const ReadingPaper({super.key, required this.id, required this.hit, required this.third});
  final String id;
  final NoteRow? hit;
  final bool third;
  @override
  ConsumerState<ReadingPaper> createState() => _ReadingPaperState();
}

class _ReadingPaperState extends ConsumerState<ReadingPaper> {
  final _scroll = ScrollController();
  final _bodyFocus = FocusNode();
  bool _openedHistory = false;
  @override
  void dispose() {
    _scroll.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  Future<void> _history(RecordObject note) async {
    await showPrismModalSheet<void>(context, _History(note), desktopWidth: 630);
    if (mounted && GoRouterState.of(context).uri.queryParameters.containsKey('history')) {
      context.go(notePath(note.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(objectProvider(widget.id));
    final note = current.valueOrNull;
    final t = context.prism;
    final uri = GoRouterState.of(context).uri;
    final editing = uri.queryParameters['edit'] == '1';
    final narrow = context.narrow;
    final back = narrow || editing
        ? PrismIconButton(
            icon: PrismIcons.arrowLeft,
            label: editing ? '退出编辑' : '返回列表',
            onPressed: () => context.go(editing ? notePath(widget.id) : '/notes'),
          )
        : null;
    if (note != null && paperTypes.contains(note.type)) {
      return LinkedPaper(note, key: ValueKey((note.id, editing)), editing: editing, back: back);
    }
    if (note is! RecordObject) {
      return WorkspacePane(
        header: PrismPageHeader(compact: true, leading: back, window: narrow, title: '笔记'),
        child: current.isLoading
            ? const SizedBox.shrink()
            : NoticeView(
                '无法打开这篇笔记',
                action: PrismButton(label: '返回列表', onPressed: () => context.go('/notes')),
              ),
      );
    }
    if (uri.queryParameters['history'] == '1' && !_openedHistory) {
      _openedHistory = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_history(note));
      });
    } else if (!uri.queryParameters.containsKey('history')) {
      _openedHistory = false;
    }
    final date = wall(note.expressed ?? note.created);
    final distilled =
        note.origin == RecordOrigin.conversationDistilled || note.origin == RecordOrigin.aiSaved;
    final source = distilled && note.sourceConversationId != null
        ? ref.watch(objectProvider(note.sourceConversationId!)).valueOrNull
        : null;
    final allowed = ref.watch(noteAccessProvider(note.id).select((a) => a.valueOrNull == true));
    final hit = widget.hit;
    final target = hit != null && hit.id == note.id && hit.v == note.v ? hit.passage : null;
    void ask() => context.go(uri.asking ? notePath(note.id) : '${notePath(note.id)}?ask=1');
    void edit() => context.go('${notePath(note.id)}?edit=1');
    final small = context.scale > 1.25 || narrow;
    final actions = [
      if (allowed) AskButton(key: const ValueKey('ask-note'), onPressed: ask),
      if (small)
        PrismIconButton(icon: PrismIcons.edit, label: '编辑', onPressed: edit)
      else
        PrismButton(label: '编辑', style: PrismButtonStyle.secondary, onPressed: edit),
      PrismIconButton(
        key: const ValueKey('reading-actions'),
        icon: PrismIcons.more,
        label: '更多',
        onPressed: () => showNoteActions(
          context,
          ref,
          id: note.id,
          version: note.v,
          pinned: note.pinned,
          widget: note.widget,
          local: note.local,
          archived: note.archived,
          reading: note,
          history: () => _history(note),
        ),
      ),
    ];
    return WorkspacePane(
      header: PrismPageHeader(
        compact: true,
        leading: back,
        window: narrow,
        title: editing
            ? '编辑笔记'
            : note.local
            ? '仅本机'
            : note.just
            ? '仅记录不分析'
            : '笔记',
        actions: editing ? const [] : actions,
      ),
      child: EditorTarget(
        focus: _bodyFocus,
        enabled: editing,
        child: SingleChildScrollView(
          physics: editing && context.handset ? const AlwaysScrollableScrollPhysics() : null,
          key: const ValueKey('paper-scroll'),
          keyboardDismissBehavior: context.handset
              ? ScrollViewKeyboardDismissBehavior.onDrag
              : null,
          controller: _scroll,
          padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 32, vertical: 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: PrismTypography.readingWidth),
              child: editing
                  ? _Edit(note, _bodyFocus)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (date != null)
                          label(
                            '${longDate(date)}  ·  ${PrismClock.hhmm(date)}${note.local ? '  ·  仅本机' : ''}',
                            color: t.ink3,
                            lines: null,
                          ),
                        if (distilled)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Wrap(
                              spacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                label(
                                  originBadge(note.origin)!,
                                  size: PrismSize.caption,
                                  color: t.accentInk,
                                ),
                                if (source is ConversationObject)
                                  PrismButton(
                                    label: '查看原会话 ›',
                                    style: PrismButtonStyle.ghost,
                                    onPressed: () => navigate(context, ref, chatPath(source.id)),
                                  ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 6),
                        if (note.title.trim().isNotEmpty) ...[
                          _PassageText(
                            note.title,
                            PrismTypography.title,
                            hit?.inTitle == true ? target : null,
                            _scroll,
                          ),
                          const SizedBox(height: 16),
                        ] else if (!hasAttachments(note))
                          const SizedBox(height: 5),
                        if (hasAttachments(note)) ...[
                          Attachments(note),
                          const SizedBox(height: 18),
                        ],
                        if (note.data['quote'] case final String quote when quote.isNotEmpty) ...[
                          QuoteBlock(text: quote, source: _attribution(note, 'source')),
                          const SizedBox(height: 14),
                        ],
                        PrismMarkdown(
                          text: note.text,
                          mode: PrismMarkdownMode.reading,
                          highlight: hit?.inTitle == true ? null : target,
                          scrollController: _scroll,
                        ),
                        _Echo(note.id),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Convert code points only once at the text-layout boundary. Ask Flutter
/// for the actual first selected line rect, including soft wraps, emoji,
/// scaled fonts and the heights of preceding images and controls.
class _PassageText extends StatefulWidget {
  const _PassageText(this.text, this.style, this.passage, this.scroll);
  final String text;
  final TextStyle style;
  final Passage? passage;
  final ScrollController scroll;
  @override
  State<_PassageText> createState() => _PassageTextState();
}

class _PassageTextState extends State<_PassageText> {
  final _paragraph = GlobalKey();
  (String, int, int, double, TextScaler)? _positioned;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final text = widget.text;
    final range = widget.passage?.units(text);
    final base = widget.style.copyWith(color: t.ink1);
    final paragraphs = <Widget>[];
    TextSelection? firstMatch;
    var from = 0;

    void paragraph(int end) {
      final value = text.substring(from, end);
      final startHit = range?.start.clamp(from, end) ?? from;
      final endHit = range?.end.clamp(from, end) ?? from;
      if (startHit == endHit) {
        paragraphs.add(Text(value, style: base));
        return;
      }
      final first = firstMatch == null;
      final a = startHit - from, b = endHit - from;
      firstMatch ??= TextSelection(baseOffset: a, extentOffset: b);
      paragraphs.add(
        Builder(
          builder: (context) => RichText(
            key: first ? _paragraph : null,
            selectionRegistrar: SelectionContainer.maybeOf(context),
            selectionColor: t.line2,
            textScaler: MediaQuery.textScalerOf(context),
            text: TextSpan(
              style: base,
              children: [
                TextSpan(text: value.substring(0, a)),
                TextSpan(
                  text: value.substring(a, b),
                  style: TextStyle(
                    backgroundColor: Color.alphaBlend(t.sigQuote.withValues(alpha: .25), t.pane),
                  ),
                ),
                TextSpan(text: value.substring(b)),
              ],
            ),
          ),
        ),
      );
    }

    // Keep exactly the same line metrics and paragraph gaps with and without
    // a match. Wire offsets still count every delimiter, including CRLF.
    for (final separator in RegExp(r'\r?\n\r?\n').allMatches(text)) {
      paragraph(separator.start);
      from = separator.end;
    }
    paragraph(text.length);
    final selected = firstMatch;
    final location = range == null
        ? null
        : (text, range.start, range.end, context.screenWidth, MediaQuery.textScalerOf(context));
    if (_positioned != location) {
      _positioned = location;
      if (selected != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _positioned != location || !widget.scroll.hasClients) return;
          final render = _paragraph.currentContext?.findRenderObject();
          if (render is! RenderParagraph) return;
          final boxes = render.getBoxesForSelection(selected);
          if (boxes.isEmpty) return;
          final viewport = RenderAbstractViewport.of(render);
          final offset = viewport.getOffsetToReveal(render, .28, rect: boxes.first.toRect()).offset;
          final position = widget.scroll.position;
          widget.scroll.jumpTo(offset.clamp(position.minScrollExtent, position.maxScrollExtent));
        });
      }
    }
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 11,
        children: paragraphs,
      ),
    );
  }
}

class QuoteBlock extends StatelessWidget {
  const QuoteBlock({super.key, required this.text, this.source});
  final String text;
  final String? source;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: t.warm,
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(width: 2.5, color: t.sigQuote)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 5,
        children: [
          if (source != null && source!.isNotEmpty)
            label('摘录 · $source', size: PrismSize.caption, color: t.ink2, lines: null),
          Text(text, style: PrismTypography.quote),
        ],
      ),
    );
  }
}

class _Echo extends ConsumerWidget {
  const _Echo(this.id);
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final echo = ref.watch(noteEchoProvider(id)).valueOrNull;
    if (echo == null) return const SizedBox.shrink();
    final date = wall(echo.source.created);
    return Container(
      margin: const EdgeInsets.only(top: 22),
      padding: const EdgeInsets.only(top: 18),
      decoration: BoxDecoration(border: Border(top: context.edge)),
      child: EchoQuoteCard(
        heading: date == null ? '相关旧记录' : '相关旧记录 · ${date.month} 月 ${date.day} 日',
        quote: echo.quote,
        sourceDate: date == null ? '' : shortDate(date),
        explanation: echo.relation.reason ?? echo.source.title,
        onOpen: () => context.go(notePath(echo.source.id)),
        onDismiss: () => unawaited(attempt(context, () => ref.read(notesProvider).reject(echo))),
      ),
    );
  }
}

class _Edit extends ConsumerStatefulWidget {
  const _Edit(this.note, this.bodyFocus);
  final RecordObject note;
  final FocusNode bodyFocus;
  @override
  ConsumerState<_Edit> createState() => _EditState();
}

class _EditState extends ConsumerState<_Edit> {
  late final _original = widget.note;
  late final _title = TextEditingController(text: _original.title);
  late final _text = PrismMarkdownEditingController(text: _original.text);
  bool _preview = false;
  late bool _just = _original.just, _desktop = _original.widget;
  late final _source = TextEditingController(text: _attribution(_original, 'source'));
  late final _quote = TextEditingController(text: _attribution(_original, 'quote'));
  late DateTime _expressed =
      wall(_original.expressed ?? _original.created) ?? ref.read(clockProvider).now;
  late DateTime? _occurred = wall(switch (_original.occurred) {
    final Json range => range.string('start'),
    final String s => s,
    _ => null,
  });
  final _removed = <int>{};
  bool _saving = false, _changedDate = false, _changedEvent = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_title, _text, _source, _quote]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pick(bool event) async {
    final initial = event ? _occurred ?? _expressed : _expressed;
    final date = await showPrismModalSheet<DateTime>(
      context,
      RecordDateInput(initial, title: event ? '发生时间' : '记录时间'),
    );
    if (!mounted || date == null) return;
    setState(() {
      if (event) {
        _occurred = date;
        _changedEvent = true;
      } else {
        _expressed = date;
        _changedDate = true;
      }
    });
  }

  Object? _event() {
    if (!_changedEvent || _occurred == null) return null;
    final next = _occurred!.toUtc();
    final range = _original.occurred;
    if (range is! Json) return next.toIso8601String();
    final start = wall(range.string('start')), end = wall(range.string('end'));
    return {
      ...range,
      'start': next.toIso8601String(),
      if (start != null && end != null) 'end': next.add(end.difference(start)).toIso8601String(),
    };
  }

  Future<void> _save() async {
    if (_saving ||
        [
          _text,
          _title,
          _source,
          _quote,
        ].any((c) => c.value.isComposingRangeValid && !c.value.composing.isCollapsed)) {
      return;
    }
    setState(() => _saving = true);
    final library = ref.read(libraryProvider);
    final indices = _removed.toList()..sort((a, b) => b.compareTo(a));
    final attributed = _quote.text.trim().isNotEmpty || _source.text.trim().isNotEmpty;
    final origin = switch (_original.origin) {
      RecordOrigin.personal when attributed => RecordOrigin.quote,
      RecordOrigin.quote
          when !attributed &&
              (_attribution(_original, 'source') != null ||
                  _attribution(_original, 'quote') != null) =>
        RecordOrigin.personal,
      _ => null,
    };
    try {
      var current = await library.request(
        UpdateRecordMeta(
          _original.id,
          _original.v,
          title: _title.text == _original.title ? null : _title.text,
          text: _text.text,
          just: _just,
          widget: _desktop == _original.widget ? null : _desktop,
          expressed: _changedDate ? _expressed.toUtc().toIso8601String() : null,
          occurred: _event(),
          clearOccurred: _changedEvent && _occurred == null,
          quote: _quote.text == (_attribution(_original, 'quote') ?? '') ? null : _quote.text,
          source: _source.text == (_attribution(_original, 'source') ?? '') ? null : _source.text,
          origin: origin,
          removeAttachment: indices.firstOrNull,
        ),
      );
      // Removing in reverse display order keeps every earlier index stable.
      for (final index in indices.skip(1)) {
        current = await library.request(
          UpdateRecordMeta(current.id, current.v, removeAttachment: index),
        );
      }
      if (mounted) context.go(notePath(_original.id));
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = failureText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final stale = widget.note.v != _original.v;
    final images =
        _original.deferred?.images ??
        ((_original.data.containsKey('photo') ? 1 : 0) + _original.media.photos.length);
    final files = _original.deferred?.files ?? _original.media.files.length;
    String stamp(DateTime value) => '${shortDate(value)}  ${PrismClock.hhmm(value)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: MarkdownModeSwitch(
            index: _preview ? 1 : 0,
            onSelect: (i) => setState(() => _preview = i == 1),
          ),
        ),
        if (_preview)
          MarkdownPreview(
            title: _title.text,
            body: _text.text,
            beforeBody: _quote.text.isEmpty
                ? null
                : QuoteBlock(text: _quote.text, source: _source.text),
          )
        else ...[
          TextField(
            key: const ValueKey('edit-title'),
            controller: _title,
            readOnly: _saving,
            style: PrismTypography.title,
            textInputAction: TextInputAction.next,
            onSubmitted: (_) => focusEditor(widget.bodyFocus),
            decoration: const InputDecoration.collapsed(hintText: '标题'),
          ),
          TextField(
            key: const ValueKey('edit-body'),
            focusNode: widget.bodyFocus,
            controller: _text,
            readOnly: _saving,
            style: PrismTypography.reading,
            minLines: 5,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            autofocus: true,
            decoration: const InputDecoration.collapsed(hintText: '正文'),
          ),
          Field(controller: _quote, hint: '摘录', active: !_saving, lines: 4),
          Field(controller: _source, hint: '出处或页码', active: !_saving),
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              PrismButton(
                label: '记录时间  ${stamp(_expressed)}',
                style: PrismButtonStyle.ghost,
                leading: PrismIcons.calendar,
                onPressed: () => _pick(false),
              ),
              PrismButton(
                label: _occurred == null ? '发生时间' : '发生时间  ${stamp(_occurred!)}',
                style: PrismButtonStyle.ghost,
                leading: PrismIcons.calendar,
                onPressed: () => _pick(true),
              ),
              if (_occurred != null)
                PrismIconButton(
                  icon: PrismIcons.close,
                  label: '清除发生时间',
                  onPressed: () => setState(() {
                    _changedEvent = true;
                    _occurred = null;
                  }),
                ),
            ],
          ),
          if (images + files > 0)
            Wrap(
              spacing: 6,
              children: [
                for (var index = 0; index < images + files; index++)
                  PrismButton(
                    label: index < images
                        ? '照片 ${index + 1}'
                        : _original.media.files.elementAtOrNull(index - images)?.string('name') ??
                              '附件 ${index - images + 1}',
                    style: PrismButtonStyle.secondary,
                    trailing: _removed.contains(index) ? PrismIcons.undo : PrismIcons.close,
                    tooltip: _removed.contains(index) ? '撤销移除' : '移除附件',
                    onPressed: _saving
                        ? null
                        : () => setState(() {
                            if (!_removed.remove(index)) _removed.add(index);
                          }),
                  ),
              ],
            ),
        ],
        if (_error != null || stale && !_saving)
          label(_error ?? '笔记已更新，请重新打开', color: t.sigErr, lines: null),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PrismFilterChip(
              label: '仅记录不分析',
              selected: _just,
              onSelected: (v) => setState(() => _just = v),
            ),
            if (!_original.local)
              PrismFilterChip(
                label: '桌面显示',
                selected: _desktop,
                onSelected: (v) => setState(() => _desktop = v),
              ),
            PrismButton(
              label: '取消',
              style: PrismButtonStyle.ghost,
              onPressed: _saving ? null : () => context.go(notePath(_original.id)),
            ),
            PrismButton(label: '保存修改', onPressed: _saving || stale ? null : _save),
          ],
        ),
      ],
    );
  }
}

class _History extends ConsumerStatefulWidget {
  const _History(this.note);
  final RecordObject note;
  @override
  ConsumerState<_History> createState() => _HistoryState();
}

class _HistoryState extends ConsumerState<_History> {
  final _rows = <PrismObject>[];
  bool _more = true, _busy = false;
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    final list = await attempt(
      context,
      () => ref.read(libraryProvider).request(GetHistory(widget.note.id, offset: _rows.length)),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _more = list?.length == 50;
      _rows.addAll(list ?? []);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Row(
          children: [
            Expanded(child: Text('修订历史', style: PrismTypography.section)),
            PrismIconButton(
              icon: PrismIcons.close,
              label: '关闭历史',
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        for (final o in [
          widget.note,
          ..._rows.where((row) => row.v < widget.note.v && !row.deleted),
        ])
          Container(
            decoration: context.surface(fill: t.subtle),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                label(
                  o.v == widget.note.v
                      ? '当前版本'
                      : switch (wall(o.updated)) {
                          final day? => '${shortDate(day)}  ${PrismClock.hhmm(day)}',
                          _ => '历史版本',
                        },
                  size: PrismSize.caption,
                  color: t.ink2,
                  lines: null,
                ),
                if (o.title.isNotEmpty) Text(o.title, style: PrismTypography.cardTitle),
                SelectableText(o.text, style: PrismTypography.reading),
                if (o.v < widget.note.v)
                  PrismButton(
                    label: '恢复此版本',
                    style: PrismButtonStyle.secondary,
                    onPressed: _busy
                        ? null
                        : () async {
                            setState(() => _busy = true);
                            final updated = await attempt(
                              context,
                              () => ref
                                  .read(libraryProvider)
                                  .request(RestoreNoteRevision(o.id, o.v, widget.note.v)),
                            );
                            if (!context.mounted) return;
                            if (updated != null) {
                              Navigator.pop(context);
                            } else {
                              setState(() => _busy = false);
                            }
                          },
                  ),
              ],
            ),
          ),
        if (_more)
          PrismButton(
            label: '查看更早的版本',
            onPressed: _busy ? null : _load,
            style: PrismButtonStyle.ghost,
          ),
      ],
    );
  }
}
