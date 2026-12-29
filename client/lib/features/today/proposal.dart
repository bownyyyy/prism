import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/design_system/components/schedule_proposal.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/today/schedule.dart';
import 'package:prism_client/features/today/schedule_editor.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

// Keep the actual IDs returned at adoption across chat navigation. Older
// proposals do not identify newly created actions, so never guess by title.
class _Adoption {
  List<ObjectTarget> created = const [];
  List<Edit> moved = const [];
  bool withdrawn = false;
  bool get applied => created.isNotEmpty || moved.isNotEmpty;
}

final _adoptions = Provider.family<_Adoption, (String, int?)>((ref, source) {
  ref.watch(libraryProvider);
  return _Adoption();
});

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
  bool _saving = false;
  late _Adoption _adoption = widget.source == null
      ? _Adoption()
      : ref.read(_adoptions((widget.source!.id, widget.source!.v)));
  bool get _adopted => _adoption.applied;

  @override
  void didUpdateWidget(Proposal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source == null && oldWidget.slots != widget.slots) {
      _slots = [...widget.slots];
      _adoption = _Adoption();
    }
  }

  Future<void> _commit() async {
    if (_saving || widget.adopted || _adopted) return;
    setState(() => _saving = true);
    try {
      final library = ref.read(libraryProvider);
      final adoption = _adoption;
      final source = widget.source;
      final before = <String, ActionObject>{};
      for (final slot in _slots) {
        if (slot.id == null) continue;
        final item = await library.request(GetObject(slot.id!));
        if (item is! ActionObject || item.v != slot.v) throw const StaleRevision();
        before[item.id] = item;
      }
      final result = await library.request(AdoptSchedule(_slots, proposal: source));
      adoption.created = [
        for (final item in result)
          if (!before.containsKey(item.id)) (id: item.id, type: 'action', expected: item.v),
      ];
      adoption.moved = [
        for (final item in result)
          if (before[item.id] case final prior?)
            Edit(
              'action',
              {
                for (final key in ['title', 'start', 'end', 'fixed', 'zone']) key: prior.data[key],
              },
              id: item.id,
              expected: item.v,
            ),
      ];
      if (mounted && _adopted && context.handset) await HapticFeedback.lightImpact();
    } catch (_) {
      if (mounted) notice(context, '排期发生变化或时间重叠，请调整后再采纳。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _undo() async {
    if (_saving) return;
    setState(() => _saving = true);
    final library = ref.read(libraryProvider);
    try {
      // Only newly created slots can be deleted. Trial scheduling also
      // changes existing actions, whose original times must be restored.
      final deleted = _adoption.created.isEmpty
          ? null
          : await library.request(SoftDeleteObjects(_adoption.created));
      try {
        if (_adoption.moved.isNotEmpty) await library.request(SaveEdits(_adoption.moved));
      } catch (_) {
        if (deleted != null) {
          final restored = await library.request(RestoreDeletedObjects(deleted.undo));
          _adoption.created = [for (final o in restored) (id: o.id, type: o.type, expected: o.v)];
        }
        rethrow;
      }
      _adoption.withdrawn = true;
      if (!mounted) return;
      if (widget.source == null) {
        ref.read(trialProvider.notifier).state = null;
      }
      notice(context, '已撤回排期');
    } catch (e) {
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit() async {
    final index = _slots.length == 1
        ? 0
        : await showPrismModalSheet<int>(
            context,
            Builder(
              builder: (c) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 7,
                children: [
                  Text('选择要修改的安排', style: PrismTypography.section),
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
    final edited = await showPrismModalSheet<PlanSlot>(
      context,
      ScheduleEditor(slot: _slots[index]),
    );
    if (edited != null && mounted) setState(() => _slots[index] = edited);
  }

  @override
  Widget build(BuildContext context) {
    if (_adoption.withdrawn) return label('已撤回排期', color: context.prism.ink3);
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
          onUndo: _adopted ? _undo : null,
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
