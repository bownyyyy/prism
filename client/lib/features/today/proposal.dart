import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/design_system/components/schedule_proposal.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/life.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/today/schedule.dart';
import 'package:prism_client/features/today/schedule_editor.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

// The cache bridges the optimistic revision change and retains edited slots.
// On restart or a peer, the adopted artifact supplies the same receipt.
class _Adoption {
  AdoptionReceipt? receipt;
  List<PlanSlot>? slots;
  bool withdrawn = false;
  bool stale = false;
}

final _adoptions = Provider.family<_Adoption, (String, int?)>((ref, source) {
  ref.watch(libraryProvider);
  return _Adoption();
});

class Proposal extends ConsumerStatefulWidget {
  const Proposal({
    super.key,
    required this.slots,
    this.source,
    this.adopted = false,
    this.adoption,
    this.canUndo = true,
  });
  final List<PlanSlot> slots;
  final SourceRef? source;
  final bool adopted;
  final AdoptionReceipt? adoption;
  final bool canUndo;
  @override
  ConsumerState<Proposal> createState() => _ProposalState();
}

class _ProposalState extends ConsumerState<Proposal> {
  late List<PlanSlot> _slots = [...(_adoption.slots ?? widget.slots)];
  bool _saving = false;
  late _Adoption _adoption;

  @override
  void initState() {
    super.initState();
    _bindAdoption();
  }

  SourceRef? get _adoptedRef {
    final source = widget.source;
    if (source == null) return null;
    final version = widget.adopted || source.v == null ? source.v : source.v! + 1;
    return SourceRef(source.id, v: version);
  }

  void _bindAdoption() {
    final source = _adoptedRef;
    _adoption = source == null ? _Adoption() : ref.read(_adoptions((source.id, source.v)));
    if (!widget.adopted) return;
    if (widget.adoption != null) {
      _adoption.receipt = widget.adoption;
    } else if (source != null && _adoption.receipt == null) {
      unawaited(_loadReceipt(source, _adoption));
    }
  }

  Future<void> _loadReceipt(SourceRef source, _Adoption target) async {
    try {
      final plan = await ref.read(libraryProvider).request(GetObject(source.id));
      if (!mounted ||
          target != _adoption ||
          !widget.adopted ||
          target.receipt != null ||
          plan is! ArtifactObject ||
          !source.matches(plan) ||
          plan.adoption == null) {
        return;
      }
      setState(() => target.receipt = plan.adoption);
    } catch (_) {
      // Legacy and unavailable plans have no safe undo targets.
    }
  }

  bool get _adopted => _adoption.receipt != null;

  @override
  void didUpdateWidget(Proposal oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A rejected optimistic v2 and the accepted remote draft v2 share the
    // widget key. Do not retain the rejected batch's slots or undo targets.
    if (widget.source == null && oldWidget.slots != widget.slots ||
        oldWidget.adopted != widget.adopted ||
        oldWidget.source?.id != widget.source?.id ||
        oldWidget.source?.v != widget.source?.v) {
      _bindAdoption();
      _slots = [...(_adoption.slots ?? widget.slots)];
    } else if (widget.adopted && widget.adoption != null) {
      _adoption.receipt = widget.adoption;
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
      adoption.slots = List.unmodifiable(_slots);
      adoption.receipt = AdoptionReceipt([
        for (final item in result) AdoptedAction.capture(item.id, before[item.id]),
      ]);
      if (mounted && _adopted && context.handset) await HapticFeedback.lightImpact();
    } catch (_) {
      if (mounted) notice(context, '排期发生变化或时间重叠，请调整后再采纳。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _undo() async {
    final adoption = _adoption;
    final receipt = adoption.receipt;
    if (_saving || receipt == null || adoption.stale) return;
    setState(() => _saving = true);
    final library = ref.read(libraryProvider);
    try {
      await library.request(UndoSchedule(receipt, proposal: _adoptedRef));
      adoption.withdrawn = true;
      if (!mounted) return;
      if (widget.source == null) {
        ref.read(trialProvider.notifier).state = null;
      }
      notice(context, '已撤回排期');
    } catch (e) {
      if (e is StaleRevision || e is WorkerFailure && e.code == FailureCode.stale) {
        adoption.stale = true;
      }
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit() async {
    final clock = ref.read(clockProvider);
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
                        '${_range(clock, slot, includeDate: true)}  ${slot.title}',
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

  String _range(PrismClock clock, PlanSlot slot, {required bool includeDate}) {
    final start = clock.localize(slot.start), end = clock.localize(slot.end);
    final overnight = !DateUtils.isSameDay(start, end);
    final prefix = includeDate || overnight ? '${shortDate(start)} ' : '';
    final suffix = overnight ? '${shortDate(end)} ' : '';
    return '$prefix${PrismClock.hhmm(start)}–$suffix${PrismClock.hhmm(end)}';
  }

  String _duration(PlanSlot slot) {
    final minutes = slot.end.difference(slot.start).inMinutes;
    if (minutes < 60) return '$minutes分钟';
    final hours = '${minutes ~/ 60}小时';
    return minutes % 60 == 0 ? hours : '$hours${minutes % 60}分钟';
  }

  @override
  Widget build(BuildContext context) {
    if (_adoption.withdrawn) return label('已撤回排期', color: context.prism.ink3);
    final sorted = [..._slots]..sort((a, b) => a.start.compareTo(b.start));
    if (sorted.isEmpty) return const SizedBox.shrink();
    final clock = ref.watch(clockProvider);
    DateTime localStart(PlanSlot slot) => clock.localize(slot.start);
    final start = localStart(sorted.first), end = clock.localize(sorted.last.end);
    final includeDate = !DateUtils.isSameDay(start, end) || !DateUtils.isSameDay(start, clock.now);
    final entries = <PrismScheduleDay>[];
    PrismScheduleDay day(DateTime d, PlanSlot? slot) => PrismScheduleDay(
      weekday(d),
      '${d.day}',
      entry: slot == null
          ? null
          : PrismScheduleEntry(
              title: slot.title,
              time: _range(clock, slot, includeDate: includeDate),
              duration: _duration(slot),
              adjustsExisting: slot.id != null,
              period: PrismClock.periodAt(d),
            ),
    );
    if (start.weekday <= 5 &&
        end.weekday <= 5 &&
        end.difference(start).inDays < 5 &&
        end.weekday > start.weekday &&
        sorted.map((s) => isoDate(localStart(s))).toSet().length == sorted.length) {
      for (var i = 1; i <= 5; i++) {
        final date = DateTime(start.year, start.month, start.day - start.weekday + i);
        final slot = sorted.where((s) => DateUtils.isSameDay(date, localStart(s))).firstOrNull;
        entries.add(day(slot == null ? date : localStart(slot), slot));
      }
    } else {
      for (final slot in sorted) {
        entries.add(day(localStart(slot), slot));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScheduleProposalCard(
          days: entries,
          compact: context.handset,
          onUndo: _adopted && !_adoption.stale && (!widget.adopted || widget.canUndo)
              ? _undo
              : null,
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
