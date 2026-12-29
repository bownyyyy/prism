import 'package:flutter/material.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/shell/ui.dart';

/// Commit a local minute only after both wheels are confirmed.
class AssistantDateTimeButton extends StatelessWidget {
  const AssistantDateTimeButton({
    super.key,
    required this.title,
    required this.value,
    required this.initial,
    required this.onChanged,
  });

  final String title;
  final DateTime? value;
  final DateTime initial;
  final ValueChanged<DateTime>? onChanged;

  Future<void> _pick(BuildContext context) async {
    final current = value ?? initial;
    final day = await pickPrismDate(context, current);
    if (!context.mounted || day == null) return;
    final time = await pickPrismTime(context, TimeOfDay.fromDateTime(current));
    if (!context.mounted || time == null) return;
    final selected = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (!DateUtils.isSameDay(day, selected) || TimeOfDay.fromDateTime(selected) != time) {
      notice(context, '该时间不存在，请重新选择。');
      return;
    }
    onChanged?.call(selected);
  }

  @override
  Widget build(BuildContext context) {
    final date = value;
    return PrismButton(
      label: date == null ? title : '$title · ${shortDate(date)} ${PrismClock.hhmm(date)}',
      leading: PrismIcons.calendar,
      style: PrismButtonStyle.secondary,
      onPressed: onChanged == null ? null : () => _pick(context),
    );
  }
}
