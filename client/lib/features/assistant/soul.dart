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
    final text = await showPrismModalSheet<String>(
      context,
      const TextPrompt('添加记忆', hint: '希望 AI 长期记住什么？', lines: 8, action: '添加'),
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

  Future<void> _deleteMemory(MemoryObject m) async {
    // The tile disappears on deletion. Keep undo on the owning screen.
    final library = ref.read(libraryProvider);
    final undo = await attempt(context, () => _deleteWithUndo(library, m));
    if (!mounted || undo == null) return;
    final host = context;
    notice(
      context,
      '已删除记忆',
      actionLabel: '撤销',
      onAction: () => attempt(host, () => library.request(undo)),
    );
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
              child: PrismCard(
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
                        Text('我的记忆', style: PrismTypography.cardTitle),
                        PrismButton(
                          label: '添加记忆',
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
                      label(_retired ? '暂无已停用的记忆' : '暂无记忆', color: context.prism.ink2, lines: null),
                    for (final item in data?.memories ?? const <MemoryObject>[])
                      _MemoryTile(
                        item,
                        key: ValueKey(item.id),
                        retired: _retired,
                        onDelete: () => _deleteMemory(item),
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
              ? const EdgeInsets.fromLTRB(16, 12, 16, 16)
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
    final ready = state != null && state.online && state.bot;
    final semantic = state?.semantic;
    final disabled =
        policy?.background == false || policy?.disabledTools.contains('search_memory') == true;
    final mode = disabled ? 'disabled' : semantic?.string('state');
    final indexed = semantic?.number('ready'), total = semantic?.number('total');
    final name = soul?.name?.trim() ?? '';
    return Row(
      key: const ValueKey('telemetry'),
      spacing: 8,
      children: [
        const PrismLogo(width: 19),
        Flexible(
          child: Text(
            name.isEmpty ? 'Prism' : name,
            style: PrismTypography.section,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Semantics(label: ready ? '在线' : '未连接', child: dot(ready ? t.sigOk : t.ink3)),
        if (mode == 'indexing')
          Flexible(
            child: label(
              indexed == null || total == null || total <= 0
                  ? '索引中'
                  : '索引中 ${groupDigits(indexed)} / ${groupDigits(total)}',
              size: PrismSize.caption,
              color: t.ink2,
              lines: 2,
            ),
          ),
      ],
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
    return PrismCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 11,
        children: [
          Text('相处方式', style: PrismTypography.cardTitle),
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
                  touch: true,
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

Future<DataRequest<Object?>> _deleteWithUndo(Library library, MemoryObject m) async {
  try {
    final deleted = await library.request(
      SoftDeleteObjects([(id: m.id, type: 'memory', expected: m.v)]),
    );
    return RestoreDeletedObjects(deleted.undo);
  } on WorkerFailure catch (error) {
    // Older stores report stale for memory because it isn't a trash type.
    // Re-read the visible head and retain both revision checks on that path.
    if (error.code != FailureCode.stale) rethrow;
    final current = await library.request(GetObject(m.id));
    if (current is! MemoryObject || current.v != m.v || current.deferred != null) rethrow;
    final deleted = await library.save(
      Edit('memory', const {}, id: m.id, expected: m.v, deleted: true),
    );
    return SaveEdits([
      Edit(
        'memory',
        {...current.data, 'ownerLocked': current.ownerLocked},
        id: m.id,
        expected: deleted.v,
        refs: current.refs,
      ),
    ]);
  }
}

class _MemoryTile extends ConsumerStatefulWidget {
  const _MemoryTile(
    this.item, {
    super.key,
    required this.retired,
    required this.citations,
    required this.onDelete,
  });
  final MemoryObject item;
  final Map<String, CitedObject> citations;
  final bool retired;
  final Future<void> Function() onDelete;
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
    final topic = await showPrismModalSheet<String>(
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

  Future<void> _menu(BuildContext button) async {
    final m = widget.item;
    final retired = widget.retired;
    // Keep each action bound to the revision visible when the menu opened.
    VoidCallback checked(VoidCallback action) => () {
      if (widget.item.v != m.v) {
        notice(context, '记忆已更新，请重新核对。');
        return;
      }
      action();
    };
    await showPrismActionSheet(
      button,
      actions: [
        PrismActionItem(
          label: m.ownerLocked ? '解锁' : '锁定',
          icon: PrismIcons.lock,
          onTap: checked(() => _save({'ownerLocked': !m.ownerLocked})),
        ),
        if (!retired && m.tier != MemoryTier.core)
          PrismActionItem(
            label: '升为核心',
            icon: PrismIcons.pin,
            onTap: checked(() => _save({'tier': 'core', 'status': 'active', 'topic': null})),
          ),
        if (!retired)
          PrismActionItem(label: '移入专题', icon: PrismIcons.folder, onTap: checked(_move)),
        PrismActionItem(
          label: '在图谱中查看',
          icon: PrismIcons.graph,
          onTap: () => navigate(context, ref, graphPath(m.id)),
        ),
        PrismActionItem(
          label: retired ? '恢复' : '停用',
          icon: retired ? PrismIcons.restore : PrismIcons.archive,
          onTap: checked(
            () => _save({'enabled': retired, 'status': retired ? 'active' : 'archived'}),
          ),
        ),
        PrismActionItem(
          label: '删除',
          icon: PrismIcons.trash,
          destructive: true,
          onTap: checked(() async {
            setState(() => _busy = true);
            await widget.onDelete();
            if (mounted) setState(() => _busy = false);
          }),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.item, t = context.prism;
    final sources = {for (final r in m.evidence) r.id: r};
    final basis = m.basis?.list<Json>('basis').map((v) => v.string('id')).nonNulls.toSet() ?? {};
    final summary = m.data['basis'];
    return PrismCard(
      key: ValueKey('memory-${m.id}'),
      subtle: true,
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
                touch: true,
                onTap: () => setState(() => _details = !_details),
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: label(
                  '${sources.length} 处来源',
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
                      label: '保存',
                      onPressed: _busy || _text.text.trim().isEmpty
                          ? null
                          : () => _save({'text': _text.text}),
                    ),
                  ] else ...[
                    PrismButton(
                      label: '编辑',
                      style: PrismButtonStyle.ghost,
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _text.text = m.text;
                              _base = m.v;
                              _editing = true;
                            }),
                    ),
                    Builder(
                      builder: (button) => PrismIconButton(
                        key: ValueKey('memory-more-${m.id}'),
                        icon: PrismIcons.more,
                        label: '更多',
                        onPressed: _busy ? null : () => _menu(button),
                      ),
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
                touch: true,
                fill: t.pane,
                stroke: t.line,
                padding: const EdgeInsets.all(8),
                onTap: citationAction(context, r.id, widget.citations[r.id]),
                child: label(
                  '${basis.contains(r.id) ? '依据' : '来源'} · ${widget.citations[r.id]?.title ?? '不可用'}',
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
