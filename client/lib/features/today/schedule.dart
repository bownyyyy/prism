import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/daylight_axis.dart';
import 'package:prism_client/features/shared/actions.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/features/today/schedule_editor.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

final trialProvider = StateProvider<List<PlanSlot>?>((ref) => null);

DateTime when(ActionObject item) => (item.start ?? item.deadline!).toLocal();
bool past(ActionObject item, DateTime now) =>
    item.done || item.skipped || (item.end?.toLocal() ?? when(item)).isBefore(now);

/// Keep the prototype's six-hour window when possible, but include even a
/// late-night appointment after an early launch. Wall-clock arithmetic avoids
/// drifting into a different date on a daylight-saving transition.
List<String> daylightLabels(DateTime now, Iterable<DateTime> starts) {
  final start = now.hour * 60;
  final last = starts.fold(start, (latest, at) => math.max(latest, at.hour * 60 + at.minute));
  final step = math.max(90, ((last - start) / 120).ceil() * 30);
  final end = math.min(24 * 60, start + step * 4);
  String stamp(int minute) => '${two(minute ~/ 60)}:${two(minute % 60)}';
  return [for (var i = 0; i <= 4; i++) stamp(start + (end - start) * i ~/ 4)];
}

List<ActionObject> chronological(DayDetails? details) {
  final items = details?.day.actions.whereType<ActionObject>().toList() ?? <ActionObject>[];
  return items..sort((a, b) => when(a).compareTo(when(b)));
}

class DayPill extends ConsumerWidget {
  const DayPill({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final day = ref.watch(todayProvider.select((s) => s.valueOrNull));
    final now = ref.read(clockProvider).now;
    final next = chronological(day).where((a) => !past(a, now)).firstOrNull;
    final date = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '${now.month} 月 ${now.day} 日  ',
            style: PrismTypography.serif(PrismSize.cardTitle.sp, height: 1.2),
          ),
          TextSpan(
            text: '周${weekday(now)}',
            style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink3),
          ),
        ],
      ),
    );
    final info = label(
      next == null ? '查看日程 ›' : '${PrismClock.hhmm(when(next))}  ${next.title} ›',
      color: t.ink2,
      size: PrismSize.caption,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: HoverTile(
        key: const ValueKey('day-pill'),
        radius: 14,
        fill: t.subtle,
        stroke: t.line,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        onTap: () => context.go('/today?schedule=1'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (context.scale > 1.35)
              Wrap(alignment: WrapAlignment.spaceBetween, spacing: 10, children: [date, info])
            else
              Row(
                spacing: 8,
                children: [
                  date,
                  Expanded(
                    child: Align(alignment: Alignment.centerRight, child: info),
                  ),
                ],
              ),
            DaylightAxis.ribbon(
              now: PrismClock.hhmm(now),
              progress: (now.hour * 60 + now.minute) / 1440,
            ),
          ],
        ),
      ),
    );
  }
}

class SchedulePane extends ConsumerStatefulWidget {
  const SchedulePane({super.key, this.summary = false});
  final bool summary;
  @override
  ConsumerState<SchedulePane> createState() => _SchedulePaneState();
}

class _SchedulePaneState extends ConsumerState<SchedulePane> {
  bool _expanded = false;
  Future<void> _trial() async {
    final now = ref.read(clockProvider).now;
    final values = await attempt(
      context,
      () => ref.read(libraryProvider).request(TrialSchedule(isoDate(now), now)),
    );
    if (!mounted || values == null) return;
    if (values.isEmpty) {
      notice(context, '今天没有可以重新安排的事项。');
      return;
    }
    ref.read(trialProvider.notifier).state = values;
    context.go('/today');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final data = ref.watch(todayProvider).valueOrNull;
    final now = ref.read(clockProvider).now;
    final all = chronological(data);
    final previous = all.where((a) => past(a, now)).toList();
    final upcoming = all.where((a) => !past(a, now)).toList();
    final direction = data?.direction;
    final labels = daylightLabels(now, upcoming.map(when));
    final compact = context.narrow;
    final tablet = !context.windows;
    Future<void> add() => editSchedule(context);
    Future<void> calendar() async {
      final choice = await showPrismModalSheet<_CalendarChoice>(context, const _Calendar());
      if (!context.mounted || choice == null) return;
      await editSchedule(context, item: choice.item, reminder: choice.reminder, date: choice.date);
    }

    if (widget.summary) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DayPill(),
          PrismPageHeader(
            compact: true,
            title: label('今日日程', strong: true),
            divider: false,
            actions: [
              PrismIconButton(icon: PrismIcons.plus, label: '添加日程', onPressed: add),
              PrismIconButton(icon: PrismIcons.refresh, label: '从现在重排', onPressed: _trial),
              PrismIconButton(icon: PrismIcons.calendar, label: '月历', onPressed: calendar),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(
              spacing: 7,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final a in upcoming.take(2)) ScheduleCard(item: a, day: data!),
                if (upcoming.isEmpty)
                  label(
                    previous.isEmpty ? '今天还没有安排' : '今天的安排已结束',
                    size: PrismSize.secondary,
                    color: t.ink3,
                  ),
                if (upcoming.length > 2 || previous.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: PrismButton(
                      label: '查看全部日程 ›',
                      style: PrismButtonStyle.ghost,
                      onPressed: () => context.go('/today?schedule=1'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }
    final header = LayoutBuilder(
      builder: (context, box) {
        final small = box.maxWidth < 336 * context.scale || compact;
        final tight = context.scale > 1.55;
        return PrismPageHeader(
          compact: true,
          leading: compact
              ? PrismIconButton(
                  icon: PrismIcons.arrowLeft,
                  label: '返回今日',
                  onPressed: () => context.go('/today'),
                )
              : null,
          title: label(
            small ? '日程安排' : '日程安排   ·   剩余 ${upcoming.length} 项',
            lines: null,
            medium: true,
            color: t.ink2,
          ),
          window: compact,
          actions: [
            if (tight || tablet && small)
              PrismIconButton(icon: PrismIcons.refresh, label: '从现在重排', onPressed: _trial)
            else
              HoverTile(
                fill: t.accentSoft,
                onTap: _trial,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                child: label(
                  '从现在重排',
                  size: PrismSize.caption,
                  height: 1.2,
                  color: t.accentInk,
                  medium: true,
                ),
              ),
            if (small)
              PrismIconButton(icon: PrismIcons.plus, label: '添加日程', onPressed: add)
            else
              PrismButton(label: '+ 添加', style: PrismButtonStyle.ghost, onPressed: add),
            if (small)
              PrismIconButton(icon: PrismIcons.calendar, label: '月历', onPressed: calendar)
            else
              PrismButton(label: '月历', style: PrismButtonStyle.ghost, onPressed: calendar),
          ],
        );
      },
    );
    return WorkspacePane(
      header: header,
      child: LayoutBuilder(
        builder: (context, size) {
          final short = size.maxHeight < 390 || context.scale >= 1.65 && size.maxHeight < 566;
          final date = Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 8,
            children: [
              Text(
                '${now.month} 月 ${now.day} 日',
                style: PrismTypography.date.copyWith(color: t.ink1),
              ),
              label('星期${weekday(now)}', color: t.ink3, size: PrismSize.caption),
            ],
          );
          final earlier = previous.isEmpty
              ? null
              : HoverTile(
                  key: const ValueKey('earlier'),
                  fill: t.subtle,
                  onTap: () => setState(() => _expanded = !_expanded),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    spacing: 6,
                    children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '早些时候  ·  ',
                                style: PrismTypography.ui(PrismSize.label.sp, color: t.ink2),
                              ),
                              TextSpan(
                                text: previous.length == 1
                                    ? '${PrismClock.hhmm(when(previous.first))} ${previous.first.title}'
                                    : '${previous.length} 项',
                                style: PrismTypography.ui(
                                  PrismSize.label.sp,
                                  weight: FontWeight.w500,
                                  color: t.ink1,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (previous.every((a) => a.done))
                        label('已完成', size: PrismSize.caption, medium: true, color: t.sigOk),
                      PrismIcon(
                        _expanded ? PrismIcons.chevronDown : PrismIcons.chevronRight,
                        size: 13.5,
                        color: t.ink3,
                      ),
                    ],
                  ),
                );
          Widget timeline(double minHeight) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_expanded)
                for (final a in previous)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ScheduleCard(item: a, day: data!),
                  ),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: minHeight),
                child: DaylightAxis(
                  now: PrismClock.hhmm(now),
                  labels: labels,
                  children: [
                    for (final a in upcoming) ScheduleCard(item: a, day: data!),
                    if (upcoming.isEmpty && data != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: PrismButton(
                          label: '添加日程',
                          style: PrismButtonStyle.quiet,
                          leading: PrismIcons.plus,
                          onPressed: add,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
          final bottom = direction == null ? null : _Direction(direction);
          final content = Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
            child: Column(
              spacing: 12,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                date,
                ?earlier,
                if (short)
                  timeline(230)
                else
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => SyncList(
                        child: SingleChildScrollView(
                          primary: false,
                          physics: context.handset ? const AlwaysScrollableScrollPhysics() : null,
                          child: timeline(box.maxHeight),
                        ),
                      ),
                    ),
                  ),
                ?bottom,
              ],
            ),
          );
          return short
              ? SyncList(
                  child: SingleChildScrollView(
                    primary: false,
                    physics: context.handset ? const AlwaysScrollableScrollPhysics() : null,
                    child: content,
                  ),
                )
              : content;
        },
      ),
    );
  }
}

class ScheduleCard extends ConsumerWidget {
  const ScheduleCard({super.key, required this.item, this.day});
  final ActionObject item;
  final DayDetails? day;

  Future<void> _move(
    BuildContext context,
    WidgetRef ref,
    ReminderObject? reminder, {
    required bool tomorrow,
  }) async {
    final library = ref.read(libraryProvider);
    final from = when(item);
    final now = ref.read(clockProvider).now;
    final start = tomorrow
        ? DateTime(now.year, now.month, now.day + 1, from.hour, from.minute)
        : from.add(const Duration(hours: 1));
    final delta = start.difference(from);
    String shift(DateTime stamp) => stamp.add(delta).toUtc().toIso8601String();
    await attempt(
      context,
      () => library.request(
        SaveEdits([
          Edit(
            'action',
            {
              if (item.start case final date?) 'start': shift(date),
              if (item.end case final date?) 'end': shift(date),
              if (item.deadline case final date?) 'deadline': shift(date),
            },
            id: item.id,
            expected: item.v,
          ),
          if (reminder != null && wall(reminder.at) != null)
            Edit(
              'reminder',
              {'at': shift(wall(reminder.at)!), 'status': 'pending'},
              id: reminder.id,
              expected: reminder.v,
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reminder = day?.reminders.where((r) => r.targetId == item.id).firstOrNull;
    final time = when(item);
    final end = item.end?.toLocal();
    final alarm = wall(reminder?.at);
    final detail = item.data['detail'] as String?;
    final t = context.prism;
    final status = item.done ? '取消完成' : '标记完成';
    void open() => unawaited(editSchedule(context, item: item, reminder: reminder));
    Future<void> complete() async {
      final mobile = context.handset;
      final saved = await attempt(
        context,
        () => ref
            .read(libraryProvider)
            .save(Edit('action', {'done': !item.done}, id: item.id, expected: item.v)),
      );
      if (saved != null && mobile) await HapticFeedback.lightImpact();
    }

    Future<void> menu([Offset? point]) async {
      final library = ref.read(libraryProvider);
      var active = reminder;
      if (day == null) {
        final details = await attempt(
          context,
          () => library.request(LoadDay(time, includeChat: false)),
        );
        if (!context.mounted || details == null) return;
        active = details.reminders.where((r) => r.targetId == item.id).firstOrNull;
      }
      await showPrismActionSheet(
        context,
        anchor: point,
        actions: [
          PrismActionItem(label: status, icon: PrismIcons.check, onTap: complete),
          PrismActionItem(label: '编辑', icon: PrismIcons.edit, onTap: open),
          PrismActionItem(
            label: '顺延 1 小时',
            icon: PrismIcons.arrowRight,
            onTap: () => _move(context, ref, active, tomorrow: false),
          ),
          PrismActionItem(
            label: '移到明天',
            icon: PrismIcons.calendar,
            onTap: () => _move(context, ref, active, tomorrow: true),
          ),
          PrismActionItem(
            label: '删除',
            icon: PrismIcons.trash,
            destructive: true,
            onTap: () => deleteObjects(context, library, [
              (id: item.id, type: 'action', expected: item.v),
            ], '已删除日程'),
          ),
        ],
      );
    }

    return GestureDetector(
      onLongPress: menu,
      onSecondaryTapDown: (event) => menu(event.globalPosition),
      child: PrismCard(
        onTap: open,
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 7),
        child: Row(
          children: [
            Semantics(
              checked: item.done,
              label: status,
              child: PrismPressable(
                key: ValueKey('schedule-check-${item.id}'),
                onPressed: complete,
                builder: (context, state) => SizedBox.square(
                  dimension: context.handset ? 44 : 30,
                  child: Center(
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: item.done ? t.sigOk : t.ink3),
                        color: item.done ? t.sigOk : null,
                      ),
                      child: item.done
                          ? PrismIcon(PrismIcons.check, size: 13, color: t.onPrimary)
                          : null,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Wrap(
                    spacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      dot(t.daylight(PrismClock.periodAt(time))),
                      label(
                        [
                          PrismClock.hhmm(time),
                          if (end != null) '– ${PrismClock.hhmm(end)}',
                          if (item.start == null) '前',
                          if (item.done)
                            '· 已完成'
                          else if (item.skipped)
                            '· 已跳过'
                          else if (item.fixed)
                            '· 固定约定',
                        ].join(' '),
                        size: PrismSize.caption,
                        color: t.ink2,
                        lines: null,
                      ),
                    ],
                  ),
                  label(
                    item.title,
                    lines: null,
                    medium: true,
                    size: PrismSize.body,
                    color: item.done ? t.ink3 : t.ink1,
                  ),
                  if (detail != null && detail.isNotEmpty)
                    label(detail, lines: 2, color: t.ink2, size: PrismSize.caption),
                  if (alarm != null)
                    label(
                      '${reminder?.status == 'approximate' ? '约 ' : ''}${PrismClock.hhmm(alarm)} 提醒',
                      color: t.ink3,
                      size: PrismSize.caption,
                    ),
                ],
              ),
            ),
            PrismIconButton(icon: PrismIcons.more, label: '更多日程操作', onPressed: menu),
          ],
        ),
      ),
    );
  }
}

class _Direction extends ConsumerWidget {
  const _Direction(this.item);
  final DirectionObject item;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    return HoverTile(
      fill: t.subtle,
      stroke: t.line,
      radius: 11,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      onTap: () => unawaited(
        showPrismModalSheet<void>(
          context,
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              label('长期方向', color: t.ink3),
              Text(item.title, style: PrismTypography.heading),
              if (hasAttachments(item)) Attachments(item),
              if (item.text.isNotEmpty) SelectableText(item.text, style: PrismTypography.body),
              if (!item.local && item.author == 'user')
                Builder(
                  builder: (sheet) => PrismFilterChip(
                    label: '桌面小组件显示',
                    selected: item.widget,
                    onSelected: (value) async {
                      final saved = await attempt(
                        sheet,
                        () => ref
                            .read(libraryProvider)
                            .save(
                              Edit('direction', {'widget': value}, id: item.id, expected: item.v),
                            ),
                      );
                      if (saved != null && sheet.mounted) Navigator.pop(sheet);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
      child: Row(
        spacing: 10,
        children: [
          if (hasAttachments(item)) PhotoThumb(item.id, item.v, width: 50),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 1,
              children: [
                label('长期方向', size: PrismSize.badge, color: t.ink3),
                Text(
                  item.title,
                  style: PrismTypography.serif(PrismSize.secondary.sp, height: 1.3),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          PrismIcon(PrismIcons.chevronRight, size: 13.5, color: t.ink3),
        ],
      ),
    );
  }
}

// Dismiss the calendar before editing so the delete undo remains tappable.
typedef _CalendarChoice = ({ActionObject? item, ReminderObject? reminder, DateTime? date});

class _Calendar extends ConsumerStatefulWidget {
  const _Calendar();
  @override
  ConsumerState<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends ConsumerState<_Calendar> {
  late DateTime _day = ref.read(clockProvider).now;
  late Future<DayDetails> _entries = _load();
  Future<DayDetails> _load() =>
      ref.read(libraryProvider).request(LoadDay(_day, includeChat: false));
  void _change(DateTime d) => setState(() {
    _day = d;
    _entries = _load();
  });
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final first = DateTime(_day.year, _day.month);
    final days = DateUtils.getDaysInMonth(_day.year, _day.month);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Row(
          children: [
            Expanded(child: Text('${_day.year} 年 ${_day.month} 月', style: PrismTypography.section)),
            PrismIconButton(
              icon: PrismIcons.arrowLeft,
              label: '上个月',
              onPressed: () => _change(DateTime(first.year, first.month - 1)),
            ),
            PrismIconButton(
              icon: PrismIcons.arrowRight,
              label: '下个月',
              onPressed: () => _change(DateTime(first.year, first.month + 1)),
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, box) => Wrap(
            children: [
              for (var i = 0; i < days + first.weekday + 6; i++)
                SizedBox(
                  width: box.maxWidth / 7,
                  height: math.max(context.handset ? 44 : 34, context.scale * 23),
                  child: i < 7
                      ? Center(
                          child: label('一二三四五六日'[i], color: t.ink3, size: PrismSize.caption),
                        )
                      : i < first.weekday + 6
                      ? null
                      : HoverTile(
                          active: _day.day == i - first.weekday - 5,
                          onTap: () =>
                              _change(DateTime(first.year, first.month, i - first.weekday - 5)),
                          child: Center(child: label('${i - first.weekday - 5}')),
                        ),
                ),
            ],
          ),
        ),
        FutureBuilder<DayDetails>(
          future: _entries,
          builder: (context, snapshot) => Column(
            children: [
              for (final item in chronological(snapshot.data))
                HoverTile(
                  touch: true,
                  onTap: () => Navigator.pop<_CalendarChoice>(context, (
                    item: item,
                    reminder: snapshot.data!.reminders
                        .where((r) => r.targetId == item.id)
                        .firstOrNull,
                    date: null,
                  )),
                  child: label('${PrismClock.hhmm(when(item))}  ${item.title}', lines: null),
                ),
            ],
          ),
        ),
        PrismButton(
          label: '+ 添加日程',
          onPressed: () => Navigator.pop<_CalendarChoice>(context, (
            item: null,
            reminder: null,
            date: DateTime(_day.year, _day.month, _day.day, 9),
          )),
        ),
      ],
    );
  }
}
