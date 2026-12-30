import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/assistant/labels.dart';
import 'package:prism_client/features/assistant/reply.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class TaskDetail extends ConsumerStatefulWidget {
  const TaskDetail({super.key, required this.id, required this.back, required this.focusReply});
  final String id;
  final bool back, focusReply;
  @override
  ConsumerState<TaskDetail> createState() => _TaskDetailState();
}

class _TaskDetailState extends ConsumerState<TaskDetail> {
  WorkObject? _seen;
  bool _changed = false, _busy = false, _details = false;
  Future<void> _control(WorkObject w, WorkAction action) async {
    if (_busy) return;
    if (action == WorkAction.amend) {
      await showPrismModalSheet<void>(context, WorkEditor(w, action: action, focus: true));
      return;
    }
    if (action == WorkAction.cancel &&
        (!await confirmChoice(context, '取消这项任务？', '停止后续工作，已经保存的成果会保留。', '取消任务') || !mounted)) {
      return;
    }
    if (_busy || !mounted || ref.read(taskProvider(w.id)).valueOrNull?.work.v != w.v) return;
    setState(() => _busy = true);
    await attempt(context, () => ref.read(libraryProvider).request(ControlWork(w.id, w.v, action)));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(taskProvider(widget.id));
    final data = state.valueOrNull;
    if (data == null) {
      return state.isLoading
          ? const SizedBox.shrink()
          : NoticeView(
              state.hasError ? failureText(state.error!) : '任务已不可用',
              action: PrismButton(
                label: '返回任务列表',
                onPressed: () => context.go('/assistant?tab=tasks'),
              ),
            );
    }
    final t = context.prism, w = data.work, now = ref.read(clockProvider).now;
    final tier = w.tierAt(now);
    final waiting = tier == WorkTier.condition;
    final ask = tier == WorkTier.ask;
    if (_seen != null && _seen!.asksQuestion && (_seen!.v != w.v || !w.asksQuestion)) {
      _changed = true;
    }
    _seen = w;
    final actions = w.actionsAt(now);
    final mobile = context.handset;
    final busy = _busy || data.pending;
    final verified =
        w.status == 'completed' &&
        data.deliveries.isNotEmpty &&
        data.deliveries.every((d) => d.verified);
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 5,
          children: [
            workPill(w, tier, detail: true, verified: verified),
            if (!waiting && w.expiresAt != null)
              label(
                '截止 ${dateTimeText(w.data.string('expiresAt'))}',
                color: t.ink2,
                size: PrismSize.caption,
                lines: null,
              )
            else if (!ask && !waiting)
              label(dateTimeText(w.updated), color: t.ink3, size: PrismSize.caption, lines: null),
          ],
        ),
        Text(workTitle(w), style: PrismTypography.heading),
      ],
    );
    final controls = Wrap(
      spacing: 6,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (data.pending) label('待同步', color: t.ink2, size: PrismSize.caption),
        for (final pair in const [
          (WorkAction.pause, '暂停'),
          (WorkAction.resume, '恢复'),
          (WorkAction.cancel, '取消'),
          (WorkAction.amend, '补充说明'),
        ])
          if (actions.contains(pair.$1) && !(waiting && pair.$1 == WorkAction.amend))
            PrismButton(
              key: ValueKey('work-${pair.$1.name}'),
              label: pair.$2,
              style: PrismButtonStyle.secondary,
              onPressed: busy ? null : () => _control(w, pair.$1),
            ),
      ],
    );
    final request = data.request;
    final body = [
      if (widget.back)
        Align(
          alignment: Alignment.centerLeft,
          child: PrismButton(
            label: '任务列表',
            leading: PrismIcons.arrowLeft,
            style: PrismButtonStyle.ghost,
            onPressed: () => context.go('/assistant?tab=tasks'),
          ),
        ),
      LayoutBuilder(
        builder: (context, b) => b.maxWidth < 515 * context.scale
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 7,
                children: [heading, controls],
              )
            : Row(
                spacing: 10,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: heading),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: b.maxWidth * .43),
                    child: controls,
                  ),
                ],
              ),
      ),
      if (_changed || data.older.isNotEmpty) OlderReplies(data, updated: _changed),
      if (waiting)
        CardFrame(
          key: const ValueKey('condition-card'),
          subtle: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              label('等待条件', strong: true, size: PrismSize.caption, color: t.sigWait),
              Text(
                conditionText(w),
                style: PrismTypography.serif(PrismSize.section.sp, height: 1.55),
              ),
              if (w.eventId != null) _EventTarget(w.eventId!),
              if (w.expiresAt != null)
                label('截止 ${dateTimeText(w.data.string('expiresAt'))}', lines: null, color: t.ink2),
            ],
          ),
        )
      else if (ask && actions.contains(WorkAction.reply) && !busy)
        WorkEditor(w, focus: widget.focusReply && !_changed)
      else if (ask)
        CardFrame(subtle: true, child: label(busy ? '回答或操作待同步' : '当前无法回答', lines: null))
      else if (w.reason?.trim().isNotEmpty == true)
        label(w.reason!, color: t.ink2, size: PrismSize.secondary, lines: null),
      if (!waiting) ...[
        for (final d in data.deliveries) _Deliverable(d),
        _Requirements(data, request),
        if (data.sources.isNotEmpty && w.status != 'completed')
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 7,
            children: [
              label(
                '引用来源（${data.sources.length} 篇）',
                size: PrismSize.caption,
                strong: true,
                color: t.ink2,
                lines: null,
              ),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [for (final source in data.sources) _SourceChip(source)],
              ),
            ],
          ),
        if (data.events.isNotEmpty || w.receipts.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: PrismButton(
              key: const ValueKey('task-trace'),
              label: '详情',
              trailing: _details ? PrismIcons.chevronDown : PrismIcons.chevronRight,
              style: PrismButtonStyle.ghost,
              onPressed: () => setState(() => _details = !_details),
            ),
          ),
          if (_details) _Trace(data),
        ],
      ],
    ];
    return ListView(
      keyboardDismissBehavior: context.handset ? ScrollViewKeyboardDismissBehavior.onDrag : null,
      primary: false,
      key: const ValueKey('task-detail'),
      padding: mobile
          ? const EdgeInsets.fromLTRB(16, 2, 16, 20)
          : const EdgeInsets.fromLTRB(24, 20, 24, 24),
      children: [
        for (final section in body)
          Padding(
            padding: EdgeInsets.only(bottom: mobile ? 11 : 15),
            child: section,
          ),
      ],
    );
  }
}

class _EventTarget extends ConsumerWidget {
  const _EventTarget(this.id);
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = ref.watch(projectedObjectProvider(id)).valueOrNull;
    if (target == null) return label('资料暂不可用', color: context.prism.ink2);
    return _SourceChip(target);
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip(this.item);
  final PrismObject item;
  @override
  Widget build(BuildContext context) {
    final path = itemPath(item), t = context.prism;
    return HoverTile(
      touch: true,
      stroke: t.line2,
      fill: t.pane,
      radius: 8,
      onTap: path == null ? null : () => context.go(path),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          SizedBox(width: 2, height: 13, child: ColoredBox(color: t.sigQuote)),
          Flexible(
            child: label(objectTitle(item), lines: 2, size: PrismSize.caption, medium: true),
          ),
          if (path != null) PrismIcon(PrismIcons.chevronRight, color: t.ink2, size: 12),
        ],
      ),
    );
  }
}

class _Requirements extends StatelessWidget {
  const _Requirements(this.data, this.request);
  final TaskDetails data;
  final PrismObject? request;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final w = data.work;
    final goal = w.delivery ?? request?.data.mapAt('delivery');
    const names = {
      'document': '可编辑文档',
      'plan': '日程建议',
      'compare': '对比',
      'timeline': '时间线',
      'view': '视图',
      'wiki': 'Wiki',
      'collection': '集合',
      'skill': '技能',
      'tool': '工具',
      'plugin': '插件',
      'reply': '简短回复',
    };
    final kinds = [
      for (final value in goal?.list<String>('kinds') ?? const <String>[]) names[value] ?? '成果',
      if (goal?['reply'] == true) '简短回复',
    ];
    final missing = w.data.list<String>('missing');
    final sections = [
      (
        '原始要求',
        [
          request == null
              ? '原始交代暂不可用'
              : request!.text.isEmpty
              ? objectTitle(request!)
              : request!.text,
          for (final o in data.updates) '${o.data['mode'] == 'reply' ? '回答' : '补充'} · ${o.text}',
        ].join('\n'),
      ),
      if (w.status == 'completed' && data.sources.isNotEmpty)
        ('引用依据（${data.sources.length} 篇）', '')
      else if (kinds.isNotEmpty || missing.isNotEmpty)
        (
          '完成条件',
          [
            if (kinds.isNotEmpty) '交付 · ${kinds.join('、')}',
            if (missing.isNotEmpty) '尚缺 · ${missing.map((v) => names[v] ?? '成果').join('、')}',
          ].join('\n'),
        ),
    ];
    Widget panel((String, String) p) => CardFrame(
      subtle: true,
      radius: 10,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 5,
        children: [
          label(p.$1, strong: true, size: PrismSize.badge, color: t.ink2),
          if (p.$2.isNotEmpty)
            SelectableText(p.$2, style: PrismTypography.ui(PrismSize.secondary.sp, height: 1.62))
          else
            for (final o in data.sources)
              HoverTile(
                touch: true,
                onTap: itemPath(o) == null ? null : () => context.go(itemPath(o)!),
                child: label(objectTitle(o), lines: null, size: PrismSize.secondary),
              ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, b) => b.maxWidth < 465 * context.scale || sections.length == 1
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: sections.map(panel).toList(),
            )
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [for (final p in sections) Expanded(child: panel(p))],
              ),
            ),
    );
  }
}

class _Deliverable extends StatelessWidget {
  const _Deliverable(this.delivery);
  final Delivery delivery;
  @override
  Widget build(BuildContext context) {
    final d = delivery, t = context.prism, o = d.item;
    final path = o == null ? null : itemPath(o);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(o == null ? '成果暂不可用' : objectTitle(o), style: PrismTypography.cardTitle),
            PrismStatusPill(
              status: d.verified ? PrismStatus.verified : PrismStatus.neutral,
              label: d.verified
                  ? '已核对'
                  : o != null && o.v != d.version
                  ? '版本已变化'
                  : '待核对',
              icon: d.verified ? PrismIcons.check : null,
            ),
          ],
        ),
        if (o != null && o.text.isNotEmpty) label(o.text, lines: 2, color: t.ink2),
      ],
    );
    final button = PrismButton(
      label: d.verified ? '打开阅读' : '查看当前版本',
      trailing: PrismIcons.chevronRight,
      style: d.verified ? PrismButtonStyle.primary : PrismButtonStyle.secondary,
      onPressed: path == null ? null : () => context.go(path),
    );
    return CardFrame(
      stroke: t.line2,
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      child: LayoutBuilder(
        builder: (context, b) => b.maxWidth < 440 * context.scale
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [content, if (path != null) button],
              )
            : Row(
                spacing: 12,
                children: [
                  Expanded(child: content),
                  if (path != null) button,
                ],
              ),
      ),
    );
  }
}

class _Trace extends StatelessWidget {
  const _Trace(this.data);
  final TaskDetails data;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final events = data.events.where((e) => e.type != 'work').toList();
    final usage = events.where((e) => e.usage != null).firstOrNull?.usage;
    final receipts = data.work.receipts;
    if (events.isEmpty && receipts.isEmpty) {
      return Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [label('暂无执行记录', color: t.ink2, size: PrismSize.caption)],
      );
    }
    return CardFrame(
      subtle: true,
      radius: 11,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 7,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              label(
                '执行记录 · ${events.length} 步操作 · ${receipts.length} 份回执',
                medium: true,
                lines: null,
              ),
              if (data.events.isNotEmpty)
                PrismButton(
                  label: '查看活动',
                  trailing: PrismIcons.chevronRight,
                  style: PrismButtonStyle.ghost,
                  onPressed: () => context.go(
                    Uri(
                      path: '/assistant',
                      queryParameters: {'tab': 'ledger', 'scope': data.work.id},
                    ).toString(),
                  ),
                ),
            ],
          ),
          for (final (i, event) in events.reversed.take(6).indexed)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 2,
              children: [
                label(
                  '${i + 1}. ${operationLabel(event.operation)}${event.type == null ? '' : ' · ${objectLabel(event.type)}'}',
                  color: t.ink2,
                  lines: null,
                ),
                label(
                  event.after != null && receipts.contains(event.operationId)
                      ? '回执 · ${event.operationId} · v${event.after}'
                      : resultLabel(event.result, reason: event.reason),
                  color: t.ink2,
                  lines: 2,
                ),
              ],
            ),
          if (usage != null) ...[
            Divider(height: 1, color: t.line, thickness: context.hairline),
            UsageLine(usage),
          ],
        ],
      ),
    );
  }
}
