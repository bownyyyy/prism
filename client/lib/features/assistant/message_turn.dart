import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/tool_run_summary.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/assistant/labels.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/features/today/proposal.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/features/assistant/note_proposal.dart';

class MessageTurn extends ConsumerWidget {
  const MessageTurn(
    this.message, {
    super.key,
    this.activity = const [],
    this.plans = const [],
    this.compact = false,
    this.selected,
    this.onSelect,
    this.highlight,
    this.canAsk = true,
  });
  final MessageObject message;
  final List<Activity> activity;
  final List<PlanPreview> plans;
  final bool compact, canAsk;
  final bool? selected;
  final VoidCallback? onSelect;
  final Pattern? highlight;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final mobile = context.handset || compact;
    final me = message.role == 'user';
    final time = wall(message.created);
    final work = message.workId;
    final records = work == null
        ? <Activity>[]
        : activity
              .where((a) => a.workId == work && (message.runId == null || a.runId == message.runId))
              .toList()
              .reversed
              .toList();
    final events = records
        .where((a) => a.operation != null && !a.operation!.startsWith('codex.'))
        .toList();
    final attention =
        events.where((a) => a.failed).firstOrNull ?? events.where((a) => a.pending).firstOrNull;
    final finish = records.where((e) => e.operation == 'codex.finish').firstOrNull;
    final elapsed = finish?.toJson()['elapsedMs'] ?? finish?.toJson().mapAt('usage')?['elapsedMs'];
    final refs = {for (final r in message.evidence) r.id: r};
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: mobile ? 6 : 9,
      children: [
        if (!me && !mobile)
          Row(
            spacing: 8,
            children: [
              label('Prism', strong: true),
              if (time != null)
                label(PrismClock.hhmm(time), color: t.ink3, size: PrismSize.caption),
            ],
          ),
        if (!me && events.isNotEmpty)
          ToolRunSummary(
            summary: attention == null
                ? events.take(3).map((a) => operationLabel(a.operation)).join(' · ')
                : '${operationLabel(attention.operation)} · ${resultLabel(attention.result, reason: attention.reason)}',
            elapsed: elapsed is num ? '${(elapsed / 1000).toStringAsFixed(1)}s' : null,
            steps: [
              for (final a in events)
                PrismToolStep(
                  name: operationLabel(a.operation),
                  failure: toolFailureLabel(a.result, reason: a.reason),
                  pending: a.pending ? resultLabel(a.result) : null,
                  source: a.toJson().string('source') ?? a.type ?? '个人资料库',
                  permission: a.toJson().string('permission') ?? (a.after != null ? '写入' : '读取'),
                  onOpen: !a.failed && !a.pending && a.type == 'record' && a.targetId != null
                      ? () => context.go(notePath(a.targetId!))
                      : null,
                ),
            ],
          ),
        if (message.text.isNotEmpty)
          PrismMarkdown(
            text: message.text,
            mode: PrismMarkdownMode.chat,
            highlight: highlight,
            selectable: !context.handset,
          ),
        if (hasAttachments(message)) Attachments(message, compact: true),
        if (refs.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [for (final citation in refs.values) _Citation(citation)],
          ),
        if (!me && work != null)
          for (final plan in plans)
            if (plan.artifact.workId == work && plan.artifact.slots.isNotEmpty)
              Proposal(
                key: ValueKey('${plan.artifact.id}:${plan.artifact.v}'),
                slots: plan.artifact.slots,
                source: plan.artifact.ref,
                adopted: plan.adopted,
                adoption: plan.artifact.adoption,
                canUndo: plan.canUndo,
              ),
      ],
    );
    final turn = me
        ? Align(
            alignment: Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: compact
                  ? 1
                  : mobile
                  ? .86
                  : .82,
              child: Align(
                alignment: Alignment.centerRight,
                child: Container(
                  padding: mobile
                      ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
                      : const EdgeInsets.symmetric(horizontal: 14, vertical: 9.5),
                  decoration: BoxDecoration(
                    color: t.subtle,
                    border: Border.fromBorderSide(context.edge),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(14),
                      topRight: Radius.circular(14),
                      bottomLeft: Radius.circular(14),
                      bottomRight: Radius.circular(4),
                    ),
                  ),
                  child: content,
                ),
              ),
            ),
          )
        : content;
    if (selected != null) {
      return Semantics(
        checked: selected,
        child: HoverTile(
          active: selected!,
          onTap: onSelect,
          touch: true,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: context.surface(radius: 6, fill: selected! ? t.accent : t.pane),
                child: selected! ? PrismIcon(PrismIcons.check, color: t.onPrimary, size: 14) : null,
              ),
              Expanded(child: IgnorePointer(child: turn)),
            ],
          ),
        ),
      );
    }
    final actions = [
      if (message.text.isNotEmpty)
        PrismActionItem(
          label: '复制',
          icon: PrismIcons.copy,
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: message.text));
            if (context.mounted) notice(context, '已复制');
          },
        ),
      PrismActionItem(
        label: '存为笔记',
        icon: PrismIcons.notes,
        onTap: () => curateMessages(context, [message]),
      ),
      if (canAsk)
        PrismActionItem(
          label: '请 AI 提炼为笔记',
          icon: PrismIcons.sparkles,
          onTap: () => requestNoteProposal(context, ref, [message]),
        ),
      if (onSelect != null)
        PrismActionItem(label: '多选整理', icon: PrismIcons.selectAll, onTap: onSelect!),
    ];
    void menu([Offset? at]) =>
        unawaited(showPrismActionSheet(context, actions: actions, anchor: at));
    final more = Builder(
      builder: (button) => PrismIconButton(
        icon: PrismIcons.more,
        size: PrismIcon.small,
        label: '消息操作',
        onPressed: () => showPrismActionSheet(button, actions: actions),
      ),
    );
    final interactive = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPressStart: (details) => menu(details.globalPosition),
      onSecondaryTapDown: (details) => menu(details.globalPosition),
      child: context.handset
          ? !me && message.waitForm != null
                ? Row(
                    children: [
                      Expanded(child: turn),
                      more,
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      turn,
                      if (!me) Align(alignment: Alignment.centerLeft, child: more),
                    ],
                  )
          : _HoverActions(
              turn: turn,
              alignment: me ? Alignment.centerRight : Alignment.centerLeft,
              buttons: [
                for (final item in actions.where(
                  (a) => a.icon == PrismIcons.copy || a.icon == PrismIcons.notes,
                ))
                  PrismIconButton(
                    icon: item.icon!,
                    label: item.label,
                    onPressed: item.onTap,
                    size: PrismIcon.small,
                  ),
                more,
              ],
            ),
    );
    // Put text selection outside the menu recognizer. A nested selection
    // region otherwise consumes right-clicks on the Markdown itself.
    return context.handset ? interactive : SelectionArea(child: interactive);
  }
}

/// Reserve a fixed footer so hovering never moves a message or the scroll anchor.
class _HoverActions extends StatefulWidget {
  const _HoverActions({required this.turn, required this.alignment, required this.buttons});
  final Widget turn;
  final Alignment alignment;
  final List<Widget> buttons;

  @override
  State<_HoverActions> createState() => _HoverActionsState();
}

class _HoverActionsState extends State<_HoverActions> {
  bool _hover = false, _focus = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: Focus(
      canRequestFocus: false,
      onFocusChange: (v) => setState(() => _focus = v),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.turn,
          Align(
            alignment: widget.alignment,
            child: IgnorePointer(
              ignoring: !_hover && !_focus,
              child: AnimatedOpacity(
                opacity: _hover || _focus ? 1 : 0,
                duration: PrismMotion.duration(context, PrismMotion.hover),
                child: Row(mainAxisSize: MainAxisSize.min, children: widget.buttons),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Citation extends ConsumerWidget {
  const _Citation(this.citation);
  final SourceRef citation;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watch(projectedObjectProvider(citation.id)).valueOrNull;
    if (item == null || !citation.matches(item)) return const SizedBox.shrink();
    if (item.type == 'attachment') return Attachments(item, compact: true);
    final workspace =
        const {'collection', 'view', 'topic'}.contains(item.type) ||
        item.type == 'artifact' && item.data['kind'] == 'view';
    if (item.type != 'record' && !workspace) return const SizedBox.shrink();
    final path = itemPath(item);
    if (path == null) return const SizedBox.shrink();
    final t = context.prism;
    final title = item.data['title'];
    final text = title is String && title.isNotEmpty
        ? title
        : workspace
        ? objectLabel(item.type)
        : item.text.split('\n').first;
    return HoverTile(
      key: ValueKey('citation-${item.id}'),
      touch: true,
      fill: t.subtle,
      stroke: t.line,
      radius: 7,
      onTap: () => context.go(path),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          Container(width: 2, height: 13, color: t.sigQuote),
          Flexible(
            child: label(text, size: PrismSize.caption, color: t.ink2),
          ),
        ],
      ),
    );
  }
}
