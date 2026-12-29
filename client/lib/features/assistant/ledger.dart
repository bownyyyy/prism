import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/assistant/labels.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class LedgerScreen extends ConsumerStatefulWidget {
  const LedgerScreen({super.key, this.workId});
  final String? workId;
  @override
  ConsumerState<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends ConsumerState<LedgerScreen> {
  String? _trigger, _type, _result;
  int _limit = 24;
  @override
  void didUpdateWidget(LedgerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workId != widget.workId) {
      _trigger = _type = _result = null;
      _limit = 24;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(
      ledgerProvider((
        workId: widget.workId,
        limit: _limit,
        filter: (trigger: _trigger, type: _type, result: _result),
      )),
    );
    final page = state.valueOrNull;
    final t = context.prism;
    final now = ref.read(clockProvider).now;
    final entries = <Widget>[];
    DateTime? previous;
    final days = <LogGroup>[];
    void flush() {
      if (days.isEmpty) return;
      entries.add(
        CardFrame(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, group) in days.indexed) ...[
                if (i > 0) Divider(height: 1, thickness: context.hairline, color: t.line),
                _Group(group, key: ValueKey(group.key)),
              ],
            ],
          ),
        ),
      );
      days.clear();
    }

    for (final group in page?.groups ?? const <LogGroup>[]) {
      final date = wall(group.items.first.event.at);
      if (date != null && !DateUtils.isSameDay(date, previous)) {
        flush();
        final prefix = DateUtils.isSameDay(date, now)
            ? '今天 · '
            : DateUtils.isSameDay(date, DateTime(now.year, now.month, now.day - 1))
            ? '昨天 · '
            : '';
        entries.add(Text('$prefix${longDate(date)}', style: PrismTypography.cardTitle));
      }
      days.add(group);
      previous = date;
    }
    flush();
    final mobile = context.handset;
    final header = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 10,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 5,
          children: [
            Text('活动记录', style: PrismTypography.heading),
            label('按任务或操作查看修改、依据和可撤销的内容。', color: t.ink2, lines: null),
          ],
        ),
        SingleChildScrollView(
          primary: false,
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              _Filter(
                '触发来源',
                page?.triggers ?? {},
                _trigger,
                triggerLabel,
                (v) => setState(() {
                  _trigger = v;
                  _limit = 24;
                }),
              ),
              _Filter(
                '对象类型',
                page?.types ?? {},
                _type,
                objectLabel,
                (v) => setState(() {
                  _type = v;
                  _limit = 24;
                }),
              ),
              _Filter(
                '结果状态',
                page?.results ?? {},
                _result,
                resultLabel,
                (v) => setState(() {
                  _result = v;
                  _limit = 24;
                }),
              ),
              if (widget.workId != null)
                PrismButton(
                  label: '全部活动',
                  style: PrismButtonStyle.secondary,
                  onPressed: () => context.go('/assistant?tab=ledger'),
                ),
            ],
          ),
        ),
      ],
    );
    return ListView(
      primary: false,
      padding: mobile
          ? const EdgeInsets.fromLTRB(13, 0, 13, 16)
          : const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      children: [
        header,
        if (state.hasError)
          NoticeView(failureText(state.error!))
        else if (page != null && entries.isEmpty)
          const NoticeView('没有符合条件的活动'),
        for (final entry in entries) Padding(padding: const EdgeInsets.only(top: 15), child: entry),
        if (page?.more == true)
          PrismButton(
            label: '查看更早的活动',
            style: PrismButtonStyle.ghost,
            onPressed: () => setState(() => _limit += 24),
          ),
      ],
    );
  }
}

class _Filter extends StatelessWidget {
  const _Filter(this.name, this.options, this.selected, this.translate, this.update);
  final String name;
  final Set<String> options;
  final String? selected;
  final String Function(String?) translate;
  final ValueChanged<String?> update;
  @override
  Widget build(BuildContext context) => PrismButton(
    label: selected == null ? name : translate(selected),
    trailing: PrismIcons.chevronDown,
    style: selected == null ? PrismButtonStyle.secondary : PrismButtonStyle.capsule,
    onPressed: () async {
      final choices = options.toList()..sort();
      final result = await sheetDialog<String>(
        context,
        Builder(
          builder: (c) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Text(name, style: PrismTypography.section),
              for (final option in ['', ...choices])
                HoverTile(
                  key: ValueKey('filter-$name-$option'),
                  onTap: () => Navigator.pop(c, option),
                  active: option == (selected ?? ''),
                  padding: const EdgeInsets.all(9),
                  child: label(
                    option.isEmpty ? '全部' : translate(option),
                    size: PrismSize.secondary,
                    lines: null,
                  ),
                ),
            ],
          ),
        ),
      );
      if (context.mounted && result != null) update(result.isEmpty ? null : result);
    },
  );
}

String targetName(LogItem item) {
  final e = item.event;
  if (item.title != null) return '「${item.title}」';
  return '${e.type == null ? '' : objectLabel(e.type)}${e.targetId == null ? '' : ' · ${e.targetId}'}';
}

String _summary(LogItem item) {
  final e = item.event;
  if (item.title != null) {
    return '${operationLabel(e.operation)}${objectLabel(e.type)}${targetName(item)}';
  }
  return '${operationLabel(e.operation)}${e.type == null ? '' : objectLabel(e.type)}';
}

class _Group extends ConsumerStatefulWidget {
  const _Group(this.group, {super.key});
  final LogGroup group;
  @override
  ConsumerState<_Group> createState() => _GroupState();
}

class _GroupState extends ConsumerState<_Group> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    final group = widget.group, items = group.items;
    final item = items.firstWhere((i) => i.eligible, orElse: () => items.first);
    final event = item.event;
    final actor = actorLabel(event.author);
    final t = context.prism;
    final changes = items.where((i) => i.eligible).toList();
    final sourceCount = items.expand((i) => i.sources.keys).toSet().length;
    final usage = items.where((i) => i.event.usage != null).firstOrNull?.event.usage;
    final heading = group.title?.isNotEmpty == true ? group.title! : _summary(item);
    final info = [
      dateTimeText(items.first.event.at, timeOnly: true),
      if (items.length > 1) '${items.length} 步',
      if (event.trigger != null) triggerLabel(event.trigger),
      if (usage?.model case final String model) model,
      if (event.author == 'bot' || usage != null) '用量 · ${tokenText(usage)}',
      if (changes.length == 1 && event.operationId != null && event.operationId!.length < 15)
        '回执 #${event.operationId}',
      resultLabel(items.first.event.result),
    ];
    final actions = Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (changes.isNotEmpty)
          PrismButton(
            key: ValueKey('undo-${group.key}'),
            label: '撤销',
            style: PrismButtonStyle.secondary,
            onPressed: () =>
                unawaited(sheetDialog<void>(context, _UndoDialog(changes), width: 490)),
          ),
        PrismButton(
          label: _open ? '收起' : '详情',
          style: PrismButtonStyle.ghost,
          onPressed: () => setState(() => _open = !_open),
        ),
      ],
    );
    final slim = context.screenWidth < 690 || context.scale > 1.3;
    final main = HoverTile(
      key: ValueKey('event-${group.key}'),
      onTap: () => setState(() => _open = !_open),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          label(
            '$actor  $heading',
            medium: true,
            size: PrismSize.secondary,
            lines: _open ? null : 3,
          ),
          label(
            info.where((v) => v.isNotEmpty).join(' · '),
            size: PrismSize.caption,
            color: t.ink2,
            lines: null,
          ),
          if (!_open && (changes.length > 1 || sourceCount > 0))
            Container(
              decoration: context.surface(radius: 7, fill: t.subtle, stroke: Colors.transparent),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: label(
                sourceCount > 0 ? '引用 $sourceCount 份原件 · 查看依据 ›' : '${changes.length} 项修改 · 查看依据 ›',
                size: PrismSize.caption,
                color: t.ink2,
                lines: null,
              ),
            ),
          if (slim) actions,
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.handset ? 11 : 16, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              if (!slim)
                Container(
                  constraints: const BoxConstraints(minWidth: 25, minHeight: 25),
                  padding: const EdgeInsets.all(3),
                  decoration: context.surface(radius: 7, fill: t.subtle),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: event.author == 'bot'
                        ? const PrismLogo(width: 13)
                        : label(
                            event.author == 'user' ? '我' : '系',
                            size: PrismSize.caption,
                            strong: true,
                            color: t.ink2,
                          ),
                  ),
                ),
              Expanded(child: main),
              if (!slim) actions,
            ],
          ),
          if (_open) ...[
            if (event.workId != null)
              Align(
                alignment: Alignment.centerLeft,
                child: PrismButton(
                  label: '查看任务 ›',
                  style: PrismButtonStyle.ghost,
                  onPressed: () => context.go(taskPath(event.workId!)),
                ),
              ),
            for (final i in items) _Detail(i),
          ],
        ],
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.item);
  final LogItem item;
  @override
  Widget build(BuildContext context) {
    final t = context.prism, e = item.event;
    final path = item.title == null || e.type == null || e.targetId == null
        ? null
        : linkedPath(e.type!, e.targetId!, conversationId: item.conversationId);
    final fields = {
      for (final f in item.fields)
        const {
              'title': '标题',
              'text': '正文',
              'status': '状态',
              'name': '称呼',
              'start': '开始时间',
              'end': '结束时间',
              'refs': '来源',
              'done': '完成状态',
              'just': '分析选项',
              'enabled': '启用状态',
              'reason': '依据',
              'rules': '例外',
              'disabledTools': '工具范围',
              'background': '后台整理',
            }[f] ??
            '其他字段',
    };
    final diff =
        e.diff ??
        (fields.isEmpty
            ? switch (e.operation) {
                'create' => '新建资料',
                'remove' => '移除资料',
                'update' => '更新资料',
                'undo' => '恢复先前内容',
                _ => operationLabel(e.operation),
              }
            : '修改了${fields.join('、')}');
    return CardFrame(
      subtle: true,
      radius: 9,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 7,
        children: [
          label(
            '${actorLabel(e.author)} · ${operationLabel(e.operation)} · ${resultLabel(e.result)} · ${dateTimeText(e.at)}',
            size: PrismSize.secondary,
            medium: true,
            lines: null,
          ),
          label(
            '触发依据 · ${triggerLabel(e.trigger)}${e.basis == null || e.basis == 'owner' ? '' : ' · ${e.basis}'}',
            color: t.ink2,
            lines: null,
          ),
          if (e.targetId != null)
            HoverTile(
              onTap: path == null ? null : () => context.go(path),
              child: label(
                '${targetName(item)}${path == null ? '' : ' ›'}',
                lines: null,
                medium: true,
              ),
            ),
          if (e.after != null)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 5,
              runSpacing: 3,
              children: [
                label('v${e.before ?? 0}', color: t.ink2),
                PrismIcon(PrismIcons.arrowRight, size: 13, color: t.ink2),
                label('v${e.after}', medium: true),
                label(diff, lines: null, color: t.ink2),
              ],
            ),
          if (e.operationId != null)
            SelectableText(
              '操作号 · ${e.operationId}',
              style: PrismTypography.caption.copyWith(color: t.ink2),
            ),
          for (final source in item.sources.entries)
            HoverTile(
              onTap: citationAction(context, source.key, source.value),
              child: label('来源 · ${source.value.title} ›', color: t.ink2, lines: null),
            ),
          UsageLine(e.usage),
          if (item.eligible)
            Align(
              alignment: Alignment.centerRight,
              child: PrismButton(
                label: '撤销这一步',
                style: PrismButtonStyle.secondary,
                onPressed: () => sheetDialog<void>(context, _UndoDialog([item]), width: 490),
              ),
            ),
        ],
      ),
    );
  }
}

class _UndoDialog extends ConsumerStatefulWidget {
  const _UndoDialog(this.changes);
  final List<LogItem> changes;
  @override
  ConsumerState<_UndoDialog> createState() => _UndoDialogState();
}

class _UndoDialogState extends ConsumerState<_UndoDialog> {
  bool _busy = false;
  String? _error;
  UndoOutcome? _result;
  Future<void> _apply() async {
    if (_busy || _result != null) return;
    setState(() => _busy = true);
    try {
      final outcome = await ref
          .read(libraryProvider)
          .request(
            UndoActivities([
              for (final i in widget.changes)
                if (i.matches) i.event.id,
            ]),
          );
      if (!mounted) return;
      if (outcome.skipped.isEmpty) {
        Navigator.pop(context);
      } else {
        setState(() => _result = outcome);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = failureText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final ok = widget.changes.where((i) => i.matches).toList();
    final conflicts = widget.changes.where((i) => !i.matches).toList();
    return Column(
      key: const ValueKey('undo-preview'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text('核对撤销范围', style: PrismTypography.section),
        if (conflicts.isNotEmpty) ...[
          label('已修改或版本冲突 · 保留不动', color: t.sigNeed, strong: true, lines: null),
          for (final c in conflicts)
            label('${targetName(c)} · 原为 v${c.event.after}，当前 v${c.current}', lines: null),
        ],
        if (ok.isNotEmpty) ...[
          label('版本一致 · ${ok.length} 项', color: t.ink2, strong: true, lines: null),
          for (final c in ok)
            label(
              '${targetName(c)} · v${c.event.after}，${c.event.before == 0 ? '撤销新增' : '恢复 v${c.event.before} 的内容'}',
              lines: null,
            ),
        ],
        if (_error != null) label(_error!, lines: null, color: t.sigErr),
        if (_result != null) ...[
          label('已在本机撤销 ${_result!.applied.length} 项。以下资料版本变化或缺少历史，已保留。', lines: null),
          for (final c in ok.where((i) => _result!.skipped.contains(i.event.id)))
            label(targetName(c), lines: null),
        ],
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 6,
          children: [
            PrismButton(
              label: ok.isEmpty || _result != null ? '关闭' : '取消',
              style: PrismButtonStyle.ghost,
              onPressed: () => Navigator.pop(context),
            ),
            if (ok.isNotEmpty && _result == null)
              PrismButton(
                key: const ValueKey('confirm-undo'),
                label: conflicts.isEmpty ? '确认撤销' : '只撤销匹配的 ${ok.length} 项',
                onPressed: _busy ? null : _apply,
              ),
          ],
        ),
      ],
    );
  }
}
