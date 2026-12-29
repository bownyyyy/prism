import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/features/dynamic_views/workspace.dart';
import 'package:prism_client/state/session.dart';

DateTime _move(DateTime day, int months) {
  final end = DateTime(day.year, day.month + months + 1, 0);
  return DateTime(end.year, end.month, math.min(day.day, end.day));
}

class CalendarView extends ConsumerStatefulWidget {
  const CalendarView(this.frame, {super.key});
  final ViewFrame frame;
  @override
  ConsumerState<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends ConsumerState<CalendarView> {
  late DateTime day;
  bool week = false;
  @override
  void initState() {
    super.initState();
    final frame = widget.frame;
    day =
        frame.rows.map((row) => frame.date(row)).nonNulls.firstOrNull ??
        ref.read(clockProvider).now;
  }

  void _step(int delta) => setState(
    () => day = week ? DateTime(day.year, day.month, day.day + 7 * delta) : _move(day, delta),
  );
  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    final t = context.prism;
    final events = <String, List<ViewRow>>{};
    for (final o in frame.rows) {
      final d = frame.date(o);
      if (d != null) (events[isoDate(d)] ??= []).add(o);
    }
    final selected = events[isoDate(day)] ?? const <ViewRow>[];
    return LayoutBuilder(
      builder: (c, b) {
        final small = b.maxWidth < 640 || context.scale >= 1.3;
        final pad = viewInsets(context);
        return CustomScrollView(
          primary: false,
          slivers: [
            SliverPadding(
              padding: pad,
              sliver: SliverList.list(
                children: [
                  ViewTools([
                    _MonthNavigation(day, (v) => _step(v), week: week),
                    if (!context.handset)
                      Segments(
                        items: const ['月', '周'],
                        index: week ? 1 : 0,
                        onSelect: (i) => setState(() => week = i == 1),
                      ),
                    PrismButton(
                      label: '今天',
                      style: PrismButtonStyle.secondary,
                      onPressed: () => setState(() => day = ref.read(clockProvider).now),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  _Grid(
                    day: day,
                    week: week,
                    small: small,
                    events: events,
                    pick: (v) => setState(() => day = v),
                    open: (o) => frame.open(context, o),
                  ),
                  const SizedBox(height: 17),
                  ViewTools(title: longDate(day), [
                    if (frame.data.editable && frame.dateField != null)
                      PrismButton(
                        key: const ValueKey('calendar-add'),
                        label: '这一天添加记录',
                        leading: PrismIcons.plus,
                        style: PrismButtonStyle.secondary,
                        onPressed: () => frame.add(context, ref, date: day),
                      ),
                  ]),
                  if (selected.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: label('这一天还没有记录。', color: t.ink2),
                    ),
                ],
              ),
            ),
            SliverPadding(
              padding: pad.copyWith(top: 0),
              sliver: SliverList.builder(
                itemCount: selected.length,
                itemBuilder: (_, i) =>
                    RecordTile(frame, selected[i], key: ValueKey('day-event-${selected[i].id}')),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MonthNavigation extends StatelessWidget {
  const _MonthNavigation(this.day, this.change, {this.week = false});
  final DateTime day;
  final ValueChanged<int> change;
  final bool week;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      PrismIconButton(
        icon: PrismIcons.arrowLeft,
        label: week ? '上一周' : '上个月',
        onPressed: () => change(-1),
      ),
      Flexible(
        child: Text(
          '${day.year} 年 ${day.month} 月',
          style: PrismTypography.section,
          textAlign: TextAlign.center,
        ),
      ),
      PrismIconButton(
        icon: PrismIcons.arrowRight,
        label: week ? '下一周' : '下个月',
        onPressed: () => change(1),
      ),
    ],
  );
}

class _Grid extends StatelessWidget {
  const _Grid({
    required this.day,
    required this.pick,
    this.events = const {},
    this.week = false,
    this.small = true,
    this.open,
  });
  final DateTime day;
  final ValueChanged<DateTime> pick;
  final Map<String, List<ViewRow>> events;
  final bool small, week;
  final ValueChanged<ViewRow>? open;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final first = DateTime(day.year, day.month);
    final start = week
        ? DateTime(day.year, day.month, day.day - day.weekday + 1)
        : DateTime(first.year, first.month, 2 - first.weekday);
    final weeks = week
        ? 1
        : ((DateTime(day.year, day.month + 1, 0).day + first.weekday - 1) / 7).ceil();
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: context.surface(fill: t.pane, radius: 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            color: t.subtle,
            child: Row(
              children: [
                for (final ch in '一二三四五六日'.split(''))
                  Expanded(
                    child: Center(
                      child: label(ch, medium: true, color: t.ink2, size: PrismSize.caption),
                    ),
                  ),
              ],
            ),
          ),
          for (var w = 0; w < weeks; w++)
            Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: _cell(context, DateTime(start.year, start.month, start.day + 7 * w + i)),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, DateTime date) {
    final t = context.prism;
    final selected = DateUtils.isSameDay(date, day);
    final rows = events[isoDate(date)] ?? const <ViewRow>[];
    final mark = label(
      '${date.day}',
      size: PrismSize.caption,
      strong: selected,
      color: selected
          ? t.accentInk
          : date.month != day.month
          ? t.ink3
          : t.ink1,
      align: TextAlign.center,
    );
    final capacity = week ? 5 : 1;
    return PrismPressable(
      key: ValueKey('date-${isoDate(date)}'),
      radius: 0,
      touchTarget: false,
      selected: selected,
      label: '${longDate(date)}，${rows.length} 条记录',
      onPressed: () => pick(date),
      builder: (c, state) => Container(
        height: small
            ? math.max(42, 24 * context.scale)
            : week
            ? 220
            : 82,
        padding: EdgeInsets.all(small ? 1 : 6),
        decoration: BoxDecoration(
          color: selected
              ? t.accentSoft
              : state == PrismInteraction.hovered
              ? t.hover
              : t.pane,
          border: Border(top: c.edge, right: c.edge),
        ),
        child: small
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 2,
                children: [mark, dot(rows.isEmpty ? Colors.transparent : t.ink2, size: 4)],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 3,
                children: [
                  Align(alignment: Alignment.centerLeft, child: mark),
                  for (final o in rows.take(capacity))
                    Flexible(
                      child: HoverTile(
                        onTap: !selected
                            ? () => pick(date)
                            : open == null
                            ? null
                            : () => open!(o),
                        fill: t.subtle,
                        stroke: t.line,
                        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 5),
                        radius: 6,
                        child: label(o.title, size: PrismSize.caption, medium: true),
                      ),
                    ),
                  if (rows.length > capacity)
                    Flexible(
                      child: label(
                        '还有 ${rows.length - capacity} 条',
                        size: PrismSize.badge,
                        color: t.ink2,
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// The form uses the same token-based grid and calendar-day arithmetic.
class ChooseDate extends StatefulWidget {
  const ChooseDate(this.initial, {super.key});
  final DateTime initial;
  @override
  State<ChooseDate> createState() => _ChooseDateState();
}

class _ChooseDateState extends State<ChooseDate> {
  late DateTime day = widget.initial;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 10,
    children: [
      const DialogHeading('选择日期'),
      _MonthNavigation(day, (n) => setState(() => day = _move(day, n))),
      _Grid(day: day, pick: (date) => Navigator.pop(context, date)),
    ],
  );
}
