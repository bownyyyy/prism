import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/design_system/components/prism_buttons.dart';
import 'package:prism_client/design_system/components/prism_chips.dart';
import 'package:prism_client/design_system/prism_icons.dart';
import 'package:prism_client/design_system/prism_motion.dart';
import 'package:prism_client/design_system/prism_tokens.dart';
import 'package:prism_client/design_system/prism_typography.dart';

@immutable
class PrismScheduleEntry {
  const PrismScheduleEntry({
    required this.time,
    required this.title,
    required this.period,
    this.detail,
    this.duration,
    this.adjustsExisting = false,
    this.fixed = false,
  });
  final String time;
  final String title;
  final DaylightPeriod period;
  final String? detail;
  final String? duration;
  final bool adjustsExisting;
  final bool fixed;
}

@immutable
class PrismScheduleDay {
  const PrismScheduleDay(this.weekday, this.date, {this.entry});
  final String weekday;
  final String date;
  final PrismScheduleEntry? entry;
}

LinearGradient _glow(Color daylight, double strength, Color surface) => LinearGradient(
  begin: const Alignment(-1, -.36),
  end: const Alignment(1, .36),
  colors: [
    Color.alphaBlend(daylight.withValues(alpha: .08 * strength), surface),
    surface,
  ],
  stops: const [0, .65],
);

/// Ordinary timeline entry, independent of how the entry was created.
class PrismScheduleCard extends StatelessWidget {
  const PrismScheduleCard({
    super.key,
    required this.entry,
    this.completed = false,
    this.onCompleted,
  });
  final PrismScheduleEntry entry;
  final bool completed;
  final ValueChanged<bool>? onCompleted;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final daylight = t.daylight(entry.period);
    return CustomPaint(
      foregroundPainter: context.topLight(PrismGeometry.card, elevated: true),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9.5, horizontal: 12),
        decoration: BoxDecoration(
          gradient: _glow(daylight, 1, t.elevated),
          border: Border.all(color: t.line, width: context.hairline),
          borderRadius: BorderRadius.circular(PrismGeometry.card),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: daylight),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          entry.time,
                          style: PrismTypography.metric(
                            PrismSize.caption.sp,
                            weight: FontWeight.w400,
                            color: t.ink2,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.title,
                    style: PrismTypography.ui(
                      PrismSize.body.sp,
                      weight: FontWeight.w500,
                      color: t.ink1,
                    ),
                  ),
                  if (entry.detail != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      entry.detail!,
                      style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink3),
                    ),
                  ],
                ],
              ),
            ),
            if (onCompleted != null) ...[
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: PrismPressable(
                  label: '${entry.title}已完成',
                  toggled: completed,
                  onPressed: () => onCompleted!(!completed),
                  radius: PrismGeometry.pill,
                  builder: (context, state) => AnimatedContainer(
                    duration: PrismMotion.duration(context, PrismMotion.hover),
                    curve: PrismMotion.hoverCurve,
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      color: completed ? t.primary : Colors.transparent,
                      shape: BoxShape.circle,
                      border: Border.all(
                        width: 1.5,
                        color: completed
                            ? t.primary
                            : state == PrismInteraction.hovered
                            ? t.ink2
                            : t.line2,
                      ),
                    ),
                    child: completed
                        ? PrismIcon(PrismIcons.check, size: 12, color: t.onPrimary)
                        : null,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// This is a controlled preview. Only [adopted] changes its committed state.
/// [onAdopt] requests a submission and the host waits for a verified receipt
/// before setting [adopted]. An unsuccessful attempt therefore stays dashed.
class ScheduleProposalCard extends StatelessWidget {
  const ScheduleProposalCard({
    super.key,
    required this.days,
    required this.rangeLabel,
    required this.adopted,
    required this.onAdopt,
    required this.onEdit,
    this.submitting = false,
    this.onUndo,
    this.compact = false,
    this.guidance,
  });

  final List<PrismScheduleDay> days;
  final String rangeLabel;
  final bool adopted;
  final bool submitting;
  final bool compact;
  final String? guidance;
  final VoidCallback? onAdopt;
  final VoidCallback? onEdit;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    if (days.isEmpty) return const SizedBox.shrink();
    final tint =
        days
            .map((day) => day.entry)
            .whereType<PrismScheduleEntry>()
            .where((entry) => !entry.fixed)
            .firstOrNull
            ?.period ??
        DaylightPeriod.gold;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: adopted ? 1 : 0),
      curve: Curves.easeOut,
      duration: PrismMotion.duration(context, PrismMotion.adopt),
      builder: (context, amount, child) {
        final width = 1.5 + (context.hairline - 1.5) * amount;
        final radius = 12 - 2 * amount;
        return Transform.scale(
          scale: 1 - .012 * math.sin(math.pi * amount),
          child: CustomPaint(
            foregroundPainter: PrismProposalBorder(
              color: Color.lerp(t.line2, t.line, amount)!,
              width: width,
              radius: radius,
              progress: amount,
            ),
            child: CustomPaint(
              foregroundPainter: adopted
                  ? context.topLight(radius, elevated: true, inset: width)
                  : null,
              child: Container(
                padding: compact
                    ? const EdgeInsets.symmetric(vertical: 9, horizontal: 11)
                    : const EdgeInsets.symmetric(vertical: 13, horizontal: 15),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  gradient: _glow(
                    t.daylight(tint),
                    amount,
                    Color.lerp(t.pane, t.elevated, amount)!,
                  ),
                ),
                child: child,
              ),
            ),
          ),
        );
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 7,
            runSpacing: 4,
            children: [
              if (adopted)
                const PrismStatusPill(status: PrismStatus.verified, label: '已加入日程')
              else
                Text('日程草案', style: PrismTypography.section.copyWith(color: t.ink1)),
              Text(
                rangeLabel,
                style: PrismTypography.metric(
                  PrismSize.caption.sp,
                  weight: FontWeight.w400,
                  color: t.ink3,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          LayoutBuilder(
            builder: (context, box) {
              final fontSize = MediaQuery.textScalerOf(context).scale(PrismSize.badge.sp);
              final cell = (box.maxWidth - (days.length - 1) * 5) / days.length;
              // Keep ranges legible by stacking detailed slots in narrow cells.
              final detailed = days.any((day) => day.entry?.duration != null);
              if (!compact && cell >= (detailed ? 17 : 5) * fontSize + 12) {
                return Table(
                  defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
                  columnWidths: {
                    for (var i = 1; i < days.length; i++) 2 * i - 1: const FixedColumnWidth(5),
                  },
                  children: [
                    TableRow(
                      children: [
                        for (var i = 0; i < days.length; i++) ...[
                          if (i > 0) const SizedBox.shrink(),
                          _DayTile(day: days[i], adopted: adopted, tight: cell < 5 * fontSize + 23),
                        ],
                      ],
                    ),
                  ],
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  for (final day in days)
                    if (day.entry != null) _DayTile(day: day, adopted: adopted, compact: true),
                ],
              );
            },
          ),
          if (!adopted || onUndo != null) ...[
            const SizedBox(height: 9),
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(width: context.hairline, color: t.line),
                ),
              ),
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                alignment: guidance != null && !adopted
                    ? WrapAlignment.spaceBetween
                    : WrapAlignment.end,
                spacing: 7,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (guidance != null && !adopted)
                    Text(guidance!, style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink2)),
                  if (!adopted) ...[
                    Wrap(
                      spacing: 7,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        PrismButton(
                          label: '修改',
                          style: PrismButtonStyle.ghost,
                          onPressed: submitting ? null : onEdit,
                        ),
                        PrismButton(
                          label: submitting ? '正在提交…' : '采纳排期',
                          onPressed: submitting ? null : onAdopt,
                        ),
                      ],
                    ),
                  ] else
                    PrismButton(
                      label: '撤回',
                      style: PrismButtonStyle.ghost,
                      leading: PrismIcons.undo,
                      onPressed: submitting ? null : onUndo,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DayTile extends StatelessWidget {
  const _DayTile({
    required this.day,
    required this.adopted,
    this.compact = false,
    this.tight = false,
  });
  final PrismScheduleDay day;
  final bool adopted;
  final bool compact;
  final bool tight;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final entry = day.entry;
    final scale = MediaQuery.textScalerOf(context);
    if (compact && entry != null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(color: t.subtle, borderRadius: BorderRadius.circular(7)),
        child: entry.duration != null
            ? _SlotDetails(entry, weekday: day.weekday)
            : Text(
                '周${day.weekday} ${entry.time} · ${entry.title}',
                style: PrismTypography.metric(PrismSize.caption.sp, color: t.ink1),
              ),
      );
    }
    final fixed = entry?.fixed ?? false;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: tight ? 4 : 6, vertical: 6),
      constraints: BoxConstraints(
        minHeight: math.max(66, scale.scale(PrismSize.badge.sp) * 5.5 + 10),
      ),
      decoration: BoxDecoration(color: t.subtle, borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(day.weekday, style: PrismTypography.ui(PrismSize.badge.sp, color: t.ink3)),
              Text(
                day.date,
                style: PrismTypography.metric(
                  PrismSize.badge.sp,
                  weight: FontWeight.w600,
                  color: t.ink1,
                ),
              ),
            ],
          ),
          if (entry != null) ...[
            const SizedBox(height: 4),
            CustomPaint(
              foregroundPainter: PrismProposalBorder(
                color: fixed ? t.line : t.line2,
                width: context.hairline,
                radius: 6,
                progress: fixed || adopted ? 1 : 0,
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: fixed ? t.daylight(entry.period).withValues(alpha: .08) : t.pane,
                  borderRadius: BorderRadius.circular(6),
                ),
                padding: EdgeInsets.symmetric(horizontal: tight ? 2 : 5, vertical: 4),
                child: entry.duration != null
                    ? _SlotDetails(entry)
                    : Text(
                        '${entry.time}\n${entry.title}',
                        style: PrismTypography.metric(
                          PrismSize.badge.sp,
                          color: t.ink1,
                          height: 1.3,
                        ),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SlotDetails extends StatelessWidget {
  const _SlotDetails(this.entry, {this.weekday});
  final PrismScheduleEntry entry;
  final String? weekday;

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final range = Text(
      '${entry.time} · ${entry.duration}',
      style: PrismTypography.metric(PrismSize.caption.sp, color: t.ink2),
    );
    final title = Wrap(
      spacing: 7,
      runSpacing: 3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (weekday != null)
          Text('周$weekday', style: PrismTypography.ui(PrismSize.caption.sp, color: t.ink3)),
        Text(
          entry.title,
          style: PrismTypography.ui(PrismSize.label.sp, weight: FontWeight.w500, color: t.ink1),
        ),
        if (entry.adjustsExisting)
          const PrismStatusPill(status: PrismStatus.neutral, label: '调整已有日程'),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (weekday != null && box.maxWidth >= MediaQuery.textScalerOf(context).scale(420)) {
          return Wrap(
            spacing: 14,
            runSpacing: 3,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [range, title],
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 3,
          children: [range, title],
        );
      },
    );
  }
}

class PrismProposalBorder extends CustomPainter {
  const PrismProposalBorder({
    required this.color,
    required this.width,
    required this.radius,
    required this.progress,
  });
  final Color color;
  final double width;
  final double radius;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(width / 2),
      Radius.circular(radius - width / 2),
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    if (progress >= 1) {
      canvas.drawRRect(rect, paint);
      return;
    }
    final path = Path()..addRRect(rect);
    final metric = path.computeMetrics().first;
    // Use an integral number of periods so no corner has a doubled seam.
    final count = math.max(1, (metric.length / (width * 5)).round());
    final period = metric.length / count;
    final dash = period * (.58 + .42 * progress);
    final dashes = Path();
    for (var i = 0; i < count; i++) {
      dashes.addPath(metric.extractPath(i * period, i * period + dash), Offset.zero);
    }
    canvas.drawPath(dashes, paint);
  }

  @override
  bool shouldRepaint(PrismProposalBorder oldDelegate) =>
      width != oldDelegate.width ||
      radius != oldDelegate.radius ||
      color != oldDelegate.color ||
      progress != oldDelegate.progress;
}
