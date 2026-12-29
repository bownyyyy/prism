import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/assistant/labels.dart';
import 'package:prism_client/features/assistant/reply.dart';
import 'package:prism_client/features/assistant/task_detail.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

// Each press requests the keyboard, including when search is already open.
final mobileTaskSearch = StateProvider.autoDispose<int>((ref) => 0);

class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key, this.workId, this.focusReply = false});
  final String? workId;
  final bool focusReply;
  @override
  ConsumerState<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends ConsumerState<TasksScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _scroll = ScrollController();
  bool _history = false;
  int _limit = 30;
  String? _selected, _inline, _previousInline;
  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TasksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.workId != null) _selected = widget.workId;
  }

  void _open(String id, {bool reply = false}) {
    _selected = id;
    navigate(context, ref, taskPath(id, reply: reply));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final mobile = context.handset;
    final split = !context.narrow && context.scale < 1.65;
    final searchVisible = !mobile || ref.watch(mobileTaskSearch) > 0;
    if (mobile) {
      ref.listen(mobileTaskSearch, (_, request) {
        if (request == 0) return;
        if (_scroll.hasClients) _scroll.jumpTo(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _searchFocus.context != null) focusEditor(_searchFocus);
        });
      });
    }
    final query = _search.text.trim();
    final state = ref.watch(queueProvider((query: query, limit: _limit)));
    final groups = state.valueOrNull;
    final history = _history || query.isNotEmpty;
    final visible = [
      for (final tier in WorkTier.values)
        if (tier != WorkTier.history || history) ...?groups?[tier]?.rows,
    ];
    // Keep a selected task pinned during a remote answer. Re-selecting the
    // first row here would silently dismiss the question and its old draft.
    if (widget.workId != null) _selected = widget.workId;
    _selected ??= visible.firstOrNull?.id;
    final id = widget.workId ?? (split ? _selected : null);
    final detail = id == null
        ? const NoticeView('选择一项任务', detail: '在这里查看交代和成果。')
        : TaskDetail(
            key: ValueKey('task-$id'),
            id: id,
            back: !split,
            focusReply: widget.focusReply,
          );
    if (!split && widget.workId != null) return detail;
    final need = groups?[WorkTier.ask]?.rows.firstOrNull;
    if (mobile && query.isEmpty && groups != null) {
      if (_inline != null && !groups[WorkTier.ask]!.rows.any((w) => w.id == _inline)) {
        _previousInline = _inline;
        _inline = null;
      }
      _inline ??= need?.id;
    }
    final inline = mobile && query.isEmpty ? _inline : null;
    final rows = <Widget>[];
    final footer = <Widget>[];
    if (groups != null) {
      for (final tier in WorkTier.values) {
        final group = groups[tier]!;
        if (group.total == 0) continue;
        final folded = tier == WorkTier.history;
        final section = folded ? footer : rows;
        if (folded) {
          section.add(
            HoverTile(
              key: const ValueKey('task-history'),
              fill: t.pane,
              stroke: t.line,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              onTap: () => setState(() {
                if (query.isNotEmpty) _search.clear();
                _history = !history;
              }),
              child: Row(
                spacing: 5,
                children: [
                  Expanded(
                    child: label(
                      '后台与已结束 · ${group.total}',
                      size: PrismSize.caption,
                      color: t.ink2,
                      lines: null,
                    ),
                  ),
                  label(history ? '收起' : '展开 ›', color: t.ink2, size: PrismSize.caption),
                ],
              ),
            ),
          );
          if (!history) continue;
        } else if (!mobile || group.rows.length > 1 || (tier == WorkTier.ask && inline == null)) {
          section.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
              child: Row(
                spacing: 5,
                children: [
                  Expanded(
                    child: label(
                      tierNames[tier]!,
                      size: PrismSize.caption,
                      strong: true,
                      color: tier == WorkTier.ask ? t.sigNeed : t.ink2,
                      lines: null,
                    ),
                  ),
                  label(
                    '${group.total}',
                    size: PrismSize.caption,
                    strong: true,
                    color: tier == WorkTier.ask ? t.sigNeed : t.ink2,
                  ),
                ],
              ),
            ),
          );
        }
        for (final (i, w) in group.rows.indexed) {
          if (i > 0 || folded) section.add(const SizedBox(height: 6));
          if (tier == WorkTier.ask && w.id == inline) {
            section.add(_InlineQuestion(w, onOpen: () => _open(w.id, reply: true)));
          } else {
            section.add(
              _QueueTile(
                w,
                tier,
                selected: id == w.id,
                onTap: () => _open(w.id, reply: tier == WorkTier.ask),
              ),
            );
          }
        }
        if (group.total > group.rows.length) {
          section.add(
            PrismButton(
              label: '查看更多',
              style: PrismButtonStyle.ghost,
              onPressed: () => setState(() => _limit += 30),
            ),
          );
        }
        section.add(const SizedBox(height: 11));
      }
    }
    if (mobile && query.isEmpty && _previousInline != null && _previousInline != inline) {
      final last = ref.watch(taskProvider(_previousInline!)).valueOrNull;
      if (last != null && last.older.isNotEmpty) {
        rows.insert(
          0,
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: OlderReplies(last, updated: true),
          ),
        );
      }
    }
    final queue = Container(
      key: const ValueKey('task-queue'),
      decoration: BoxDecoration(
        color: mobile ? t.pane : t.subtle,
        border: split ? Border(right: context.edge) : null,
      ),
      child: CustomScrollView(
        controller: _scroll,
        primary: false,
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(mobile ? 13 : 12, mobile ? 0 : 12, mobile ? 13 : 12, 0),
            sliver: SliverList.list(
              children: [
                if (searchVisible || query.isNotEmpty) ...[
                  Field(
                    focus: _searchFocus,
                    key: const ValueKey('task-search'),
                    controller: _search,
                    leading: PrismIcon(PrismIcons.search, color: t.ink3, size: 13.5),
                    fill: mobile ? t.subtle : t.pane,
                    hint: '搜索任务或问题…',
                    onChanged: (_) => setState(() {
                      _limit = 30;
                      if (widget.workId == null) _selected = null;
                    }),
                    end: query.isEmpty && !mobile
                        ? null
                        : PrismIconButton(
                            icon: PrismIcons.close,
                            label: '清空搜索',
                            onPressed: () => setState(() {
                              _search.clear();
                              if (mobile) ref.read(mobileTaskSearch.notifier).state = 0;
                              _selected = null;
                            }),
                          ),
                  ),
                  const SizedBox(height: 11),
                ],
                if (state.hasError)
                  label(failureText(state.error!), lines: null)
                else if (groups != null && rows.isEmpty && footer.isEmpty)
                  NoticeView(
                    query.isEmpty ? '暂无任务' : '没有找到匹配的任务',
                    detail: query.isEmpty ? '有事时，在今日告诉助手就好。' : null,
                  ),
                ...rows,
              ],
            ),
          ),
          if (footer.isNotEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Column(
                  mainAxisAlignment: mobile ? MainAxisAlignment.start : MainAxisAlignment.end,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: footer,
                ),
              ),
            ),
        ],
      ),
    );
    if (!split) return queue;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 286, child: queue),
        Expanded(child: detail),
      ],
    );
  }
}

class _InlineQuestion extends ConsumerWidget {
  const _InlineQuestion(this.work, {required this.onOpen});
  final WorkObject work;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(taskProvider(work.id)).valueOrNull;
    if (data == null ||
        data.pending ||
        data.work.v != work.v ||
        !work.actionsAt(ref.read(clockProvider).now).contains(WorkAction.reply)) {
      return _QueueTile(work, WorkTier.ask, selected: false, onTap: onOpen);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        if (data.older.isNotEmpty) OlderReplies(data, updated: true),
        WorkEditor(work, compact: true, onOpen: onOpen),
      ],
    );
  }
}

class _QueueTile extends StatelessWidget {
  const _QueueTile(this.work, this.tier, {required this.selected, required this.onTap});
  final WorkObject work;
  final WorkTier tier;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = context.prism, w = work;
    final ask = tier == WorkTier.ask;
    final wait = tier == WorkTier.condition;
    final stamp = dateTimeText(w.updated, timeOnly: true);
    final subtitle = ask
        ? '${workTitle(w)} · v${w.v}'
        : wait
        ? '${w.wakeAt != null ? '定时触发' : conditionText(w)} · 无需回答'
        : w.reason?.trim().isNotEmpty == true
        ? w.reason
        : tier == WorkTier.active
        ? '可以补充要求'
        : null;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        boxShadow: selected ? t.paneShadow : null,
      ),
      child: HoverTile(
        key: ValueKey('queue-${w.id}'),
        active: selected,
        onTap: onTap,
        radius: context.handset ? 12 : 10,
        fill: ask
            ? t.sigNeedBg
            : context.handset
            ? t.subtle
            : t.pane,
        stroke: ask
            ? t.sigNeedBd
            : selected
            ? t.line2
            : t.line,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 3,
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                workPill(w, tier),
                if (!wait && stamp.isNotEmpty) label(stamp, color: t.ink3, size: PrismSize.badge),
              ],
            ),
            label(
              ask ? w.question!.trim() : workTitle(w),
              size: PrismSize.secondary,
              medium: true,
              lines: context.scale >= 1.3 ? null : 2,
              height: 1.38,
            ),
            if (subtitle != null && (!context.handset || ask || wait && w.wakeAt == null))
              label(
                subtitle,
                size: PrismSize.caption,
                color: t.ink2,
                lines: context.scale >= 1.3 ? null : 2,
              ),
          ],
        ),
      ),
    );
  }
}
