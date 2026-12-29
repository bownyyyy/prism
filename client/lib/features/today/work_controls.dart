import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/dao_objects.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/design_system/components/prism_markdown.dart';
import 'package:prism_client/design_system/components/tool_run_summary.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/state/capture.dart';
import 'package:prism_client/state/session.dart';

class NeedBanner extends ConsumerWidget {
  const NeedBanner({super.key, this.pill = false});
  final bool pill;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final w = ref.watch(questionProvider);
    final count = ref.watch(needCountProvider);
    if (w == null || count == 0) return const SizedBox.shrink();
    final t = context.prism;
    final pending = ref.watch(
      todayProvider.select((s) => s.valueOrNull?.pendingWork.contains(w.id) ?? false),
    );
    return HoverTile(
      key: const ValueKey('waiting-question'),
      onTap: () => navigate(context, ref, taskPath(w.id, reply: true, today: true)),
      fill: t.sigNeedBg,
      stroke: t.sigNeedBd,
      radius: pill ? 999 : 10,
      padding: pill
          ? const EdgeInsets.symmetric(horizontal: 9, vertical: 4)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: pill
          ? label('$count 待答 ›', size: PrismSize.caption, strong: true, color: t.sigNeed)
          : Row(
              spacing: 10,
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      label(
                        '等我回答 · ${w.goal ?? '助手提问'}  (v${w.v})',
                        size: PrismSize.badge,
                        strong: true,
                        color: t.sigNeed,
                      ),
                      Text(
                        w.question!,
                        style: PrismTypography.serif(
                          PrismSize.secondary.sp,
                          weight: FontWeight.w500,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  decoration: context.surface(radius: 7, fill: t.pane, stroke: t.sigNeedBd),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: label(
                    // Preserve one full-width space at every system font scale.
                    pending ? '待同步' : '去回答 \u3000',
                    size: PrismSize.caption,
                    color: t.sigNeed,
                    strong: true,
                  ),
                ),
              ],
            ),
    );
  }
}

class LiveReply extends ConsumerStatefulWidget {
  const LiveReply(this.work, {super.key});
  final WorkObject work;
  @override
  ConsumerState<LiveReply> createState() => _LiveReplyState();
}

class _LiveReplyState extends ConsumerState<LiveReply> {
  bool _busy = false;
  Future<void> _control(WorkAction action) async {
    if (_busy) return;
    final w = widget.work;
    if (action == WorkAction.amend) {
      await sheetDialog<void>(context, _WorkInput(w, action));
      return;
    }
    setState(() => _busy = true);
    await attempt(context, () => ref.read(libraryProvider).request(ControlWork(w.id, w.v, action)));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.work;
    final preview = ref.watch(liveFeedProvider.select((map) => map[w.id]));
    final busy =
        _busy ||
        ref.watch(todayProvider.select((s) => s.valueOrNull?.pendingWork.contains(w.id) ?? false));
    final actions = w.actionsAt(ref.read(clockProvider).now);
    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 9,
        children: [
          ToolRunSummary(
            summary: busy
                ? '操作待同步'
                : w.status == 'running'
                ? '正在处理'
                : '已排队',
            steps: [PrismToolStep(name: w.goal ?? '主对话', source: '本次消息', permission: '受当前权限约束')],
            running: !busy && w.status == 'running',
          ),
          if (!busy &&
              preview != null &&
              preview.runId == w.runId &&
              preview.conversationId == w.conversationId)
            PrismMarkdown(
              text: preview.text,
              key: const ValueKey('stream-preview'),
              mode: PrismMarkdownMode.chat,
            ),
          Wrap(
            spacing: 4,
            children: [
              for (final pair in const [
                (WorkAction.amend, '补充'),
                (WorkAction.pause, '暂停'),
                (WorkAction.cancel, '停止'),
              ])
                if (actions.contains(pair.$1))
                  PrismButton(
                    label: pair.$2,
                    style: PrismButtonStyle.secondary,
                    onPressed: busy ? null : () => _control(pair.$1),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WorkInput extends ConsumerStatefulWidget {
  const _WorkInput(this.work, this.action);
  final WorkObject work;
  final WorkAction action;
  @override
  ConsumerState<_WorkInput> createState() => _WorkInputState();
}

class _WorkInputState extends ConsumerState<_WorkInput> {
  final _text = TextEditingController();
  late final _key = DraftKeys.work(widget.work.id, widget.work.v, widget.action);
  bool _loaded = false, _sending = false;
  String? _failure;
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.work;
    final draft = ref.watch(captureProvider(_key));
    final item = ref
        .watch(todayProvider)
        .valueOrNull
        ?.day
        .work
        .where((a) => a.id == w.id)
        .firstOrNull;
    final stale =
        item?.v != w.v || !w.actionsAt(ref.read(clockProvider).now).contains(widget.action);
    if (!_loaded && draft.ready) {
      _text.text = draft.text;
      _loaded = true;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text(w.question ?? '补充要求', style: PrismTypography.section),
        Field(
          autofocus: true,
          controller: _text,
          hint: '输入内容…',
          minLines: 3,
          lines: 8,
          active: !stale && _loaded && !_sending,
          onChanged: (s) => draft.update({'text': s}),
        ),
        if (stale || _failure != null)
          label(
            stale ? '问题已更新，请查看最新。原草稿保存在本机。' : _failure!,
            lines: null,
            color: context.prism.ink2,
          ),
        Align(
          alignment: Alignment.centerRight,
          child: PrismButton(
            label: widget.action == WorkAction.reply ? '发送回答' : '发送补充',
            onPressed: stale || _sending || draft.text.trim().isEmpty
                ? null
                : () async {
                    setState(() => _sending = true);
                    try {
                      await ref
                          .read(libraryProvider)
                          .request(ControlWork(w.id, w.v, widget.action, text: draft.text));
                      if (context.mounted) {
                        ref.invalidate(captureProvider(_key));
                        Navigator.pop(context);
                      }
                    } catch (e) {
                      if (mounted) {
                        setState(() {
                          _failure = failureText(e);
                          _sending = false;
                        });
                      }
                    }
                  },
          ),
        ),
      ],
    );
  }
}
