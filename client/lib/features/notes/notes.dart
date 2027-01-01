import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/notes/ask.dart';
import 'package:prism_client/features/notes/calendar_review.dart';
import 'package:prism_client/features/notes/timeline_review.dart';
import 'package:prism_client/features/notes/view_switch.dart';
import 'package:prism_client/features/notes/note_card.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/notes/reading.dart';
import 'package:prism_client/features/notes/note_actions.dart';
import 'package:prism_client/features/notes/trash_sheet.dart';
import 'package:prism_client/features/shared/actions.dart';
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
    final mobile = context.narrow;
    final header = _NotesHeader(id == null ? mode : NoteViewMode.list);
    Widget page(Widget child) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(child: child),
      ],
    );
    if (id == null && mode != NoteViewMode.list) {
      return page(
        WorkspacePane(
          child: mode == NoteViewMode.calendar ? const CalendarReview() : const TimelineReview(),
        ),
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
            child: NoticeView('选择一篇笔记', icon: PrismIcon(PrismIcons.notes, size: 24)),
          )
        : ReadingPaper(
            key: ValueKey('read-$selected'),
            id: selected,
            hit: hit,
            third: ask && context.wide,
          );
    if (mobile && selected == null) return page(list);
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
    if (context.wide || selected == null) return page(main);
    final overlay = Stack(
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
    return mobile ? overlay : page(overlay);
  }
}

class _NotesHeader extends ConsumerWidget {
  const _NotesHeader(this.mode);
  final NoteViewMode mode;

  Future<void> _more(BuildContext context, WidgetRef ref) async {
    final state = ref.read(notesProvider);
    void list() {
      ref.read(noteViewProvider.notifier).state = NoteViewMode.list;
      if (GoRouterState.of(context).uri.path != '/notes') context.go('/notes');
    }

    const sorts = {NoteSort.newest: '按记录时间', NoteSort.updated: '按最近更新', NoteSort.oldest: '从早到晚'};
    await showPrismActionSheet(
      context,
      actions: [
        if (context.handset)
          PrismActionItem(
            label: graphDestination.label,
            icon: graphDestination.icon,
            onTap: () => navigate(context, ref, graphDestination.path),
          ),
        PrismActionItem(
          label: state.selecting ? '完成' : '多选管理',
          icon: PrismIcons.selectAll,
          onTap: () {
            list();
            if (state.selecting) {
              state.finishSelection();
            } else {
              state.select();
            }
          },
        ),
        PrismActionItem(
          label: '排序方式',
          icon: PrismIcons.sort,
          trailing: sorts[state.sort],
          onTap: () => showPrismActionSheet(
            context,
            actions: [
              for (final sort in sorts.entries)
                PrismActionItem(
                  label: sort.value,
                  selected: state.sort == sort.key,
                  onTap: () {
                    state.changeSort(sort.key);
                    list();
                  },
                ),
            ],
          ),
        ),
        PrismActionItem(
          label: '已归档笔记',
          icon: PrismIcons.archive,
          onTap: () => showPrismModalSheet<void>(context, const TrashSheet(archived: true)),
        ),
        PrismActionItem(
          label: '最近删除（回收站）',
          icon: PrismIcons.trash,
          onTap: () => showPrismModalSheet<void>(context, const TrashSheet()),
        ),
        PrismActionItem(
          label: '批量整理旧笔记',
          icon: PrismIcons.list,
          onTap: () => navigate(context, ref, settingsPath(4)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mobile = context.narrow;
    final total = ref.watch(notesProvider.select((s) => s.total));
    final switcher = NoteViewSwitch(mode, expand: mobile);
    void write() => navigate(context, ref, '/notes/write');
    return PrismPageHeader(
      key: const ValueKey('notes-header'),
      window: true,
      title: mobile
          ? '笔记'
          : Row(
              spacing: 8,
              children: [
                const Text('笔记'),
                if (total != null)
                  Flexible(
                    child: label('$total 篇', size: PrismSize.caption, color: context.prism.ink3),
                  ),
              ],
            ),
      subBar: mobile ? switcher : null,
      actions: [
        if (!mobile)
          switcher
        else if (!context.handset)
          PrismIconButton(
            icon: PrismIcons.folder,
            label: '集合与主题',
            onPressed: () => navigate(context, ref, '/collections'),
          ),
        PrismIconButton(
          key: const ValueKey('notes-actions'),
          icon: PrismIcons.more,
          label: '更多',
          onPressed: () => _more(context, ref),
        ),
        if (mobile) ...[
          PrismIconButton(icon: PrismIcons.plus, label: '写笔记', onPressed: write),
          PrismIconButton(
            icon: PrismIcons.settings,
            label: '设置',
            onPressed: () => navigate(context, ref, '/settings'),
          ),
        ] else
          PrismButton(
            key: const ValueKey('write-note'),
            label: '写笔记',
            leading: PrismIcons.plus,
            onPressed: write,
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
    ref.listen(
      notesProvider.select((s) => s.rows.firstOrNull?.pinned == true ? s.rows.first.id : null),
      (before, after) {
        if (after != null && before != after) _reset();
      },
    );
    ref.listen(notesProvider.select((s) => s.sort), (_, _) => _reset());
    final t = context.prism;
    final mobile = context.narrow;
    final filter = NoteFilters(
      filter: state.filter,
      onChange: (f) {
        _reset();
        state.changeFilter(f);
      },
    );
    final header = Padding(
      padding: EdgeInsets.fromLTRB(mobile ? 16 : 10, 10, mobile ? 16 : 10, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          PrismSearchBar(
            controller: _input,
            focusNode: _searchFocus,
            hint: state.semantic ? '按意思查找…' : '搜索笔记…',
            onChanged: (value) {
              _reset();
              state.changeQuery(value);
            },
            onSubmitted: (_) => _submit(),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HoverTile(
                  touch: true,
                  radius: 999,
                  fill: state.semantic ? t.accentSoft : null,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  onTap: () {
                    _reset();
                    if (context.handset) unawaited(HapticFeedback.selectionClick());
                    state.changeMode(!state.semantic);
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 3,
                    children: [
                      PrismIcon(
                        PrismIcons.sparkles,
                        color: state.semantic ? t.accentInk : t.ink3,
                        size: 13.5,
                      ),
                      label(
                        '语义',
                        color: state.semantic ? t.accentInk : t.ink2,
                        size: PrismSize.caption,
                      ),
                    ],
                  ),
                ),
                if (state.semantic && state.query.trim().isNotEmpty)
                  PrismIconButton(
                    icon: PrismIcons.arrowRight,
                    label: '提交搜索',
                    onPressed: state.searching ? null : _submit,
                  ),
              ],
            ),
          ),
          SingleChildScrollView(
            controller: _filters,
            scrollDirection: Axis.horizontal,
            child: filter,
          ),
          if (state.stale)
            label('部分笔记已更新，请重新查找', size: PrismSize.caption, color: t.ink2, lines: null),
        ],
      ),
    );
    final empty = state.error != null
        ? failureText(state.error!)
        : state.busy || state.searching
        ? '正在查找…'
        : state.semantic && !state.submitted
        ? ''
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
            padding: EdgeInsets.fromLTRB(mobile ? 16 : 10, 6, mobile ? 16 : 10, 16),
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
                  NoteCard(
                    entry,
                    key: ValueKey('note-${entry.id}'),
                    showDate: true,
                    checked: state.selecting ? state.selected(entry.id) : null,
                    onSelect: state.selecting ? () => state.select(entry) : null,
                    active: entry.id == widget.selected,
                  ),
                  const SizedBox(height: 8),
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
            if (state.selecting) _BatchBar(state),
          ],
        ),
      ),
    );
  }
}

class _BatchBar extends ConsumerStatefulWidget {
  const _BatchBar(this.notes);
  final NotesController notes;
  @override
  ConsumerState<_BatchBar> createState() => _BatchBarState();
}

class _BatchBarState extends ConsumerState<_BatchBar> {
  bool _busy = false;

  Future<void> _apply(PrismIcons action) async {
    final notes = widget.notes;
    final rows = notes.selection;
    if (_busy || rows.isEmpty) return;
    setState(() => _busy = true);
    final library = ref.read(libraryProvider);
    final host = Navigator.of(context).context;
    try {
      switch (action) {
        case PrismIcons.trash:
          if (!await deleteObjects(
            context,
            library,
            rows.map(noteTarget).toList(),
            '已删除 ${rows.length} 篇笔记',
          )) {
            return;
          }
        case PrismIcons.archive:
          await library.request(
            ApplyNoteTriage([for (final row in rows) NoteTriageAction.softArchive(row.id, row.v)]),
          );
          if (host.mounted) {
            undoNotice(host, '已归档 ${rows.length} 篇笔记', () async {
              await library.request(
                ApplyNoteTriage([
                  for (final row in rows) NoteTriageAction.restoreArchived(row.id, row.v + 1),
                ]),
              );
            });
          }
        case PrismIcons.pin:
          for (final row in rows.where((row) => !row.pinned)) {
            await library.request(UpdateRecordMeta(row.id, row.v, pinned: true));
          }
        default:
          return;
      }
      notes.finishSelection();
    } catch (e) {
      if (host.mounted) notice(host, failureText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notes = widget.notes;
    final count = notes.selection.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          label('已选 $count 篇', size: PrismSize.caption),
          for (final item in const [
            (PrismIcons.pin, '置顶'),
            (PrismIcons.archive, '归档'),
            (PrismIcons.trash, '删除'),
          ])
            PrismButton(
              label: item.$2,
              style: PrismButtonStyle.ghost,
              onPressed: _busy || count == 0 ? null : () => _apply(item.$1),
            ),
          PrismButton(
            label: '完成',
            style: PrismButtonStyle.secondary,
            onPressed: _busy ? null : notes.finishSelection,
          ),
        ],
      ),
    );
  }
}
