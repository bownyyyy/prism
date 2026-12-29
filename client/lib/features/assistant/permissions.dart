import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/assistant/automation.dart';
import 'package:prism_client/features/assistant/labels.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

/// These are the existing core gateway names. Other extensions disabled on
/// another device are preserved when changing a built-in tool.
const toolGroups = <String, Map<String, (String, String)>>{
  '读写资料': {
    'read_evidence': ('读取原件', '按版本核对获准的原话和出处'),
    'prism:read_file': ('读取附件', '读取获准的图片和文件'),
    'apply_change': ('修改资料', '保存笔记整理结果、主题与联系'),
    'checkpoint': ('保存交接', '保留下一轮需要的决定和依据'),
  },
  '检索与语义': {
    'search_memory': ('语义搜索与资料检索', '关闭会暂停按意思查找和静默探索'),
    'follow_links': ('查看知识图谱', '沿已知联系查找出处和反例'),
    'discover': ('查找扩展', '按需查找集合、视图与工具'),
  },
  '日程与提醒': {
    'get_day_context': ('查阅日程', '读取日程与待准备事项'),
    'record_decision': ('登记待办事项', '从手记中提取明确交代的事'),
    'prism:decision': ('采纳日程', '按已确认的要求安排时间'),
    'request_wait': ('等待与定时唤醒', '等你回答、到时或资料变化后继续'),
  },
  '外部搜索与扩展': {
    'prism:search': ('公开搜索', '在隔离的会话中检索公开信息'),
    'prism:open': ('读取外部网页', '读取网页后不发起新的搜索'),
    'describe': ('读取扩展说明', '查看指定版本的功能与用法'),
    'invoke': ('调用扩展', '使用已获准的工具与计算插件'),
  },
};

const _modes = {'read_only': '只读', 'no_analysis': '禁止分析', 'denied': '拒绝访问'};

class PermissionScreen extends ConsumerStatefulWidget {
  const PermissionScreen({super.key});
  @override
  ConsumerState<PermissionScreen> createState() => _PermissionScreenState();
}

class _PermissionScreenState extends ConsumerState<PermissionScreen> {
  bool _busy = false;
  Future<void> _write(PolicyObject? policy, Json patch) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(libraryProvider)
          .save(
            Edit(
              'policy',
              {
                'background': policy?.background ?? true,
                'disabledTools': policy?.disabledTools ?? const <String>[],
                'rules': policy?.rules ?? const <Json>[],
                ...patch,
              },
              id: 'policy',
              expected: policy?.v ?? 0,
            ),
          );
      if (mounted) await ref.read(objectProvider('policy').notifier).refresh();
    } catch (e) {
      if (mounted) notice(context, failureText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _tool(PolicyObject? policy, String name, bool enable) async {
    if (name == 'search_memory' &&
        !enable &&
        (!await confirmChoice(context, '关闭语义搜索？', '按意思查找和静默探索都会暂停，服务器会清除语义索引。本机文字搜索仍可用。', '确认关闭') ||
            !mounted)) {
      return;
    }
    final disabled = {...?policy?.disabledTools};
    if (enable) {
      disabled.remove(name);
    } else {
      disabled.add(name);
    }
    await _write(policy, {'disabledTools': disabled.toList()});
  }

  Future<void> _edit(PolicyObject? policy, [int? index]) async {
    final rules = [...?policy?.rules];
    final result = await sheetDialog<Json>(
      context,
      _RuleEdit(index == null ? null : rules[index]),
      width: 505,
    );
    if (result == null || !mounted) return;
    if (index == null) {
      rules.add(result);
    } else if (result.isEmpty) {
      rules.removeAt(index);
    } else {
      rules[index] = result;
    }
    await _write(policy, {'rules': rules});
  }

  Future<void> _default(PolicyObject? policy, bool custom) async {
    if (custom) {
      await _edit(policy);
      return;
    }
    if (!await confirmChoice(
          context,
          '恢复默认完全访问？',
          '将移除 ${policy?.rules.length ?? 0} 条访问例外。仅本机和仅记录的资料仍受保护，工具开关保持不变。',
          '移除例外',
        ) ||
        !mounted) {
      return;
    }
    await _write(policy, {'rules': const <Json>[], 'default': 'full'});
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(objectProvider('policy'));
    if (state.isLoading) return const SizedBox.shrink();
    if (state.hasError) return NoticeView(failureText(state.error!));
    final policy = state.valueOrNull as PolicyObject?;
    final t = context.prism,
        disabled = policy?.disabledTools ?? const <String>[],
        rules = policy?.rules ?? const <Json>[];
    final mobile = context.handset;
    final groups = toolGroups.entries.toList();
    Widget card(int i) {
      final group = groups[i];
      final active = group.value.keys.where((k) => !disabled.contains(k)).length;
      return CardFrame(
        key: ValueKey('tool-group-$i'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 7,
          children: [
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Text(
                    group.key,
                    style: PrismTypography.serif(PrismSize.body.sp, height: 1.25),
                  ),
                ),
                label('$active / ${group.value.length}', size: PrismSize.caption, color: t.ink2),
              ],
            ),
            Divider(height: 1, thickness: context.hairline, color: t.line),
            for (final entry in group.value.entries)
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 1,
                      children: [
                        label(entry.value.$1, size: PrismSize.secondary, medium: true, lines: null),
                        label(entry.value.$2, size: PrismSize.caption, color: t.ink2, lines: null),
                      ],
                    ),
                  ),
                  PrismSwitch(
                    key: ValueKey('tool-${entry.key}'),
                    label: entry.value.$1,
                    value: !disabled.contains(entry.key),
                    onChanged: _busy ? null : (v) => _tool(policy, entry.key, v),
                  ),
                ],
              ),
          ],
        ),
      );
    }

    Widget master(String name, bool value, ValueChanged<bool> update, String key) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 9,
      children: [
        Flexible(child: label(name, size: PrismSize.label, medium: true, lines: null)),
        PrismSwitch(
          key: ValueKey(key),
          label: name,
          value: value,
          onChanged: _busy ? null : update,
        ),
      ],
    );
    return SingleChildScrollView(
      primary: false,
      padding: mobile
          ? const EdgeInsets.fromLTRB(13, 0, 13, 16)
          : const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runSpacing: 8,
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text('权限与工具', style: PrismTypography.serif(PrismSize.heading.sp, height: 1.2)),
                  label(
                    '${rules.isNotEmpty ? '自定义例外 · ${rules.length} 条' : '默认权限'} · 自动保存 · v${policy?.v ?? 0}',
                    color: t.ink2,
                    lines: null,
                  ),
                ],
              ),
              Wrap(
                spacing: 18,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  master('默认完全访问', rules.isEmpty, (v) => _default(policy, !v), 'policy-mode'),
                  master(
                    '允许后台主动整理',
                    policy?.background ?? true,
                    (v) => _write(policy, {'background': v}),
                    'policy-background',
                  ),
                ],
              ),
            ],
          ),
          if (disabled.contains('search_memory'))
            label('按意思查找和静默探索已暂停，本机文字搜索仍可用。', lines: null, color: t.ink2),
          LayoutBuilder(
            builder: (context, b) => b.maxWidth >= 660 * context.scale
                ? Column(
                    spacing: 12,
                    children: [
                      for (final i in [0, 2])
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 12,
                            children: [
                              Expanded(child: card(i)),
                              Expanded(child: card(i + 1)),
                            ],
                          ),
                        ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [for (var i = 0; i < groups.length; i++) card(i)],
                  ),
          ),
          CardFrame(
            subtle: true,
            radius: 11,
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 9,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('访问例外', style: PrismTypography.body),
                    PrismButton(
                      key: const ValueKey('new-exception'),
                      label: '添加例外',
                      leading: PrismIcons.plus,
                      style: PrismButtonStyle.secondary,
                      onPressed: _busy ? null : () => _edit(policy),
                    ),
                  ],
                ),
                label(
                  '多条例外重叠时按最严格的一条执行。仅本机资料始终保留在本机。',
                  size: PrismSize.caption,
                  color: t.ink2,
                  lines: null,
                ),
                if (rules.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (i, rule) in rules.indexed)
                        _RuleTag(
                          rule,
                          key: ValueKey('exception-$i'),
                          onTap: _busy ? null : () => _edit(policy, i),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RuleTag extends ConsumerWidget {
  const _RuleTag(this.rule, {super.key, required this.onTap});
  final Json rule;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final name = ruleTitle(ref, rule), ro = rule['mode'] == 'read_only';
    return HoverTile(
      onTap: onTap,
      fill: t.pane,
      stroke: t.line2,
      radius: 8,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Wrap(
        spacing: 7,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          label(name, lines: null),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            decoration: BoxDecoration(
              color: ro ? t.sigNeedBg : t.sigErrBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: label(
              _modes[rule['mode']] ?? '受限',
              size: PrismSize.badge,
              color: ro ? t.sigNeed : t.sigErr,
              strong: true,
            ),
          ),
          PrismIcon(PrismIcons.edit, color: t.ink2, size: 12),
        ],
      ),
    );
  }
}

String ruleTitle(WidgetRef ref, Json rule) {
  final id = rule.string('id') ?? rule.string('collectionId');
  final item = id == null ? null : ref.watch(objectProvider(id)).valueOrNull;
  final scopes = [
    if (id != null) item == null ? '指定资料' : '${objectLabel(item.type)}「${objectTitle(item)}」',
    if (rule['type'] != null) objectLabel(rule.string('type')),
    if (rule['from'] != null || rule['to'] != null)
      '${dateTimeText(rule.string('from'))} 至 ${dateTimeText(rule.string('to'))}',
  ];
  return scopes.isEmpty ? (rule['recovery'] == true ? '恢复保护' : '全部资料') : scopes.join(' · ');
}

class _RuleEdit extends ConsumerStatefulWidget {
  const _RuleEdit(this.original);
  final Json? original;
  @override
  ConsumerState<_RuleEdit> createState() => _RuleEditState();
}

class _RuleEditState extends ConsumerState<_RuleEdit> {
  static const _scopes = {'id': '单条笔记', 'collectionId': '集合', 'type': '对象类型', 'time': '时间段'};
  late String _scope = _scopes.keys.firstWhere(
    (key) => widget.original?[key] != null,
    orElse: () =>
        widget.original?['from'] != null || widget.original?['to'] != null ? 'time' : 'id',
  );
  late String _mode = widget.original?.string('mode') ?? 'denied';
  late String _type = widget.original?.string('type') ?? 'record';
  late String? _id = widget.original?.string('id') ?? widget.original?.string('collectionId');
  late final _from = TextEditingController(text: _minute(widget.original?.string('from')));
  late final _to = TextEditingController(text: _minute(widget.original?.string('to')));
  String? _error;
  bool _scopeDirty = false;
  String _minute(String? value) {
    final d = wall(value);
    return d == null ? '' : '${isoDate(d)} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final choice = await chooseObject(context, scope: _scope == 'id' ? 'record' : 'collection');
    if (mounted && choice != null) {
      setState(() {
        _id = choice.ref.id;
        _error = null;
        _scopeDirty = true;
      });
    }
  }

  void _save() {
    final original = widget.original;
    if (original != null && !_scopeDirty) {
      Navigator.pop(context, <String, Object?>{...original, 'mode': _mode});
      return;
    }
    final start = parseLocalMinute(_from.text), end = parseLocalMinute(_to.text);
    if (_scope == 'time' && (start == null || end == null || !end.isAfter(start))) {
      setState(() => _error = '请输入有效的起止时间，结束时间需晚于开始时间。');
      return;
    }
    if ((_scope == 'id' || _scope == 'collectionId') && _id == null) {
      setState(() => _error = '请选择${_scopes[_scope]}。');
      return;
    }
    final rule = <String, Object?>{...?original}
      ..removeWhere((k, _) => const {'id', 'collectionId', 'type', 'from', 'to'}.contains(k));
    rule['mode'] = _mode;
    if (_scope == 'time') {
      rule['from'] = start!.toUtc().toIso8601String();
      rule['to'] = end!.toUtc().toIso8601String();
    } else {
      rule[_scope] = _scope == 'type' ? _type : _id;
    }
    Navigator.pop(context, rule);
  }

  Future<void> _remove() async {
    if (await confirmChoice(context, '移除这条例外？', '其余例外仍然生效。', '确认移除') && mounted) {
      Navigator.pop(context, <String, Object?>{});
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism, o = widget.original;
    final item = _id == null ? null : ref.watch(objectProvider(_id!)).valueOrNull;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text(o == null ? '添加访问例外' : '编辑访问例外', style: PrismTypography.section),
        if (o != null) label(ruleTitle(ref, o), size: PrismSize.label, color: t.ink2, lines: null),
        if (o?['recovery'] != true) ...[
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              for (final scope in _scopes.entries)
                PrismFilterChip(
                  label: scope.value,
                  selected: _scope == scope.key,
                  onSelected: (_) => setState(() {
                    if (_scope != scope.key) _id = null;
                    _scope = scope.key;
                    _scopeDirty = true;
                    _error = null;
                  }),
                ),
            ],
          ),
          if (_scope == 'type')
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final e in objectLabels.entries.where(
                  (e) => !const {'policy', 'control'}.contains(e.key),
                ))
                  PrismFilterChip(
                    label: e.value,
                    selected: _type == e.key,
                    onSelected: (_) => setState(() {
                      _type = e.key;
                      _scopeDirty = true;
                    }),
                  ),
              ],
            )
          else if (_scope == 'time') ...[
            label('按资料创建时间筛选 · 本机时间', color: t.ink2, lines: null),
            Field(
              key: const ValueKey('rule-from'),
              controller: _from,
              hint: '开始 2026-12-01 00:00',
              onChanged: (_) => _scopeDirty = true,
            ),
            Field(
              key: const ValueKey('rule-to'),
              controller: _to,
              hint: '结束 2026-12-31 23:59',
              onChanged: (_) => _scopeDirty = true,
            ),
          ] else
            HoverTile(
              key: const ValueKey('rule-target'),
              onTap: _choose,
              fill: t.subtle,
              padding: const EdgeInsets.all(11),
              child: label(
                item == null ? '选择${_scopes[_scope]}…' : objectTitle(item),
                lines: null,
                size: PrismSize.secondary,
              ),
            ),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              for (final mode in _modes.entries)
                PrismFilterChip(
                  label: mode.value,
                  selected: mode.key == _mode,
                  onSelected: (_) => setState(() => _mode = mode.key),
                ),
            ],
          ),
        ] else
          label('恢复保护限制了整个个人空间。核对后可移除。', color: t.ink2, lines: null),
        if (_error != null) label(_error!, lines: null, color: t.sigErr),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 6,
          children: [
            if (o != null)
              PrismButton(label: '移除例外', style: PrismButtonStyle.ghost, onPressed: _remove),
            PrismButton(
              label: '取消',
              style: PrismButtonStyle.secondary,
              onPressed: () => Navigator.pop(context),
            ),
            if (o?['recovery'] != true) PrismButton(label: '保存例外', onPressed: _save),
          ],
        ),
      ],
    );
  }
}
