import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/core/constants.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/tool_run_summary.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/features/shared/media.dart';
import 'package:prism_client/features/today/composer.dart';
import 'package:prism_client/features/today/proposal.dart';
import 'package:prism_client/features/today/schedule.dart';
import 'package:prism_client/features/today/work_controls.dart';
import 'package:prism_client/shell/history_drawer.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class AssistantPane extends ConsumerWidget {
  const AssistantPane({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mobile = context.handset;
    final t = context.prism;
    final uri = GoRouterState.of(context).uri;
    final status = ref.watch(
      statusProvider.select((s) => (s.valueOrNull?.online ?? false, s.valueOrNull?.bot ?? false)),
    );
    final tight =
        mobile &&
        context.ime &&
        MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom < 515;
    final pending = ref.watch(needCountProvider);
    final header = mobile
        ? Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 7, 5),
            child: Row(
              spacing: 4,
              children: [
                const Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: PrismWordmark(compact: true),
                  ),
                ),
                if (pending > 0) const NeedBanner(pill: true),
                if (context.scale < 1.45)
                  PrismIconButton(
                    icon: PrismIcons.history,
                    label: '历史会话',
                    onPressed: () => openHistory(context),
                  ),
                PrismIconButton(
                  icon: PrismIcons.settings,
                  label: '设置',
                  onPressed: () => navigate(context, ref, '/settings'),
                ),
              ],
            ),
          )
        : LayoutBuilder(
            builder: (context, box) {
              final compact = box.maxWidth < 580 * context.scale;
              return PaneBar(
                window: true,
                title: Row(
                  spacing: 7,
                  children: [
                    const PrismLogo(width: 13),
                    Flexible(child: label('AI 助手', color: t.ink2, medium: true)),
                    if (!compact) ...[
                      dot(status.$1 && status.$2 ? t.sigOk : t.ink3, size: 5),
                      Flexible(
                        child: label(
                          !status.$1
                              ? '离线可写'
                              : status.$2
                              ? '在线'
                              : '助手未连接',
                          color: t.ink3,
                          size: 11.5,
                        ),
                      ),
                    ],
                  ],
                ),
                children: [
                  if (context.narrow)
                    PrismIconButton(
                      icon: PrismIcons.calendar,
                      label: '日程安排',
                      onPressed: () => context.go('/today?schedule=1'),
                    ),
                  if (compact)
                    PrismIconButton(
                      icon: PrismIcons.history,
                      label: '历史会话',
                      onPressed: () => openHistory(context),
                    )
                  else
                    PrismButton(
                      label: '历史会话',
                      leading: PrismIcons.history,
                      style: PrismButtonStyle.ghost,
                      onPressed: () => openHistory(context),
                    ),
                  if (!context.narrow)
                    if (compact)
                      PrismIconButton(
                        icon: PrismIcons.expand,
                        label: uri.focused ? '显示日程' : '专注对话',
                        onPressed: () => context.go(uri.focused ? '/today' : '/today?focus=1'),
                      )
                    else
                      PrismButton(
                        label: uri.focused ? '显示日程' : '专注对话',
                        style: PrismButtonStyle.ghost,
                        onPressed: () => context.go(uri.focused ? '/today' : '/today?focus=1'),
                      ),
                ],
              );
            },
          );
    return WorkspacePane(
      header: tight ? null : header,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 650),
          child: LayoutBuilder(
            builder: (context, box) {
              final room = box.maxHeight;
              final showDay = mobile && !tight && !context.ime && room > 380;
              final showBanner = !mobile && pending > 0 && room > 330;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showDay) const DayPill(),
                  if (showBanner)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: room * .31),
                        child: const SingleChildScrollView(primary: false, child: NeedBanner()),
                      ),
                    ),
                  const Expanded(child: SyncList(child: _StreamBody())),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: math.max(0, room * (tight ? .86 : .63))),
                    child: SingleChildScrollView(
                      primary: false,
                      padding: mobile
                          ? const EdgeInsets.fromLTRB(14, 4, 14, 6)
                          : const EdgeInsets.fromLTRB(22, 5, 22, 15),
                      child: const MainComposer(),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _StreamBody extends ConsumerStatefulWidget {
  const _StreamBody();
  @override
  ConsumerState<_StreamBody> createState() => _StreamBodyState();
}

class _StreamBodyState extends ConsumerState<_StreamBody> {
  final _scroll = ScrollController();
  bool _follow = true;
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _bottom() {
    if (!_follow) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients && _follow) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final mobile = context.handset;
    final data = ref.watch(todayProvider);
    final details = data.valueOrNull;
    final trial = ref.watch(trialProvider);
    final messages = details?.day.messages ?? const <MessageObject>[];
    final running =
        details?.day.work
            .where(
              (w) =>
                  w.conversationId == PrismConstants.mainConversationId &&
                  const {'queued', 'running', 'reconciling'}.contains(w.status),
            )
            .toList() ??
        const <WorkObject>[];
    final plans = details?.plans ?? const <PlanPreview>[];
    final activity = details?.activity ?? const <Activity>[];
    ref.listen(trialProvider, (_, next) {
      if (next != null) {
        _follow = true;
        _bottom();
      }
    });
    ref.listen(todayProvider, (prev, next) {
      final latest = next.valueOrNull?.day.messages.lastOrNull;
      if (latest?.role == 'user' && latest?.id != prev?.valueOrNull?.day.messages.lastOrNull?.id) {
        _follow = true;
      }
      _bottom();
    });
    if (messages.isEmpty && running.isEmpty && trial == null) {
      if (data.hasError) {
        return NoticeView(
          '暂时无法读取对话',
          pullable: true,
          action: PrismButton(label: '重试', onPressed: ref.read(todayProvider.notifier).refresh),
        );
      }
      if (data.isLoading) return const SizedBox.shrink();
      return NoticeView(
        '主对话',
        pullable: true,
        detail: '可以直接写下笔记，也可以发给助手。',
        icon: const PrismLogo(width: 23),
        action: mobile
            ? null
            : PrismButton(
                label: '写笔记',
                leading: PrismIcons.edit,
                style: PrismButtonStyle.ghost,
                onPressed: () => navigate(context, ref, '/notes/write'),
              ),
      );
    }
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (event) {
        if (event.depth == 0) _bottom();
        return false;
      },
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (event) {
          if (event.depth == 0) _follow = event.metrics.extentAfter < 32;
          return false;
        },
        child: SingleChildScrollView(
          controller: _scroll,
          physics: mobile ? const AlwaysScrollableScrollPhysics() : null,
          keyboardDismissBehavior: mobile ? ScrollViewKeyboardDismissBehavior.onDrag : null,
          padding: mobile
              ? const EdgeInsets.fromLTRB(14, 6, 14, 12)
              : const EdgeInsets.fromLTRB(24, 18, 24, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: mobile ? 11 : 15,
            children: [
              if (messages.length == 30)
                Align(
                  child: PrismButton(
                    label: '查看更早的对话',
                    style: PrismButtonStyle.quiet,
                    onPressed: () => openHistory(context),
                  ),
                ),
              for (final m in messages)
                MessageTurn(m, key: ValueKey(m.id), activity: activity, plans: plans),
              for (final work in running) LiveReply(work, key: ValueKey('work:${work.id}')),
              if (trial != null) Proposal(key: const ValueKey('trial'), slots: trial),
            ],
          ),
        ),
      ),
    );
  }
}

class MessageTurn extends ConsumerWidget {
  const MessageTurn(
    this.message, {
    super.key,
    this.activity = const [],
    this.plans = const [],
    this.compact = false,
  });
  final MessageObject message;
  final List<Activity> activity;
  final List<PlanPreview> plans;
  final bool compact;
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
        .where(
          (a) => a.operation != null && !a.operation!.startsWith('codex.') && a.result != 'denied',
        )
        .toList();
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
              if (time != null) label(PrismClock.hhmm(time), color: t.ink3, size: 11.5),
            ],
          ),
        if (!me && events.isNotEmpty)
          ToolRunSummary(
            summary: events.take(3).map((a) => _operation(a.operation!)).join(' · '),
            elapsed: elapsed is num ? '${(elapsed / 1000).toStringAsFixed(1)}s' : null,
            steps: [
              for (final a in events)
                PrismToolStep(
                  name: _operation(a.operation!),
                  source: a.toJson().string('source') ?? a.type ?? '个人资料库',
                  permission: a.toJson().string('permission') ?? (a.after != null ? '写入' : '读取'),
                  onOpen: a.type == 'record' && a.targetId != null
                      ? () => context.go(notePath(a.targetId!))
                      : null,
                ),
            ],
          ),
        if (message.text.isNotEmpty)
          Text(
            message.text,
            style: PrismTypography.ui(
              compact
                  ? 12.5
                  : mobile
                  ? 13
                  : me
                  ? 13.5
                  : 14,
              color: t.ink1,
              height: me ? 1.68 : 1.76,
            ),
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
    return GestureDetector(
      onSecondaryTapDown: (event) => unawaited(
        contextMenu(context, event.globalPosition, {
          if (message.text.isNotEmpty)
            '复制文字': () => unawaited(Clipboard.setData(ClipboardData(text: message.text))),
          if (message.text.isNotEmpty)
            '存为笔记': () => unawaited(
              attempt(
                context,
                () => ref
                    .read(libraryProvider)
                    .save(
                      Edit('record', {
                        'text': message.text,
                        'just': true,
                        'originalAuthor': message.role,
                      }),
                    ),
              ),
            ),
          '历史会话': () => unawaited(openHistory(context)),
        }),
      ),
      child: turn,
    );
  }

  String _operation(String op) => switch (op) {
    'search_memory' => '检索笔记',
    'read_object' => '读取原件',
    'plan.preview' => '检查日程冲突',
    'read_schedule' => '查看日程',
    'list_objects' => '查看资料',
    'read_objects' => '读取原件',
    'create_object' => '写入资料',
    'search' => '查找资料',
    _ => op,
  };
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
          Flexible(child: label(text, size: 11.5, color: t.ink2)),
        ],
      ),
    );
  }
}
