import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/notes/controller.dart';
import 'package:prism_client/features/notes/note_card.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class CalendarReview extends ConsumerWidget {
  const CalendarReview({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(reviewDayProvider);
    final review = ref.watch(dayReviewProvider(selected));
    final month = ref.watch(calendarProvider((selected.year, selected.month)));
    final grid = _Month(selected, month.valueOrNull);
    final detail = review.hasError
        ? NoticeView(
            '当日回顾暂时不可用',
            action: PrismButton(
              label: '重试',
              onPressed: ref.read(dayReviewProvider(selected).notifier).refresh,
            ),
          )
        : review.valueOrNull == null
        ? const SizedBox.shrink()
        : _Day(selected, review.requireValue);
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 780 || context.scale > 1.5) {
          return SyncList(
            child: ListView(
              primary: false,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
              children: [grid, const SizedBox(height: 22), detail],
            ),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 9,
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.all(22),
                child: grid,
              ),
            ),
            Container(width: context.hairline, color: context.prism.line),
            Expanded(
              flex: 11,
              child: SingleChildScrollView(
                primary: false,
                key: ValueKey(selected),
                padding: const EdgeInsets.all(24),
                child: detail,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Month extends ConsumerWidget {
  const _Month(this.selected, this.month);
  final DateTime selected;
  final NoteCalendarMonth? month;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final today = ref.watch(clockProvider).now;
    final first = DateTime(selected.year, selected.month);
    final leading = first.weekday - 1;
    final length = DateTime(selected.year, selected.month + 1, 0).day;
    void select(DateTime d) =>
        ref.read(reviewDayProvider.notifier).state = DateTime(d.year, d.month, d.day);
    void move(int delta) {
      final max = DateTime(selected.year, selected.month + delta + 1, 0).day;
      select(DateTime(selected.year, selected.month + delta, selected.day.clamp(1, max)));
    }

    Widget cell(int number) {
      if (number < 1 || number > length) return const SizedBox.shrink();
      final d = DateTime(first.year, first.month, number);
      final key = isoDate(d);
      final count = month?.noteCounts[key] ?? 0;
      final schedule = month?.actionCounts[key] ?? 0;
      final active = selected.day == number;
      return Semantics(
        label: '${longDate(d)}，$count 篇笔记，$schedule 项日程',
        selected: active,
        child: HoverTile(
          key: ValueKey('calendar-$key'),
          active: active,
          fill: active ? t.accentSoft : null,
          stroke: active
              ? t.accent
              : DateUtils.isSameDay(today, d)
              ? t.line2
              : null,
          onTap: () => select(d),
          radius: 10,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: 44 * context.scale.clamp(1, 1.5)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 4,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: label(
                    '$number',
                    strong: active,
                    color: active ? t.accentInk : t.ink1,
                    size: PrismSize.body,
                  ),
                ),
                SizedBox(
                  height: 5,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 3,
                    children: [
                      if (count > 0) dot(t.accentInk, size: 5),
                      if (schedule > 0) dot(t.sigQuote, size: 5),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Text('${first.year} 年 ${first.month} 月', style: PrismTypography.section),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PrismIconButton(
                  icon: PrismIcons.arrowLeft,
                  label: '上个月',
                  onPressed: () => move(-1),
                ),
                PrismButton(
                  label: '今天',
                  style: PrismButtonStyle.ghost,
                  onPressed: () => select(today),
                ),
                PrismIconButton(
                  icon: PrismIcons.arrowRight,
                  label: '下个月',
                  onPressed: () => move(1),
                ),
              ],
            ),
          ],
        ),
        Row(
          children: [
            for (final value in '一二三四五六日'.split(''))
              Expanded(
                child: Center(child: label(value, color: t.ink3)),
              ),
          ],
        ),
        for (int row = 0; row < leading + length; row += 7)
          Row(
            spacing: 2,
            children: [for (int i = 0; i < 7; i++) Expanded(child: cell(row + i - leading + 1))],
          ),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            dot(t.accentInk),
            label('个人笔记', color: t.ink2, size: PrismSize.caption),
            dot(t.sigQuote),
            label('日程', color: t.ink2, size: PrismSize.caption),
          ],
        ),
      ],
    );
  }
}

class _Day extends ConsumerWidget {
  const _Day(this.date, this.review);
  final DateTime date;
  final DayReview review;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final clock = ref.read(clockProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text('${longDate(date)} · 当日回顾', style: PrismTypography.section),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            label('个人笔记 · ${review.notes.length}', strong: true),
            PrismButton(
              leading: PrismIcons.plus,
              label: '补记这一天',
              style: PrismButtonStyle.secondary,
              onPressed: () => navigate(context, ref, '/notes/write?date=${isoDate(date)}'),
            ),
          ],
        ),
        if (review.notes.isEmpty) label('这一天还没有笔记。', color: t.ink3),
        for (final note in review.notes) NoteCard(note, key: ValueKey('day-note-${note.id}')),
        const SizedBox(height: 4),
        label('当日日程 · ${review.actions.length}', strong: true),
        if (review.actions.isEmpty) label('这一天没有安排。', color: t.ink3),
        for (final action in review.actions)
          Row(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if ((action.start ?? action.deadline) case final at?)
                label(PrismClock.hhmm(clock.localize(at)), color: t.ink3),
              Expanded(child: label(action.title, lines: null)),
              label(
                action.done
                    ? '已完成'
                    : action.skipped
                    ? '已跳过'
                    : '未完成',
                color: action.done ? t.sigOk : t.ink3,
                size: PrismSize.caption,
              ),
            ],
          ),
        if (review.conversationCount > 0)
          Align(
            alignment: Alignment.centerRight,
            child: PrismButton(
              label: '当天有 ${review.conversationCount} 个 AI 对话 ›',
              style: PrismButtonStyle.ghost,
              onPressed: () => navigate(context, ref, '/assistant?tab=chat'),
            ),
          ),
      ],
    );
  }
}
