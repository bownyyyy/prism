import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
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
  await sheetDialog<void>(context, ScheduleEditor(item: item, reminder: reminder, date: date));
}

DateTime? checkedDate(String date, String time) {
  final raw = '${date.trim()} ${time.trim()}';
  final parsed = DateTime.tryParse(raw);
  if (parsed == null || '${isoDate(parsed)} ${PrismClock.hhmm(parsed)}' != raw) return null;
  return parsed;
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
  final _title = TextEditingController(),
      _date = TextEditingController(),
      _time = TextEditingController(),
      _end = TextEditingController(),
      _alarm = TextEditingController();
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
    _date.text = isoDate(start);
    _time.text = PrismClock.hhmm(start);
    _end.text = PrismClock.hhmm(until);
    _alarm.text = PrismClock.hhmm(
      wall(widget.reminder?.at) ?? start.subtract(const Duration(minutes: 10)),
    );
  }

  @override
  void dispose() {
    for (final c in [_title, _date, _time, _end, _alarm]) {
      c.dispose();
    }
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
      _date.text = isoDate(at);
      _time.text = PrismClock.hhmm(at);
      _end.text = PrismClock.hhmm(at.add(const Duration(minutes: 30)));
      _alarm.text = PrismClock.hhmm(at.subtract(const Duration(minutes: 10)));
    }
    setState(() => _clause = clause);
  }

  Future<void> _save() async {
    if (_busy) return;
    final title = (_clause?.title ?? _title.text).trim();
    final start = checkedDate(_date.text, _time.text);
    var end = checkedDate(_date.text, _end.text);
    var alarm = checkedDate(_date.text, _alarm.text);
    if (title.isEmpty || start == null || end == null || start == end) {
      setState(() => _issue = '请填写事项和有效的日期、起止时间。');
      return;
    }
    if (end.isBefore(start)) end = end.add(const Duration(days: 1));
    if (_remind && alarm != null && alarm.isAfter(start)) {
      alarm = alarm.subtract(const Duration(days: 1));
    }
    if (_remind && (alarm == null || !alarm.isAfter(_now))) {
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
              if (item?.local != true) 'widget': _public,
            },
            id: id,
            expected: item?.v ?? 0,
            local: item?.local,
          ),
          if (_remind || oldAlarm != null)
            Edit(
              'reminder',
              {
                'targetId': id,
                'deviceId': device,
                'status': _remind ? 'pending' : 'cancelled',
                'at': _remind ? alarm!.toUtc().toIso8601String() : oldAlarm?.at,
              },
              id: alarmId,
              expected: oldAlarm?.v ?? 0,
              local: item?.local,
            ),
        ]),
      );
      if (_remind || oldAlarm != null) {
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
    Widget input(String name, TextEditingController field, String hint) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 5,
      children: [
        label(name, color: t.ink2),
        Field(controller: field, hint: hint, active: !_busy),
      ],
    );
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
          autofocus: true,
          hint: '事项，或输入「安排明天下午三点开会」',
          onChanged: _parse,
        ),
        if (_clause != null) label('已识别 · ${_clause!.title}', color: t.ink2, lines: null),
        input('日期', _date, '年-月-日'),
        Row(
          spacing: 10,
          children: [
            Expanded(child: input('开始', _time, '16:30')),
            Expanded(child: input('结束', _end, '17:00')),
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
                  label: '在小部件公开显示',
                  selected: _public,
                  onSelected: (v) => setState(() => _public = v),
                ),
            ],
          ),
          if (_remind) ...[
            input('提醒时间', _alarm, '16:20'),
            label('提醒将先保存在本机，系统登记成功后会显示已设提醒。', size: PrismSize.caption, color: t.ink2, lines: null),
          ],
        ],
        if (_issue != null) label(_issue!, color: t.ink2, lines: null),
        Wrap(
          spacing: 8,
          alignment: WrapAlignment.end,
          children: [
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
