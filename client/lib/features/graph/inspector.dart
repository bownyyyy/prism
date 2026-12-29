import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/graph_builder.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/features/graph/canvas.dart';
import 'package:prism_client/features/shared/linked_objects.dart';
import 'package:prism_client/shell/navigation.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

class NodeInspector extends ConsumerWidget {
  const NodeInspector({
    super.key,
    required this.graph,
    required this.onPick,
    required this.onList,
    this.preview = false,
    this.listing = false,
    this.onOpen,
    this.onFocus,
  });
  final Neighborhood graph;
  final ValueChanged<PrismObject> onPick;
  final VoidCallback onList;
  final bool preview;
  final bool listing;

  /// A scoped inspector delegates opening to its parent. It cannot mutate
  /// global relationships or choose nodes outside that scope.
  final VoidCallback? onOpen;
  final VoidCallback? onFocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final center = graph.center!;
    final date = wall(center.created);
    final path = itemPath(center);
    final title = objectTitle(center);
    final actions = [
      if (path != null || onOpen != null)
        PrismButton(
          key: const ValueKey('graph-open'),
          label: '打开原文',
          stretch: context.scale < 1.3,
          onPressed: onOpen ?? () => navigate(context, ref, path!),
        ),
      if (onOpen == null)
        PrismButton(
          key: const ValueKey('graph-add'),
          label: preview && onFocus == null ? '加关联' : '手动添加联系',
          leading: PrismIcons.plus,
          style: PrismButtonStyle.secondary,
          onPressed: () => unawaited(sheetDialog<void>(context, _LinkEditor(center))),
        ),
    ];
    final footer = LayoutBuilder(
      builder: (context, box) =>
          context.scale >= 1.3 || box.maxWidth < (onFocus == null ? 222 : 262)
          ? Wrap(spacing: 8, runSpacing: 6, children: actions)
          : Row(
              spacing: 8,
              children: [
                Expanded(child: actions.first),
                ...actions.skip(1),
              ],
            ),
    );
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: preview ? 8 : 13,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 5,
          spacing: 8,
          children: [
            Container(
              padding: EdgeInsets.symmetric(horizontal: preview ? 0 : 9, vertical: preview ? 0 : 3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: preview ? null : t.accentSoft,
              ),
              child: label(
                '${nodeType(center)} · ${graph.count} 条关联',
                size: PrismSize.caption,
                strong: !preview,
                color: preview ? t.ink2 : t.accentInk,
                lines: null,
              ),
            ),
            if (preview && graph.count > 0 && !listing)
              HoverTile(
                onTap: onList,
                child: label('全部关联 ›', color: t.ink2, size: PrismSize.caption),
              )
            else if (!preview && date != null)
              label(shortDate(date), color: t.ink3, size: PrismSize.caption),
          ],
        ),
        Text(title, style: preview ? PrismTypography.cardTitle : PrismTypography.heading),
        if (onFocus != null)
          Align(
            alignment: Alignment.centerLeft,
            child: PrismButton(
              key: const ValueKey('graph-focus'),
              label: '聚焦邻域',
              leading: PrismIcons.graph,
              style: PrismButtonStyle.secondary,
              onPressed: onFocus,
            ),
          ),
        if ((!preview || listing) && center.text.isNotEmpty && title != center.text.trim())
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            decoration: context.surface(fill: t.subtle),
            child: label(
              center.text,
              lines: listing ? null : 7,
              size: PrismSize.secondary,
              height: 1.72,
            ),
          ),
      ],
    );
    if (preview) {
      return Container(
        key: const ValueKey('graph-preview'),
        decoration: context.surface(radius: 15, stroke: t.line2),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [heading, footer],
        ),
      );
    }
    final rows = graph.groups.values.expand((v) => v).take(10).toList();
    return WorkspacePane(
      header: PaneBar(
        window: onOpen == null && onFocus == null,
        title: label('节点详情', color: t.ink2, medium: true),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                primary: false,
                padding: const EdgeInsets.only(bottom: 14),
                children: [
                  heading,
                  const SizedBox(height: 13),
                  label(
                    '直接关联（点击切换中心）',
                    size: PrismSize.caption,
                    strong: true,
                    color: t.ink2,
                    lines: null,
                  ),
                  const SizedBox(height: 7),
                  if (rows.isEmpty) label('还没有核查过的联系。', color: t.ink2, lines: null),
                  for (final row in rows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: RelationTile(row, onPick: onPick, readOnly: onOpen != null),
                    ),
                  if (graph.count > rows.length)
                    PrismButton(
                      label: '全部关联 · ${graph.count}',
                      style: PrismButtonStyle.ghost,
                      onPressed: onList,
                    ),
                ],
              ),
            ),
            Container(
              decoration: BoxDecoration(border: Border(top: context.edge)),
              padding: const EdgeInsets.only(top: 10),
              child: footer,
            ),
          ],
        ),
      ),
    );
  }
}

class RelationTile extends ConsumerWidget {
  const RelationTile(
    this.row, {
    super.key,
    required this.onPick,
    this.full = false,
    this.readOnly = false,
  });
  final bool readOnly;
  final Neighbor row;
  final ValueChanged<PrismObject> onPick;
  final bool full;

  Future<void> _reject(BuildContext context, WidgetRef ref) async {
    final edge = row.relation;
    if (!await confirmChoice(
          context,
          '拒绝联系？',
          '将移除与「${objectTitle(row.node)}」的这条联系，保留两边的原文。',
          '拒绝联系',
        ) ||
        !context.mounted) {
      return;
    }
    await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .save(Edit('relation', {'status': 'rejected'}, id: edge.id, expected: edge.v)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.prism;
    final o = row.node;
    final edge = row.relation;
    final type = relationName(edge.kind);
    final action = PrismIconButton(
      key: ValueKey('reject-${edge.id}'),
      icon: PrismIcons.close,
      label: '拒绝联系',
      size: 13,
      onPressed: () => _reject(context, ref),
    );
    final tag = label(
      type,
      color: relationInk(t, edge.kind),
      strong: true,
      size: PrismSize.caption,
      lines: null,
    );
    final title = label(
      objectTitle(o),
      size: full ? PrismSize.body : PrismSize.secondary,
      lines: full || context.scale >= 1.3 ? null : 2,
      medium: full,
    );
    return Container(
      decoration: context.surface(
        radius: 9,
        fill: full ? t.elevated : t.subtle,
        stroke: full ? t.line : Colors.transparent,
      ),
      child: Row(
        children: [
          Expanded(
            child: HoverTile(
              key: ValueKey('${full ? 'list' : 'inspect'}-${edge.id}'),
              onTap: () => onPick(o),
              padding: EdgeInsets.fromLTRB(full ? 13 : 9, full ? 11 : 7, 3, full ? 11 : 7),
              child: full || context.scale >= 1.3
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 5,
                      children: [
                        title,
                        if (full)
                          label(
                            '${nodeType(o)} · v${o.v}${edge.reason?.isNotEmpty == true ? ' · ${edge.reason}' : ''}',
                            color: t.ink2,
                            lines: null,
                            size: PrismSize.label,
                          )
                        else
                          tag,
                      ],
                    )
                  : Row(
                      spacing: 6,
                      children: [
                        Expanded(child: title),
                        tag,
                      ],
                    ),
            ),
          ),
          if (!readOnly) action,
        ],
      ),
    );
  }
}

class GraphList extends StatelessWidget {
  const GraphList(this.graph, {super.key, required this.onPick, this.readOnly = false});
  final bool readOnly;
  final Neighborhood graph;
  final ValueChanged<PrismObject> onPick;
  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text('全部关联 · ${graph.count}', style: PrismTypography.section),
        if (graph.list.isEmpty) label('还没有核查过的联系。', color: t.ink2, lines: null),
        for (final group in graph.list.entries) ...[
          const SizedBox(height: 2),
          label(
            '${relationName(group.key)} · ${group.value.length}',
            size: PrismSize.label,
            strong: true,
            color: relationInk(t, group.key),
            lines: null,
          ),
          for (final row in group.value)
            RelationTile(row, onPick: onPick, full: true, readOnly: readOnly),
        ],
      ],
    );
  }
}

class _LinkEditor extends ConsumerStatefulWidget {
  const _LinkEditor(this.center);
  final PrismObject center;
  @override
  ConsumerState<_LinkEditor> createState() => _LinkEditorState();
}

class _LinkEditorState extends ConsumerState<_LinkEditor> {
  ObjectChoice? _choice;
  String _kind = 'related_to', _reason = '';
  String? _error;
  bool _busy = false;
  Future<void> _pick() async {
    final choice = await chooseObject(context, exclude: widget.center.id);
    if (mounted && choice != null) {
      setState(() {
        _choice = choice;
        _error = null;
      });
    }
  }

  Future<void> _save() async {
    if (_busy || _choice == null) return;
    setState(() => _busy = true);
    try {
      final other = _choice!.ref;
      final center = widget.center.ref;
      final incoming = const {'answers', 'supports', 'contradicts'}.contains(_kind);
      await ref
          .read(libraryProvider)
          .request(
            LinkObjects(
              incoming ? other : center,
              incoming ? center : other,
              _kind,
              reason: _reason,
            ),
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is WorkerFailure && e.code == FailureCode.denied
              ? '这条联系已存在或已被拒绝。'
              : failureText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.prism;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text('手动添加联系', style: PrismTypography.section),
        label('当前中心 · ${objectTitle(widget.center)}', color: t.ink2, lines: 3),
        HoverTile(
          key: const ValueKey('choose-link'),
          fill: t.subtle,
          padding: const EdgeInsets.all(10),
          onTap: _busy ? null : _pick,
          child: label(_choice?.title ?? '选择另一页…', size: PrismSize.secondary, lines: 3),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 5,
          children: [
            for (final kind in const [
              'related_to',
              'answers',
              'supports',
              'references',
              'contradicts',
            ])
              PrismFilterChip(
                label: relationName(kind),
                selected: _kind == kind,
                onSelected: _busy
                    ? null
                    : (_) => setState(() {
                        _kind = kind;
                        _error = null;
                      }),
              ),
          ],
        ),
        Field(hint: '写下关联的依据（选填）', lines: 4, onChanged: (s) => _reason = s),
        if (_error != null) label(_error!, lines: null, color: t.sigErr),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            PrismButton(
              label: '取消',
              style: PrismButtonStyle.ghost,
              onPressed: () => Navigator.pop(context),
            ),
            PrismButton(label: '确认添加', onPressed: _choice == null || _busy ? null : _save),
          ],
        ),
      ],
    );
  }
}

class NewKnowledge extends ConsumerStatefulWidget {
  const NewKnowledge({super.key});
  @override
  ConsumerState<NewKnowledge> createState() => _NewKnowledgeState();
}

class _NewKnowledgeState extends ConsumerState<NewKnowledge> {
  int _index = 0;
  String _title = '', _text = '';
  bool _busy = false;
  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    final saved = await attempt(
      context,
      () => ref
          .read(libraryProvider)
          .save(
            Edit(_index == 0 ? 'question' : 'wiki', {
              'title': _title.trim(),
              'text': _text.trim().isEmpty ? _title.trim() : _text,
            }),
          ),
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() => _busy = false);
      return;
    }
    Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      Text('新建问题 / Wiki', style: PrismTypography.section),
      Segments(
        items: const ['问题', 'Wiki'],
        index: _index,
        expand: true,
        onSelect: (i) => setState(() => _index = i),
      ),
      Field(
        key: const ValueKey('knowledge-title'),
        autofocus: true,
        hint: _index == 0 ? '想问什么？' : '标题',
        onChanged: (v) => setState(() => _title = v),
      ),
      Field(hint: '正文（选填）', minLines: 3, lines: 8, onChanged: (v) => _text = v),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: [
          PrismButton(
            label: '取消',
            style: PrismButtonStyle.ghost,
            onPressed: () => Navigator.pop(context),
          ),
          PrismButton(label: '创建', onPressed: _title.trim().isEmpty || _busy ? null : _save),
        ],
      ),
    ],
  );
}
