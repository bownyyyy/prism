import 'package:flutter/material.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/shell/ui.dart';

class DateTile extends StatelessWidget {
  const DateTile(
    this.title,
    this.value, {
    super.key,
    this.time = false,
    required this.onChanged,
    this.prefix = '',
  });
  final String title, prefix;
  final DateTime value;
  final bool time;
  final ValueChanged<DateTime>? onChanged;

  Future<void> _pick(BuildContext context) async {
    if (time) {
      final result = await pickPrismTime(context, TimeOfDay.fromDateTime(value));
      if (result != null && context.mounted) {
        onChanged?.call(DateTime(value.year, value.month, value.day, result.hour, result.minute));
      }
    } else {
      final day = await pickPrismDate(context, value);
      if (day != null && context.mounted) {
        onChanged?.call(DateTime(day.year, day.month, day.day, value.hour, value.minute));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return HoverTile(
      touch: true,
      fill: t.subtle,
      stroke: t.line,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      onTap: onChanged == null ? null : () => _pick(context),
      child: Wrap(
        spacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          label(title, color: t.ink2),
          label(
            '$prefix${time ? PrismClock.hhmm(value) : longDate(value)}',
            medium: true,
            lines: null,
          ),
        ],
      ),
    );
  }
}
