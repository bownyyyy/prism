import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/assistant.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/assistant/automation.dart';
import 'package:prism_client/features/assistant/controller.dart';
import 'package:prism_client/features/assistant/labels.dart';
import 'package:prism_client/features/assistant/reply.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/features/shared/text_prompt.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class SoulScreen extends ConsumerStatefulWidget {
  const SoulScreen({super.key});
  @override
  ConsumerState<SoulScreen> createState() => _SoulScreenState();
}

class _SoulScreenState extends ConsumerState<SoulScreen> {
  MemoryTier? _tier = MemoryTier.core;
  bool get _retired => _tier == null;

  Future<void> _addMemory() async {
    final text = await sheetDialog<String>(
      context,
      const TextPrompt('添加个人原则/认知', hint: '希望 AI 长期记住什么？', lines: 8, action: '添加'),
    );
    if (text == null || !mounted) return;
    final result = await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .save(
            Edit('memory', {'text': text, 'tier': 'core', 'status': 'active', 'ownerLocked': true}),
          ),
    );
    if (mounted && result != null) setState(() => _tier = MemoryTier.core);
  }

  int _limit = 24;
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(governanceProvider((retired: _retired, limit: _limit, tier: _tier)));
    final data = state.valueOrNull;
    final soul = ref.watch(objectProvider('soul'));
    if (soul.hasError || state.hasError) return NoticeView(failureText(soul.error ?? state.error!));
    if (soul.isLoading) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, b) {
        final split = b.maxWidth >= 750 * context.scale;
        final mobile = context.handset;
        final available = split ? (b.maxHeight - 138).clamp(0.0, 900.0) : 0.0;
        final editor = _SoulEditor(soul.valueOrNull as SoulObject?, height: available);
        final side = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (available - 93 - 76 * (data?.automations.length ?? 0)).clamp(
                  0.0,
                  760.0,
                ),
              ),
              child: CardFrame(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 11,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        Text('认知与记忆', style: PrismTypography.cardTitle),
                        PrismButton(
                          label: '添加个人原则/认知',
                          leading: PrismIcons.plus,
                          style: PrismButtonStyle.secondary,
                          onPressed: _addMemory,
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 5,
                      runSpacing: 6,
                      children: [
                        for (final (tier, title, count) in [
                          (MemoryTier.core, '核心认知', data?.coreCount),
                          (MemoryTier.topic, '专题认知', data?.topicCount),
                          (MemoryTier.clue, '检索线索', data?.clueCount),
                          (null, '已归档', data?.archivedCount),
                        ])
                          PrismFilterChip(
                            key: ValueKey('tier-${tier?.name ?? 'archived'}'),
                            label: count == null ? title : '$title $count',
                            selected: _tier == tier,
                            onSelected: (_) => setState(() {
                              _tier = tier;
                              _limit = 24;
                            }),
                          ),
                      ],
                    ),
                    if (data != null && data.memories.isEmpty)
                      label(
                        _retired ? '暂无已停用的记忆' : '暂无生效中的记忆',
                        color: context.prism.ink2,
                        lines: null,
                      ),
                    for (final item in data?.memories ?? const <MemoryObject>[])
                      _MemoryTile(
                        item,
                        key: ValueKey(item.id),
                        retired: _retired,
                        citations: data!.citations,
                      ),
                    if (data?.more == true)
                      PrismButton(
                        label: '查看更多',
                        style: PrismButtonStyle.ghost,
                        onPressed: () => setState(() => _limit += 24),
                      ),
                  ],
                ),
              ),
            ),
            if (data != null) AutomationList(data.automations),
          ],
        );
        return SingleChildScrollView(
          primary: false,
          padding: mobile
              ? const EdgeInsets.fromLTRB(13, 0, 13, 16)
              : const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              _Telemetry(soul.valueOrNull as SoulObject?, data?.policy),
              if (split)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 14,
                  children: [
                    Expanded(flex: 105, child: editor),
                    Expanded(flex: 100, child: side),
                  ],
                )
              else ...[
                editor,
                side,
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Telemetry extends ConsumerWidget {
  const _Telemetry(this.soul, this.policy);
  final SoulObject? soul;
  final PolicyObject? policy;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final state = ref.watch(statusProvider).valueOrNull;
    final last = ref.watch(lastModelProvider).valueOrNull;
    final ready = state != null && state.online && state.bot;
    final semantic = state?.semantic;
    final disabled =
        policy?.background == false || policy?.disabledTools.contains('search_memory') == true;
    final mode = disabled ? 'disabled' : semantic?.string('state');
    final status = switch (mode) {
      'disabled' => '已停用',
      'indexing' => '索引中',
      'ready' => '已就绪',
      'partial' => '部分完成',
      _ => '暂不可用',
    };
    final indexed = semantic?.number('ready'), total = semantic?.number('total');
    final pct = indexed == null || total == null || total <= 0 || mode == 'disabled'
        ? 0.0
        : (indexed / total).clamp(0.0, 1.0);
    final name = soul?.name?.trim() ?? '';
    final cells = [
      Row(
        spacing: 12,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: context.surface(radius: 11, fill: t.pane),
            child: const Center(child: PrismLogo(width: 21)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                if (name.isEmpty || name == 'Prism')
                  Text('Prism', style: PrismTypography.mobileBrand)
                else
                  Text(name, style: PrismTypography.section),
                label(
                  state?.paired == true ? '个人 AI 助手 · 运行于自管服务器' : '个人 AI 助手 · 尚未配对服务器',
                  size: PrismSize.caption,
                  color: t.ink2,
                  lines: null,
                ),
              ],
            ),
          ),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 3,
        children: [
          label('运行状态与最近模型', size: PrismSize.badge, color: t.ink2, lines: null),
          Row(
            spacing: 6,
            children: [
              dot(ready ? t.sigOk : t.ink3),
              Expanded(
                child: label(
                  ready
                      ? 'Codex 已就绪'
                      : state?.online == true
                      ? 'Codex 未连接'
                      : 'Codex 离线',
                  size: PrismSize.secondary,
                  medium: true,
                  lines: null,
                ),
              ),
            ],
          ),
          label(
            last == null ? '暂无运行记录' : '${last.usage!.model} · ${dateTimeText(last.at)}',
            color: t.ink2,
            size: PrismSize.caption,
            lines: null,
          ),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 5,
        children: [
          label('E1 语义索引 · $status', color: t.ink2, size: PrismSize.badge, lines: null),
          label(
            indexed == null || total == null
                ? '暂无进度'
                : '已索引 ${groupDigits(indexed)} / ${groupDigits(total)} 篇',
            size: PrismSize.secondary,
            medium: true,
            lines: null,
          ),
          Semantics(
            label: '语义索引进度',
            value: status,
            child: Container(
              height: 4,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: t.line2, borderRadius: BorderRadius.circular(999)),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: pct,
                child: ColoredBox(key: const ValueKey('e1-progress'), color: t.accent),
              ),
            ),
          ),
          if ((semantic?.number('partial') ?? 0) > 0)
            label(
              '其中 ${semantic!['partial']} 篇仅覆盖部分正文',
              size: PrismSize.caption,
              color: t.ink2,
              lines: null,
            ),
        ],
      ),
    ];
    return CardFrame(
      key: const ValueKey('telemetry'),
      subtle: true,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: LayoutBuilder(
        builder: (context, b) {
          if (b.maxWidth < 630 * context.scale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 9,
              children: [
                for (final (i, cell) in cells.indexed) ...[
                  if (i > 0) Divider(color: t.line, height: 1, thickness: context.hairline),
                  cell,
                ],
              ],
            );
          }
          return Row(
            spacing: 16,
            children: [
              for (final (i, cell) in cells.indexed)
                Expanded(
                  flex: i == 0 ? 12 : 10,
                  child: i == 0
                      ? cell
                      : Container(
                          decoration: BoxDecoration(border: Border(left: context.edge)),
                          padding: const EdgeInsets.only(left: 14),
                          child: cell,
                        ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _SoulEditor extends ConsumerStatefulWidget {
  const _SoulEditor(this.soul, {required this.height});
  final SoulObject? soul;
  final double height;
  @override
  ConsumerState<_SoulEditor> createState() => _SoulEditorState();
}

class _SoulEditorState extends ConsumerState<_SoulEditor> {
  late int _version = widget.soul?.v ?? 0;
  late final _name = TextEditingController(text: widget.soul?.name ?? 'Prism');
  late final _text = TextEditingController(text: widget.soul?.text);
  final _focus = FocusNode();
  bool _dirty = false, _saving = false;
  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _load() {
    _version = widget.soul?.v ?? 0;
    _name.text = widget.soul?.name ?? 'Prism';
    _text.text = widget.soul?.text ?? '';
    _dirty = false;
  }

  @override
  void didUpdateWidget(_SoulEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dirty && widget.soul?.v != oldWidget.soul?.v) _load();
  }

  void _change(String _) => setState(() => _dirty = true);
  String? get _error {
    if (!SoulObject.validName(_name.text)) return '称呼最多 24 个字，不能包含换行或控制字符。';
    if ((widget.soul?.v ?? 0) != _version) return '相处方式已在另一端修改，请先核对最新版本。';
    return null;
  }

  Future<void> _save() async {
    if (_error != null ||
        _saving ||
        !_dirty ||
        [
          _name,
          _text,
        ].any((c) => c.value.isComposingRangeValid && !c.value.composing.isCollapsed)) {
      return;
    }
    setState(() => _saving = true);
    final result = await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .save(
            Edit(
              'soul',
              {'name': _name.text.trim(), 'text': _text.text},
              id: 'soul',
              expected: _version,
            ),
          ),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (result != null) {
        _dirty = false;
        _version = result.v;
      }
    });
    if (result != null) notice(context, '相处方式已保存');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    final lines = ((widget.height - 225) / (24 * context.scale)).floor().clamp(5, 20);
    return CardFrame(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 11,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text('相处方式', style: PrismTypography.cardTitle),
              if (_version > 0) label('版本 v$_version', size: PrismSize.caption, color: t.ink2),
            ],
          ),
          label('设定称呼、语气与回复习惯，不影响访问权限', size: PrismSize.caption, color: t.ink2, lines: null),
          Row(
            spacing: 10,
            children: [
              label('助手称呼', size: PrismSize.label, medium: true),
              Expanded(
                child: Field(
                  key: const ValueKey('soul-name'),
                  controller: _name,
                  lines: 2,
                  active: !_saving,
                  hint: 'Prism',
                  onChanged: _change,
                ),
              ),
            ],
          ),
          Field(
            key: const ValueKey('soul-text'),
            controller: _text,
            focus: _focus,
            active: !_saving,
            minLines: lines,
            lines: lines + 6,
            style: PrismTypography.ui(PrismSize.body.sp, height: 1.78, color: t.ink1),
            hint: '希望助手怎样和你相处？',
            onChanged: _change,
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final phrase in ['先给结论', '简短直接', '注明原件日期'])
                HoverTile(
                  stroke: t.line2,
                  fill: t.pane,
                  radius: 999,
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  onTap: _saving
                      ? null
                      : () {
                          final prefix = _text.text.trimRight();
                          _text.text = '${prefix.isEmpty ? '' : '$prefix\n'}$phrase。';
                          _text.selection = TextSelection.collapsed(offset: _text.text.length);
                          focusEditor(_focus);
                          _change('');
                        },
                  child: label('+ $phrase', color: t.ink2, size: PrismSize.caption),
                ),
            ],
          ),
          if (_error != null) label(_error!, lines: null, color: t.sigErr),
          if ((widget.soul?.v ?? 0) != _version)
            PrismButton(
              label: '载入最新版本',
              style: PrismButtonStyle.secondary,
              onPressed: () => setState(_load),
            ),
          Divider(height: 1, color: t.line, thickness: context.hairline),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 4,
            children: [
              DraftVoice(
                controller: _text,
                focus: _focus,
                label: '语音输入',
                enabled: !_saving,
                changed: _change,
              ),
              PrismButton(
                key: const ValueKey('save-soul'),
                label: '保存修改',
                onPressed: _error != null || _saving || !_dirty ? null : _save,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MemoryTile extends ConsumerStatefulWidget {
  const _MemoryTile(this.item, {super.key, required this.retired, required this.citations});
  final MemoryObject item;
  final Map<String, CitedObject> citations;
  final bool retired;
  @override
  ConsumerState<_MemoryTile> createState() => _MemoryTileState();
}

class _MemoryTileState extends ConsumerState<_MemoryTile> {
  bool _busy = false, _editing = false, _details = false;
  final _text = TextEditingController();
  int? _base;
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _move() async {
    final m = widget.item;
    final topic = await sheetDialog<String>(
      context,
      TextPrompt('移入专题', initial: m.topic ?? '', hint: '专题名称'),
    );
    if (!mounted || topic == null) return;
    if (widget.item.v != m.v) {
      notice(context, '内容已更新，请重新核对。');
      return;
    }
    await _save({'tier': 'topic', 'topic': topic});
  }

  Future<void> _save(Json fields) async {
    if (_busy) return;
    final m = widget.item;
    setState(() => _busy = true);
    final result = await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .save(Edit('memory', fields, id: m.id, expected: _editing ? _base! : m.v)),
    );
    if (mounted) {
      setState(() {
        _busy = false;
        if (result != null) _editing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.item, t = context.prism;
    final sources = {for (final r in m.evidence) r.id: r};
    final basis = m.basis?.list<Json>('basis').map((v) => v.string('id')).nonNulls.toSet() ?? {};
    final summary = m.data['basis'];
    return CardFrame(
      key: ValueKey('memory-${m.id}'),
      subtle: true,
      radius: 9,
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 5,
        children: [
          if (m.ownerLocked || m.topic != null)
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (m.ownerLocked)
                  const PrismStatusPill(
                    label: '已锁定',
                    icon: PrismIcons.lock,
                    status: PrismStatus.neutral,
                  ),
                if (m.topic != null) PrismStatusPill(label: m.topic!, status: PrismStatus.neutral),
              ],
            ),
          if (_editing)
            Field(
              key: const ValueKey('memory-edit'),
              controller: _text,
              fill: t.pane,
              autofocus: true,
              lines: 6,
              minLines: 2,
              onChanged: (_) => setState(() {}),
            )
          else
            label(
              m.text.isNotEmpty ? m.text : m.title,
              size: PrismSize.secondary,
              height: 1.55,
              lines: null,
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              HoverTile(
                onTap: () => setState(() => _details = !_details),
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: label(
                  '${sources.length} 处来源 · 依据 ${_details ? '收起' : '›'}',
                  size: PrismSize.caption,
                  color: t.ink2,
                  lines: null,
                ),
              ),
              Wrap(
                spacing: 2,
                children: [
                  if (_editing) ...[
                    PrismButton(
                      label: '取消',
                      style: PrismButtonStyle.ghost,
                      onPressed: () => setState(() => _editing = false),
                    ),
                    PrismButton(
                      label: '保存纠正',
                      onPressed: _busy || _text.text.trim().isEmpty
                          ? null
                          : () => _save({'text': _text.text}),
                    ),
                  ] else ...[
                    PrismButton(
                      label: '纠正',
                      style: PrismButtonStyle.ghost,
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _text.text = m.text;
                              _base = m.v;
                              _editing = true;
                            }),
                    ),
                    PrismButton(
                      label: m.ownerLocked ? '解锁' : '锁定',
                      style: PrismButtonStyle.ghost,
                      onPressed: _busy ? null : () => _save({'ownerLocked': !m.ownerLocked}),
                    ),
                    if (!widget.retired && m.tier != MemoryTier.topic)
                      PrismButton(
                        label: '移入专题',
                        style: PrismButtonStyle.ghost,
                        onPressed: _busy ? null : _move,
                      ),
                    if (!widget.retired && m.tier != MemoryTier.core)
                      PrismButton(
                        label: '升为核心',
                        style: PrismButtonStyle.ghost,
                        onPressed: _busy
                            ? null
                            : () => _save({'tier': 'core', 'status': 'active', 'topic': null}),
                      ),
                    PrismButton(
                      label: '在图谱中查看',
                      style: PrismButtonStyle.ghost,
                      onPressed: () => navigate(context, ref, graphPath(m.id)),
                    ),
                    PrismButton(
                      label: widget.retired ? '恢复' : '停用',
                      style: PrismButtonStyle.ghost,
                      onPressed: _busy
                          ? null
                          : () => _save({
                              'enabled': widget.retired,
                              'status': widget.retired ? 'active' : 'archived',
                            }),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (_details) ...[
            if (summary is String) label(summary, color: t.ink2, lines: null),
            if (m.exception?.trim().isNotEmpty == true)
              label('反例 · ${m.exception}', color: t.ink2, lines: null),
            if (sources.isEmpty) label('未记录来源', color: t.ink2),
            for (final r in sources.values)
              HoverTile(
                fill: t.pane,
                stroke: t.line,
                padding: const EdgeInsets.all(8),
                onTap: citationAction(context, r.id, widget.citations[r.id]),
                child: label(
                  '${basis.contains(r.id) ? '依据' : '来源'} · ${widget.citations[r.id]?.title ?? '不可用'}${r.v == null ? '' : ' · v${r.v}'}',
                  color: t.ink2,
                  size: PrismSize.caption,
                  lines: null,
                ),
              ),
          ],
        ],
      ),
    );
  }
}
