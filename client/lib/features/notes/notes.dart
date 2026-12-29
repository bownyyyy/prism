import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/db/dao_search.dart';
import 'package:prism_client/data/network/protocol.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/notes/ask.dart';
import 'package:prism_client/features/notes/calendar_review.dart';
import 'package:prism_client/features/notes/timeline_review.dart';
import 'package:prism_client/features/notes/view_switch.dart';
import 'package:prism_client/features/notes/note_card.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/notes/reading.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class NotesScreen extends ConsumerWidget {
  const NotesScreen({super.key, this.id});
  final String? id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uri = GoRouterState.of(context).uri;
    final mode = ref.watch(noteViewProvider);
    if (id == null && mode != NoteViewMode.list) {
      return WorkspacePane(
        header: PaneBar(
          window: true,
          title: SingleChildScrollView(
            primary: false,
            scrollDirection: Axis.horizontal,
            child: NoteViewSwitch(mode),
          ),
          children: [
            PrismIconButton(
              icon: PrismIcons.plus,
              label: '写笔记',
              onPressed: () => navigate(context, ref, '/notes/write'),
            ),
          ],
        ),
        child: mode == NoteViewMode.calendar ? const CalendarReview() : const TimelineReview(),
      );
    }
    final first = ref.watch(notesProvider.select((s) => s.rows.firstOrNull?.id));
    final selected = id ?? (context.narrow ? null : first);
    final hit = ref.watch(
      notesProvider.select((s) => s.rows.where((r) => r.id == selected).firstOrNull),
    );
    final list = NoteList(selected: selected);
    final ask = uri.asking && selected != null;
    final reading = selected == null
        ? const WorkspacePane(
            header: PaneBar(window: true, title: SizedBox.shrink()),
            child: NoticeView('选择一篇笔记', icon: PrismIcon(PrismIcons.notes, size: 24)),
          )
        : ReadingPaper(
            key: ValueKey('read-$selected'),
            id: selected,
            hit: hit,
            third: ask && context.wide,
          );
    if (context.narrow && selected == null) return list;
    final main = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!context.narrow) ...[
          AnimatedContainer(
            duration: PrismMotion.duration(context, PrismMotion.sidebar),
            curve: PrismMotion.sidebarCurve,
            width: ask || !context.wide
                ? 276
                : (context.screenWidth * .24).clamp(276, 296) +
                      (context.scale - 1).clamp(0, 1) * 80,
            child: list,
          ),
          const SizedBox(width: 7),
        ],
        Expanded(child: reading),
        if (context.wide && selected != null)
          PaneReveal(
            visible: ask,
            child: Padding(
              padding: const EdgeInsets.only(left: 7),
              child: SizedBox(
                width: (context.screenWidth * .226).clamp(264.0, 312.0),
                child: AskPane(id: selected),
              ),
            ),
          ),
      ],
    );
    if (context.wide || selected == null) return main;
    return Stack(
      children: [
        main,
        Positioned.fill(
          child: OverlayPane(
            open: ask,
            onDismiss: () => context.go(notePath(selected)),
            width: context.handset ? context.screenWidth : math.min(370, context.screenWidth - 94),
            child: ColoredBox(
              color: context.prism.pane,
              child: AskPane(id: selected),
            ),
          ),
        ),
      ],
    );
  }
}

class NoteList extends ConsumerStatefulWidget {
  const NoteList({super.key, this.selected});
  final String? selected;
  @override
  ConsumerState<NoteList> createState() => _NoteListState();
}

class _NoteListState extends ConsumerState<NoteList> {
  late final _notes = ref.read(notesProvider);
  late final _input = TextEditingController(text: _notes.query);
  final _searchFocus = FocusNode();
  late final _scroll = ScrollController(
    initialScrollOffset: _notes.offset,
    keepScrollOffset: false,
  );
  late final _filters = ScrollController();
  @override
  void initState() {
    super.initState();
    _scroll.addListener(_position);
  }

  void _position() {
    if (!_scroll.hasClients) return;
    _notes.offset = _scroll.offset;
    if (_scroll.position.extentAfter < 240) unawaited(_notes.moreRows());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _filters.dispose();
    _input.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _reset() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _submit() async {
    if (_input.value.isComposingRangeValid && !_input.value.composing.isCollapsed) return;
    _reset();
    if (_notes.semantic) {
      dismissEditor();
      await _notes.submitMeaning();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(notesProvider);
    final rows = state.rows;
    final t = context.prism;
    final mobile = context.handset;
    final filter = NoteFilters(
      filter: state.filter,
      onChange: (f) {
        _reset();
        state.changeFilter(f);
      },
    );
    final compact = context.scale > 1.3 || mobile && context.screenWidth < 360;
    final write = compact || mobile
        ? PrismIconButton(
            icon: PrismIcons.plus,
            label: '写笔记',
            onPressed: () => navigate(context, ref, '/notes/write'),
          )
        : PrismButton(
            key: const ValueKey('write-note'),
            label: '写笔记',
            leading: PrismIcons.plus,
            onPressed: () => navigate(context, ref, '/notes/write'),
          );
    final title = Row(
      spacing: 7,
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: mobile ? '笔记库' : '全部笔记',
                  style: mobile ? PrismTypography.heading : PrismTypography.cardTitle,
                ),
                if (!mobile && state.total != null && !compact)
                  TextSpan(
                    text: '  ${state.total}',
                    style: PrismTypography.ui(PrismSize.label.sp, color: t.ink3),
                  ),
              ],
            ),
            maxLines: 2,
          ),
        ),
        if (mobile && compact)
          PrismIconButton(
            icon: PrismIcons.file,
            label: '集合 · 主题 ›',
            onPressed: () => navigate(context, ref, '/collections'),
          )
        else if (mobile)
          PrismButton(
            label: '集合 · 主题 ›',
            style: PrismButtonStyle.ghost,
            onPressed: () => navigate(context, ref, '/collections'),
          ),
        write,
        if (mobile)
          PrismIconButton(
            icon: PrismIcons.settings,
            label: '设置',
            onPressed: () => navigate(context, ref, '/settings'),
          ),
        if (context.windows && context.narrow) const WindowControls(),
      ],
    );
    final search = Container(
      padding: mobile ? const EdgeInsets.symmetric(horizontal: 9, vertical: 7) : EdgeInsets.zero,
      decoration: mobile ? context.surface(fill: t.subtle, radius: 12) : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: mobile ? 5 : 8,
        children: [
          Field(
            key: const ValueKey('notes-query'),
            focus: _searchFocus,
            embedded: mobile,
            controller: _input,
            hint: state.semantic ? '输入后按回车，向个人服务器查找' : '搜索笔记内容…',
            leading: mobile ? null : PrismIcon(PrismIcons.search, size: 13.5, color: t.ink3),
            end: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state.query.isNotEmpty)
                  PrismIconButton(
                    label: '清空搜索',
                    icon: PrismIcons.close,
                    size: 13.5,
                    onPressed: () {
                      _input.clear();
                      _reset();
                      state.changeQuery('');
                    },
                  ),
                if (state.semantic)
                  PrismIconButton(
                    icon: PrismIcons.arrowRight,
                    label: '提交按意思查找',
                    onPressed: state.query.trim().isEmpty || state.searching ? null : _submit,
                  ),
              ],
            ),
            onChanged: (s) {
              _reset();
              state.changeQuery(s);
            },
            onSubmitted: (_) => unawaited(_submit()),
            action: TextInputAction.search,
          ),
          Segments(
            items: const ['本机文字', '按意思查找'],
            index: state.semantic ? 1 : 0,
            inverse: mobile,
            fontSize: PrismSize.caption,
            expand: true,
            onSelect: (i) {
              _reset();
              state.changeMode(i == 1);
            },
          ),
        ],
      ),
    );
    final header = Container(
      decoration: BoxDecoration(border: Border(bottom: context.edge)),
      padding: EdgeInsets.fromLTRB(mobile ? 13 : 11, mobile ? 4 : 11, mobile ? 13 : 11, 9),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          title,
          const NoteViewSwitch(NoteViewMode.list, expand: true),
          EditorTarget(focus: _searchFocus, child: search),
          if (!mobile || !state.semantic)
            SingleChildScrollView(
              controller: _filters,
              scrollDirection: Axis.horizontal,
              child: filter,
            ),
          if (state.lexical || state.stale)
            label(
              state.stale ? '部分结果版本已更新，请重新查找。' : '服务器返回了原词匹配。',
              size: PrismSize.caption,
              color: t.ink2,
              lines: null,
            ),
        ],
      ),
    );
    final empty = state.error != null
        ? failureText(state.error!)
        : state.busy || state.searching
        ? '正在查找…'
        : state.semantic && !state.submitted
        ? '提交后才会向个人服务器查找'
        : state.query.trim().isNotEmpty || state.filter != NoteFilter.all
        ? '没有匹配的笔记'
        : '还没有笔记';
    final content = rows.isEmpty
        ? NoticeView(
            empty,
            pullable: true,
            action: state.error != null
                ? PrismButton(
                    label: '重试',
                    style: PrismButtonStyle.ghost,
                    onPressed: state.semantic ? _submit : state.reload,
                  )
                : null,
          )
        : ListView.builder(
            controller: _scroll,
            physics: mobile ? const AlwaysScrollableScrollPhysics() : null,
            keyboardDismissBehavior: mobile ? ScrollViewKeyboardDismissBehavior.onDrag : null,
            padding: EdgeInsets.fromLTRB(mobile ? 13 : 8, 6, mobile ? 13 : 8, 16),
            itemCount: rows.length + (state.more ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == rows.length) {
                return PrismButton(
                  label: '查看更多',
                  style: PrismButtonStyle.ghost,
                  onPressed: state.moreRows,
                );
              }
              final entry = rows[index];
              final date = wall(entry.date);
              final before = index == 0 ? null : wall(rows[index - 1].date);
              final month =
                  !state.semantic &&
                  date != null &&
                  (date.month != before?.month || date.year != before?.year);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (month)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 7, 8, 6),
                      child: Text(
                        '${date.year} 年 ${date.month} 月',
                        style: PrismTypography.serif(
                          PrismSize.caption.sp,
                          color: t.ink3,
                          height: 1.35,
                        ),
                      ),
                    ),
                  _NoteTile(
                    key: ValueKey('note-${entry.id}'),
                    entry: entry,
                    active: entry.id == widget.selected,
                  ),
                  SizedBox(height: mobile ? 8 : 3),
                ],
              );
            },
          );
    return WorkspacePane(
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * .7),
              child: SingleChildScrollView(primary: false, child: header),
            ),
            Expanded(child: SyncList(child: content)),
          ],
        ),
      ),
    );
  }
}

class _NoteTile extends ConsumerWidget {
  const _NoteTile({super.key, required this.entry, required this.active});
  final NoteRow entry;
  final bool active;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final mobile = context.handset;
    final date = wall(entry.date);
    final match = switch (entry.match) {
      MatchKind.semantic => '意思相近',
      MatchKind.hybrid => '原词与意思',
      MatchKind.hint => '线索匹配',
      MatchKind.lexical => '原词匹配',
      null => null,
    };
    void open() => navigate(context, ref, notePath(entry.id));
    final title = Text(
      entry.title,
      maxLines: context.scale >= 1.3 ? null : 2,
      overflow: context.scale >= 1.3 ? null : TextOverflow.ellipsis,
      style: entry.quote
          ? PrismTypography.serif(PrismSize.cardTitle.sp, weight: FontWeight.w500, height: 1.38)
          : PrismTypography.ui(PrismSize.body.sp, weight: FontWeight.w500, height: 1.38),
    );
    Widget badge(String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: t.hover, borderRadius: BorderRadius.circular(4)),
      child: label(text, color: t.ink2, size: PrismSize.badge, medium: true),
    );
    return GestureDetector(
      onSecondaryTapDown: (event) => unawaited(
        contextMenu(context, event.globalPosition, {
          '打开笔记': open,
          '编辑': () => navigate(context, ref, '${notePath(entry.id)}?edit=1'),
          '查看修订历史': () => navigate(context, ref, '${notePath(entry.id)}?history=1'),
        }),
      ),
      child: HoverTile(
        active: active,
        onTap: open,
        radius: mobile ? 12 : 9,
        stroke: mobile ? t.line2 : null,
        fill: mobile ? t.elevated : null,
        padding: mobile
            ? const EdgeInsets.all(11)
            : const EdgeInsets.symmetric(horizontal: 9, vertical: 8.5),
        child: Row(
          spacing: 9,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  if (!entry.quote)
                    title
                  else
                    Container(
                      decoration: BoxDecoration(
                        border: Border(left: BorderSide(color: t.sigQuote, width: 2)),
                      ),
                      padding: const EdgeInsets.only(left: 7),
                      child: title,
                    ),
                  if (entry.passage != null) _Snippet(entry),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (match != null)
                        label(match, color: t.ink2, strong: true, size: PrismSize.badge),
                      if (date != null)
                        label(
                          match != null
                              ? '${date.month} 月 ${date.day} 日'
                              : '${two(date.day)} 日  ${two(date.hour)}:${two(date.minute)}',
                          size: PrismSize.caption,
                          color: t.ink3,
                        ),
                      if (entry.local) badge('仅本机'),
                      if (originBadge(entry.origin) case final origin?) badge(origin),
                      if (entry.echo) badge('1 条呼应'),
                    ],
                  ),
                ],
              ),
            ),
            if (entry.photo)
              PhotoThumb(
                entry.id,
                entry.v,
                cached: entry.cached,
                width: mobile ? 46 : 40,
                height: mobile ? 46 : 40,
              ),
          ],
        ),
      ),
    );
  }
}

class _Snippet extends StatelessWidget {
  const _Snippet(this.entry);
  final NoteRow entry;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final range = entry.passage!;
    final s = entry.snippet;
    final units = Passage(range.start - entry.snippetAt, range.end - entry.snippetAt).units(s);
    final before = s.substring(0, units.start).replaceAll(RegExp(r'\s+'), ' ');
    final after = s.substring(units.end).replaceAll(RegExp(r'\s+'), ' ');
    return Text.rich(
      TextSpan(
        style: PrismTypography.ui(PrismSize.secondary.sp, color: t.ink2, height: 1.55),
        children: [
          TextSpan(text: '${entry.snippetAt > 0 ? '…' : ''}$before'),
          TextSpan(
            text: s.substring(units.start, units.end),
            style: TextStyle(backgroundColor: t.warm, color: t.ink1, fontWeight: FontWeight.w600),
          ),
          TextSpan(text: after),
        ],
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }
}
