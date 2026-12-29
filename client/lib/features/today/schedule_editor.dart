import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/features/shared/actions.dart';
import 'package:prism_client/features/shared/date_tile.dart';
import 'package:prism_client/core/ids.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/record.dart';
import 'package:prism_client/domain/schedule_parser.dart';
import 'package:prism_client/state/native_sync.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

Future<void> editSchedule(
  BuildContext context, {
  ActionObject? item,
  ReminderObject? reminder,
  DateTime? date,
}) async {
  if (item != null && reminder == null && (item.start ?? item.deadline) != null) {
    final library = ProviderScope.containerOf(context, listen: false).read(libraryProvider);
    final details = await attempt(
      context,
      () => library.request(LoadDay((item.start ?? item.deadline!).toLocal(), includeChat: false)),
    );
    if (!context.mounted || details == null) return;
    reminder = details.reminders.where((r) => r.targetId == item.id).firstOrNull;
  }
  await showPrismModalSheet<void>(
    context,
    ScheduleEditor(item: item, reminder: reminder, date: date),
  );
}

class ScheduleEditor extends ConsumerStatefulWidget {
  const ScheduleEditor({super.key, this.item, this.reminder, this.date, this.slot});
  final ActionObject? item;
  final ReminderObject? reminder;
  final DateTime? date;
  final PlanSlot? slot;
  @override
  ConsumerState<ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends ConsumerState<ScheduleEditor> {
  final _title = TextEditingController(), _detail = TextEditingController();
  late DateTime _start, _end, _alarm;
  late final _now = ref.read(clockProvider).now;
  late bool _fixed = widget.item?.fixed ?? false;
  late bool _remind = widget.reminder != null;
  late bool _public = widget.item?.widget ?? false;
  bool _busy = false;
  String? _issue;
  ScheduleClause? _clause;
  bool get _editing => widget.item != null || widget.slot != null;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    final start =
        (item?.start ?? item?.deadline ?? widget.slot?.start)?.toLocal() ??
        widget.date ??
        DateTime(_now.year, _now.month, _now.day, _now.hour + 1);
    final until =
        (item?.end ?? widget.slot?.end)?.toLocal() ?? start.add(const Duration(minutes: 30));
    _title.text = item?.title ?? widget.slot?.title ?? '';
    _detail.text = item?.data['detail'] as String? ?? '';
    _start = start;
    _end = until;
    _alarm = wall(widget.reminder?.at) ?? start.subtract(const Duration(minutes: 10));
  }

  @override
  void dispose() {
    _title.dispose();
    _detail.dispose();
    super.dispose();
  }

  void _parse(String text) {
    if (_editing) return;
    final parsed = ScheduleParser.parse(
      RecordObject({
        'type': 'record',
        'id': 'preview',
        'v': 1,
        'author': 'user',
        'data': {'text': text},
      }),
      now: _now,
    );
    final clause = parsed.length == 1 ? parsed.single : null;
    if (clause != null) {
      final at = clause.start.toLocal();
      _start = at;
      _end = at.add(const Duration(minutes: 30));
      _alarm = at.subtract(const Duration(minutes: 10));
    }
    setState(() => _clause = clause);
  }

  void _move(DateTime start) {
    final delta = start.difference(_start);
    setState(() {
      _start = start;
      _end = _end.add(delta);
      _alarm = _alarm.add(delta);
    });
  }

  void _time(DateTime value, {required bool reminder}) {
    var time = DateTime(_start.year, _start.month, _start.day, value.hour, value.minute);
    if (reminder && time.isAfter(_start) || !reminder && time.isBefore(_start)) {
      time = DateTime(
        time.year,
        time.month,
        time.day + (reminder ? -1 : 1),
        time.hour,
        time.minute,
      );
    }
    setState(() {
      if (reminder) {
        _alarm = time;
      } else {
        _end = time;
      }
    });
  }

  Future<void> _delete() async {
    final item = widget.item!;
    setState(() => _busy = true);
    final deleted = await deleteObjects(context, ref.read(libraryProvider), [
      (id: item.id, type: 'action', expected: item.v),
    ], '已删除日程');
    if (!mounted) return;
    if (deleted) {
      Navigator.pop(context);
    } else {
      setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final title = (_clause?.title ?? _title.text).trim();
    final start = _start, end = _end, alarm = _alarm;
    if (title.isEmpty || !end.isAfter(start)) {
      setState(() => _issue = '请填写事项和起止时间');
      return;
    }
    final alarmChanged = widget.reminder == null || wall(widget.reminder?.at) != alarm;
    if (_remind &&
        alarmChanged &&
        (alarm.isAfter(start) || !alarm.isAfter(ref.read(clockProvider).now))) {
      setState(() => _issue = '请选择开始前且尚未到达的提醒时间。');
      return;
    }
    if (widget.slot case final PlanSlot original) {
      Navigator.pop(
        context,
        PlanSlot({
          ...original.toJson(),
          'title': title,
          'start': start.toUtc().toIso8601String(),
          'end': end.toUtc().toIso8601String(),
        }),
      );
      return;
    }
    final item = widget.item;
    final id = item?.id ?? PrismIds.operationId();
    final oldAlarm = widget.reminder;
    final alarmId = oldAlarm?.id ?? PrismIds.operationId();
    final library = ref.read(libraryProvider);
    final alarms = ref.read(reminderStateProvider.notifier);
    setState(() {
      _busy = true;
      _issue = null;
    });
    try {
      final device = (await library.request(const GetStatus())).deviceId;
      await library.request(
        SaveEdits([
          Edit(
            'action',
            {
              'title': title,
              'start': start.toUtc().toIso8601String(),
              'end': end.toUtc().toIso8601String(),
              'fixed': _fixed,
              'detail': _detail.text.trim().isEmpty ? null : _detail.text.trim(),
              if (item?.local != true) 'widget': _public,
            },
            id: id,
            expected: item?.v ?? 0,
            local: item?.local,
          ),
          if (_remind ? alarmChanged : oldAlarm != null)
            Edit(
              'reminder',
              {
                'targetId': id,
                'deviceId': device,
                'status': _remind ? 'pending' : 'cancelled',
                'at': _remind ? alarm.toUtc().toIso8601String() : oldAlarm?.at,
              },
              id: alarmId,
              expected: oldAlarm?.v ?? 0,
              local: item?.local,
            ),
        ]),
      );
      if (_remind ? alarmChanged : oldAlarm != null) {
        await alarms.refresh(requestPermission: _remind);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _issue = failureText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text(_editing ? '调整日程' : '添加日程', style: PrismTypography.section),
        Field(
          key: const ValueKey('schedule-title'),
          controller: _title,
          active: !_busy,
          autofocus: !_editing,
          hint: '事项，如明天下午三点开会',
          onChanged: _parse,
        ),
        if (_clause != null) label('已识别 · ${_clause!.title}', color: t.ink2, lines: null),
        if (widget.slot == null) Field(controller: _detail, hint: '备注', active: !_busy, lines: 3),
        DateTile('日期', _start, onChanged: _busy ? null : _move),
        Row(
          spacing: 10,
          children: [
            Expanded(child: DateTile('开始', _start, time: true, onChanged: _busy ? null : _move)),
            Expanded(
              child: DateTile(
                '结束',
                _end,
                time: true,
                prefix: DateUtils.isSameDay(_start, _end) ? '' : '${shortDate(_end)} ',
                onChanged: _busy ? null : (date) => _time(date, reminder: false),
              ),
            ),
          ],
        ),
        if (widget.slot == null) ...[
          Wrap(
            spacing: 6,
            children: [
              PrismFilterChip(
                label: '固定约定',
                selected: _fixed,
                onSelected: (v) => setState(() => _fixed = v),
              ),
              PrismFilterChip(
                label: '添加提醒',
                selected: _remind,
                onSelected: (v) => setState(() => _remind = v),
              ),
              if (widget.item?.local != true)
                PrismFilterChip(
                  label: '桌面小组件显示',
                  selected: _public,
                  onSelected: (v) => setState(() => _public = v),
                ),
            ],
          ),
          if (_remind)
            DateTile(
              '提醒时间',
              _alarm,
              time: true,
              prefix: DateUtils.isSameDay(_start, _alarm) ? '' : '${shortDate(_alarm)} ',
              onChanged: _busy ? null : (date) => _time(date, reminder: true),
            ),
        ],
        if (_issue != null) label(_issue!, color: t.ink2, lines: null),
        Wrap(
          spacing: 8,
          alignment: WrapAlignment.end,
          children: [
            if (widget.item != null)
              HoverTile(
                touch: true,
                onTap: _busy ? null : _delete,
                padding: const EdgeInsets.all(8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    PrismIcon(PrismIcons.trash, color: t.sigErr),
                    label('删除日程', color: t.sigErr),
                  ],
                ),
              ),
            PrismButton(
              label: '取消',
              style: PrismButtonStyle.ghost,
              onPressed: _busy ? null : () => Navigator.pop(context),
            ),
            PrismButton(
              label: widget.slot != null ? '更新预览' : '保存日程',
              onPressed: _busy ? null : _save,
            ),
          ],
        ),
      ],
    );
  }
}
