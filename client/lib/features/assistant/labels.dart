import 'package:flutter/material.dart';
import 'package:prism_client/core/clock.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/shell/ui.dart';

String dateTimeText(String? iso, {bool timeOnly = false}) {
  final stamp = wall(iso);
  if (stamp == null) return '';
  return '${timeOnly ? '' : '${shortDate(stamp)} '}${PrismClock.hhmm(stamp)}';
}

String actorLabel(String? a) => switch (a) {
  'user' => '本人',
  'bot' => '助手',
  _ => '系统',
};
String operationLabel(String? value) => switch (value) {
  'create' => '新增',
  'update' => '修改',
  'remove' => '移除',
  'undo' => '撤销',
  'purge' => '彻底删除',
  'propose_schedule' => '生成日程草案',
  'commit_schedule' => '确认写入日程',
  'search_memory' || 'search' => '查找资料',
  'read_evidence' || 'read_object' || 'read_objects' => '读取原件',
  'plan.preview' => '检查日程冲突',
  'read_schedule' => '查看日程',
  'list_objects' => '查看资料',
  'create_object' => '写入资料',
  'follow_links' => '查看关联',
  'get_day_context' => '查阅日程',
  'discover' => '查找工具',
  'describe' => '查看工具说明',
  'invoke' => '调用工具',
  'checkpoint' => '记录进度',
  'get_work' => '核对进度',
  'request_wait' => '登记等待',
  'apply_change' => '保存修改',
  'record_decision' => '记录决定',
  'codex.start' => '开始处理',
  'codex.finish' => '本轮结束',
  'codex.stop' => '停止执行',
  'codex.recover' => '恢复执行',
  'codex.reconcile' => '核对前次结果',
  'pair' => '配对设备',
  'revoke' => '吊销设备',
  'prism:search' => '公开搜索',
  'prism:open' => '读取网页',
  'prism:read_file' => '读取附件',
  'prism:decision' => '采纳日程',
  _ => '操作',
};
String triggerLabel(String? v) => switch (v) {
  'user' || 'owner' => '本人操作',
  'bot' => '助手操作',
  'system' => '系统操作',
  'message' || 'chat' => '本人交代',
  'look' => '后台查找',
  'tidy' => '后台整理',
  'automation' => '定时任务',
  'clock' || 'time' => '到达时间',
  'event' => '资料变化',
  'reply' => '本人回答',
  'amend' => '补充说明',
  null || '' => '未注明',
  _ => '其他',
};
String? toolFailureLabel(String? result, {String? reason}) {
  final generic = switch (result) {
    'denied' => '未获准',
    'invalid' => '无效',
    'not_found' => '找不到目标',
    'precondition_failed' => '前置条件未满足',
    'conflict' => '版本已变化',
    'expired' => '已到期',
    'extension' => '扩展出错',
    'unavailable' => '暂不可用',
    'failed' => '失败',
    _ => null,
  };
  if (generic == null) return null;
  return switch (reason) {
    'schedule_conflict' => '时间有冲突',
    'already_adopted' => '草案已采纳',
    'ambiguous_drafts' => '存在多份草案',
    'draft_modified_after_confirmation' => '草案已更新',
    'version_mismatch' => '版本已变化',
    'form_reply_cannot_authorize' => '表单回复不能直接写入日程',
    _ => generic,
  };
}

String resultLabel(String? v, {String? reason}) =>
    toolFailureLabel(v, reason: reason) ??
    switch (v) {
      'committed' => '已提交',
      'ok' => '已记录',
      'read' => '已读取',
      'obsolete' => '已失效',
      'duplicate' => '已处理',
      'completed' => '已完成',
      'waiting' => '等待中',
      'running' => '进行中',
      'paused' => '已暂停',
      'queued' => '已排队',
      'pending' => '待处理',
      'cancelled' => '已取消',
      'reconciling' => '正在核对',
      'unknown' => '结果待核对',
      _ => '未注明',
    };

String groupDigits(int n) =>
    n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');

String tokenText(Usage? usage) {
  final n = usage?.total;
  if (n == null) return '未知';
  return '${groupDigits(n)} Token';
}

String workTitle(WorkObject w) {
  if (w.goal != null && w.goal!.trim().isNotEmpty) return w.goal!.trim();
  return switch (w.kind) {
    'look' => '查找相关记录',
    'tidy' => '后台整理',
    'automation' => '定时任务',
    _ => w.title.isNotEmpty ? w.title : '对话任务',
  };
}

const tierNames = {
  WorkTier.ask: '需要你处理',
  WorkTier.active: '进行中',
  WorkTier.condition: '等待条件',
  WorkTier.history: '后台与已结束',
};
String conditionText(WorkObject w) {
  if (w.wakeAt != null) return '定时触发 · ${dateTimeText(w.wakeAt)}';
  if (w.eventId != null) {
    return '等待指定资料更新';
  }
  return w.reason?.trim().isNotEmpty == true ? w.reason! : '等待设备就绪';
}

PrismStatusPill workPill(
  WorkObject w,
  WorkTier tier, {
  bool detail = false,
  bool verified = false,
}) {
  final status = switch (tier) {
    WorkTier.ask => PrismStatus.need,
    WorkTier.active => PrismStatus.working,
    WorkTier.condition => PrismStatus.waiting,
    WorkTier.history =>
      verified
          ? PrismStatus.verified
          : w.status == 'failed'
          ? PrismStatus.error
          : PrismStatus.neutral,
  };
  final text = switch (tier) {
    WorkTier.ask => '待回答',
    WorkTier.active => resultLabel(w.status),
    WorkTier.condition => !detail && w.wakeAt != null ? dateTimeText(w.wakeAt) : '等待条件',
    WorkTier.history =>
      verified
          ? '已完成 · 成果已核对'
          : w.status == 'waiting'
          ? '已到期'
          : resultLabel(w.status),
  };
  return PrismStatusPill(status: status, label: text, icon: verified ? PrismIcons.check : null);
}

class CardFrame extends StatelessWidget {
  const CardFrame({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    this.subtle = false,
    this.radius = 12,
    this.stroke,
  });
  final Widget child;
  final EdgeInsets padding;
  final bool subtle;
  final double radius;
  final Color? stroke;
  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: subtle ? null : context.topLight(radius, elevated: true),
    child: Container(
      decoration: context.surface(
        fill: subtle ? context.prism.subtle : context.prism.elevated,
        radius: radius,
        stroke: stroke,
      ),
      padding: padding,
      child: child,
    ),
  );
}

class UsageLine extends StatelessWidget {
  const UsageLine(this.usage, {super.key});
  final Usage? usage;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final data = usage?.toJson();
    final elapsed = data?['elapsedMs'];
    return Wrap(
      spacing: 16,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (usage?.model case final String model)
          label('模型 · $model', size: PrismSize.caption, color: t.ink2, lines: null),
        if (elapsed is num)
          label(
            '耗时 · ${(elapsed / 1000).toStringAsFixed(1)} 秒',
            color: t.ink2,
            size: PrismSize.caption,
          ),
        if (data?['toolCalls'] case final int n)
          label('工具调用 · $n 次', color: t.ink2, size: PrismSize.caption),
        label('用量 · ${tokenText(usage)}', color: t.ink2, size: PrismSize.caption, lines: null),
      ],
    );
  }
}
