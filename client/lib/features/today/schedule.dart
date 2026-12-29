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
import 'package:prism_client/design_system/components/schedule_proposal.dart';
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
      padding: const EdgeInsets.fromLTRB(13, 0, 13, 8),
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
    Future<void> calendar() => sheetDialog<void>(context, const _Calendar());
    if (widget.summary) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DayPill(),
          PaneBar(
            title: label('今日日程', strong: true),
            divider: false,
            children: [
              PrismIconButton(icon: PrismIcons.plus, label: '添加日程', onPressed: add),
              PrismIconButton(icon: PrismIcons.refresh, label: '从现在重排', onPressed: _trial),
              PrismIconButton(icon: PrismIcons.calendar, label: '月历', onPressed: calendar),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Column(
              spacing: 7,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final a in upcoming.take(2)) _ScheduleCard(item: a, day: data!),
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
        return PaneBar(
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
          padding: EdgeInsets.only(left: compact ? 4 : 14, right: 8),
          window: compact,
          children: [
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
                    child: _ScheduleCard(item: a, day: data!),
                  ),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: minHeight),
                child: DaylightAxis(
                  now: PrismClock.hhmm(now),
                  labels: labels,
                  children: [
                    for (final a in upcoming) _ScheduleCard(item: a, day: data!),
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
            padding: const EdgeInsets.fromLTRB(17, 15, 17, 14),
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

class _ScheduleCard extends ConsumerWidget {
  const _ScheduleCard({required this.item, required this.day});
  final ActionObject item;
  final DayDetails day;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reminder = day.reminders.where((r) => r.targetId == item.id).firstOrNull;
    final time = when(item);
    final end = item.end?.toLocal();
    final stamp = PrismClock.hhmm(time);
    final alarm = wall(reminder?.at);
    final detail = alarm == null
        ? item.data['detail'] as String?
        : switch (reminder?.status) {
            'scheduled' => '已设 ${PrismClock.hhmm(alarm)} 系统提醒',
            'approximate' => '约 ${PrismClock.hhmm(alarm)} 提醒',
            _ => '${PrismClock.hhmm(alarm)} 提醒 · 待系统登记',
          };
    void open() => unawaited(editSchedule(context, item: item, reminder: reminder));
    Future<void> complete(bool value) async {
      final mobile = context.handset;
      final saved = await attempt(
        context,
        () => ref
            .read(libraryProvider)
            .save(Edit('action', {'done': value}, id: item.id, expected: item.v)),
      );
      if (saved != null && mobile) await HapticFeedback.lightImpact();
    }

    return GestureDetector(
      onSecondaryTapDown: (event) => unawaited(
        contextMenu(context, event.globalPosition, {
          '调整时间或提醒': open,
          item.done ? '取消完成' : '标记完成': () => unawaited(complete(!item.done)),
        }),
      ),
      child: PrismPressable(
        onPressed: open,
        touchTarget: false,
        label: '编辑日程 ${item.title}',
        builder: (context, state) => AnimatedContainer(
          duration: PrismMotion.duration(context, PrismMotion.hover),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            boxShadow: state == PrismInteraction.hovered ? context.prism.nodeShadow : null,
          ),
          child: PrismScheduleCard(
            entry: PrismScheduleEntry(
              time:
                  '$stamp${end == null ? (item.start == null ? ' 前' : '') : ' – ${PrismClock.hhmm(end)}'}${item.done
                      ? ' · 已完成'
                      : item.skipped
                      ? ' · 已跳过'
                      : item.fixed
                      ? ' · 固定约定'
                      : ' · 可调整'}',
              title: item.title,
              period: PrismClock.periodAt(time),
              detail: detail,
            ),
            completed: item.done,
            onCompleted: complete,
          ),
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
        sheetDialog<void>(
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
                    label: '在小部件公开显示',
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

class _Calendar extends ConsumerStatefulWidget {
  const _Calendar();
  @override
  ConsumerState<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends ConsumerState<_Calendar> {
  late DateTime _day = ref.read(clockProvider).now;
  late Future<List<ActionObject>> _entries = _load();
  Future<List<ActionObject>> _load() async =>
      (await ref.read(libraryProvider).request(HydrateToday(_day))).actions
          .whereType<ActionObject>()
          .toList()
        ..sort((a, b) => when(a).compareTo(when(b)));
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
                  height: math.max(34, context.scale * 23),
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
        FutureBuilder<List<ActionObject>>(
          future: _entries,
          builder: (context, snapshot) => Column(
            children: [
              for (final item in snapshot.data ?? <ActionObject>[])
                HoverTile(
                  onTap: () async {
                    await editSchedule(context, item: item);
                    if (mounted) _change(_day);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: label('${PrismClock.hhmm(when(item))}  ${item.title}', lines: null),
                  ),
                ),
            ],
          ),
        ),
        PrismButton(
          label: '+ 添加日程',
          onPressed: () async {
            await editSchedule(context, date: DateTime(_day.year, _day.month, _day.day, 9));
            if (mounted) _change(_day);
          },
        ),
      ],
    );
  }
}
