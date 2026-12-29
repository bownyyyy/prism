import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/schedule_proposal.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/today/schedule.dart';
import 'package:prism_client/features/today/schedule_editor.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class Proposal extends ConsumerStatefulWidget {
  const Proposal({super.key, required this.slots, this.source, this.adopted = false});
  final List<PlanSlot> slots;
  final SourceRef? source;
  final bool adopted;
  @override
  ConsumerState<Proposal> createState() => _ProposalState();
}

class _ProposalState extends ConsumerState<Proposal> {
  late List<PlanSlot> _slots = [...widget.slots];
  bool _adopted = false, _saving = false;

  @override
  void didUpdateWidget(Proposal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source == null && oldWidget.slots != widget.slots) {
      _slots = [...widget.slots];
      _adopted = false;
    }
  }

  Future<void> _commit() async {
    if (_saving || widget.adopted || _adopted) return;
    setState(() => _saving = true);
    try {
      final result = await ref
          .read(libraryProvider)
          .request(AdoptSchedule(_slots, proposal: widget.source));
      if (!mounted) return;
      setState(() => _adopted = result.length == _slots.length);
      if (_adopted && context.handset) await HapticFeedback.lightImpact();
    } catch (_) {
      if (mounted) notice(context, '排期发生变化或时间重叠，请调整后再采纳。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit() async {
    final index = _slots.length == 1
        ? 0
        : await sheetDialog<int>(
            context,
            Builder(
              builder: (c) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 7,
                children: [
                  Text('选择要修改的安排', style: PrismTypography.serif(17)),
                  for (final (i, slot) in _slots.indexed)
                    HoverTile(
                      onTap: () => Navigator.pop(c, i),
                      padding: const EdgeInsets.all(8),
                      child: label(
                        '${PrismClock.hhmm(slot.start.toLocal())}  ${slot.title}',
                        lines: null,
                      ),
                    ),
                ],
              ),
            ),
          );
    if (index == null || !mounted) return;
    final edited = await sheetDialog<PlanSlot>(context, ScheduleEditor(slot: _slots[index]));
    if (edited != null && mounted) setState(() => _slots[index] = edited);
  }

  @override
  Widget build(BuildContext context) {
    final sorted = [..._slots]..sort((a, b) => a.start.compareTo(b.start));
    if (sorted.isEmpty) return const SizedBox.shrink();
    final start = sorted.first.start.toLocal(), end = sorted.last.end.toLocal();
    final entries = <PrismScheduleDay>[];
    PrismScheduleDay day(DateTime d, PlanSlot? slot) => PrismScheduleDay(
      weekday(d),
      '${d.day}',
      entry: slot == null
          ? null
          : PrismScheduleEntry(
              title: slot.title,
              time: PrismClock.hhmm(d),
              period: PrismClock.periodAt(d),
            ),
    );
    if (start.weekday <= 5 &&
        end.weekday <= 5 &&
        end.difference(start).inDays < 5 &&
        end.weekday > start.weekday &&
        sorted.map((s) => isoDate(s.start.toLocal())).toSet().length == sorted.length) {
      for (var i = 1; i <= 5; i++) {
        final date = DateTime(start.year, start.month, start.day - start.weekday + i);
        final slot = sorted.where((s) => DateUtils.isSameDay(date, s.start.toLocal())).firstOrNull;
        entries.add(day(slot?.start.toLocal() ?? date, slot));
      }
    } else {
      for (final slot in sorted) {
        entries.add(day(slot.start.toLocal(), slot));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScheduleProposalCard(
          days: entries,
          compact: context.handset,
          guidance: context.handset ? null : '可先微调时间，确认前不会改动你的日程',
          rangeLabel: DateUtils.isSameDay(start, end)
              ? longDate(start)
              : '${shortDate(start)} – ${shortDate(end)}',
          adopted: widget.adopted || _adopted,
          submitting: _saving,
          onEdit: _edit,
          onAdopt: _commit,
        ),
        if (widget.source == null)
          Align(
            alignment: Alignment.centerRight,
            child: PrismButton(
              label: _adopted ? '收起' : '取消试排',
              style: PrismButtonStyle.quiet,
              onPressed: _saving ? null : () => ref.read(trialProvider.notifier).state = null,
            ),
          ),
      ],
    );
  }
}
